import AVFoundation
import AudioToolbox
import CaptureRing
import CoreAudio
import Darwin
import os

private let audioLog = Logger(subsystem: "local.meetingengine.diagnostics", category: "AudioCapture")
private let halEventQueue = DispatchQueue(label: "local.meetingengine.hal-events", qos: .utility)

private final class HardwareChangeFlags: @unchecked Sendable {
    struct State {
        var formatChanged = false
        var sampleRateChanged = false
        var aliveChanged = false
        var routeChanged = false
        var engineConfigChanged = false

        var hasAny: Bool {
            formatChanged || sampleRateChanged || aliveChanged || routeChanged || engineConfigChanged
        }
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func markFormatChanged() { lock.withLock { $0.formatChanged = true } }
    func markSampleRateChanged() { lock.withLock { $0.sampleRateChanged = true } }
    func markAliveChanged() { lock.withLock { $0.aliveChanged = true } }
    func markRouteChanged() { lock.withLock { $0.routeChanged = true } }
    func markEngineConfigChanged() { lock.withLock { $0.engineConfigChanged = true } }

    var hasAny: Bool { lock.withLock { $0.hasAny } }

    func consume() -> State {
        lock.withLock { state in
            let snapshot = state
            state = State()
            return snapshot
        }
    }

    func reset() { lock.withLock { $0 = State() } }
}

private final class HALListenerBag {
    private var entries: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    func add(object: AudioObjectID, selector: AudioObjectPropertySelector,
             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
             handler: @escaping () -> Void) {
        guard object != 0 else { return }
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return }
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        if AudioObjectAddPropertyListenerBlock(object, &address, halEventQueue, block) == noErr {
            entries.append((object, address, block))
        }
    }

    func removeAll() {
        for (object, addr, block) in entries {
            var mutable = addr
            _ = AudioObjectRemovePropertyListenerBlock(object, &mutable, halEventQueue, block)
        }
        entries.removeAll(keepingCapacity: false)
    }

    deinit { removeAll() }
}

final class StreamQueue: @unchecked Sendable {
    let pointer: OpaquePointer
    let format: AVAudioFormat
    let sequenceOffset: UInt64
    private let buffer: AVAudioPCMBuffer

    init(format: AVAudioFormat, sequenceOffset: UInt64 = 0) throws {
        let layout = format.streamDescription.pointee
        let planar = layout.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        // Hold ~5 seconds of audio (bounded to ring_max_total_frames) so startup delays,
        // Bluetooth profile settles, or short scheduling stalls do not drop frames.
        let targetFrames = UInt32(min(
            Double(ring_max_total_frames),
            max(Double(ring_frame_capacity * 4), ceil(format.sampleRate * 5.0))
        ))
        guard CaptureDevices.isValidLinearPCM(layout),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(ring_frame_capacity)),
              let ring = ring_create_with_capacity(planar ? format.channelCount : 1, layout.mBytesPerFrame,
                                                   planar ? 1 : format.channelCount,
                                                   UInt32(ring_slot_count), targetFrames) else {
            throw CaptureError("Unsupported capture format (\(CaptureDevices.formatDescription(format))) or insufficient buffer memory.",
                               stage: .micFormatNegotiate)
        }
        self.format = format
        self.sequenceOffset = sequenceOffset
        self.buffer = buffer
        pointer = ring
    }

    deinit { ring_destroy(pointer) }

    var nextSequenceOffset: UInt64 {
        sequenceOffset + ring_next_sequence(pointer)
    }

    /// Reads up to `maxPackets` from the lock-free ring. Returns `true` if the producer
    /// flagged an invalid buffer layout (e.g., mid-stream format transition before HAL
    /// notification was processed).
    func read(maxPackets: Int, _ consume: (AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void) throws -> Bool {
        let limit = max(1, min(maxPackets, Int(ring_packet_capacity(pointer))))
        for _ in 0..<limit {
            var packet = RingPacket()
            buffer.frameLength = buffer.frameCapacity
            guard ring_read(pointer, buffer.mutableAudioBufferList, &packet) else { break }
            buffer.frameLength = packet.frames
            let time = packet.time
            try consume(buffer, time.mFlags.contains(.hostTimeValid) ? time.mHostTime : 0,
                        time.mFlags.contains(.sampleTimeValid) ? time.mSampleTime : nil,
                        sequenceOffset + packet.sequence)
        }
        return ring_invalid_layout(pointer)
    }
}

/// Retired rings are immutable after AUHAL stops. Keep their original formats,
/// sequence offsets and timestamps until both consented sources have started.
final class StartupMicrophoneQueues {
    private var retired: [StreamQueue] = []
    func retain(_ queue: StreamQueue) { retired.append(queue) }

    func discard() -> UInt64 {
        let frames = retired.reduce(UInt64(0)) { $0 + ring_unread_frames($1.pointer) }
        retired.removeAll()
        return frames
    }

    func drain(consume: (AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void,
               report: (CaptureDiagnosticEvent) -> Void) throws {
        while !retired.isEmpty {
            let queue = retired.removeFirst()
            let unread = ring_unread_frames(queue.pointer)
            var delivered: UInt64 = 0
            var first: UInt64?
            var last: UInt64?
            defer {
                report(CaptureDiagnosticEvent(stage: .bluetoothSettle, kind: "startupQueue",
                    message: "Retired microphone queue drained after route negotiation.",
                    details: ["unreadFrames": unread, "preservedFrames": delivered,
                              "unexpectedLossFrames": unread - delivered + ring_drops(queue.pointer),
                              "ringDroppedFrames": ring_drops(queue.pointer),
                              "firstHost": first ?? 0, "lastHost": last ?? 0,
                              "rate": queue.format.sampleRate, "sequenceOffset": queue.sequenceOffset]))
            }
            _ = try queue.read(maxPackets: Int(ring_slot_count)) { pcm, host, sample, sequence in
                try consume(pcm, host, sample, sequence)
                delivered += UInt64(pcm.frameLength)
                if first == nil { first = host }
                last = host
            }
        }
    }
}

private final class MicrophoneCaptureService {
    private var backend: MicrophoneBackendKind = .auhal
    private var deviceID: AudioDeviceID = 0
    private var deviceName = ""
    private var isBluetooth = false
    private var negotiatedASBD = AudioStreamBasicDescription()

    // AUHAL input-only backend state
    private var audioUnit: AudioUnit?
    private var bridge: OpaquePointer?
    private var lastBridgeErrorCount: UInt64 = 0

    // AVAudioEngine backend state
    private var engine: AVAudioEngine?
    private var tapInstalled = false
    private var configObserver: NSObjectProtocol?

    // Listeners and accumulated accounting across mid-session reconfigurations
    private let flags = HardwareChangeFlags()
    private let listeners = HALListenerBag()
    private var accumulatedDropped: UInt64 = 0
    private var peakCallbackMS = 0.0
    private var nextSequenceOffset: UInt64 = 0
    private var reconfigureCount = 0

    fileprivate var queue: StreamQueue?

    var activeBackend: MicrophoneBackendKind { backend }
    var currentASBD: AudioStreamBasicDescription { negotiatedASBD }

    var hasPendingChange: Bool {
        if flags.hasAny { return true }
        if let bridge, auhal_bridge_error_count(bridge) > lastBridgeErrorCount { return true }
        return false
    }

    func resetSessionState(device: AudioDeviceID, context: RouteContext) {
        deviceID = device
        deviceName = context.selectedInputName
        isBluetooth = context.isSelectedInputBluetooth
        accumulatedDropped = 0
        peakCallbackMS = 0
        nextSequenceOffset = 0
        reconfigureCount = 0
        lastBridgeErrorCount = 0
        negotiatedASBD = AudioStreamBasicDescription()
        flags.reset()
        queue = nil
    }

    private func installHALListeners(for device: AudioDeviceID) {
        listeners.removeAll()
        listeners.add(object: device, selector: kAudioDevicePropertyStreamFormat,
                      scope: kAudioDevicePropertyScopeInput) { [weak flags] in
            flags?.markFormatChanged()
        }
        listeners.add(object: device, selector: kAudioDevicePropertyNominalSampleRate,
                      scope: kAudioObjectPropertyScopeGlobal) { [weak flags] in
            flags?.markSampleRateChanged()
        }
        listeners.add(object: device, selector: kAudioDevicePropertyDeviceIsAlive,
                      scope: kAudioObjectPropertyScopeGlobal) { [weak flags] in
            flags?.markAliveChanged()
        }
    }

    func startAUHALAttempt(attempt: Int, emit: (CaptureDiagnosticEvent) -> Void) throws -> CaptureStartupOrchestrator.AttemptOutcome {
        stopBackendOnly()
        flags.reset()
        backend = .auhal

        guard CaptureDevices.isInputAlive(deviceID) else {
            throw CaptureError("Microphone \"\(deviceName)\" is disconnected or unavailable.",
                               stage: .validateSources)
        }
        installHALListeners(for: deviceID)

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw CaptureError("Core Audio HAL input component is unavailable.", stage: .micPrepare)
        }
        var maybeUnit: AudioUnit?
        let createStatus = AudioComponentInstanceNew(component, &maybeUnit)
        guard createStatus == noErr, let unit = maybeUnit else {
            throw CaptureError.audioFailure(stage: .micPrepare, status: createStatus,
                                            deviceName: deviceName, isBluetooth: isBluetooth,
                                            operation: "Creating AUHAL input unit")
        }
        audioUnit = unit

        do {
            // Configure Input-Only AUHAL BEFORE binding CurrentDevice so Core Audio never
            // requires an output stream or touches Bluetooth A2DP output devices.
            var enableInput: UInt32 = 1
            var disableOutput: UInt32 = 0
            try CaptureError.check(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO,
                                     kAudioUnitScope_Input, 1, &enableInput, 4),
                "Enabling AUHAL microphone input", stage: .micPrepare,
                deviceName: deviceName, isBluetooth: isBluetooth
            )
            try CaptureError.check(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO,
                                     kAudioUnitScope_Output, 0, &disableOutput, 4),
                "Disabling AUHAL output bus", stage: .micPrepare,
                deviceName: deviceName, isBluetooth: isBluetooth
            )
            var selected = deviceID
            try CaptureError.check(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                     kAudioUnitScope_Global, 0, &selected, 4),
                "Selecting microphone device", stage: .micPrepare,
                deviceName: deviceName, isBluetooth: isBluetooth
            )
            guard auhalCurrentDevice(unit) == deviceID else {
                throw CaptureError("The selected microphone \"\(deviceName)\" could not be bound.",
                                   stage: .micPrepare)
            }

            // Query live hardware input format on (InputScope, bus 1) and cross-check HAL format.
            var hwASBD = AudioStreamBasicDescription()
            var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            let hwStatus = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
                                                kAudioUnitScope_Input, 1, &hwASBD, &asbdSize)
            let halASBD = CaptureDevices.inputStreamFormat(deviceID)
            if hwStatus != noErr || !CaptureDevices.isValidLinearPCM(hwASBD) {
                if let halASBD, CaptureDevices.isValidLinearPCM(halASBD) {
                    hwASBD = halASBD
                } else {
                    throw CaptureError.audioFailure(
                        stage: .micFormatNegotiate,
                        status: hwStatus != noErr ? hwStatus : kAudioUnitErr_FormatNotSupported,
                        deviceName: deviceName, isBluetooth: isBluetooth,
                        operation: "Reading microphone hardware format",
                        hardwareFormat: CaptureDevices.formatDescription(hwASBD)
                    )
                }
            } else if let halASBD, CaptureDevices.isValidLinearPCM(halASBD),
                      (halASBD.mSampleRate != hwASBD.mSampleRate || halASBD.mChannelsPerFrame != hwASBD.mChannelsPerFrame) {
                // Unit and HAL disagree on sample rate or channels: Bluetooth/device is mid-transition.
                emit(CaptureDiagnosticEvent(
                    stage: .micFormatNegotiate, kind: "routeChange",
                    message: "AUHAL input format (\(CaptureDevices.formatDescription(hwASBD))) disagrees with live HAL format (\(CaptureDevices.formatDescription(halASBD))); waiting for route to settle.",
                    details: [
                        "backend": MicrophoneBackendKind.auhal.rawValue,
                        "attempt": attempt,
                        "hardwareFormat": CaptureDevices.formatDescription(halASBD),
                        "tapFormat": CaptureDevices.formatDescription(hwASBD)
                    ]
                ))
                throw CaptureError.audioFailure(
                    stage: .micFormatNegotiate, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: deviceName, isBluetooth: isBluetooth,
                    operation: "Cross-checking AUHAL and HAL input formats",
                    hardwareFormat: CaptureDevices.formatDescription(halASBD),
                    tapFormat: CaptureDevices.formatDescription(hwASBD)
                )
            }

            // Negotiate client format on (OutputScope, bus 1) preserving native sample rate and channels.
            guard var desired = RouteNegotiationPolicy.canonicalClientASBD(matching: hwASBD) else {
                throw CaptureError.audioFailure(
                    stage: .micFormatNegotiate, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: deviceName, isBluetooth: isBluetooth,
                    operation: "Building client audio format",
                    hardwareFormat: CaptureDevices.formatDescription(hwASBD)
                )
            }
            var setStatus = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                                                 kAudioUnitScope_Output, 1, &desired, asbdSize)
            if setStatus != noErr {
                var nativeFallback = hwASBD
                setStatus = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                                                 kAudioUnitScope_Output, 1, &nativeFallback, asbdSize)
            }
            try CaptureError.check(setStatus, "Setting microphone client format",
                                   stage: .micFormatNegotiate, deviceName: deviceName,
                                   isBluetooth: isBluetooth)

            var clientASBD = AudioStreamBasicDescription()
            var clientSize = asbdSize
            try CaptureError.check(
                AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
                                     kAudioUnitScope_Output, 1, &clientASBD, &clientSize),
                "Reading negotiated microphone client format",
                stage: .micFormatNegotiate, deviceName: deviceName, isBluetooth: isBluetooth
            )
            guard CaptureDevices.isValidLinearPCM(clientASBD),
                  let clientFormat = AVAudioFormat(streamDescription: &clientASBD),
                  clientFormat.commonFormat != .otherFormat else {
                throw CaptureError.audioFailure(
                    stage: .micFormatNegotiate, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: deviceName, isBluetooth: isBluetooth,
                    operation: "Validating negotiated microphone format",
                    hardwareFormat: CaptureDevices.formatDescription(hwASBD),
                    tapFormat: CaptureDevices.formatDescription(clientASBD)
                )
            }

            let deviceBufFrames = CaptureDevices.bufferFrameSize(deviceID) ?? 1024
            var maxSlice = min(UInt32(ring_frame_capacity), max(4096, deviceBufFrames * 2))
            _ = AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                                     kAudioUnitScope_Global, 0, &maxSlice, 4)

            emit(CaptureDiagnosticEvent(
                stage: .micFormatNegotiate, kind: "format",
                message: "Negotiated AUHAL input format for \(deviceName): \(CaptureDevices.formatDescription(clientASBD)).",
                details: [
                    "backend": MicrophoneBackendKind.auhal.rawValue,
                    "attempt": attempt,
                    "inputDevice": deviceName,
                    "inputDeviceID": Int(deviceID),
                    "inputSampleRate": clientASBD.mSampleRate,
                    "inputChannels": Int(clientASBD.mChannelsPerFrame),
                    "hardwareFormat": CaptureDevices.formatDescription(hwASBD),
                    "tapFormat": CaptureDevices.formatDescription(clientASBD),
                    "deviceBufferFrames": Int(deviceBufFrames),
                    "maxFramesPerSlice": Int(maxSlice)
                ]
            ))

            let streamQueue = try StreamQueue(format: clientFormat, sequenceOffset: nextSequenceOffset)
            let planar = (clientASBD.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
            let planes = planar ? clientASBD.mChannelsPerFrame : 1
            let channelsPerPlane = planar ? 1 : clientASBD.mChannelsPerFrame
            guard let inputBridge = auhal_bridge_create(unit, streamQueue.pointer, planes,
                                                        clientASBD.mBytesPerFrame, channelsPerPlane,
                                                        UInt32(ring_frame_capacity)) else {
                throw CaptureError("Could not allocate real-time microphone input buffer.",
                                   stage: .micPrepare)
            }
            bridge = inputBridge
            lastBridgeErrorCount = 0

            try CaptureError.check(auhal_bridge_install(inputBridge),
                                   "Installing AUHAL input callback",
                                   stage: .micPrepare, deviceName: deviceName, isBluetooth: isBluetooth)
            try CaptureError.check(AudioUnitInitialize(unit),
                                   "Initializing AUHAL microphone unit",
                                   stage: .micStart, deviceName: deviceName, isBluetooth: isBluetooth)
            try CaptureError.check(AudioOutputUnitStart(unit),
                                   "Starting microphone capture",
                                   stage: .micStart, deviceName: deviceName, isBluetooth: isBluetooth)

            // Post-start format revalidation: confirm sample rate/channels did not shift during start.
            let startupFlags = flags.consume()
            if startupFlags.aliveChanged && !CaptureDevices.isInputAlive(deviceID) {
                throw CaptureError("Microphone \"\(deviceName)\" disconnected during startup.",
                                   stage: .micStart)
            }
            var postHW = AudioStreamBasicDescription()
            var postSize = asbdSize
            let postStatus = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
                                                  kAudioUnitScope_Input, 1, &postHW, &postSize)
            let liveRate = postStatus == noErr && postHW.mSampleRate > 0
                ? postHW.mSampleRate
                : (CaptureDevices.inputStreamFormat(deviceID)?.mSampleRate ?? clientASBD.mSampleRate)
            let liveCh = postStatus == noErr && postHW.mChannelsPerFrame > 0
                ? postHW.mChannelsPerFrame
                : (CaptureDevices.inputStreamFormat(deviceID)?.mChannelsPerFrame ?? clientASBD.mChannelsPerFrame)
            let renderErrCount = auhal_bridge_error_count(inputBridge)
            if liveRate != clientASBD.mSampleRate || liveCh != clientASBD.mChannelsPerFrame || renderErrCount > 0 {
                let errStatus = renderErrCount > 0 ? auhal_bridge_last_error(inputBridge) : kAudioUnitErr_FormatNotSupported
                emit(CaptureDiagnosticEvent(
                    stage: .micStart, kind: "routeChange",
                    message: "Microphone format shifted during AUHAL start (\(Int(clientASBD.mSampleRate)) Hz/\(clientASBD.mChannelsPerFrame) ch -> \(Int(liveRate)) Hz/\(liveCh) ch).",
                    details: [
                        "backend": MicrophoneBackendKind.auhal.rawValue,
                        "attempt": attempt,
                        "previousRate": clientASBD.mSampleRate,
                        "previousChannels": Int(clientASBD.mChannelsPerFrame),
                        "liveRate": liveRate,
                        "liveChannels": Int(liveCh),
                        "osStatus": CaptureError.formatOSStatus(errStatus)
                    ]
                ))
                stopBackendOnly()
                throw CaptureError.audioFailure(
                    stage: .micStart, status: errStatus,
                    deviceName: deviceName, isBluetooth: isBluetooth,
                    operation: "Post-start microphone format validation",
                    hardwareFormat: "\(Int(liveRate)) Hz, \(liveCh) ch",
                    tapFormat: CaptureDevices.formatDescription(clientASBD)
                )
            }

            negotiatedASBD = clientASBD
            queue = streamQueue
            emit(CaptureDiagnosticEvent(
                stage: .micStart, kind: "stage",
                message: "Started microphone via Input-Only AUHAL at \(CaptureDevices.formatDescription(clientASBD)).",
                details: [
                    "backend": MicrophoneBackendKind.auhal.rawValue,
                    "attempt": attempt,
                    "inputDevice": deviceName,
                    "inputSampleRate": clientASBD.mSampleRate,
                    "inputChannels": Int(clientASBD.mChannelsPerFrame)
                ]
            ))
            return .stable
        } catch {
            stopBackendOnly()
            throw CaptureError.wrap(error, stage: .micStart, deviceName: deviceName,
                                    isBluetooth: isBluetooth, operation: "Starting AUHAL microphone")
        }
    }

    func startAVEngineAttempt(attempt: Int, emit: (CaptureDiagnosticEvent) -> Void) throws -> CaptureStartupOrchestrator.AttemptOutcome {
        stopBackendOnly()
        flags.reset()
        backend = .avAudioEngine

        guard CaptureDevices.isInputAlive(deviceID) else {
            throw CaptureError("Microphone \"\(deviceName)\" is disconnected or unavailable.",
                               stage: .validateSources)
        }
        installHALListeners(for: deviceID)

        let engine = AVAudioEngine()
        self.engine = engine
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak flags] _ in
            flags?.markEngineConfigChanged()
        }

        do {
            let node = engine.inputNode
            guard let unit = node.audioUnit else {
                throw CaptureError("Microphone input unit is unavailable.", stage: .micPrepare)
            }
            var selected = deviceID
            try CaptureError.check(
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                     kAudioUnitScope_Global, 0, &selected, 4),
                "Selecting microphone device", stage: .micPrepare,
                deviceName: deviceName, isBluetooth: isBluetooth
            )
            guard avEngineCurrentDevice() == deviceID else {
                throw CaptureError("The selected microphone \"\(deviceName)\" is unavailable.",
                                   stage: .micPrepare)
            }

            // Prepare before querying formats so Core Audio initializes the active hardware graph.
            engine.prepare()

            let hwFormat = node.inputFormat(forBus: 0)
            let tapFormat = node.outputFormat(forBus: 0)
            let hwASBD = hwFormat.streamDescription.pointee
            let tapASBD = tapFormat.streamDescription.pointee

            guard CaptureDevices.isValidLinearPCM(hwASBD),
                  CaptureDevices.isValidLinearPCM(tapASBD),
                  hwFormat.sampleRate == tapFormat.sampleRate,
                  hwFormat.channelCount == tapFormat.channelCount else {
                throw CaptureError.audioFailure(
                    stage: .micFormatNegotiate, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: deviceName, isBluetooth: isBluetooth,
                    operation: "Negotiating AVAudioEngine input format",
                    hardwareFormat: CaptureDevices.formatDescription(hwASBD),
                    tapFormat: CaptureDevices.formatDescription(tapASBD)
                )
            }

            emit(CaptureDiagnosticEvent(
                stage: .micFormatNegotiate, kind: "format",
                message: "Negotiated AVAudioEngine format for \(deviceName): \(CaptureDevices.formatDescription(tapASBD)).",
                details: [
                    "backend": MicrophoneBackendKind.avAudioEngine.rawValue,
                    "attempt": attempt,
                    "inputDevice": deviceName,
                    "inputDeviceID": Int(deviceID),
                    "inputSampleRate": tapASBD.mSampleRate,
                    "inputChannels": Int(tapASBD.mChannelsPerFrame),
                    "hardwareFormat": CaptureDevices.formatDescription(hwASBD),
                    "tapFormat": CaptureDevices.formatDescription(tapASBD)
                ]
            ))

            let streamQueue = try StreamQueue(format: tapFormat, sequenceOffset: nextSequenceOffset)
            let expectedASBD = tapASBD
            node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, when in
                let start = mach_absolute_time()
                let actual = buffer.format.streamDescription.pointee
                guard CaptureDevices.formatsMatch(actual, expectedASBD) else {
                    ring_reject(streamQueue.pointer, buffer.frameLength)
                    return
                }
                var stamp = when.audioTimeStamp
                ring_write(streamQueue.pointer, buffer.audioBufferList, buffer.frameLength, &stamp, start)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()

            // Revalidate post-start hardware format and check for mid-startup config change.
            let startupFlags = flags.consume()
            let postHW = node.inputFormat(forBus: 0)
            if !engine.isRunning || avEngineCurrentDevice() != deviceID
                || postHW.sampleRate != tapFormat.sampleRate
                || postHW.channelCount != tapFormat.channelCount
                || startupFlags.engineConfigChanged {
                emit(CaptureDiagnosticEvent(
                    stage: .micStart, kind: "routeChange",
                    message: "AVAudioEngine configuration or format changed during startup.",
                    details: [
                        "backend": MicrophoneBackendKind.avAudioEngine.rawValue,
                        "attempt": attempt,
                        "hardwareFormat": CaptureDevices.formatDescription(postHW),
                        "tapFormat": CaptureDevices.formatDescription(tapFormat),
                        "engineConfigChanged": startupFlags.engineConfigChanged
                    ]
                ))
                stopBackendOnly()
                throw CaptureError.audioFailure(
                    stage: .micStart, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: deviceName, isBluetooth: isBluetooth,
                    operation: "Post-start AVAudioEngine format validation",
                    hardwareFormat: CaptureDevices.formatDescription(postHW),
                    tapFormat: CaptureDevices.formatDescription(tapFormat)
                )
            }

            negotiatedASBD = tapASBD
            queue = streamQueue
            emit(CaptureDiagnosticEvent(
                stage: .micStart, kind: "stage",
                message: "Started microphone via AVAudioEngine at \(CaptureDevices.formatDescription(tapASBD)).",
                details: [
                    "backend": MicrophoneBackendKind.avAudioEngine.rawValue,
                    "attempt": attempt,
                    "inputDevice": deviceName,
                    "inputSampleRate": tapASBD.mSampleRate,
                    "inputChannels": Int(tapASBD.mChannelsPerFrame)
                ]
            ))
            return .stable
        } catch {
            stopBackendOnly()
            throw CaptureError.wrap(error, stage: .micStart, deviceName: deviceName,
                                    isBluetooth: isBluetooth, operation: "Starting AVAudioEngine microphone")
        }
    }

    private func auhalCurrentDevice(_ unit: AudioUnit) -> AudioDeviceID? {
        var dev: AudioDeviceID = 0
        var size = UInt32(MemoryLayout.size(ofValue: dev))
        return AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                    kAudioUnitScope_Global, 0, &dev, &size) == noErr ? dev : nil
    }

    private func avEngineCurrentDevice() -> AudioDeviceID? {
        guard let unit = engine?.inputNode.audioUnit else { return nil }
        return auhalCurrentDevice(unit)
    }

    private func isBackendRunning() -> Bool {
        switch backend {
        case .auhal:
            guard let unit = audioUnit else { return false }
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            let ok = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_IsRunning,
                                          kAudioUnitScope_Global, 0, &running, &size) == noErr
            return ok && running != 0 && auhalCurrentDevice(unit) == deviceID
        case .avAudioEngine:
            return engine?.isRunning == true && avEngineCurrentDevice() == deviceID
        }
    }

    func validateOrReconfigure(forceReconfigure: Bool, periodicCheck: Bool,
                               drainOldQueue: (StreamQueue) throws -> Void,
                               emit: (CaptureDiagnosticEvent) -> Void) throws {
        let pending = flags.consume()
        let renderErrors = bridge.map { auhal_bridge_error_count($0) } ?? 0
        let newRenderError = renderErrors > lastBridgeErrorCount
        let lastRenderStatus = bridge.map { auhal_bridge_last_error($0) } ?? noErr
        lastBridgeErrorCount = renderErrors

        let alive = CaptureDevices.isInputAlive(deviceID)
        if !alive {
            throw CaptureError("Microphone \"\(deviceName)\" was disconnected. Reconnect or select another microphone and retry.",
                               stage: .runtimeValidation)
        }

        let liveASBD = CaptureDevices.inputStreamFormat(deviceID)
        let rateOrChannelChanged: Bool = {
            guard let liveASBD, CaptureDevices.isValidLinearPCM(liveASBD) else { return false }
            return liveASBD.mSampleRate != negotiatedASBD.mSampleRate
                || liveASBD.mChannelsPerFrame != negotiatedASBD.mChannelsPerFrame
        }()

        let shouldReconfigure = forceReconfigure
            || pending.engineConfigChanged
            || rateOrChannelChanged
            || (newRenderError && RouteNegotiationPolicy.isRecoverableStatus(lastRenderStatus))

        if shouldReconfigure {
            let decision = RouteNegotiationPolicy.evaluateFormatTransition(
                previous: negotiatedASBD,
                current: liveASBD,
                deviceStillSameAndAlive: alive,
                reconfigCount: reconfigureCount,
                streamLabel: "Microphone \"\(deviceName)\""
            )
            switch decision {
            case .unchanged:
                if !forceReconfigure && !newRenderError && !pending.engineConfigChanged {
                    if periodicCheck && !isBackendRunning() {
                        throw CaptureError("Microphone capture stopped unexpectedly. Check \"\(deviceName)\" and retry.",
                                           stage: .runtimeValidation)
                    }
                    return
                }
                // Even if HAL format matches, AUHAL render error or AVAudioEngine config change requires restart.
                guard reconfigureCount < RouteNegotiationPolicy.maxMidSessionReconfigurations else {
                    throw CaptureError("Microphone \"\(deviceName)\" encountered repeated route interruptions. Check the connection and retry.",
                                       stage: .liveReconfigure)
                }
            case .fail(let message):
                throw CaptureError(message, stage: .liveReconfigure)
            case .reconfigure:
                break
            }

            let previousDesc = CaptureDevices.formatDescription(negotiatedASBD)
            let nextDesc = liveASBD.map(CaptureDevices.formatDescription) ?? "unknown"
            reconfigureCount += 1
            emit(CaptureDiagnosticEvent(
                stage: .liveReconfigure, kind: "reconfigure",
                message: "Reconfiguring microphone \"\(deviceName)\" (\(previousDesc) -> \(nextDesc), attempt \(reconfigureCount)).",
                details: [
                    "stream": "microphone",
                    "inputDevice": deviceName,
                    "previousFormat": previousDesc,
                    "newFormat": nextDesc,
                    "reconfigureCount": reconfigureCount,
                    "osStatus": newRenderError ? CaptureError.formatOSStatus(lastRenderStatus) : "none"
                ]
            ))

            // Stop producing into the old queue, drain every buffered frame into AudioPipeline,
            // and fold stats + monotonic sequence offset before bringing up the new queue.
            stopBackendOnly()
            if let oldQueue = queue {
                try drainOldQueue(oldQueue)
                foldQueueStats(oldQueue)
                queue = nil
            }
            Thread.sleep(forTimeInterval: isBluetooth ? 0.15 : 0.08)

            // Reconfigure via Input-Only AUHAL for reliability during dynamic route switches.
            var lastError: Error?
            for attempt in 1...RouteNegotiationPolicy.maxAUHALStartupAttempts {
                do {
                    _ = try startAUHALAttempt(attempt: attempt, emit: emit)
                    return
                } catch {
                    lastError = error
                    if RouteNegotiationPolicy.shouldRetryStartup(error: error, attempt: attempt,
                                                                 maxAttempts: RouteNegotiationPolicy.maxAUHALStartupAttempts,
                                                                 configChanged: false) {
                        Thread.sleep(forTimeInterval: RouteNegotiationPolicy.retryDelay(attempt: attempt, isBluetooth: isBluetooth))
                    } else {
                        throw error
                    }
                }
            }
            if let lastError { throw lastError }
        } else if periodicCheck {
            guard isBackendRunning() else {
                throw CaptureError("Microphone input \"\(deviceName)\" was interrupted. Check the input and retry.",
                                   stage: .runtimeValidation)
            }
        }
    }

    private func foldQueueStats(_ q: StreamQueue) {
        accumulatedDropped += ring_drops(q.pointer)
        let ms = AVAudioTime.seconds(forHostTime: ring_max_ticks(q.pointer)) * 1_000
        peakCallbackMS = max(peakCallbackMS, ms)
        nextSequenceOffset = max(nextSequenceOffset, q.nextSequenceOffset)
    }

    func stats() -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double) {
        guard let q = queue else { return (accumulatedDropped, 0, peakCallbackMS) }
        let curMS = AVAudioTime.seconds(forHostTime: ring_max_ticks(q.pointer)) * 1_000
        return (accumulatedDropped + ring_drops(q.pointer),
                ring_occupancy(q.pointer),
                max(peakCallbackMS, curMS))
    }

    private func stopBackendOnly() {
        listeners.removeAll()
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            if let bridge { auhal_bridge_uninstall(bridge) }
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
        if let bridge {
            auhal_bridge_destroy(bridge)
            self.bridge = nil
        }
        if let engine {
            engine.stop()
            if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
            tapInstalled = false
            self.engine = nil
        }
    }

    func stop() {
        stopBackendOnly()
        flags.reset()
    }
}

final class SystemAudioCaptureService {
    static let aggregateName = "Oats AI-Notepad Private Tap"
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var io: AudioDeviceIOProcID?
    private var started = false
    private var selectedProcess: AppChoice?
    private var outputDeviceID: AudioDeviceID?
    private var outputDeviceName = "Default Output"
    private var outputIsBluetooth = false
    private var streamFormat = AudioStreamBasicDescription()

    private let flags = HardwareChangeFlags()
    private let listeners = HALListenerBag()
    private var accumulatedDropped: UInt64 = 0
    private var peakCallbackMS = 0.0
    private var nextSequenceOffset: UInt64 = 0
    private var reconfigureCount = 0

    fileprivate var queue: StreamQueue?

    var currentASBD: AudioStreamBasicDescription { streamFormat }
    var activeOutputDeviceID: AudioDeviceID? { outputDeviceID }
    var hasPendingChange: Bool { flags.hasAny }

    func resetSessionState() {
        accumulatedDropped = 0
        peakCallbackMS = 0
        nextSequenceOffset = 0
        reconfigureCount = 0
        streamFormat = AudioStreamBasicDescription()
        flags.reset()
        queue = nil
    }

    private func installHALListeners() {
        listeners.removeAll()
        if aggregate != 0 {
            listeners.add(object: aggregate, selector: kAudioDevicePropertyStreamFormat,
                          scope: kAudioDevicePropertyScopeInput) { [weak flags] in
                flags?.markFormatChanged()
            }
            listeners.add(object: aggregate, selector: kAudioDevicePropertyNominalSampleRate,
                          scope: kAudioObjectPropertyScopeGlobal) { [weak flags] in
                flags?.markSampleRateChanged()
            }
        }
        if let outID = outputDeviceID, outID != 0 {
            listeners.add(object: outID, selector: kAudioDevicePropertyStreamFormat,
                          scope: kAudioDevicePropertyScopeOutput) { [weak flags] in
                flags?.markFormatChanged()
            }
            listeners.add(object: outID, selector: kAudioDevicePropertyNominalSampleRate,
                          scope: kAudioObjectPropertyScopeGlobal) { [weak flags] in
                flags?.markSampleRateChanged()
            }
        }
        listeners.add(object: CaptureDevices.system,
                      selector: kAudioHardwarePropertyDefaultOutputDevice,
                      scope: kAudioObjectPropertyScopeGlobal) { [weak flags] in
            flags?.markRouteChanged()
        }
    }

    func startAttempt(_ process: AppChoice, attempt: Int,
                      emit: (CaptureDiagnosticEvent) -> Void) throws -> CaptureStartupOrchestrator.AttemptOutcome {
        stopBackendOnly()
        flags.reset()

        guard CaptureDevices.isCurrent(process) else {
            throw CaptureError("The selected audio process \"\(process.name)\" is no longer available.",
                               stage: .validateSources)
        }
        selectedProcess = process
        let currentOutput = CaptureDevices.defaultOutput()
        outputDeviceID = currentOutput
        outputDeviceName = currentOutput.map(CaptureDevices.deviceName) ?? "None"
        outputIsBluetooth = currentOutput.map(CaptureDevices.isBluetooth) ?? false

        do {
            let description = CATapDescription(stereoMixdownOfProcesses: [process.objectID])
            description.name = "Oats AI-Notepad Selected Process"
            description.isPrivate = true
            if #available(macOS 26, *) { description.isProcessRestoreEnabled = false }
            description.muteBehavior = .unmuted
            try CaptureError.check(
                AudioHardwareCreateProcessTap(description, &tap),
                "Creating the selected process tap",
                stage: .systemTapCreate, deviceName: process.name,
                isBluetooth: outputIsBluetooth, isPermissionRelated: true
            )
            guard let tapUID = CaptureDevices.string(tap, kAudioTapPropertyUID) else {
                throw CaptureError("The process tap did not provide its identifier.",
                                   stage: .systemTapCreate, isPermissionRelated: true)
            }
            let config: [String: Any] = [
                kAudioAggregateDeviceNameKey: Self.aggregateName,
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID]]
            ]
            try CaptureError.check(
                AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate),
                "Creating the private tap aggregate device",
                stage: .systemAggregateCreate, deviceName: outputDeviceName,
                isBluetooth: outputIsBluetooth
            )

            // Wait briefly if the freshly created aggregate reports 0 Hz transiently during route settling.
            var stream = AudioStreamBasicDescription()
            var validFormat = false
            for poll in 0..<5 {
                if let queried = CaptureDevices.scalar(aggregate, kAudioDevicePropertyStreamFormat,
                                                       AudioStreamBasicDescription(),
                                                       scope: kAudioDevicePropertyScopeInput),
                   CaptureDevices.isValidLinearPCM(queried) {
                    stream = queried
                    validFormat = true
                    break
                }
                if poll < 4 { Thread.sleep(forTimeInterval: 0.05) }
            }
            guard validFormat, let format = AVAudioFormat(streamDescription: &stream) else {
                throw CaptureError.audioFailure(
                    stage: .systemFormatNegotiate, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: outputDeviceName, isBluetooth: outputIsBluetooth,
                    operation: "Reading process tap audio format",
                    tapFormat: CaptureDevices.formatDescription(stream)
                )
            }

            let outFormat = currentOutput.flatMap(CaptureDevices.outputStreamFormat)
            emit(CaptureDiagnosticEvent(
                stage: .systemFormatNegotiate, kind: "format",
                message: "Negotiated process tap format for \(process.name): \(CaptureDevices.formatDescription(stream)).",
                details: [
                    "attempt": attempt,
                    "application": process.name,
                    "outputDevice": outputDeviceName,
                    "outputDeviceID": Int(currentOutput ?? 0),
                    "outputTransport": CaptureDevices.transportLabel(currentOutput.map(CaptureDevices.transportType) ?? 0),
                    "outputSampleRate": outFormat?.mSampleRate ?? stream.mSampleRate,
                    "outputChannels": Int(outFormat?.mChannelsPerFrame ?? stream.mChannelsPerFrame),
                    "tapSampleRate": stream.mSampleRate,
                    "tapChannels": Int(stream.mChannelsPerFrame),
                    "tapFormat": CaptureDevices.formatDescription(stream),
                    "hardwareFormat": outFormat.map(CaptureDevices.formatDescription) ?? "unknown"
                ]
            ))

            streamFormat = stream
            let streamQueue = try StreamQueue(format: format, sequenceOffset: nextSequenceOffset)
            queue = streamQueue
            try CaptureError.check(
                ring_install_io(aggregate, streamQueue.pointer, &io),
                "Installing process tap audio callback",
                stage: .systemStart, deviceName: outputDeviceName, isBluetooth: outputIsBluetooth
            )
            installHALListeners()
            try CaptureError.check(
                AudioDeviceStart(aggregate, io),
                "Starting process audio capture",
                stage: .systemStart, deviceName: process.name,
                isBluetooth: outputIsBluetooth, isPermissionRelated: true
            )
            started = true

            // Post-start format revalidation on the aggregate.
            _ = flags.consume()
            if let postStream = CaptureDevices.scalar(aggregate, kAudioDevicePropertyStreamFormat,
                                                      AudioStreamBasicDescription(),
                                                      scope: kAudioDevicePropertyScopeInput),
               CaptureDevices.isValidLinearPCM(postStream),
               !CaptureDevices.formatsMatch(postStream, streamFormat) {
                emit(CaptureDiagnosticEvent(
                    stage: .systemStart, kind: "routeChange",
                    message: "Process tap format shifted during start (\(CaptureDevices.formatDescription(streamFormat)) -> \(CaptureDevices.formatDescription(postStream))).",
                    details: [
                        "attempt": attempt,
                        "previousFormat": CaptureDevices.formatDescription(streamFormat),
                        "liveFormat": CaptureDevices.formatDescription(postStream)
                    ]
                ))
                stopBackendOnly()
                queue = nil
                throw CaptureError.audioFailure(
                    stage: .systemStart, status: kAudioUnitErr_FormatNotSupported,
                    deviceName: outputDeviceName, isBluetooth: outputIsBluetooth,
                    operation: "Post-start process tap format validation",
                    hardwareFormat: CaptureDevices.formatDescription(postStream),
                    tapFormat: CaptureDevices.formatDescription(streamFormat)
                )
            }

            emit(CaptureDiagnosticEvent(
                stage: .systemStart, kind: "stage",
                message: "Started process audio tap at \(CaptureDevices.formatDescription(streamFormat)).",
                details: [
                    "attempt": attempt,
                    "outputDevice": outputDeviceName,
                    "outputSampleRate": streamFormat.mSampleRate,
                    "outputChannels": Int(streamFormat.mChannelsPerFrame)
                ]
            ))
            return .stable
        } catch {
            stopBackendOnly()
            queue = nil
            throw CaptureError.wrap(error, stage: .systemStart, deviceName: outputDeviceName,
                                    isBluetooth: outputIsBluetooth,
                                    operation: "Starting process audio capture")
        }
    }

    fileprivate func validateOrReconfigure(forceReconfigure: Bool, periodicCheck: Bool,
                                           drainOldQueue: (StreamQueue) throws -> Void,
                                           emit: (CaptureDiagnosticEvent) -> Void) throws {
        let pending = flags.consume()
        guard let process = selectedProcess, CaptureDevices.isCurrent(process) else {
            throw CaptureError("The selected audio process exited. Select an audio process and retry.",
                               stage: .runtimeValidation)
        }

        let liveOutput = CaptureDevices.defaultOutput()
        if liveOutput != outputDeviceID {
            let newName = liveOutput.map(CaptureDevices.deviceName) ?? "None"
            emit(CaptureDiagnosticEvent(
                stage: .runtimeValidation, kind: "routeChange",
                message: "Default output device changed from \(outputDeviceName) to \(newName).",
                details: [
                    "previousOutputDevice": outputDeviceName,
                    "newOutputDevice": newName,
                    "previousOutputID": Int(outputDeviceID ?? 0),
                    "newOutputID": Int(liveOutput ?? 0)
                ]
            ))
            throw CaptureError("The output audio device changed from \"\(outputDeviceName)\" to \"\(newName)\". Check the audio route before resuming.",
                               stage: .runtimeValidation)
        }

        let liveAggregate = CaptureDevices.scalar(aggregate, kAudioDevicePropertyStreamFormat,
                                                  AudioStreamBasicDescription(),
                                                  scope: kAudioDevicePropertyScopeInput)
        let formatChanged = liveAggregate.map { !CaptureDevices.formatsMatch($0, streamFormat) } ?? false

        if forceReconfigure || formatChanged || (pending.formatChanged && formatChanged) {
            let decision = RouteNegotiationPolicy.evaluateFormatTransition(
                previous: streamFormat,
                current: liveAggregate,
                deviceStillSameAndAlive: liveOutput == outputDeviceID && aggregate != 0,
                reconfigCount: reconfigureCount,
                streamLabel: "Application audio tap (\(outputDeviceName))"
            )
            switch decision {
            case .unchanged:
                if !forceReconfigure { return }
                guard reconfigureCount < RouteNegotiationPolicy.maxMidSessionReconfigurations else {
                    throw CaptureError("Application audio tap encountered repeated format changes. Check the audio route and retry.",
                                       stage: .liveReconfigure)
                }
            case .fail(let message):
                throw CaptureError(message, stage: .liveReconfigure)
            case .reconfigure:
                break
            }

            let previousDesc = CaptureDevices.formatDescription(streamFormat)
            let nextDesc = liveAggregate.map(CaptureDevices.formatDescription) ?? "unknown"
            reconfigureCount += 1
            emit(CaptureDiagnosticEvent(
                stage: .liveReconfigure, kind: "reconfigure",
                message: "Reconfiguring process tap for \(outputDeviceName) (\(previousDesc) -> \(nextDesc), attempt \(reconfigureCount)).",
                details: [
                    "stream": "system",
                    "outputDevice": outputDeviceName,
                    "previousFormat": previousDesc,
                    "newFormat": nextDesc,
                    "reconfigureCount": reconfigureCount
                ]
            ))

            // Stop IOProc first so no new frames enter the old ring, then drain and fold stats.
            if started { AudioDeviceStop(aggregate, io); started = false }
            if let existingIO = io { AudioDeviceDestroyIOProcID(aggregate, existingIO); io = nil }
            if let oldQueue = queue {
                try drainOldQueue(oldQueue)
                foldQueueStats(oldQueue)
                queue = nil
            }

            // Fast path: swap IOProc + StreamQueue on the existing aggregate if format is valid.
            if var fresh = CaptureDevices.scalar(aggregate, kAudioDevicePropertyStreamFormat,
                                                 AudioStreamBasicDescription(),
                                                 scope: kAudioDevicePropertyScopeInput),
               CaptureDevices.isValidLinearPCM(fresh),
               let freshFormat = AVAudioFormat(streamDescription: &fresh) {
                do {
                    let newQueue = try StreamQueue(format: freshFormat, sequenceOffset: nextSequenceOffset)
                    var newIO: AudioDeviceIOProcID?
                    try CaptureError.check(ring_install_io(aggregate, newQueue.pointer, &newIO),
                                           "Reinstalling process tap callback", stage: .liveReconfigure,
                                           deviceName: outputDeviceName, isBluetooth: outputIsBluetooth)
                    io = newIO
                    try CaptureError.check(AudioDeviceStart(aggregate, newIO),
                                           "Restarting process tap after format change", stage: .liveReconfigure,
                                           deviceName: outputDeviceName, isBluetooth: outputIsBluetooth)
                    started = true
                    streamFormat = fresh
                    queue = newQueue
                    return
                } catch {
                    // Fall through to full aggregate + tap rebuild below.
                }
            }

            // Full rebuild fallback if fast IOProc swap did not succeed.
            Thread.sleep(forTimeInterval: outputIsBluetooth ? 0.15 : 0.08)
            var lastError: Error?
            for attempt in 1...RouteNegotiationPolicy.maxSystemTapStartupAttempts {
                do {
                    _ = try startAttempt(process, attempt: attempt, emit: emit)
                    return
                } catch {
                    lastError = error
                    if RouteNegotiationPolicy.shouldRetryStartup(error: error, attempt: attempt,
                                                                 maxAttempts: RouteNegotiationPolicy.maxSystemTapStartupAttempts,
                                                                 configChanged: false) {
                        Thread.sleep(forTimeInterval: RouteNegotiationPolicy.retryDelay(attempt: attempt, isBluetooth: outputIsBluetooth))
                    } else {
                        throw error
                    }
                }
            }
            if let lastError { throw lastError }
        } else if periodicCheck {
            guard liveAggregate != nil else {
                throw CaptureError("The output device or its audio format became unavailable. Check the route and retry.",
                                   stage: .runtimeValidation)
            }
        }
    }

    private func foldQueueStats(_ q: StreamQueue) {
        accumulatedDropped += ring_drops(q.pointer)
        let ms = AVAudioTime.seconds(forHostTime: ring_max_ticks(q.pointer)) * 1_000
        peakCallbackMS = max(peakCallbackMS, ms)
        nextSequenceOffset = max(nextSequenceOffset, q.nextSequenceOffset)
    }

    func stats() -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double) {
        guard let q = queue else { return (accumulatedDropped, 0, peakCallbackMS) }
        let curMS = AVAudioTime.seconds(forHostTime: ring_max_ticks(q.pointer)) * 1_000
        return (accumulatedDropped + ring_drops(q.pointer),
                ring_occupancy(q.pointer),
                max(peakCallbackMS, curMS))
    }

    private func stopBackendOnly() {
        listeners.removeAll()
        if started { AudioDeviceStop(aggregate, io) }
        if let io { AudioDeviceDestroyIOProcID(aggregate, io) }
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        started = false
        io = nil
        aggregate = 0
        tap = 0
    }

    func stop() {
        stopBackendOnly()
        flags.reset()
    }
}

/// Lifecycle, drain, and stats calls are serialized by the capture coordinator.
/// PCM handed to the consumer is borrowed until the next read.
final class HardwareCapture {
    var diagnostic: ((CaptureDiagnosticEvent) -> Void)?
    private let startupQueues = StartupMicrophoneQueues()
    private let microphone = MicrophoneCaptureService()
    private let system = SystemAudioCaptureService()
    private typealias Statistics = (dropped: UInt64, occupancy: Double, maxCallbackMS: Double)
    private var lastMicrophoneStats: Statistics = (0, 0, 0)
    private var lastSystemStats: Statistics = (0, 0, 0)
    private var active = false
    private var lastValidation = 0.0

    private func emitDiagnostic(_ event: CaptureDiagnosticEvent) {
        if event.kind == "error" {
            audioLog.error("[\(event.stage.rawValue, privacy: .public)] \(event.message, privacy: .public)")
        } else {
            audioLog.info("[\(event.stage.rawValue, privacy: .public)] \(event.message, privacy: .public)")
        }
        diagnostic?(event)
    }

    func start(input: UInt32, process: AppChoice) throws {
        guard !active else { throw CaptureError("Capture is already running.", stage: .validateSources) }
        lastMicrophoneStats = (0, 0, 0)
        lastSystemStats = (0, 0, 0)

        // Stage 1: Validate selected sources and inspect route topology before touching hardware.
        guard CaptureDevices.isInputAlive(input) else {
            let err = CaptureError("The selected microphone is unavailable or disconnected. Refresh capture sources and retry.",
                                   stage: .validateSources)
            emitFailure(err)
            throw err
        }
        guard CaptureDevices.isCurrent(process) else {
            let err = CaptureError("The selected audio process is no longer running. Refresh capture sources and retry.",
                                   stage: .validateSources)
            emitFailure(err)
            throw err
        }

        let context = CaptureDevices.routeContext(for: input)
        let preferredBackend = RouteNegotiationPolicy.preferredMicrophoneBackend(for: context)
        let preInputASBD = CaptureDevices.inputStreamFormat(input)
        let preOutputASBD = context.defaultOutputID.flatMap(CaptureDevices.outputStreamFormat)

        emitDiagnostic(CaptureDiagnosticEvent(
            stage: .validateSources, kind: "stage",
            message: "Route inspection: mic=\"\(context.selectedInputName)\" (\(CaptureDevices.transportLabel(context.selectedInputTransport))), output=\"\(context.defaultOutputName ?? "None")\" (\(CaptureDevices.transportLabel(context.defaultOutputTransport ?? 0))), backend=\(preferredBackend.rawValue).",
            details: [
                "inputDevice": context.selectedInputName,
                "inputDeviceID": Int(context.selectedInputID),
                "inputTransport": CaptureDevices.transportLabel(context.selectedInputTransport),
                "inputSampleRate": preInputASBD?.mSampleRate ?? 0,
                "inputChannels": Int(preInputASBD?.mChannelsPerFrame ?? 0),
                "outputDevice": context.defaultOutputName ?? "None",
                "outputDeviceID": Int(context.defaultOutputID ?? 0),
                "outputTransport": CaptureDevices.transportLabel(context.defaultOutputTransport ?? 0),
                "outputSampleRate": preOutputASBD?.mSampleRate ?? 0,
                "outputChannels": Int(preOutputASBD?.mChannelsPerFrame ?? 0),
                "backend": preferredBackend.rawValue,
                "involvesBluetooth": context.involvesBluetooth,
                "protectsBluetoothPlayback": context.protectsBluetoothPlayback
            ]
        ))

        microphone.resetSessionState(device: input, context: context)
        system.resetSessionState()

        do {
            // Stage 2-4: Start microphone first (so Bluetooth HFP transitions settle before
            // creating the process tap; 5-second CaptureRing absorbs mic audio with zero loss),
            // settle Bluetooth route if needed, then start system process tap.
            let activeBackend = try CaptureStartupOrchestrator.run(.init(
                preferredBackend: preferredBackend,
                isBluetoothMic: context.isSelectedInputBluetooth,
                startAVEngine: { [self] attempt in
                    try microphone.startAVEngineAttempt(attempt: attempt, emit: emitDiagnostic)
                },
                startAUHAL: { [self] attempt in
                    try microphone.startAUHALAttempt(attempt: attempt, emit: emitDiagnostic)
                },
                settleBluetooth: { [self] in
                    try settleBluetoothAfterMicStart(context: context, preOutputASBD: preOutputASBD)
                },
                startSystemTap: { [self] attempt in
                    try system.startAttempt(process, attempt: attempt, emit: emitDiagnostic)
                },
                sleep: { Thread.sleep(forTimeInterval: $0) },
                onEvent: emitDiagnostic
            ))

            active = true
            lastValidation = ProcessInfo.processInfo.systemUptime

            emitDiagnostic(CaptureDiagnosticEvent(
                stage: .postStartValidate, kind: "stage",
                message: "Capture active (\(activeBackend.rawValue)): mic=\(CaptureDevices.formatDescription(microphone.currentASBD)), app=\(CaptureDevices.formatDescription(system.currentASBD)).",
                details: [
                    "backend": activeBackend.rawValue,
                    "inputDevice": context.selectedInputName,
                    "inputTransport": CaptureDevices.transportLabel(context.selectedInputTransport),
                    "inputSampleRate": microphone.currentASBD.mSampleRate,
                    "inputChannels": Int(microphone.currentASBD.mChannelsPerFrame),
                    "outputDevice": system.activeOutputDeviceID.map(CaptureDevices.deviceName) ?? "None",
                    "outputSampleRate": system.currentASBD.mSampleRate,
                    "outputChannels": Int(system.currentASBD.mChannelsPerFrame),
                    "hardwareFormat": CaptureDevices.formatDescription(microphone.currentASBD),
                    "tapFormat": CaptureDevices.formatDescription(system.currentASBD)
                ]
            ))
        } catch {
            let wrapped = CaptureError.wrap(error, stage: .micStart,
                                            deviceName: context.selectedInputName,
                                            isBluetooth: context.involvesBluetooth,
                                            operation: "Starting audio capture")
            emitFailure(wrapped)
            stop()
            if let current = microphone.queue { startupQueues.retain(current) }
            let invalidated = startupQueues.discard()
            emitDiagnostic(CaptureDiagnosticEvent(stage: .bluetoothSettle, kind: "startupQueue",
                message: "Microphone pre-roll invalidated because capture startup failed.",
                details: ["invalidatedFrames": invalidated, "unexpectedLossFrames": microphone.stats().dropped]))
            microphone.queue = nil
            system.queue = nil
            throw wrapped
        }
    }

    private func settleBluetoothAfterMicStart(context: RouteContext,
                                              preOutputASBD: AudioStreamBasicDescription?) throws {
        guard RouteNegotiationPolicy.shouldSettleAfterMicrophoneStart(context: context) else { return }
        let timeout = RouteNegotiationPolicy.bluetoothSettleTimeout(context: context)
        let startedAt = ProcessInfo.processInfo.systemUptime
        var lastObservedOutput = preOutputASBD
        var lastChangeTime = startedAt
        var outputTransitioned = false

        while true {
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = now - startedAt

            // If the microphone itself shifted format during Bluetooth activation, reconfigure immediately.
            if microphone.hasPendingChange {
                try microphone.validateOrReconfigure(
                    forceReconfigure: false,
                    periodicCheck: false,
                    drainOldQueue: startupQueues.retain,
                    emit: emitDiagnostic
                )
            }
            guard CaptureDevices.isInputAlive(context.selectedInputID) else {
                throw CaptureError("Bluetooth microphone \"\(context.selectedInputName)\" disconnected during profile activation.",
                                   stage: .bluetoothSettle)
            }

            if let outID = CaptureDevices.defaultOutput(),
               let currentOut = CaptureDevices.outputStreamFormat(outID),
               CaptureDevices.isValidLinearPCM(currentOut) {
                if let last = lastObservedOutput {
                    if !CaptureDevices.formatsMatch(last, currentOut) {
                        outputTransitioned = true
                        lastObservedOutput = currentOut
                        lastChangeTime = now
                    }
                } else {
                    lastObservedOutput = currentOut
                    lastChangeTime = now
                }
            }

            if elapsed >= timeout { break }
            if outputTransitioned && (now - lastChangeTime) >= 0.15 { break }
            if !context.isDefaultOutputBluetooth && elapsed >= 0.15 { break }
            if !outputTransitioned && elapsed >= 0.45 && (lastObservedOutput?.mSampleRate ?? 0) <= 24_000 { break }

            Thread.sleep(forTimeInterval: 0.05)
        }

        let settleMS = (ProcessInfo.processInfo.systemUptime - startedAt) * 1000
        let settledInput = CaptureDevices.inputStreamFormat(context.selectedInputID)
        emitDiagnostic(CaptureDiagnosticEvent(
            stage: .bluetoothSettle, kind: "stage",
            message: String(format: "Bluetooth route settled in %.0f ms (outputTransitioned=%@, input=%@, output=%@).",
                            settleMS, outputTransitioned ? "true" : "false",
                            settledInput.map(CaptureDevices.formatDescription) ?? "unknown",
                            lastObservedOutput.map(CaptureDevices.formatDescription) ?? "unknown"),
            details: [
                "settleDurationMS": settleMS,
                "outputTransitioned": outputTransitioned,
                "inputSampleRate": settledInput?.mSampleRate ?? microphone.currentASBD.mSampleRate,
                "inputChannels": Int(settledInput?.mChannelsPerFrame ?? microphone.currentASBD.mChannelsPerFrame),
                "outputSampleRate": lastObservedOutput?.mSampleRate ?? 0,
                "outputChannels": Int(lastObservedOutput?.mChannelsPerFrame ?? 0),
                "hardwareFormat": settledInput.map(CaptureDevices.formatDescription) ?? "unknown",
                "outputFormat": lastObservedOutput.map(CaptureDevices.formatDescription) ?? "unknown"
            ]
        ))
    }

    private func emitFailure(_ error: CaptureError) {
        var details: [String: Any] = [
            "failedStage": (error.stage ?? .micStart).rawValue,
            "isPermissionRelated": error.isPermissionRelated
        ]
        if let status = error.status {
            details["osStatus"] = Int(status)
            details["osStatusCode"] = CaptureError.formatOSStatus(status)
        }
        if let tech = error.technicalDetail {
            details["technicalDetail"] = tech
        }
        emitDiagnostic(CaptureDiagnosticEvent(
            stage: error.stage ?? .micStart,
            kind: "error",
            message: error.message,
            details: details
        ))
    }

    func stop() {
        microphone.stop()
        system.stop()
        active = false
    }

    deinit { stop() }

    func drain(_ consume: (Bool, AVAudioPCMBuffer, UInt64, Double?, UInt64) throws -> Void) throws {
        defer {
            if !active {
                let stranded = startupQueues.discard()
                if stranded > 0 {
                    emitDiagnostic(CaptureDiagnosticEvent(stage: .bluetoothSettle, kind: "startupQueue",
                        message: "Stopped before all retained microphone queues could drain.",
                        details: ["unexpectedLossFrames": stranded]))
                }
                lastMicrophoneStats = stats(microphone: true)
                lastSystemStats = stats(microphone: false)
                microphone.queue = nil
                system.queue = nil
            }
        }
        // Keep active ticks bounded (128 packets ~ 1.36 s @ 48 kHz/512) while draining
        // completely when stopped/suspended.
        let limit = active ? 128 : Int(ring_slot_count)
        try startupQueues.drain(consume: { try consume(true, $0, $1, $2, $3) }, report: emitDiagnostic)
        let micLayoutInvalid = try microphone.queue?.read(maxPackets: limit) { try consume(true, $0, $1, $2, $3) } ?? false
        let sysLayoutInvalid = try system.queue?.read(maxPackets: limit) { try consume(false, $0, $1, $2, $3) } ?? false

        if active {
            let now = ProcessInfo.processInfo.systemUptime
            let periodic = now - lastValidation >= 1.0
            if periodic { lastValidation = now }

            if micLayoutInvalid || microphone.hasPendingChange || periodic {
                do {
                    try microphone.validateOrReconfigure(
                        forceReconfigure: micLayoutInvalid,
                        periodicCheck: periodic,
                        drainOldQueue: { queue in
                            _ = try queue.read(maxPackets: Int(ring_slot_count)) { try consume(true, $0, $1, $2, $3) }
                        },
                        emit: emitDiagnostic
                    )
                } catch {
                    let wrapped = CaptureError.wrap(error, stage: .runtimeValidation,
                                                    deviceName: nil, isBluetooth: false,
                                                    operation: "Validating microphone stream")
                    emitFailure(wrapped)
                    throw wrapped
                }
            }

            if sysLayoutInvalid || system.hasPendingChange || periodic {
                do {
                    try system.validateOrReconfigure(
                        forceReconfigure: sysLayoutInvalid,
                        periodicCheck: periodic,
                        drainOldQueue: { queue in
                            _ = try queue.read(maxPackets: Int(ring_slot_count)) { try consume(false, $0, $1, $2, $3) }
                        },
                        emit: emitDiagnostic
                    )
                } catch {
                    let wrapped = CaptureError.wrap(error, stage: .runtimeValidation,
                                                    deviceName: nil, isBluetooth: false,
                                                    operation: "Validating application audio stream")
                    emitFailure(wrapped)
                    throw wrapped
                }
            }
        }
    }

    func stats(microphone: Bool) -> (dropped: UInt64, occupancy: Double, maxCallbackMS: Double) {
        if !active && (microphone ? self.microphone.queue == nil : system.queue == nil) {
            return microphone ? lastMicrophoneStats : lastSystemStats
        }
        return microphone ? self.microphone.stats() : system.stats()
    }
}
