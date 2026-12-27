import AppKit
import SwiftUI

/// Screen 04 — Completed Meeting Document.
/// Editorial document experience supporting seamless switching between Enhanced Notes,
/// My Notes (never overwritten), Compare side-by-side, and Full Transcript, with clickable
/// citation pills that jump directly to the exact transcript timestamp.
struct CompletedMeetingView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let meeting: MeetingItem
    @State private var confirmDelete = false
    @State private var renamingTitle = false
    @State private var titleDraft = ""

    private var notesBinding: Binding<String> {
        Binding(
            get: { meeting.userNotes },
            set: { store.updateMeetingNotes(meeting.id, newText: $0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            documentTopBar
            Divider().overlay(MEColors.borderSubtle)

            if store.completedMeetingTab == .transcript {
                LiveTranscriptPanelView(meeting: meeting, embeddedInInspector: false)
            } else if store.completedMeetingTab == .compare {
                compareSplitView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: MESpacing.lg) {
                        documentHeader
                        MESegmentedTabs(
                            options: CompletedMeetingTab.allCases,
                            selection: $store.completedMeetingTab,
                            label: { $0.rawValue }
                        )
                        if store.completedMeetingTab == .enhanced {
                            enhancedNotesContent(inCompareMode: false)
                        } else {
                            originalNotesContent
                        }
                    }
                    .frame(maxWidth: MELayout.editorReadableMaxWidth, alignment: .leading)
                    .padding(.horizontal, MESpacing.xxl)
                    .padding(.vertical, MESpacing.xl)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(MEColors.canvas)
        .sheet(isPresented: $renamingTitle) {
            FolderNameSheet(title: "Rename meeting", actionLabel: "Save title", name: $titleDraft) {
                store.updateMeetingTitle(meeting.id, title: titleDraft)
            }
        }
        .confirmationDialog("Delete \"\(meeting.title)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete meeting", role: .destructive) {
                store.deleteMeeting(meeting.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the sample meeting from the local preview workspace.")
        }
    }

    private var documentTopBar: some View {
        HStack(spacing: MESpacing.sm) {
            Button {
                store.selectedMeetingID = nil
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Meetings")
                        .font(METypography.controlLabel)
                }
                .foregroundStyle(MEColors.textSecondary)
            }
            .buttonStyle(.plain)

            if store.completedMeetingTab == .transcript || store.completedMeetingTab == .compare {
                Spacer()
                MESegmentedTabs(
                    options: CompletedMeetingTab.allCases,
                    selection: $store.completedMeetingTab,
                    label: { $0.rawValue }
                )
            }

            Spacer()

            HStack(spacing: 4) {
                MEIconButton(systemImage: "doc.on.doc", helpText: "Copy notes as Markdown") {
                    copyMarkdown()
                }
                Menu {
                    Button("Copy Markdown") { copyMarkdown() }
                    Button("Export Markdown preview…") {
                        store.showToast("Exported \(meeting.title).md (preview simulation)")
                    }
                    Divider()
                    Button("Rename meeting…") {
                        titleDraft = meeting.title
                        renamingTitle = true
                    }
                    Menu("Move to folder") {
                        Button("No folder") { store.moveMeeting(meeting.id, to: nil) }
                        Divider()
                        ForEach(store.folders) { folder in
                            Button(folder.name) { store.moveMeeting(meeting.id, to: folder.id) }
                        }
                    }
                    Button("Re-enhance from notes") {
                        store.simulateEnhanceMeeting(meeting.id)
                    }
                    Divider()
                    Button("Delete meeting…", role: .destructive) {
                        confirmDelete = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(MEColors.textSecondary)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More meeting actions")

                MEIconButton(
                    systemImage: meeting.isFavorite ? "star.fill" : "star",
                    helpText: meeting.isFavorite ? "Remove Favorite" : "Favorite",
                    tint: meeting.isFavorite ? MEColors.warning : nil
                ) {
                    store.toggleFavorite(meeting.id)
                }

                Divider().frame(height: 16).padding(.horizontal, 2)

                MEIconButton(
                    systemImage: "text.bubble",
                    helpText: "Open Transcript Side Panel",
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

    private var documentHeader: some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            Text(meeting.title)
                .font(METypography.meetingTitle)
                .foregroundStyle(MEColors.textPrimary)
                .textSelection(.enabled)

            HStack(spacing: MESpacing.sm) {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text("\(meeting.dateGroup.rawValue) · \(meeting.timeLabel)")
                }
                Text("·").foregroundStyle(MEColors.textTertiary)
                HStack(spacing: 5) {
                    Image(systemName: "clock")
                        .font(.system(size: 11))
                    Text(meeting.formattedDuration)
                }
                Text("·").foregroundStyle(MEColors.textTertiary)
                HStack(spacing: 5) {
                    Image(systemName: meeting.platform.symbol)
                        .font(.system(size: 11))
                    Text(meeting.platform.rawValue)
                }
                if let folder = store.folder(for: meeting.folderID) {
                    METagPill(
                        text: folder.name,
                        systemImage: folder.symbol,
                        tint: MEColors.speakerColor(index: folder.colorIndex),
                        background: MEColors.speakerColor(index: folder.colorIndex).opacity(0.11)
                    )
                }
            }
            .font(METypography.metadata)
            .foregroundStyle(MEColors.textSecondary)

            HStack(spacing: MESpacing.xs) {
                HStack(spacing: -4) {
                    ForEach(meeting.participants.prefix(5)) { p in
                        MEAvatarChip(initials: p.initials, colorIndex: p.colorIndex, size: 22)
                    }
                }
                Text(meeting.participants.map(\.name).joined(separator: ", "))
                    .font(METypography.metadata)
                    .foregroundStyle(MEColors.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private func enhancedNotesContent(inCompareMode: Bool) -> some View {
        Group {
            if let doc = meeting.enhancedNotes {
                VStack(alignment: .leading, spacing: MESpacing.xl) {
                    // Calm attribution banner distinguishing local AI synthesis from human notes
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: MESpacing.xs) {
                            Image(systemName: "text.badge.checkmark")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(MEColors.accent)
                            Text("Enhanced locally using your notes and transcript")
                                .font(METypography.metadataMedium)
                                .foregroundStyle(MEColors.textPrimary)
                            Spacer()
                            if !inCompareMode {
                                Button("Compare with My notes") {
                                    store.completedMeetingTab = .compare
                                }
                                .buttonStyle(.plain)
                                .font(METypography.micro)
                                .foregroundStyle(MEColors.accent)
                            }
                        }

                        HStack(spacing: MESpacing.md) {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(MEColors.textPrimary)
                                    .frame(width: 3, height: 11)
                                Text("Anchored in your notes")
                                    .font(METypography.micro)
                                    .foregroundStyle(MEColors.textSecondary)
                            }
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(MEColors.accent)
                                    .frame(width: 3, height: 11)
                                Text("Expanded from local transcript")
                                    .font(METypography.micro)
                                    .foregroundStyle(MEColors.textSecondary)
                            }
                        }
                    }
                    .padding(.horizontal, MESpacing.md)
                    .padding(.vertical, 10)
                    .background(MEColors.aiSurface, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous)
                            .strokeBorder(MEColors.aiBorder, lineWidth: 1)
                    )

                    // Overview
                    documentSection("Overview") {
                        Text(doc.overview)
                            .font(METypography.editorBody)
                            .foregroundStyle(MEColors.textPrimary)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                    }

                    // Key Discussion Points with human-note indicator & clickable timestamp citations
                    if !doc.keyDiscussionPoints.isEmpty {
                        documentSection("Key discussion points") {
                            VStack(alignment: .leading, spacing: MESpacing.sm) {
                                ForEach(doc.keyDiscussionPoints) { point in
                                    HStack(alignment: .top, spacing: 10) {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(point.rootedInUserNotes ? MEColors.textPrimary : MEColors.accent)
                                            .frame(width: 3, height: 18)
                                            .padding(.top, 3)
                                            .help(point.rootedInUserNotes ? "Anchored in your notes" : "Expanded from transcript")
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(point.text)
                                                .font(METypography.editorBody)
                                                .foregroundStyle(MEColors.textPrimary)
                                                .lineSpacing(4)
                                                .textSelection(.enabled)
                                            if let citation = point.citation {
                                                citationPill(citation)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Decisions
                    if !doc.decisions.isEmpty {
                        documentSection("Decisions") {
                            VStack(alignment: .leading, spacing: MESpacing.sm) {
                                ForEach(doc.decisions) { decision in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "checkmark.seal")
                                                .font(.system(size: 13))
                                                .foregroundStyle(MEColors.accent)
                                                .padding(.top, 3)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(decision.summary)
                                                    .font(METypography.editorBodyBold)
                                                    .foregroundStyle(MEColors.textPrimary)
                                                Text(decision.rationale)
                                                    .font(METypography.rowPreview)
                                                    .foregroundStyle(MEColors.textSecondary)
                                                if let citation = decision.citation {
                                                    citationPill(citation)
                                                        .padding(.top, 2)
                                                }
                                            }
                                        }
                                    }
                                    .padding(MESpacing.sm)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
                                }
                            }
                        }
                    }

                    // Action Items (interactive checkable)
                    if !doc.actionItems.isEmpty {
                        documentSection("Action items") {
                            VStack(alignment: .leading, spacing: MESpacing.xs) {
                                ForEach(doc.actionItems) { item in
                                    Button {
                                        store.toggleActionItem(meetingID: meeting.id, actionID: item.id)
                                    } label: {
                                        HStack(alignment: .top, spacing: 10) {
                                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 15))
                                                .foregroundStyle(item.isCompleted ? MEColors.accent : MEColors.textTertiary)
                                                .padding(.top, 2)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.text)
                                                    .font(METypography.editorBody)
                                                    .strikethrough(item.isCompleted)
                                                    .foregroundStyle(item.isCompleted ? MEColors.textTertiary : MEColors.textPrimary)
                                                HStack(spacing: 8) {
                                                    Text(item.owner)
                                                        .font(METypography.micro)
                                                        .foregroundStyle(MEColors.textSecondary)
                                                    if let due = item.dueHint {
                                                        Text("· \(due)")
                                                            .font(METypography.micro)
                                                            .foregroundStyle(MEColors.textTertiary)
                                                    }
                                                }
                                            }
                                            Spacer()
                                        }
                                        .padding(.vertical, 5)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Open Questions & Next Steps
                    if !doc.openQuestions.isEmpty {
                        documentSection("Open questions") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(doc.openQuestions, id: \.self) { q in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("•").foregroundStyle(MEColors.textTertiary)
                                        Text(q).font(METypography.editorBody).foregroundStyle(MEColors.textSecondary)
                                    }
                                }
                            }
                        }
                    }

                    if !doc.nextSteps.isEmpty {
                        documentSection("Next steps & follow-up") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(doc.nextSteps, id: \.self) { step in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "arrow.turn.down.right")
                                            .font(.system(size: 11))
                                            .foregroundStyle(MEColors.accent)
                                            .padding(.top, 4)
                                        Text(step).font(METypography.editorBody).foregroundStyle(MEColors.textPrimary)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                MEEmptyStateView(
                    symbol: "text.badge.plus",
                    title: "Not enhanced yet",
                    subtitle: "Combine your rough notes with the local transcript to create a clean summary with action items.",
                    actionTitle: "Generate enhanced notes (simulated)"
                ) {
                    store.simulateEnhanceMeeting(meeting.id)
                }
            }
        }
    }

    private var originalNotesContent: some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 12))
                    .foregroundStyle(MEColors.textTertiary)
                Text("Your original notes are preserved untouched and stay editable.")
                    .font(METypography.metadata)
                    .foregroundStyle(MEColors.textSecondary)
            }
            RichNoteEditorView(meetingID: meeting.id, text: notesBinding)
        }
    }

    private var compareSplitView: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: MESpacing.md) {
                    HStack {
                        Text("My original notes")
                            .font(METypography.subheading)
                            .foregroundStyle(MEColors.textPrimary)
                        Spacer()
                        METagPill(text: "Human-written")
                    }
                    RichNoteEditorView(meetingID: meeting.id, text: notesBinding)
                }
                .padding(MESpacing.xl)
            }
            .frame(maxWidth: .infinity)
            .background(MEColors.canvas)

            Divider().overlay(MEColors.borderSubtle)

            ScrollView {
                VStack(alignment: .leading, spacing: MESpacing.md) {
                    HStack {
                        Text("Enhanced notes")
                            .font(METypography.subheading)
                            .foregroundStyle(MEColors.textPrimary)
                        Spacer()
                        METagPill(text: "Local AI", tint: MEColors.accent, background: MEColors.accentSoft)
                    }
                    enhancedNotesContent(inCompareMode: true)
                }
                .padding(MESpacing.xl)
            }
            .frame(maxWidth: .infinity)
            .background(MEColors.aiSurface.opacity(0.45))
        }
    }

    private func documentSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MESpacing.sm) {
            Text(title)
                .font(METypography.sectionHeading)
                .foregroundStyle(MEColors.textPrimary)
            content()
        }
    }

    private func citationPill(_ citation: TranscriptCitation) -> some View {
        Button {
            store.jumpToCitation(citation)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                Text("\(citation.formattedTimestamp) · \(citation.speakerName)")
                    .font(METypography.monoTimestamp)
            }
            .foregroundStyle(MEColors.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(MEColors.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Jump to transcript quote: \"\(citation.excerpt)\"")
    }

    private func copyMarkdown() {
        var md = "# \(meeting.title)\n\n"
        if let doc = meeting.enhancedNotes {
            md += "## Overview\n\(doc.overview)\n\n"
            if !doc.decisions.isEmpty {
                md += "## Decisions\n" + doc.decisions.map { "- \($0.summary)" }.joined(separator: "\n") + "\n\n"
            }
            if !doc.actionItems.isEmpty {
                md += "## Action Items\n" + doc.actionItems.map { "- [\($0.isCompleted ? "x" : " ")] \($0.owner): \($0.text)" }.joined(separator: "\n") + "\n\n"
            }
        }
        if !meeting.userNotes.isEmpty {
            md += "## My Notes\n\(meeting.userNotes)\n"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        store.showToast("Meeting Markdown copied to clipboard")
    }
}
