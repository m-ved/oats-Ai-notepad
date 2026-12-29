import AVFoundation
import CaptureRing
import Combine
import XCTest
@testable import MeetingEngine

private final class SyntheticCapture: CaptureSource {
    var starts = 0
    var stops = 0
    let disconnect: Bool
    init(disconnect: Bool = false) { self.disconnect = disconnect }
    func start(input: UInt32, process: AppChoice) throws { starts += 1 }
    func stop() { stops += 1 }
    func drain(_ consume: (Bool, AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void) throws {
        if disconnect, stops == 0 { throw CaptureError("Simulated device disconnection") }
    }
    func stats(microphone: Bool) -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double) { (0, 0, 0) }
}

/// Ring-backed synthetic capture source for testing startup delays, real ring drops,
/// pause/resume counter preservation, and live UI isolation without touching real audio hardware.
private final class RingBackedCapture: CaptureSource {
    private var micRing: OpaquePointer?
    private var sysRing: OpaquePointer?
    private var lastMicStats: (UInt64, Double, Double) = (0, 0, 0)
    private var lastSysStats: (UInt64, Double, Double) = (0, 0, 0)
    private var active = false
    private let micFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private let sysFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
    private let micPkt: AVAudioPCMBuffer
    private let sysPkt: AVAudioPCMBuffer
    private let drainMic: AVAudioPCMBuffer
    private let drainSys: AVAudioPCMBuffer
    private let packetCapacity: UInt32
    private let frameCapacity: UInt32
    private let startupLeadStream: Bool? // true = mic leads, false = system leads
    private let startupDelayMS: Double
    private let overflowPacketsOnStart: Int
    private var micSeqCount = 0
    private var sysSeqCount = 0
    private var baseTimeSeconds = 1.0
    var steadyPacketsPerDrain = 2

    init(packetCapacity: UInt32 = UInt32(ring_slot_count),
         frameCapacity: UInt32 = 240_000,
         startupLeadStream: Bool? = nil,
         startupDelayMS: Double = 0,
         overflowPacketsOnStart: Int = 0) {
        self.packetCapacity = packetCapacity
        self.frameCapacity = frameCapacity
        self.startupLeadStream = startupLeadStream
        self.startupDelayMS = startupDelayMS
        self.overflowPacketsOnStart = overflowPacketsOnStart
        micPkt = AVAudioPCMBuffer(pcmFormat: micFmt, frameCapacity: 512)!
        micPkt.frameLength = 512
        sysPkt = AVAudioPCMBuffer(pcmFormat: sysFmt, frameCapacity: 512)!
        sysPkt.frameLength = 512
        for f in 0..<512 {
            micPkt.floatChannelData![0][f] = 0.2
            sysPkt.floatChannelData![0][f * 2] = 0.3
            sysPkt.floatChannelData![0][f * 2 + 1] = 0.3
        }
        drainMic = AVAudioPCMBuffer(pcmFormat: micFmt, frameCapacity: UInt32(ring_frame_capacity))!
        drainSys = AVAudioPCMBuffer(pcmFormat: sysFmt, frameCapacity: UInt32(ring_frame_capacity))!
    }

    func start(input: UInt32, process: AppChoice) throws {
        if let r = micRing { ring_destroy(r) }
        if let r = sysRing { ring_destroy(r) }
        micRing = ring_create_with_capacity(1, 4, 1, packetCapacity, frameCapacity)
        sysRing = ring_create_with_capacity(1, 8, 2, packetCapacity, frameCapacity)
        lastMicStats = (0, 0, 0)
        lastSysStats = (0, 0, 0)
        micSeqCount = 0
        sysSeqCount = 0
        baseTimeSeconds += 10.0
        active = true
        let step = 512.0 / 48_000.0
        // Simulate packets written by the first-started stream while the second stream initializes.
        if let leadIsMic = startupLeadStream, startupDelayMS > 0 {
            let leadCount = Int(round((startupDelayMS / 1000.0) / step))
            for i in 0..<leadCount {
                writePacket(mic: leadIsMic, seconds: baseTimeSeconds + Double(i) * step, sample: Double(i * 512))
            }
        }
        // Optionally force real ring overflow on the system stream to verify actual loss preservation.
        if overflowPacketsOnStart > 0 {
            for i in 0..<overflowPacketsOnStart {
                writePacket(mic: false, seconds: baseTimeSeconds + Double(i) * step, sample: Double(i * 512))
            }
        }
    }

    private func writePacket(mic: Bool, seconds: Double, sample: Double) {
        guard let ring = mic ? micRing : sysRing else { return }
        let pkt = mic ? micPkt : sysPkt
        var stamp = AudioTimeStamp()
        stamp.mFlags = [.hostTimeValid, .sampleTimeValid]
        stamp.mHostTime = AVAudioTime.hostTime(forSeconds: seconds)
        stamp.mSampleTime = sample
        ring_write(ring, pkt.audioBufferList, 512, &stamp, mach_absolute_time())
        if mic { micSeqCount += 1 } else { sysSeqCount += 1 }
    }

    func stop() { active = false }

    deinit {
        if let r = micRing { ring_destroy(r) }
        if let r = sysRing { ring_destroy(r) }
    }

    func drain(_ consume: (Bool, AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void) throws {
        defer {
            if !active {
                lastMicStats = stats(microphone: true)
                lastSysStats = stats(microphone: false)
                if let r = micRing { ring_destroy(r); micRing = nil }
                if let r = sysRing { ring_destroy(r); sysRing = nil }
            }
        }
        let limit = active ? 128 : Int(packetCapacity)
        func drainOne(_ ring: OpaquePointer?, _ buf: AVAudioPCMBuffer, _ isMic: Bool) throws {
            guard let ring else { return }
            for _ in 0..<limit {
                var rp = RingPacket()
                buf.frameLength = buf.frameCapacity
                guard ring_read(ring, buf.mutableAudioBufferList, &rp) else { break }
                buf.frameLength = rp.frames
                try consume(isMic, buf, rp.time.mHostTime, rp.time.mSampleTime, rp.sequence)
            }
        }
        try drainOne(micRing, drainMic, true)
        try drainOne(sysRing, drainSys, false)
        let step = 512.0 / 48_000.0
        if active && steadyPacketsPerDrain > 0 {
            let leadOffset = startupLeadStream != nil ? Double(Int(round((startupDelayMS / 1000.0) / step))) * step : 0
            for _ in 0..<steadyPacketsPerDrain {
                let micTime = baseTimeSeconds + (startupLeadStream == false ? leadOffset : 0) + Double(micSeqCount) * step
                let sysTime = baseTimeSeconds + (startupLeadStream == true ? leadOffset : 0) + Double(sysSeqCount) * step
                writePacket(mic: true, seconds: micTime, sample: Double(micSeqCount * 512))
                writePacket(mic: false, seconds: sysTime, sample: Double(sysSeqCount * 512))
            }
        }
    }

    func stats(microphone: Bool) -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double) {
        guard let ring = microphone ? micRing : sysRing else {
            return microphone ? lastMicStats : lastSysStats
        }
        return (ring_drops(ring), ring_occupancy(ring),
                AVAudioTime.seconds(forHostTime: ring_max_ticks(ring)) * 1_000)
    }
}

@MainActor
final class SessionTests: XCTestCase {
    private func fixture(_ status: AVAuthorizationStatus, capture: CaptureSource, transcript: TranscriptWorkspace? = nil,
                         request: @escaping () async -> Bool = { false }) -> SessionController {
        let inputs = [InputChoice(id: 1, name: "Fixture")]
        let apps = [AppChoice(id: 2, name: "Fixture app", objectID: 3)]
        let session = SessionController(permissions: PermissionManager(status: { status }, request: request),
                                       hardware: capture, monitor: false, transcript: transcript,
                                       listInputs: { inputs }, listApplications: { apps })
        session.inputs = inputs
        session.applications = apps
        session.input = 1
        session.process = 2
        return session
    }

    private func waitFor(_ state: SessionPhase, _ session: SessionController) async throws {
        for _ in 0..<400 {
            if session.phase == state { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Expected \(state), reached \(session.phase): \(session.message)")
    }

    func testConsentDenialAndDuplicateStart() async throws {
        let capture = SyntheticCapture()
        let session = fixture(.denied, capture: capture)
        session.start()
        XCTAssertEqual(session.phase, .idle)
        session.consent = true
        session.start()
        session.start()
        try await waitFor(.failed, session)
        XCTAssertEqual(capture.starts, 0)
        XCTAssertFalse(session.consent)
    }

    func testCancelWhilePermissionPending() async throws {
        let capture = SyntheticCapture()
        var callback: CheckedContinuation<Bool, Never>?
        let session = fixture(.notDetermined, capture: capture) {
            await withCheckedContinuation { callback = $0 }
        }
        session.consent = true
        session.start()
        while callback == nil { await Task.yield() }
        session.stop()
        callback?.resume(returning: true)
        try await waitFor(.completed, session)
        XCTAssertEqual(capture.starts, 0)
    }

    func testDisconnectStopsBothSourcesAndAllowsFinalization() async throws {
        let capture = SyntheticCapture(disconnect: true)
        let session = fixture(.authorized, capture: capture)
        session.consent = true
        session.start()
        try await waitFor(.interrupted, session)
        XCTAssertTrue(session.message.contains("disconnection"))
        session.stop()
        try await waitFor(.completed, session)
        XCTAssertEqual(capture.starts, 1)
        XCTAssertEqual(capture.stops, 1)
        XCTAssertNil(session.directory)
    }

    func testRepeatedControlsAndQuitReleaseResources() async throws {
        let capture = SyntheticCapture()
        let session = fixture(.authorized, capture: capture)
        session.consent = true
        session.start()
        session.start()
        try await waitFor(.recording, session)
        session.pause()
        session.pause()
        XCTAssertEqual(session.phase, .paused)
        session.shutdown()
        XCTAssertEqual(capture.starts, 1)
        XCTAssertEqual(capture.stops, 1)
    }

    func testWorkerPauseResumeCreatesDistinctCaptureRuns() throws {
        let q = DispatchQueue(label: "fixture.worker")
        let capture = SyntheticCapture()
        let worker = RecordingWorker(queue: q, hardware: capture)
        let app = AppChoice(id: 2, name: "Fixture", objectID: 3)
        try q.sync {
            try worker.prepare(save: false, input: "Input", application: "Output")
            try worker.activate(input: 1, process: app)
            try worker.suspend("Pause")
            try worker.activate(input: 1, process: app)
            try worker.finish("Stop")
            try worker.finish("Stop")
        }
        XCTAssertEqual(capture.starts, 2)
        XCTAssertEqual(capture.stops, 2)
    }

    func testSimulatedStartupDelaysOnEitherStreamThroughWorkerZeroDrops() throws {
        let app = AppChoice(id: 2, name: "Fixture", objectID: 3)
        let step = 512.0 / 48_000.0
        for delayMS in [100.0, 2000.0, 3000.0] {
            for leadIsMic in [false, true] {
                let q = DispatchQueue(label: "fixture.delay.\(Int(delayMS)).\(leadIsMic)")
                let capture = RingBackedCapture(startupLeadStream: leadIsMic, startupDelayMS: delayMS)
                let worker = RecordingWorker(queue: q, hardware: capture)
                let summary: SessionSummary? = try q.sync {
                    try worker.prepare(save: false, input: "Mic", application: "App")
                    try worker.activate(input: 1, process: app)
                    return nil
                }
                XCTAssertNil(summary)
                // Let the worker drain the entire startup backlog plus steady overlap packets.
                Thread.sleep(forTimeInterval: 0.20)
                let finalSummary = try q.sync { try worker.finish("Done") }
                let s = try XCTUnwrap(finalSummary)
                XCTAssertEqual(s.mic.droppedFrames, 0, "Mic dropped frames at \(delayMS)ms delay")
                XCTAssertEqual(s.system.droppedFrames, 0, "System dropped frames at \(delayMS)ms delay")
                XCTAssertEqual(s.mic.discontinuities, 0)
                XCTAssertEqual(s.system.discontinuities, 0)
                let exactMS = Double(Int(round((delayMS / 1000.0) / step))) * step * 1000.0
                let expectedOffset = leadIsMic ? exactMS : -exactMS
                XCTAssertEqual(try XCTUnwrap(s.startupOffsetMS), expectedOffset, accuracy: 0.5)
                if leadIsMic {
                    XCTAssertEqual(s.mic.preRollMS, exactMS, accuracy: 0.5)
                    XCTAssertEqual(s.system.preRollFrames, 0)
                } else {
                    XCTAssertEqual(s.system.preRollMS, exactMS, accuracy: 0.5)
                    XCTAssertEqual(s.mic.preRollFrames, 0)
                }
                if let drift = s.finalDriftMS {
                    XCTAssertEqual(drift, 0.0, accuracy: 0.01)
                }
            }
        }
    }

    func testActualRingDropsPreservedPerStreamAcrossPauseResumeAndSummary() throws {
        // Small 8-slot ring forced to overflow by 5 packets (2,560 frames) on system stream per run.
        let q = DispatchQueue(label: "fixture.drops")
        let capture = RingBackedCapture(packetCapacity: 8, frameCapacity: 4096, overflowPacketsOnStart: 13)
        capture.steadyPacketsPerDrain = 1
        let worker = RecordingWorker(queue: q, hardware: capture)
        let app = AppChoice(id: 2, name: "Fixture", objectID: 3)
        try q.sync {
            try worker.prepare(save: false, input: "Mic", application: "App")
            try worker.activate(input: 1, process: app)
        }
        Thread.sleep(forTimeInterval: 0.08)
        try q.sync { try worker.suspend("Pause") }
        // Resume a second run with another 5 overflowed packets on system.
        try q.sync { try worker.activate(input: 1, process: app) }
        Thread.sleep(forTimeInterval: 0.08)
        let telemetry = TelemetrySummary(sampleCount: 5, cpuMeanPercent: 4.2, cpuPeakPercent: 7.5,
                                         footprintMeanMB: 52.0, footprintPeakMB: 54.0,
                                         peakThermal: "Nominal", peakThermalRaw: 0)
        let summary = try XCTUnwrap(try q.sync { try worker.finish("Stop", telemetry: telemetry) })
        XCTAssertEqual(summary.mic.droppedFrames, 0)
        XCTAssertEqual(summary.system.droppedFrames, 10 * 512)
        XCTAssertGreaterThanOrEqual(summary.system.discontinuities, 2)
        XCTAssertEqual(summary.mic.discontinuities, 0)
        XCTAssertEqual(summary.telemetry.cpuMeanPercent, 4.2)
        XCTAssertEqual(summary.telemetry.cpuPeakPercent, 7.5)
        XCTAssertEqual(summary.telemetry.footprintPeakMB, 54.0)
    }

    func testRapidRepeatedCaptureEndsWithCleanMeetingJournals() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MeetingLibraryStore(library: NoteLibrary(folder: root))
        let capture = SyntheticCapture()
        let session = fixture(.authorized, capture: capture)
        store.connect(session)
        for _ in 0..<5 {
            store.create(meeting: true)
            session.consent = true
            session.start()
            session.start()
            try await waitFor(.recording, session)
            session.pause()
            session.resume()
            try await waitFor(.recording, session)
            session.stop()
            session.stop()
            try await waitFor(.completed, session)
        }
        XCTAssertEqual(capture.starts, 10)
        let reopened = MeetingLibraryStore(library: NoteLibrary(folder: root))
        XCTAssertEqual(reopened.notes.count, 5)
        XCTAssertTrue(reopened.recovered.isEmpty)
        XCTAssertTrue(reopened.notes.allSatisfy { $0.transcript == nil })
    }

    func testFinalTranscriptFollowsCaptureOwnerAndRetentionChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = NoteLibrary(folder: root)
        let store = MeetingLibraryStore(library: library)
        let provider = TestOnlyStreamingProvider(id: "whisperkit")
        var model = try XCTUnwrap(ModelRegistry.provisionalCatalog.first { $0.providerID == provider.id })
        model.installStatus = .installed
        model.location = root
        let selected = model
        let workspace = TranscriptWorkspace(provider: provider, discover: { _ in [selected] })
        let session = fixture(.authorized, capture: RingBackedCapture(), transcript: workspace)
        store.connect(session)
        workspace.enabled = true
        workspace.selectFolder(root)
        while workspace.loading { try await Task.sleep(for: .milliseconds(5)) }
        workspace.load()
        while workspace.loading { try await Task.sleep(for: .milliseconds(5)) }
        guard workspace.canBegin else { return XCTFail(workspace.modelStatus) }
        for retain in [true, false] {
            let owner = store.create(meeting: true)
            session.consent = true
            session.retainTranscript = retain
            session.start()
            session.start()
            try await waitFor(.recording, session)
            let other = store.create(meeting: false)
            store.edit(other) { $0.body = "Separate draft" }
            for _ in 0..<400 where !workspace.segments.contains(where: { $0.isFinal }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            let journal = library.journal(owner)
            if retain {
                for _ in 0..<100 {
                    let names = try FileManager.default.contentsOfDirectory(atPath: journal.path)
                    if names.contains(where: { $0.hasSuffix(".segment") }) { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            let incremental = try FileManager.default.contentsOfDirectory(atPath: journal.path).filter { $0.hasSuffix(".segment") }
            XCTAssertEqual(incremental.isEmpty, !retain)
            if retain {
                store.selected = owner
                try WorkspaceVisualTests.captureActive(session, store: store)
                store.selected = other
            }
            session.pause()
            XCTAssertEqual(session.phase, .paused)
            session.resume()
            try await waitFor(.recording, session)
            session.stop()
            try await waitFor(.completed, session)
            await workspace.awaitFinalization()
            let saved = try library.load()
            let completed = try XCTUnwrap(saved.first { $0.id == owner })
            XCTAssertGreaterThan(completed.duration ?? 0, 0)
            XCTAssertFalse(workspace.segments.isEmpty)
            if retain {
                XCTAssertEqual(completed.transcript, workspace.segments.filter(\.isFinal))
                XCTAssertFalse(completed.transcript?.isEmpty ?? true)
            } else { XCTAssertNil(completed.transcript) }
            XCTAssertNil(session.directory)
            XCTAssertNil(saved.first { $0.id == other }?.transcript)
            XCTAssertEqual(store.captureNote, owner)
            XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        }
    }

    func testAudioCompletesWhenOneLiveDecoderFails() async throws {
        let capture = RingBackedCapture()
        let provider = TestOnlyStreamingProvider(id: "whisperkit")
        await provider.configure(failMap: [.microphone: 0])
        var model = try XCTUnwrap(ModelRegistry.provisionalCatalog.first { $0.providerID == provider.id })
        model.installStatus = .installed
        model.location = FileManager.default.temporaryDirectory
        let selected = model
        let workspace = TranscriptWorkspace(provider: provider, discover: { _ in [selected] })
        let session = fixture(.authorized, capture: capture, transcript: workspace)
        workspace.enabled = true
        workspace.selectFolder(FileManager.default.temporaryDirectory)
        for _ in 0..<200 where workspace.loading { try await Task.sleep(for: .milliseconds(5)) }
        workspace.load()
        for _ in 0..<200 where workspace.loading { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(workspace.canBegin)
        session.consent = true
        session.start()
        try await waitFor(.recording, session)
        for _ in 0..<400 where !workspace.status.contains("failure") {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.phase, .recording)
        XCTAssertTrue(workspace.status.contains("failure"), workspace.status)
        session.toggleTranscriptionPause()
        XCTAssertTrue(workspace.transcriptionPaused)
        XCTAssertEqual(session.phase, .recording)
        session.toggleTranscriptionPause()
        XCTAssertFalse(workspace.transcriptionPaused)
        session.stop()
        try await waitFor(.completed, session)
        await workspace.awaitFinalization()
        let summary = try XCTUnwrap(session.lastSummary)
        XCTAssertGreaterThan(summary.mic.inputFrames, 0)
        XCTAssertGreaterThan(summary.system.inputFrames, 0)
        XCTAssertEqual(summary.mic.droppedFrames + summary.system.droppedFrames, 0)
        XCTAssertTrue(workspace.segments.contains { $0.sourceStream == .application && $0.isFinal })
        XCTAssertNil(session.directory)
    }

    func testSteadyRecordingDoesNotInvalidateSessionController() async throws {
        let capture = RingBackedCapture()
        let session = fixture(.authorized, capture: capture)
        session.consent = true
        session.start()
        try await waitFor(.recording, session)
        // Wait briefly for initial activation messages to settle, then monitor SessionController invalidations.
        try await Task.sleep(nanoseconds: 50_000_000)
        var sessionInvalidations = 0
        var liveUpdates = 0
        let c1 = session.objectWillChange.sink { sessionInvalidations += 1 }
        let c2 = session.live.objectWillChange.sink { liveUpdates += 1 }
        defer { c1.cancel(); c2.cancel() }
        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertEqual(sessionInvalidations, 0, "Steady recording must not invalidate SessionController/MenuBarExtra")
        XCTAssertGreaterThan(liveUpdates, 0, "Live signal readouts should still update during recording")
        session.stop()
        try await waitFor(.completed, session)
        let summary = try XCTUnwrap(session.lastSummary)
        XCTAssertEqual(summary.mic.droppedFrames, 0)
        XCTAssertEqual(summary.system.droppedFrames, 0)
        XCTAssertGreaterThan(summary.mic.inputFrames, 0)
        XCTAssertGreaterThan(summary.system.inputFrames, 0)
    }
}

final class CaptureFailureReliabilityTests: XCTestCase {
    func testWorkerStopsBeforeFailureNotificationAndCanResumeOnce() throws {
        let queue = DispatchQueue(label: "capture.failure.test")
        let hardware = SyntheticCapture(disconnect: true)
        let worker = RecordingWorker(queue: queue, hardware: hardware)
        let app = AppChoice(id: 2, name: "Fixture", objectID: 3)
        let stopped = expectation(description: "worker stopped without dispatching cleanup to main")
        try queue.sync {
            try worker.prepare(save: false, input: "mic", application: "app")
            worker.failure = { _ in
                XCTAssertEqual(hardware.stops, 1)
                stopped.fulfill()
            }
            try worker.activate(input: 1, process: app)
        }
        wait(for: [stopped], timeout: 2)
        try queue.sync {
            try worker.suspend("late UI acknowledgement")
            XCTAssertEqual(hardware.stops, 1)
            try worker.activate(input: 1, process: app)
            try worker.finish("done")
            XCTAssertEqual(hardware.stops, 2)
        }
    }

    func testRetiredMicQueuesPreserveSourceTimeAndSeparateLossFromInvalidation() throws {
        let queues = StartupMicrophoneQueues()
        let pipeline = try AudioPipeline(save: false, input: "mic", application: "app")
        func packet(_ rate: Double, _ seq: UInt64, _ host: UInt64) throws -> StreamQueue {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            let queue = try StreamQueue(format: format, sequenceOffset: seq)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
            pcm.frameLength = 480
            var stamp = AudioTimeStamp()
            stamp.mFlags = [.hostTimeValid, .sampleTimeValid]
            stamp.mHostTime = host
            ring_write(queue.pointer, pcm.audioBufferList, 480, &stamp, mach_absolute_time())
            return queue
        }
        let first = AVAudioTime.hostTime(forSeconds: 10)
        let second = AVAudioTime.hostTime(forSeconds: 10.01)
        queues.retain(try packet(48000, 3, first))
        queues.retain(try packet(24000, 4, second))
        var sequences: [UInt64] = [], hosts: [UInt64] = [], rates: [Double] = []
        try queues.drain(consume: { pcm, host, sample, sequence in
            try pipeline.consume(microphone: true, buffer: pcm, host: host, sampleTime: sample, sequence: sequence)
            sequences.append(sequence)
            hosts.append(host)
            rates.append(pcm.format.sampleRate)
        }, report: { try? pipeline.recordDiagnostic($0) })
        XCTAssertEqual(sequences, [3, 4])
        XCTAssertEqual(hosts, [first, second])
        XCTAssertEqual(rates, [48000, 24000])
        XCTAssertEqual(pipeline.mic.startupPreservedFrames, 960)
        let app = try packet(48000, 0, AVAudioTime.hostTime(forSeconds: 10.02))
        _ = try app.read(maxPackets: 1) { pcm, host, sample, sequence in
            try pipeline.consume(microphone: false, buffer: pcm, host: host, sampleTime: sample, sequence: sequence)
        }
        // The app starts halfway through the 24 kHz packet.
        XCTAssertEqual(pipeline.mic.preRollFrames, 480 + 240)
        XCTAssertEqual(pipeline.mic.preRollMS, 20, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(pipeline.startupOffsetMS), 20, accuracy: 0.01)
        let beforeLoss = pipeline.mic.discontinuities
        let rejected = try packet(24000, 5, 300)
        ring_reject(rejected.pointer, 32)
        queues.retain(rejected)
        XCTAssertThrowsError(try queues.drain(consume: { _, _, _, _ in throw PipelineError.conversion },
                                              report: { try? pipeline.recordDiagnostic($0) }))
        XCTAssertEqual(pipeline.mic.startupUnexpectedLossFrames, 512)
        XCTAssertEqual(pipeline.mic.discontinuities, beforeLoss)
        XCTAssertEqual(pipeline.mic.startupQueueLossEvents, 1)
        queues.retain(try packet(24000, 6, 400))
        XCTAssertEqual(queues.discard(), 480)
        XCTAssertEqual(queues.discard(), 0)
    }
}
