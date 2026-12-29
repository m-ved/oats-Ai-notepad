import Darwin
import Foundation

/// Runs the same adapter the app would use. Usage: probe <model folder> [<file.pcm>...]
/// Exit 2 means the model files are absent or altered. There is no download path.
@main
enum Probe {
    private struct Result: Codable {
        let file: String
        let turns: [SpeakerTurn]
        let audioSeconds: Double
        let seconds: Double
        let cpuSeconds: Double
        /// Highest footprint of this process so far, including the audio it holds.
        let peakMB: Double
    }
    private struct Report: Codable {
        let model: String
        let loadSeconds: Double
        let results: [Result]
    }

    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 2 else { fail("Usage: probe <model folder> [<file.pcm>...]", 64) }
        let folder = URL(fileURLWithPath: args[1], isDirectory: true)
        do { try LocalSpeakerModels.verify(folder) } catch { fail(error.localizedDescription, 2) }
        guard args.count > 2 else { fail("Model files verified.", 0) }
        do {
            // Benchmark experiments only. The defaults are what the app would use.
            let environment = ProcessInfo.processInfo.environment
            let provider = SpeakerKitProvider(threshold: environment["SPEAKER_THRESHOLD"].flatMap(Float.init))
            let count = environment["SPEAKER_COUNT"].flatMap(Int.init)
            var clock = ProcessInfo.processInfo.systemUptime
            try await provider.load(from: folder)
            let load = ProcessInfo.processInfo.systemUptime - clock
            var results: [Result] = []
            for path in args.dropFirst(2) {
                let data = try Data(contentsOf: URL(fileURLWithPath: path))
                let samples = data.withUnsafeBytes { raw in
                    raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32_768 }
                }
                let cpu = usage().cpu
                clock = ProcessInfo.processInfo.systemUptime
                let turns = try await provider.diarize(samples, speakers: count) { _ in }
                let seconds = ProcessInfo.processInfo.systemUptime - clock
                let after = usage()
                results.append(Result(file: path, turns: turns, audioSeconds: Double(samples.count) / 16_000,
                                      seconds: seconds, cpuSeconds: after.cpu - cpu, peakMB: after.peakMB))
            }
            await provider.unload()
            let report = Report(model: provider.modelID, loadSeconds: load, results: results)
            FileHandle.standardOutput.write(try JSONEncoder().encode(report))
        } catch { fail("Speaker inference failed: \(error)", 1) }
    }

    private static func usage() -> (cpu: Double, peakMB: Double) {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        var times = rusage()
        getrusage(RUSAGE_SELF, &times)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return (seconds(times.ru_utime) + seconds(times.ru_stime),
                status == 0 ? Double(info.ri_lifetime_max_phys_footprint) / 1e6 : .nan)
    }

    private static func fail(_ message: String, _ code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }
}
