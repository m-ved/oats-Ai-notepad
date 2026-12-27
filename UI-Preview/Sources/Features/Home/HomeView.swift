import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var quickFilter = ""

    private var formattedToday: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter.string(from: Date())
    }

    private var filteredRecentMeetings: [MeetingItem] {
        let base = store.recentNonUpcomingMeetings().filter { item in
            // Avoid duplicating the live active session row when the prominent top banner is showing it.
            if let active = store.activeRecordingMeeting,
               (store.recordingPhase == .recording || store.recordingPhase == .paused),
               item.id == active.id,
               quickFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
            return true
        }
        let trimmed = quickFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.previewSnippet.localizedCaseInsensitiveContains(trimmed)
                || $0.participants.contains { $0.name.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MESpacing.xxl) {
                homeHeader

                if let active = store.activeRecordingMeeting, store.recordingPhase == .recording || store.recordingPhase == .paused {
                    activeSessionStrip(active)
                }

                upcomingStrip

                recentMeetingsSection
            }
            .frame(maxWidth: MELayout.homeReadableMaxWidth, alignment: .leading)
            .padding(.horizontal, MESpacing.xxl)
            .padding(.vertical, MESpacing.xl)
            .frame(maxWidth: .infinity)
        }
        .background(MEColors.canvas)
    }

    private var homeHeader: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(formattedToday)
                        .font(METypography.metadataMedium)
                        .foregroundStyle(MEColors.textTertiary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                    Text("Your meetings")
                        .font(METypography.meetingTitle)
                        .foregroundStyle(MEColors.textPrimary)
                }
                Spacer()
                HStack(spacing: MESpacing.xs) {
                    MESecondaryButton(title: "Blank note", systemImage: "doc.badge.plus") {
                        store.createNewNote(startRecording: false)
                    }
                    MEPrimaryButton(title: "Start new meeting", systemImage: "record.circle") {
                        store.createNewNote(startRecording: true, title: "New Meeting Notes", platform: .googleMeet)
                    }
                }
            }

            HStack(spacing: MESpacing.sm) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(MEColors.accent)
                        .frame(width: 6, height: 6)
                    Text("100% offline · Notes & audio stay on this Mac")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textTertiary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 11))
                        .foregroundStyle(MEColors.textTertiary)
                    TextField("Filter meetings…", text: $quickFilter)
                        .textFieldStyle(.plain)
                        .font(METypography.rowPreview)
                        .frame(width: 156)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(MEColors.subtleSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }

    private func activeSessionStrip(_ meeting: MeetingItem) -> some View {
        Button {
            store.openMeeting(meeting.id)
        } label: {
            HStack(spacing: MESpacing.sm) {
                Circle()
                    .fill(store.recordingPhase == .paused ? MEColors.warning : MEColors.recording)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(meeting.title)
                            .font(METypography.subheading)
                            .foregroundStyle(MEColors.textPrimary)
                        METagPill(
                            text: store.recordingPhase == .paused ? "Paused" : "Listening locally",
                            tint: store.recordingPhase == .paused ? MEColors.warning : MEColors.recording,
                            background: store.recordingPhase == .paused ? MEColors.warningSoft : MEColors.recordingSoft
                        )
                    }
                    Text("\(meeting.platform.rawValue) · \(meeting.participants.map(\.name).joined(separator: ", "))")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                MECompactWaveform(levels: store.simulatedWaveformLevels,
                                  isActive: store.recordingPhase == .recording,
                                  color: MEColors.recording)
                Text(store.formattedElapsedRecording)
                    .font(METypography.monoTimer)
                    .foregroundStyle(MEColors.textPrimary)
                    .monospacedDigit()
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MEColors.textTertiary)
            }
            .padding(.horizontal, MESpacing.md)
            .padding(.vertical, MESpacing.sm)
            .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: MERadius.md, style: .continuous)
                    .strokeBorder(MEColors.borderStrong, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var upcomingStrip: some View {
        let upcoming = store.upcomingMeetings()
        return Group {
            if !upcoming.isEmpty {
                VStack(alignment: .leading, spacing: MESpacing.xs) {
                    HStack {
                        Text("Coming up today")
                            .font(METypography.sidebarSection)
                            .foregroundStyle(MEColors.textTertiary)
                            .textCase(.uppercase)
                            .tracking(0.6)
                        Spacer()
                        Button("Open Calendar") {
                            store.navigateToDestination(.calendar)
                        }
                        .buttonStyle(.plain)
                        .font(METypography.metadataMedium)
                        .foregroundStyle(MEColors.accent)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(upcoming.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: MESpacing.sm) {
                                Text(item.timeLabel)
                                    .font(METypography.monoTimestamp)
                                    .foregroundStyle(MEColors.textSecondary)
                                    .frame(width: 66, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(METypography.rowTitle)
                                        .foregroundStyle(MEColors.textPrimary)
                                    Text("\(item.platform.rawValue) · \(item.participants.map(\.name).joined(separator: ", "))")
                                        .font(METypography.metadata)
                                        .foregroundStyle(MEColors.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                MESecondaryButton(title: "Prepare notes", systemImage: "square.and.pencil") {
                                    store.openMeeting(item.id)
                                }
                            }
                            .padding(.horizontal, MESpacing.md)
                            .padding(.vertical, 10)
                            if idx < upcoming.count - 1 {
                                Divider().overlay(MEColors.borderSubtle).padding(.leading, MESpacing.md)
                            }
                        }
                    }
                    .background(MEColors.elevated.opacity(0.75), in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: MERadius.md, style: .continuous)
                            .strokeBorder(MEColors.borderSubtle, lineWidth: 1)
                    )
                }
            }
        }
    }

    private var recentMeetingsSection: some View {
        let grouped = store.groupedMeetings(filteredRecentMeetings)
        return Group {
            if grouped.isEmpty {
                MEEmptyStateView(
                    symbol: "doc.text.magnifyingglass",
                    title: quickFilter.isEmpty ? "No meetings yet" : "No matching meetings",
                    subtitle: quickFilter.isEmpty
                        ? "Start a new meeting or open a blank note. Everything stays local and private on your Mac."
                        : "Try clearing your filter or press ⌘K to search full transcripts.",
                    actionTitle: quickFilter.isEmpty ? "Start new meeting" : "Clear filter"
                ) {
                    if quickFilter.isEmpty {
                        store.createNewNote(startRecording: true)
                    } else {
                        quickFilter = ""
                    }
                }
                .frame(minHeight: 260)
            } else {
                VStack(alignment: .leading, spacing: MESpacing.xl) {
                    ForEach(grouped, id: \.group.id) { section in
                        VStack(alignment: .leading, spacing: MESpacing.xs) {
                            Text(section.group.rawValue)
                                .font(METypography.sidebarSection)
                                .foregroundStyle(MEColors.textTertiary)
                                .textCase(.uppercase)
                                .tracking(0.6)
                                .padding(.horizontal, MESpacing.xs)

                            VStack(spacing: 0) {
                                ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, meeting in
                                    EditorialMeetingRow(meeting: meeting, showBottomSeparator: idx < section.items.count - 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Clean, Apple-Notes / Granola inspired editorial list row — avoids noisy card clutter.
struct EditorialMeetingRow: View {
    @EnvironmentObject private var store: WorkspaceStore
    let meeting: MeetingItem
    var hideFolderPill: Bool = false
    var showBottomSeparator: Bool = true
    @State private var hovered = false

    var body: some View {
        Button {
            store.openMeeting(meeting.id)
        } label: {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: MESpacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            if meeting.status == .active {
                                Circle()
                                    .fill(MEColors.recording)
                                    .frame(width: 7, height: 7)
                            }
                            Text(meeting.title)
                                .font(METypography.rowTitle)
                                .foregroundStyle(MEColors.textPrimary)
                                .lineLimit(1)
                            if meeting.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(MEColors.warning)
                            }
                            if !hideFolderPill, let folder = store.folder(for: meeting.folderID) {
                                METagPill(
                                    text: folder.name,
                                    tint: MEColors.speakerColor(index: folder.colorIndex),
                                    background: MEColors.speakerColor(index: folder.colorIndex).opacity(0.11)
                                )
                            }
                        }

                        Text(meeting.previewSnippet)
                            .font(METypography.rowPreview)
                            .foregroundStyle(MEColors.textSecondary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Text(meeting.timeLabel)
                            Text("·")
                            Text(meeting.formattedDuration)
                            if meeting.participants.count > 1 {
                                Text("·")
                                Text(meeting.participants.map(\.name).prefix(3).joined(separator: ", ")
                                     + (meeting.participants.count > 3 ? " +\(meeting.participants.count - 3)" : ""))
                                    .lineLimit(1)
                            }
                        }
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textTertiary)
                    }

                    Spacer(minLength: MESpacing.sm)

                    HStack(spacing: -4) {
                        ForEach(meeting.participants.prefix(3)) { person in
                            MEAvatarChip(initials: person.initials, colorIndex: person.colorIndex, size: 23)
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, MESpacing.sm)
                .padding(.vertical, 12)
                .background(
                    hovered ? MEColors.subtleSurface.opacity(0.8) : Color.clear,
                    in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous)
                )

                if showBottomSeparator {
                    Rectangle()
                        .fill(MEColors.borderSubtle)
                        .frame(height: 1)
                        .padding(.horizontal, MESpacing.sm)
                        .opacity(hovered ? 0 : 0.75)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Open meeting") { store.openMeeting(meeting.id) }
            Button(meeting.isFavorite ? "Remove from Favorites" : "Favorite") {
                store.toggleFavorite(meeting.id)
            }
            Menu("Move to folder") {
                Button("No folder") { store.moveMeeting(meeting.id, to: nil) }
                Divider()
                ForEach(store.folders) { f in
                    Button(f.name) { store.moveMeeting(meeting.id, to: f.id) }
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                store.deleteMeeting(meeting.id)
            }
        }
    }
}
