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
    private let vad = EnergyVoiceActivityDetector()
    private static let rate = 16_000
    private let partialFrames: Int
    private let maximumFrames: Int
    private var samples: [Float] = []
    private var unacceptedFrames = 0
    var unfinalizedAudioSeconds: Double? { Double(samples.count + unacceptedFrames) / Double(Self.rate) }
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
         partialSeconds: Double = 2, windowSeconds: Double = 6, decode: @escaping Decode) {
        self.configuration = configuration
        self.providerID = providerID
        self.decode = decode
        partialFrames = max(1, Int(partialSeconds * Double(Self.rate)))
        maximumFrames = max(1, Int(windowSeconds * Double(Self.rate)))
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
            currentReferences = pendingReferences
            pendingReferences.removeAll()
        }
        guard chunk.frameCount > 0 else { return }
        audioDuration += chunk.durationSeconds
        let speech = vad.detectSpeech(in: chunk)
        if !speech && samples.isEmpty { unacceptedFrames = 0; return }
        let pcm = chunk.float32Samples()
        var offset = 0
        while offset < pcm.count {
            if samples.isEmpty {
                guard speech else { unacceptedFrames = 0; break }
                let seconds = Double(offset) / Double(Self.rate)
                windowStart = chunk.startTimeSeconds + seconds
                windowHost = chunk.sourceHostTime == 0 ? 0 : chunk.sourceHostTime + AVAudioTime.hostTime(forSeconds: seconds)
            }
            let count = min(maximumFrames - samples.count, pcm.count - offset)
            samples.append(contentsOf: pcm[offset..<(offset + count)])
            trailingSilence = speech ? 0 : trailingSilence + count
            offset += count
            unacceptedFrames -= count
            if samples.count == maximumFrames || trailingSilence >= Self.rate / 2 {
                #if ASR_OBSERVABILITY
                if samples.count == maximumFrames {
                    await BenchmarkMeter.shared.cap(configuration.sourceStream,
                        frame: Int((windowStart * Double(Self.rate)).rounded()) + samples.count)
                }
                #endif
                try await finalizeWindow()
            } else if configuration.enablePartialResults, cachedPartial == nil, speech, samples.count >= partialFrames {
                let spans = try await recognize()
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

    private func ensureOpen() throws {
        try Task.checkCancellation()
        if closed { throw TranscriptionError.sessionClosed }
    }

    private func recognize() async throws -> [DecodedSpeechSpan] {
        let start = ProcessInfo.processInfo.systemUptime
        #if ASR_OBSERVABILITY
        await BenchmarkMeter.shared.startedInference(configuration.sourceStream)
        #endif
        let spans = try await decode(samples, configuration)
        #if ASR_OBSERVABILITY
        await BenchmarkMeter.shared.finishedInference(configuration.sourceStream)
        #endif
        try ensureOpen()
        let end = ProcessInfo.processInfo.systemUptime
        inferenceTiming = InferenceTiming(endUptime: end, seconds: end - start)
        processingDuration += end - start
        let duration = Double(samples.count) / Double(Self.rate)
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

    private func finalizeWindow() async throws {
        guard !samples.isEmpty else { return }
        let spans: [DecodedSpeechSpan]
        if let cachedPartial, samples.count - trailingSilence <= decodedThrough {
            spans = cachedPartial
        } else {
            spans = try await recognize()
        }
        if spans.isEmpty, cachedPartial?.isEmpty == false { continuation.yield(.retractPartial(partialID)) }
        for (index, span) in spans.enumerated() {
            let final = segment(span, id: index == 0 ? partialID : UUID(), final: true)
            finalized.append(final)
            continuation.yield(.final(final))
        }
        samples.removeAll(keepingCapacity: true)
        cachedPartial = nil
        partialID = UUID()
        decodedThrough = 0
        trailingSilence = 0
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
        closed = true
        if cachedPartial?.isEmpty == false { continuation.yield(.retractPartial(partialID)) }
        samples.removeAll()
        continuation.finish(throwing: TranscriptionError.cancelled)
    }
}
