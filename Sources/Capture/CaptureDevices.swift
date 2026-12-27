import AppKit
import AVFoundation
import AudioToolbox
import CoreAudio

struct InputChoice: Identifiable, Hashable {
    let id: UInt32
    let name: String
}

struct AppChoice: Identifiable, Hashable {
    let id: Int32
    let name: String
    let objectID: AudioObjectID
}

enum CaptureInitStage: String {
    case validateSources = "validateSources"
    case micBackendSelect = "micBackendSelect"
    case micPrepare = "micPrepare"
    case micFormatNegotiate = "micFormatNegotiate"
    case micStart = "micStart"
    case bluetoothSettle = "bluetoothSettle"
    case systemTapCreate = "systemTapCreate"
    case systemAggregateCreate = "systemAggregateCreate"
    case systemFormatNegotiate = "systemFormatNegotiate"
    case systemStart = "systemStart"
    case postStartValidate = "postStartValidate"
    case liveReconfigure = "liveReconfigure"
    case runtimeValidation = "runtimeValidation"
}

struct CaptureDiagnosticEvent {
    let stage: CaptureInitStage
    let kind: String
    let message: String
    let details: [String: Any]
    let hostTime: UInt64

    init(stage: CaptureInitStage, kind: String, message: String,
         details: [String: Any] = [:], hostTime: UInt64 = mach_absolute_time()) {
        self.stage = stage
        self.kind = kind
        self.message = message
        self.details = details
        self.hostTime = hostTime
    }
}

struct CaptureError: LocalizedError {
    let message: String
    let stage: CaptureInitStage?
    let status: OSStatus?
    let technicalDetail: String?
    let isPermissionRelated: Bool

    var errorDescription: String? { message }

    init(_ message: String, stage: CaptureInitStage? = nil, status: OSStatus? = nil,
         technicalDetail: String? = nil, isPermissionRelated: Bool = false) {
        self.message = message
        self.stage = stage
        self.status = status
        self.technicalDetail = technicalDetail
        self.isPermissionRelated = isPermissionRelated
    }

    static func check(_ status: OSStatus, _ operation: String,
                      stage: CaptureInitStage? = nil,
                      deviceName: String? = nil,
                      isBluetooth: Bool = false,
                      isPermissionRelated: Bool = false) throws {
        guard status == noErr else {
            throw audioFailure(stage: stage, status: status, deviceName: deviceName,
                               isBluetooth: isBluetooth, operation: operation,
                               isPermissionRelated: isPermissionRelated)
        }
    }

    static func formatOSStatus(_ status: OSStatus) -> String {
        let label: String?
        switch status {
        case kAudioUnitErr_FormatNotSupported: label = "kAudioUnitErr_FormatNotSupported"
        case kAudioUnitErr_FailedInitialization: label = "kAudioUnitErr_FailedInitialization"
        case kAudioUnitErr_TooManyFramesToProcess: label = "kAudioUnitErr_TooManyFramesToProcess"
        case kAudioUnitErr_CannotDoInCurrentContext: label = "kAudioUnitErr_CannotDoInCurrentContext"
        case kAudioUnitErr_InvalidPropertyValue: label = "kAudioUnitErr_InvalidPropertyValue"
        case kAudioUnitErr_InvalidProperty: label = "kAudioUnitErr_InvalidProperty"
        case kAudioUnitErr_InvalidScope: label = "kAudioUnitErr_InvalidScope"
        case kAudioUnitErr_InvalidElement: label = "kAudioUnitErr_InvalidElement"
        case kAudioUnitErr_Unauthorized: label = "kAudioUnitErr_Unauthorized"
        case kAudioHardwareBadObjectError: label = "kAudioHardwareBadObjectError"
        case kAudioHardwareBadDeviceError: label = "kAudioHardwareBadDeviceError"
        case kAudioHardwareUnsupportedOperationError: label = "kAudioHardwareUnsupportedOperationError"
        case kAudioHardwareNotRunningError: label = "kAudioHardwareNotRunningError"
        case kAudioDeviceUnsupportedFormatError: label = "kAudioDeviceUnsupportedFormatError"
        default: label = nil
        }
        let u = UInt32(bitPattern: status)
        let bytes = [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF),
                     UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
        let fourCC: String? = bytes.allSatisfy { $0 >= 32 && $0 <= 126 }
            ? "'\(String(bytes: bytes, encoding: .ascii) ?? "")'"
            : nil
        if let label, let fourCC { return "\(status) (\(label), \(fourCC))" }
        if let label { return "\(status) (\(label))" }
        if let fourCC { return "\(status) (\(fourCC))" }
        return "\(status)"
    }

    static func audioFailure(stage: CaptureInitStage?, status: OSStatus,
                             deviceName: String? = nil, isBluetooth: Bool = false,
                             operation: String,
                             hardwareFormat: String? = nil, tapFormat: String? = nil,
                             isPermissionRelated: Bool = false) -> CaptureError {
        let target = deviceName.map { "\"\($0)\"" } ?? "the selected audio device"
        let codeText = formatOSStatus(status)
        var techParts = ["\(operation) failed with OSStatus \(codeText)"]
        if let stage { techParts.append("stage=\(stage.rawValue)") }
        if let hardwareFormat { techParts.append("hardwareFormat=\(hardwareFormat)") }
        if let tapFormat { techParts.append("tapFormat=\(tapFormat)") }
        let technical = techParts.joined(separator: "; ")

        let userMessage: String
        var permissionFlag = isPermissionRelated
        switch status {
        case kAudioUnitErr_FormatNotSupported, kAudioDeviceUnsupportedFormatError:
            if isBluetooth {
                userMessage = "Could not negotiate a compatible audio format for Bluetooth microphone \(target) while switching profiles. Retry capture, or select the built-in MacBook microphone to keep Bluetooth audio in high-quality playback mode."
            } else {
                userMessage = "Audio format negotiation failed for \(target) (hardware and capture formats did not match). Check the device format in Audio MIDI Setup and retry."
            }
        case kAudioUnitErr_FailedInitialization:
            if isBluetooth {
                userMessage = "Bluetooth audio device \(target) failed to initialize during profile activation. Wait a moment for the headset connection to settle and retry."
            } else {
                userMessage = "Audio initialization failed for \(target). Confirm the device is connected and not held exclusively by another app, then retry."
            }
        case kAudioUnitErr_CannotDoInCurrentContext:
            userMessage = "The audio route for \(target) was still switching profiles during startup. Wait a moment and retry."
        case kAudioUnitErr_TooManyFramesToProcess:
            userMessage = "\(target) delivered more frames per callback than supported. Retry capture or check device buffer settings."
        case kAudioUnitErr_Unauthorized:
            permissionFlag = true
            userMessage = "Audio capture permission was denied for \(target). Review Microphone and System Audio Recording in Privacy & Security, then retry."
        case kAudioHardwareBadObjectError, kAudioHardwareBadDeviceError:
            userMessage = "\(target) became unavailable or reset while changing audio routes. Refresh capture sources and retry."
        case kAudioHardwareNotRunningError:
            userMessage = "\(target) stopped responding during audio setup. Confirm the device is active and retry."
        default:
            if permissionFlag || stage == .systemTapCreate || stage == .systemStart {
                permissionFlag = true
                userMessage = "\(operation) failed (\(codeText)). Check System Audio Recording access and confirm the selected application is still running."
            } else if isBluetooth {
                userMessage = "\(operation) failed for Bluetooth device \(target) (\(codeText)). Retry capture, or switch to the built-in microphone while keeping Bluetooth headphones for output."
            } else {
                userMessage = "\(operation) failed for \(target) (\(codeText)). Check the selected device and retry."
            }
        }
        return CaptureError(userMessage, stage: stage, status: status,
                            technicalDetail: technical, isPermissionRelated: permissionFlag)
    }

    static func wrap(_ error: Error, stage: CaptureInitStage, deviceName: String?,
                     isBluetooth: Bool, operation: String,
                     hardwareFormat: String? = nil, tapFormat: String? = nil) -> CaptureError {
        if let existing = error as? CaptureError {
            if existing.stage == nil {
                return CaptureError(existing.message, stage: stage, status: existing.status,
                                    technicalDetail: existing.technicalDetail,
                                    isPermissionRelated: existing.isPermissionRelated)
            }
            return existing
        }
        if let status = RouteNegotiationPolicy.extractOSStatus(from: error) {
            return audioFailure(stage: stage, status: status, deviceName: deviceName,
                                isBluetooth: isBluetooth, operation: operation,
                                hardwareFormat: hardwareFormat, tapFormat: tapFormat)
        }
        return CaptureError("\(operation) failed: \(error.localizedDescription)",
                            stage: stage, status: nil,
                            technicalDetail: "\(operation): \(String(describing: error))",
                            isPermissionRelated: stage == .systemTapCreate || stage == .systemStart)
    }
}

enum CaptureDevices {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func scalar<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          _ initial: T, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var key = address(selector, scope)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let result = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0.baseAddress!)
        }
        return result == noErr && size == MemoryLayout<T>.size ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        let empty: Unmanaged<CFString>? = nil
        guard let result = scalar(object, selector, empty), let string = result else { return nil }
        return string.takeRetainedValue() as String
    }

    static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var key = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &key, 0, nil, &size) == noErr,
              size > 0, size % 4 == 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        let result = objects.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0.baseAddress!)
        }
        return result == noErr ? Array(objects.prefix(Int(size) / 4)) : []
    }

    static func inputs() -> [InputChoice] {
        objects(system, kAudioHardwarePropertyDevices).compactMap { id in
            guard !objects(id, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput).isEmpty,
                  let name = string(id, kAudioObjectPropertyName),
                  name != SystemAudioCaptureService.aggregateName else { return nil }
            return InputChoice(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func defaultInput() -> UInt32? {
        scalar(system, kAudioHardwarePropertyDefaultInputDevice, UInt32(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    static func defaultOutput() -> UInt32? {
        scalar(system, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    static func applications() -> [AppChoice] {
        objects(system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
            guard let pid = scalar(object, kAudioProcessPropertyPID, pid_t(0)), pid > 0, pid != getpid(),
                  scalar(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 else { return nil }
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? string(object, kAudioProcessPropertyBundleID) ?? "Audio process"
            return AppChoice(id: pid, name: "\(name) (PID \(pid))", objectID: object)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func isCurrent(_ choice: AppChoice) -> Bool {
        choice.id > 0 && choice.id != getpid() && choice.objectID != 0 &&
        scalar(choice.objectID, kAudioProcessPropertyPID, pid_t(0)) == choice.id
    }

    static func isInputAlive(_ device: AudioDeviceID) -> Bool {
        device != 0 && scalar(device, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1
    }

    static func deviceName(_ device: AudioDeviceID) -> String {
        guard device != 0 else { return "None" }
        return string(device, kAudioObjectPropertyName) ?? "Device \(device)"
    }

    static func transportType(_ device: AudioDeviceID) -> UInt32 {
        guard device != 0 else { return kAudioDeviceTransportTypeUnknown }
        return scalar(device, kAudioDevicePropertyTransportType, UInt32(kAudioDeviceTransportTypeUnknown))
            ?? kAudioDeviceTransportTypeUnknown
    }

    static func isBluetoothTransport(_ transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    static func isBluetooth(_ device: AudioDeviceID) -> Bool {
        isBluetoothTransport(transportType(device))
    }

    static func transportLabel(_ transport: UInt32) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "Built-in"
        case kAudioDeviceTransportTypeBluetooth: return "Bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth LE"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        case kAudioDeviceTransportTypeAggregate: return "Aggregate"
        case kAudioDeviceTransportTypeAutoAggregate: return "AutoAggregate"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeContinuityCaptureWired: return "Continuity Wired"
        case kAudioDeviceTransportTypeContinuityCaptureWireless: return "Continuity Wireless"
        case kAudioDeviceTransportTypePCI: return "PCI"
        case kAudioDeviceTransportTypeFireWire: return "FireWire"
        default: return "Unknown(\(transport))"
        }
    }

    static func nominalSampleRate(_ device: AudioDeviceID) -> Double? {
        guard device != 0 else { return nil }
        return scalar(device, kAudioDevicePropertyNominalSampleRate, Double(0))
            .flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    static func inputStreamFormat(_ device: AudioDeviceID) -> AudioStreamBasicDescription? {
        guard device != 0 else { return nil }
        return scalar(device, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(),
                      scope: kAudioDevicePropertyScopeInput)
    }

    static func outputStreamFormat(_ device: AudioDeviceID) -> AudioStreamBasicDescription? {
        guard device != 0 else { return nil }
        return scalar(device, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(),
                      scope: kAudioDevicePropertyScopeOutput)
    }

    static func bufferFrameSize(_ device: AudioDeviceID) -> UInt32? {
        guard device != 0 else { return nil }
        return scalar(device, kAudioDevicePropertyBufferFrameSize, UInt32(0)).flatMap { $0 > 0 ? $0 : nil }
    }

    static func isValidLinearPCM(_ asbd: AudioStreamBasicDescription) -> Bool {
        asbd.mFormatID == kAudioFormatLinearPCM
            && asbd.mSampleRate.isFinite
            && (8_000...384_000).contains(asbd.mSampleRate)
            && (1...32).contains(asbd.mChannelsPerFrame)
            && asbd.mFramesPerPacket == 1
            && asbd.mBytesPerFrame > 0
    }

    static func formatsMatch(_ lhs: AudioStreamBasicDescription, _ rhs: AudioStreamBasicDescription) -> Bool {
        lhs.mSampleRate == rhs.mSampleRate
            && lhs.mChannelsPerFrame == rhs.mChannelsPerFrame
            && lhs.mFormatID == rhs.mFormatID
            && lhs.mFormatFlags == rhs.mFormatFlags
            && lhs.mBytesPerFrame == rhs.mBytesPerFrame
            && lhs.mBitsPerChannel == rhs.mBitsPerChannel
    }

    static func formatDescription(_ asbd: AudioStreamBasicDescription) -> String {
        guard asbd.mSampleRate.isFinite, asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0 else {
            return "invalid (\(asbd.mSampleRate) Hz, \(asbd.mChannelsPerFrame) ch)"
        }
        let rateStr = asbd.mSampleRate.rounded() == asbd.mSampleRate
            ? "\(Int(asbd.mSampleRate)) Hz"
            : String(format: "%.1f Hz", asbd.mSampleRate)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isSigned = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
        let isPlanar = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let sampleType = isFloat ? "Float\(asbd.mBitsPerChannel)"
            : (isSigned ? "Int\(asbd.mBitsPerChannel)" : "PCM\(asbd.mBitsPerChannel)")
        let layout = asbd.mChannelsPerFrame == 1 ? "mono" : (isPlanar ? "non-interleaved" : "interleaved")
        return "\(rateStr), \(asbd.mChannelsPerFrame) ch, \(sampleType) \(layout)"
    }

    static func formatDescription(_ format: AVAudioFormat) -> String {
        formatDescription(format.streamDescription.pointee)
    }

    static func routeContext(for selectedInput: AudioDeviceID) -> RouteContext {
        let defIn = defaultInput()
        let defOut = defaultOutput()
        return RouteContext(
            selectedInputID: selectedInput,
            selectedInputName: deviceName(selectedInput),
            selectedInputTransport: transportType(selectedInput),
            defaultInputID: defIn,
            defaultInputTransport: defIn.map { transportType($0) },
            defaultOutputID: defOut,
            defaultOutputName: defOut.map { deviceName($0) },
            defaultOutputTransport: defOut.map { transportType($0) }
        )
    }
}
