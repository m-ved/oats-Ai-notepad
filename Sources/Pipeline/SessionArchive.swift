import AVFoundation
import Darwin

private let files = FileManager.default
private let writeBufferThreshold = 16_384
private let writeFlushInterval: TimeInterval = 0.5

private func writeJSON(_ object: [String: Any], to url: URL) throws {
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
}

private func newFile(_ url: URL, contents: Data = Data()) throws -> FileHandle {
    guard files.createFile(atPath: url.path, contents: contents, attributes: [.posixPermissions: 0o600]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    return handle
}

// Each newline commits a complete JSON array element. Recovery truncates a
// torn last row and appends the closing bracket in place, even for long sessions.
private final class Journal {
    let handle: FileHandle
    private var first = true
    private var buffer = Data()
    private var lastFlush: TimeInterval = 0
    private var hasFlushedOnce = false
    private var failed = false

    init(directory: URL, name: String) throws {
        handle = try newFile(directory.appendingPathComponent(".\(name).journal"), contents: Data("[\n".utf8))
        buffer.reserveCapacity(writeBufferThreshold * 2)
    }

    deinit {
        if !failed && !buffer.isEmpty { try? handle.write(contentsOf: buffer) }
    }

    func markFailed() { failed = true }

    func add(_ row: [String: Any], flushImmediately: Bool = true) throws {
        if !first { buffer.append(44) }
        buffer.append(try JSONSerialization.data(withJSONObject: row))
        buffer.append(10)
        first = false
        if flushImmediately {
            try flush()
        } else {
            try flushIfNeeded()
        }
    }

    // Fast UTF-8 packet serializer avoiding per-packet ObjC dictionary bridging and JSONSerialization.
    func addPacket(stream: String, sequence: UInt64, host: UInt64, sample: Double?, frames: UInt64,
                   rate: Double, channels: UInt32, offset: UInt64, length: UInt64, flags: [String]) throws {
        var line = String()
        line.reserveCapacity(256)
        if !first { line.append(",") }
        line.append("{\"channels\":")
        line.append(String(channels))
        line.append(",\"flags\":[")
        for (idx, flag) in flags.enumerated() {
            if idx > 0 { line.append(",") }
            line.append("\"")
            line.append(flag)
            line.append("\"")
        }
        line.append("],\"frames\":")
        line.append(String(frames))
        line.append(",\"host\":")
        line.append(String(host))
        line.append(",\"rate\":")
        appendJSONNumber(rate, to: &line)
        line.append(",\"sequence\":")
        line.append(String(sequence))
        if let sample, sample.isFinite {
            line.append(",\"sourceSampleTime\":")
            appendJSONNumber(sample, to: &line)
        }
        line.append(",\"stream\":\"")
        line.append(stream)
        line.append("\",\"type\":\"packet\",\"wavFrameOffset\":")
        line.append(String(offset))
        line.append(",\"wavFrames\":")
        line.append(String(length))
        line.append("}\n")
        buffer.append(contentsOf: line.utf8)
        first = false
        try flushIfNeeded()
    }

    private func appendJSONNumber(_ value: Double, to out: inout String) {
        if value.rounded() == value && abs(value) < 9_007_199_254_740_992 {
            out.append(String(Int64(value)))
        } else {
            out.append(String(value))
        }
    }

    func flushIfNeeded() throws {
        let now = ProcessInfo.processInfo.systemUptime
        if !hasFlushedOnce || buffer.count >= writeBufferThreshold || now - lastFlush >= writeFlushInterval {
            try flush(now: now)
        }
    }

    func flush(now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
        lastFlush = now
        hasFlushedOnce = true
    }

    static func finalize(_ directory: URL, name: String) throws {
        let source = directory.appendingPathComponent(".\(name).journal")
        let final = directory.appendingPathComponent(name + ".json")
        if !files.fileExists(atPath: source.path) {
            if !files.fileExists(atPath: final.path) { try Data("[]\n".utf8).write(to: final, options: .atomic) }
            return
        }
        let file = try FileHandle(forUpdating: source)
        defer { try? file.close() }
        var end = try file.seekToEnd()
        if end >= 2 {
            try file.seek(toOffset: end - 2)
        }
        let suffix = try file.read(upToCount: 2)
        if suffix != Data("]\n".utf8) {
            var committed: UInt64 = 0
            while end > 0 {
                let width = min(end, 32768)
                let start = end - width
                try file.seek(toOffset: start)
                let block = try file.read(upToCount: Int(width)) ?? Data()
                if let newline = block.lastIndex(of: 10) {
                    committed = start + UInt64(newline - block.startIndex) + 1
                    break
                }
                end = start
            }
            try file.truncate(atOffset: committed)
            try file.seek(toOffset: committed)
            if committed == 0 { try file.write(contentsOf: Data("[\n".utf8)) }
            try file.write(contentsOf: Data("]\n".utf8))
        }
        try file.synchronize()
        try file.close()
        guard rename(source.path, final.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}

private final class WaveSink {
    let handle: FileHandle
    private var bytes: UInt64 = 0
    private var buffer = Data()
    private var lastFlush: TimeInterval = 0
    private var hasFlushedOnce = false
    private var failed = false
    static let limit = UInt64(UInt32.max) - 36

    init(url: URL) throws {
        handle = try newFile(url, contents: Self.header(0))
        buffer.reserveCapacity(writeBufferThreshold * 2)
    }

    deinit {
        if !failed && !buffer.isEmpty { try? handle.write(contentsOf: buffer) }
    }

    func markFailed() { failed = true }

    static func header(_ count: UInt32) -> Data {
        var data = Data("RIFF".utf8)
        func put<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        put(count + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16_000))
        put(UInt32(32_000)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(count)
        return data
    }

    func append(_ pcm: AVAudioPCMBuffer) throws {
        guard pcm.frameLength > 0 else { return }
        guard let samples = pcm.int16ChannelData?[0] else { throw PipelineError.format }
        let count = Int(pcm.frameLength) * 2
        guard bytes + UInt64(count) <= Self.limit else { throw PipelineError.size }
        samples.withMemoryRebound(to: UInt8.self, capacity: count) { raw in
            buffer.append(raw, count: count)
        }
        bytes += UInt64(count)
        let now = ProcessInfo.processInfo.systemUptime
        if !hasFlushedOnce || buffer.count >= writeBufferThreshold || now - lastFlush >= writeFlushInterval {
            try flush(now: now)
        }
    }

    func flush(now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
        lastFlush = now
        hasFlushedOnce = true
    }

    static func finalize(_ url: URL) throws {
        if !files.fileExists(atPath: url.path) {
            try newFile(url, contents: header(0)).close()
            return
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let bytes = min(size > 44 ? size - 44 : 0, limit) & ~1
        try handle.truncate(atOffset: bytes + 44)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: header(UInt32(bytes)))
        try handle.synchronize()
    }
}

private final class DirectoryLock {
    private var fd: Int32
    init?(_ url: URL) {
        fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            fd = -1
            return nil
        }
    }
    func release() {
        if fd >= 0 { close(fd); fd = -1 }
    }
    deinit { release() }
}

final class SessionArchive {
    let directory: URL
    private let lock: DirectoryLock
    private let mic: WaveSink
    private let system: WaveSink
    private let events: Journal
    private let metrics: Journal
    private var metadata: [String: Any]
    private var audioDiagnostics: [String: Any] = [:]
    private var routeChangeCount = 0
    private var reconfigureCount = 0
    private var nextDiskCheck: TimeInterval = 0
    private var firstHosts: [String: UInt64] = [:]
    private var writeFailure: Error?

    // A failed write may have committed only a prefix. Leave that tail alone
    // for recovery, even if the coordinator drains a final batch while stopping.
    private func write(_ operation: () throws -> Void) throws {
        if let writeFailure { throw writeFailure }
        do { try operation() } catch {
            writeFailure = error
            mic.markFailed()
            system.markFailed()
            events.markFailed()
            metrics.markFailed()
            throw error
        }
    }

    init(root: URL, input: String, application: String) throws {
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let lock = DirectoryLock(directory) else { throw PipelineError.unsafePath }
        self.lock = lock
        do {
            var timebase = mach_timebase_info_data_t()
            mach_timebase_info(&timebase)
            metadata = [
                "version": 1, "status": "open", "startedAt": ISO8601DateFormatter().string(from: Date()),
                "sessionHost": mach_absolute_time(), "hostTimeNumerator": timebase.numer, "hostTimeDenominator": timebase.denom,
                "input": input, "application": application, "outputRate": 16000, "outputChannels": 1,
                "outputEncoding": "signed PCM16 little endian", "scope": "selected audio process",
                "timeline": "WAVs concatenate accepted audio. Packet events retain native host ticks, source sample time and WAV frame offsets. Pre-roll reflects audio captured on one stream before the other stream starts and is distinct from dropped frames. Boundaries omit paused time."
            ]
            try writeJSON(metadata, to: directory.appendingPathComponent("session_metadata.json"))
            mic = try WaveSink(url: directory.appendingPathComponent("microphone.wav"))
            system = try WaveSink(url: directory.appendingPathComponent("system.wav"))
            events = try Journal(directory: directory, name: "events")
            metrics = try Journal(directory: directory, name: "performance_metrics")
            try checkDisk()
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    private func checkDisk() throws {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextDiskCheck {
            let capacity = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            if let capacity, capacity < 16 * 1024 * 1024 { throw PipelineError.capacity }
            nextDiskCheck = now + 1
        }
    }

    func append(_ buffer: AVAudioPCMBuffer, microphone: Bool) throws {
        try write {
            try checkDisk()
            try (microphone ? mic : system).append(buffer)
        }
    }

    func packet(stream: String, sequence: UInt64, host: UInt64, sample: Double?, frames: UInt64,
                rate: Double, channels: UInt32, offset: UInt64, length: UInt64, flags: [String]) throws {
        if firstHosts[stream] == nil, host != 0 { firstHosts[stream] = host }
        try write {
            try events.addPacket(stream: stream, sequence: sequence, host: host, sample: sample,
                                 frames: frames, rate: rate, channels: channels, offset: offset,
                                 length: length, flags: flags)
        }
    }

    func event(_ values: [String: Any]) throws {
        try write {
            try mic.flush()
            try system.flush()
            try events.add(values, flushImmediately: true)
        }
    }

    func recordDiagnostic(_ diagnostic: CaptureDiagnosticEvent) throws {
        if diagnostic.kind == "routeChange" { routeChangeCount += 1 }
        if diagnostic.kind == "reconfigure" { reconfigureCount += 1 }
        audioDiagnostics["lastStage"] = diagnostic.stage.rawValue
        audioDiagnostics["routeChangeCount"] = routeChangeCount
        audioDiagnostics["reconfigureCount"] = reconfigureCount
        for key in ["backend", "inputDevice", "inputTransport", "inputSampleRate", "inputChannels",
                    "outputDevice", "outputTransport", "outputSampleRate", "outputChannels",
                    "hardwareFormat", "tapFormat", "failedStage", "osStatus", "osStatusCode",
                    "technicalDetail", "involvesBluetooth", "protectsBluetoothPlayback"] {
            if let value = diagnostic.details[key] {
                audioDiagnostics[key] = value
            }
        }
        try event([
            "type": "audioDiagnostic",
            "stage": diagnostic.stage.rawValue,
            "kind": diagnostic.kind,
            "message": diagnostic.message,
            "host": diagnostic.hostTime,
            "details": diagnostic.details
        ])
    }

    func performance(_ values: [String: Double]) throws {
        try write {
            try mic.flush()
            try system.flush()
            try events.flush()
            try metrics.add(["host": mach_absolute_time(), "values": values.filter { $0.value.isFinite }],
                            flushImmediately: true)
        }
    }

    func unlock() { lock.release() }

    func finish(reason: String, mic: StreamReading, system: StreamReading, drift: Double?,
                summary: SessionSummary? = nil) throws {
        try event(["type": "finished", "host": mach_absolute_time(), "reason": reason])
        try write {
            try self.mic.flush()
            try self.system.flush()
            try events.flush()
            try metrics.flush()
        }
        for handle in [self.mic.handle, self.system.handle, events.handle, metrics.handle] {
            try handle.close()
        }
        try Self.finalizeFiles(directory)
        func streamInfo(_ reading: StreamReading) -> [String: Any] {
            [
                "inputFrames": reading.inputFrames,
                "wavFrames": reading.outputFrames,
                "clippedSamples": reading.clips,
                "droppedFrames": reading.droppedFrames,
                "startupPreservedFrames": reading.startupPreservedFrames,
                "unresolvedStartupFrames": reading.unresolvedStartupFrames,
                "startupInvalidatedFrames": reading.startupInvalidatedFrames,
                "startupUnexpectedLossFrames": reading.startupUnexpectedLossFrames,
                "startupQueueLossEvents": reading.startupQueueLossEvents,
                "discontinuities": reading.discontinuities,
                "duplicateBuffers": reading.duplicateBuffers,
                "preRollFrames": reading.preRollFrames,
                "preRollMS": reading.preRollMS,
                "maxCallbackMS": reading.maxCallbackMS
            ]
        }
        metadata["microphone"] = streamInfo(mic)
        metadata["system"] = streamInfo(system)
        metadata["firstHostByStream"] = firstHosts
        if let l = firstHosts["microphone"], let r = firstHosts["system"] {
            metadata["systemStartOffsetFromMicMS"] = AVAudioTime.seconds(forHostTime: max(r, l) - min(r, l)) * (r >= l ? 1000 : -1000)
        }
        if let drift, drift.isFinite { metadata["relativeDriftMS"] = drift }
        if let summary {
            var block: [String: Any] = [
                "activeSeconds": summary.activeSeconds,
                "micDroppedFrames": summary.mic.droppedFrames,
                "systemDroppedFrames": summary.system.droppedFrames,
                "micDiscontinuities": summary.mic.discontinuities,
                "systemDiscontinuities": summary.system.discontinuities,
                "micPreRollFrames": summary.mic.preRollFrames,
                "systemPreRollFrames": summary.system.preRollFrames,
                "micPreRollMS": summary.mic.preRollMS,
                "systemPreRollMS": summary.system.preRollMS,
                "micMaxCallbackMS": summary.mic.maxCallbackMS,
                "systemMaxCallbackMS": summary.system.maxCallbackMS,
                "peakBufferOccupancy": summary.peakBufferOccupancy,
                "telemetrySamples": summary.telemetry.sampleCount,
                "peakThermal": summary.telemetry.peakThermal
            ]
            if let v = summary.startupOffsetMS, v.isFinite { block["startupOffsetMS"] = v }
            if let v = summary.finalDriftMS, v.isFinite { block["finalDriftMS"] = v }
            if let v = summary.peakAbsDriftMS, v.isFinite { block["peakAbsDriftMS"] = v }
            if let v = summary.telemetry.cpuMeanPercent, v.isFinite { block["cpuMeanPercent"] = v }
            if let v = summary.telemetry.cpuPeakPercent, v.isFinite { block["cpuPeakPercent"] = v }
            if let v = summary.telemetry.footprintMeanMB, v.isFinite { block["footprintMeanMB"] = v }
            if let v = summary.telemetry.footprintPeakMB, v.isFinite { block["footprintPeakMB"] = v }
            metadata["summary"] = block
        }
        if !audioDiagnostics.isEmpty {
            metadata["audioDiagnostics"] = audioDiagnostics
        }
        metadata["status"] = "finalized"
        metadata["reason"] = reason
        metadata["endedAt"] = ISO8601DateFormatter().string(from: Date())
        metadata["endHost"] = mach_absolute_time()
        try writeJSON(metadata, to: directory.appendingPathComponent("session_metadata.json"))
    }

    private static func finalizeFiles(_ directory: URL) throws {
        for name in ["microphone.wav", "system.wav"] { try WaveSink.finalize(directory.appendingPathComponent(name)) }
        for name in ["events", "performance_metrics"] { try Journal.finalize(directory, name: name) }
    }

    private static func isSession(_ directory: URL, in root: URL) -> Bool {
        let url = directory.standardizedFileURL
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return UUID(uuidString: url.lastPathComponent) != nil
            && parent.path == root.resolvingSymlinksInPath().standardizedFileURL.path
            && values?.isDirectory == true && values?.isSymbolicLink != true
    }

    static func recover(root: URL) throws -> [URL] {
        guard files.fileExists(atPath: root.path) else { return [] }
        let children = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        var recovered: [URL] = []
        for url in children where isSession(url, in: root) {
            guard let lock = DirectoryLock(url) else { continue }
            defer { lock.release() }
            let manifest = url.appendingPathComponent("session_metadata.json")
            guard files.fileExists(atPath: manifest.path) else { continue }
            var info = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any] ?? [:]
            guard info["status"] as? String == "open" else { continue }
            try finalizeFiles(url)
            info["status"] = "interrupted"
            info["recoveredAt"] = ISO8601DateFormatter().string(from: Date())
            try writeJSON(info, to: manifest)
            recovered.append(url)
        }
        return recovered
    }

    static func delete(directory: URL, root: URL) throws {
        guard isSession(directory, in: root), let lock = DirectoryLock(directory) else { throw PipelineError.unsafePath }
        defer { lock.release() }
        try files.removeItem(at: directory)
    }
}
