import Foundation

/// Isolated UI-facing presentation contracts.
/// These protocols deliberately mirror the domain concepts in the production MeetingEngine
/// application (SessionController, TranscriptTimeline, ModelRegistry, ModelManager,
/// HardwareProfile, CaptureDevices) without importing or coupling to production code.
///
/// In a future integration milestone, thin adapters will conform production services
/// to these contracts while keeping all SwiftUI feature views unchanged.

enum RecordingLifecyclePhase: String, CaseIterable, Identifiable, Equatable {
    case idle = "Idle"
    case detected = "Meeting Detected"
    case recording = "Recording"
    case paused = "Paused"
    case processing = "Processing"
    case completed = "Completed"
    case error = "Error"

    var id: String { rawValue }
}

enum AudioOriginChannel: String, Codable, Equatable, CaseIterable {
    case microphone = "Microphone"
    case application = "Application audio"

    var shortLabel: String {
        switch self {
        case .microphone: return "Mic"
        case .application: return "App"
        }
    }
}

enum ModelProviderSupportStatus: String, CaseIterable, Equatable {
    case supported = "Supported"
    case experimental = "Experimental"
    case planned = "Planned"
}

enum ModelPerformanceTier: String, CaseIterable, Identifiable, Equatable {
    case lightweight = "Lightweight"
    case balanced = "Balanced"
    case quality = "Quality"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .lightweight: return "Lower memory usage · Ideal for 8 GB Macs"
        case .balanced: return "Everyday multilingual transcription · Balanced memory"
        case .quality: return "Higher-capacity accuracy · Best on 16–24 GB+ Macs"
        }
    }
}

/// Future binding contract for `SessionController` + `CaptureDevices`.
@MainActor
protocol RecordingSessionPresenting: AnyObject {
    var recordingPhase: RecordingLifecyclePhase { get }
    var elapsedRecordingSeconds: TimeInterval { get }
    var selectedMicrophoneName: String { get set }
    var selectedApplicationName: String { get set }
    var availableMicrophones: [String] { get }
    var availableApplications: [String] { get }
    var simulatedWaveformLevels: [CGFloat] { get }

    func startSimulatedRecording(for meetingID: UUID)
    func pauseSimulatedRecording()
    func resumeSimulatedRecording()
    func stopSimulatedRecording()
}

/// Future binding contract for `TranscriptTimeline`.
@MainActor
protocol TranscriptStreamPresenting: AnyObject {
    func entries(for meetingID: UUID) -> [TranscriptEntry]
    func renameSpeaker(in meetingID: UUID, oldName: String, newName: String)
    func toggleHighlight(in meetingID: UUID, entryID: UUID)
}

/// Future binding contract for `ModelRegistry` + `ModelManager` + `HardwareProfile`.
@MainActor
protocol ModelCatalogPresenting: AnyObject {
    var models: [AIModelOption] { get }
    var selectedModelID: String { get }
    var hardwareSummary: String { get }
    var activePerformanceProfile: ModelPerformanceTier { get set }

    func selectModel(id: String)
    func simulateDownloadModel(id: String)
    func simulateImportModel(name: String, provider: String, sizeMB: Int)
    func removeModel(id: String)
}
