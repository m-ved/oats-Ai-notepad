import AVFoundation
import XCTest
@testable import MeetingEngine

final class PipelineTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }
    private func session(_ save: Bool = false) throws -> AudioPipeline {
        try AudioPipeline(save: save, input: "Synthetic microphone", application: "Fixture process", root: root)
    }
    private func buffer(_ frames: Int, rate: Double = 16000, values: [Float] = [0.25], interleaved: Bool = false) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                                 channels: UInt32(values.count), interleaved: interleaved))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(max(1, frames))))
        buffer.frameLength = UInt32(frames)
        let pointers = try XCTUnwrap(buffer.floatChannelData)
        for (channel, level) in values.enumerated() {
            for frame in 0..<frames { pointers[channel][frame * buffer.stride] = level }
        }
        return buffer
    }
    private func packet(_ p: AudioPipeline, _ buffer: AVAudioPCMBuffer, _ mic: Bool = true,
                        seq: UInt64 = 0, seconds: Double = 1, sample: Double? = 0) throws {
        try p.consume(microphone: mic, buffer: buffer, host: AVAudioTime.hostTime(forSeconds: seconds),
                      sampleTime: sample, sequence: seq)
    }
    private func json<T>(_ url: URL, _ name: String, as type: T.Type) throws -> T {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathComponent(name))) as? T)
    }

    func testIndependentStereoMixPCM16WAVAndMetadata() throws {
        let p = try session(true)
        try packet(p, buffer(4800, rate: 48000, values: [0.25, 0.75], interleaved: true))
        try packet(p, buffer(1600, values: [-0.25]), false, seconds: 1.02)
        try p.performance(["cpu": 1.25])
        try p.finish("test stop")
        try p.finish("idempotent")
        let folder = try XCTUnwrap(p.directory)
        let mic = try AVAudioFile(forReading: folder.appendingPathComponent("microphone.wav"))
        let system = try AVAudioFile(forReading: folder.appendingPathComponent("system.wav"))
        for file in [mic,system] {
            XCTAssertEqual(file.fileFormat.commonFormat, .pcmFormatInt16)
            XCTAssertEqual(file.fileFormat.channelCount, 1)
            XCTAssertEqual(file.fileFormat.sampleRate, 16000)
            XCTAssertEqual(file.length, 1600, accuracy: 1)
        }
        for (file, expected) in [(mic, Float(0.5)), (system, Float(-0.25))] {
            let result = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1600))
            try file.read(into: result)
            XCTAssertEqual(try XCTUnwrap(result.floatChannelData?[0][800]), expected, accuracy: 0.0001)
        }
        let info = try json(folder, "session_metadata.json", as: [String: Any].self)
        XCTAssertEqual(info["status"] as? String, "finalized")
        XCTAssertEqual(try XCTUnwrap(info["systemStartOffsetFromMicMS"] as? Double), 20, accuracy: 0.001)
        let events = try json(folder, "events.json", as: [[String: Any]].self)
        XCTAssertEqual(events.compactMap { $0["stream"] as? String }, ["microphone","system"])
        XCTAssertEqual(events.first?["frames"] as? Int, 4800)
        XCTAssertEqual(events.first?["channels"] as? Int, 2)
        let metrics = try json(folder, "performance_metrics.json", as: [[String: Any]].self)
        XCTAssertEqual((metrics.first?["values"] as? [String: Double])?["cpu"], 1.25)
        XCTAssertThrowsError(try packet(p, buffer(16)))
        try AudioPipeline.deleteSession(at: folder, root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testClippingSilenceInvalidInputAndPrivacyDefault() throws {
        let p = try session()
        try packet(p, buffer(16, values: [1.2, -1.2]))
        XCTAssertEqual(p.mic.clips, 32)
        XCTAssertEqual(p.mic.rms, 0)
        XCTAssertEqual(p.mic.peak, 0)
        XCTAssertEqual(p.mic.wave, [Double](repeating: 0, count: 16))
        XCTAssertThrowsError(try packet(p, buffer(0), seq: 1))
        XCTAssertThrowsError(try packet(p, buffer(64, rate: 4000), seq: 1))
        XCTAssertNil(p.directory)
        try p.finish("test")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testContinuousResamplingVariablePacketSizes() throws {
        let p = try session()
        var position = 0
        for (index, size) in [64, 2048, 17, 1024, 333, 924, 4096, 314].enumerated() {
            try packet(p, buffer(size, rate: 44100), seq: UInt64(index),
                       seconds: 1 + Double(position) / 44100, sample: Double(position))
            position += size
        }
        try p.finish("test")
        XCTAssertEqual(p.mic.inputFrames, UInt64(position))
        XCTAssertEqual(Double(p.mic.outputFrames), Double(position) * 16000 / 44100, accuracy: 2)
        XCTAssertEqual(p.mic.discontinuities, 0)
    }

    func testTimingGapsDuplicatesBoundaryAndDrift() throws {
        let p = try session(true)
        let b = try buffer(160)
        for i in 0..<100 {
            try packet(p,b,seq:UInt64(i),seconds:1+Double(i)*0.01,sample:Double(i*160))
            try packet(p,b,false,seq:UInt64(i),seconds:1.02+Double(i)*0.010001,sample:Double(i*160))
        }
        XCTAssertEqual(try XCTUnwrap(p.driftMS), 0.099, accuracy: 0.001)
        try packet(p,b,seq:99,seconds:1.99,sample:15840)
        XCTAssertEqual(p.mic.duplicateBuffers, 1)
        XCTAssertEqual(p.mic.inputFrames, 16000)
        try packet(p,b,seq:102,seconds:2.02,sample:16320)
        XCTAssertEqual(p.mic.discontinuities, 1)
        XCTAssertNil(p.driftMS)
        try p.boundary("pause")
        XCTAssertTrue(p.mic.wave.isEmpty)
        try packet(p,b,seq:0,seconds:5,sample:0)
        try packet(p,b,false,seq:0,seconds:5.01,sample:0)
        try packet(p,b,seq:1,seconds:5.01,sample:160)
        try packet(p,b,false,seq:1,seconds:5.02,sample:160)
        XCTAssertEqual(try XCTUnwrap(p.driftMS), 0, accuracy: 0.001)
        try p.finish("test")
        let rows = try json(try XCTUnwrap(p.directory), "events.json", as: [[String: Any]].self)
        XCTAssertTrue(rows.contains { ($0["flags"] as? [String])?.contains("sampleTimeGap") == true })
        XCTAssertTrue(rows.contains { ($0["flags"] as? [String])?.contains("sequenceGap") == true })
        XCTAssertTrue(rows.contains { $0["reason"] as? String == "pause" })
    }

    func testInterruptedRecoveryPreservesCompletePacketsAndProtectsActiveSession() throws {
        var p: AudioPipeline? = try session(true)
        let folder = try XCTUnwrap(p?.directory)
        try packet(try XCTUnwrap(p), buffer(256))
        XCTAssertEqual(try AudioPipeline.recoverInterruptedSessions(root: root), [])
        XCTAssertThrowsError(try AudioPipeline.deleteSession(at: folder, root: root))
        p = nil
        let partial = try FileHandle(forWritingTo: folder.appendingPathComponent(".events.journal"))
        try partial.seekToEnd()
        try partial.write(contentsOf: Data(",{".utf8))
        try partial.close()
        XCTAssertEqual(try AudioPipeline.recoverInterruptedSessions(root: root).map { $0.resolvingSymlinksInPath().path }, [folder.resolvingSymlinksInPath().path])
        XCTAssertEqual(try AudioPipeline.recoverInterruptedSessions(root: root), [])
        let file = try AVAudioFile(forReading: folder.appendingPathComponent("microphone.wav"))
        XCTAssertEqual(file.length, 256)
        let events = try json(folder, "events.json", as: [[String: Any]].self)
        XCTAssertEqual(events.count, 1)
        let info = try json(folder, "session_metadata.json", as: [String: Any].self)
        XCTAssertEqual(info["status"] as? String, "interrupted")
        XCTAssertThrowsError(try AudioPipeline.deleteSession(at: root, root: root))
        try AudioPipeline.deleteSession(at: folder, root: root)
    }

    func testResamplingPreservesImpulsePositionAcrossPackets() throws {
        let p = try session(true)
        for i in 0..<8 {
            let b = try buffer(300, rate: 48000, values: [0])
            if i == 2 { b.floatChannelData?[0][120] = 1 }
            try packet(p, b, seq: UInt64(i), seconds: 1 + Double(i * 300) / 48000, sample: Double(i * 300))
        }
        try p.finish("impulse")
        let folder = try XCTUnwrap(p.directory)
        let wav = try AVAudioFile(forReading: folder.appendingPathComponent("microphone.wav"))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: wav.processingFormat, frameCapacity: 800))
        try wav.read(into: pcm)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(pcm.floatChannelData?[0]), count: Int(pcm.frameLength))
        XCTAssertEqual(samples.firstIndex(of: try XCTUnwrap(samples.max())), 240)
    }

    func testIntegerInputAndUnwritableStorage() throws {
        let p = try session()
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 2, interleaved: true))
        let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160))
        b.frameLength = 160
        let channels = try XCTUnwrap(b.int16ChannelData)
        for i in 0..<160 {
            channels[0][2 * i] = .max
            channels[1][2 * i] = .min
        }
        try packet(p, b)
        XCTAssertEqual(p.mic.clips, 320)
        XCTAssertEqual(p.mic.rms, 1.0 / 65536, accuracy: 1e-9)
        try p.finish("integers")
        try Data("This fixture is a file".utf8).write(to: root)
        XCTAssertThrowsError(try session(true))
        XCTAssertEqual(try String(contentsOf: root, encoding: .utf8), "This fixture is a file")
    }

    func testSyntheticThirtySecondDualStreamDiskBenchmark() throws {
        let frames = 480
        let packets = 3000
        let p = try session(true)
        let local = try buffer(frames, rate: 48000)
        let remote = try buffer(frames, rate: 48000, values: [0.0, 0.0], interleaved: true)
        for frame in 0..<frames {
            local.floatChannelData![0][frame] = Float(sin(Double(frame) * 2 * .pi * 3 / Double(frames)) * 0.5)
            for channel in 0..<2 {
                remote.floatChannelData![channel][frame * remote.stride] = Float(sin(Double(frame) * 2 * .pi * 7 / Double(frames)) * 0.25)
            }
        }
        let started = ProcessInfo.processInfo.systemUptime
        for i in 0..<packets {
            let t = 1 + Double(i) / 100
            try packet(p, local, seq: UInt64(i), seconds: t, sample: Double(i * frames))
            try packet(p, remote, false, seq: UInt64(i), seconds: t + 0.002, sample: Double(i * frames))
            if i % 100 == 0, let drift = p.driftMS { try p.performance(["relativeDriftMS": drift]) }
        }
        try p.finish("synthetic benchmark")
        let wall = ProcessInfo.processInfo.systemUptime - started
        let folder = try XCTUnwrap(p.directory)
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total = 0
        for url in urls { total += try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
        XCTAssertEqual(p.mic.outputFrames, 480000, accuracy: 1)
        XCTAssertEqual(p.system.outputFrames, 480000, accuracy: 1)
        XCTAssertEqual(p.mic.discontinuities + p.system.discontinuities, 0)
        XCTAssertEqual(try XCTUnwrap(p.driftMS), 0, accuracy: 0.001)
        let audioSeconds = Double(frames * packets) / 48000
        let wallText = String(format: "%.3f", wall)
        let speed = String(format: "%.2f", audioSeconds / wall)
        print("Synthetic dual capture: \(audioSeconds) audio s, \(wallText) wall s, \(speed)x realtime, \(total) archived bytes, \(Int(Double(total) / wall)) archived bytes/wall s, \(Int(Double(total) * 3600 / audioSeconds)) extrapolated bytes/audio hour")
    }

    func testStartupDelaysOnEitherStreamDistinguishPreRollOffsetAndDrift() throws {
        let frames = 512
        let rate = 48_000.0
        let step = Double(frames) / rate
        let local = try buffer(frames, rate: rate, values: [0.25])
        let remote = try buffer(frames, rate: rate, values: [0.2, 0.2], interleaved: true)

        for delayMS in [100.0, 2000.0, 3000.0] {
            for systemLeads in [true, false] {
                for drainTrailingFirst in [false, true] {
                    let p = try session(true)
                    let leadPackets = Int(round((delayMS / 1000.0) / step))
                    let exactDelay = Double(leadPackets) * step
                    let overlapPackets = 100
                    // Simulate +50 ppm clock drift on system relative to mic over overlap.
                    let sysDriftRate = 1.0 + 50e-6

                    func feedLead() throws {
                        for i in 0..<leadPackets {
                            let t = 1.0 + Double(i) * (systemLeads ? step * sysDriftRate : step)
                            try packet(p, systemLeads ? remote : local, !systemLeads,
                                       seq: UInt64(i), seconds: t, sample: Double(i * frames))
                        }
                    }

                    func feedOverlap() throws {
                        for j in 0..<overlapPackets {
                            let leadIdx = leadPackets + j
                            let tMic = 1.0 + (systemLeads ? exactDelay + Double(j) * step : Double(leadIdx) * step)
                            let tSys = 1.0 + (systemLeads ? Double(leadIdx) * step * sysDriftRate
                                                          : exactDelay + Double(j) * step * sysDriftRate)
                            if drainTrailingFirst {
                                try packet(p, systemLeads ? local : remote, systemLeads,
                                           seq: UInt64(j), seconds: systemLeads ? tMic : tSys, sample: Double(j * frames))
                                try packet(p, systemLeads ? remote : local, !systemLeads,
                                           seq: UInt64(leadIdx), seconds: systemLeads ? tSys : tMic, sample: Double(leadIdx * frames))
                            } else {
                                try packet(p, systemLeads ? remote : local, !systemLeads,
                                           seq: UInt64(leadIdx), seconds: systemLeads ? tSys : tMic, sample: Double(leadIdx * frames))
                                try packet(p, systemLeads ? local : remote, systemLeads,
                                           seq: UInt64(j), seconds: systemLeads ? tMic : tSys, sample: Double(j * frames))
                            }
                        }
                    }

                    if drainTrailingFirst {
                        // Trailing stream's first packet arrives before leading stream's backlog drains.
                        let tTrail0 = 1.0 + exactDelay
                        try packet(p, systemLeads ? local : remote, systemLeads,
                                   seq: 0, seconds: tTrail0, sample: 0)
                        try feedLead()
                        for j in 0..<overlapPackets {
                            let leadIdx = leadPackets + j
                            let tMic = 1.0 + (systemLeads ? exactDelay + Double(j) * step : Double(leadIdx) * step)
                            let tSys = 1.0 + (systemLeads ? Double(leadIdx) * step * sysDriftRate
                                                          : exactDelay + Double(j) * step * sysDriftRate)
                            try packet(p, systemLeads ? remote : local, !systemLeads,
                                       seq: UInt64(leadIdx), seconds: systemLeads ? tSys : tMic, sample: Double(leadIdx * frames))
                            if j > 0 {
                                try packet(p, systemLeads ? local : remote, systemLeads,
                                           seq: UInt64(j), seconds: systemLeads ? tMic : tSys, sample: Double(j * frames))
                            }
                        }
                    } else {
                        try feedLead()
                        try feedOverlap()
                    }

                    XCTAssertEqual(p.mic.discontinuities, 0)
                    XCTAssertEqual(p.system.discontinuities, 0)
                    let expectedOffsetMS = (systemLeads ? -exactDelay : exactDelay) * 1000.0
                    XCTAssertEqual(try XCTUnwrap(p.startupOffsetMS), expectedOffsetMS, accuracy: 0.5)
                    // The drifted final leading packet can straddle the other
                    // source's first host time. Only its early frames are pre-roll.
                    let lastPacketDelay = Double((leadPackets - 1) * frames) * (sysDriftRate - 1)
                    let overlappingFrames = systemLeads ? Int(lastPacketDelay.rounded()) : 0
                    let expectedPreRollFrames = UInt64(leadPackets * frames - overlappingFrames)
                    if systemLeads {
                        XCTAssertEqual(p.system.preRollFrames, expectedPreRollFrames)
                        XCTAssertEqual(p.mic.preRollFrames, 0)
                    } else {
                        XCTAssertEqual(p.mic.preRollFrames, expectedPreRollFrames)
                        XCTAssertEqual(p.system.preRollFrames, 0)
                    }
                    // Clock drift over ~1.056 s overlap at +50 ppm is ~+0.053 ms, completely separate from 100–3000 ms startup offset.
                    let expectedDriftMS = Double(overlapPackets - 1) * step * 50e-6 * 1000.0
                    XCTAssertEqual(try XCTUnwrap(p.driftMS), expectedDriftMS, accuracy: 0.01)

                    try p.finish("delay test")
                    let folder = try XCTUnwrap(p.directory)
                    let info = try json(folder, "session_metadata.json", as: [String: Any].self)
                    XCTAssertEqual(try XCTUnwrap(info["systemStartOffsetFromMicMS"] as? Double), expectedOffsetMS, accuracy: 0.5)
                    let sysMeta = try XCTUnwrap(info["system"] as? [String: Any])
                    let micMeta = try XCTUnwrap(info["microphone"] as? [String: Any])
                    XCTAssertEqual(sysMeta["preRollFrames"] as? Int, systemLeads ? Int(expectedPreRollFrames) : 0)
                    XCTAssertEqual(micMeta["preRollFrames"] as? Int, systemLeads ? 0 : Int(expectedPreRollFrames))
                    // Verify fast UTF-8 packet journal parses as valid JSON with all rows.
                    let events = try json(folder, "events.json", as: [[String: Any]].self)
                    let packetRows = events.filter { $0["type"] as? String == "packet" }
                    XCTAssertEqual(packetRows.count, leadPackets + 2 * overlapPackets)
                    try AudioPipeline.deleteSession(at: folder, root: root)
                }
            }
        }
    }

    func testBufferedPacketJournalFlushesAndParsesAllFieldVariants() throws {
        let p = try session(true)
        let b = try buffer(480, rate: 44_100, values: [0.1, -0.1], interleaved: true)
        for i in 0..<250 {
            let t = 1.0 + Double(i) * 480.0 / 44_100.0
            try packet(p, b, i % 2 == 0, seq: UInt64(i / 2), seconds: t, sample: i == 10 ? nil : Double((i / 2) * 480))
        }
        // Trigger a flag (sequenceGap) on microphone to verify non-empty flags array serialization.
        try packet(p, b, true, seq: 200, seconds: 5.0, sample: nil)
        try p.finish("buffered journal")
        let folder = try XCTUnwrap(p.directory)
        let events = try json(folder, "events.json", as: [[String: Any]].self)
        let packets = events.filter { $0["type"] as? String == "packet" }
        XCTAssertEqual(packets.count, 251)
        XCTAssertTrue(packets.contains { ($0["flags"] as? [String])?.contains("sequenceGap") == true })
        XCTAssertTrue(packets.contains { $0["sourceSampleTime"] == nil })
        XCTAssertTrue(packets.contains { ($0["rate"] as? Double) == 44_100 })
        try AudioPipeline.deleteSession(at: folder, root: root)
    }

    func testDynamicSampleRateAndChannelTransitionsProduceContinuous16kMonoWAV() throws {
        let p = try session(true)
        try p.recordDiagnostic(CaptureDiagnosticEvent(
            stage: .validateSources, kind: "stage",
            message: "Route inspection for Bluetooth microphone test",
            details: [
                "backend": MicrophoneBackendKind.auhal.rawValue,
                "inputDevice": "Synthetic AirPods Pro",
                "inputTransport": "Bluetooth",
                "inputSampleRate": 24_000.0,
                "inputChannels": 1,
                "outputDevice": "Synthetic AirPods Pro",
                "outputTransport": "Bluetooth",
                "outputSampleRate": 24_000.0,
                "outputChannels": 2
            ]
        ))

        // Exercise realistic native rates: 48 kHz -> 24 kHz (AirPods HFP) -> 16 kHz (mSBC)
        // -> 8 kHz (narrowband SCO) -> 44.1 kHz stereo (USB/wired) -> 48 kHz mono.
        let micSegments: [(rate: Double, frames: Int, values: [Float], interleaved: Bool, count: Int)] = [
            (48_000, 480, [0.25], false, 20),       // 0.20 s -> 3200 output frames
            (24_000, 480, [0.30], false, 20),       // 0.40 s -> 6400 output frames
            (16_000, 320, [0.35], false, 20),       // 0.40 s -> 6400 output frames
            (8_000,  160, [0.40], false, 20),       // 0.40 s -> 6400 output frames
            (44_100, 441, [0.20, 0.40], true, 20),  // 0.20 s -> 3200 output frames
            (48_000, 480, [0.50], false, 20)        // 0.20 s -> 3200 output frames
        ]
        var micSeq: UInt64 = 0
        var micTime = 1.0
        var expectedMicSeconds = 0.0
        for seg in micSegments {
            let pkt = try buffer(seg.frames, rate: seg.rate, values: seg.values, interleaved: seg.interleaved)
            var samplePos = 0.0
            for _ in 0..<seg.count {
                try packet(p, pkt, true, seq: micSeq, seconds: micTime, sample: samplePos)
                micSeq += 1
                let dt = Double(seg.frames) / seg.rate
                micTime += dt
                samplePos += Double(seg.frames)
                expectedMicSeconds += dt
            }
        }

        // System stream switches 48 kHz stereo -> 24 kHz stereo (Bluetooth HFP) -> 48 kHz stereo.
        let sysSegments: [(rate: Double, frames: Int, values: [Float], count: Int)] = [
            (48_000, 480, [0.15, 0.25], 25), // 0.25 s
            (24_000, 480, [0.20, 0.30], 25), // 0.50 s
            (48_000, 480, [0.10, 0.20], 25)  // 0.25 s
        ]
        var sysSeq: UInt64 = 0
        var sysTime = 1.01
        var expectedSysSeconds = 0.0
        for seg in sysSegments {
            let pkt = try buffer(seg.frames, rate: seg.rate, values: seg.values, interleaved: true)
            var samplePos = 0.0
            for _ in 0..<seg.count {
                try packet(p, pkt, false, seq: sysSeq, seconds: sysTime, sample: samplePos)
                sysSeq += 1
                let dt = Double(seg.frames) / seg.rate
                sysTime += dt
                samplePos += Double(seg.frames)
                expectedSysSeconds += dt
            }
        }

        try p.recordDiagnostic(CaptureDiagnosticEvent(
            stage: .liveReconfigure, kind: "reconfigure",
            message: "Simulated Bluetooth rate transition 48000 Hz -> 24000 Hz",
            details: ["stream": "system", "previousFormat": "48000 Hz, 2 ch", "newFormat": "24000 Hz, 2 ch"]
        ))
        try p.finish("dynamic rate test")

        let folder = try XCTUnwrap(p.directory)
        let micWAV = try AVAudioFile(forReading: folder.appendingPathComponent("microphone.wav"))
        let sysWAV = try AVAudioFile(forReading: folder.appendingPathComponent("system.wav"))
        for wav in [micWAV, sysWAV] {
            XCTAssertEqual(wav.fileFormat.commonFormat, .pcmFormatInt16)
            XCTAssertEqual(wav.fileFormat.sampleRate, 16_000)
            XCTAssertEqual(wav.fileFormat.channelCount, 1)
        }
        XCTAssertEqual(Double(micWAV.length), expectedMicSeconds * 16_000, accuracy: 32)
        XCTAssertEqual(Double(sysWAV.length), expectedSysSeconds * 16_000, accuracy: 32)
        XCTAssertEqual(p.mic.duplicateBuffers, 0)
        XCTAssertEqual(p.system.duplicateBuffers, 0)
        XCTAssertEqual(p.mic.discontinuities, 5)
        XCTAssertEqual(p.system.discontinuities, 2)

        let events = try json(folder, "events.json", as: [[String: Any]].self)
        let formatChanges = events.filter { ($0["flags"] as? [String])?.contains("formatChange") == true }
        XCTAssertEqual(formatChanges.count, 7)
        let diagEvents = events.filter { $0["type"] as? String == "audioDiagnostic" }
        XCTAssertEqual(diagEvents.count, 2)

        let meta = try json(folder, "session_metadata.json", as: [String: Any].self)
        let diagMeta = try XCTUnwrap(meta["audioDiagnostics"] as? [String: Any])
        XCTAssertEqual(diagMeta["backend"] as? String, MicrophoneBackendKind.auhal.rawValue)
        XCTAssertEqual(diagMeta["inputTransport"] as? String, "Bluetooth")
        XCTAssertEqual(diagMeta["reconfigureCount"] as? Int, 1)

        try AudioPipeline.deleteSession(at: folder, root: root)
    }
}
