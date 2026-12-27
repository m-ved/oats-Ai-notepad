import SwiftUI

/// Screen 13 — Native macOS Menu Bar Dropdown for the isolated UI Preview.
/// Clearly identified as "Oats AI-Notepad UI Preview" so it never conflicts with the production app.
struct MenuBarPreviewView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let onOpenMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            HStack(spacing: MESpacing.xs) {
                MEBrandMark(size: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Oats AI-Notepad UI Preview")
                        .font(METypography.controlLabel)
                        .foregroundStyle(MEColors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("\(store.recordingPhase.rawValue) · \(store.selectedModel?.shortDisplayName ?? "Offline")")
                        .font(METypography.micro)
                        .foregroundStyle(MEColors.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            if let active = store.activeRecordingMeeting, store.recordingPhase == .recording || store.recordingPhase == .paused {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Circle()
                            .fill(store.recordingPhase == .paused ? MEColors.warning : MEColors.recording)
                            .frame(width: 7, height: 7)
                        Text(active.title)
                            .font(METypography.metadataMedium)
                            .foregroundStyle(MEColors.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text(store.formattedElapsedRecording)
                            .font(METypography.monoTimestamp)
                            .foregroundStyle(MEColors.textSecondary)
                    }
                    HStack(spacing: MESpacing.xs) {
                        if store.recordingPhase == .recording {
                            MESecondaryButton(title: "Pause", systemImage: "pause.fill") {
                                store.pauseSimulatedRecording()
                            }
                        } else {
                            MEPrimaryButton(title: "Resume", systemImage: "play.fill") {
                                store.resumeSimulatedRecording()
                            }
                        }
                        MESecondaryButton(title: "Stop", systemImage: "stop.fill", tint: MEColors.recording) {
                            store.stopSimulatedRecording()
                        }
                    }
                }
                .padding(10)
                .background(MEColors.subtleSurface, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
            }

            Divider().overlay(MEColors.borderSubtle)

            Button {
                onOpenMainWindow()
                store.createNewNote(startRecording: true, title: "Quick Meeting Note")
            } label: {
                Label("Start new meeting (simulated)", systemImage: "record.circle")
            }
            .buttonStyle(.plain)

            Button {
                onOpenMainWindow()
                store.createNewNote(startRecording: false)
            } label: {
                Label("New blank note", systemImage: "square.and.pencil")
            }
            .buttonStyle(.plain)

            Divider().overlay(MEColors.borderSubtle)

            Text("RECENT MEETINGS")
                .font(METypography.sidebarSection)
                .foregroundStyle(MEColors.textTertiary)
                .tracking(0.5)

            ForEach(store.recentNonUpcomingMeetings().prefix(4)) { item in
                Button {
                    onOpenMainWindow()
                    store.openMeeting(item.id)
                } label: {
                    HStack {
                        Text(item.title)
                            .font(METypography.sidebarItem)
                            .foregroundStyle(MEColors.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text(item.timeLabel)
                            .font(METypography.micro)
                            .foregroundStyle(MEColors.textTertiary)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(MEColors.borderSubtle)

            HStack {
                Button("Open Preview") { onOpenMainWindow() }
                    .buttonStyle(.plain)
                    .font(METypography.controlLabel)
                    .foregroundStyle(MEColors.accent)
                Spacer()
                Button("Settings") {
                    onOpenMainWindow()
                    store.isSettingsPresented = true
                }
                .buttonStyle(.plain)
                .font(METypography.controlLabel)
                .foregroundStyle(MEColors.textSecondary)
                Spacer()
                Button("Quit Preview") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(METypography.controlLabel)
                .foregroundStyle(MEColors.textSecondary)
            }
        }
        .padding(MESpacing.md)
        .frame(width: 290)
        .background(MEColors.elevated)
    }
}
