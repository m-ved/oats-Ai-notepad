import Combine
import Darwin
import Foundation

struct PerformanceSampler {
    private var previous: (wall: Double, cpu: Double)?

    mutating func read() -> (cpu: Double?, memory: Double?) {
        var usage = rusage()
        let wall = ProcessInfo.processInfo.systemUptime
        var cpu: Double?
        if getrusage(RUSAGE_SELF, &usage) == 0 {
            let total = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
            if let previous, wall > previous.wall {
                cpu = 100 * (total - previous.cpu) / (wall - previous.wall)
            }
            previous = (wall, total)
        }
        var vm = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &vm) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return (cpu, result == KERN_SUCCESS ? Double(vm.phys_footprint) / 1_000_000 : nil)
    }
}

enum SessionPhase: String {
    case idle = "Idle", checkingPermissions = "Checking permissions", preparing = "Preparing"
    case ready = "Ready", recording = "Recording", paused = "Paused", interrupted = "Interrupted"
    case recovering = "Recovering", stopping = "Stopping", completed = "Completed", failed = "Failed"
    var canStart: Bool { [.idle, .completed, .failed].contains(self) }
    var canResume: Bool { self == .paused || self == .interrupted }
}

struct TelemetrySummary: Equatable {
    var sampleCount: Int = 0
    var cpuMeanPercent: Double?
    var cpuPeakPercent: Double?
    var footprintMeanMB: Double?
    var footprintPeakMB: Double?
    var peakThermal = "Unknown"
    var peakThermalRaw = -1
}

struct SessionSummary: Equatable {
    var reason = ""
    var activeSeconds = 0.0
    var mic = StreamReading()
    var system = StreamReading()
    var startupOffsetMS: Double?
    var finalDriftMS: Double?
    var peakAbsDriftMS: Double?
    var peakBufferOccupancy = 0.0
    var telemetry = TelemetrySummary()
}

struct LiveSignalsSnapshot: Equatable {
    var mic = StreamReading()
    var system = StreamReading()
}

struct LiveDiagnosticsSnapshot: Equatable {
    var driftMS: Double?
    var startupOffsetMS: Double?
    var micDropped: UInt64 = 0
    var micDiscontinuities: UInt64 = 0
    var systemDropped: UInt64 = 0
    var systemDiscontinuities: UInt64 = 0
    var micPreRollFrames: UInt64 = 0
    var micPreRollMS = 0.0
    var systemPreRollFrames: UInt64 = 0
    var systemPreRollMS = 0.0
    var occupancy = 0.0
}

@MainActor
final class ProcessTelemetry: ObservableObject {
    struct Reading: Equatable {
        var cpu: Double?
        var footprint: Double?
        var thermal = "Unknown"
    }
    @Published var reading = Reading()
}

@MainActor
final class LiveCaptureState: ObservableObject {
    @Published var signals = LiveSignalsSnapshot()
}

@MainActor
final class LiveDiagnosticsState: ObservableObject {
    @Published var reading = LiveDiagnosticsSnapshot()
}

@MainActor
final class ElapsedClock: ObservableObject {
    @Published var wholeSeconds: Int = 0

    func update(elapsed: Double) {
        let next = Int(max(0, elapsed))
        if wholeSeconds != next { wholeSeconds = next }
    }

    var formatted: String {
        let s = max(0, wholeSeconds)
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}
