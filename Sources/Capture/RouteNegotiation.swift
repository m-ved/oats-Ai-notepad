import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

enum MicrophoneBackendKind: String, Equatable {
    case auhal = "AUHAL (Input-Only)"
    case avAudioEngine = "AVAudioEngine"
}

struct RouteContext: Equatable {
    let selectedInputID: AudioDeviceID
    let selectedInputName: String
    let selectedInputTransport: UInt32
    let defaultInputID: AudioDeviceID?
    let defaultInputTransport: UInt32?
    let defaultOutputID: AudioDeviceID?
    let defaultOutputName: String?
    let defaultOutputTransport: UInt32?

    var isSelectedInputBluetooth: Bool {
        CaptureDevices.isBluetoothTransport(selectedInputTransport)
    }

    var isDefaultInputBluetooth: Bool {
        defaultInputTransport.map(CaptureDevices.isBluetoothTransport) ?? false
    }

    var isDefaultOutputBluetooth: Bool {
        defaultOutputTransport.map(CaptureDevices.isBluetoothTransport) ?? false
    }

    var involvesBluetooth: Bool {
        isSelectedInputBluetooth || isDefaultInputBluetooth || isDefaultOutputBluetooth
    }

    /// True when the user chose a non-Bluetooth microphone while Bluetooth is active
    /// as default input or output (e.g., MacBook mic + AirPods output). Using input-only
    /// AUHAL avoids touching the Bluetooth default device and keeps A2DP playback intact.
    var protectsBluetoothPlayback: Bool {
        !isSelectedInputBluetooth && (isDefaultInputBluetooth || isDefaultOutputBluetooth)
    }
}

enum FormatTransitionDecision: Equatable {
    case unchanged
    case reconfigure(AudioStreamBasicDescription)
    case fail(String)

    static func == (lhs: FormatTransitionDecision, rhs: FormatTransitionDecision) -> Bool {
        switch (lhs, rhs) {
        case (.unchanged, .unchanged): return true
        case let (.reconfigure(a), .reconfigure(b)): return CaptureDevices.formatsMatch(a, b)
        case let (.fail(a), .fail(b)): return a == b
        default: return false
        }
    }
}

enum RouteNegotiationPolicy {
    static let maxAVEngineStartupAttempts = 3
    static let maxAUHALStartupAttempts = 4
    static let maxSystemTapStartupAttempts = 3
    static let maxMidSessionReconfigurations = 6

    /// Select the safest microphone capture backend for the current audio route:
    /// - Input-Only AUHAL whenever Bluetooth is involved on selected input, default input,
    ///   or default output (prevents AVAudioEngine's CADefaultDeviceAggregate from triggering
    ///   unnecessary A2DP->HFP transitions or 48 kHz -> 24 kHz format races).
    /// - Input-Only AUHAL when capturing a non-default input device so unrelated default
    ///   devices are never opened transiently.
    /// - Repaired AVAudioEngine (with bounded reconstruction + AUHAL fallback) for standard
    ///   non-Bluetooth default input/output configurations.
    static func preferredMicrophoneBackend(for context: RouteContext) -> MicrophoneBackendKind {
        if context.involvesBluetooth {
            return .auhal
        }
        if let defaultInput = context.defaultInputID, defaultInput != context.selectedInputID {
            return .auhal
        }
        return .avAudioEngine
    }

    /// Whether startup should wait briefly after activating the microphone before creating
    /// the system process tap, allowing Bluetooth A2DP -> HFP output transitions to settle.
    static func shouldSettleAfterMicrophoneStart(context: RouteContext) -> Bool {
        context.isSelectedInputBluetooth
    }

    /// Maximum bounded settle duration (seconds) after Bluetooth mic activation.
    static func bluetoothSettleTimeout(context: RouteContext) -> TimeInterval {
        guard context.isSelectedInputBluetooth else { return 0 }
        return context.isDefaultOutputBluetooth ? 0.90 : 0.20
    }

    static func extractOSStatus(from error: Error) -> OSStatus? {
        if let captureError = error as? CaptureError {
            return captureError.status
        }
        let nsError = error as NSError
        if nsError.domain == NSOSStatusErrorDomain
            || nsError.domain == "com.apple.coreaudio.avfaudio"
            || nsError.domain == AVFoundationErrorDomain {
            return OSStatus(nsError.code)
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return extractOSStatus(from: underlying)
        }
        return nil
    }

    static func isRecoverableStatus(_ status: OSStatus) -> Bool {
        switch status {
        case kAudioUnitErr_FormatNotSupported,
             kAudioUnitErr_FailedInitialization,
             kAudioUnitErr_TooManyFramesToProcess,
             kAudioUnitErr_CannotDoInCurrentContext,
             kAudioUnitErr_InvalidPropertyValue,
             kAudioHardwareUnsupportedOperationError,
             kAudioHardwareBadObjectError,
             kAudioHardwareBadDeviceError,
             kAudioDeviceUnsupportedFormatError:
            return true
        default:
            return false
        }
    }

    static func shouldRetryStartup(error: Error, attempt: Int, maxAttempts: Int,
                                   configChanged: Bool) -> Bool {
        guard attempt < maxAttempts else { return false }
        if configChanged { return true }
        if let status = extractOSStatus(from: error) {
            return isRecoverableStatus(status)
        }
        return false
    }

    static func shouldFallbackToAUHAL(afterAVEngineError error: Error, configChanged: Bool) -> Bool {
        if configChanged { return true }
        if let status = extractOSStatus(from: error) {
            return isRecoverableStatus(status)
        }
        return false
    }

    static func retryDelay(attempt: Int, isBluetooth: Bool) -> TimeInterval {
        let clamped = max(1, min(attempt, 4))
        if isBluetooth {
            return [0.20, 0.35, 0.50, 0.60][clamped - 1]
        }
        return [0.10, 0.20, 0.30, 0.35][clamped - 1]
    }

    /// Build a canonical non-interleaved Float32 client ASBD matching the hardware's native
    /// sample rate and channel count (never assuming 48 kHz).
    static func canonicalClientASBD(matching hardware: AudioStreamBasicDescription) -> AudioStreamBasicDescription? {
        guard CaptureDevices.isValidLinearPCM(hardware) else { return nil }
        let channels = hardware.mChannelsPerFrame
        return AudioStreamBasicDescription(
            mSampleRate: hardware.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 32,
            mReserved: 0
        )
    }

    /// Evaluate whether a mid-session format change should be ignored, reconfigured cleanly,
    /// or fail the capture session after exceeding bounded retries.
    static func evaluateFormatTransition(previous: AudioStreamBasicDescription,
                                         current: AudioStreamBasicDescription?,
                                         deviceStillSameAndAlive: Bool,
                                         reconfigCount: Int,
                                         maxReconfigs: Int = maxMidSessionReconfigurations,
                                         streamLabel: String) -> FormatTransitionDecision {
        guard deviceStillSameAndAlive else {
            return .fail("\(streamLabel) became unavailable or switched devices. Check the audio route and retry.")
        }
        guard let current, CaptureDevices.isValidLinearPCM(current) else {
            return .fail("\(streamLabel) reported an invalid audio format after a route change. Check the device and retry.")
        }
        if CaptureDevices.formatsMatch(previous, current) {
            return .unchanged
        }
        guard reconfigCount < maxReconfigs else {
            return .fail("\(streamLabel) changed audio formats too many times (\(reconfigCount) reconfigurations). Check the Bluetooth or audio route stability and retry.")
        }
        return .reconfigure(current)
    }
}

/// Deterministic startup negotiation orchestrator shared by production capture and tests.
/// Runs microphone startup (with bounded retry/reconstruction and optional AVAudioEngine -> AUHAL
/// fallback) BEFORE system process tap startup, inserting a bounded Bluetooth settle phase
/// when activating a Bluetooth microphone.
enum CaptureStartupOrchestrator {
    struct AttemptOutcome: Equatable {
        let didConfigChange: Bool
        static let stable = AttemptOutcome(didConfigChange: false)
        static let configChanged = AttemptOutcome(didConfigChange: true)
    }

    struct StepHooks {
        let preferredBackend: MicrophoneBackendKind
        let isBluetoothMic: Bool
        let startAVEngine: (_ attempt: Int) throws -> AttemptOutcome
        let startAUHAL: (_ attempt: Int) throws -> AttemptOutcome
        let settleBluetooth: () throws -> Void
        let startSystemTap: (_ attempt: Int) throws -> AttemptOutcome
        let sleep: (TimeInterval) -> Void
        let onEvent: (CaptureDiagnosticEvent) -> Void
    }

    @discardableResult
    static func run(_ hooks: StepHooks) throws -> MicrophoneBackendKind {
        var activeBackend = hooks.preferredBackend

        func runAttempts(backend: MicrophoneBackendKind, maxAttempts: Int,
                         body: (Int) throws -> AttemptOutcome) throws {
            var lastError: Error?
            for attempt in 1...maxAttempts {
                do {
                    let result = try body(attempt)
                    if result.didConfigChange && attempt < maxAttempts {
                        let delay = RouteNegotiationPolicy.retryDelay(attempt: attempt, isBluetooth: hooks.isBluetoothMic)
                        hooks.onEvent(CaptureDiagnosticEvent(
                            stage: .micStart, kind: "retry",
                            message: "\(backend.rawValue) observed an audio configuration change during startup (attempt \(attempt)/\(maxAttempts)); retrying in \(Int(delay * 1000)) ms.",
                            details: ["backend": backend.rawValue, "attempt": attempt, "delayMS": Int(delay * 1000)]
                        ))
                        hooks.sleep(delay)
                        continue
                    }
                    return
                } catch {
                    lastError = error
                    let retryable = RouteNegotiationPolicy.shouldRetryStartup(
                        error: error, attempt: attempt, maxAttempts: maxAttempts, configChanged: false
                    )
                    if retryable {
                        let delay = RouteNegotiationPolicy.retryDelay(attempt: attempt, isBluetooth: hooks.isBluetoothMic)
                        hooks.onEvent(CaptureDiagnosticEvent(
                            stage: .micStart, kind: "retry",
                            message: "\(backend.rawValue) startup failed on attempt \(attempt)/\(maxAttempts); retrying in \(Int(delay * 1000)) ms.",
                            details: [
                                "backend": backend.rawValue,
                                "attempt": attempt,
                                "delayMS": Int(delay * 1000),
                                "osStatus": RouteNegotiationPolicy.extractOSStatus(from: error).map(CaptureError.formatOSStatus) ?? "none"
                            ]
                        ))
                        hooks.sleep(delay)
                    } else {
                        throw error
                    }
                }
            }
            if let lastError { throw lastError }
        }

        // 1. Start microphone first (so any Bluetooth HFP transition completes before tapping system output).
        if hooks.preferredBackend == .avAudioEngine {
            do {
                try runAttempts(backend: .avAudioEngine,
                                maxAttempts: RouteNegotiationPolicy.maxAVEngineStartupAttempts,
                                body: hooks.startAVEngine)
                activeBackend = .avAudioEngine
            } catch {
                guard RouteNegotiationPolicy.shouldFallbackToAUHAL(afterAVEngineError: error, configChanged: false) else {
                    throw error
                }
                hooks.onEvent(CaptureDiagnosticEvent(
                    stage: .micBackendSelect, kind: "retry",
                    message: "AVAudioEngine format negotiation failed; falling back to Input-Only AUHAL.",
                    details: [
                        "fromBackend": MicrophoneBackendKind.avAudioEngine.rawValue,
                        "toBackend": MicrophoneBackendKind.auhal.rawValue,
                        "osStatus": RouteNegotiationPolicy.extractOSStatus(from: error).map(CaptureError.formatOSStatus) ?? "none"
                    ]
                ))
                try runAttempts(backend: .auhal,
                                maxAttempts: RouteNegotiationPolicy.maxAUHALStartupAttempts,
                                body: hooks.startAUHAL)
                activeBackend = .auhal
            }
        } else {
            try runAttempts(backend: .auhal,
                            maxAttempts: RouteNegotiationPolicy.maxAUHALStartupAttempts,
                            body: hooks.startAUHAL)
            activeBackend = .auhal
        }

        // 2. Allow Bluetooth route/profile changes to settle before creating the system process tap.
        try hooks.settleBluetooth()

        // 3. Start system process tap with bounded retry for format transitions during startup.
        var lastSystemError: Error?
        for attempt in 1...RouteNegotiationPolicy.maxSystemTapStartupAttempts {
            do {
                let result = try hooks.startSystemTap(attempt)
                if result.didConfigChange && attempt < RouteNegotiationPolicy.maxSystemTapStartupAttempts {
                    let delay = RouteNegotiationPolicy.retryDelay(attempt: attempt, isBluetooth: hooks.isBluetoothMic)
                    hooks.onEvent(CaptureDiagnosticEvent(
                        stage: .systemStart, kind: "retry",
                        message: "System tap observed a format change during startup (attempt \(attempt)); retrying in \(Int(delay * 1000)) ms.",
                        details: ["attempt": attempt, "delayMS": Int(delay * 1000)]
                    ))
                    hooks.sleep(delay)
                    continue
                }
                return activeBackend
            } catch {
                lastSystemError = error
                if RouteNegotiationPolicy.shouldRetryStartup(error: error, attempt: attempt,
                                                             maxAttempts: RouteNegotiationPolicy.maxSystemTapStartupAttempts,
                                                             configChanged: false) {
                    let delay = RouteNegotiationPolicy.retryDelay(attempt: attempt, isBluetooth: hooks.isBluetoothMic)
                    hooks.onEvent(CaptureDiagnosticEvent(
                        stage: .systemStart, kind: "retry",
                        message: "System tap startup failed on attempt \(attempt); retrying in \(Int(delay * 1000)) ms.",
                        details: [
                            "attempt": attempt,
                            "delayMS": Int(delay * 1000),
                            "osStatus": RouteNegotiationPolicy.extractOSStatus(from: error).map(CaptureError.formatOSStatus) ?? "none"
                        ]
                    ))
                    hooks.sleep(delay)
                } else {
                    throw error
                }
            }
        }
        if let lastSystemError { throw lastSystemError }
        return activeBackend
    }
}
