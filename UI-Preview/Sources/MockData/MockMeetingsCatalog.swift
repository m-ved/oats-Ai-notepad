import Foundation

/// 32 realistic fictional meetings spanning Today, Yesterday, Previous 7 days, and Earlier this month.
/// Entirely synthetic data — zero Lorem Ipsum, zero personal recordings, zero external APIs.
enum MockMeetingsCatalog {
    static let activeMeetingID = UUID(uuidString: "40000000-0000-0000-0000-000000000001")!
    static let designReviewID = UUID(uuidString: "40000000-0000-0000-0000-000000000002")!
    static let launchReadinessID = UUID(uuidString: "40000000-0000-0000-0000-000000000003")!
    static let hinglishSprintID = UUID(uuidString: "40000000-0000-0000-0000-000000000004")!
    static let northstarClientID = UUID(uuidString: "40000000-0000-0000-0000-000000000005")!
    static let hindiInterviewID = UUID(uuidString: "40000000-0000-0000-0000-000000000006")!

    private static func daysAgo(_ days: Int, hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
    }

    static func buildAllMeetings() -> [MeetingItem] {
        let F = MockParticipantsAndFolders.self
        let P = MockParticipantsAndFolders.self

        // 1. Flagship Active Meeting (Today)
        let activeSync = MeetingItem(
            id: activeMeetingID,
            title: "Product & Inference Sync",
            date: daysAgo(0, hour: 10, minute: 30),
            dateGroup: .today,
            timeLabel: "10:30 AM",
            durationMinutes: 28,
            status: .active,
            platform: .googleMeet,
            folderID: F.productFolderID,
            isFavorite: true,
            participants: [P.you, P.sarah, P.rohan],
            previewSnippet: "Finalize onboarding flow, review 8 GB local inference headroom, and refine quiet note-taking ergonomics.",
            userNotes: """
            Product discussion

            - Finalize onboarding flow (keep to 6 crisp steps, no account wall)
            - Review local inference performance on 8 GB Macs
            - Use plain labels: Lightweight, Balanced, Quality
            - Improve transcription accuracy for Hinglish fillers
            - Release preparation & dark mode review
            """,
            enhancedNotes: nil,
            transcript: MockTranscripts.activeProductSync(),
            sampleConversationLabel: "Active 3-Speaker Sync"
        )

        // 2. Flagship Completed Meeting #1 — 2-Speaker Design Review (Today)
        let designReview = MeetingItem(
            id: designReviewID,
            title: "macOS Workspace Design Review",
            date: daysAgo(0, hour: 9, minute: 0),
            dateGroup: .today,
            timeLabel: "9:00 AM",
            durationMinutes: 42,
            status: .completed,
            platform: .googleMeet,
            folderID: F.productFolderID,
            isFavorite: true,
            participants: [P.you, P.sarah],
            previewSnippet: "Warm paper light canvas approved; lock visual tokens by Thursday afternoon and dark mode contrast by Friday 4 PM.",
            userNotes: """
            macOS Workspace feedback

            - Warm paper canvas feels way calmer than stark white
            - Keep reading column ~720 pt like Apple Notes
            - Compact bottom recording bar works well
            - Make Enhanced vs My Notes distinction super clear
            - Deadlines: Thursday layout, Friday 4 PM dark mode
            - Add Cmd+K and transcript drawer shortcut
            """,
            enhancedNotes: EnhancedNotesDocument(
                generatedModelName: "Local Synthesis (Preview)",
                overview: "Reviewed the macOS Oats AI-Notepad workspace prototype after live note-taking tests. Confirmed the warm-neutral paper aesthetic, comfortable reading measure, and compact recording controls, while establishing concrete milestones for layout lock and dark mode verification.",
                keyDiscussionPoints: [
                    EnhancedPoint(
                        id: UUID(),
                        text: "The warm paper canvas (#FAF9F5) and ~720 pt central editor column significantly improved reading calm compared to generic SaaS layouts.",
                        rootedInUserNotes: true,
                        citation: TranscriptCitation(id: UUID(), meetingID: designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewWarmPaperID, timestampSeconds: 58, speakerName: "Sarah Chen", excerpt: "The warm paper canvas makes a huge difference over stark white. Keeping the central column around 720 points wide makes it read like Apple Notes.")
                    ),
                    EnhancedPoint(
                        id: UUID(),
                        text: "Compact recording controls with a subtle waveform stayed unobtrusive during active note-taking.",
                        rootedInUserNotes: true,
                        citation: TranscriptCitation(id: UUID(), meetingID: designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewTranscriptToggleID, timestampSeconds: 148, speakerName: "Sarah Chen", excerpt: "Not at all once we made it a compact bar with a quiet waveform.")
                    ),
                    EnhancedPoint(
                        id: UUID(),
                        text: "Users need unmistakable visual distinction between their own rough notes and locally enhanced summaries, plus instant source jump-links.",
                        rootedInUserNotes: false,
                        citation: TranscriptCitation(id: UUID(), meetingID: designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewTranscriptToggleID, timestampSeconds: 148, speakerName: "Sarah Chen", excerpt: "Making the Enhanced Notes vs My Notes toggle unmistakable so people always know which lines they wrote versus what local AI expanded.")
                    )
                ],
                decisions: [
                    DecisionRecord(
                        id: UUID(),
                        summary: "Lock core visual tokens and three-column sidebar hierarchy by Thursday afternoon.",
                        rationale: "Unblocks engineering handoff for Monday sprint kickoff.",
                        citation: TranscriptCitation(id: UUID(), meetingID: designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewDeadlineID, timestampSeconds: 235, speakerName: "Sarah Chen", excerpt: "Let's lock the visual tokens and sidebar hierarchy by Thursday afternoon, and ship the dark mode contrast pass by Friday at 4 PM.")
                    ),
                    DecisionRecord(
                        id: UUID(),
                        summary: "Complete dark mode contrast audit by Friday at 4:00 PM.",
                        rationale: "Ensures WCAG AA contrast on warm charcoal surfaces before external preview.",
                        citation: TranscriptCitation(id: UUID(), meetingID: designReviewID, meetingTitle: "macOS Workspace Design Review", entryID: MockTranscripts.designReviewDeadlineID, timestampSeconds: 235, speakerName: "Sarah Chen", excerpt: "Ship the dark mode contrast pass by Friday at 4 PM.")
                    )
                ],
                actionItems: [
                    ActionItemRecord(id: UUID(), text: "Finalize warm-neutral color tokens and spacing documentation", owner: "Sarah Chen", dueHint: "Thu 4:00 PM", isCompleted: false, citation: nil),
                    ActionItemRecord(id: UUID(), text: "Add Command+K command palette and collapsible transcript keyboard shortcuts", owner: "Aarav Mehta", dueHint: "Fri 2:00 PM", isCompleted: true, citation: nil),
                    ActionItemRecord(id: UUID(), text: "Run dark mode readability check across 1280×800 and 1512×982 windows", owner: "Sarah Chen", dueHint: "Fri 4:00 PM", isCompleted: false, citation: nil)
                ],
                openQuestions: [
                    "Should the Floating Controls pill dock automatically when the main window is minimized?",
                    "Do first-time users prefer the Live Transcript panel collapsed or open during their very first sample meeting?"
                ],
                nextSteps: [
                    "Share updated macOS UI preview screenshots in Thursday's product review.",
                    "Validate keyboard-only navigation across sidebar, editor, and command palette."
                ]
            ),
            transcript: MockTranscripts.twoSpeakerDesignReview(),
            sampleConversationLabel: "2-Speaker Design Review"
        )

        // 3. Flagship Completed Meeting #2 — 5-Speaker Launch Readiness (Today)
        let launchReadiness = MeetingItem(
            id: launchReadinessID,
            title: "Open-Source Preview Readiness Check",
            date: daysAgo(0, hour: 11, minute: 30),
            dateGroup: .today,
            timeLabel: "11:30 AM",
            durationMinutes: 35,
            status: .completed,
            platform: .zoom,
            folderID: F.engineeringFolderID,
            isFavorite: true,
            participants: [P.you, P.elena, P.dev, P.marcus, P.rohan, P.siddharth],
            previewSnippet: "AirPods AUHAL capture verified at 8.6% CPU with 0 drops; air-gapped tokenizer test and 60-min endurance run scheduled next.",
            userNotes: """
            Launch readiness

            - AirPods Pro AUHAL test passed: 8.6% CPU, 67 MB RAM, 0 drops
            - Open item: ~277 ms BT startup mic timestamp jump
            - WhisperKit offline needs BOTH modelFolder + tokenizerFolder + download=false
            - No license committed until Tom review finishes
            - 60-min drift + silence endurance next week
            """,
            enhancedNotes: EnhancedNotesDocument(
                generatedModelName: "Local Synthesis (Preview)",
                overview: "Cross-functional engineering readiness sync reviewing Bluetooth audio reliability, offline WhisperKit loading constraints, repository hygiene, and upcoming endurance validation.",
                keyDiscussionPoints: [
                    EnhancedPoint(
                        id: UUID(),
                        text: "Input-Only AUHAL resolved AirPods Pro -10868 failures with 8.64% average CPU, 66.96 MB average RAM, and zero dropped frames across both capture channels.",
                        rootedInUserNotes: true,
                        citation: TranscriptCitation(id: UUID(), meetingID: launchReadinessID, meetingTitle: "Open-Source Preview Readiness Check", entryID: MockTranscripts.inferenceBluetoothID, timestampSeconds: 42, speakerName: "Devika Nair", excerpt: "Input-only AUHAL fixed the AirPods -10868 error completely. We saw 8.6% average CPU, 67 MB memory, and zero dropped frames.")
                    ),
                    EnhancedPoint(
                        id: UUID(),
                        text: "Offline WhisperKit loading requires explicit local modelFolder and tokenizerFolder paths with download disabled, validated with networking physically disconnected.",
                        rootedInUserNotes: true,
                        citation: TranscriptCitation(id: UUID(), meetingID: launchReadinessID, meetingTitle: "Open-Source Preview Readiness Check", entryID: MockTranscripts.launchOverlapID, timestampSeconds: 134, speakerName: "Rohan Kulkarni", excerpt: "WhisperKit offline loading works cleanly as long as both modelFolder and tokenizerFolder are local with download set to false.")
                    )
                ],
                decisions: [
                    DecisionRecord(
                        id: UUID(),
                        summary: "Hold final open-source LICENSE file selection until legal review completes.",
                        rationale: "Ensures alignment across MIT and Apache-2.0 upstream provider dependencies.",
                        citation: nil
                    )
                ],
                actionItems: [
                    ActionItemRecord(id: UUID(), text: "Trace the ~277 ms Bluetooth startup microphone timestamp discontinuity", owner: "Devika Nair", dueHint: "Next Tue", isCompleted: false, citation: nil),
                    ActionItemRecord(id: UUID(), text: "Execute 60-minute drift and silence-hallucination matrix on 8 GB and 16 GB Macs", owner: "Siddharth Rao", dueHint: "Next Thu", isCompleted: false, citation: nil),
                    ActionItemRecord(id: UUID(), text: "Complete air-gapped Wi-Fi-off WhisperKit tokenizer verification", owner: "Rohan Kulkarni", dueHint: "Tomorrow", isCompleted: false, citation: nil)
                ],
                openQuestions: [
                    "Which quantized checkpoint delivers the best Hindi/Hinglish WER under a 1.5 GB RAM ceiling on 8 GB Macs?"
                ],
                nextSteps: [
                    "Publish internal benchmark comparison table after endurance runs complete."
                ]
            ),
            transcript: MockTranscripts.fiveSpeakerLaunchReadiness(),
            sampleConversationLabel: "5-Speaker Overlap & Interruptions"
        )

        // 4. Hinglish Sprint Planning (Yesterday)
        let hinglishSprint = MeetingItem(
            id: hinglishSprintID,
            title: "Sprint 14 Planning (Hinglish)",
            date: daysAgo(1, hour: 15, minute: 0),
            dateGroup: .yesterday,
            timeLabel: "3:00 PM",
            durationMinutes: 45,
            status: .completed,
            platform: .googleMeet,
            folderID: F.engineeringFolderID,
            isFavorite: true,
            participants: [P.you, P.kabir, P.priya, P.rohan],
            previewSnippet: "UI prototype freeze set for tomorrow evening ahead of Friday user testing; adding Hinglish filler benchmarks.",
            userNotes: """
            Sprint 14 Hinglish sync

            - UI prototype freeze kal shaam tak before Friday testing
            - Founders asked for Romanized Hinglish + optional Devanagari
            - Add Hinglish filler fixtures (accha, matlab, haan)
            - Ensure Cmd+K, folders, and model manager are clickable
            """,
            enhancedNotes: EnhancedNotesDocument(
                generatedModelName: "Local Synthesis (Preview)",
                overview: "Aligned Sprint 14 priorities around Friday's usability testing sessions and offline Hindi/Hinglish transcription evaluation.",
                keyDiscussionPoints: [
                    EnhancedPoint(
                        id: UUID(),
                        text: "UI prototype freezes tomorrow evening so user testing can begin Friday morning with interactive command palette, folder management, and model manager flows.",
                        rootedInUserNotes: true,
                        citation: TranscriptCitation(id: UUID(), meetingID: hinglishSprintID, meetingTitle: "Sprint 14 Planning (Hinglish)", entryID: MockTranscripts.hinglishFreezeID, timestampSeconds: 48, speakerName: "Kabir Verma", excerpt: "Kal shaam tak UI prototype ka freeze kar dete hain, because Priya ko Friday morning user testing sessions run karne hain.")
                    ),
                    EnhancedPoint(
                        id: UUID(),
                        text: "Three founders in recent interviews preferred Romanized Hinglish readability while requesting optional Devanagari script support.",
                        rootedInUserNotes: true,
                        citation: nil
                    )
                ],
                decisions: [
                    DecisionRecord(id: UUID(), summary: "Freeze interactive UI preview by tomorrow evening for Friday user testing.", rationale: "Gives Priya a full day to prepare realistic test tasks.", citation: nil)
                ],
                actionItems: [
                    ActionItemRecord(id: UUID(), text: "Add Hinglish conversational filler fixtures to local benchmark set", owner: "Rohan Kulkarni", dueHint: "Fri", isCompleted: false, citation: nil),
                    ActionItemRecord(id: UUID(), text: "Verify folder rename and command palette flows before freeze", owner: "Kabir Verma", dueHint: "Tomorrow 6 PM", isCompleted: true, citation: nil)
                ],
                openQuestions: ["Should Hinglish script preference be per-meeting or global in Transcription Settings?"],
                nextSteps: ["Review Friday usability test synthesis on Monday morning."]
            ),
            transcript: MockTranscripts.hinglishSprintPlanning(),
            sampleConversationLabel: "Hinglish Sprint Planning"
        )

        // 5. Northstar Labs Client Discovery (Yesterday)
        let northstarCall = MeetingItem(
            id: northstarClientID,
            title: "Northstar Labs — Security & Offline Pilot",
            date: daysAgo(1, hour: 11, minute: 0),
            dateGroup: .yesterday,
            timeLabel: "11:00 AM",
            durationMinutes: 50,
            status: .completed,
            platform: .zoom,
            folderID: F.clientsFolderID,
            isFavorite: true,
            participants: [P.you, P.hannah, P.daniel],
            previewSnippet: "12-seat MacBook Pro pilot contingent on zero cloud upload, local SHA-256 model import, and safe bundle inspection.",
            userNotes: """
            Northstar Labs pilot criteria

            - Zero audio upload — strict local policy
            - Internal artifact mirror import + SHA-256 verification
            - No arbitrary script execution from imported models
            - Transcript citations linked to enhanced notes
            - 12 MacBook Pro pilot users next month
            """,
            enhancedNotes: EnhancedNotesDocument(
                generatedModelName: "Local Synthesis (Preview)",
                overview: "Met with Northstar Labs Product and Security leadership to confirm technical requirements for a 12-user MacBook Pro offline pilot.",
                keyDiscussionPoints: [
                    EnhancedPoint(
                        id: UUID(),
                        text: "Security policy mandates zero audio egress, no mandatory user accounts, and deterministic SHA-256 verified local model installation.",
                        rootedInUserNotes: true,
                        citation: TranscriptCitation(id: UUID(), meetingID: northstarClientID, meetingTitle: "Northstar Labs — Security & Offline Pilot", entryID: MockTranscripts.clientSecurityID, timestampSeconds: 108, speakerName: "Daniel Okafor", excerpt: "Our policy is zero audio leaving the laptop, zero mandatory accounts, and deterministic offline model installation with SHA-256 verification.")
                    )
                ],
                decisions: [
                    DecisionRecord(id: UUID(), summary: "Proceed toward a 12-user MacBook Pro pilot next month once air-gapped checklist is signed off.", rationale: "Offline SHA-256 import and safe bundle checks satisfy Northstar security requirements.", citation: nil)
                ],
                actionItems: [
                    ActionItemRecord(id: UUID(), text: "Send Offline Requirements and Model Security brief to Daniel Okafor", owner: "Aarav Mehta", dueHint: "Wed", isCompleted: false, citation: nil),
                    ActionItemRecord(id: UUID(), text: "Confirm pilot cohort hardware mix (8 GB vs 16 GB Apple Silicon)", owner: "Hannah Lindqvist", dueHint: "Next Mon", isCompleted: false, citation: nil)
                ],
                openQuestions: ["Will Northstar distribute model folders via MDM or manual local directory import?"],
                nextSteps: ["Schedule security sign-off walkthrough with Daniel next week."]
            ),
            transcript: MockTranscripts.longClientDiscoveryCall(),
            sampleConversationLabel: "Long Client Discovery Call"
        )

        // 6. Hindi Customer Interview (Yesterday)
        let hindiInterview = MeetingItem(
            id: hindiInterviewID,
            title: "Verve Health — Hindi Workflow Interview",
            date: daysAgo(1, hour: 17, minute: 15),
            dateGroup: .yesterday,
            timeLabel: "5:15 PM",
            durationMinutes: 30,
            status: .completed,
            platform: .googleMeet,
            folderID: F.researchFolderID,
            isFavorite: false,
            participants: [P.priya, P.meera],
            previewSnippet: "Clinical teams avoid cloud bots due to patient privacy; strong demand for calm offline Hindi/English notes.",
            userNotes: """
            Verve Health interview (Meera)

            - 5-6 calls daily with clinic staff & doctors
            - Cloud bots completely banned for privacy
            - Wants 100% offline Mac app with zero sign-in
            - Quiet notepad layout during live discussions
            """,
            enhancedNotes: EnhancedNotesDocument(
                generatedModelName: "Local Synthesis (Preview)",
                overview: "Customer research interview in Hindi with Meera Krishnan (Founder, Verve Health) highlighting strict clinical privacy requirements and preference for a distraction-free offline notepad.",
                keyDiscussionPoints: [
                    EnhancedPoint(id: UUID(), text: "Healthcare teams handle 5–6 confidential calls daily where cloud meeting bots are non-starters.", rootedInUserNotes: true, citation: nil),
                    EnhancedPoint(id: UUID(), text: "Calm, minimal typing interface matters more during calls than displaying live diagnostics or scrolling transcripts.", rootedInUserNotes: true, citation: nil)
                ],
                decisions: [],
                actionItems: [
                    ActionItemRecord(id: UUID(), text: "Include Hindi Devanagari clinic terminology in Phase 0B.1 test corpus", owner: "Priya Sharma", dueHint: "Next Fri", isCompleted: false, citation: nil)
                ],
                openQuestions: ["Would clinic staff export notes as Markdown or plain text?"],
                nextSteps: ["Follow up with Meera once Hindi Whisper Large V3 Turbo benchmarks are ready."]
            ),
            transcript: MockTranscripts.hindiProductInterview(),
            sampleConversationLabel: "Hindi Customer Interview"
        )

        // Remaining 26 realistic meetings across Today, Yesterday, Previous 7 days, Earlier this month (Total = 32 meetings!)
        struct QuickSeed {
            let title: String
            let daysAgo: Int
            let hour: Int
            let minute: Int
            let timeLabel: String
            let group: MeetingDateGroup
            let duration: Int
            let status: MeetingStatus
            let platform: MeetingPlatform
            let folder: UUID?
            let favorite: Bool
            let participants: [Participant]
            let preview: String
            let notes: String
            let overview: String
            let decision: String?
            let action: (String, String)?
        }

        let seeds: [QuickSeed] = [
            // Today (more)
            QuickSeed(title: "1:1 with Sarah Chen — Typography Polish", daysAgo: 0, hour: 14, minute: 0, timeLabel: "2:00 PM", group: .today, duration: 30, status: .upcoming, platform: .googleMeet, folder: F.productFolderID, favorite: false, participants: [P.you, P.sarah], preview: "Agenda: review SF Pro line heights, sidebar hover contrast, and empty state illustrations.", notes: "Agenda\n\n- Compare 15.5 pt vs 16 pt editor body\n- Check sidebar item padding on 13-inch MacBook Air\n- Confirm floating pill collapse state", overview: "Upcoming 1:1 typography review.", decision: nil, action: nil),
            QuickSeed(title: "SwiftUI Candidate Interview — Ananya Iyer", daysAgo: 0, hour: 16, minute: 0, timeLabel: "4:00 PM", group: .today, duration: 45, status: .upcoming, platform: .zoom, folder: F.interviewsFolderID, favorite: false, participants: [P.you, P.elena, P.ananya], preview: "Focus on macOS AppKit/SwiftUI interop, accessibility, and animation restraint.", notes: "Interview plan\n\n- Walkthrough of past macOS app architecture\n- State management & performance without over-rendering\n- Accessibility & keyboard focus management", overview: "Upcoming senior SwiftUI interview.", decision: nil, action: nil),
            QuickSeed(title: "Scratchpad — Open-Source Launch Story", daysAgo: 0, hour: 8, minute: 15, timeLabel: "8:15 AM", group: .today, duration: 0, status: .blankNote, platform: .inPerson, folder: F.personalFolderID, favorite: false, participants: [P.you], preview: "Key narrative pillars: local privacy by default, no bots, no subscriptions, native Apple Silicon speed.", notes: "Launch narrative notes\n\n- Why offline-first matters for real work\n- Native SwiftUI speed vs Electron memory tax\n- Respecting user ownership of notes & local models\n- Inviting community providers (Parakeet, Qwen3-ASR, whisper.cpp)", overview: "Personal draft note.", decision: nil, action: nil),

            // Yesterday (more)
            QuickSeed(title: "Open-Source License Options with Tom", daysAgo: 1, hour: 13, minute: 30, timeLabel: "1:30 PM", group: .yesterday, duration: 35, status: .completed, platform: .teams, folder: F.productFolderID, favorite: false, participants: [P.you, P.tom, P.lucas], preview: "Compared MIT and Apache-2.0 implications with CC-BY-4.0 Parakeet weights and Moonshine Community exclusions.", notes: "- MIT simplest for contributors; Apache-2.0 adds explicit patent grant\n- Keep Moonshine Community checkpoints out of default catalog\n- Add NOTICE file when first SPM package lands", overview: "Reviewed licensing compatibility across core application code and planned model providers.", decision: "Exclude non-commercial model checkpoints from default catalog.", action: ("Prepare one-page MIT vs Apache-2.0 summary", "Tom Gallagher")),
            QuickSeed(title: "Audio Engine Post-Mortem: Bluetooth HFP", daysAgo: 1, hour: 9, minute: 30, timeLabel: "9:30 AM", group: .yesterday, duration: 40, status: .completed, platform: .slackHuddle, folder: F.engineeringFolderID, favorite: false, participants: [P.you, P.dev, P.marcus], preview: "Documented why AVAudioEngine.inputNode caused CADefaultDeviceAggregate churn and how AUHAL solved it.", notes: "- AVAudioEngine inputNode touches defaultOutput before CurrentDevice\n- Input-Only AUHAL keeps AirPods A2DP clean when MacBook mic selected\n- Mic-first startup + settle prevents stale 48 kHz process tap format", overview: "Technical debrief documenting the root cause and fix for AirPods Pro -10868 startup failures.", decision: "Standardize on Input-Only AUHAL whenever Bluetooth or non-default inputs are active.", action: ("Write Bluetooth troubleshooting section in ARCHITECTURE.md", "Devika Nair")),

            // Previous 7 days (11 meetings)
            QuickSeed(title: "8 GB MacBook Air Memory Envelope Study", daysAgo: 2, hour: 11, minute: 0, timeLabel: "Tue, 11:00 AM", group: .previous7Days, duration: 45, status: .completed, platform: .googleMeet, folder: F.engineeringFolderID, favorite: true, participants: [P.you, P.rohan, P.siddharth], preview: "Mapped real memory budgets alongside Chrome video calls to define Lightweight, Balanced, and Quality profiles.", notes: "- macOS + browser call consumes ~5–6 GB on 8 GB MacBook Air\n- Cap Lightweight model recommendations around 1.2 GB RAM\n- Never infer hardware tier from M1/M2/M3 names; read physicalMemory", overview: "Established memory-driven hardware profiles to keep entry-level 8 GB Apple Silicon Macs responsive during calls.", decision: "Derive hardware profiles strictly from physical memory and live memory pressure.", action: ("Validate 8 GB profile recommendations under warning pressure", "Rohan Kulkarni")),
            QuickSeed(title: "Founder Interview #8 — Remote Agency Workflow", daysAgo: 2, hour: 15, minute: 30, timeLabel: "Tue, 3:30 PM", group: .previous7Days, duration: 30, status: .completed, platform: .zoom, folder: F.researchFolderID, favorite: false, participants: [P.priya, P.you], preview: "Agencies run 7+ client calls per day and want folders by client plus instant copy to Markdown.", notes: "- Client folders are the #1 organization pattern\n- One-click copy as Markdown into Notion or Linear\n- Hates waiting 5 minutes for cloud emails after a call", overview: "User research interview highlighting client folder workflows and fast local post-meeting turnaround.", decision: nil, action: ("Add quick Copy as Markdown action to completed meeting bar", "Aarav Mehta")),
            QuickSeed(title: "Command Palette & Keyboard Navigation Critique", daysAgo: 3, hour: 10, minute: 0, timeLabel: "Mon, 10:00 AM", group: .previous7Days, duration: 30, status: .completed, platform: .googleMeet, folder: F.productFolderID, favorite: false, participants: [P.you, P.sarah, P.kabir], preview: "Modeled Cmd+K latency and visual density after Raycast without sacrificing warm editorial polish.", notes: "- Instant search across titles, participants, transcripts, folders\n- Include quick actions: New Note, Toggle Appearance, Open Settings\n- Keep shortcuts visible in muted monospace badges", overview: "Refined keyboard-first navigation patterns and command palette ranking rules.", decision: "Support Cmd+K, Cmd+N, Cmd+F, Cmd+, and Escape across the entire workspace.", action: ("Prototype keyboard arrow selection inside Command Palette", "Kabir Verma")),
            QuickSeed(title: "Community Provider API Review with Lucas", daysAgo: 3, hour: 14, minute: 0, timeLabel: "Mon, 2:00 PM", group: .previous7Days, duration: 50, status: .completed, platform: .zoom, folder: F.engineeringFolderID, favorite: false, participants: [P.you, P.lucas, P.rohan], preview: "External Swift contributor reviewed TranscriptionProvider protocol and BatchTranscriptionSessionAdapter ergonomics.", notes: "- Contributor can implement a provider in one Swift file\n- Batch adapter avoids faking streaming partials\n- Clear separation from AudioPipeline makes testing straightforward", overview: "Walked an external open-source Swift maintainer through the pluggable TranscriptionProvider interfaces.", decision: "Ship a concise PROVIDER_GUIDE.md with a test-only reference implementation.", action: ("Publish provider checklist in documentation", "Lucas Weber")),
            QuickSeed(title: "Design System Color & Contrast Audit", daysAgo: 4, hour: 16, minute: 0, timeLabel: "Sun, 4:00 PM", group: .previous7Days, duration: 40, status: .completed, platform: .inPerson, folder: F.productFolderID, favorite: false, participants: [P.you, P.sarah], preview: "Evaluated forest-sage accent contrast in both warm paper light mode and charcoal dark mode.", notes: "- Light accent #2E6B47 achieves >6:1 contrast on white\n- Dark accent #63AD7F reads clearly without neon glare\n- Keep hairline borders at 8% opacity for calm separation", overview: "Verified WCAG contrast ratios across every semantic surface, border, and speaker accent token.", decision: "Adopt restrained forest-sage as the sole primary accent.", action: ("Document light/dark hex and contrast ratios in DESIGN_SYSTEM.md", "Sarah Chen")),
            QuickSeed(title: "Candidate Debrief — Audio DSP Role", daysAgo: 4, hour: 11, minute: 30, timeLabel: "Sun, 11:30 AM", group: .previous7Days, duration: 25, status: .completed, platform: .googleMeet, folder: F.interviewsFolderID, favorite: false, participants: [P.you, P.elena, P.dev], preview: "Strong Core Audio fundamentals; move forward to final architecture conversation.", notes: "- Solid grasp of lock-free ring buffers and real-time audio safety\n- Thoughtful questions on clock drift and SRC latency\n- Recommend advancing to final round", overview: "Hiring debrief aligning on next interview step for the Audio DSP candidate.", decision: "Advance candidate to final architecture review.", action: ("Send scheduling links for final loop", "Elena Morales")),
            QuickSeed(title: "Calendar & Pre-Meeting Brief UX Sketch", daysAgo: 5, hour: 13, minute: 0, timeLabel: "Sat, 1:00 PM", group: .previous7Days, duration: 35, status: .completed, platform: .googleMeet, folder: F.productFolderID, favorite: false, participants: [P.sarah, P.priya, P.you], preview: "Designed clean Notion-Calendar-inspired upcoming blocks without turning the app into a full calendar suite.", notes: "- Show Today and Upcoming cleanly on Home and Calendar tab\n- One click creates linked notes before the meeting starts\n- Clearly display Meet/Zoom/Teams badges", overview: "Scoped the optional Calendar view so it stays calm, lightweight, and centered on preparing meeting notes.", decision: "Keep Calendar strictly list/agenda-focused rather than a dense week grid.", action: ("Design meeting detection banner states", "Sarah Chen")),
            QuickSeed(title: "WhisperKit vs Parakeet vs Qwen3-ASR Roadmap", daysAgo: 5, hour: 10, minute: 0, timeLabel: "Sat, 10:00 AM", group: .previous7Days, duration: 55, status: .completed, platform: .zoom, folder: F.researchFolderID, favorite: true, participants: [P.you, P.rohan, P.marcus], preview: "Prioritized WhisperKit first for multilingual Hindi/Hinglish coverage, followed by Parakeet TDT for English speed.", notes: "- WhisperKit MIT + multilingual Hindi/Hinglish makes it best first provider\n- Parakeet TDT excels on English speed and tight word timestamps\n- Qwen3-ASR via MLX Swift is a compelling Apache-2.0 comparison", overview: "Sequenced offline ASR provider integrations and benchmark comparison dimensions.", decision: "Integrate WhisperKit first, followed by FluidAudio/Parakeet and MLX Qwen3-ASR.", action: ("Build provider-independent WER/CER benchmark runner", "Rohan Kulkarni")),
            QuickSeed(title: "Acme Design Studio — Team Workflow Chat", daysAgo: 6, hour: 15, minute: 0, timeLabel: "Fri, 3:00 PM", group: .previous7Days, duration: 30, status: .completed, platform: .googleMeet, folder: F.clientsFolderID, favorite: false, participants: [P.you, P.neha], preview: "Design agencies want simple folder sharing and clean client recap exports without bots joining pitches.", notes: "- Agency partners dislike awkward 'Notetaker joined' banners during client pitches\n- Want clean Overview + Decisions + Action Items copy\n- Excited about open-source local model privacy", overview: "Discovery call with a 20-person product design studio evaluating bot-free local note-taking.", decision: nil, action: ("Add client pitch recap sample to onboarding", "Neha Gupta")),
            QuickSeed(title: "Weekly Personal Reflection & Focus Areas", daysAgo: 6, hour: 8, minute: 30, timeLabel: "Fri, 8:30 AM", group: .previous7Days, duration: 0, status: .blankNote, platform: .inPerson, folder: F.personalFolderID, favorite: false, participants: [P.you], preview: "Protect deep engineering mornings; keep UI craft uncompromising and grounded in real macOS usage.", notes: "Weekly focus\n\n- Keep design surface calm and uncluttered\n- Never trade audio reliability for UI chrome\n- Review every screen at 1280×800 and 1512×982", overview: "Personal reflection note.", decision: nil, action: nil),
            QuickSeed(title: "Accessibility & Reduce Motion Review", daysAgo: 6, hour: 17, minute: 0, timeLabel: "Fri, 5:00 PM", group: .previous7Days, duration: 30, status: .completed, platform: .slackHuddle, folder: F.productFolderID, favorite: false, participants: [P.sarah, P.kabir], preview: "Verified keyboard focus order, VoiceOver labels on icon buttons, and Reduce Motion waveform fallback.", notes: "- Every icon-only button requires explicit accessibilityLabel\n- Animated waveform becomes calm static level bars under Reduce Motion\n- Avoid emoji as UI icons; stick strictly to SF Symbols", overview: "Accessibility pass ensuring full keyboard and assistive-technology compatibility.", decision: "Respect accessibilityReduceMotion across all transitions and waveform views.", action: ("Write ACCESSIBILITY.md checklist for contributors", "Kabir Verma")),

            // Earlier this month (10 meetings)
            QuickSeed(title: "Acoustic Leakage & Echo Measurement Plan", daysAgo: 9, hour: 11, minute: 0, timeLabel: "Dec 18, 11:00 AM", group: .earlierThisMonth, duration: 40, status: .completed, platform: .zoom, folder: F.engineeringFolderID, favorite: false, participants: [P.dev, P.siddharth, P.you], preview: "Defined speaker-bleed test protocol before attempting automatic echo suppression.", notes: "- Measure real bleed on built-in speakers first\n- Avoid altering raw diagnostic WAVs before measuring leakage\n- Headphones remain baseline clean-separation reference", overview: "Aligned on controlled acoustic leakage measurement methodology.", decision: "Keep Phase 0A/0B audio archival free of destructive DSP.", action: ("Run controlled speaker-bleed test on MacBook Pro", "Siddharth Rao")),
            QuickSeed(title: "Community Contributors Kickoff", daysAgo: 10, hour: 16, minute: 0, timeLabel: "Dec 17, 4:00 PM", group: .earlierThisMonth, duration: 45, status: .completed, platform: .googleMeet, folder: F.productFolderID, favorite: false, participants: [P.you, P.neha, P.lucas], preview: "Drafted contributor guide, good-first-issue labels, and clear modular boundaries.", notes: "- Keep Xcode project zero-setup with minimal dependencies\n- Document provider contract clearly\n- Highlight local-first privacy values in README", overview: "Planned community onboarding materials ahead of public open-source launch.", decision: "Keep core project free of Python or Ollama end-user prerequisites.", action: ("Draft README and contributor guide", "Neha Gupta")),
            QuickSeed(title: "Speaker Attribution Privacy Principles", daysAgo: 11, hour: 14, minute: 30, timeLabel: "Dec 16, 2:30 PM", group: .earlierThisMonth, duration: 35, status: .completed, platform: .googleMeet, folder: F.researchFolderID, favorite: true, participants: [P.you, P.priya, P.tom], preview: "Committed to session-only diarization with zero persistent biometric voiceprints by default.", notes: "- Distinguish Microphone, Application audio, Unknown, and Confirmed speaker\n- Never fabricate names when confidence is low\n- Allow quick inline rename per meeting", overview: "Formalized Oats AI-Notepad's privacy-first speaker attribution principles.", decision: "Forbid persistent cross-meeting biometric voiceprints by default.", action: ("Add inline speaker rename popover to Live Transcript", "Sarah Chen")),
            QuickSeed(title: "Q1 Product Roadmap Alignment", daysAgo: 12, hour: 10, minute: 0, timeLabel: "Dec 15, 10:00 AM", group: .earlierThisMonth, duration: 60, status: .completed, platform: .zoom, folder: F.productFolderID, favorite: false, participants: [P.you, P.elena, P.sarah, P.neha], preview: "Sequenced Phase 0B offline transcription, Phase 0C channel attribution, and Phase 1 desktop experience.", notes: "- Milestone 0B: solid offline transcription + model manager\n- Milestone 0C/0D: clean speaker separation and session diarization\n- Milestone 1: full editorial macOS workspace", overview: "Aligned Q1 milestones across audio engineering, local AI, and macOS product design.", decision: "Ship standalone UI preview in parallel with ASR endurance benchmarks.", action: ("Share updated roadmap table in ROADMAP.md", "Elena Morales")),
            QuickSeed(title: "Frontend Candidate Interview — Vikram Joshi", daysAgo: 13, hour: 15, minute: 0, timeLabel: "Dec 14, 3:00 PM", group: .earlierThisMonth, duration: 45, status: .completed, platform: .googleMeet, folder: F.interviewsFolderID, favorite: false, participants: [P.kabir, P.sarah], preview: "Strong web React background; less experience with native AppKit/SwiftUI layout nuances.", notes: "- Great design eye and component modeling\n- Limited macOS native windowing and SwiftUI experience\n- Keep in mind if web docs site expands", overview: "Interview notes for frontend engineering candidate.", decision: "Pass for native macOS role; stay in touch for web documentation.", action: ("Send thoughtful follow-up note", "Elena Morales")),
            QuickSeed(title: "Offline Packaging & Air-Gapped Install Study", daysAgo: 14, hour: 11, minute: 30, timeLabel: "Dec 13, 11:30 AM", group: .earlierThisMonth, duration: 40, status: .completed, platform: .teams, folder: F.engineeringFolderID, favorite: false, participants: [P.marcus, P.rohan], preview: "Verified local directory import flow and SHA-256 verification without network fallback.", notes: "- Validate required files and reject Mach-O/script payloads on import\n- Store under Application Support/MeetingEngine/Models\n- Fail closed if offlineOnly=true and network requested", overview: "Reviewed offline model import security and directory structure.", decision: "Reject executable binaries and escaping symlinks during local model import.", action: ("Add security unit test for shebang/Mach-O rejection", "Marcus Reid")),
            QuickSeed(title: "User Interview #5 — Product Manager Notes", daysAgo: 15, hour: 16, minute: 30, timeLabel: "Dec 12, 4:30 PM", group: .earlierThisMonth, duration: 30, status: .completed, platform: .zoom, folder: F.researchFolderID, favorite: false, participants: [P.priya, P.hannah], preview: "PMs want to compare their raw notes against AI summaries without ever losing their original wording.", notes: "- Original notes are sacred — never overwrite silently\n- Side-by-side Compare view builds instant trust\n- Clicking a summary bullet should jump straight to the spoken quote", overview: "Product manager workflow interview validating non-destructive enhancement and citation traceability.", decision: "Provide Enhanced Notes, My Notes, Compare, and Transcript views on every completed meeting.", action: ("Design Compare split view in completed meeting screen", "Sarah Chen")),
            QuickSeed(title: "Meridian Bio — Privacy Architecture Q&A", daysAgo: 16, hour: 13, minute: 0, timeLabel: "Dec 11, 1:00 PM", group: .earlierThisMonth, duration: 45, status: .completed, platform: .teams, folder: F.clientsFolderID, favorite: false, participants: [P.you, P.daniel], preview: "Biotech R&D team interested in fully offline Apple Silicon meeting notes with local folder retention.", notes: "- Zero telemetry requirement\n- Easy 30-day retention control and instant local delete\n- Interested in 24 GB+ Quality model profile for technical terms", overview: "Enterprise privacy Q&A covering local retention policies and technical vocabulary benchmarks.", decision: nil, action: ("Include technical biotech vocabulary fixture in benchmark plan", "Rohan Kulkarni")),
            QuickSeed(title: "Long-Form Reading Typography Inspiration", daysAgo: 17, hour: 9, minute: 0, timeLabel: "Dec 10, 9:00 AM", group: .earlierThisMonth, duration: 0, status: .blankNote, platform: .inPerson, folder: F.personalFolderID, favorite: false, participants: [P.you], preview: "Notes on Things 3 spacing rhythm, Apple Notes calmness, and Linear dark mode hairline discipline.", notes: "Design craft notes\n\n- Whitespace is structural, not leftover space\n- Restraint in borders beats heavy drop shadows\n- Let typography hierarchy carry the screen", overview: "Personal design craft reference note.", decision: nil, action: nil),
            QuickSeed(title: "Core Audio Tap Reliability Retro", daysAgo: 19, hour: 14, minute: 0, timeLabel: "Dec 8, 2:00 PM", group: .earlierThisMonth, duration: 35, status: .completed, platform: .slackHuddle, folder: F.engineeringFolderID, favorite: false, participants: [P.dev, P.marcus, P.you], preview: "Celebrated 5-second SPSC ring eliminating all 68k startup dropped frames and cutting UI CPU from 27.5% to 5.1%.", notes: "- Isolating live observables stopped MenuBarExtra 8 Hz redraws\n- Buffered UTF-8 journaling cut disk CPU dramatically\n- Ready to layer clean production UI on top", overview: "Engineering retrospective on Phase 0A.1 stabilization wins.", decision: "Preserve isolated observable store architecture in production UI.", action: ("Map isolated stores in FUTURE_INTEGRATION.md", "Marcus Reid"))
        ]

        var all: [MeetingItem] = [activeSync, designReview, launchReadiness, hinglishSprint, northstarCall, hindiInterview]

        for (index, seed) in seeds.enumerated() {
            let id = UUID(uuidString: String(format: "40000000-0000-0000-0000-%012d", 10 + index))!
            let enhanced: EnhancedNotesDocument? = seed.status == .completed
                ? EnhancedNotesDocument(
                    generatedModelName: "Local Synthesis (Preview)",
                    overview: seed.overview,
                    keyDiscussionPoints: seed.notes
                        .split(separator: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { $0.hasPrefix("-") }
                        .map { line in
                            EnhancedPoint(id: UUID(), text: String(line.dropFirst()).trimmingCharacters(in: .whitespaces), rootedInUserNotes: true, citation: nil)
                        },
                    decisions: seed.decision.map {
                        [DecisionRecord(id: UUID(), summary: $0, rationale: "Agreed during \(seed.title).", citation: nil)]
                    } ?? [],
                    actionItems: seed.action.map {
                        [ActionItemRecord(id: UUID(), text: $0.0, owner: $0.1, dueHint: "This week", isCompleted: false, citation: nil)]
                    } ?? [],
                    openQuestions: ["Any follow-up inputs needed before the next review?"],
                    nextSteps: ["Share recap with participants in the \(seed.folder == F.clientsFolderID ? "client" : "team") channel."]
                )
                : nil

            let defaultTranscript: [TranscriptEntry] = seed.status == .completed
                ? [
                    TranscriptEntry(id: UUID(), speakerName: seed.participants.first?.name ?? "Aarav Mehta", speakerColorIndex: seed.participants.first?.colorIndex ?? 0, sourceChannel: .microphone, isConfirmedSpeaker: true, timestampSeconds: 18, text: "Let's cover the key points for \(seed.title): \(seed.preview)", isFinal: true),
                    TranscriptEntry(id: UUID(), speakerName: seed.participants.last?.name ?? "Sarah Chen", speakerColorIndex: seed.participants.last?.colorIndex ?? 1, sourceChannel: .application, isConfirmedSpeaker: true, timestampSeconds: 74, text: seed.overview, isFinal: true)
                ]
                : []

            all.append(MeetingItem(
                id: id,
                title: seed.title,
                date: daysAgo(seed.daysAgo, hour: seed.hour, minute: seed.minute),
                dateGroup: seed.group,
                timeLabel: seed.timeLabel,
                durationMinutes: seed.duration,
                status: seed.status,
                platform: seed.platform,
                folderID: seed.folder,
                isFavorite: seed.favorite,
                participants: seed.participants,
                previewSnippet: seed.preview,
                userNotes: seed.notes,
                enhancedNotes: enhanced,
                transcript: defaultTranscript
            ))
        }

        return all
    }
}
