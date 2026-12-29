import AppKit
import AVFoundation
import Combine
import Darwin
import Foundation
import SwiftUI

/// Runs PCM files through the app's live transcription with a real local model.
/// Usage: window-probe <plan.json>. The plan is written by run.py. Results go to its `output`.
///
/// `whole` reads each file in one pass. `file` feeds the live session as fast as it can. `live` feeds
/// both channels at the speed of speech through the app's own queue, manager and transcript view.
/// One binary runs every variant, so all of them share the same prepared model.

struct Plan: Decodable {
    struct Variant: Decodable {
        let name: String
        /// `app` takes every value from the app's own defaults.
        let engine: String
        var partialSeconds = 2.0, windowSeconds = 12.0, silenceSeconds = 0.5, preRollSeconds = 0.3, speechLevel = 0.002
        var unreadTail: Float = 0.5
        /// `timed` is the app's session with each decode timed and made this many times longer.
        var slowdown = 1.0
        /// One decode, half a minute in, takes this many seconds longer, as when the Mac is briefly busy.
        var stall = 0.0

        enum CodingKeys: CodingKey { case name, engine, partialSeconds, windowSeconds, silenceSeconds, preRollSeconds, speechLevel, unreadTail, slowdown, stall }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            engine = try c.decode(String.self, forKey: .engine)
            // A missing setting is an error, so a result can never silently use another value.
            guard engine == "current" else {
                if engine == "sixSecond" { unreadTail = try c.decode(Float.self, forKey: .unreadTail) }
                if engine == "timed" {
                    slowdown = try c.decode(Double.self, forKey: .slowdown)
                    stall = try c.decodeIfPresent(Double.self, forKey: .stall) ?? 0
                }
                return
            }
            partialSeconds = try c.decode(Double.self, forKey: .partialSeconds)
            windowSeconds = try c.decode(Double.self, forKey: .windowSeconds)
            silenceSeconds = try c.decode(Double.self, forKey: .silenceSeconds)
            preRollSeconds = try c.decode(Double.self, forKey: .preRollSeconds)
            speechLevel = try c.decode(Double.self, forKey: .speechLevel)
            unreadTail = try c.decode(Float.self, forKey: .unreadTail)
        }
    }
    struct Job: Decodable {
        let mode: String
        let variant: Variant
        let language: String
        let previews: Bool
        /// `live` takes pairs: application, microphone.
        let files: [String]
    }
    let model: String
    let output: String
    let jobs: [Job]
}

func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

/// Physical footprint in MB, the figure Activity Monitor shows.
func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

func processorSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

/// Everything measured during one job, in order.
final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [String: [[String: Any]]] = [:]
    func add(_ kind: String, _ row: [String: Any]) { lock.withLock { rows[kind, default: []].append(row) } }
    func take() -> [String: [[String: Any]]] { lock.withLock { defer { rows = [:] }; return rows } }
}

/// Lets one decode run at a time, in order of arrival, as the app's provider does.
actor Turn {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func take() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    private var began: Double?, stalled = false
    /// The extra wait for this decode: once, thirty seconds after the first.
    func stall(_ seconds: Double) -> Double {
        let first = began ?? uptime()
        began = first
        guard seconds > 0, !stalled, uptime() - first > 30 else { return 0 }
        stalled = true
        return seconds
    }
    func give() { if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() } }
}

/// The app's provider, with sessions built from a variant's settings and each decode timed.
final class VariantProvider: TranscriptionProvider, @unchecked Sendable {
    let whisper: WhisperKitProvider
    let variant: Plan.Variant
    let log: Log
    let previews: Bool
    private let turn = Turn()
    var id: String { whisper.id }
    var displayName: String { whisper.displayName }
    var capabilities: TranscriptionCapabilities {
        var value = whisper.capabilities
        value.supportsPartialResults = previews
        return value
    }
    var loadedModelID: String? { get async { await whisper.loadedModelID } }

    init(whisper: WhisperKitProvider, variant: Plan.Variant, previews: Bool, log: Log) {
        self.whisper = whisper
        self.variant = variant
        self.previews = previews
        self.log = log
    }
    func discoverModels() async -> [TranscriptionModel] { await whisper.discoverModels() }
    func loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws {
        if await whisper.loadedModelID != model.id { try await whisper.loadModel(model, offlineOnly: offlineOnly) }
    }
    func unloadModel() async {} // The next variant reuses it.
    func cleanup() async {}

    func makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession {
        let whisper = self.whisper, log = self.log
        let stream = configuration.sourceStream == .application ? "app" : "mic"
        let decode: @Sendable ([Float], TranscriptionConfiguration) async throws -> [DecodedSpeechSpan] = { audio, config in
            let start = uptime()
            let spans = try await whisper.decode(samples: audio, configuration: config)
            log.add("decodes", ["stream": stream, "start": start, "end": uptime(), "audio": Double(audio.count) / 16_000])
            return spans
        }
        let session: any TranscriptionSession
        switch variant.engine {
        case "app": session = try await whisper.makeSession(configuration: configuration)
        case "timed":
            let turn = self.turn, slowdown = variant.slowdown, stall = variant.stall
            session = WindowedTranscriptionSession(configuration: configuration, providerID: id) { audio, config in
                await turn.take()
                do {
                    let start = uptime(), extra = await turn.stall(stall)
                    if extra > 0 { try await Task.sleep(for: .seconds(extra)) }
                    let spans = try await whisper.decode(samples: audio, configuration: config)
                    if slowdown > 1 { try await Task.sleep(for: .seconds((uptime() - start) * (slowdown - 1))) }
                    log.add("decodes", ["stream": stream, "start": start, "end": uptime(), "audio": Double(audio.count) / 16_000])
                    await turn.give()
                    return spans
                } catch { await turn.give(); throw error }
            }
        case "sixSecond": session = SixSecondSession(configuration: configuration, providerID: id, decode: decode)
        case "current":
            session = LevelGatedSession(configuration: configuration, providerID: id,
                                                   partialSeconds: variant.partialSeconds, windowSeconds: variant.windowSeconds,
                                                   silenceSeconds: variant.silenceSeconds, preRollSeconds: variant.preRollSeconds,
                                                   speechLevel: variant.speechLevel, decode: decode)
        default: throw TranscriptionError.modelNotFound("Unknown engine \(variant.engine)")
        }
        return TimedSession(session, stream: stream, log: log)
    }
}

/// Records when audio reached the session and when text left it.
final class TimedSession: TranscriptionSession, @unchecked Sendable {
    private let inner: any TranscriptionSession
    private let stream: String
    private let log: Log
    let events: AsyncThrowingStream<TranscriptionEvent, Error>
    var id: UUID { inner.id }
    var configuration: TranscriptionConfiguration { inner.configuration }
    var inferenceTiming: InferenceTiming? { get async { await inner.inferenceTiming } }
    var unfinalizedAudioSeconds: Double? { get async { await inner.unfinalizedAudioSeconds } }

    init(_ inner: any TranscriptionSession, stream: String, log: Log) {
        self.inner = inner
        self.stream = stream
        self.log = log
        let source = inner.events
        events = AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await event in source {
                        switch event {
                        case .partial(let s): log.add("events", ["stream": stream, "at": uptime(), "id": s.id.uuidString, "final": false, "text": s.text, "end": s.endTime])
                        case .final(let s): log.add("events", ["stream": stream, "at": uptime(), "id": s.id.uuidString, "final": true, "text": s.text, "end": s.endTime])
                        default: break
                        }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
        }
    }
    func submit(_ chunk: AudioChunk) async throws {
        let start = uptime()
        try await inner.submit(chunk)
        let end = uptime()
        // Only a chunk that caused decoding takes this long.
        if end - start > 0.02 { log.add("submits", ["stream": stream, "start": start, "end": end, "through": chunk.endTimeSeconds]) }
    }
    func markDiscontinuity(_ reference: AudioDiscontinuityReference) async { await inner.markDiscontinuity(reference) }
    func finish() async throws -> TranscriptionResult { try await inner.finish() }
    func cancel() async { await inner.cancel() }
}

@main
enum WindowProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); exit(0) } catch {
                FileHandle.standardError.write(Data("Window probe: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    static func samples(_ path: String) throws -> [Float] {
        try Data(contentsOf: URL(fileURLWithPath: path)).withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).map { Float($0) / 32_768 }
        }
    }

    @MainActor static func run() async throws {
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let folder = URL(fileURLWithPath: plan.model, isDirectory: true)
        guard let model = try LocalWhisperModels.discover(in: folder.deletingLastPathComponent())
            .first(where: { $0.location?.lastPathComponent == folder.lastPathComponent }) else {
            throw TranscriptionError.modelNotFound(folder.lastPathComponent)
        }
        let log = Log()
        var whisper: WhisperKitProvider?
        var tail: Float?
        var results: [[String: Any]] = []
        for job in plan.jobs {
            // The app's own provider for `app`, so its default is what gets measured.
            let wanted: Float? = ["app", "timed"].contains(job.variant.engine) ? nil : job.variant.unreadTail
            var loading: Double?
            if whisper == nil || tail != wanted {
                await whisper?.unloadModel()
                let next = wanted.map { WhisperKitProvider(unreadTail: $0) } ?? WhisperKitProvider()
                let start = uptime()
                try await next.loadModel(model, offlineOnly: true)
                loading = uptime() - start
                whisper = next
                tail = wanted
            }
            let provider = VariantProvider(whisper: whisper!, variant: job.variant, previews: job.previews, log: log)
            FileHandle.standardError.write(Data("\(job.mode) \(job.variant.name) \(job.language)\n".utf8))
            _ = log.take()
            var rows: [[String: Any]] = []
            if job.mode == "live" {
                for pair in stride(from: 0, to: job.files.count - 1, by: 2) {
                    rows.append(try await live(job, provider, model, app: job.files[pair], mic: job.files[pair + 1], log))
                }
            } else {
                for file in job.files { rows.append(try await read(job, provider, model, file, log)) }
            }
            var result: [String: Any] = ["mode": job.mode, "variant": job.variant.name, "language": job.language,
                                         "previews": job.previews, "files": rows]
            if let loading { result["modelLoadSeconds"] = loading }
            results.append(result)
            // Written after every job, so an interrupted run keeps what it finished.
            try JSONSerialization.data(withJSONObject: ["model": model.id, "jobs": results], options: [.sortedKeys])
                .write(to: URL(fileURLWithPath: plan.output), options: .atomic)
        }
        await whisper?.unloadModel()
    }

    static func rows(_ segments: [TranscriptionSegment]) -> [[String: Any]] {
        segments.map { ["stream": $0.sourceStream == .application ? "app" : "mic", "start": $0.startTime, "end": $0.endTime,
                        "text": $0.text, "language": $0.detectedLanguage?.code ?? "", "id": $0.id.uuidString] }
    }

    static func read(_ job: Plan.Job, _ provider: VariantProvider, _ model: TranscriptionModel, _ file: String, _ log: Log) async throws -> [String: Any] {
        let audio = try samples(file)
        let config = TranscriptionConfiguration(meetingID: UUID(), sourceStream: .application, modelID: model.id,
                                                language: job.language == "auto" ? .auto : TranscriptionLanguage(code: job.language, displayName: job.language),
                                                enablePartialResults: job.previews)
        let memory = Task.detached { () -> Double in
            var peak = footprint()
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)); peak = max(peak, footprint()) }
            return peak
        }
        var row: [String: Any] = ["file": file, "seconds": Double(audio.count) / 16_000]
        let start = uptime()
        if job.mode == "whole" {
            let spans = try await provider.whisper.decode(samples: audio, configuration: config)
            row["lines"] = spans.map { ["start": $0.start, "end": $0.end, "text": $0.text, "language": $0.language ?? ""] as [String: Any] }
            row["text"] = spans.map(\.text).joined(separator: " ")
        } else {
            let session = try await provider.makeSession(configuration: config)
            let drain = Task { for try await _ in session.events {} }
            for (index, offset) in stride(from: 0, to: audio.count, by: 4000).enumerated() {
                try await session.submit(.fromFloat32(Array(audio[offset..<min(offset + 4000, audio.count)]), sequence: UInt64(index),
                                                      sourceStream: .application, startTimeSeconds: Double(offset) / 16_000))
            }
            let result = try await session.finish()
            _ = try? await drain.value
            row["lines"] = rows(result.segments)
            row["text"] = result.segments.map(\.text).joined(separator: " ")
        }
        row["processingSeconds"] = uptime() - start
        memory.cancel()
        row["peakMemoryMB"] = await memory.value
        let measured = log.take()
        for (key, value) in measured { row[key] = value }
        return row
    }

    /// The app's transcript view in a window that is never shown. Each change is laid out and drawn
    /// into a bitmap before its time is taken. The display's own refresh is not included.
    @MainActor static func live(_ job: Plan.Job, _ provider: VariantProvider, _ model: TranscriptionModel,
                                app: String, mic: String, _ log: Log) async throws -> [String: Any] {
        let tracks = try [app, mic].map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        let workspace = TranscriptWorkspace(provider: provider, discover: { _ in [model] })
        workspace.enabled = true
        workspace.selectFolder(model.location!)
        while workspace.loading { try await Task.sleep(for: .milliseconds(20)) }
        workspace.load()
        while workspace.loading { try await Task.sleep(for: .milliseconds(20)) }
        guard workspace.loadedID == model.id else { throw TranscriptionError.modelNotFound(workspace.modelStatus) }

        let host = NSHostingView(rootView: TranscriptSection(workspace: workspace, configurable: false, recording: true,
                                                             togglePause: {}, livePresentation: true).padding().frame(width: 620, height: 640))
        host.frame = NSRect(x: 0, y: 0, width: 620, height: 640)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        var bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        var shown: [UUID: TranscriptionSegment] = [:]
        let updates = workspace.$segments.dropFirst().sink { segments in
            // Published before the value is stored, so draw on the next turn of the main loop.
            DispatchQueue.main.async {
                let start = uptime()
                host.layoutSubtreeIfNeeded()
                bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let end = uptime()
                let changed = segments.filter { shown[$0.id] != $0 }
                shown = Dictionary(uniqueKeysWithValues: segments.map { ($0.id, $0) })
                guard !changed.isEmpty else { return }
                log.add("updates", ["at": end, "draw": end - start, "lines": segments.count, "changed": changed.map {
                    ["id": $0.id.uuidString, "stream": $0.sourceStream == .application ? "app" : "mic", "final": $0.isFinal,
                     "start": $0.startTime, "end": $0.endTime, "text": $0.text] as [String: Any] }])
            }
        }
        guard let queue = workspace.begin(UUID()) else { throw TranscriptionError.sessionClosed }
        let origin = mach_absolute_time(), zero = uptime(), processor = processorSeconds()
        queue.anchorIfNeeded(at: origin)
        let block = 400 // 25 ms, how often the app collects captured audio
        let count = max(tracks[0].count, tracks[1].count) / 2 / block
        // A block is delivered when its last sample would have been captured.
        let feeder = Thread {
            for index in 0..<count {
                let due = zero + Double(index + 1) * 0.025
                let wait = due - uptime()
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                for (track, stream) in zip(tracks, [TranscriptionSourceStream.application, .microphone]) {
                    let from = index * block * 2
                    let pcm = from + block * 2 <= track.count ? track.subdata(in: from..<(from + block * 2)) : Data(count: block * 2)
                    queue.ingestPCM16(stream: stream, pcm16Data: pcm, frameCount: block,
                                      hostTime: origin + AVAudioTime.hostTime(forSeconds: Double(index) * 0.025))
                }
                let late = uptime() - due
                if late > 0.05 { log.add("late", ["index": index, "seconds": late]) }
            }
            log.add("fed", ["at": uptime(), "blocks": count])
        }
        feeder.qualityOfService = .userInitiated
        feeder.start()
        let total = Double(count) * 0.025
        while uptime() < zero + total + 0.1 {
            let counts = queue.allBackpressureMetrics()
            log.add("samples", ["at": uptime() - zero, "memoryMB": footprint(), "cpuSeconds": processorSeconds() - processor,
                                "queuedApp": counts[.application]!.bufferedSeconds, "queuedMic": counts[.microphone]!.bufferedSeconds,
                                "lost": counts.values.reduce(0) { $0 + $1.lostCoverageSeconds }])
            try await Task.sleep(for: .seconds(1))
        }
        let stopped = uptime()
        workspace.finish()
        await workspace.awaitFinalization()
        let finishing = uptime() - stopped
        try await Task.sleep(for: .milliseconds(100))
        updates.cancel()
        let counts = queue.allBackpressureMetrics()
        var row: [String: Any] = [
            "app": app, "mic": mic, "seconds": total, "zero": zero, "finishSeconds": finishing, "status": workspace.status,
            "lines": rows(workspace.segments), "framesFed": count * block,
            "queue": counts.reduce(into: [String: Any]()) { output, item in
                output[item.key == .application ? "app" : "mic"] = [
                    "enqueued": item.value.enqueuedChunks, "delivered": item.value.deliveredChunks, "dropped": item.value.droppedChunks,
                    "stillQueued": item.value.bufferedChunks, "lostSeconds": item.value.lostCoverageSeconds]
            }]
        for (key, value) in log.take() { row[key] = value }
        if let folder = ProcessInfo.processInfo.environment["PROBE_PICTURES"], let png = bitmap.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("live-\(job.variant.name).png"))
        }
        window.contentView = nil
        return row
    }
}
