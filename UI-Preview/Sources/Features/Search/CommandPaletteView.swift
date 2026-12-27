import SwiftUI

/// Screen 06 — Raycast-Inspired Keyboard-First Command Palette (⌘K).
/// Searches across meetings, participants, transcript excerpts, folders, and quick actions
/// with keyboard arrow navigation, Return to execute, and Escape to dismiss.
struct CommandPaletteView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    struct CommandItem: Identifiable {
        let id: String
        let section: String
        let title: String
        let subtitle: String
        let symbol: String
        let shortcut: String?
        let action: () -> Void
    }

    private var results: [CommandItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [CommandItem] = []

        // Quick actions (always available or filtered)
        let actions: [CommandItem] = [
            CommandItem(id: "act-new-meeting", section: "Actions", title: "Start new meeting", subtitle: "Open active note editor with simulated capture", symbol: "record.circle", shortcut: nil) {
                store.createNewNote(startRecording: true, title: "New Meeting Notes")
            },
            CommandItem(id: "act-new-note", section: "Actions", title: "Create blank note", subtitle: "Start writing without audio capture", symbol: "square.and.pencil", shortcut: "⌘N") {
                store.createNewNote(startRecording: false)
            },
            CommandItem(id: "act-models", section: "Actions", title: "Open AI Model Manager", subtitle: "Compare Lightweight, Balanced, and Quality local models", symbol: "cpu", shortcut: nil) {
                store.selectedSettingsCategory = .models
                store.isSettingsPresented = true
            },
            CommandItem(id: "act-settings", section: "Actions", title: "Open Settings", subtitle: "Appearance, Audio, Transcription, Privacy", symbol: "gearshape", shortcut: "⌘,") {
                store.isSettingsPresented = true
            },
            CommandItem(id: "act-appearance", section: "Actions", title: "Toggle Light / Dark appearance", subtitle: "Current: \(store.settings.appearance.rawValue)", symbol: "circle.lefthalf.filled", shortcut: nil) {
                store.settings.appearance = store.settings.appearance == .dark ? .light : .dark
            },
            CommandItem(id: "act-pill", section: "Actions", title: store.isFloatingPillVisible ? "Hide floating controls pill" : "Show floating controls pill", subtitle: "Preview compact floating meeting controls", symbol: "pill", shortcut: nil) {
                store.isFloatingPillVisible.toggle()
            },
            CommandItem(id: "act-onboarding", section: "Actions", title: "Preview first-launch onboarding", subtitle: "Walk through the 6-step local setup flow", symbol: "sparkles.rectangle.stack", shortcut: nil) {
                store.isOnboardingPresented = true
            }
        ]

        if q.isEmpty {
            // Recently opened meetings first
            let recents = store.recentlyOpenedIDs.compactMap { id in store.meetings.first { $0.id == id } }
            for m in recents.prefix(4) {
                items.append(CommandItem(
                    id: "recent-\(m.id)",
                    section: "Recent meetings",
                    title: m.title,
                    subtitle: "\(m.dateGroup.rawValue) · \(m.timeLabel) · \(m.participants.map(\.name).prefix(2).joined(separator: ", "))",
                    symbol: m.status == .active ? "record.circle.fill" : "doc.text",
                    shortcut: nil
                ) {
                    store.openMeeting(m.id)
                })
            }
            items.append(contentsOf: actions)
            return items
        }

        // 1. Matching meetings (title, notes, participants)
        for m in store.meetings {
            let matchesTitle = m.title.localizedCaseInsensitiveContains(q)
            let matchesParticipant = m.participants.contains { $0.name.localizedCaseInsensitiveContains(q) }
            let matchesPreview = m.previewSnippet.localizedCaseInsensitiveContains(q) || m.userNotes.localizedCaseInsensitiveContains(q)
            if matchesTitle || matchesParticipant || matchesPreview {
                items.append(CommandItem(
                    id: "meeting-\(m.id)",
                    section: "Meetings",
                    title: m.title,
                    subtitle: matchesParticipant
                        ? "Participant match · \(m.participants.map(\.name).joined(separator: ", "))"
                        : "\(m.dateGroup.rawValue) · \(m.previewSnippet)",
                    symbol: "doc.text",
                    shortcut: nil
                ) {
                    store.recordSearchQuery(q)
                    store.openMeeting(m.id)
                })
            }
        }

        // 2. Matching transcript passages
        for m in store.meetings {
            for entry in m.transcript where entry.text.localizedCaseInsensitiveContains(q) || entry.speakerName.localizedCaseInsensitiveContains(q) {
                let citation = TranscriptCitation(id: UUID(), meetingID: m.id, meetingTitle: m.title, entryID: entry.id, timestampSeconds: entry.timestampSeconds, speakerName: entry.speakerName, excerpt: entry.text)
                items.append(CommandItem(
                    id: "tx-\(entry.id)",
                    section: "Transcripts",
                    title: "\(entry.speakerName) in \(m.title) (\(entry.formattedTimestamp))",
                    subtitle: "\"\(entry.text)\"",
                    symbol: "text.quote",
                    shortcut: nil
                ) {
                    store.recordSearchQuery(q)
                    store.jumpToCitation(citation)
                })
                if items.filter({ $0.section == "Transcripts" }).count >= 6 { break }
            }
        }

        // 3. Matching folders
        for folder in store.folders where folder.name.localizedCaseInsensitiveContains(q) {
            items.append(CommandItem(
                id: "folder-\(folder.id)",
                section: "Folders",
                title: folder.name,
                subtitle: "\(store.meetings(in: folder.id).count) meetings",
                symbol: folder.symbol,
                shortcut: nil
            ) {
                store.recordSearchQuery(q)
                store.navigateToDestination(.folder(folder.id))
            })
        }

        // 4. Matching quick actions
        for action in actions where action.title.localizedCaseInsensitiveContains(q) || action.subtitle.localizedCaseInsensitiveContains(q) {
            items.append(action)
        }

        return Array(items.prefix(16))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                searchHeader
                Divider().overlay(MEColors.borderSubtle)

                if query.isEmpty && !store.recentSearches.isEmpty {
                    recentSearchStrip
                    Divider().overlay(MEColors.borderSubtle)
                }

                if results.isEmpty {
                    MEEmptyStateView(
                        symbol: "magnifyingglass",
                        title: "No results for \"\(query)\"",
                        subtitle: "Try searching by participant name, meeting topic, folder, or command like \"Dark\" or \"Models\"."
                    )
                    .frame(height: 240)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                                if idx == 0 || results[idx - 1].section != item.section {
                                    Text(item.section.uppercased())
                                        .font(METypography.sidebarSection)
                                        .foregroundStyle(MEColors.textTertiary)
                                        .tracking(0.5)
                                        .padding(.horizontal, 12)
                                        .padding(.top, idx == 0 ? 8 : 12)
                                        .padding(.bottom, 3)
                                }

                                Button {
                                    execute(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.symbol)
                                            .font(.system(size: 13))
                                            .foregroundStyle(idx == selectedIndex ? MEColors.accent : MEColors.textSecondary)
                                            .frame(width: 20)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title)
                                                .font(METypography.rowTitle)
                                                .foregroundStyle(MEColors.textPrimary)
                                                .lineLimit(1)
                                            Text(item.subtitle)
                                                .font(METypography.metadata)
                                                .foregroundStyle(MEColors.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if let shortcut = item.shortcut {
                                            MEShortcutBadge(keys: shortcut)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        idx == selectedIndex ? MEColors.selected : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                                .onHover { hovering in
                                    if hovering { selectedIndex = idx }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 380)
                }

                Divider().overlay(MEColors.borderSubtle)
                footerHintBar
            }
            .frame(width: 620)
            .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MERadius.lg, style: .continuous).strokeBorder(MEColors.borderStrong, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.24), radius: 28, y: 12)
            .padding(.bottom, 70)
        }
        .onAppear {
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.upArrow) {
            if !results.isEmpty { selectedIndex = max(0, selectedIndex - 1) }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !results.isEmpty { selectedIndex = min(results.count - 1, selectedIndex + 1) }
            return .handled
        }
        .onKeyPress(.return) {
            if results.indices.contains(selectedIndex) {
                execute(results[selectedIndex])
            }
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var searchHeader: some View {
        HStack(spacing: MESpacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MEColors.textSecondary)
            TextField("Search meetings, transcripts, people, folders, or commands…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 15.5))
                .focused($searchFocused)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(MEColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
            MEShortcutBadge(keys: "Esc")
        }
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, 14)
    }

    private var recentSearchStrip: some View {
        HStack(spacing: MESpacing.xs) {
            Text("Recent:")
                .font(METypography.micro)
                .foregroundStyle(MEColors.textTertiary)
            ForEach(store.recentSearches, id: \.self) { term in
                Button {
                    query = term
                } label: {
                    METagPill(text: term)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, 8)
    }

    private var footerHintBar: some View {
        HStack(spacing: MESpacing.md) {
            Label("Navigate with ↑ ↓", systemImage: "arrow.up.arrow.down")
            Label("Open with ↩", systemImage: "return")
            Spacer()
            Text("100% local index · \(store.meetings.count) meetings")
        }
        .font(METypography.micro)
        .foregroundStyle(MEColors.textTertiary)
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, 8)
    }

    private func execute(_ item: CommandItem) {
        dismiss()
        item.action()
    }

    private func dismiss() {
        store.isCommandPalettePresented = false
    }
}
