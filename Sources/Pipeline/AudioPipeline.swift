import AVFoundation
import Darwin

struct StreamReading: Equatable {
    var wave: [Double] = []
    var rms = 0.0
    var peak = 0.0
    var rate = 0.0
    var clips: UInt64 = 0
    var inputFrames: UInt64 = 0
    var outputFrames: UInt64 = 0
    var startupPreservedFrames: UInt64 = 0
    var startupInvalidatedFrames: UInt64 = 0
    var startupUnexpectedLossFrames: UInt64 = 0
    var startupQueueLossEvents: UInt64 = 0
    var droppedFrames: UInt64 = 0
    var discontinuities: UInt64 = 0
    var duplicateBuffers: UInt64 = 0
    var preRollFrames: UInt64 = 0
    var unresolvedStartupFrames: UInt64 = 0
    var preRollMS = 0.0
    var occupancy = 0.0
    var maxCallbackMS = 0.0
}

enum PipelineError: String, LocalizedError {
    case format = "The input PCM format or packet length is unsupported."
    case conversion = "Sample rate conversion failed."
    case finished = "The diagnostic session has already closed."
    case unsafePath = "The selected directory is outside diagnostic storage or is in use."
    case capacity = "Diagnostic storage has insufficient free space."
    case size = "The recording reached the WAV file size limit."
    case journal = "The diagnostic journal could not be finalized."
    var errorDescription: String? { rawValue }
}

// All operations (including reads) belong to the coordinator's serial worker.
final class AudioPipeline {
    static var sessionsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeetingEngine/Sessions", isDirectory: true)
    }

    private let local = StreamProcessor()
    private let remote = StreamProcessor()
    private let archive: SessionArchive?
    private var closed = false
    /// Optional non-blocking consumer for converted 16 kHz mono PCM16 audio frames.
    /// Invoked strictly on the serial processing worker (never on a real-time audio callback)
    /// and isolated so consumer errors cannot interrupt recording.
    var audioConsumer: ((_ microphone: Bool, _ pcm16: AVAudioPCMBuffer, _ hostTime: UInt64,
                         _ sampleTime: Double?, _ flags: [String]) -> Void)?
    var boundaryConsumer: ((_ reason: String, _ hostTime: UInt64) -> Void)?
    private var micFirstHost: UInt64?
    private var systemFirstHost: UInt64?
    private var epochMicFirstHost: UInt64?
    private var epochSystemFirstHost: UInt64?
    private var epochStartupResolved = false
    private var pendingMicStartup: [(host: UInt64, frames: UInt64, rate: Double)] = []
    private var pendingSystemStartup: [(host: UInt64, frames: UInt64, rate: Double)] = []

    var directory: URL? { archive?.directory }
    var mic: StreamReading { local.reading }
    var system: StreamReading { remote.reading }
    var startupOffsetMS: Double? {
        guard let l = micFirstHost, let r = systemFirstHost else { return nil }
        return AVAudioTime.seconds(forHostTime: max(r, l) - min(r, l)) * (r >= l ? 1000 : -1000)
    }
    var driftMS: Double? {
        guard let l = local.clock.measurement, let r = remote.clock.measurement else { return nil }
        // Compare the two clock-rate errors at the same elapsed duration.
        let span = min(l.nominal, r.nominal)
        return 1000 * span * (r.error / r.nominal - l.error / l.nominal)
    }

    init(save: Bool, input: String, application: String, root: URL = AudioPipeline.sessionsRoot) throws {
        archive = save ? try SessionArchive(root: root, input: input, application: application) : nil
    }

    func consume(microphone: Bool, buffer: AVAudioPCMBuffer, host: UInt64, sampleTime: Double?, sequence: UInt64) throws {
        guard !closed else { throw PipelineError.finished }
        let stream = microphone ? local : remote
        let streamName = microphone ? "microphone" : "system"
        let clock = stream.clock
        if let previous = clock.sequence, sequence <= previous {
            stream.reading.duplicateBuffers += 1
            try archive?.event(["type": "duplicateOrOutOfOrder", "stream": streamName, "sequence": sequence, "host": host])
            return
        }
        guard StreamProcessor.valid(buffer), sampleTime?.isFinite != false else { throw PipelineError.format }
        let frames = UInt64(buffer.frameLength)
        let rate = buffer.format.sampleRate
        var flags: [String] = []
        if host == 0 { flags.append("missingHostTime") }
        if let previous = clock.sequence, sequence - previous != 1 { flags.append("sequenceGap") }
        if clock.rate != nil, clock.rate != rate || clock.channels != buffer.format.channelCount {
            flags.append("formatChange")
        }
        if let expected = clock.expectedSample, let sampleTime, abs(sampleTime - expected) > 0.5 {
            flags.append("sampleTimeGap")
        }
        if let previousHost = clock.lastHost, host != 0 {
            if previousHost >= host {
                flags.append("nonIncreasingHostTime")
            } else if let previousRate = clock.rate {
                let elapsed = AVAudioTime.seconds(forHostTime: host - previousHost)
                // Detect gaps when no hardware sample position is supplied. Keep a
                // tolerance of 5 ms or 25% of the previous packet for small clock errors.
                let expected = Double(clock.previousFrames) / previousRate
                if abs(elapsed - expected) > max(0.005, expected * 0.25) { flags.append("hostTimeGap") }
            }
        }
        if !flags.isEmpty {
            stream.reading.discontinuities += 1
            local.clock.resetMeasurement()
            remote.clock.resetMeasurement()
            if flags != ["missingHostTime"] { try flush(stream, microphone: microphone) }
        }
        let offset = stream.reading.outputFrames
        let result = try stream.convert(buffer)
        try append(result, stream: stream, microphone: microphone)
        if let audioConsumer {
            // AVAudioConverter can retain input across calls. Locate its first output sample
            // on the source clock, including the delayed tail at pause, stop or a route gap.
            let delay = stream.unemittedSeconds
            let delayHost = AVAudioTime.hostTime(forSeconds: max(0, delay))
            let firstHost = host > delayHost ? host - delayHost : 0
            let firstSample = sampleTime.map { $0 - delay * rate }
            let outputFrames = result?.frameLength ?? 0
            stream.unemittedSeconds = max(0, delay + Double(frames) / rate - Double(outputFrames) / 16_000)
            for flag in flags where !stream.pendingConsumerFlags.contains(flag) { stream.pendingConsumerFlags.append(flag) }
            if let result, outputFrames > 0 {
                audioConsumer(microphone, result, firstHost, firstSample, stream.pendingConsumerFlags)
                stream.pendingConsumerFlags.removeAll(keepingCapacity: true)
            }
        }
        clock.update(host: host, sample: sampleTime, frames: frames, rate: rate,
                     channels: buffer.format.channelCount, sequence: sequence)
        stream.reading.inputFrames += frames
        recordStartupTiming(microphone: microphone, host: host, frames: frames, rate: rate)
        if let archive {
            try archive.packet(stream: streamName, sequence: sequence, host: host, sample: sampleTime,
                               frames: frames, rate: rate, channels: buffer.format.channelCount,
                               offset: offset, length: stream.reading.outputFrames - offset, flags: flags)
        }
    }

    private func recordStartupTiming(microphone: Bool, host: UInt64, frames: UInt64, rate: Double) {
        guard host != 0 else { return }
        if microphone {
            if micFirstHost == nil { micFirstHost = host }
        } else {
            if systemFirstHost == nil { systemFirstHost = host }
        }
        guard !epochStartupResolved else { return }
        if microphone {
            if epochMicFirstHost == nil { epochMicFirstHost = host }
        } else {
            if epochSystemFirstHost == nil { epochSystemFirstHost = host }
        }
        if let lFirst = epochMicFirstHost, let rFirst = epochSystemFirstHost {
            let commonStart = max(lFirst, rFirst)
            func countPreRoll(_ entry: (host: UInt64, frames: UInt64, rate: Double), in target: StreamProcessor) {
                guard entry.host < commonStart else { return }
                let seconds = AVAudioTime.seconds(forHostTime: commonStart - entry.host)
                let prefix = UInt64(min(Double(entry.frames), (seconds * entry.rate).rounded()))
                target.reading.preRollFrames += prefix
                target.reading.preRollMS += Double(prefix) / entry.rate * 1000
            }
            for entry in pendingMicStartup { countPreRoll(entry, in: local) }
            for entry in pendingSystemStartup { countPreRoll(entry, in: remote) }
            pendingMicStartup.removeAll(keepingCapacity: false)
            pendingSystemStartup.removeAll(keepingCapacity: false)
            countPreRoll((host, frames, rate), in: microphone ? local : remote)
            if let lLast = local.clock.lastHost, let rLast = remote.clock.lastHost,
               lLast >= commonStart, rLast >= commonStart {
                epochStartupResolved = true
            }
        } else {
            if microphone {
                if pendingMicStartup.count < 16_384 { pendingMicStartup.append((host, frames, rate)) }
                else { local.reading.unresolvedStartupFrames += frames }
            } else {
                if pendingSystemStartup.count < 16_384 { pendingSystemStartup.append((host, frames, rate)) }
                else { remote.reading.unresolvedStartupFrames += frames }
            }
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer?, stream: StreamProcessor, microphone: Bool) throws {
        guard let buffer else { return }
        try archive?.append(buffer, microphone: microphone)
        stream.reading.outputFrames += UInt64(buffer.frameLength)
    }

    private func flush(_ stream: StreamProcessor, microphone: Bool) throws {
        let tail = try stream.endConversion()
        try append(tail, stream: stream, microphone: microphone)
        if let tail, tail.frameLength > 0, let audioConsumer, let rate = stream.clock.rate {
            let lastPacketDuration = Double(stream.clock.previousFrames) / rate
            let shift = lastPacketDuration - stream.unemittedSeconds
            let ticks = AVAudioTime.hostTime(forSeconds: abs(shift))
            let host: UInt64
            if let last = stream.clock.lastHost {
                host = shift < 0 ? (last >= ticks ? last - ticks : 0) : last + ticks
            } else { host = 0 }
            let sample = stream.clock.expectedSample.map { $0 - stream.unemittedSeconds * rate }
            audioConsumer(microphone, tail, host, sample, stream.pendingConsumerFlags)
        }
        stream.unemittedSeconds = 0
        stream.pendingConsumerFlags.removeAll(keepingCapacity: true)
    }

    func boundary(_ reason: String) throws {
        guard !closed else { throw PipelineError.finished }
        try flush(local, microphone: true)
        try flush(remote, microphone: false)
        local.clock = StreamClock()
        remote.clock = StreamClock()
        epochMicFirstHost = nil
        epochSystemFirstHost = nil
        epochStartupResolved = false
        pendingMicStartup.removeAll(keepingCapacity: false)
        pendingSystemStartup.removeAll(keepingCapacity: false)
        for stream in [local, remote] {
            stream.reading.rms = 0
            stream.reading.peak = 0
            stream.reading.wave = []
        }
        let nowHost = mach_absolute_time()
        boundaryConsumer?(reason, nowHost)
        try archive?.event(["type": "boundary", "reason": reason, "host": nowHost])
    }

    func performance(_ values: [String: Double]) throws {
        guard !closed else { throw PipelineError.finished }
        try archive?.performance(values)
    }

    func recordDiagnostic(_ event: CaptureDiagnosticEvent) throws {
        guard !closed else { return }
        if event.kind == "startupQueue" {
            local.reading.startupPreservedFrames += event.details["preservedFrames"] as? UInt64 ?? 0
            local.reading.startupInvalidatedFrames += event.details["invalidatedFrames"] as? UInt64 ?? 0
            let lost = event.details["unexpectedLossFrames"] as? UInt64 ?? 0
            local.reading.startupUnexpectedLossFrames += lost
            if lost > 0 || (event.details["invalidatedFrames"] as? UInt64 ?? 0) > 0 {
                // Packet sequence/host-time gaps have their own count. A queue
                // loss may already have produced one of those observations.
                local.reading.startupQueueLossEvents += 1
                if !local.pendingConsumerFlags.contains("startupQueueLoss") {
                    local.pendingConsumerFlags.append("startupQueueLoss")
                }
            }
        }
        try archive?.recordDiagnostic(event)
    }

    func finish(_ reason: String, summary: SessionSummary? = nil) throws {
        guard !closed else { return }
        closed = true
        defer { archive?.unlock() }
        try flush(local, microphone: true)
        try flush(remote, microphone: false)
        var finalMic = mic
        var finalSystem = system
        var finalSummary = summary
        if var s = summary {
            finalMic.droppedFrames = s.mic.droppedFrames
            finalMic.occupancy = s.mic.occupancy
            finalMic.maxCallbackMS = s.mic.maxCallbackMS
            finalSystem.droppedFrames = s.system.droppedFrames
            finalSystem.occupancy = s.system.occupancy
            finalSystem.maxCallbackMS = s.system.maxCallbackMS
            s.mic = finalMic
            s.system = finalSystem
            finalSummary = s
        }
        try archive?.finish(reason: reason, mic: finalMic, system: finalSystem,
                            drift: driftMS, summary: finalSummary)
    }

    static func recoverInterruptedSessions(root: URL = sessionsRoot) throws -> [URL] {
        try SessionArchive.recover(root: root)
    }

    static func deleteSession(at directory: URL, root: URL = sessionsRoot) throws {
        try SessionArchive.delete(directory: directory, root: root)
    }
}

private final class StreamClock {
    var sequence: UInt64?
    var expectedSample: Double?
    var rate: Double?
    var channels: AVAudioChannelCount?
    var lastHost: UInt64?
    var previousFrames: UInt64 = 0
    private var anchor: UInt64?
    private var elapsedFrames: UInt64 = 0
    var measurement: (nominal: Double, error: Double)?

    func resetMeasurement() {
        anchor = nil
        measurement = nil
        elapsedFrames = 0
    }

    func update(host: UInt64, sample: Double?, frames: UInt64, rate: Double,
                channels: AVAudioChannelCount, sequence: UInt64) {
        self.sequence = sequence
        self.rate = rate
        self.channels = channels
        previousFrames = frames
        expectedSample = sample.map { $0 + Double(frames) }
        lastHost = host == 0 ? nil : host
        guard host != 0 else { return }
        if let anchor, host > anchor, elapsedFrames > 0 {
            let nominal = Double(elapsedFrames) / rate
            measurement = (nominal, AVAudioTime.seconds(forHostTime: host - anchor) - nominal)
        } else {
            anchor = host
        }
        elapsedFrames += frames
    }
}

private final class StreamProcessor {
    var unemittedSeconds = 0.0
    var pendingConsumerFlags: [String] = []
    var reading = StreamReading()
    var clock = StreamClock()
    private var converter: AVAudioConverter?
    private var cachedRate: Double = 0
    private var cachedSourceFormat: AVAudioFormat?
    private var monoBuffer: AVAudioPCMBuffer?
    private var resultBuffer: AVAudioPCMBuffer?
    private var binsBuffer: [Double] = []
    private let destination = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!

    static func valid(_ buffer: AVAudioPCMBuffer) -> Bool {
        let format = buffer.format
        return (1...65536).contains(buffer.frameLength) && (1...32).contains(format.channelCount)
            && (8000...384000).contains(format.sampleRate)
    }

    private func ensureScratch(rate: Double, frames: AVAudioFrameCount) throws -> (AVAudioFormat, AVAudioPCMBuffer, AVAudioPCMBuffer) {
        let source: AVAudioFormat
        if let cached = cachedSourceFormat, cachedRate == rate {
            source = cached
        } else {
            guard let created = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
                throw PipelineError.format
            }
            cachedSourceFormat = created
            cachedRate = rate
            monoBuffer = nil
            source = created
        }
        let mono: AVAudioPCMBuffer
        if let existing = monoBuffer, existing.frameCapacity >= frames {
            mono = existing
        } else {
            let cap = max(frames, 4096)
            guard let created = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: cap) else {
                throw PipelineError.format
            }
            monoBuffer = created
            mono = created
        }
        mono.frameLength = frames

        let neededResult = AVAudioFrameCount(ceil(Double(frames) * destination.sampleRate / rate)) + 512
        let result: AVAudioPCMBuffer
        if let existing = resultBuffer, existing.frameCapacity >= neededResult {
            result = existing
        } else {
            let cap = max(neededResult, 2048)
            guard let created = AVAudioPCMBuffer(pcmFormat: destination, frameCapacity: cap) else {
                throw PipelineError.conversion
            }
            resultBuffer = created
            result = created
        }
        result.frameLength = result.frameCapacity
        return (source, mono, result)
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        let rate = buffer.format.sampleRate
        let (source, mono, result) = try ensureScratch(rate: rate, frames: buffer.frameLength)
        guard let output = mono.floatChannelData?[0] else { throw PipelineError.format }
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        let stride = buffer.stride
        let binCount = min(frames, 80)
        if binsBuffer.count != binCount {
            binsBuffer = [Double](repeating: 0, count: binCount)
        }
        var clips: UInt64 = 0
        var squareSum = 0.0
        var peak = 0.0
        let invChannels = 1.0 / Double(channels)

        func processFloat32(_ pointers: UnsafePointer<UnsafeMutablePointer<Float>>) {
            if channels == 1 && stride == 1 {
                let p0 = pointers[0]
                for b in 0..<binCount {
                    let start = b * frames / binCount
                    let end = (b + 1) * frames / binCount
                    var binPeak = 0.0
                    var binAbs = 0.0
                    for i in start..<end {
                        let raw = Double(p0[i])
                        let sample: Double
                        if raw.isFinite {
                            if raw >= 1 || raw <= -1 { clips += 1 }
                            sample = raw > 1 ? 1 : (raw < -1 ? -1 : raw)
                        } else {
                            sample = 0
                        }
                        output[i] = Float(sample)
                        squareSum += sample * sample
                        let a = abs(sample)
                        if a > peak { peak = a }
                        if a >= binAbs { binAbs = a; binPeak = sample }
                    }
                    binsBuffer[b] = binPeak
                }
            } else if channels == 2 && stride == 2 {
                let base = pointers[0]
                for b in 0..<binCount {
                    let start = b * frames / binCount
                    let end = (b + 1) * frames / binCount
                    var binPeak = 0.0
                    var binAbs = 0.0
                    for i in start..<end {
                        let idx = i * 2
                        var sum = 0.0
                        let v0 = Double(base[idx])
                        if v0.isFinite {
                            sum += v0
                            if v0 >= 1 || v0 <= -1 { clips += 1 }
                        }
                        let v1 = Double(base[idx + 1])
                        if v1.isFinite {
                            sum += v1
                            if v1 >= 1 || v1 <= -1 { clips += 1 }
                        }
                        let avg = sum * 0.5
                        let sample = avg > 1 ? 1 : (avg < -1 ? -1 : avg)
                        output[i] = Float(sample)
                        squareSum += sample * sample
                        let a = abs(sample)
                        if a > peak { peak = a }
                        if a >= binAbs { binAbs = a; binPeak = sample }
                    }
                    binsBuffer[b] = binPeak
                }
            } else {
                for b in 0..<binCount {
                    let start = b * frames / binCount
                    let end = (b + 1) * frames / binCount
                    var binPeak = 0.0
                    var binAbs = 0.0
                    for i in start..<end {
                        var sum = 0.0
                        let idx = i * stride
                        for c in 0..<channels {
                            let value = Double(pointers[c][idx])
                            if value.isFinite {
                                sum += value
                                if value >= 1 || value <= -1 { clips += 1 }
                            }
                        }
                        let avg = sum * invChannels
                        let sample = avg > 1 ? 1 : (avg < -1 ? -1 : avg)
                        output[i] = Float(sample)
                        squareSum += sample * sample
                        let a = abs(sample)
                        if a > peak { peak = a }
                        if a >= binAbs { binAbs = a; binPeak = sample }
                    }
                    binsBuffer[b] = binPeak
                }
            }
        }

        func mixGeneric<T>(_ pointers: UnsafePointer<UnsafeMutablePointer<T>>, normalize: (T) -> Double, threshold: Double) {
            for b in 0..<binCount {
                let start = b * frames / binCount
                let end = (b + 1) * frames / binCount
                var binPeak = 0.0
                var binAbs = 0.0
                for i in start..<end {
                    var sum = 0.0
                    let idx = i * stride
                    for c in 0..<channels {
                        let value = normalize(pointers[c][idx])
                        if value.isFinite {
                            sum += value
                            if value >= threshold || value <= -1 { clips += 1 }
                        }
                    }
                    let avg = sum * invChannels
                    let sample = avg > 1 ? 1 : (avg < -1 ? -1 : avg)
                    output[i] = Float(sample)
                    squareSum += sample * sample
                    let a = abs(sample)
                    if a > peak { peak = a }
                    if a >= binAbs { binAbs = a; binPeak = sample }
                }
                binsBuffer[b] = binPeak
            }
        }

        switch buffer.format.commonFormat {
        case .pcmFormatFloat32:
            guard let pointers = buffer.floatChannelData else { throw PipelineError.format }
            processFloat32(pointers)
        case .pcmFormatInt16:
            guard let pointers = buffer.int16ChannelData else { throw PipelineError.format }
            mixGeneric(pointers, normalize: { Double($0) / 32768 }, threshold: 32767.0 / 32768)
        case .pcmFormatInt32:
            guard let pointers = buffer.int32ChannelData else { throw PipelineError.format }
            mixGeneric(pointers, normalize: { Double($0) / 2147483648 }, threshold: 2147483647.0 / 2147483648)
        default:
            throw PipelineError.format
        }
        reading.rate = rate
        reading.clips += clips
        reading.wave = binsBuffer
        reading.peak = peak
        reading.rms = sqrt(squareSum / Double(frames))

        if converter?.inputFormat != source {
            guard let newConverter = AVAudioConverter(from: source, to: destination) else { throw PipelineError.conversion }
            newConverter.primeMethod = .normal
            converter = newConverter
        }
        guard let converter else { throw PipelineError.conversion }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: result, error: &error) { _, status in
            status.pointee = supplied ? .noDataNow : .haveData
            if supplied { return nil }
            supplied = true
            return mono
        }
        if let error { throw error }
        guard status != .error, supplied else { throw PipelineError.conversion }
        return result
    }

    func endConversion() throws -> AVAudioPCMBuffer? {
        guard let active = converter else { return nil }
        defer { converter = nil }
        guard let tail = AVAudioPCMBuffer(pcmFormat: destination, frameCapacity: 1024) else { throw PipelineError.conversion }
        var error: NSError?
        let status = active.convert(to: tail, error: &error) { _, state in
            state.pointee = .endOfStream
            return nil
        }
        if let error { throw error }
        guard status != .error, tail.frameLength < tail.frameCapacity else { throw PipelineError.conversion }
        return tail
    }
}
