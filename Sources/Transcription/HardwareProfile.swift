import Darwin
import Foundation
import os

/// Provisional hardware adaptation profiles for Apple Silicon Macs.
/// Selected from measured unified memory and runtime resource pressure — NEVER from chip branding strings.
enum HardwareProfileTier: String, Codable, Equatable, Comparable, CaseIterable, Sendable {
    case lightweight = "LIGHTWEIGHT"
    case balanced = "BALANCED"
    case performance = "PERFORMANCE"

    private var rank: Int {
        switch self {
        case .lightweight: return 0
        case .balanced: return 1
        case .performance: return 2
        }
    }

    static func < (lhs: HardwareProfileTier, rhs: HardwareProfileTier) -> Bool {
        lhs.rank < rhs.rank
    }

    var displayName: String {
        switch self {
        case .lightweight: return "Lightweight (~8 GB)"
        case .balanced: return "Balanced (~16 GB)"
        case .performance: return "Performance (24 GB+)"
        }
    }

    var maxConcurrentInferences: Int {
        switch self {
        case .lightweight: return 1
        case .balanced: return 2
        case .performance: return 2
        }
    }

    /// Conservative active model RAM budget leaving headroom for macOS, browsers, and video calls.
    var recommendedMaxModelMemoryBytes: UInt64 {
        switch self {
        case .lightweight: return 1_200_000_000   // ~1.2 GB
        case .balanced: return 2_800_000_000      // ~2.8 GB
        case .performance: return 6_000_000_000   // ~6.0 GB
        }
    }
}

enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case normal = "normal"
    case warning = "warning"
    case critical = "critical"
}

struct HardwareCapabilitiesSnapshot: Equatable, Codable, Sendable {
    let physicalMemoryBytes: UInt64
    let logicalCPUCount: Int
    let activeCPUCount: Int
    let isAppleSilicon: Bool
    let osVersionString: String

    var physicalMemoryGB: Double {
        Double(physicalMemoryBytes) / 1_073_741_824.0
    }

    static func current() -> HardwareCapabilitiesSnapshot {
        let info = ProcessInfo.processInfo
        let v = info.operatingSystemVersion
        #if arch(arm64)
        let arm64 = true
        #else
        let arm64 = false
        #endif
        return HardwareCapabilitiesSnapshot(
            physicalMemoryBytes: info.physicalMemory,
            logicalCPUCount: info.processorCount,
            activeCPUCount: info.activeProcessorCount,
            isAppleSilicon: arm64,
            osVersionString: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        )
    }
}

struct ResourceSnapshot: Equatable, Codable, Sendable {
    let timestamp: Date
    let cpuPercent: Double?
    let memoryFootprintMB: Double?
    let thermalState: String
    let thermalRawValue: Int
    let isLowPowerMode: Bool
    let memoryPressure: MemoryPressureLevel
}

/// On-demand process and system resource monitor.
/// Performs zero background polling unless explicitly started so idle CPU/memory remain unaffected.
final class ResourceMonitor: @unchecked Sendable {
    private struct State {
        var sampler = PerformanceSampler()
        var memoryPressure: MemoryPressureLevel = .normal
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private var pressureSource: DispatchSourceMemoryPressure?

    init(observeMemoryPressure: Bool = false) {
        if observeMemoryPressure {
            startObservingMemoryPressure()
        }
    }

    deinit {
        stopObservingMemoryPressure()
    }

    func startObservingMemoryPressure() {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = source.data
            let level: MemoryPressureLevel
            if event.contains(.critical) {
                level = .critical
            } else if event.contains(.warning) {
                level = .warning
            } else {
                level = .normal
            }
            self.lock.withLock { $0.memoryPressure = level }
        }
        pressureSource = source
        source.resume()
    }

    func stopObservingMemoryPressure() {
        pressureSource?.cancel()
        pressureSource = nil
    }

    func resetBaseline() {
        _ = lock.withLock { $0.sampler.read() }
    }

    func sample() -> ResourceSnapshot {
        let info = ProcessInfo.processInfo
        let thermal = info.thermalState
        let (values, pressure) = lock.withLock { state in
            (state.sampler.read(), state.memoryPressure)
        }
        return ResourceSnapshot(
            timestamp: Date(),
            cpuPercent: values.cpu,
            memoryFootprintMB: values.memory,
            thermalState: Self.thermalLabel(thermal),
            thermalRawValue: thermal.rawValue,
            isLowPowerMode: info.isLowPowerModeEnabled,
            memoryPressure: pressure
        )
    }

    static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}

struct HardwareProfile: Equatable, Codable, Sendable {
    let detectedTier: HardwareProfileTier
    let manualOverrideTier: HardwareProfileTier?
    let effectiveTier: HardwareProfileTier
    let isConstrained: Bool
    let capabilities: HardwareCapabilitiesSnapshot

    var maxConcurrentInferences: Int {
        isConstrained ? 1 : effectiveTier.maxConcurrentInferences
    }

    var recommendedMaxModelMemoryBytes: UInt64 {
        effectiveTier.recommendedMaxModelMemoryBytes
    }

    /// Computes hardware profile purely from measured physical memory, thermal state, power mode,
    /// and memory pressure (never chip branding strings). Supports optional explicit manual overrides.
    static func detect(capabilities: HardwareCapabilitiesSnapshot = .current(),
                       memoryPressure: MemoryPressureLevel = .normal,
                       thermalRawValue: Int = ProcessInfo.processInfo.thermalState.rawValue,
                       isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
                       manualOverride: HardwareProfileTier? = nil) -> HardwareProfile {
        let memoryGB = capabilities.physicalMemoryGB
        let detected: HardwareProfileTier
        if memoryGB >= 23.0 {
            detected = .performance
        } else if memoryGB >= 14.0 {
            detected = .balanced
        } else {
            detected = .lightweight
        }

        let constrained = memoryPressure != .normal || thermalRawValue >= ProcessInfo.ThermalState.serious.rawValue || isLowPowerMode

        let effective: HardwareProfileTier
        if let manualOverride {
            effective = manualOverride
        } else if memoryPressure == .critical {
            effective = .lightweight
        } else if constrained && detected == .performance {
            effective = .balanced
        } else if constrained && detected == .balanced && memoryPressure == .warning {
            effective = .lightweight
        } else {
            effective = detected
        }

        return HardwareProfile(
            detectedTier: detected,
            manualOverrideTier: manualOverride,
            effectiveTier: effective,
            isConstrained: constrained,
            capabilities: capabilities
        )
    }

    func recommends(_ model: TranscriptionModel) -> Bool {
        if model.hardwareCompatibility.requiresAppleSilicon && !capabilities.isAppleSilicon {
            return false
        }
        return model.recommendedMemoryBytes <= recommendedMaxModelMemoryBytes
            && Double(model.hardwareCompatibility.minimumMemoryGB) <= capabilities.physicalMemoryGB + 0.5
    }

    func recommendationSummary(for model: TranscriptionModel) -> String {
        if model.hardwareCompatibility.requiresAppleSilicon && !capabilities.isAppleSilicon {
            return "Requires Apple Silicon."
        }
        if recommends(model) {
            return "Recommended for \(effectiveTier.displayName)."
        }
        let neededGB = String(format: "%.1f", Double(model.recommendedMemoryBytes) / 1_000_000_000.0)
        return "May exceed the \(effectiveTier.displayName) memory budget (needs ~\(neededGB) GB RAM)."
    }
}
