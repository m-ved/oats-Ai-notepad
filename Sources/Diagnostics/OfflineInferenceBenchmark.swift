#if OFFLINE_INFERENCE_BENCHMARK
import AVFoundation
import Darwin
import Foundation
import os

// Opt-in developer entry point. Ordinary builds use MeetingEngineApp.
private struct ProbeError: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}

private final class HTTPObserver: URLProtocol {
    static let requests = OSAllocatedUnfairLock(initialState: 0)
    override class func canInit(with request: URLRequest) -> Bool {
        guard let scheme = request.url?.scheme, ["http","https"].contains(scheme) else { return false }
        requests.withLock { $0 += 1 }
        return true
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

private struct Track {
    let name: String
    let data: Data
    var frames: Int { data.count / 2 }
    init(_ name: String, in fixtures: URL) throws {
        self.name = name
        let file = try AVAudioFile(forReading: fixtures.appendingPathComponent(name + ".wav"),
                                   commonFormat: .pcmFormatInt16, interleaved: false)
        guard file.length > 0, file.length <= 60 * 16000, file.processingFormat.channelCount == 1,
              file.processingFormat.sampleRate == 16000,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length))
        else { throw ProbeError("Fixture must contain up to one minute of 16 kHz mono PCM.") }
        try file.read(into: buffer)
        data = Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2)
    }
    init(_ name: String, data: Data) { self.name = name; self.data = data }
}

private actor Sampling {
    private var sampler = PerformanceSampler()
    private var sumMemory = 0.0, maxMemory = 0.0, maxCPU = 0.0
    private var count = 0, maxThermal = 0
    private var start = 0.0, cpuStart = 0.0
    private func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) * 1e-6
    }
    func begin() { start = ProcessInfo.processInfo.systemUptime; cpuStart = cpuTime(); _ = sampler.read() }
    func tick() {
        let reading = sampler.read()
        if let cpu = reading.cpu { maxCPU = max(cpu, maxCPU) }
        if let mb = reading.memory { sumMemory += mb; maxMemory = max(maxMemory, mb); count += 1 }
        maxThermal = max(maxThermal, ProcessInfo.processInfo.thermalState.rawValue)
    }
    func report() -> [String: Double] {
        var values = ["cpuMeanPct": (cpuTime() - cpuStart) * 100 / (ProcessInfo.processInfo.systemUptime - start),
                      "sampleCount": Double(count)]
        if count > 0 {
            values["cpuSamplePeakPct"] = maxCPU
            values["footprintMeanMB"] = sumMemory / Double(count)
            values["footprintSamplePeakMB"] = maxMemory
            values["peakThermal"] = Double(maxThermal)
        }
        return values
    }
}

@main
private enum OfflineInferenceBenchmark {
    static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(Data(("Offline probe: " + error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        guard CommandLine.arguments.count == 4 || CommandLine.arguments.count == 5 && CommandLine.arguments.last == "--restart" else { throw ProbeError("Expected model root, fixture directory and model folder name.") }
        let args = CommandLine.arguments
        let fixtures = URL(fileURLWithPath: args[2], isDirectory: true)
        // Both the socket denial and separate sandbox container are required, even for warm runs.
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ProbeError("Socket control could not start.") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(9).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let length = socklen_t(address.sin_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
        }
        let socketError = errno
        close(fd)
        guard result == -1, socketError == EPERM || socketError == EACCES,
              FileManager.default.homeDirectoryForCurrentUser.path.contains("/Containers/")
        else { throw ProbeError("App Sandbox did not demonstrate an isolated home and network denial.") }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cache) }
        for key in ["HF_HOME", "HF_HUB_CACHE", "XDG_CACHE_HOME", "HUGGINGFACE_HUB_CACHE"] {
            setenv(key, cache.path, 1)
        }
        guard URLProtocol.registerClass(HTTPObserver.self) else { throw ProbeError("Unable to attach HTTP observer.") }
        defer { URLProtocol.unregisterClass(HTTPObserver.self) }
        _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:9/offline-positive-control")!)
        guard HTTPObserver.requests.withLock({ count in let n = count; count = 0; return n }) > 0
        else { throw ProbeError("HTTP observer positive control failed.") }

        let root = URL(fileURLWithPath: args[1], isDirectory: true)
        let models = try LocalWhisperModels.discover(in: root)
        guard let model = models.first(where: { $0.location?.lastPathComponent == args[3] }) else {
            throw ProbeError("Selected model was not discovered.")
        }
        let manager = TranscriptionManager()
        let provider = WhisperKitProvider()
        await manager.register(provider: provider)
        let sampling = Sampling()
        await sampling.begin()
        let monitor = Task {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { await sampling.tick() }
            }
        }
        defer { monitor.cancel() }
        let now = { ProcessInfo.processInfo.systemUptime }
        var start = now()
        try await manager.loadLocalModel(model)
        let load = now() - start
        let english = try Track("english", in: fixtures), indian = try Track("indianEnglish", in: fixtures)
        let silence = Track("silence", data: Data(count: 16_000 * 12 * 2))
        var reports = [[String: Any]]()
        func compare(_ name: String, _ mic: Track, _ app: Track, paced: Bool = false) async throws {
            let item = try await pass(manager, title: name, mic: mic, app: app, paced: paced)
            reports.append(item)
        }
        try await compare("cold", english, indian)
        var windowComparisons = [[String: Any]]()
        if args.last != "--restart" {
            try await compare("warm", english, indian)
            try await compare("paced", english, indian, paced: true)
            try await compare("multilingual", Track("hindi", in: fixtures), Track("hinglish", in: fixtures))
            try await compare("fast-and-noisy", Track("fast", in: fixtures), noisy(english))
            try await compare("two-voices", Track("twoVoices", data: english.data + Data(count: 8000) + indian.data), silence)
            try await compare("silence", silence, silence)
            windowComparisons = try await compareWindows(provider, model: model, english: english)
        }
        let perf = await sampling.report()
        monitor.cancel()
        await manager.unloadActiveModel()
        try await Task.sleep(nanoseconds: 350_000_000)
        var sampler = PerformanceSampler()
        let postUnload = sampler.read().memory
        start = now()
        try await manager.loadLocalModel(model)
        let reload = now() - start
        await manager.unloadActiveModel()
        let attempts = HTTPObserver.requests.withLock { $0 }
        let cacheEmpty = try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty
        let report: [String:Any] = ["model": model.id, "sourceFolder": args[3], "loadSeconds": load,
            "reloadSeconds": reload, "postUnloadMB": postUnload as Any, "resources": perf, "passes": reports, "windows": windowComparisons,
            "urlRequestsObserved": attempts, "socketControlErrno": socketError, "emptyHFCache": cacheEmpty]
        let raw = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("MEETINGENGINE_OFFLINE_REPORT " + String(decoding: raw, as: UTF8.self))
        guard cacheEmpty else { throw ProbeError("Provider wrote to the isolated Hugging Face cache.") }
        guard attempts == 0 else { throw ProbeError("Observed HTTP requests during local inference.") }
    }

    static func compareWindows(_ provider: WhisperKitProvider, model: TranscriptionModel, english: Track) async throws -> [[String: Any]] {
        var trials = [[String: Any]]()
        let fixture = english.data + Data(count: 8000) + english.data
        let frames = fixture.count / 2
        for cap in [4.0, 6.0] {
            let config = TranscriptionConfiguration(meetingID: UUID(), sourceStream: .microphone, modelID: model.id)
            let session = WindowedTranscriptionSession(configuration: config, providerID: provider.id, windowSeconds: cap) {
                try await provider.decode(samples: $0, configuration: $1)
            }
            let begin = ProcessInfo.processInfo.systemUptime
            for i in stride(from: 0, to: frames, by: 4000) {
                let count = min(4000, frames - i)
                let pcm = fixture.subdata(in: i * 2..<(i + count) * 2)
                let samples = pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
                try await session.submit(.fromFloat32(samples, sequence: UInt64(i/4000), sourceStream: .microphone,
                                                     startTimeSeconds: Double(i)/16000))
            }
            let result = try await session.finish()
            trials.append(["windowCap": cap, "partialPrefix": 2, "elapsed": ProcessInfo.processInfo.systemUptime - begin,
                           "seconds": Double(frames)/16000, "text": result.segments.map(\.text).joined(separator:" ")])
        }
        return trials
    }

    static func noisy(_ input: Track) -> Track {
        var data = input.data
        var rng: UInt32 = 420
        data.withUnsafeMutableBytes { buffer in
            let values = buffer.bindMemory(to: Int16.self)
            for i in values.indices {
                rng = rng &* 1664525 &+ 1013904223
                let noise = Int(rng >> 16) / 16 - 2048
                values[i] = Int16(clamping: Int(values[i]) + noise)
            }
        }
        return Track("englishWithNoise", data: data)
    }

    static func pass(_ manager: TranscriptionManager, title: String, mic: Track, app: Track,
                     paced: Bool) async throws -> [String:Any] {
        let size = 4000
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 64)
        let timeline = try await manager.startSession(meetingID: UUID(), scheduler: scheduler)
        let epoch = mach_absolute_time(), begin = ProcessInfo.processInfo.systemUptime
        scheduler.anchorIfNeeded(at: epoch)
        let poll = Task { () -> (Double?, Double?) in
            while !Task.isCancelled {
                if await timeline.snapshot().segments.contains(where: { !$0.isFinal }) {
                    let latency = ProcessInfo.processInfo.systemUptime - begin
                    return (latency, await manager.lastInferenceSeconds)
                }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            return (nil, nil)
        }
        let runSampler = Sampling()
        await runSampler.begin()
        let resourceTask = Task {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { await runSampler.tick() }
            }
        }
        defer { resourceTask.cancel() }
        var peakBacklog = 0
        let appOffset = 12_000 // Simulate 750 ms of microphone pre-roll.
        let end = max(mic.frames, app.frames + appOffset)
        for tick in stride(from: 0, to: end, by: size) {
            for (track, stream, offset) in [(mic, TranscriptionSourceStream.microphone, 0), (app, .application, appOffset)] {
                let position = tick - offset
                guard position >= 0, position < track.frames else { continue }
                let stop = min(position + size, track.frames)
                let pcm = track.data.subdata(in: position * 2..<stop * 2)
                scheduler.ingestPCM16(stream: stream, pcm16Data: pcm, frameCount: stop - position,
                    hostTime: epoch + AVAudioTime.hostTime(forSeconds: Double(tick) / 16000),
                    sampleTime: Double(position))
            }
            peakBacklog = max(peakBacklog, scheduler.allBackpressureMetrics().values.map(\.bufferedChunks).max() ?? 0)
            if paced { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        let results = await manager.finishSession()
        let wall = ProcessInfo.processInfo.systemUptime - begin
        poll.cancel()
        let (partial, initialDecode) = await poll.value
        let runResources = await runSampler.report()
        let snapshot = await timeline.snapshot()
        let errors = await manager.errorsByStream()
        guard errors.isEmpty, results.count == 2 else { throw ProbeError("Incomplete dual inference: " + errors.values.joined(separator: ", ")) }
        let segments = snapshot.segments.filter(\.isFinal)
        if title == "silence", !segments.isEmpty { throw ProbeError("Silence produced transcript segments.") }
        guard !segments.contains(where: { $0.text == "[BLANK_AUDIO]" }) else { throw ProbeError("Non-speech marker escaped into transcript.") }
        if title == "cold" || title == "warm" || title == "paced" {
            guard Set(segments.map(\.sourceStream)).count == 2 else { throw ProbeError("Expected speech on each source.") }
        }
        let rows: [[String:Any]] = segments.map {
            ["stream": $0.sourceStream.rawValue, "text": $0.text, "start": $0.startTime, "end": $0.endTime]
        }
        return ["name": title, "micFixture": mic.name, "appFixture": app.name, "audioSpanSeconds": Double(end) / 16000,
                "micSeconds": Double(mic.frames) / 16000, "appSeconds": Double(app.frames) / 16000,
                "elapsed": wall, "firstPartialSeconds": partial as Any, "initialDecoderSeconds": initialDecode as Any,
                "runResources": runResources, "segments": rows, "maxQueuedPerStream": peakBacklog,
                "transcriptionDrops": scheduler.allBackpressureMetrics().values.reduce(0) { $0 + $1.droppedChunks }]
    }
}
#endif
