import XCTest
@testable import MeetingEngineUIPreview

@MainActor
final class UIPreviewModelTests: XCTestCase {
    func testCatalogHasOverThirtyRealisticMeetingsWithZeroLoremIpsum() {
        let store = WorkspaceStore()
        XCTAssertGreaterThanOrEqual(store.meetings.count, 30)
        XCTAssertEqual(store.folders.count, 6)

        // Verify every date group is represented
        let grouped = store.groupedMeetings(store.meetings)
        XCTAssertEqual(grouped.count, MeetingDateGroup.allCases.count)

        // Ensure zero Lorem Ipsum placeholder text anywhere
        for meeting in store.meetings {
            XCTAssertFalse(meeting.title.localizedCaseInsensitiveContains("lorem"))
            XCTAssertFalse(meeting.userNotes.localizedCaseInsensitiveContains("lorem"))
            XCTAssertFalse(meeting.previewSnippet.localizedCaseInsensitiveContains("lorem"))
        }

        // Verify Hindi Devanagari and Hinglish transcripts are present
        let allTranscriptText = store.meetings.flatMap(\.transcript).map(\.text).joined(separator: " ")
        XCTAssertTrue(allTranscriptText.contains("नमस्ते"), "Expected realistic Hindi Devanagari sample")
        XCTAssertTrue(allTranscriptText.contains("Kal shaam tak"), "Expected realistic Hinglish sample")
    }

    func testLocalNoteEditingUndoRedoAndSpeakerRename() {
        let store = WorkspaceStore()
        let id = store.createNewNote(startRecording: false, title: "Draft Architecture Review")
        store.updateMeetingNotes(id, newText: "- First bullet")
        store.updateMeetingNotes(id, newText: "- First bullet\n- Second bullet")
        XCTAssertTrue(store.canUndoNotes(for: id))

        store.undoNotes(for: id)
        XCTAssertEqual(store.meetings.first(where: { $0.id == id })?.userNotes, "- First bullet")
        XCTAssertTrue(store.canRedoNotes(for: id))

        store.redoNotes(for: id)
        XCTAssertEqual(store.meetings.first(where: { $0.id == id })?.userNotes, "- First bullet\n- Second bullet")

        // Rename speaker in Design Review transcript
        store.renameSpeaker(in: MockMeetingsCatalog.designReviewID, oldName: "Sarah Chen", newName: "Sarah C.")
        let updated = store.entries(for: MockMeetingsCatalog.designReviewID)
        XCTAssertTrue(updated.contains { $0.speakerName == "Sarah C." })
        XCTAssertFalse(updated.contains { $0.speakerName == "Sarah Chen" })
    }

    func testFolderCRUDModelSimulationChatCitationsAndDetectionBanners() {
        let store = WorkspaceStore()
        let initialFolders = store.folders.count
        store.createFolder(name: "Q2 Strategy")
        XCTAssertEqual(store.folders.count, initialFolders + 1)

        let created = store.folders.last!
        store.renameFolder(created.id, to: "Q2 Priorities")
        XCTAssertEqual(store.folder(for: created.id)?.name, "Q2 Priorities")
        store.deleteFolder(created.id)
        XCTAssertEqual(store.folders.count, initialFolders)

        // Model offline import simulation
        let initialModels = store.models.count
        store.simulateImportModel(name: "Custom Local Whisper", provider: "WhisperKit", sizeMB: 520)
        XCTAssertEqual(store.models.count, initialModels + 1)
        XCTAssertEqual(store.selectedModel?.name, "Custom Local Whisper")

        // Grounded chat response & citation jump
        store.sendChatMessage("What did Sarah say about the deadline?",
                              meetingID: MockMeetingsCatalog.designReviewID,
                              scopeAllMeetings: false)
        let messages = store.messages(for: MockMeetingsCatalog.designReviewID)
        let lastReply = messages.last
        XCTAssertFalse(lastReply?.citations.isEmpty ?? true)
        if let firstCitation = lastReply?.citations.first {
            store.jumpToCitation(firstCitation)
            XCTAssertEqual(store.selectedMeetingID, MockMeetingsCatalog.designReviewID)
            XCTAssertEqual(store.rightPanelMode, .transcript)
            XCTAssertEqual(store.highlightedTranscriptEntryID, MockTranscripts.designReviewDeadlineID)
        }

        // All 5 meeting detection banner scenarios render cleanly
        for scenario in DetectionBannerScenario.allCases {
            store.showDetectionBanner(scenario)
            XCTAssertEqual(store.activeDetectionBanner?.scenario, scenario)
        }
        store.dismissDetectionBanner()
        XCTAssertNil(store.activeDetectionBanner)
    }

    func testSimulatedRecordingLifecycleEnhancementAndInteractiveControls() {
        let store = WorkspaceStore()

        // Create active meeting & verify pause -> resume -> enhance
        let id = store.createNewNote(startRecording: true, title: "Interactive Control Verification")
        XCTAssertEqual(store.recordingPhase, .recording)
        XCTAssertEqual(store.activeRecordingMeetingID, id)

        store.updateMeetingNotes(id, newText: "- Confirm keyboard navigation\n- Verify dark mode contrast")
        store.pauseSimulatedRecording()
        XCTAssertEqual(store.recordingPhase, .paused)

        store.resumeSimulatedRecording()
        XCTAssertEqual(store.recordingPhase, .recording)

        // Manual enhancement preserves original notes untouched
        store.simulateEnhanceMeeting(id)
        let enhancedMeeting = store.meetings.first(where: { $0.id == id })
        XCTAssertEqual(enhancedMeeting?.status, .completed)
        XCTAssertEqual(enhancedMeeting?.userNotes, "- Confirm keyboard navigation\n- Verify dark mode contrast")
        XCTAssertNotNil(enhancedMeeting?.enhancedNotes)
        XCTAssertEqual(store.completedMeetingTab, .enhanced)

        // Toggle action item completion
        if let firstAction = enhancedMeeting?.enhancedNotes?.actionItems.first {
            let before = firstAction.isCompleted
            store.toggleActionItem(meetingID: id, actionID: firstAction.id)
            let after = store.meetings.first(where: { $0.id == id })?.enhancedNotes?.actionItems.first?.isCompleted
            XCTAssertEqual(after, !before)
        }

        // Toggle favorite, move folder, switch transcript sample presets, highlight passage
        let wasFav = store.meetings.first(where: { $0.id == id })?.isFavorite ?? false
        store.toggleFavorite(id)
        XCTAssertEqual(store.meetings.first(where: { $0.id == id })?.isFavorite, !wasFav)

        store.moveMeeting(id, to: MockParticipantsAndFolders.researchFolderID)
        XCTAssertEqual(store.meetings.first(where: { $0.id == id })?.folderID, MockParticipantsAndFolders.researchFolderID)

        if let hindiPreset = MockTranscripts.samplePresets.first(where: { $0.label.contains("Hindi") }) {
            store.loadSampleTranscriptPreset(into: id, presetLabel: hindiPreset.label)
            let loaded = store.entries(for: id)
            XCTAssertFalse(loaded.isEmpty)
            let firstEntry = loaded[0]
            store.toggleHighlight(in: id, entryID: firstEntry.id)
            XCTAssertEqual(store.entries(for: id).first?.isHighlighted, !firstEntry.isHighlighted)
        }

        // Right panel opens automatically for live meeting; verify collapse -> transcript -> chat -> collapse
        XCTAssertEqual(store.rightPanelMode, .transcript)
        store.toggleRightPanel(.transcript)
        XCTAssertEqual(store.rightPanelMode, .none)
        store.toggleRightPanel(.transcript)
        XCTAssertEqual(store.rightPanelMode, .transcript)
        store.toggleRightPanel(.chat)
        XCTAssertEqual(store.rightPanelMode, .chat)
        store.toggleRightPanel(.chat)
        XCTAssertEqual(store.rightPanelMode, .none)

        store.settings.appearance = .dark
        XCTAssertEqual(store.preferredColorScheme, .dark)
        store.settings.appearance = .light
        XCTAssertEqual(store.preferredColorScheme, .light)
        store.settings.appearance = .system
        XCTAssertNil(store.preferredColorScheme)

        // Cross-meeting AI chat and clear
        store.sendChatMessage("Summarize my meetings this week.", meetingID: nil, scopeAllMeetings: true)
        XCTAssertGreaterThanOrEqual(store.allMeetingsChat.count, 3)
        store.clearChat(meetingID: nil, scopeAllMeetings: true)
        XCTAssertEqual(store.allMeetingsChat.count, 1)

        // Search history recording & model removal fallback
        store.recordSearchQuery("Whisper")
        XCTAssertEqual(store.recentSearches.first, "Whisper")

        let currentSelected = store.selectedModelID
        store.removeModel(id: currentSelected)
        XCTAssertNotEqual(store.selectedModelID, currentSelected)
        XCTAssertFalse(store.selectedModelID.isEmpty)

        // Delete meeting cleans up selection cleanly
        store.deleteMeeting(id)
        XCTAssertNil(store.meetings.first(where: { $0.id == id }))
    }
}
