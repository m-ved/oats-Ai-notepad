import SwiftUI

/// Calm, native macOS note editor with progressive contextual formatting controls
/// (never displays a heavy word-processor ribbon). Supports headings, bullet lists,
/// numbered lists, checklists, bold, italic, links, and local undo/redo.
struct RichNoteEditorView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let meetingID: UUID
    @Binding var text: String
    var placeholder: String = "Jot down rough thoughts, decisions, or keywords… Local AI will weave them with the transcript after the meeting."
    @State private var showFormattingBar = false

    var body: some View {
        VStack(alignment: .leading, spacing: MESpacing.xs) {
            HStack(spacing: MESpacing.xs) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showFormattingBar.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "textformat")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(showFormattingBar ? "Hide formatting" : "Format")
                            .font(METypography.micro)
                    }
                    .foregroundStyle(showFormattingBar ? MEColors.accent : MEColors.textTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(showFormattingBar ? MEColors.accentSoft : MEColors.subtleSurface.opacity(0.6),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)

                if showFormattingBar {
                    contextualFormattingStrip
                        .transition(.opacity)
                }

                Spacer()

                HStack(spacing: 2) {
                    MEIconButton(systemImage: "arrow.uturn.backward", helpText: "Undo note edit") {
                        store.undoNotes(for: meetingID)
                    }
                    .disabled(!store.canUndoNotes(for: meetingID))
                    .opacity(store.canUndoNotes(for: meetingID) ? 1 : 0.35)

                    MEIconButton(systemImage: "arrow.uturn.forward", helpText: "Redo note edit") {
                        store.redoNotes(for: meetingID)
                    }
                    .disabled(!store.canRedoNotes(for: meetingID))
                    .opacity(store.canRedoNotes(for: meetingID) ? 1 : 0.35)
                }
            }

            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(METypography.editorBody)
                        .foregroundStyle(MEColors.textTertiary)
                        .padding(.top, 2)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $text)
                    .font(METypography.editorBody)
                    .foregroundStyle(MEColors.textPrimary)
                    .lineSpacing(6)
                    .scrollContentBackground(.hidden)
                    .padding(.leading, -5)
                    .frame(minHeight: 340)
            }
        }
    }

    private var contextualFormattingStrip: some View {
        HStack(spacing: 2) {
            formatButton("H", help: "Insert heading") { appendLine("## Section heading") }
            formatIcon("list.bullet", help: "Bullet list") { appendLine("- ") }
            formatIcon("list.number", help: "Numbered list") { appendLine("1. ") }
            formatIcon("checklist", help: "Checklist item") { appendLine("- [ ] ") }
            Divider().frame(height: 14).padding(.horizontal, 4)
            formatButton("B", help: "Bold (⌘B)", bold: true) { appendInline("**bold text**") }
            formatButton("I", help: "Italic (⌘I)", italic: true) { appendInline("*italic text*") }
            formatIcon("link", help: "Insert link") { appendInline("[reference](https://example.com)") }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(MEColors.borderSubtle, lineWidth: 1)
        )
    }

    private func formatButton(_ label: String, help: String, bold: Bool = false, italic: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let baseFont = Font.system(size: 12, weight: bold ? .bold : .medium)
            Text(label)
                .font(italic ? baseFont.italic() : baseFont)
                .foregroundStyle(MEColors.textSecondary)
                .frame(width: 24, height: 22)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func formatIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MEColors.textSecondary)
                .frame(width: 24, height: 22)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func appendLine(_ prefix: String) {
        let updated = text.isEmpty ? prefix : (text.hasSuffix("\n") ? text + prefix : text + "\n" + prefix)
        store.updateMeetingNotes(meetingID, newText: updated)
    }

    private func appendInline(_ snippet: String) {
        let sep = text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n") ? "" : " "
        store.updateMeetingNotes(meetingID, newText: text + sep + snippet)
    }
}
