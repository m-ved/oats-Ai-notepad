import SwiftUI

/// Screen 08 — Filtered Meeting Collections (All Meetings, Favorites, and Individual Folders).
struct MeetingCollectionView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let title: String
    let subtitle: String
    let symbol: String
    var folder: FolderItem? = nil
    let meetings: [MeetingItem]

    @State private var filterText = ""
    @State private var showingRenameFolder = false
    @State private var folderNameDraft = ""
    @State private var confirmDeleteFolder = false

    private var filtered: [MeetingItem] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return meetings }
        return meetings.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.previewSnippet.localizedCaseInsensitiveContains(q)
                || $0.participants.contains { $0.name.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MESpacing.xl) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: symbol)
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(folder.map { MEColors.speakerColor(index: $0.colorIndex) } ?? MEColors.accent)
                            Text(title)
                                .font(METypography.meetingTitle)
                                .foregroundStyle(MEColors.textPrimary)
                        }
                        Text(subtitle)
                            .font(METypography.rowPreview)
                            .foregroundStyle(MEColors.textSecondary)
                    }
                    Spacer()

                    HStack(spacing: MESpacing.xs) {
                        if let folder {
                            MESecondaryButton(title: "Rename", systemImage: "pencil") {
                                folderNameDraft = folder.name
                                showingRenameFolder = true
                            }
                            MEIconButton(systemImage: "trash", helpText: "Delete folder", tint: MEColors.recording) {
                                confirmDeleteFolder = true
                            }
                        }
                        MEPrimaryButton(title: "New note", systemImage: "square.and.pencil") {
                            store.createNewNote(startRecording: false, folderID: folder?.id)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(MEColors.textTertiary)
                    TextField("Filter \(title.lowercased())…", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(METypography.rowPreview)
                    if !filterText.isEmpty {
                        Button { filterText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(MEColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
                .frame(maxWidth: 340)

                let grouped = store.groupedMeetings(filtered)
                if grouped.isEmpty {
                    MEEmptyStateView(
                        symbol: symbol,
                        title: filterText.isEmpty ? "No meetings in \(title)" : "No matching meetings",
                        subtitle: filterText.isEmpty
                            ? "Create a new note or move existing meetings here from any meeting's menu."
                            : "Try another search phrase or clear your filter.",
                        actionTitle: filterText.isEmpty ? "Create blank note" : "Clear filter"
                    ) {
                        if filterText.isEmpty {
                            store.createNewNote(startRecording: false, folderID: folder?.id)
                        } else {
                            filterText = ""
                        }
                    }
                    .frame(minHeight: 280)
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
                                        EditorialMeetingRow(
                                            meeting: meeting,
                                            hideFolderPill: folder != nil,
                                            showBottomSeparator: idx < section.items.count - 1
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: MELayout.homeReadableMaxWidth, alignment: .leading)
            .padding(.horizontal, MESpacing.xxl)
            .padding(.vertical, MESpacing.xl)
            .frame(maxWidth: .infinity)
        }
        .background(MEColors.canvas)
        .sheet(isPresented: $showingRenameFolder) {
            FolderNameSheet(title: "Rename folder", actionLabel: "Save name", name: $folderNameDraft) {
                if let folder { store.renameFolder(folder.id, to: folderNameDraft) }
            }
        }
        .confirmationDialog("Delete \"\(folder?.name ?? "folder")\"?", isPresented: $confirmDeleteFolder, titleVisibility: .visible) {
            Button("Delete folder", role: .destructive) {
                if let folder { store.deleteFolder(folder.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Meetings in this folder remain safely in All Meetings.")
        }
    }
}
