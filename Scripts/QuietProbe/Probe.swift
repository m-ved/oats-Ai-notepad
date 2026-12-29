import AppKit
import Darwin
import Foundation
import WhisperKit

/// Runs recordings through the live session with one part changed at a time.
/// Usage: quiet-probe <plan.json>, written by run.py. The text and measurements go to its `output`.
struct Plan: Decodable {
    struct Job: Decodable {
        let name: String
        /// "app" is the app's own live session, with previews on. "whole" is no live session: one full pass.
        let gate: String
        var minimum: Double?, maximum: Double?, multiple: Double?, hold: Double?, confidence: Double?, gateGain: Bool?
        let preRollSeconds: Double, silenceSeconds: Double, windowSeconds: Double, leadSeconds: Double
        /// With `minimum`, `maximum` and `multiple` on an open gate, a pause may end a window this long or longer.
        var leastSeconds: Double?
        /// Raise quiet windows to this RMS before recognition. Zero leaves them alone.
        let gainTarget: Double
        let language: String?
        /// What automatic detection may choose from. Nil allows every language.
        var detectable: [String]?
        /// For the app's session: previews, on unless set, and the tail that is not read twice, the app's own unless set.
        var previews: Bool?, unreadTail: Float?
        let files: [String]
    }
    let model: String, output: String
    let jobs: [Job]
}

func processorSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

final class Decodes: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [[Double]] = []
    func add(_ seconds: Double, _ took: Double) { lock.withLock { rows.append([seconds, took]) } }
    var all: [[Double]] { lock.withLock { rows } }
}

@main
enum QuietProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); exit(0) } catch {
                FileHandle.standardError.write(Data("Quiet probe: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    static func gate(_ job: Plan.Job) throws -> any ExperimentGate {
        switch job.gate {
        case "level": return LevelGate(minimum: job.minimum!, maximum: job.maximum!, multiple: job.multiple!, hold: job.hold)
        case "open": return OpenGate(pauses: job.leastSeconds.map { _ in LevelGate(minimum: job.minimum!, maximum: job.maximum!, multiple: job.multiple!) })
        case "sound": return try SoundGate(confidence: job.confidence!, gain: job.gateGain!)
        default: throw TranscriptionError.modelNotFound("Unknown gate \(job.gate)")
        }
    }

    static func louder(_ samples: [Float], to target: Double) -> [Float] {
        guard target > 0, !samples.isEmpty else { return samples }
        // The level of the louder tenth, so that pauses do not count, and never clipped.
        let blocks = stride(from: 0, to: samples.count, by: 800).map { start -> Float in
            let part = samples[start..<min(start + 800, samples.count)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
        }.sorted()
        let level = blocks[blocks.count * 9 / 10], peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let factor = max(1, min(Float(target) / max(level, 1e-5), 0.95 / max(peak, 1e-5), 30))
        return factor == 1 ? samples : samples.map { $0 * factor }
    }

    @MainActor static func run() async throws {
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let folder = URL(fileURLWithPath: plan.model, isDirectory: true)
        guard let model = try LocalWhisperModels.discover(in: folder.deletingLastPathComponent())
            .first(where: { $0.location?.lastPathComponent == folder.lastPathComponent }) else {
            throw TranscriptionError.modelNotFound(folder.lastPathComponent)
        }
        let whisper = plan.jobs[0].unreadTail.map { WhisperKitProvider(unreadTail: $0) } ?? WhisperKitProvider(detectable: plan.jobs[0].detectable.map(Set.init)) // run.py sends one job at a time
        try await whisper.loadModel(model, offlineOnly: true)
        var results: [[String: Any]] = []
        for job in plan.jobs {
            FileHandle.standardError.write(Data("\(job.name)\n".utf8))
            var rows: [[String: Any]] = []
            for file in job.files {
                let audio = try Data(contentsOf: URL(fileURLWithPath: file))
                let config = TranscriptionConfiguration(meetingID: UUID(), sourceStream: .microphone, modelID: model.id,
                                                        language: job.language.map { TranscriptionLanguage(code: $0, displayName: $0) } ?? .auto,
                                                        enablePartialResults: job.gate == "app" && job.previews ?? true)
                let decodes = Decodes()
                let decode: @Sendable ([Float], TranscriptionConfiguration) async throws -> [DecodedSpeechSpan] = { samples, config in
                    let start = ProcessInfo.processInfo.systemUptime
                    let spans = try await whisper.decode(samples: louder(samples, to: job.gainTarget), configuration: config)
                    decodes.add(Double(samples.count) / 16_000, ProcessInfo.processInfo.systemUptime - start)
                    return spans
                }
                let session: any TranscriptionSession = job.gate == "app" || job.gate == "whole"
                    ? WindowedTranscriptionSession(configuration: config, providerID: "probe", decode: decode)
                    : ExperimentSession(configuration: config, providerID: "probe", windowSeconds: job.windowSeconds, silenceSeconds: job.silenceSeconds,
                                        preRollSeconds: job.preRollSeconds, gate: try gate(job), leadSeconds: job.leadSeconds,
                                        leastSeconds: job.leastSeconds ?? 0, decode: decode)
                if job.gate == "whole" {
                    let start = ProcessInfo.processInfo.systemUptime, processor = processorSeconds()
                    let spans = try await decode(audio.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32_768 } }, config)
                    rows.append(["file": file, "seconds": Double(audio.count) / 32_000, "text": spans.map(\.text).joined(separator: " "),
                                 "lines": spans.map { ["start": $0.start, "end": $0.end, "text": $0.text, "language": $0.language ?? ""] as [String: Any] },
                                 "kept": String(repeating: "1", count: (audio.count + 7999) / 8000), "decodes": decodes.all, "memoryMB": footprint(),
                                 "processingSeconds": ProcessInfo.processInfo.systemUptime - start, "cpuSeconds": processorSeconds() - processor])
                    continue
                }
                let drain = Task { for try await _ in session.events {} }
                let start = ProcessInfo.processInfo.systemUptime, processor = processorSeconds()
                var kept: [Bool] = [] // per quarter second: did it reach the recognizer, not counting lead-in
                for (index, offset) in stride(from: 0, to: audio.count, by: 8000).enumerated() {
                    let pcm = audio.subdata(in: offset..<min(offset + 8000, audio.count))
                    let samples = pcm.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32_768 } }
                    let before = await session.unfinalizedAudioSeconds ?? 0
                    let count = decodes.all.count
                    try await session.submit(.fromFloat32(samples, sequence: UInt64(index), sourceStream: .microphone,
                                                          startTimeSeconds: Double(offset) / 32_000))
                    let after = await session.unfinalizedAudioSeconds ?? 0
                    kept.append(before > 0 || after > 0 || decodes.all.count > count)
                }
                let result = try await session.finish()
                _ = try? await drain.value
                rows.append(["file": file, "seconds": Double(audio.count) / 32_000, "text": result.segments.map(\.text).joined(separator: " "),
                             "lines": result.segments.map { ["start": $0.startTime, "end": $0.endTime, "text": $0.text, "language": $0.detectedLanguage?.code ?? ""] as [String: Any] },
                             "kept": kept.map { $0 ? "1" : "0" }.joined(), "decodes": decodes.all, "memoryMB": footprint(),
                             "processingSeconds": ProcessInfo.processInfo.systemUptime - start, "cpuSeconds": processorSeconds() - processor])
            }
            results.append(["name": job.name, "files": rows])
            try JSONSerialization.data(withJSONObject: ["model": model.id, "jobs": results], options: [.sortedKeys])
                .write(to: URL(fileURLWithPath: plan.output), options: .atomic)
        }
        await whisper.unloadModel()
    }
}
