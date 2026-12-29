import AVFoundation
import Foundation

/// All decoder offsets are relative to the supplied window, in seconds.
struct DecodedSpeechSpan: Sendable {
    let start: Double
    let end: Double
    let text: String
    var language: String? = nil
}

/// An independent utterance assembler for one stream. The incremental decode and the
/// final decode share the same audio prefix. A final supersedes the provisional text.
/// Both channels can share the decoder behind the closure while keeping their PCM,
/// VAD, timestamp origins and pending revisions in separate sessions.
actor WindowedTranscriptionSession: TranscriptionSession {
    typealias Decode = @Sendable ([Float], TranscriptionConfiguration) async throws -> [DecodedSpeechSpan]
    nonisolated let id = UUID()
    nonisolated let configuration: TranscriptionConfiguration
    nonisolated let events: AsyncThrowingStream<TranscriptionEvent, Error>
    private let continuation: AsyncThrowingStream<TranscriptionEvent, Error>.Continuation
    private let providerID: String
    private let decode: Decode
    /// Loudness never decides what is recognized, only where a window may end. A person across the
    /// table can be as quiet as the room, and the model tells speech from noise better than a level
    /// does. Only silence far below any room (-80 dB) is left out: a muted microphone, or an application playing nothing.
    /// The pause level follows the quietest moment of the last ten seconds, between these limits.
    private static let pauseLevels = 0.001...0.005
    private static let pauseMultiple = 1.5
    private var recentLevels: [Double] = []
    /// A pause ends a window only when it holds some speech and is this long. The model misreads
    /// very short windows and invents words for them.
    private let leastFrames: Int
    private var heard = false
    /// Speech since the last preview.
    private var unread = false
    private static let rate = 16_000
    private let partialFrames: Int
    private let maximumFrames: Int
    private let silenceFrames: Int
    private let preRollFrames: Int
    /// The end of the quiet audio before speech, so a soft first word is not clipped.
    private var preRoll: [Float] = []
    private var samples: [Float] = []
    private var unacceptedFrames = 0
    /// Frozen by cancel(), which discards the samples it describes.
    private var abandonedSeconds: Double?
    var unfinalizedAudioSeconds: Double? {
        abandonedSeconds ?? Double(samples.count + unacceptedFrames) / Double(Self.rate)
    }
    private var trailingSilence = 0
    private var windowStart = 0.0
    private var windowHost: UInt64 = 0
    private var partialID = UUID()
    private var cachedPartial: [DecodedSpeechSpan]?
    private var decodedThrough = 0
    private var pendingReferences: [AudioDiscontinuityReference] = []
    private var currentReferences: [AudioDiscontinuityReference] = []
    private var finalized: [TranscriptionSegment] = []
    private var audioDuration = 0.0
    private var processingDuration = 0.0
    private(set) var inferenceTiming: InferenceTiming?
    private var closed = false

    init(configuration: TranscriptionConfiguration, providerID: String,
         partialSeconds: Double = 2, windowSeconds: Double = 12,
         silenceSeconds: Double = 0.5, preRollSeconds: Double = 0.3, leastSeconds: Double = 6, decode: @escaping Decode) {
        self.configuration = configuration
        self.providerID = providerID
        self.decode = decode
        partialFrames = max(1, Int(partialSeconds * Double(Self.rate)))
        maximumFrames = max(1, Int(windowSeconds * Double(Self.rate)))
        silenceFrames = max(1, Int(silenceSeconds * Double(Self.rate)))
        preRollFrames = max(0, Int(preRollSeconds * Double(Self.rate)))
        leastFrames = max(0, Int(leastSeconds * Double(Self.rate)))
        (events, continuation) = AsyncThrowingStream.makeStream()
    }

    func markDiscontinuity(_ reference: AudioDiscontinuityReference) {
        if !pendingReferences.contains(where: { $0.id == reference.id }) { pendingReferences.append(reference) }
    }

    func submit(_ chunk: AudioChunk) async throws {
        try ensureOpen()
        guard chunk.sourceStream == configuration.sourceStream,
              chunk.sampleRate == Double(Self.rate), chunk.channelCount == 1,
              chunk.frameCount >= 0, chunk.frameCount == chunk.pcm16Data.count / 2,
              chunk.pcm16Data.count.isMultiple(of: 2) else {
            throw TranscriptionError.invalidAudioFormat("Expected this channel's 16 kHz mono PCM16.")
        }
        unacceptedFrames = chunk.frameCount
        for reference in chunk.discontinuities { markDiscontinuity(reference) }
        if !pendingReferences.isEmpty {
            try await finalizeWindow()
            preRoll.removeAll() // audio from before a gap does not lead into what follows
            currentReferences = pendingReferences
            pendingReferences.removeAll()
        }
        guard chunk.frameCount > 0 else { return }
        audioDuration += chunk.durationSeconds
        let sound = !chunk.isSilence
        let pause = isPause(chunk) || !sound
        let pcm = chunk.float32Samples()
        if !sound && samples.isEmpty {
            preRoll = Array((preRoll + pcm).suffix(preRollFrames))
            unacceptedFrames = 0
            return
        }
        var offset = 0
        while offset < pcm.count {
            if samples.isEmpty {
                guard sound else { unacceptedFrames = 0; break }
                samples = preRoll
                decodedThrough = preRoll.count // the lead-in does not bring a preview forward
                preRoll.removeAll()
                let seconds = Double(offset - samples.count) / Double(Self.rate)
                windowStart = chunk.startTimeSeconds + seconds
                windowHost = chunk.sourceHostTime == 0 ? 0 : Self.host(chunk.sourceHostTime, plus: seconds)
            }
            let count = min(maximumFrames - samples.count, pcm.count - offset)
            samples.append(contentsOf: pcm[offset..<(offset + count)])
            if !pause { heard = true; unread = true }
            trailingSilence = pause ? trailingSilence + count : 0
            offset += count
            unacceptedFrames -= count
            if trailingSilence >= silenceFrames, !sound || (heard && samples.count >= leastFrames) {
                try await finalizeWindow()
            } else if samples.count == maximumFrames {
                #if ASR_OBSERVABILITY
                await BenchmarkMeter.shared.cap(configuration.sourceStream,
                    frame: Int((windowStart * Double(Self.rate)).rounded()) + samples.count)
                #endif
                try await finalizeWindow(keepingAfter: Self.quietestCut(samples))
            } else if configuration.enablePartialResults, unread, samples.count - decodedThrough >= (pause ? pauseInterval : partialInterval),
                      !pause || trailingSilence >= silenceFrames {
                // While someone speaks, and once more when they pause, so a short answer does not wait for the window to end.
                unread = false
                let spans = try await recognize(samples)
                cachedPartial = spans
                decodedThrough = samples.count
                if let first = spans.first, let last = spans.last {
                    let whole = DecodedSpeechSpan(start: first.start, end: last.end,
                                                  text: spans.map(\.text).joined(separator: " "), language: first.language)
                    continuation.yield(.partial(segment(whole, id: partialID, final: false)))
                }
            }
        }
    }

    private func isPause(_ chunk: AudioChunk) -> Bool {
        recentLevels.append(chunk.rmsLevel)
        if recentLevels.count > 40 { recentLevels.removeFirst() }
        let quietest = Self.pauseMultiple * (recentLevels.min() ?? 0)
        return chunk.rmsLevel < min(Self.pauseLevels.upperBound, max(Self.pauseLevels.lowerBound, quietest))
    }

    /// New provisional text after every `partialFrames` of speech, but less often when decoding
    /// is slow, so that previews take at most about a quarter of one stream's time.
    private var partialInterval: Int {
        max(partialFrames, Int(4 * (inferenceTiming?.seconds ?? 0) * Double(Self.rate)))
    }

    private var pauseInterval: Int { Int(2 * (inferenceTiming?.seconds ?? 0) * Double(Self.rate)) }

    /// Continuous speech has to be cut somewhere. This picks the middle of the quietest 0.2 s in
    /// the second half of the window, which is nearly always between words.
    static func quietestCut(_ samples: [Float]) -> Int {
        let block = rate / 50, span = 10
        let energies = stride(from: 0, to: samples.count - block + 1, by: block).map { start in
            samples[start..<(start + block)].reduce(Float(0)) { $0 + $1 * $1 }
        }
        guard energies.count > span * 2 else { return samples.count }
        var best = energies.count - span, lowest = Float.infinity
        for start in (energies.count / 2)...(energies.count - span) {
            let energy = energies[start..<(start + span)].reduce(0, +)
            // Prefer the later of two equal gaps: more context for the text before it.
            if energy <= lowest { lowest = energy; best = start }
        }
        return (best + span / 2) * block
    }

    /// Quiet windows are raised to an ordinary speaking level for the recognizer alone. Kept recordings and
    /// levels on screen are untouched. The level is that of the louder tenth, so pauses do not count.
    static func louder(_ samples: [Float], target: Float = 0.05, most: Float = 30) -> [Float] {
        guard !samples.isEmpty else { return samples }
        let block = rate / 20
        let levels = stride(from: 0, to: samples.count, by: block).map { start -> Float in
            let part = samples[start..<min(start + block, samples.count)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
        }.sorted()
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let factor = min(target / max(levels[levels.count * 9 / 10], 1e-5), 0.95 / max(peak, 1e-5), most)
        return factor > 1 ? samples.map { $0 * factor } : samples
    }

    private func ensureOpen() throws {
        try Task.checkCancellation()
        if closed { throw TranscriptionError.sessionClosed }
    }

    private static func host(_ base: UInt64, plus seconds: Double) -> UInt64 {
        let ticks = AVAudioTime.hostTime(forSeconds: abs(seconds))
        return seconds < 0 ? base - min(base, ticks) : base + ticks
    }

    private func recognize(_ audio: [Float]) async throws -> [DecodedSpeechSpan] {
        let start = ProcessInfo.processInfo.systemUptime
        #if ASR_OBSERVABILITY
        await BenchmarkMeter.shared.startedInference(configuration.sourceStream)
        #endif
        let spans = try await decode(Self.louder(audio), configuration)
        #if ASR_OBSERVABILITY
        await BenchmarkMeter.shared.finishedInference(configuration.sourceStream)
        #endif
        try ensureOpen()
        let end = ProcessInfo.processInfo.systemUptime
        inferenceTiming = InferenceTiming(endUptime: end, seconds: end - start)
        processingDuration += end - start
        let duration = Double(audio.count) / Double(Self.rate)
        return spans.compactMap { raw in
            let text = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, raw.start.isFinite, raw.end.isFinite, raw.start < duration, raw.end > 0 else { return nil }
            let start = max(0, raw.start)
            let end = min(duration, raw.end)
            guard end > start else { return nil }
            return DecodedSpeechSpan(start: start, end: end, text: text, language: raw.language)
        }.sorted { $0.start < $1.start }
    }

    private func segment(_ span: DecodedSpeechSpan, id: UUID, final: Bool) -> TranscriptionSegment {
        TranscriptionSegment(id: id, meetingID: configuration.meetingID, sourceStream: configuration.sourceStream,
                             startTime: windowStart + span.start, endTime: windowStart + span.end,
                             sourceHostTime: windowHost == 0 ? nil : windowHost + AVAudioTime.hostTime(forSeconds: span.start),
                             text: span.text, detectedLanguage: span.language.map { TranscriptionLanguage(code: $0, displayName: $0) },
                             isFinal: final, providerID: providerID, modelID: configuration.modelID,
                             discontinuityReferences: currentReferences)
    }

    /// Speech after `cut` stays in the session and opens the next window.
    private func finalizeWindow(keepingAfter cut: Int? = nil) async throws {
        guard !samples.isEmpty else { return }
        let used = min(cut ?? samples.count, samples.count)
        let spans: [DecodedSpeechSpan]
        // A preview can stand for the window if all that followed it was a short pause. A longer one may hold quiet speech.
        if let cachedPartial, used == samples.count, samples.count - trailingSilence <= decodedThrough,
           samples.count - decodedThrough <= silenceFrames {
            spans = cachedPartial
        } else {
            // The audio stays in place until it is decoded, so a cancelled decode still counts it.
            spans = try await recognize(Array(samples[..<used]))
        }
        if spans.isEmpty, cachedPartial?.isEmpty == false { continuation.yield(.retractPartial(partialID)) }
        for (index, span) in spans.enumerated() {
            let final = segment(span, id: index == 0 ? partialID : UUID(), final: true)
            finalized.append(final)
            continuation.yield(.final(final))
        }
        samples.removeSubrange(..<used)
        if !samples.isEmpty {
            let seconds = Double(used) / Double(Self.rate)
            windowStart += seconds
            if windowHost != 0 { windowHost += AVAudioTime.hostTime(forSeconds: seconds) }
        }
        cachedPartial = nil
        partialID = UUID()
        decodedThrough = 0
        trailingSilence = min(trailingSilence, samples.count)
        heard = trailingSilence < samples.count // speech after a cut opens the next window
        unread = heard
        currentReferences.removeAll()
    }

    func finish() async throws -> TranscriptionResult {
        try ensureOpen()
        do {
            try await finalizeWindow()
            let result = TranscriptionResult(sessionID: id, meetingID: configuration.meetingID,
                                             sourceStream: configuration.sourceStream, providerID: providerID,
                                             modelID: configuration.modelID, segments: finalized,
                                             detectedLanguage: finalized.compactMap(\.detectedLanguage).first,
                                             audioDurationSeconds: audioDuration, processingDurationSeconds: processingDuration,
                                             droppedChunks: 0, lostCoverageSeconds: 0)
            closed = true
            continuation.yield(.completed(result))
            continuation.finish()
            return result
        } catch {
            closed = true
            continuation.finish(throwing: error)
            throw error
        }
    }

    func cancel() {
        abandonedSeconds = unfinalizedAudioSeconds
        closed = true
        if cachedPartial?.isEmpty == false { continuation.yield(.retractPartial(partialID)) }
        samples.removeAll()
        continuation.finish(throwing: TranscriptionError.cancelled)
    }
}
