import Combine
import Foundation
import SwiftUI

/// Central @MainActor presentation store for the isolated MeetingEngine UI Preview.
/// Drives all 14 screens with realistic mock data, local note editing + undo/redo,
/// simulated recording timers, live transcript updates, mock AI enhancement, folder CRUD,
/// model simulation, command palette search, and appearance overrides.
///
/// Strictly isolated: zero audio capture, zero real permissions, zero network calls, zero AI inference.
@MainActor
final class WorkspaceStore: ObservableObject, RecordingSessionPresenting, TranscriptStreamPresenting, ModelCatalogPresenting {
    // MARK: - Navigation & Chrome
    @Published var sidebarDestination: SidebarDestination = .home
    @Published var selectedMeetingID: UUID? = nil
    @Published var rightPanelMode: RightPanelMode = .none
    @Published var completedMeetingTab: CompletedMeetingTab = .enhanced
    @Published var isSidebarVisible: Bool = true
    @Published var recentlyOpenedIDs: [UUID] = [
        MockMeetingsCatalog.activeMeetingID,
        MockMeetingsCatalog.designReviewID,
        MockMeetingsCatalog.launchReadinessID,
        MockMeetingsCatalog.hinglishSprintID
    ]

    // MARK: - Transient Overlays & Sheets
    @Published var isCommandPalettePresented: Bool = false
    @Published var isOnboardingPresented: Bool = false
    @Published var isFloatingPillVisible: Bool = false
    @Published var isFloatingPillExpanded: Bool = false
    @Published var isSettingsPresented: Bool = false
    @Published var selectedSettingsCategory: SettingsCategory = .general
    @Published var activeDetectionBanner: MeetingDetectionSuggestion? = nil
    @Published var toastMessage: String? = nil
    @Published var highlightedTranscriptEntryID: UUID? = nil

    // MARK: - Core Data Collections (Mock In-Memory)
    @Published var folders: [FolderItem] = MockParticipantsAndFolders.defaultFolders()
    @Published var meetings: [MeetingItem] = MockMeetingsCatalog.buildAllMeetings()
    @Published var calendarEvents: [CalendarEventItem] = MockModelsAndChat.defaultCalendarEvents()

    // MARK: - Simulated Recording Controls (Zero real Core Audio / mic access)
    @Published var recordingPhase: RecordingLifecyclePhase = .recording
    @Published var activeRecordingMeetingID: UUID? = MockMeetingsCatalog.activeMeetingID
    @Published var elapsedRecordingSeconds: TimeInterval = 18 * 60 + 24
    @Published var selectedMicrophoneName: String = "AirPods Pro (Simulated)"
    @Published var selectedApplicationName: String = "Google Chrome — Meet (Simulated)"
    let availableMicrophones: [String] = [
        "AirPods Pro (Simulated)",
        "MacBook Pro Microphone (Simulated)",
        "External USB Microphone (Simulated)",
        "Wired Headset (Simulated)"
    ]
    let availableApplications: [String] = [
        "Google Chrome — Meet (Simulated)",
        "Zoom Workplace (Simulated)",
        "Microsoft Teams (Simulated)",
        "Slack Huddle (Simulated)",
        "No application audio (Mic only)"
    ]
    @Published var simulatedWaveformLevels: [CGFloat] = [0.28, 0.54, 0.82, 0.45, 0.68, 0.34, 0.58, 0.24]

    // MARK: - AI Models & Hardware Profile (Simulated)
    @Published var models: [AIModelOption] = MockModelsAndChat.defaultModels()
    @Published var selectedModelID: String = "whisper-large-v3-turbo-compressed"
    let hardwareSummary: String = "Apple Silicon · 16 GB Unified Memory (Preview Profile)"

    // MARK: - Chat State
    @Published var meetingChats: [UUID: [ChatMessage]] = [:]
    @Published var allMeetingsChat: [ChatMessage] = [
        ChatMessage(
            id: UUID(),
            isUser: false,
            text: "Ask anything across your 32 local meetings — decisions, pending follow-ups, or quotes from specific teammates. Every answer cites local timestamps.",
            timestamp: Date(),
            citations: []
        )
    ]

    // MARK: - Search & Settings
    @Published var recentSearches: [String] = ["Sarah deadline", "AirPods", "Hinglish", "Northstar Labs"]
    @Published var settings: PreviewSettingsState = PreviewSettingsState()

    // MARK: - Lightweight Local Undo/Redo Stacks for Note Editing
    private var noteUndoStack: [UUID: [String]] = [:]
    private var noteRedoStack: [UUID: [String]] = [:]
    private var simulationTimer: AnyCancellable?
    private var downloadTimers: [String: AnyCancellable] = [:]
    private var liveLinesPoolIndex = 0

    private let simulatedLiveAdditions: [(speaker: String, color: Int, channel: AudioOriginChannel, text: String)] = [
        ("Rohan Kulkarni", 3, .application, "I checked the Bluetooth startup timestamp jump — aligning the first two seconds cleanly keeps relative drift under 1 ms."),
        ("Aarav Mehta", 0, .microphone, "Great. Let's make sure the user only ever sees a calm green local badge unless something actually needs attention."),
        ("Sarah Chen", 1, .application, "Yes — progressive disclosure everywhere. Keep diagnostic metrics tucked inside Advanced Settings for power users."),
        ("Aarav Mehta", 0, .microphone, "Let's wrap up in two minutes and test the Enhanced Notes comparison view right after stopping.")
    ]

    init() {
        startSimulationTickerIfNeeded()
    }

    // MARK: - Computed Helpers

    var activePerformanceProfile: ModelPerformanceTier {
        get { settings.activePerformanceProfile }
        set { settings.activePerformanceProfile = newValue }
    }

    var selectedMeeting: MeetingItem? {
        guard let id = selectedMeetingID else { return nil }
        return meetings.first { $0.id == id }
    }

    var selectedModel: AIModelOption? {
        models.first { $0.id == selectedModelID }
    }

    var activeRecordingMeeting: MeetingItem? {
        guard let id = activeRecordingMeetingID else { return nil }
        return meetings.first { $0.id == id }
    }

    var preferredColorScheme: ColorScheme? {
        switch settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var totalInstalledModelMB: Int {
        models.reduce(0) { acc, item in
            if case .installed = item.installState { return acc + item.sizeMB }
            return acc
        }
    }

    var formattedElapsedRecording: String {
        let secs = Int(max(0, elapsedRecordingSeconds))
        let h = secs / 3600
        let m = (secs % 3600) / 60
        let s = secs % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    func folder(for id: UUID?) -> FolderItem? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    func meetings(in folderID: UUID) -> [MeetingItem] {
        meetings.filter { $0.folderID == folderID }.sorted { $0.date > $1.date }
    }

    func upcomingMeetings() -> [MeetingItem] {
        meetings.filter { $0.status == .upcoming }.sorted { $0.date < $1.date }
    }

    func recentNonUpcomingMeetings() -> [MeetingItem] {
        meetings.filter { $0.status != .upcoming }.sorted { $0.date > $1.date }
    }

    func groupedMeetings(_ list: [MeetingItem]) -> [(group: MeetingDateGroup, items: [MeetingItem])] {
        MeetingDateGroup.allCases.compactMap { group in
            let items = list.filter { $0.dateGroup == group }.sorted { $0.date > $1.date }
            return items.isEmpty ? nil : (group, items)
        }
    }

    // MARK: - Navigation Actions

    func openMeeting(_ id: UUID, preferredTab: CompletedMeetingTab? = nil) {
        selectedMeetingID = id
        if let preferredTab {
            completedMeetingTab = preferredTab
        } else if let meeting = meetings.first(where: { $0.id == id }), meeting.status == .completed {
            completedMeetingTab = .enhanced
        }
        recentlyOpenedIDs.removeAll { $0 == id }
        recentlyOpenedIDs.insert(id, at: 0)
        if recentlyOpenedIDs.count > 6 {
            recentlyOpenedIDs = Array(recentlyOpenedIDs.prefix(6))
        }
        if let meeting = meetings.first(where: { $0.id == id }), meeting.status == .active {
            if settings.showLiveTranscriptDuringMeeting && rightPanelMode == .none {
                rightPanelMode = .transcript
            }
        }
    }

    func navigateToDestination(_ destination: SidebarDestination) {
        sidebarDestination = destination
        selectedMeetingID = nil
        if destination == .askAllMeetings {
            rightPanelMode = .none
        }
    }

    func toggleRightPanel(_ mode: RightPanelMode) {
        if rightPanelMode == mode {
            rightPanelMode = .none
        } else {
            rightPanelMode = mode
        }
    }

    func jumpToCitation(_ citation: TranscriptCitation) {
        openMeeting(citation.meetingID)
        if let meeting = meetings.first(where: { $0.id == citation.meetingID }) {
            if meeting.status == .completed {
                rightPanelMode = .transcript
            } else {
                rightPanelMode = .transcript
            }
        }
        if let targetID = citation.entryID {
            highlightedTranscriptEntryID = targetID
        } else if let closest = meetings.first(where: { $0.id == citation.meetingID })?.transcript.min(by: {
            abs($0.timestampSeconds - citation.timestampSeconds) < abs($1.timestampSeconds - citation.timestampSeconds)
        }) {
            highlightedTranscriptEntryID = closest.id
        }
        showToast("Jumped to \(citation.formattedTimestamp) · \(citation.speakerName)")
    }

    // MARK: - Meeting Creation & Editing

    @discardableResult
    func createNewNote(startRecording: Bool, title: String? = nil, platform: MeetingPlatform = .inPerson,
                       participants: [Participant]? = nil, folderID: UUID? = nil) -> UUID {
        let now = Date()
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        let newID = UUID()
        let defaultTitle = title ?? (startRecording ? "Untitled Meeting" : "Untitled Note")
        let item = MeetingItem(
            id: newID,
            title: defaultTitle,
            date: now,
            dateGroup: .today,
            timeLabel: formatter.string(from: now),
            durationMinutes: startRecording ? 1 : 0,
            status: startRecording ? .active : .blankNote,
            platform: platform,
            folderID: folderID ?? activeFolderForCreation(),
            isFavorite: false,
            participants: participants ?? [MockParticipantsAndFolders.you],
            previewSnippet: startRecording ? "Simulated local recording in progress..." : "Start writing your notes...",
            userNotes: "",
            enhancedNotes: nil,
            transcript: startRecording ? [
                TranscriptEntry(
                    id: UUID(),
                    speakerName: "Aarav Mehta",
                    speakerColorIndex: 0,
                    sourceChannel: .microphone,
                    isConfirmedSpeaker: true,
                    timestampSeconds: 4,
                    text: "Recording preview started locally on this Mac. Type freely while simulated live transcript updates appear here...",
                    isFinal: false
                )
            ] : []
        )
        meetings.insert(item, at: 0)
        openMeeting(newID)
        if startRecording {
            startSimulatedRecording(for: newID)
        }
        return newID
    }

    private func activeFolderForCreation() -> UUID? {
        if case .folder(let id) = sidebarDestination { return id }
        return MockParticipantsAndFolders.productFolderID
    }

    func updateMeetingTitle(_ id: UUID, title: String) {
        guard let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        meetings[idx].title = title
    }

    func updateMeetingNotes(_ id: UUID, newText: String, recordUndo: Bool = true) {
        guard let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        let oldText = meetings[idx].userNotes
        guard oldText != newText else { return }
        if recordUndo {
            var stack = noteUndoStack[id] ?? []
            stack.append(oldText)
            if stack.count > 40 { stack.removeFirst() }
            noteUndoStack[id] = stack
            noteRedoStack[id] = []
        }
        meetings[idx].userNotes = newText
        let firstLine = newText
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        if let firstLine {
            meetings[idx].previewSnippet = String(firstLine.prefix(120))
        }
    }

    func canUndoNotes(for id: UUID) -> Bool { !(noteUndoStack[id] ?? []).isEmpty }
    func canRedoNotes(for id: UUID) -> Bool { !(noteRedoStack[id] ?? []).isEmpty }

    func undoNotes(for id: UUID) {
        guard var stack = noteUndoStack[id], let previous = stack.popLast(),
              let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        noteUndoStack[id] = stack
        var redo = noteRedoStack[id] ?? []
        redo.append(meetings[idx].userNotes)
        noteRedoStack[id] = redo
        meetings[idx].userNotes = previous
    }

    func redoNotes(for id: UUID) {
        guard var redo = noteRedoStack[id], let next = redo.popLast(),
              let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        noteRedoStack[id] = redo
        var undo = noteUndoStack[id] ?? []
        undo.append(meetings[idx].userNotes)
        noteUndoStack[id] = undo
        meetings[idx].userNotes = next
    }

    func toggleFavorite(_ id: UUID) {
        guard let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        meetings[idx].isFavorite.toggle()
    }

    func moveMeeting(_ id: UUID, to folderID: UUID?) {
        guard let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        meetings[idx].folderID = folderID
        if let f = folder(for: folderID) {
            showToast("Moved to \(f.name)")
        } else {
            showToast("Removed from folder")
        }
    }

    func deleteMeeting(_ id: UUID) {
        meetings.removeAll { $0.id == id }
        recentlyOpenedIDs.removeAll { $0 == id }
        if selectedMeetingID == id { selectedMeetingID = nil }
        if activeRecordingMeetingID == id {
            activeRecordingMeetingID = nil
            recordingPhase = .idle
        }
        showToast("Meeting deleted from preview workspace")
    }

    func toggleActionItem(meetingID: UUID, actionID: UUID) {
        guard let mIdx = meetings.firstIndex(where: { $0.id == meetingID }),
              var enhanced = meetings[mIdx].enhancedNotes,
              let aIdx = enhanced.actionItems.firstIndex(where: { $0.id == actionID }) else { return }
        enhanced.actionItems[aIdx].isCompleted.toggle()
        meetings[mIdx].enhancedNotes = enhanced
    }

    // MARK: - Simulated Recording & AI Enhancement Lifecycle

    func startSimulatedRecording(for meetingID: UUID) {
        activeRecordingMeetingID = meetingID
        if let idx = meetings.firstIndex(where: { $0.id == meetingID }) {
            meetings[idx].status = .active
            if meetings[idx].transcript.isEmpty {
                meetings[idx].transcript = MockTranscripts.activeProductSync()
            }
        }
        recordingPhase = .recording
        elapsedRecordingSeconds = meetingID == MockMeetingsCatalog.activeMeetingID ? (18 * 60 + 24) : 0
        startSimulationTickerIfNeeded()
        showToast("Simulated local recording active (preview only)")
    }

    func pauseSimulatedRecording() {
        guard recordingPhase == .recording else { return }
        recordingPhase = .paused
        simulatedWaveformLevels = [0.18, 0.18, 0.18, 0.18, 0.18, 0.18, 0.18, 0.18]
    }

    func resumeSimulatedRecording() {
        guard recordingPhase == .paused else { return }
        recordingPhase = .recording
        startSimulationTickerIfNeeded()
    }

    func stopSimulatedRecording() {
        guard let id = activeRecordingMeetingID,
              let idx = meetings.firstIndex(where: { $0.id == id }) else {
            recordingPhase = .idle
            return
        }
        recordingPhase = .processing
        simulatedWaveformLevels = [0.18, 0.18, 0.18, 0.18, 0.18, 0.18, 0.18, 0.18]

        // Finalize any partial transcript lines
        for tIdx in meetings[idx].transcript.indices {
            meetings[idx].transcript[tIdx].isFinal = true
        }
        meetings[idx].durationMinutes = max(1, Int(ceil(elapsedRecordingSeconds / 60.0)))

        // Simulate a brief local enhancement pass before transitioning to Completed Meeting
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, let mIdx = self.meetings.firstIndex(where: { $0.id == id }) else { return }
            self.meetings[mIdx].status = .completed
            if self.meetings[mIdx].enhancedNotes == nil {
                self.meetings[mIdx].enhancedNotes = self.generateSimulatedEnhancedNotes(for: self.meetings[mIdx])
            }
            self.recordingPhase = .completed
            self.activeRecordingMeetingID = nil
            self.completedMeetingTab = .enhanced
            self.showToast("Notes enhanced locally (simulated)")
        }
    }

    func simulateEnhanceMeeting(_ id: UUID) {
        guard let idx = meetings.firstIndex(where: { $0.id == id }) else { return }
        meetings[idx].enhancedNotes = generateSimulatedEnhancedNotes(for: meetings[idx])
        meetings[idx].status = .completed
        completedMeetingTab = .enhanced
        showToast("Enhanced notes refreshed from your notes + transcript")
    }

    private func generateSimulatedEnhancedNotes(for meeting: MeetingItem) -> EnhancedNotesDocument {
        let userBullets = meeting.userNotes
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("-") || $0.hasPrefix("•") }
            .map { String($0.dropFirst()).trimmingCharacters(in: .whitespaces) }

        let firstCitation = meeting.transcript.first.map {
            TranscriptCitation(id: UUID(), meetingID: meeting.id, meetingTitle: meeting.title,
                               entryID: $0.id, timestampSeconds: $0.timestampSeconds,
                               speakerName: $0.speakerName, excerpt: $0.text)
        }

        let points: [EnhancedPoint] = userBullets.isEmpty
            ? [
                EnhancedPoint(id: UUID(), text: "Reviewed core priorities for \(meeting.title) with all participants aligned on next milestones.", rootedInUserNotes: false, citation: firstCitation),
                EnhancedPoint(id: UUID(), text: "Confirmed 100% local on-device workflow keeps recordings and notes private on this Mac.", rootedInUserNotes: false, citation: nil)
            ]
            : userBullets.enumerated().map { idx, bullet in
                EnhancedPoint(
                    id: UUID(),
                    text: "\(bullet) — expanded with context captured during the conversation.",
                    rootedInUserNotes: true,
                    citation: idx == 0 ? firstCitation : nil
                )
            }

        return EnhancedNotesDocument(
            generatedModelName: "\(selectedModel?.name ?? "Local Model") · Preview",
            overview: "Synthesized your rough meeting notes alongside \(meeting.transcript.count) locally transcribed dialogue segments for \(meeting.title). Your original notes remain preserved untouched under My Notes.",
            keyDiscussionPoints: points,
            decisions: [
                DecisionRecord(id: UUID(), summary: "Proceed with the prioritized scope discussed in \(meeting.title).", rationale: "Grounded in local notes and team alignment.", citation: firstCitation)
            ],
            actionItems: [
                ActionItemRecord(id: UUID(), text: "Review finalized notes and share key takeaways with participants", owner: "Aarav Mehta", dueHint: "Tomorrow", isCompleted: false, citation: nil),
                ActionItemRecord(id: UUID(), text: "Follow up on open technical items before next checkpoint", owner: meeting.participants.last(where: { !$0.isLocalUser })?.name ?? "Team", dueHint: "Friday", isCompleted: false, citation: nil)
            ],
            openQuestions: ["Are any additional fixtures or design specs required ahead of next week's review?"],
            nextSteps: ["Check off completed action items and link related notes into the project folder."]
        )
    }

    private func startSimulationTickerIfNeeded() {
        guard simulationTimer == nil else { return }
        // Calm 1-second cadence so idle/preview CPU stays tiny (no 60fps wasteful redraws!)
        simulationTimer = Timer.publish(every: 1.0, tolerance: 0.15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                guard self.recordingPhase == .recording else { return }
                self.elapsedRecordingSeconds += 1
                // Gentle deterministic organic waveform variation
                let phase = Int(self.elapsedRecordingSeconds)
                self.simulatedWaveformLevels = (0..<8).map { idx in
                    let wave = abs(sin(Double(phase + idx * 2) * 0.65)) * 0.65 + 0.22
                    return CGFloat(wave)
                }
                // Every 12 seconds, promote partial line & append a new realistic line on the active meeting
                if phase % 12 == 0,
                   let activeID = self.activeRecordingMeetingID,
                   let mIdx = self.meetings.firstIndex(where: { $0.id == activeID }),
                   self.meetings[mIdx].transcript.count < 16 {
                    if let lastIdx = self.meetings[mIdx].transcript.indices.last {
                        self.meetings[mIdx].transcript[lastIdx].isFinal = true
                    }
                    let nextLine = self.simulatedLiveAdditions[self.liveLinesPoolIndex % self.simulatedLiveAdditions.count]
                    self.liveLinesPoolIndex += 1
                    let ts = (self.meetings[mIdx].transcript.last?.timestampSeconds ?? 0) + 28
                    self.meetings[mIdx].transcript.append(TranscriptEntry(
                        id: UUID(),
                        speakerName: nextLine.speaker,
                        speakerColorIndex: nextLine.color,
                        sourceChannel: nextLine.channel,
                        isConfirmedSpeaker: true,
                        timestampSeconds: ts,
                        text: nextLine.text,
                        isFinal: false
                    ))
                }
            }
    }

    // MARK: - Transcript Actions

    func entries(for meetingID: UUID) -> [TranscriptEntry] {
        meetings.first(where: { $0.id == meetingID })?.transcript ?? []
    }

    func renameSpeaker(in meetingID: UUID, oldName: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let mIdx = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        for idx in meetings[mIdx].transcript.indices where meetings[mIdx].transcript[idx].speakerName == oldName {
            meetings[mIdx].transcript[idx].speakerName = trimmed
        }
        showToast("Renamed \"\(oldName)\" to \"\(trimmed)\"")
    }

    func toggleHighlight(in meetingID: UUID, entryID: UUID) {
        guard let mIdx = meetings.firstIndex(where: { $0.id == meetingID }),
              let tIdx = meetings[mIdx].transcript.firstIndex(where: { $0.id == entryID }) else { return }
        meetings[mIdx].transcript[tIdx].isHighlighted.toggle()
    }

    func loadSampleTranscriptPreset(into meetingID: UUID, presetLabel: String) {
        guard let preset = MockTranscripts.samplePresets.first(where: { $0.label == presetLabel }),
              let mIdx = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        meetings[mIdx].transcript = preset.entries()
        meetings[mIdx].sampleConversationLabel = presetLabel
        showToast("Loaded sample: \(presetLabel)")
    }

    // MARK: - Folder Management

    func createFolder(name: String, symbol: String = "folder", colorIndex: Int = 0) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let newFolder = FolderItem(id: UUID(), name: trimmed, symbol: symbol, colorIndex: colorIndex)
        folders.append(newFolder)
        showToast("Created folder \"\(trimmed)\"")
    }

    func renameFolder(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[idx].name = trimmed
    }

    func deleteFolder(_ id: UUID) {
        for idx in meetings.indices where meetings[idx].folderID == id {
            meetings[idx].folderID = nil
        }
        folders.removeAll { $0.id == id }
        if case .folder(let current) = sidebarDestination, current == id {
            sidebarDestination = .home
        }
        showToast("Folder removed (meetings preserved)")
    }

    // MARK: - Chat Actions (Prewritten Local Mock Responses)

    func messages(for meetingID: UUID?) -> [ChatMessage] {
        guard let meetingID else { return allMeetingsChat }
        return meetingChats[meetingID] ?? [
            ChatMessage(
                id: UUID(),
                isUser: false,
                text: "Ask about decisions, action items, or specific quotes from this meeting. Responses cite exact local timestamps.",
                timestamp: Date(),
                citations: []
            )
        ]
    }

    func sendChatMessage(_ text: String, meetingID: UUID?, scopeAllMeetings: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let userMsg = ChatMessage(id: UUID(), isUser: true, text: trimmed, timestamp: Date(), citations: [])
        let targetMeeting = meetingID.flatMap { id in meetings.first { $0.id == id } }
        let reply = MockModelsAndChat.simulatedReply(for: trimmed, meeting: targetMeeting, scopeAllMeetings: scopeAllMeetings)
        let aiMsg = ChatMessage(id: UUID(), isUser: false, text: reply.text, timestamp: Date(), citations: reply.citations)

        if scopeAllMeetings || meetingID == nil {
            allMeetingsChat.append(userMsg)
            allMeetingsChat.append(aiMsg)
        } else if let meetingID {
            var list = messages(for: meetingID)
            list.append(userMsg)
            list.append(aiMsg)
            meetingChats[meetingID] = list
        }
    }

    func clearChat(meetingID: UUID?, scopeAllMeetings: Bool) {
        if scopeAllMeetings || meetingID == nil {
            allMeetingsChat = [allMeetingsChat.first].compactMap { $0 }
        } else if let meetingID {
            meetingChats.removeValue(forKey: meetingID)
        }
    }

    // MARK: - Model Manager Simulation (Zero real downloads / disk writes)

    func selectModel(id: String) {
        guard let model = models.first(where: { $0.id == id }),
              case .installed = model.installState else { return }
        selectedModelID = id
        showToast("Active local model set to \(model.name)")
    }

    func simulateDownloadModel(id: String) {
        guard let idx = models.firstIndex(where: { $0.id == id }) else { return }
        models[idx].installState = .downloading(progress: 0.08)
        downloadTimers[id]?.cancel()
        downloadTimers[id] = Timer.publish(every: 0.25, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, let mIdx = self.models.firstIndex(where: { $0.id == id }) else { return }
                if case .downloading(let progress) = self.models[mIdx].installState {
                    let next = progress + 0.22
                    if next >= 1.0 {
                        self.models[mIdx].installState = .installed(
                            localPathDisplay: "~/Library/Application Support/MeetingEngine/Models/\(id)"
                        )
                        self.downloadTimers[id]?.cancel()
                        self.downloadTimers.removeValue(forKey: id)
                        self.showToast("Simulated download complete: \(self.models[mIdx].name)")
                    } else {
                        self.models[mIdx].installState = .downloading(progress: next)
                    }
                }
            }
    }

    func simulateImportModel(name: String, provider: String, sizeMB: Int) {
        let safeID = name.lowercased().replacingOccurrences(of: " ", with: "-") + "-local"
        let imported = AIModelOption(
            id: safeID,
            name: name,
            providerName: provider,
            tier: sizeMB < 400 ? .lightweight : (sizeMB < 1000 ? .balanced : .quality),
            supportStatus: .supported,
            sizeDescription: "\(sizeMB) MB (Imported locally)",
            sizeMB: sizeMB,
            memoryRequirement: sizeMB < 400 ? "~0.9 GB RAM" : "~1.8 GB RAM",
            supportedLanguages: ["English", "Hindi", "Hinglish"],
            compatibilityNote: "Verified local SHA-256 bundle (simulated)",
            isCompatibleWithCurrentMac: true,
            summary: "Imported offline from a local directory with zero internet access.",
            benchmarkPreview: "Ready for local benchmark run",
            installState: .installed(localPathDisplay: "~/Library/Application Support/MeetingEngine/Models/local/\(safeID)")
        )
        models.insert(imported, at: 0)
        selectedModelID = safeID
        showToast("Imported \"\(name)\" offline (simulated)")
    }

    func removeModel(id: String) {
        guard let idx = models.firstIndex(where: { $0.id == id }) else { return }
        models[idx].installState = .notInstalled
        if selectedModelID == id {
            if let fallback = models.first(where: { if case .installed = $0.installState { return true }; return false }) {
                selectedModelID = fallback.id
            } else {
                selectedModelID = ""
            }
        }
        showToast("Removed \(models[idx].name) from preview storage")
    }

    // MARK: - Search & Toast Helpers

    func recordSearchQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 6 {
            recentSearches = Array(recentSearches.prefix(6))
        }
    }

    func showDetectionBanner(_ scenario: DetectionBannerScenario) {
        activeDetectionBanner = MockModelsAndChat.suggestion(for: scenario)
    }

    func dismissDetectionBanner() {
        activeDetectionBanner = nil
    }

    func showToast(_ message: String) {
        toastMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }
}
