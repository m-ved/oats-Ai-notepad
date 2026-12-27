#if ASR_OBSERVABILITY
import AVFoundation
import Foundation

// One process owns one fixture attempt. These hooks compile out of the shipping app.
actor BenchmarkMeter {
    static let shared = BenchmarkMeter()
    private let start = ProcessInfo.processInfo.systemUptime
    private var sampler = PerformanceSampler()
    private var phase = "Loading model"
    private var processed = [String: Int]()
    private var inflight = [String: Double]()
    private var lastInference: Double?
    private var cuts = [String: [Int]]()
    private var secondsBySource = [String: Double]()
    private var lastTime: Double?
    private var lastPosition = 0.0
    private var feedStart: Double?
    private var speed: Double?
    private var trackingCuts = false

    func configure(totals: [String: Double], boundary: Bool) {
        secondsBySource = totals
        trackingCuts = boundary
    }
    func setPhase(_ value: String) {
        phase = value
        if value == "Processing audio" { feedStart = ProcessInfo.processInfo.systemUptime }
    }
    func consumed(_ chunk: AudioChunk) {
        processed[chunk.sourceStream.rawValue, default: 0] += chunk.frameCount
    }
    func startedInference(_ stream: TranscriptionSourceStream) {
        inflight[stream.rawValue] = ProcessInfo.processInfo.systemUptime
    }
    func finishedInference(_ stream: TranscriptionSourceStream) {
        inflight.removeValue(forKey: stream.rawValue)
        lastInference = Date().timeIntervalSince1970
    }
    func cap(_ stream: TranscriptionSourceStream, frame: Int) {
        if trackingCuts { cuts[stream.rawValue, default: []].append(frame) }
    }
    func cutFrames() -> [String: [Int]] { cuts }
    func counts() -> [String: Int] { processed }

    func snapshot(to url: URL, scheduler: AudioChunkScheduler) throws {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - start
        let metrics = scheduler.allBackpressureMetrics()
        let total = secondsBySource.values.max() ?? 0
        let progress = secondsBySource.map { key, duration -> Double in
            let consumed = Double(processed[key, default: 0]) / 16000
            return consumed >= duration ? total : consumed
        }.min() ?? 0
        if let lastTime, now > lastTime, progress > lastPosition {
            let current = (progress - lastPosition) / (now - lastTime)
            speed = speed.map { 0.75 * $0 + 0.25 * current } ?? current
        }
        if progress != lastPosition || lastTime == nil { lastTime = now; lastPosition = progress }
        let age = inflight.values.min().map { now - $0 }
        var status = phase
        if phase == "Processing audio", age != nil { status = "Waiting for inference" }
        if let age, age > 30 { status = "Potentially stalled" }
        let sample = sampler.read()
        var row: [String: Any] = [
            "phase": status, "pid": ProcessInfo.processInfo.processIdentifier,
            "heartbeat": Date().timeIntervalSince1970, "elapsed": elapsed,
            "processed": progress, "total": total, "framesBySource": processed,
            "backlog": metrics.values.reduce(0) { $0 + $1.bufferedChunks },
            "queuedSeconds": metrics.values.reduce(0) { $0 + $1.bufferedSeconds },
            "drops": metrics.values.reduce(0) { $0 + $1.droppedChunks },
            "thermal": ProcessInfo.processInfo.thermalState.rawValue
        ]
        row["cpu"] = sample.cpu
        row["memoryMB"] = sample.memory
        row["lastInference"] = lastInference
        row["inferenceAge"] = age
        if let feedStart, progress > 0 { row["rtf"] = (now - feedStart) / progress }
        if let speed, speed > 0, phase == "Processing audio", progress < total {
            row["etaSeconds"] = (total - progress) / speed
            row["throughput"] = speed
        }
        try JSONSerialization.data(withJSONObject: row).write(to: url, options: .atomic)
    }
}

private struct ProbeJob: Decodable {
    struct Pause: Decodable { let start: Int; let end: Int; let kind: String }
    let modelRoot: String
    let model: String
    let tracks: [String: String]
    let pauses: [Pause]
    let stopFrame: Int?
    let boundary: Bool
    let paced: Bool
}

@main
private enum ObservedBenchmark {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
    static func run() async throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let job = try JSONDecoder().decode(ProbeJob.self, from: Data(contentsOf: dir.appendingPathComponent("job.json")))
        var pcm = [TranscriptionSourceStream: Data]()
        for stream in TranscriptionSourceStream.allCases {
            if let path = job.tracks[stream.rawValue] {
                pcm[stream] = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
            }
        }
        let total = min(job.stopFrame ?? Int.max, pcm.values.map { $0.count / 2 }.max() ?? 0)
        func submittedFrames(_ length: Int) -> Int {
            let end = min(length, total)
            return end - job.pauses.reduce(0) { $0 + max(0, min(end, $1.end) - min(end, $1.start)) }
        }
        let meter = BenchmarkMeter.shared
        let totals = Dictionary(uniqueKeysWithValues: pcm.map { ($0.key.rawValue, Double(submittedFrames($0.value.count / 2)) / 16000) })
        await meter.configure(totals: totals, boundary: job.boundary)
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 48)
        let progressURL = dir.appendingPathComponent("progress.json")
        try await meter.snapshot(to: progressURL, scheduler: scheduler)
        let heartbeat = Task {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                try await meter.snapshot(to: progressURL, scheduler: scheduler)
            }
        }
        defer { heartbeat.cancel() }
        let manager = TranscriptionManager()
        await manager.register(provider: WhisperKitProvider())
        let root = URL(fileURLWithPath: job.modelRoot)
        guard let model = try LocalWhisperModels.discover(in: root).first(where: { $0.location?.lastPathComponent == job.model }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try await manager.loadLocalModel(model)
        let timeline = try await manager.startSession(meetingID: UUID(), scheduler: scheduler)
        let epoch = mach_absolute_time()
        scheduler.anchorIfNeeded(at: epoch)
        await meter.setPhase("Processing audio")
        var frame = 0
        var pauses = job.pauses[...]
        var recordedFrames = [String: Int]()
        let clock = ContinuousClock()
        let started = clock.now
        while frame < total {
            let pause = pauses.first
            let host = epoch + AVAudioTime.hostTime(forSeconds: Double(frame) / 16000)
            if let pause, frame == pause.start {
                scheduler.markBoundary(pause.kind, hostTime: host, pause: true)
            }
            let paused = pause.map { frame >= $0.start && frame < $0.end } ?? false
            let edge = pause.map { paused ? $0.end : $0.start } ?? total
            let next = min(total, frame + 4000, edge)
            guard next > frame else { throw CocoaError(.fileReadCorruptFile) }
            for (stream, data) in pcm {
                let end = min(next, data.count / 2)
                guard end > frame else { continue }
                if !paused || pause?.kind == "transcriptionPause" {
                    recordedFrames[stream.rawValue, default: 0] += end - frame
                }
                if !paused {
                    scheduler.ingestPCM16(stream: stream, pcm16Data: data.subdata(in: frame*2..<end*2),
                        frameCount: end-frame, hostTime: host, sampleTime: Double(frame))
                }
            }
            frame = next
            if job.paced { try await clock.sleep(until: started.advanced(by: .seconds(Double(frame) / 16000))) }
            if let pause, frame == pause.end { scheduler.resume(); pauses = pauses.dropFirst() }
        }
        await meter.setPhase("Finalizing")
        let results = await manager.finishSession()
        let counts = await meter.counts()
        let segments = await timeline.snapshot().segments.filter(\.isFinal)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(segments))
        let errors = await manager.errorsByStream()
        let drops = scheduler.allBackpressureMetrics().values.reduce(0) { $0 + $1.droppedChunks }
        let ok = errors.isEmpty && results.count == 2 && drops == 0 && pcm.allSatisfy {
            counts[$0.key.rawValue, default: 0] == submittedFrames($0.value.count / 2)
        }
        let row: [String: Any] = ["segments": encoded, "capFrames": await meter.cutFrames(),
            "recordedFrames": recordedFrames, "consumedFrames": counts, "drops": drops, "valid": ok,
            "errors": Dictionary(uniqueKeysWithValues: errors.map { ($0.key.rawValue, $0.value) })]
        await manager.unloadActiveModel()
        await meter.setPhase(ok ? "Completed" : "Failed")
        try await meter.snapshot(to: progressURL, scheduler: scheduler)
        try JSONSerialization.data(withJSONObject: row).write(to: dir.appendingPathComponent("result.json"), options: .atomic)
    }
}
#endif
