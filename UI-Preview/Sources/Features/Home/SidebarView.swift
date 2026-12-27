import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var foldersExpanded = true
    @State private var recentsExpanded = true
    @State private var showingNewFolderSheet = false
    @State private var renamingFolder: FolderItem?
    @State private var deletingFolder: FolderItem?
    @State private var folderNameDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            searchTrigger
                .padding(.horizontal, MESpacing.sm)
                .padding(.bottom, MESpacing.sm)

            ScrollView {
                VStack(alignment: .leading, spacing: MESpacing.md) {
                    primaryNavigation
                    foldersSection
                    recentSection
                }
                .padding(.horizontal, MESpacing.xs)
                .padding(.bottom, MESpacing.lg)
            }

            Divider().overlay(MEColors.borderSubtle)
            footer
        }
        .background(MEColors.sidebar)
        .sheet(isPresented: $showingNewFolderSheet) {
            FolderNameSheet(
                title: "New folder",
                actionLabel: "Create folder",
                name: $folderNameDraft
            ) {
                store.createFolder(name: folderNameDraft, colorIndex: store.folders.count % 6)
                folderNameDraft = ""
            }
        }
        .sheet(item: $renamingFolder) { folder in
            FolderNameSheet(
                title: "Rename folder",
                actionLabel: "Save name",
                name: $folderNameDraft
            ) {
                store.renameFolder(folder.id, to: folderNameDraft)
                renamingFolder = nil
            }
        }
        .confirmationDialog(
            "Delete \"\(deletingFolder?.name ?? "folder")\"?",
            isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete folder", role: .destructive) {
                if let f = deletingFolder { store.deleteFolder(f.id) }
                deletingFolder = nil
            }
            Button("Cancel", role: .cancel) { deletingFolder = nil }
        } message: {
            Text("Meetings inside this folder will stay available in All Meetings.")
        }
    }

    private var header: some View {
        HStack(spacing: MESpacing.xs) {
            MEBrandMark(size: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text("Oats AI-Notepad")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MEColors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text("UI Preview")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MEColors.textTertiary)
            }
            Spacer()
            MEIconButton(systemImage: "square.and.pencil", helpText: "New note (⌘N)") {
                store.createNewNote(startRecording: false)
            }
        }
        .padding(.horizontal, MESpacing.sm)
        .padding(.top, MESpacing.sm)
        .padding(.bottom, MESpacing.sm)
    }

    private var searchTrigger: some View {
        Button {
            store.isCommandPalettePresented = true
        } label: {
            HStack(spacing: MESpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MEColors.textTertiary)
                Text("Search or jump…")
                    .font(METypography.rowPreview)
                    .foregroundStyle(MEColors.textTertiary)
                Spacer()
                MEShortcutBadge(keys: "⌘K")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(MEColors.elevated.opacity(0.75), in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous)
                    .strokeBorder(MEColors.borderSubtle, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open command palette and search")
    }

    private var primaryNavigation: some View {
        VStack(spacing: 2) {
            SidebarNavRow(title: "Home", symbol: "house", isSelected: isSelected(.home)) {
                store.navigateToDestination(.home)
            }
            SidebarNavRow(title: "All meetings", symbol: "doc.text", count: store.meetings.count, isSelected: isSelected(.allMeetings)) {
                store.navigateToDestination(.allMeetings)
            }
            SidebarNavRow(title: "Favorites", symbol: "star", count: store.meetings.filter(\.isFavorite).count, isSelected: isSelected(.favorites)) {
                store.navigateToDestination(.favorites)
            }
            SidebarNavRow(title: "Calendar", symbol: "calendar", isSelected: isSelected(.calendar)) {
                store.navigateToDestination(.calendar)
            }
            SidebarNavRow(title: "Ask all meetings", symbol: "bubble.left.and.text.bubble.right", isSelected: isSelected(.askAllMeetings)) {
                store.navigateToDestination(.askAllMeetings)
            }
        }
    }

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Button {
                    foldersExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: foldersExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("FOLDERS")
                            .font(METypography.sidebarSection)
                            .tracking(0.5)
                    }
                    .foregroundStyle(MEColors.textTertiary)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    folderNameDraft = ""
                    showingNewFolderSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MEColors.textTertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("New folder")
                .accessibilityLabel("Create new folder")
            }
            .padding(.horizontal, MESpacing.xs)
            .padding(.bottom, 2)

            if foldersExpanded {
                ForEach(store.folders) { folder in
                    let count = store.meetings.filter { $0.folderID == folder.id }.count
                    SidebarNavRow(
                        title: folder.name,
                        symbol: folder.symbol,
                        iconTint: MEColors.speakerColor(index: folder.colorIndex),
                        count: count,
                        isSelected: isSelected(.folder(folder.id))
                    ) {
                        store.navigateToDestination(.folder(folder.id))
                    }
                    .contextMenu {
                        Button("New note in \(folder.name)") {
                            store.createNewNote(startRecording: false, folderID: folder.id)
                        }
                        Divider()
                        Button("Rename folder…") {
                            folderNameDraft = folder.name
                            renamingFolder = folder
                        }
                        Button("Delete folder…", role: .destructive) {
                            deletingFolder = folder
                        }
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                recentsExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: recentsExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("RECENTLY OPENED")
                        .font(METypography.sidebarSection)
                        .tracking(0.5)
                }
                .foregroundStyle(MEColors.textTertiary)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, MESpacing.xs)
            .padding(.bottom, 2)

            if recentsExpanded {
                let recents = store.recentlyOpenedIDs.compactMap { id in store.meetings.first { $0.id == id } }
                ForEach(recents) { item in
                    SidebarRecentRow(
                        meeting: item,
                        isSelected: store.selectedMeetingID == item.id
                    ) {
                        store.openMeeting(item.id)
                    }
                    .contextMenu {
                        Button(item.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                            store.toggleFavorite(item.id)
                        }
                        Button("Open in new tab state") {
                            store.openMeeting(item.id, preferredTab: .transcript)
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: MESpacing.xs) {
            HStack(spacing: MESpacing.xs) {
                Button {
                    store.selectedSettingsCategory = .models
                    store.isSettingsPresented = true
                } label: {
                    MELocalStatusBadge(modelName: store.selectedModel?.shortDisplayName ?? "No model", compact: false)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                Button {
                    store.selectedSettingsCategory = .general
                    store.isSettingsPresented = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12.5))
                        Text("Settings")
                            .font(METypography.sidebarItem)
                    }
                    .foregroundStyle(MEColors.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .help("Preferences (⌘,)")

                Spacer()

                MEIconButton(systemImage: "sparkles.rectangle.stack", helpText: "Preview Onboarding") {
                    store.isOnboardingPresented = true
                }
                MEIconButton(systemImage: "pill", helpText: "Toggle Floating Controls Pill", isActive: store.isFloatingPillVisible) {
                    store.isFloatingPillVisible.toggle()
                }
            }
        }
        .padding(.horizontal, MESpacing.sm)
        .padding(.vertical, MESpacing.xs)
    }

    private func isSelected(_ dest: SidebarDestination) -> Bool {
        store.selectedMeetingID == nil && store.sidebarDestination == dest
    }
}

private struct SidebarNavRow: View {
    let title: String
    let symbol: String
    var iconTint: Color? = nil
    var count: Int? = nil
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(iconTint ?? (isSelected ? MEColors.accent : MEColors.textSecondary))
                    .frame(width: 18)
                Text(title)
                    .font(isSelected ? METypography.sidebarItemSelected : METypography.sidebarItem)
                    .foregroundStyle(isSelected ? MEColors.textPrimary : MEColors.textSecondary)
                    .lineLimit(1)
                Spacer()
                if let count, count > 0 {
                    Text("\(count)")
                        .font(METypography.micro)
                        .foregroundStyle(MEColors.textTertiary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                isSelected ? MEColors.selected : (hovered ? MEColors.hover : Color.clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct SidebarRecentRow: View {
    let meeting: MeetingItem
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if meeting.status == .active {
                    Circle()
                        .fill(MEColors.recording)
                        .frame(width: 6, height: 6)
                        .padding(.leading, 4)
                } else {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 11.5))
                        .foregroundStyle(MEColors.textTertiary)
                        .frame(width: 14)
                }
                Text(meeting.title)
                    .font(METypography.sidebarItem)
                    .foregroundStyle(isSelected ? MEColors.textPrimary : MEColors.textSecondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                isSelected ? MEColors.selected : (hovered ? MEColors.hover : Color.clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct FolderNameSheet: View {
    let title: String
    let actionLabel: String
    @Binding var name: String
    let onCommit: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            Text(title)
                .font(METypography.sectionHeading)
                .foregroundStyle(MEColors.textPrimary)
            TextField("Folder name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        onCommit()
                        dismiss()
                    }
                }
            HStack {
                Spacer()
                MESecondaryButton(title: "Cancel") { dismiss() }
                MEPrimaryButton(title: actionLabel) {
                    onCommit()
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(MESpacing.xl)
        .frame(width: 340)
        .background(MEColors.elevated)
    }
}
