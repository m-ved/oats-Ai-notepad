import AppKit
import SwiftUI

/// Screen 03 — Live & Post-Meeting Transcript Panel.
/// Professionally typeset editorial conversation (avoiding chunky chat bubbles), with
/// speaker color accents, channel indicators, partial vs finalized styling, search,
/// auto-scroll + jump-to-latest, inline speaker rename, and passage highlighting.
struct LiveTranscriptPanelView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let meeting: MeetingItem
    var embeddedInInspector: Bool = true

    @State private var searchQuery = ""
    @State private var autoScroll = true
    @State private var renamingSpeakerName: String?
    @State private var speakerDraft = ""
    @State private var showJumpToLatest = false

    private var filteredEntries: [TranscriptEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return meeting.transcript }
        return meeting.transcript.filter {
            $0.text.localizedCaseInsensitiveContains(q)
                || $0.speakerName.localizedCaseInsensitiveContains(q)
        }
    }

    /// When every transcript entry shares a single detected language tag (e.g. "Hinglish"),
    /// hoist it once into the toolbar instead of repeating the same blue pill on every row.
    private var uniformLanguageTag: String? {
        let tags = Set(meeting.transcript.compactMap(\.languageTag))
        guard tags.count == 1, meeting.transcript.allSatisfy({ $0.languageTag != nil }) else {
            return nil
        }
        return tags.first
    }

    var body: some View {
        VStack(spacing: 0) {
            if embeddedInInspector {
                inspectorHeader
                Divider().overlay(MEColors.borderSubtle)
            }
            toolbarControls
                .frame(maxWidth: embeddedInInspector ? .infinity : MELayout.homeReadableMaxWidth)
                .frame(maxWidth: .infinity)
            Divider().overlay(MEColors.borderSubtle)

            if filteredEntries.isEmpty {
                MEEmptyStateView(
                    symbol: "text.bubble",
                    title: searchQuery.isEmpty ? "Transcript will appear here" : "No transcript matches",
                    subtitle: searchQuery.isEmpty
                        ? "Start simulated capture or load one of the multilingual sample conversations above."
                        : "Try a different keyword or speaker name."
                )
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottom) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: MESpacing.md) {
                                ForEach(filteredEntries) { entry in
                                    TranscriptEntryRow(
                                        entry: entry,
                                        showTimestamp: store.settings.showTimestampsInTranscript,
                                        showSourceTag: store.settings.showSourceChannelTags,
                                        hideUniformLanguageTag: uniformLanguageTag != nil,
                                        isCitationTarget: store.highlightedTranscriptEntryID == entry.id,
                                        onToggleHighlight: {
                                            store.toggleHighlight(in: meeting.id, entryID: entry.id)
                                        },
                                        onRequestRename: {
                                            speakerDraft = entry.speakerName
                                            renamingSpeakerName = entry.speakerName
                                        }
                                    )
                                    .id(entry.id)
                                }
                            }
                            .frame(maxWidth: embeddedInInspector ? .infinity : MELayout.homeReadableMaxWidth, alignment: .leading)
                            .padding(embeddedInInspector ? MESpacing.md : MESpacing.xl)
                            .padding(.bottom, MESpacing.xl)
                            .frame(maxWidth: .infinity)
                        }
                        .onChange(of: store.highlightedTranscriptEntryID) { _, targetID in
                            guard let targetID else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                        .onChange(of: meeting.transcript.count) { _, _ in
                            if autoScroll, let lastID = filteredEntries.last?.id {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(lastID, anchor: .bottom)
                                }
                            } else {
                                showJumpToLatest = true
                            }
                        }

                        if showJumpToLatest, let lastID = filteredEntries.last?.id {
                            Button {
                                autoScroll = true
                                showJumpToLatest = false
                                withAnimation(.easeOut(duration: 0.18)) {
                                    proxy.scrollTo(lastID, anchor: .bottom)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("Jump to latest")
                                        .font(METypography.micro)
                                }
                                .foregroundStyle(MEColors.accentOnFill)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(MEColors.accent, in: Capsule())
                                .shadow(color: Color.black.opacity(0.12), radius: 6, y: 2)
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, MESpacing.sm)
                        }
                    }
                }
            }
        }
        .background(embeddedInInspector ? MEColors.panel : MEColors.canvas)
        .sheet(isPresented: Binding(
            get: { renamingSpeakerName != nil },
            set: { if !$0 { renamingSpeakerName = nil } }
        )) {
            FolderNameSheet(
                title: "Rename speaker",
                actionLabel: "Update speaker",
                name: $speakerDraft
            ) {
                if let old = renamingSpeakerName {
                    store.renameSpeaker(in: meeting.id, oldName: old, newName: speakerDraft)
                }
                renamingSpeakerName = nil
            }
        }
    }

    private var inspectorHeader: some View {
        HStack {
            HStack(spacing: 6) {
                Text("Transcript")
                    .font(METypography.subheading)
                    .foregroundStyle(MEColors.textPrimary)
                if meeting.status == .active && store.recordingPhase == .recording {
                    METagPill(text: "Live", tint: MEColors.recording, background: MEColors.recordingSoft)
                }
            }
            Spacer()
            MEIconButton(systemImage: "doc.on.doc", helpText: "Copy transcript") {
                copyTranscript()
            }
            MEIconButton(systemImage: "xmark", helpText: "Collapse transcript panel") {
                store.rightPanelMode = .none
            }
        }
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, 10)
    }

    private var toolbarControls: some View {
        VStack(spacing: MESpacing.xs) {
            HStack(spacing: MESpacing.xs) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(MEColors.textTertiary)
                    TextField("Search transcript…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(METypography.rowPreview)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(MEColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))

                if !embeddedInInspector {
                    MESecondaryButton(title: "Copy", systemImage: "doc.on.doc") {
                        copyTranscript()
                    }
                }
            }

            HStack(spacing: MESpacing.xs) {
                Menu {
                    ForEach(MockTranscripts.samplePresets, id: \.label) { preset in
                        Button(preset.label) {
                            store.loadSampleTranscriptPreset(into: meeting.id, presetLabel: preset.label)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform.and.magnifyingglass")
                            .font(.system(size: 10.5))
                        Text(meeting.sampleConversationLabel ?? "Sample conversations")
                            .font(METypography.micro)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                    }
                    .foregroundStyle(MEColors.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                if let lang = uniformLanguageTag {
                    METagPill(text: lang, systemImage: "globe", tint: MEColors.info, background: MEColors.infoSoft)
                }

                Spacer()

                Button {
                    autoScroll.toggle()
                    if !autoScroll { showJumpToLatest = true } else { showJumpToLatest = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: autoScroll ? "arrow.down.to.line.circle.fill" : "arrow.down.to.line.circle")
                            .font(.system(size: 11))
                        Text("Auto-scroll")
                            .font(METypography.micro)
                    }
                    .foregroundStyle(autoScroll ? MEColors.accent : MEColors.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, MESpacing.xs)
    }

    private func copyTranscript() {
        let formatted = meeting.transcript.map {
            "[\($0.formattedTimestamp)] \($0.speakerName) (\($0.sourceChannel.shortLabel)): \($0.text)"
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
        store.showToast("Transcript copied to clipboard")
    }
}

private struct TranscriptEntryRow: View {
    let entry: TranscriptEntry
    let showTimestamp: Bool
    let showSourceTag: Bool
    var hideUniformLanguageTag: Bool = false
    let isCitationTarget: Bool
    let onToggleHighlight: () -> Void
    let onRequestRename: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(MEColors.speakerColor(index: entry.speakerColorIndex))
                    .frame(width: 6, height: 6)

                Button(action: onRequestRename) {
                    Text(entry.speakerName)
                        .font(METypography.metadataMedium)
                        .foregroundStyle(MEColors.speakerColor(index: entry.speakerColorIndex))
                }
                .buttonStyle(.plain)
                .help("Click to rename speaker")

                if showSourceTag {
                    Text(entry.sourceChannel.shortLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MEColors.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(MEColors.subtleSurface, in: Capsule())
                }

                if entry.isOverlap {
                    Text("Overlap")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MEColors.warning)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(MEColors.warningSoft, in: Capsule())
                }

                if !hideUniformLanguageTag, let lang = entry.languageTag {
                    Text(lang)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MEColors.info)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(MEColors.infoSoft, in: Capsule())
                }

                if !entry.isFinal {
                    Text("Transcribing…")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MEColors.textTertiary)
                        .italic()
                }

                Spacer()

                if hovered {
                    HStack(spacing: 4) {
                        Button(action: onToggleHighlight) {
                            Image(systemName: entry.isHighlighted ? "highlighter" : "bookmark")
                                .font(.system(size: 11))
                                .foregroundStyle(entry.isHighlighted ? MEColors.warning : MEColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Highlight passage")

                        Button(action: onRequestRename) {
                            Image(systemName: "pencil")
                                .font(.system(size: 11))
                                .foregroundStyle(MEColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Rename speaker")
                    }
                }

                if showTimestamp {
                    Text(entry.formattedTimestamp)
                        .font(METypography.monoTimestamp)
                        .foregroundStyle(MEColors.textTertiary)
                }
            }

            Text(entry.text)
                .font(METypography.transcriptBody)
                .italic(!entry.isFinal)
                .foregroundStyle(entry.isFinal ? MEColors.textPrimary : MEColors.textSecondary)
                .lineSpacing(4)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous)
                .strokeBorder(isCitationTarget ? MEColors.accent : Color.clear, lineWidth: 1.5)
        )
        .onHover { hovered = $0 }
    }

    private var rowBackground: Color {
        if isCitationTarget { return MEColors.accentSoft }
        if entry.isHighlighted { return MEColors.highlightWash }
        return hovered ? MEColors.subtleSurface.opacity(0.65) : Color.clear
    }
}
