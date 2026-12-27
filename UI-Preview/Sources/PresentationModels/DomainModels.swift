import Foundation

// MARK: - Navigation & Chrome State

enum SidebarDestination: Hashable {
    case home
    case allMeetings
    case favorites
    case calendar
    case askAllMeetings
    case folder(UUID)
}

enum RightPanelMode: String, CaseIterable, Identifiable {
    case none = "Hidden"
    case transcript = "Transcript"
    case chat = "Ask"

    var id: String { rawValue }
}

enum CompletedMeetingTab: String, CaseIterable, Identifiable {
    case enhanced = "Enhanced notes"
    case original = "My notes"
    case compare = "Compare"
    case transcript = "Transcript"

    var id: String { rawValue }
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }
}

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general = "General"
    case audio = "Audio"
    case transcription = "Transcription"
    case models = "AI Models"
    case privacy = "Privacy"
    case advanced = "Advanced"
    case about = "About"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .audio: return "waveform"
        case .transcription: return "text.quote"
        case .models: return "cpu"
        case .privacy: return "lock.shield"
        case .advanced: return "gearshape.2"
        case .about: return "info.circle"
        }
    }
}

enum MeetingPlatform: String, CaseIterable, Equatable {
    case googleMeet = "Google Meet"
    case zoom = "Zoom"
    case teams = "Microsoft Teams"
    case slackHuddle = "Slack Huddle"
    case inPerson = "In-person"

    var symbol: String {
        switch self {
        case .googleMeet: return "video"
        case .zoom: return "video.fill"
        case .teams: return "person.3"
        case .slackHuddle: return "headphones"
        case .inPerson: return "person.2"
        }
    }
}

enum MeetingStatus: String, Equatable {
    case upcoming
    case active
    case completed
    case blankNote
}

enum MeetingDateGroup: String, CaseIterable, Identifiable {
    case today = "Today"
    case yesterday = "Yesterday"
    case previous7Days = "Previous 7 days"
    case earlierThisMonth = "Earlier this month"

    var id: String { rawValue }
}

// MARK: - Core Presentation Entities

struct Participant: Identifiable, Hashable {
    let id: UUID
    let name: String
    let role: String
    let initials: String
    let colorIndex: Int
    let isLocalUser: Bool
}

struct FolderItem: Identifiable, Hashable {
    let id: UUID
    var name: String
    var symbol: String
    var colorIndex: Int
    var isExpanded: Bool = true
}

struct TranscriptEntry: Identifiable, Equatable {
    let id: UUID
    var speakerName: String
    var speakerColorIndex: Int
    let sourceChannel: AudioOriginChannel
    let isConfirmedSpeaker: Bool
    let timestampSeconds: TimeInterval
    let text: String
    var isFinal: Bool
    var isHighlighted: Bool = false
    var isOverlap: Bool = false
    var languageTag: String? = nil

    var formattedTimestamp: String {
        let total = Int(max(0, timestampSeconds))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

struct TranscriptCitation: Identifiable, Equatable {
    let id: UUID
    let meetingID: UUID
    let meetingTitle: String
    let entryID: UUID?
    let timestampSeconds: TimeInterval
    let speakerName: String
    let excerpt: String

    var formattedTimestamp: String {
        let total = Int(max(0, timestampSeconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct EnhancedPoint: Identifiable, Equatable {
    let id: UUID
    let text: String
    let rootedInUserNotes: Bool
    let citation: TranscriptCitation?
}

struct ActionItemRecord: Identifiable, Equatable {
    let id: UUID
    var text: String
    let owner: String
    let dueHint: String?
    var isCompleted: Bool
    let citation: TranscriptCitation?
}

struct DecisionRecord: Identifiable, Equatable {
    let id: UUID
    let summary: String
    let rationale: String
    let citation: TranscriptCitation?
}

struct EnhancedNotesDocument: Equatable {
    var generatedModelName: String
    var overview: String
    var keyDiscussionPoints: [EnhancedPoint]
    var decisions: [DecisionRecord]
    var actionItems: [ActionItemRecord]
    var openQuestions: [String]
    var nextSteps: [String]
}

struct MeetingItem: Identifiable, Equatable {
    let id: UUID
    var title: String
    var date: Date
    var dateGroup: MeetingDateGroup
    var timeLabel: String
    var durationMinutes: Int
    var status: MeetingStatus
    var platform: MeetingPlatform
    var folderID: UUID?
    var isFavorite: Bool
    var participants: [Participant]
    var previewSnippet: String
    var userNotes: String
    var enhancedNotes: EnhancedNotesDocument?
    var transcript: [TranscriptEntry]
    var sampleConversationLabel: String? = nil

    var formattedDuration: String {
        if durationMinutes == 0 { return "Note" }
        if durationMinutes >= 60 {
            let h = durationMinutes / 60
            let m = durationMinutes % 60
            return m == 0 ? "\(h)h" : "\(h)h \(m)m"
        }
        return "\(durationMinutes) min"
    }
}

// MARK: - AI Chat

struct ChatMessage: Identifiable, Equatable {
    let id: UUID
    let isUser: Bool
    let text: String
    let timestamp: Date
    let citations: [TranscriptCitation]
}

// MARK: - AI Model Manager

enum ModelInstallState: Equatable {
    case notInstalled
    case downloading(progress: Double)
    case installed(localPathDisplay: String)
}

struct AIModelOption: Identifiable, Equatable {
    let id: String
    let name: String
    let providerName: String
    let tier: ModelPerformanceTier
    let supportStatus: ModelProviderSupportStatus
    let sizeDescription: String
    let sizeMB: Int
    let memoryRequirement: String
    let supportedLanguages: [String]
    let compatibilityNote: String
    let isCompatibleWithCurrentMac: Bool
    let summary: String
    let benchmarkPreview: String
    var installState: ModelInstallState

    /// Concise model name for compact sidebar footer and menu bar indicators without truncation.
    var shortDisplayName: String {
        switch id {
        case "whisper-large-v3-turbo-compressed": return "Whisper Turbo · 632 MB"
        case "whisper-large-v3-turbo-standard": return "Whisper Turbo Full"
        case "whisper-small": return "Whisper Small"
        case "parakeet-tdt-0.6b": return "Parakeet 0.6B"
        case "qwen3-asr-mlx": return "Qwen3-ASR"
        default: return name
        }
    }
}

// MARK: - Calendar & Meeting Detection

struct CalendarEventItem: Identifiable, Equatable {
    let id: UUID
    let title: String
    let daySection: String
    let startTimeLabel: String
    let endTimeLabel: String
    let durationMinutes: Int
    let platform: MeetingPlatform
    let participants: [Participant]
    let linkedMeetingID: UUID?
    let isNow: Bool
    let isPast: Bool
}

enum DetectionBannerScenario: String, CaseIterable, Identifiable {
    case calendarStarting = "Calendar meeting starting"
    case unscheduledDetected = "Unscheduled meeting"
    case inProgress = "Already in progress"
    case missingMicPermission = "Mic permission missing"
    case modelUnavailable = "Model unavailable"

    var id: String { rawValue }
}

struct MeetingDetectionSuggestion: Equatable {
    let scenario: DetectionBannerScenario
    let title: String
    let subtitle: String
    let primaryActionLabel: String
    let secondaryActionLabel: String?
    let isWarning: Bool
}

// MARK: - Isolated Preview Preferences (Never mutates macOS settings or production defaults)

struct PreviewSettingsState: Equatable {
    var appearance: AppearancePreference = .system
    var launchAtLoginPreview = true
    var interfaceLanguage = "English"
    var autoOpenNotesOnMeetingStart = true
    var retainLocalAudio = true
    var audioRetentionDays = 30
    var autoDetectMeetingsPreview = true
    var transcriptionLanguage = "Auto-detect (English / Hindi / Hinglish)"
    var autoLanguageDetection = true
    var showLiveTranscriptDuringMeeting = true
    var showTimestampsInTranscript = true
    var showSourceChannelTags = true
    var consentReminderBeforeCapture = true
    var diagnosticLoggingPreview = false
    var experimentalHinglishNormalization = true
    var activePerformanceProfile: ModelPerformanceTier = .balanced
}
