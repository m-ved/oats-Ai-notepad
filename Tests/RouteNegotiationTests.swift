import AVFoundation
import AudioToolbox
import CoreAudio
import XCTest
@testable import MeetingEngine

/// Synthetic capture source that simulates a live Bluetooth format/rate switch mid-session
/// (e.g., 48 kHz -> 24 kHz -> 16 kHz) with continuous monotonic sequence numbers and
/// emits structured audio diagnostic events.
private final class DynamicRouteCapture: CaptureSource {
    var diagnostic: ((CaptureDiagnosticEvent) -> Void)?
    private let failOnStart: CaptureError?
    private var active = false
    private var micSeq: UInt64 = 0
    private var sysSeq: UInt64 = 0
    private var drainCalls = 0
    private var timeCursor = 10.0

    init(failOnStart: CaptureError? = nil) {
        self.failOnStart = failOnStart
    }

    func start(input: UInt32, process: AppChoice) throws {
        diagnostic?(CaptureDiagnosticEvent(
            stage: .validateSources, kind: "stage",
            message: "Inspecting synthetic Bluetooth route",
            details: [
                "backend": MicrophoneBackendKind.auhal.rawValue,
                "inputDevice": "AirPods Pro",
                "inputTransport": "Bluetooth",
                "inputSampleRate": 24_000.0,
                "inputChannels": 1,
                "outputDevice": "AirPods Pro",
                "outputTransport": "Bluetooth",
                "outputSampleRate": 48_000.0,
                "outputChannels": 2
            ]
        ))
        if let failOnStart {
            diagnostic?(CaptureDiagnosticEvent(
                stage: failOnStart.stage ?? .micStart, kind: "error",
                message: failOnStart.message,
                details: [
                    "failedStage": (failOnStart.stage ?? .micStart).rawValue,
                    "osStatus": Int(failOnStart.status ?? 0),
                    "osStatusCode": failOnStart.status.map(CaptureError.formatOSStatus) ?? "none"
                ]
            ))
            throw failOnStart
        }
        active = true
        drainCalls = 0
        diagnostic?(CaptureDiagnosticEvent(
            stage: .postStartValidate, kind: "stage",
            message: "Synthetic Bluetooth route active",
            details: [
                "backend": MicrophoneBackendKind.auhal.rawValue,
                "inputSampleRate": 24_000.0,
                "inputChannels": 1,
                "outputSampleRate": 24_000.0,
                "outputChannels": 2
            ]
        ))
    }

    func stop() { active = false }

    func drain(_ consume: (Bool, AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void) throws {
        guard active else { return }
        drainCalls += 1
        let micRate: Double = drainCalls <= 2 ? 48_000 : (drainCalls <= 4 ? 24_000 : 16_000)
        let sysRate: Double = drainCalls <= 2 ? 48_000 : 24_000
        if drainCalls == 3 {
            diagnostic?(CaptureDiagnosticEvent(
                stage: .liveReconfigure, kind: "reconfigure",
                message: "Bluetooth profile transitioned 48 kHz -> 24 kHz",
                details: ["stream": "microphone", "inputSampleRate": 24_000.0, "outputSampleRate": 24_000.0]
            ))
        } else if drainCalls == 5 {
            diagnostic?(CaptureDiagnosticEvent(
                stage: .liveReconfigure, kind: "reconfigure",
                message: "Bluetooth microphone transitioned 24 kHz -> 16 kHz",
                details: ["stream": "microphone", "inputSampleRate": 16_000.0]
            ))
        }

        let micFrames = UInt32(micRate * 0.02)
        let micFmt = AVAudioFormat(standardFormatWithSampleRate: micRate, channels: 1)!
        let micBuf = AVAudioPCMBuffer(pcmFormat: micFmt, frameCapacity: micFrames)!
        micBuf.frameLength = micFrames
        for i in 0..<Int(micFrames) { micBuf.floatChannelData![0][i] = 0.25 }

        let sysFrames = UInt32(sysRate * 0.02)
        let sysFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sysRate, channels: 2, interleaved: true)!
        let sysBuf = AVAudioPCMBuffer(pcmFormat: sysFmt, frameCapacity: sysFrames)!
        sysBuf.frameLength = sysFrames
        for i in 0..<Int(sysFrames) {
            sysBuf.floatChannelData![0][i * 2] = 0.2
            sysBuf.floatChannelData![0][i * 2 + 1] = 0.3
        }

        let host = AVAudioTime.hostTime(forSeconds: timeCursor)
        try consume(true, micBuf, host, Double(micSeq) * Double(micFrames), micSeq)
        try consume(false, sysBuf, host, Double(sysSeq) * Double(sysFrames), sysSeq)
        micSeq += 1
        sysSeq += 1
        timeCursor += 0.02
    }

    func stats(microphone: Bool) -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double) { (0, 0.01, 0.05) }
}

final class RouteNegotiationTests: XCTestCase {
    private func makeASBD(rate: Double, channels: UInt32, bits: UInt32 = 32,
                          isFloat: Bool = true, nonInterleaved: Bool = true) -> AudioStreamBasicDescription {
        let bytesPerSample = bits / 8
        let bpf = nonInterleaved ? bytesPerSample : bytesPerSample * channels
        var flags: AudioFormatFlags = kAudioFormatFlagIsPacked
        flags |= isFloat ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger
        if nonInterleaved { flags |= kAudioFormatFlagIsNonInterleaved }
        return AudioStreamBasicDescription(
            mSampleRate: rate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags,
            mBytesPerPacket: bpf,
            mFramesPerPacket: 1,
            mBytesPerFrame: bpf,
            mChannelsPerFrame: channels,
            mBitsPerChannel: bits,
            mReserved: 0
        )
    }

    func testBackendSelectionCoversAllHardwareConfigurations() {
        // 1. MacBook Mic + MacBook Speakers (built-in default) -> AVAudioEngine
        let macBuiltIn = RouteContext(
            selectedInputID: 85, selectedInputName: "MacBook Pro Microphone",
            selectedInputTransport: kAudioDeviceTransportTypeBuiltIn,
            defaultInputID: 85, defaultInputTransport: kAudioDeviceTransportTypeBuiltIn,
            defaultOutputID: 78, defaultOutputName: "MacBook Pro Speakers",
            defaultOutputTransport: kAudioDeviceTransportTypeBuiltIn
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: macBuiltIn), .avAudioEngine)
        XCTAssertFalse(macBuiltIn.involvesBluetooth)
        XCTAssertFalse(RouteNegotiationPolicy.shouldSettleAfterMicrophoneStart(context: macBuiltIn))

        // 2. MacBook Mic + AirPods Output (AirPods is default input & output) -> AUHAL to protect A2DP!
        let macMicAirPodsDefault = RouteContext(
            selectedInputID: 85, selectedInputName: "MacBook Pro Microphone",
            selectedInputTransport: kAudioDeviceTransportTypeBuiltIn,
            defaultInputID: 106, defaultInputTransport: kAudioDeviceTransportTypeBluetooth,
            defaultOutputID: 100, defaultOutputName: "AirPods Pro",
            defaultOutputTransport: kAudioDeviceTransportTypeBluetooth
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: macMicAirPodsDefault), .auhal)
        XCTAssertTrue(macMicAirPodsDefault.protectsBluetoothPlayback)
        XCTAssertFalse(RouteNegotiationPolicy.shouldSettleAfterMicrophoneStart(context: macMicAirPodsDefault))

        // 3. MacBook Mic (default input) + AirPods Output -> AUHAL to keep AirPods in 48 kHz A2DP!
        let macMicAirPodsOut = RouteContext(
            selectedInputID: 85, selectedInputName: "MacBook Pro Microphone",
            selectedInputTransport: kAudioDeviceTransportTypeBuiltIn,
            defaultInputID: 85, defaultInputTransport: kAudioDeviceTransportTypeBuiltIn,
            defaultOutputID: 100, defaultOutputName: "AirPods Pro",
            defaultOutputTransport: kAudioDeviceTransportTypeBluetooth
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: macMicAirPodsOut), .auhal)
        XCTAssertTrue(macMicAirPodsOut.protectsBluetoothPlayback)
        XCTAssertFalse(RouteNegotiationPolicy.shouldSettleAfterMicrophoneStart(context: macMicAirPodsOut))

        // 4. AirPods Mic + AirPods Output -> AUHAL + Bluetooth settle window
        let airPodsBoth = RouteContext(
            selectedInputID: 106, selectedInputName: "AirPods Pro",
            selectedInputTransport: kAudioDeviceTransportTypeBluetooth,
            defaultInputID: 106, defaultInputTransport: kAudioDeviceTransportTypeBluetooth,
            defaultOutputID: 100, defaultOutputName: "AirPods Pro",
            defaultOutputTransport: kAudioDeviceTransportTypeBluetooth
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: airPodsBoth), .auhal)
        XCTAssertTrue(airPodsBoth.isSelectedInputBluetooth)
        XCTAssertFalse(airPodsBoth.protectsBluetoothPlayback)
        XCTAssertTrue(RouteNegotiationPolicy.shouldSettleAfterMicrophoneStart(context: airPodsBoth))
        XCTAssertEqual(RouteNegotiationPolicy.bluetoothSettleTimeout(context: airPodsBoth), 0.90, accuracy: 0.001)

        // 5. Wired headphones (default USB/built-in) -> AVAudioEngine
        let wiredHeadset = RouteContext(
            selectedInputID: 91, selectedInputName: "External Microphone",
            selectedInputTransport: kAudioDeviceTransportTypeUSB,
            defaultInputID: 91, defaultInputTransport: kAudioDeviceTransportTypeUSB,
            defaultOutputID: 92, defaultOutputName: "External Headphones",
            defaultOutputTransport: kAudioDeviceTransportTypeUSB
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: wiredHeadset), .avAudioEngine)

        // 6. External USB mic selected while MacBook mic is system default -> AUHAL (avoids default aggregate)
        let externalNonDefault = RouteContext(
            selectedInputID: 91, selectedInputName: "USB Condenser Mic",
            selectedInputTransport: kAudioDeviceTransportTypeUSB,
            defaultInputID: 85, defaultInputTransport: kAudioDeviceTransportTypeBuiltIn,
            defaultOutputID: 78, defaultOutputName: "MacBook Pro Speakers",
            defaultOutputTransport: kAudioDeviceTransportTypeBuiltIn
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: externalNonDefault), .auhal)

        // 7. Bluetooth LE headset mic + MacBook Speakers -> AUHAL + short settle
        let bleMic = RouteContext(
            selectedInputID: 120, selectedInputName: "Bluetooth LE Headset",
            selectedInputTransport: kAudioDeviceTransportTypeBluetoothLE,
            defaultInputID: 120, defaultInputTransport: kAudioDeviceTransportTypeBluetoothLE,
            defaultOutputID: 78, defaultOutputName: "MacBook Pro Speakers",
            defaultOutputTransport: kAudioDeviceTransportTypeBuiltIn
        )
        XCTAssertEqual(RouteNegotiationPolicy.preferredMicrophoneBackend(for: bleMic), .auhal)
        XCTAssertTrue(RouteNegotiationPolicy.shouldSettleAfterMicrophoneStart(context: bleMic))
        XCTAssertEqual(RouteNegotiationPolicy.bluetoothSettleTimeout(context: bleMic), 0.20, accuracy: 0.001)
    }

    func testCanonicalClientASBDPreservesNativeSampleRates() throws {
        for rate in [8_000.0, 16_000.0, 24_000.0, 32_000.0, 44_100.0, 48_000.0, 96_000.0] {
            for channels: UInt32 in [1, 2, 4] {
                let hwInt16 = makeASBD(rate: rate, channels: channels, bits: 16, isFloat: false, nonInterleaved: false)
                let client = try XCTUnwrap(RouteNegotiationPolicy.canonicalClientASBD(matching: hwInt16))
                XCTAssertEqual(client.mSampleRate, rate)
                XCTAssertEqual(client.mChannelsPerFrame, channels)
                XCTAssertEqual(client.mBitsPerChannel, 32)
                XCTAssertEqual(client.mBytesPerFrame, 4)
                XCTAssertTrue((client.mFormatFlags & kAudioFormatFlagIsFloat) != 0)
                XCTAssertTrue((client.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0)
            }
        }
        // Invalid sample rates / channel counts must fail closed.
        XCTAssertNil(RouteNegotiationPolicy.canonicalClientASBD(matching: makeASBD(rate: 0, channels: 1)))
        XCTAssertNil(RouteNegotiationPolicy.canonicalClientASBD(matching: makeASBD(rate: 4_000, channels: 1)))
        XCTAssertNil(RouteNegotiationPolicy.canonicalClientASBD(matching: makeASBD(rate: 48_000, channels: 0)))
        XCTAssertNil(RouteNegotiationPolicy.canonicalClientASBD(matching: makeASBD(rate: 48_000, channels: 64)))
    }

    func testAVAudioEngineReconstructsOn10868AndFallsBackToAUHAL() throws {
        let err10868 = NSError(domain: "com.apple.coreaudio.avfaudio",
                               code: Int(kAudioUnitErr_FormatNotSupported), userInfo: nil)

        // Case A: AVAudioEngine fails attempt 1 with -10868, succeeds after reconstruction on attempt 2.
        var logA: [String] = []
        var sleepCountA = 0
        let backendA = try CaptureStartupOrchestrator.run(.init(
            preferredBackend: .avAudioEngine,
            isBluetoothMic: false,
            startAVEngine: { attempt in
                logA.append("av:\(attempt)")
                if attempt == 1 { throw err10868 }
                return .stable
            },
            startAUHAL: { attempt in logA.append("auhal:\(attempt)"); return .stable },
            settleBluetooth: { logA.append("settle") },
            startSystemTap: { attempt in logA.append("sys:\(attempt)"); return .stable },
            sleep: { _ in sleepCountA += 1 },
            onEvent: { _ in }
        ))
        XCTAssertEqual(backendA, .avAudioEngine)
        XCTAssertEqual(logA, ["av:1", "av:2", "settle", "sys:1"])
        XCTAssertEqual(sleepCountA, 1)

        // Case B: AVAudioEngine fails all 3 attempts with -10868 -> automatic fallback to Input-Only AUHAL.
        var logB: [String] = []
        var eventsB: [CaptureDiagnosticEvent] = []
        let backendB = try CaptureStartupOrchestrator.run(.init(
            preferredBackend: .avAudioEngine,
            isBluetoothMic: false,
            startAVEngine: { attempt in
                logB.append("av:\(attempt)")
                throw err10868
            },
            startAUHAL: { attempt in
                logB.append("auhal:\(attempt)")
                return .stable
            },
            settleBluetooth: { logB.append("settle") },
            startSystemTap: { attempt in logB.append("sys:\(attempt)"); return .stable },
            sleep: { _ in },
            onEvent: { eventsB.append($0) }
        ))
        XCTAssertEqual(backendB, .auhal)
        XCTAssertEqual(logB, ["av:1", "av:2", "av:3", "auhal:1", "settle", "sys:1"])
        XCTAssertTrue(eventsB.contains { $0.stage == .micBackendSelect && $0.kind == "retry" })

        // Case C: Non-recoverable permission error must fail immediately without retries or fallback.
        var logC: [String] = []
        XCTAssertThrowsError(try CaptureStartupOrchestrator.run(.init(
            preferredBackend: .avAudioEngine,
            isBluetoothMic: false,
            startAVEngine: { attempt in
                logC.append("av:\(attempt)")
                throw CaptureError("Permission denied", stage: .micStart, status: kAudioUnitErr_Unauthorized, isPermissionRelated: true)
            },
            startAUHAL: { attempt in logC.append("auhal:\(attempt)"); return .stable },
            settleBluetooth: { logC.append("settle") },
            startSystemTap: { attempt in logC.append("sys:\(attempt)"); return .stable },
            sleep: { _ in },
            onEvent: { _ in }
        )))
        XCTAssertEqual(logC, ["av:1"])
    }

    func testBluetoothStartupOrderMicBeforeSettleBeforeSystemTap() throws {
        var order: [String] = []
        var delays: [TimeInterval] = []
        var events: [CaptureDiagnosticEvent] = []

        let backend = try CaptureStartupOrchestrator.run(.init(
            preferredBackend: .auhal,
            isBluetoothMic: true,
            startAVEngine: { _ in XCTFail("Must not touch AVAudioEngine for Bluetooth"); return .stable },
            startAUHAL: { attempt in
                order.append("mic:\(attempt)")
                if attempt == 1 {
                    throw CaptureError.audioFailure(
                        stage: .micStart, status: kAudioUnitErr_FormatNotSupported,
                        deviceName: "AirPods Pro", isBluetooth: true,
                        operation: "Post-start microphone format validation",
                        hardwareFormat: "24000 Hz, 1 ch", tapFormat: "48000 Hz, 1 ch"
                    )
                }
                return .stable
            },
            settleBluetooth: { order.append("settle") },
            startSystemTap: { attempt in
                order.append("sys:\(attempt)")
                if attempt == 1 {
                    return .configChanged
                }
                return .stable
            },
            sleep: { delays.append($0) },
            onEvent: { events.append($0) }
        ))

        XCTAssertEqual(backend, .auhal)
        XCTAssertEqual(order, ["mic:1", "mic:2", "settle", "sys:1", "sys:2"])
        XCTAssertEqual(delays.count, 2)
        XCTAssertEqual(events.filter { $0.kind == "retry" }.count, 2)
    }

    func testUserFacingErrorMessagesReplaceRawCoreAudioCodes() {
        let bt10868 = CaptureError.audioFailure(
            stage: .micStart, status: kAudioUnitErr_FormatNotSupported,
            deviceName: "AirPods Pro", isBluetooth: true,
            operation: "Starting microphone",
            hardwareFormat: "24000 Hz, 1 ch", tapFormat: "48000 Hz, 1 ch"
        )
        XCTAssertFalse(bt10868.message.contains("com.apple.coreaudio.avfaudio"))
        XCTAssertTrue(bt10868.message.localizedCaseInsensitiveContains("Bluetooth"))
        XCTAssertTrue(bt10868.message.localizedCaseInsensitiveContains("MacBook microphone"))
        XCTAssertFalse(bt10868.isPermissionRelated)
        XCTAssertEqual(bt10868.status, kAudioUnitErr_FormatNotSupported)
        XCTAssertEqual(bt10868.stage, .micStart)
        XCTAssertTrue(bt10868.technicalDetail?.contains("kAudioUnitErr_FormatNotSupported") == true)

        let rawAVError = NSError(domain: "com.apple.coreaudio.avfaudio",
                                 code: Int(kAudioUnitErr_FormatNotSupported), userInfo: nil)
        let wrapped = CaptureError.wrap(rawAVError, stage: .micStart, deviceName: "AirPods Pro",
                                        isBluetooth: true, operation: "Starting microphone")
        XCTAssertEqual(wrapped.status, kAudioUnitErr_FormatNotSupported)
        XCTAssertFalse(wrapped.message.contains("com.apple.coreaudio.avfaudio"))

        let unauth = CaptureError.audioFailure(
            stage: .systemStart, status: kAudioUnitErr_Unauthorized,
            deviceName: "Google Chrome", isBluetooth: false, operation: "Starting process tap"
        )
        XCTAssertTrue(unauth.isPermissionRelated)
        XCTAssertTrue(unauth.message.localizedCaseInsensitiveContains("Privacy & Security"))

        let badObj = CaptureError.formatOSStatus(kAudioHardwareBadObjectError)
        XCTAssertTrue(badObj.contains("kAudioHardwareBadObjectError"))
    }

    func testMidSessionFormatTransitionPolicyIsBounded() {
        let f48 = makeASBD(rate: 48_000, channels: 2)
        let f24 = makeASBD(rate: 24_000, channels: 2)
        let f0 = makeASBD(rate: 0, channels: 0)

        XCTAssertEqual(
            RouteNegotiationPolicy.evaluateFormatTransition(
                previous: f48, current: f48, deviceStillSameAndAlive: true,
                reconfigCount: 0, streamLabel: "Mic"
            ),
            .unchanged
        )
        XCTAssertEqual(
            RouteNegotiationPolicy.evaluateFormatTransition(
                previous: f48, current: f24, deviceStillSameAndAlive: true,
                reconfigCount: 0, streamLabel: "Mic"
            ),
            .reconfigure(f24)
        )
        if case .fail(let msg) = RouteNegotiationPolicy.evaluateFormatTransition(
            previous: f48, current: f24, deviceStillSameAndAlive: false,
            reconfigCount: 0, streamLabel: "Mic"
        ) {
            XCTAssertTrue(msg.contains("unavailable"))
        } else {
            XCTFail("Expected failure when device is dead/switched")
        }
        if case .fail(let msg) = RouteNegotiationPolicy.evaluateFormatTransition(
            previous: f48, current: f0, deviceStillSameAndAlive: true,
            reconfigCount: 0, streamLabel: "Mic"
        ) {
            XCTAssertTrue(msg.contains("invalid"))
        } else {
            XCTFail("Expected failure on invalid 0 Hz format")
        }
        if case .fail(let msg) = RouteNegotiationPolicy.evaluateFormatTransition(
            previous: f48, current: f24, deviceStillSameAndAlive: true,
            reconfigCount: RouteNegotiationPolicy.maxMidSessionReconfigurations,
            streamLabel: "Mic"
        ) {
            XCTAssertTrue(msg.contains("too many times"))
        } else {
            XCTFail("Expected bounded reconfiguration cap failure")
        }
    }

    @MainActor
    func testSessionControllerSurfacesFriendlyBluetoothErrorWithoutBlamingSystemPermission() async throws {
        let btError = CaptureError.audioFailure(
            stage: .micStart, status: kAudioUnitErr_FormatNotSupported,
            deviceName: "AirPods Pro", isBluetooth: true,
            operation: "Starting AUHAL microphone"
        )
        let capture = DynamicRouteCapture(failOnStart: btError)
        let session = SessionController(
            permissions: PermissionManager(status: { .authorized }, request: { true }),
            hardware: capture, monitor: false
        )
        session.inputs = [InputChoice(id: 106, name: "AirPods Pro")]
        session.applications = [AppChoice(id: 500, name: "Google Chrome Helper", objectID: 12)]
        session.input = 106
        session.process = 500
        session.consent = true
        session.save = false

        session.start()
        for _ in 0..<400 where session.phase != .failed {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(session.phase, .failed)
        XCTAssertTrue(session.message.localizedCaseInsensitiveContains("Bluetooth"))
        XCTAssertFalse(session.message.contains("com.apple.coreaudio.avfaudio"))
        XCTAssertFalse(session.systemPermission.contains("Privacy & Security"))
    }

    func testWorkerHandlesLiveBluetoothRateTransitionsWithDiagnosticArchive() throws {
        let q = DispatchQueue(label: "fixture.bt.dynamic")
        let capture = DynamicRouteCapture()
        let worker = RecordingWorker(queue: q, hardware: capture)
        let app = AppChoice(id: 500, name: "Chrome", objectID: 12)
        try q.sync {
            try worker.prepare(save: false, input: "AirPods Pro [106]", application: "Chrome [PID 500]")
            try worker.activate(input: 106, process: app)
        }
        Thread.sleep(forTimeInterval: 0.22)
        let summary = try XCTUnwrap(try q.sync { try worker.finish("Done") })
        XCTAssertEqual(summary.mic.droppedFrames, 0)
        XCTAssertEqual(summary.system.droppedFrames, 0)
        XCTAssertEqual(summary.mic.duplicateBuffers, 0)
        XCTAssertEqual(summary.system.duplicateBuffers, 0)
        XCTAssertGreaterThan(summary.mic.inputFrames, 0)
        XCTAssertGreaterThan(summary.system.inputFrames, 0)
        XCTAssertGreaterThan(summary.mic.outputFrames, 0)
        XCTAssertGreaterThan(summary.system.outputFrames, 0)
        // Mic switched 48 kHz -> 24 kHz -> 16 kHz (2 format changes); system switched 48 kHz -> 24 kHz (1).
        XCTAssertGreaterThanOrEqual(summary.mic.discontinuities, 2)
        XCTAssertGreaterThanOrEqual(summary.system.discontinuities, 1)
    }
}
