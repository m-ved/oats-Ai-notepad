import AVFoundation
import Foundation

/// The saved application channel and its position on the transcript timeline.
///
/// The WAV omits pauses and gaps, so its sample position is not meeting time. Packet records
/// hold the host clock for each stretch of audio, and transcript lines hold host clock and
/// meeting time together. Combining them places each sample on the transcript's timeline.
struct RecordedApplicationAudio {
    static let rate = 16_000.0
    let samples: [Float]

    private struct Run {
        let firstFrame: Int
        var endFrame: Int
        let meetingStart: Double
    }
    private var runs: [Run] = []

    init(directory: URL, segments: [TranscriptionSegment]) throws {
        let metadata = directory.appendingPathComponent("session_metadata.json")
        guard let info = try? JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any] else {
            throw SpeakerDiarizationError.recordingUnavailable
        }
        guard info["status"] as? String != "open" else { throw SpeakerDiarizationError.recordingInUse }
        guard let wave = try? Data(contentsOf: directory.appendingPathComponent("system.wav"), options: .mappedIfSafe) else {
            throw SpeakerDiarizationError.recordingUnavailable
        }
        samples = try Self.decode(wave)

        // One line can be displaced where the scheduler kept time increasing, hence the median.
        let anchors = segments.compactMap { segment -> Double? in
            guard let host = segment.sourceHostTime, host != 0 else { return nil }
            return AVAudioTime.seconds(forHostTime: host) - segment.startTime
        }.sorted()
        guard !anchors.isEmpty else { throw SpeakerDiarizationError.noTimingReference }
        runs = try Self.runs(directory.appendingPathComponent("events.json"), anchor: anchors[anchors.count / 2],
                             frames: samples.count)
        guard !runs.isEmpty else { throw SpeakerDiarizationError.noTimingReference }
    }

    /// Splits a stretch of the recording wherever capture paused or skipped.
    func meetingTimes(from start: Double, to end: Double) -> [ClosedRange<Double>] {
        let first = start * Self.rate, last = end * Self.rate
        return runs.compactMap { run in
            let from = max(first, Double(run.firstFrame)), to = min(last, Double(run.endFrame))
            guard to > from else { return nil }
            func time(_ frame: Double) -> Double { run.meetingStart + (frame - Double(run.firstFrame)) / Self.rate }
            return time(to) > 0 ? max(0, time(from))...time(to) : nil
        }
    }

    /// Accepts only the exact header SessionArchive writes.
    private static func decode(_ wave: Data) throws -> [Float] {
        func value<T: FixedWidthInteger>(_ offset: Int, _: T.Type) -> T {
            wave.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
        }
        guard wave.count > 44, wave.prefix(4) == Data("RIFF".utf8), wave[36..<40] == Data("data".utf8),
              value(20, UInt16.self) == 1, value(22, UInt16.self) == 1, value(24, UInt32.self) == 16_000,
              value(34, UInt16.self) == 16 else { throw SpeakerDiarizationError.unsupportedRecording }
        let count = min(Int(value(40, UInt32.self)), wave.count - 44) / 2
        guard count > 0 else { throw SpeakerDiarizationError.unsupportedRecording }
        return wave.withUnsafeBytes { raw in
            [Float](unsafeUninitializedCapacity: count) { output, initialized in
                for index in 0..<count {
                    let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: 44 + index * 2, as: Int16.self))
                    output.initializeElement(at: index, to: Float(sample) / 32_768)
                }
                initialized = count
            }
        }
    }

    private static func runs(_ journal: URL, anchor: Double, frames: Int) throws -> [Run] {
        guard let data = try? Data(contentsOf: journal, options: .mappedIfSafe) else {
            throw SpeakerDiarizationError.noTimingReference
        }
        let system = Data("\"stream\":\"system\"".utf8), packet = Data("\"type\":\"packet\"".utf8)
        var runs: [Run] = []
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            defer { start = end < data.endIndex ? data.index(after: end) : data.endIndex }
            var line = data[start..<end]
            if line.first == UInt8(ascii: ",") { line = line.dropFirst() }
            guard line.range(of: system) != nil, line.range(of: packet) != nil else { continue }
            guard let row = try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let host = (row["host"] as? NSNumber)?.uint64Value, host != 0,
                  let offset = row["wavFrameOffset"] as? Int, let length = row["wavFrames"] as? Int, length > 0,
                  offset < frames else { continue }
            let time = AVAudioTime.seconds(forHostTime: host) - anchor
            if let last = runs.last {
                // The converter emits a varying number of frames per packet. Only a shift larger
                // than that jitter marks missing time.
                let expected = last.meetingStart + Double(offset - last.firstFrame) / rate
                if abs(time - expected) < 0.05 {
                    runs[runs.count - 1].endFrame = min(frames, offset + length)
                    continue
                }
                // Frames flushed at a pause belong to the audio before it.
                runs[runs.count - 1].endFrame = min(offset, frames)
            }
            runs.append(Run(firstFrame: offset, endFrame: min(frames, offset + length), meetingStart: time))
        }
        if let last = runs.last, last.endFrame < frames { runs[runs.count - 1].endFrame = frames }
        return runs
    }
}
