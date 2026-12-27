import SwiftUI

/// Screen 02 — Active Meeting Workspace (the centerpiece writing & capture experience).
/// Designed to feel like a calm native notebook while simulated local audio capture runs quietly.
struct ActiveMeetingView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let meeting: MeetingItem
    @State private var showParticipantsPopover = false
    @State private var showAudioSourcePopover = false

    private var isRecordingThisMeeting: Bool {
        store.activeRecordingMeetingID == meeting.id
            && (store.recordingPhase == .recording || store.recordingPhase == .paused || store.recordingPhase == .processing)
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { meeting.title },
            set: { store.updateMeetingTitle(meeting.id, title: $0) }
        )
    }

    private var notesBinding: Binding<String> {
        Binding(
            get: { meeting.userNotes },
            set: { store.updateMeetingNotes(meeting.id, newText: $0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            topNavigationBar
            Divider().overlay(MEColors.borderSubtle)

            ScrollView {
                VStack(alignment: .leading, spacing: MESpacing.lg) {
                    titleAndMetadata
                    Divider().overlay(MEColors.borderSubtle)
                    RichNoteEditorView(meetingID: meeting.id, text: notesBinding)
                }
                .frame(maxWidth: MELayout.editorReadableMaxWidth, alignment: .leading)
                .padding(.horizontal, MESpacing.xxl)
                .padding(.top, MESpacing.xl)
                .padding(.bottom, 100)
                .frame(maxWidth: .infinity)
            }

            if !store.isFloatingPillVisible {
                compactRecordingControlBar
            }
        }
        .background(MEColors.canvas)
    }

    private var topNavigationBar: some View {
        HStack(spacing: MESpacing.sm) {
            Button {
                store.selectedMeetingID = nil
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Back")
                        .font(METypography.controlLabel)
                }
                .foregroundStyle(MEColors.textSecondary)
            }
            .buttonStyle(.plain)

            if let folder = store.folder(for: meeting.folderID) {
                Text("/")
                    .foregroundStyle(MEColors.textTertiary)
                Text(folder.name)
                    .font(METypography.metadataMedium)
                    .foregroundStyle(MEColors.textSecondary)
            }

            Spacer()

            HStack(spacing: MESpacing.xs) {
                MEIconButton(
                    systemImage: meeting.isFavorite ? "star.fill" : "star",
                    helpText: meeting.isFavorite ? "Remove Favorite" : "Favorite meeting",
                    tint: meeting.isFavorite ? MEColors.warning : nil
                ) {
                    store.toggleFavorite(meeting.id)
                }

                MEIconButton(
                    systemImage: "text.bubble",
                    helpText: "Toggle Live Transcript",
                    isActive: store.rightPanelMode == .transcript
                ) {
                    store.toggleRightPanel(.transcript)
                }

                MEIconButton(
                    systemImage: "bubble.left.and.text.bubble.right",
                    helpText: "Ask about this meeting",
                    isActive: store.rightPanelMode == .chat
                ) {
                    store.toggleRightPanel(.chat)
                }
            }
        }
        .padding(.horizontal, MESpacing.lg)
        .padding(.vertical, 10)
    }

    private var titleAndMetadata: some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            TextField("Meeting title", text: titleBinding)
                .textFieldStyle(.plain)
                .font(METypography.meetingTitle)
                .foregroundStyle(MEColors.textPrimary)

            HStack(spacing: MESpacing.sm) {
                METagPill(text: "\(meeting.dateGroup.rawValue) · \(meeting.timeLabel)", systemImage: "calendar")

                let currentFolder = store.folder(for: meeting.folderID)
                Menu {
                    Button("No folder") { store.moveMeeting(meeting.id, to: nil) }
                    Divider()
                    ForEach(store.folders) { folder in
                        Button(folder.name) { store.moveMeeting(meeting.id, to: folder.id) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: currentFolder?.symbol ?? "folder")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(currentFolder?.name ?? "Add folder")
                            .font(METypography.micro)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .opacity(0.7)
                    }
                    .foregroundStyle(currentFolder.map { MEColors.speakerColor(index: $0.colorIndex) } ?? MEColors.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(currentFolder.map { MEColors.speakerColor(index: $0.colorIndex).opacity(0.11) } ?? MEColors.subtleSurface, in: Capsule())

                Button {
                    showParticipantsPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        HStack(spacing: -5) {
                            ForEach(meeting.participants.prefix(3)) { person in
                                MEAvatarChip(initials: person.initials, colorIndex: person.colorIndex, size: 19)
                            }
                        }
                        Text(meeting.participants.count == 1
                             ? "Just you"
                             : "\(meeting.participants.count) participants")
                            .font(METypography.micro)
                            .foregroundStyle(MEColors.textSecondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(MEColors.subtleSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showParticipantsPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: MESpacing.xs) {
                        Text("Participants")
                            .font(METypography.subheading)
                            .foregroundStyle(MEColors.textPrimary)
                        ForEach(meeting.participants) { person in
                            HStack(spacing: MESpacing.xs) {
                                MEAvatarChip(initials: person.initials, colorIndex: person.colorIndex, size: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(person.name + (person.isLocalUser ? " (You)" : ""))
                                        .font(METypography.controlLabel)
                                        .foregroundStyle(MEColors.textPrimary)
                                    Text(person.role)
                                        .font(METypography.micro)
                                        .foregroundStyle(MEColors.textTertiary)
                                }
                            }
                        }
                    }
                    .padding(MESpacing.md)
                    .frame(width: 260)
                    .background(MEColors.elevated)
                }

                METagPill(text: meeting.platform.rawValue, systemImage: meeting.platform.symbol)
            }
        }
    }

    private var compactRecordingControlBar: some View {
        HStack {
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                recordingControlPillContent(compact: false)
                recordingControlPillContent(compact: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, MESpacing.md)
        .padding(.horizontal, MESpacing.lg)
    }

    private func recordingControlPillContent(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : MESpacing.sm) {
            if isRecordingThisMeeting {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.recordingPhase == .paused ? MEColors.warning : MEColors.recording)
                        .frame(width: 8, height: 8)
                    if !compact {
                        Text(store.recordingPhase == .processing
                             ? "Enhancing locally…"
                             : (store.recordingPhase == .paused ? "Paused" : "Recording"))
                            .font(METypography.metadataMedium)
                            .foregroundStyle(MEColors.textPrimary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Text(store.formattedElapsedRecording)
                        .font(METypography.monoTimer)
                        .foregroundStyle(compact ? MEColors.textPrimary : MEColors.textSecondary)
                        .monospacedDigit()
                        .fixedSize()
                }

                MECompactWaveform(
                    levels: compact ? Array(store.simulatedWaveformLevels.prefix(5)) : store.simulatedWaveformLevels,
                    isActive: store.recordingPhase == .recording,
                    color: MEColors.accent,
                    maxHeight: 15
                )

                Divider().frame(height: 16).overlay(MEColors.borderSubtle)

                Button {
                    showAudioSourcePopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.system(size: 11.5))
                        Text(shortSourceLabel)
                            .font(METypography.micro)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                    }
                    .fixedSize()
                    .foregroundStyle(MEColors.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(MEColors.subtleSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAudioSourcePopover, arrowEdge: .top) {
                    audioSourcePopoverContent
                }

                if store.recordingPhase == .recording {
                    MESecondaryButton(title: "Pause", systemImage: "pause.fill") {
                        store.pauseSimulatedRecording()
                    }
                } else if store.recordingPhase == .paused {
                    MEPrimaryButton(title: "Resume", systemImage: "play.fill") {
                        store.resumeSimulatedRecording()
                    }
                }

                Button {
                    store.stopSimulatedRecording()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10.5))
                        Text(compact ? "Stop" : "Stop & enhance")
                            .font(METypography.controlLabel)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(MEColors.recording, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.recordingPhase == .processing)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 12))
                        .foregroundStyle(MEColors.accent)
                    Text(compact ? "Ready locally" : "Ready for local capture (simulated)")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                MEPrimaryButton(title: "Start recording", systemImage: "record.circle") {
                    store.startSimulatedRecording(for: meeting.id)
                }
                if !meeting.userNotes.isEmpty {
                    MESecondaryButton(title: "Enhance note", systemImage: "text.badge.checkmark") {
                        store.simulateEnhanceMeeting(meeting.id)
                    }
                }
            }
        }
        .padding(.horizontal, compact ? 12 : MESpacing.md)
        .padding(.vertical, 9)
        .background(MEColors.elevated, in: Capsule())
        .overlay(Capsule().strokeBorder(MEColors.borderStrong, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.06), radius: 12, y: 4)
    }

    private var shortSourceLabel: String {
        store.selectedMicrophoneName.replacingOccurrences(of: " (Simulated)", with: "")
    }

    private var audioSourcePopoverContent: some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            Text("Audio sources (simulated)")
                .font(METypography.subheading)
                .foregroundStyle(MEColors.textPrimary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Microphone")
                    .font(METypography.micro)
                    .foregroundStyle(MEColors.textTertiary)
                Picker("Microphone", selection: $store.selectedMicrophoneName) {
                    ForEach(store.availableMicrophones, id: \.self) { mic in
                        Text(mic).tag(mic)
                    }
                }
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Application audio")
                    .font(METypography.micro)
                    .foregroundStyle(MEColors.textTertiary)
                Picker("Application", selection: $store.selectedApplicationName) {
                    ForEach(store.availableApplications, id: \.self) { app in
                        Text(app).tag(app)
                    }
                }
                .labelsHidden()
            }

            Text("Preview controls are simulated — no hardware audio devices are opened.")
                .font(METypography.micro)
                .foregroundStyle(MEColors.textTertiary)
        }
        .padding(MESpacing.md)
        .frame(width: 290)
        .background(MEColors.elevated)
    }
}
