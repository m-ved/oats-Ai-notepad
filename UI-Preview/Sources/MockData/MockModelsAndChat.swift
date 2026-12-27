import Foundation

enum MockModelsAndChat {
    // MARK: - AI Model Manager Catalog (Simulated only — no real downloads or weights)
    static func defaultModels() -> [AIModelOption] {
        [
            AIModelOption(
                id: "whisper-small",
                name: "Whisper Small",
                providerName: "WhisperKit (Core ML)",
                tier: .lightweight,
                supportStatus: .supported,
                sizeDescription: "216 MB compressed · 487 MB standard",
                sizeMB: 216,
                memoryRequirement: "~0.8–1.0 GB RAM",
                supportedLanguages: ["English", "Hindi", "Hinglish", "90+ languages"],
                compatibilityNote: "Recommended for 8 GB Macs",
                isCompatibleWithCurrentMac: true,
                summary: "Fast, low-memory multilingual transcription suited for 8 GB MacBook Air and quiet background calls.",
                benchmarkPreview: "Preview estimate · Fast cold start, compact footprint",
                installState: .installed(localPathDisplay: "~/Library/Application Support/MeetingEngine/Models/whisperkit/openai_whisper-small")
            ),
            AIModelOption(
                id: "whisper-large-v3-turbo-compressed",
                name: "Whisper Large V3 Turbo Compressed",
                providerName: "WhisperKit (Core ML)",
                tier: .balanced,
                supportStatus: .supported,
                sizeDescription: "632 MB",
                sizeMB: 632,
                memoryRequirement: "~1.4–1.8 GB RAM",
                supportedLanguages: ["English", "Indian English", "Hindi", "Hinglish", "99 languages"],
                compatibilityNote: "Recommended for this Mac (16 GB)",
                isCompatibleWithCurrentMac: true,
                summary: "Everyday multilingual default balancing high English, Hindi, and Hinglish accuracy with Apple Neural Engine efficiency.",
                benchmarkPreview: "Preview estimate · Balanced latency & multilingual accuracy",
                installState: .installed(localPathDisplay: "~/Library/Application Support/MeetingEngine/Models/whisperkit/openai_whisper-large-v3-v20240930_turbo_632MB")
            ),
            AIModelOption(
                id: "whisper-large-v3-turbo",
                name: "Whisper Large V3 Turbo",
                providerName: "WhisperKit (Core ML)",
                tier: .quality,
                supportStatus: .supported,
                sizeDescription: "1.62 GB",
                sizeMB: 1620,
                memoryRequirement: "~2.4–2.8 GB RAM",
                supportedLanguages: ["English", "Indian English", "Hindi", "Hinglish", "99 languages"],
                compatibilityNote: "Best on 16–24 GB+ Macs",
                isCompatibleWithCurrentMac: true,
                summary: "Full-precision Core ML model for maximum fidelity in technical discussions and accented multilingual meetings.",
                benchmarkPreview: "Preview estimate · Highest Whisper fidelity, larger RAM budget",
                installState: .notInstalled
            ),
            AIModelOption(
                id: "parakeet-tdt-0.6b",
                name: "Parakeet TDT 0.6B",
                providerName: "FluidAudio (Core ML)",
                tier: .balanced,
                supportStatus: .experimental,
                sizeDescription: "640 MB",
                sizeMB: 640,
                memoryRequirement: "~1.1–1.5 GB RAM",
                supportedLanguages: ["English", "European languages"],
                compatibilityNote: "Experimental provider · English-focused",
                isCompatibleWithCurrentMac: true,
                summary: "Ultra-fast English transducer with sharp word-level timestamps on the Apple Neural Engine. Not recommended for Hindi/Hinglish.",
                benchmarkPreview: "Pending Phase 0B.2 provider integration",
                installState: .notInstalled
            ),
            AIModelOption(
                id: "qwen3-asr",
                name: "Qwen3-ASR",
                providerName: "MLX Swift (Metal)",
                tier: .quality,
                supportStatus: .planned,
                sizeDescription: "1.9 GB (estimated)",
                sizeMB: 1900,
                memoryRequirement: "~3.2 GB RAM",
                supportedLanguages: ["English", "Hindi", "Multilingual"],
                compatibilityNote: "Planned provider · 16–24 GB+ Macs",
                isCompatibleWithCurrentMac: true,
                summary: "Upcoming Apache-2.0 multilingual ASR running locally via Apple's MLX framework on Apple Silicon GPU.",
                benchmarkPreview: "Planned · Benchmarks pending integration",
                installState: .notInstalled
            )
        ]
    }

    // MARK: - Synthetic Calendar Events (Zero EventKit access)
    static func defaultCalendarEvents() -> [CalendarEventItem] {
        let P = MockParticipantsAndFolders.self
        return [
            CalendarEventItem(
                id: UUID(), title: "macOS Workspace Design Review", daySection: "Today",
                startTimeLabel: "9:00 AM", endTimeLabel: "9:45 AM", durationMinutes: 45,
                platform: .googleMeet, participants: [P.you, P.sarah],
                linkedMeetingID: MockMeetingsCatalog.designReviewID, isNow: false, isPast: true
            ),
            CalendarEventItem(
                id: UUID(), title: "Product & Inference Sync", daySection: "Today",
                startTimeLabel: "10:30 AM", endTimeLabel: "11:00 AM", durationMinutes: 30,
                platform: .googleMeet, participants: [P.you, P.sarah, P.rohan],
                linkedMeetingID: MockMeetingsCatalog.activeMeetingID, isNow: true, isPast: false
            ),
            CalendarEventItem(
                id: UUID(), title: "1:1 with Sarah Chen — Typography Polish", daySection: "Today",
                startTimeLabel: "2:00 PM", endTimeLabel: "2:30 PM", durationMinutes: 30,
                platform: .googleMeet, participants: [P.you, P.sarah],
                linkedMeetingID: nil, isNow: false, isPast: false
            ),
            CalendarEventItem(
                id: UUID(), title: "SwiftUI Candidate Interview — Ananya Iyer", daySection: "Today",
                startTimeLabel: "4:00 PM", endTimeLabel: "4:45 PM", durationMinutes: 45,
                platform: .zoom, participants: [P.you, P.elena, P.ananya],
                linkedMeetingID: nil, isNow: false, isPast: false
            ),
            CalendarEventItem(
                id: UUID(), title: "Northstar Labs — Security Sign-Off", daySection: "Tomorrow",
                startTimeLabel: "10:00 AM", endTimeLabel: "10:45 AM", durationMinutes: 45,
                platform: .zoom, participants: [P.you, P.hannah, P.daniel],
                linkedMeetingID: nil, isNow: false, isPast: false
            ),
            CalendarEventItem(
                id: UUID(), title: "Hindi & Hinglish Benchmark Corpus Review", daySection: "Tomorrow",
                startTimeLabel: "3:00 PM", endTimeLabel: "3:45 PM", durationMinutes: 45,
                platform: .googleMeet, participants: [P.you, P.priya, P.rohan, P.kabir],
                linkedMeetingID: nil, isNow: false, isPast: false
            ),
            CalendarEventItem(
                id: UUID(), title: "Weekly Engineering Architecture Sync", daySection: "Friday",
                startTimeLabel: "11:00 AM", endTimeLabel: "12:00 PM", durationMinutes: 60,
                platform: .teams, participants: [P.you, P.elena, P.dev, P.marcus, P.siddharth],
                linkedMeetingID: nil, isNow: false, isPast: false
            )
        ]
    }

    // MARK: - Meeting Detection Notification Scenarios
    static func suggestion(for scenario: DetectionBannerScenario) -> MeetingDetectionSuggestion {
        switch scenario {
        case .calendarStarting:
            return MeetingDetectionSuggestion(
                scenario: scenario,
                title: "Design review is starting",
                subtitle: "Google Meet · Sarah Chen, Aarav Mehta · On-device audio ready",
                primaryActionLabel: "Take notes",
                secondaryActionLabel: "Choose audio source",
                isWarning: false
            )
        case .unscheduledDetected:
            return MeetingDetectionSuggestion(
                scenario: scenario,
                title: "Active call audio detected in Zoom",
                subtitle: "No calendar event matched · Start a private local note?",
                primaryActionLabel: "Take notes",
                secondaryActionLabel: "Choose audio source",
                isWarning: false
            )
        case .inProgress:
            return MeetingDetectionSuggestion(
                scenario: scenario,
                title: "Product & Inference Sync is in progress",
                subtitle: "Started 8 minutes ago · Capture from now without interrupting audio",
                primaryActionLabel: "Join & take notes",
                secondaryActionLabel: "Choose audio source",
                isWarning: false
            )
        case .missingMicPermission:
            return MeetingDetectionSuggestion(
                scenario: scenario,
                title: "Microphone access is turned off",
                subtitle: "Preview state · Enable Microphone in Privacy & Security to capture your voice",
                primaryActionLabel: "Review setup",
                secondaryActionLabel: "Dismiss",
                isWarning: true
            )
        case .modelUnavailable:
            return MeetingDetectionSuggestion(
                scenario: scenario,
                title: "No local transcription model selected",
                subtitle: "Recording still works locally · Choose or import a model for live captions",
                primaryActionLabel: "Open AI Models",
                secondaryActionLabel: "Record notes only",
                isWarning: true
            )
        }
    }

    // MARK: - Prewritten Grounded AI Chat Responses (Zero live LLM calls)
    static let suggestedMeetingQuestions: [String] = [
        "What decisions did we make?",
        "What are my action items?",
        "What did Sarah say about the deadline?",
        "Draft a brief follow-up recap"
    ]

    static let suggestedAllMeetingsQuestions: [String] = [
        "Summarize my meetings this week",
        "What follow-ups are still pending?",
        "What did Sarah say about the deadline?",
        "What did Northstar Labs require for offline security?"
    ]

    static func simulatedReply(for prompt: String,
                               meeting: MeetingItem?,
                               scopeAllMeetings: Bool) -> (text: String, citations: [TranscriptCitation]) {
        let q = prompt.lowercased()

        if q.contains("sarah") || q.contains("deadline") {
            return (
                text: "Sarah proposed locking the visual tokens and sidebar hierarchy by **Thursday afternoon**, and completing the **dark mode contrast pass by Friday at 4:00 PM** so engineering has finalized specs for Monday.",
                citations: [
                    TranscriptCitation(
                        id: UUID(),
                        meetingID: MockMeetingsCatalog.designReviewID,
                        meetingTitle: "macOS Workspace Design Review",
                        entryID: MockTranscripts.designReviewDeadlineID,
                        timestampSeconds: 235,
                        speakerName: "Sarah Chen",
                        excerpt: "Let's lock the visual tokens and sidebar hierarchy by Thursday afternoon, and ship the dark mode contrast pass by Friday at 4 PM."
                    )
                ]
            )
        }

        if q.contains("northstar") || q.contains("security") || q.contains("offline") {
            return (
                text: "Northstar Labs requires three strict guarantees before starting their 12-user MacBook Pro pilot:\n\n1. **Zero cloud audio egress** and no mandatory user accounts.\n2. **Local SHA-256 verified model import** from an internal mirror without internet access.\n3. **No script or binary execution** from imported model bundles, plus straightforward one-click session deletion.",
                citations: [
                    TranscriptCitation(
                        id: UUID(),
                        meetingID: MockMeetingsCatalog.northstarClientID,
                        meetingTitle: "Northstar Labs — Security & Offline Pilot",
                        entryID: MockTranscripts.clientSecurityID,
                        timestampSeconds: 108,
                        speakerName: "Daniel Okafor",
                        excerpt: "Our policy is zero audio leaving the laptop, zero mandatory accounts, and deterministic offline model installation with SHA-256 verification."
                    )
                ]
            )
        }

        if q.contains("week") || scopeAllMeetings && q.contains("summar") {
            return (
                text: "Across your recent meetings this week, four themes stood out:\n\n• **Design direction:** Approved the warm-neutral paper aesthetic, ~720 pt editor reading column, and Thursday/Friday milestones with Sarah.\n• **Audio reliability:** AirPods Pro Input-Only AUHAL capture passed at 8.6% average CPU with zero dropped frames; one ~277 ms startup discontinuity remains under investigation.\n• **Multilingual & Sprint 14:** Prototype freezes tomorrow evening for Friday user testing; adding Hinglish conversational filler benchmarks.\n• **Pilot readiness:** Northstar Labs confirmed interest in a 12-seat offline MacBook Pro pilot.",
                citations: [
                    TranscriptCitation(id: UUID(), meetingID: MockMeetingsCatalog.designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewWarmPaperID, timestampSeconds: 58, speakerName: "Sarah Chen", excerpt: "The warm paper canvas makes a huge difference over stark white."),
                    TranscriptCitation(id: UUID(), meetingID: MockMeetingsCatalog.launchReadinessID, meetingTitle: "Open-Source Preview Readiness Check", entryID: MockTranscripts.inferenceBluetoothID, timestampSeconds: 42, speakerName: "Devika Nair", excerpt: "Input-only AUHAL fixed the AirPods -10868 error completely... zero dropped frames on both streams."),
                    TranscriptCitation(id: UUID(), meetingID: MockMeetingsCatalog.hinglishSprintID, meetingTitle: "Sprint 14 Planning (Hinglish)", entryID: MockTranscripts.hinglishFreezeID, timestampSeconds: 48, speakerName: "Kabir Verma", excerpt: "Kal shaam tak UI prototype ka freeze kar dete hain, because Priya ko Friday morning user testing sessions run karne hain.")
                ]
            )
        }

        if q.contains("action") || q.contains("follow") || q.contains("pending") {
            if let meeting, !scopeAllMeetings, let enhanced = meeting.enhancedNotes, !enhanced.actionItems.isEmpty {
                let lines = enhanced.actionItems.map { item in
                    let status = item.isCompleted ? "[Done]" : "[Open]"
                    let due = item.dueHint.map { " (\($0))" } ?? ""
                    return "• \(status) **\(item.owner):** \(item.text)\(due)"
                }.joined(separator: "\n")
                return (
                    text: "Here are the action items tracked for **\(meeting.title)**:\n\n\(lines)",
                    citations: enhanced.actionItems.compactMap(\.citation)
                )
            }
            return (
                text: "Pending follow-ups across your recent meetings:\n\n• **Aarav Mehta:** Send Offline Requirements & Model Security brief to Daniel Okafor (Wed).\n• **Sarah Chen:** Finalize warm-neutral tokens (Thu 4 PM) and dark mode contrast audit (Fri 4 PM).\n• **Devika Nair:** Trace the ~277 ms Bluetooth startup microphone timestamp discontinuity (Next Tue).\n• **Rohan Kulkarni:** Complete air-gapped Wi-Fi-off WhisperKit tokenizer check and add Hinglish filler fixtures.",
                citations: [
                    TranscriptCitation(id: UUID(), meetingID: MockMeetingsCatalog.launchReadinessID, meetingTitle: "Open-Source Preview Readiness Check", entryID: MockTranscripts.launchOverlapID, timestampSeconds: 134, speakerName: "Rohan Kulkarni", excerpt: "Air-gapped verification is mandatory before we check the offline box.")
                ]
            )
        }

        if q.contains("decision") {
            if let meeting, !scopeAllMeetings, let enhanced = meeting.enhancedNotes, !enhanced.decisions.isEmpty {
                let lines = enhanced.decisions.map { "• **\($0.summary)** — \($0.rationale)" }.joined(separator: "\n")
                return (
                    text: "Decisions recorded in **\(meeting.title)**:\n\n\(lines)",
                    citations: enhanced.decisions.compactMap(\.citation)
                )
            }
            return (
                text: "Key decisions from this week:\n\n• Lock core UI tokens by Thursday afternoon and dark mode contrast by Friday 4 PM.\n• Hold final open-source LICENSE commit until legal review finishes.\n• Standardize on Input-Only AUHAL for Bluetooth and non-default microphone routes.\n• Derive 8 GB / 16 GB / 24 GB+ profiles from measured unified memory and pressure rather than chip names.",
                citations: [
                    TranscriptCitation(id: UUID(), meetingID: MockMeetingsCatalog.designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewDeadlineID, timestampSeconds: 235, speakerName: "Sarah Chen", excerpt: "Lock the visual tokens and sidebar hierarchy by Thursday afternoon.")
                ]
            )
        }

        if let meeting, !scopeAllMeetings {
            let summary = meeting.enhancedNotes?.overview ?? meeting.previewSnippet
            return (
                text: "Based on your local notes and transcript for **\(meeting.title)**:\n\n\(summary)\n\n*(Simulated local response — no external AI service or network call was made.)*",
                citations: meeting.transcript.first.map { first in
                    [TranscriptCitation(id: UUID(), meetingID: meeting.id, meetingTitle: meeting.title, entryID: first.id, timestampSeconds: first.timestampSeconds, speakerName: first.speakerName, excerpt: first.text)]
                } ?? []
            )
        }

        return (
            text: "Searched 32 local meetings on this Mac. Try asking about Sarah's Friday deadline, pending follow-ups, decisions this week, or Northstar Labs' offline security criteria.\n\n*(Simulated local response — zero network requests.)*",
            citations: []
        )
    }
}
