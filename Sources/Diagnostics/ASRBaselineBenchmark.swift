#if ASR_BASELINE_BENCHMARK
import AVFoundation
import Darwin
import Foundation
import os

// Developer-only baseline runner. Ordinary app builds do not compile this entry point.
// Inference uses TranscriptionManager, WhisperKitProvider, AudioChunkScheduler and
// WindowedTranscriptionSession exactly as the shipping 0B.1 path does.

private struct ProbeError: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}

private struct SuiteManifest: Decodable {
    let suiteID: String
    let fixtures: [FixtureRecord]
}

private struct FixtureRecord: Decodable {
    let id: String
    let experiment: String
    let referenceTranscript: String?
    let language: String?
    let relativePath: String
    let checksumSHA256: String?
    let applicationRelativePath: String?
    let applicationChecksumSHA256: String?
    let applicationReferenceTranscript: String?
    let events: [FixtureEvent]?
    let role: String?
    let targetWord: String?
    let pairID: String?
    let boundarySeconds: Double?
}

private struct FixtureEvent: Decodable {
    let type: String
    let atSeconds: Double
    let resumeAfterSeconds: Double?
}

private struct Track {
    let name: String
    let data: Data
    var frames: Int { data.count / 2 }

    init(name: String, url: URL) throws {
        self.name = name
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: false)
        guard file.length > 0, file.processingFormat.channelCount == 1,
              file.processingFormat.sampleRate == 16000,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length))
        else { throw ProbeError("Fixture \(url.lastPathComponent) must be 16 kHz mono PCM.") }
        try file.read(into: buffer)
        data = Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2)
    }

    init(name: String, frames: Int) {
        self.name = name
        self.data = Data(count: max(0, frames) * 2)
    }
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
        var values = ["cpuMeanPct": (cpuTime() - cpuStart) * 100 / max(0.001, ProcessInfo.processInfo.systemUptime - start),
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
private enum ASRBaselineBenchmark {
    static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(Data(("ASR baseline: " + error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count >= 6 else {
            throw ProbeError("Usage: MeetingEngine <modelRoot> <benchmarkRoot> <modelFolder> <manifest> <outputJSON> [--experiments A,B] [--paced] [--resume]")
        }
        let modelRoot = URL(fileURLWithPath: args[1], isDirectory: true)
        let benchRoot = URL(fileURLWithPath: args[2], isDirectory: true)
        let modelFolder = args[3]
        let manifestURL = URL(fileURLWithPath: args[4])
        let outputURL = URL(fileURLWithPath: args[5])
        let paced = args.contains("--paced")
        let resume = args.contains("--resume")
        var experiments: Set<String>?
        if let idx = args.firstIndex(of: "--experiments"), idx + 1 < args.count {
            experiments = Set(args[idx + 1].split(separator: ",").map { String($0) })
        }

        let manifest = try JSONDecoder().decode(SuiteManifest.self, from: Data(contentsOf: manifestURL))
        var selected = manifest.fixtures
        if let experiments {
            selected = selected.filter { experiments.contains($0.experiment) }
        }

        var completed: [String: [String: Any]] = [:]
        var preserved: [[String: Any]] = []
        let selectedIDs = Set(selected.map(\.id))
        if resume, let existing = try? Data(contentsOf: outputURL),
           let obj = try JSONSerialization.jsonObject(with: existing) as? [String: Any],
           let rows = obj["fixtures"] as? [[String: Any]] {
            for row in rows {
                if let id = row["id"] as? String {
                    if selectedIDs.contains(id) {
                        completed[id] = row
                    } else {
                        preserved.append(row)
                    }
                }
            }
        }

        let models = try LocalWhisperModels.discover(in: modelRoot)
        guard let model = models.first(where: { $0.location?.lastPathComponent == modelFolder }) else {
            throw ProbeError("Selected model was not discovered.")
        }
        let manager = TranscriptionManager()
        let provider = WhisperKitProvider()
        await manager.register(provider: provider)
        let loadStart = ProcessInfo.processInfo.systemUptime
        try await manager.loadLocalModel(model)
        let loadSeconds = ProcessInfo.processInfo.systemUptime - loadStart

        var rows: [[String: Any]] = preserved + selected.compactMap { completed[$0.id] }
        for fixture in selected where completed[fixture.id] == nil {
            FileHandle.standardError.write(Data("Running \(fixture.id)\n".utf8))
            let row = try await runFixture(fixture, root: benchRoot, manager: manager, model: model, paced: paced)
            rows.append(row)
            try writeReport(outputURL, model: model, loadSeconds: loadSeconds, paced: paced,
                            suiteID: manifest.suiteID, rows: rows, complete: false)
        }
        await manager.unloadActiveModel()
        try writeReport(outputURL, model: model, loadSeconds: loadSeconds, paced: paced,
                        suiteID: manifest.suiteID, rows: rows, complete: true)
        print("MEETINGENGINE_ASR_BASELINE \(outputURL.path)")
    }

    static func runFixture(_ fixture: FixtureRecord, root: URL, manager: TranscriptionManager,
                           model: TranscriptionModel, paced: Bool) async throws -> [String: Any] {
        let mic = try Track(name: fixture.id, url: root.appendingPathComponent(fixture.relativePath))
        let app: Track
        if let rel = fixture.applicationRelativePath {
            app = try Track(name: fixture.id + "-app", url: root.appendingPathComponent(rel))
        } else if fixture.experiment == "E2" {
            // Mixed overlap lives on the application channel; microphone stays silent.
            app = mic
        } else {
            app = Track(name: "silence", frames: mic.frames)
        }
        let micTrack = fixture.experiment == "E2" ? Track(name: "silence", frames: app.frames) : mic

        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 48)
        let timeline = try await manager.startSession(meetingID: UUID(), scheduler: scheduler)
        let epoch = mach_absolute_time()
        scheduler.anchorIfNeeded(at: epoch)
        let begin = ProcessInfo.processInfo.systemUptime
        let poll = Task { () -> Double? in
            while !Task.isCancelled {
                if !(await timeline.snapshot().segments.isEmpty) {
                    return ProcessInfo.processInfo.systemUptime - begin
                }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            if !(await timeline.snapshot().segments.isEmpty) {
                return ProcessInfo.processInfo.systemUptime - begin
            }
            return nil
        }
        let sampler = Sampling()
        await sampler.begin()
        await sampler.tick()
        let monitor = Task {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled { await sampler.tick() }
            }
        }
        defer { monitor.cancel() }

        let size = 4000
        let endFrames = max(micTrack.frames, app.frames)
        var events = (fixture.events ?? []).sorted { $0.atSeconds < $1.atSeconds }
        var peakBacklog = 0
        var stoppedEarly = false
        var ingestCursor = 0
        var audioClock = 0.0

        func ingest(until frameLimit: Int) {
            let limit = min(frameLimit, endFrames)
            while ingestCursor < limit {
                let tick = ingestCursor
                for (track, stream) in [(micTrack, TranscriptionSourceStream.microphone), (app, .application)] {
                    guard tick < track.frames else { continue }
                    let stop = min(tick + size, track.frames, limit)
                    guard stop > tick else { continue }
                    let pcm = track.data.subdata(in: tick * 2..<stop * 2)
                    scheduler.ingestPCM16(stream: stream, pcm16Data: pcm, frameCount: stop - tick,
                                          hostTime: epoch + AVAudioTime.hostTime(forSeconds: Double(tick) / 16000),
                                          sampleTime: Double(tick))
                }
                ingestCursor = min(tick + size, limit)
                peakBacklog = max(peakBacklog, scheduler.allBackpressureMetrics().values.map(\.bufferedChunks).max() ?? 0)
            }
            audioClock = Double(ingestCursor) / 16000
        }

        while ingestCursor < endFrames {
            if let event = events.first, event.atSeconds <= Double(ingestCursor) / 16000 + 0.0001 {
                events.removeFirst()
                ingest(until: Int((event.atSeconds * 16000).rounded()))
                if event.type == "stop" {
                    stoppedEarly = true
                    break
                }
                if event.type == "transcriptionPause" || event.type == "recordingPause" {
                    let reason = event.type == "recordingPause" ? "Paused by user" : "Transcription paused by user"
                    scheduler.markBoundary(reason, pause: true)
                    let wait = event.resumeAfterSeconds ?? 5
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    scheduler.resume()
                    continue
                }
            }
            let nextEventFrame = events.first.map { Int(($0.atSeconds * 16000).rounded()) } ?? endFrames
            let stepEnd = min(endFrames, max(ingestCursor + size, min(nextEventFrame, ingestCursor + size)))
            ingest(until: min(endFrames, ingestCursor + size))
            if paced { try await Task.sleep(nanoseconds: 250_000_000) }
            _ = stepEnd
            _ = audioClock
        }

        let metrics = scheduler.allBackpressureMetrics()
        let errors = await manager.errorsByStream()
        let ingestEnded = ProcessInfo.processInfo.systemUptime
        let results = await manager.finishSession()
        let wall = ProcessInfo.processInfo.systemUptime - begin
        let finishFlushSeconds = ProcessInfo.processInfo.systemUptime - ingestEnded
        if (await timeline.snapshot().segments.isEmpty) == false {
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        poll.cancel()
        var firstPartial = await poll.value
        if firstPartial == nil, !(await timeline.snapshot().segments.isEmpty) {
            firstPartial = wall
        }
        monitor.cancel()
        await sampler.tick()
        let resources = await sampler.report()
        let snapshot = await timeline.snapshot()
        let finals = snapshot.segments.filter(\.isFinal)
        let micText = finals.filter { $0.sourceStream == .microphone }.map(\.text).joined(separator: " ")
        let appText = finals.filter { $0.sourceStream == .application }.map(\.text).joined(separator: " ")
        let drops = metrics.values.reduce(0) { $0 + $1.droppedChunks }
        let lost = metrics.values.reduce(0.0) { $0 + $1.lostCoverageSeconds }
        let audioSeconds = Double(endFrames) / 16000
        let reference = fixture.experiment == "E2"
            ? (fixture.referenceTranscript ?? "")
            : [fixture.referenceTranscript, fixture.applicationReferenceTranscript].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        let hypothesis = fixture.experiment == "E2" ? appText : [micText, appText].filter { !$0.isEmpty }.joined(separator: " ")
        let wer = reference.isEmpty ? nil : BenchmarkErrorRates.wordErrorRate(reference: reference, hypothesis: hypothesis)
        let cer = reference.isEmpty ? nil : BenchmarkErrorRates.characterErrorRate(reference: reference, hypothesis: hypothesis)

        var row: [String: Any] = [
            "id": fixture.id,
            "experiment": fixture.experiment,
            "paced": paced,
            "stoppedEarly": stoppedEarly,
            "audioSeconds": audioSeconds,
            "elapsedSeconds": wall,
            "realTimeFactor": audioSeconds > 0 ? wall / audioSeconds : NSNull(),
            "firstPartialSeconds": firstPartial as Any,
            "finalizationSeconds": wall,
            "finishFlushSeconds": finishFlushSeconds,
            "fixtureChecksumSHA256": fixture.checksumSHA256 as Any,
            "applicationChecksumSHA256": fixture.applicationChecksumSHA256 as Any,
            "microphoneHypothesis": micText,
            "applicationHypothesis": appText,
            "hypothesis": hypothesis,
            "reference": reference,
            "wordErrorRate": wer as Any,
            "characterErrorRate": cer as Any,
            "transcriptionDrops": drops,
            "lostCoverageSeconds": lost,
            "maxQueuedPerStream": peakBacklog,
            "resources": resources,
            "errors": errors.mapValues { $0 },
            "segments": finals.map {
                ["stream": $0.sourceStream.rawValue, "text": $0.text, "start": $0.startTime, "end": $0.endTime]
            },
            "partialsRemaining": snapshot.segments.filter { !$0.isFinal }.map(\.text),
            "discontinuities": snapshot.discontinuities.map { ["reason": $0.reason, "time": $0.timestampSeconds] }
        ]
        if let role = fixture.role { row["role"] = role }
        if let word = fixture.targetWord { row["targetWord"] = word }
        if let pair = fixture.pairID { row["pairID"] = pair }
        if let boundary = fixture.boundarySeconds { row["boundarySeconds"] = boundary }
        if results.count != 2 { row["warning"] = "Expected two source results." }
        return row
    }

    static func writeReport(_ url: URL, model: TranscriptionModel, loadSeconds: Double, paced: Bool,
                            suiteID: String, rows: [[String: Any]], complete: Bool) throws {
        let metadata = loadRunMetadata(near: url)
        let report: [String: Any] = [
            "suiteID": suiteID,
            "complete": complete,
            "modelID": model.id,
            "modelFolder": model.location?.lastPathComponent as Any,
            "loadSeconds": loadSeconds,
            "paced": paced,
            "decoder": [
                "language": "auto",
                "windowSeconds": 6,
                "partialSeconds": 2,
                "chunkDurationSeconds": 0.25,
                "maxBufferedChunksPerStream": 48,
                "wordTimestamps": false
            ],
            "gitCommit": metadata["gitCommit"] ?? gitCommit(),
            "swiftVersion": metadata["swiftVersion"] ?? "unknown",
            "hardware": hardware(),
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "whisperKit": "1.2.0",
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "fixtures": rows
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func loadRunMetadata(near url: URL) -> [String: String] {
        let metadataURL = url.deletingLastPathComponent().appendingPathComponent("run-metadata.json")
        guard let data = try? Data(contentsOf: metadataURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return [:]
        }
        return obj
    }

    static func gitCommit() -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = ["rev-parse", "HEAD"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return "unknown"
        }
    }

    static func hardware() -> [String: String] {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return [
            "model": String(cString: model),
            "memoryBytes": String(ProcessInfo.processInfo.physicalMemory),
            "cpuCount": String(ProcessInfo.processInfo.processorCount)
        ]
    }
}
#endif
