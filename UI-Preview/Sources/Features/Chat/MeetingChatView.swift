import AppKit
import SwiftUI

/// Screen 05 — Integrated Meeting Intelligence Chat.
/// Works seamlessly both inside the collapsible Right Context Panel ("Ask about this meeting")
/// and as a calm full-width workspace ("Ask across all meetings"), backed by prewritten grounded mock answers.
struct MeetingChatView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let meeting: MeetingItem?
    @State private var scopeAllMeetings: Bool
    let embeddedInInspector: Bool
    @State private var draftQuestion = ""

    init(meeting: MeetingItem?, scopeAllMeetings: Bool, embeddedInInspector: Bool = true) {
        self.meeting = meeting
        self._scopeAllMeetings = State(initialValue: scopeAllMeetings)
        self.embeddedInInspector = embeddedInInspector
    }

    private var activeMessages: [ChatMessage] {
        store.messages(for: scopeAllMeetings ? nil : meeting?.id)
    }

    private var suggestedPrompts: [String] {
        scopeAllMeetings || meeting == nil
            ? MockModelsAndChat.suggestedAllMeetingsQuestions
            : MockModelsAndChat.suggestedMeetingQuestions
    }

    var body: some View {
        VStack(spacing: 0) {
            chatHeader
            Divider().overlay(MEColors.borderSubtle)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: MESpacing.md) {
                        if activeMessages.count <= 1 {
                            suggestedPromptGrid
                        }

                        ForEach(activeMessages) { message in
                            chatBubbleRow(message)
                                .id(message.id)
                        }
                    }
                    .frame(maxWidth: embeddedInInspector ? .infinity : MELayout.editorReadableMaxWidth, alignment: .leading)
                    .padding(embeddedInInspector ? MESpacing.md : MESpacing.xl)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: activeMessages.count) { _, _ in
                    if let last = activeMessages.last?.id {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
            }

            Divider().overlay(MEColors.borderSubtle)
            inputBar
        }
        .background(embeddedInInspector ? MEColors.panel : MEColors.canvas)
    }

    private var chatHeader: some View {
        HStack(spacing: MESpacing.xs) {
            VStack(alignment: .leading, spacing: 1) {
                Text(scopeAllMeetings || meeting == nil ? "Ask across all meetings" : "Ask about this meeting")
                    .font(embeddedInInspector ? METypography.subheading : METypography.sectionHeading)
                    .foregroundStyle(MEColors.textPrimary)
                if !embeddedInInspector {
                    Text("Simulated local answers grounded in your 32 mock meetings and transcripts")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                }
            }
            Spacer()

            if meeting != nil {
                Button(scopeAllMeetings ? "This meeting" : "All meetings") {
                    scopeAllMeetings.toggle()
                }
                .buttonStyle(.plain)
                .font(METypography.micro)
                .foregroundStyle(MEColors.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(MEColors.accentSoft, in: Capsule())
            }

            MEIconButton(systemImage: "trash", helpText: "Clear conversation") {
                store.clearChat(meetingID: meeting?.id, scopeAllMeetings: scopeAllMeetings)
            }

            if embeddedInInspector {
                MEIconButton(systemImage: "xmark", helpText: "Close Ask panel") {
                    store.rightPanelMode = .none
                }
            }
        }
        .padding(.horizontal, embeddedInInspector ? MESpacing.md : MESpacing.xl)
        .padding(.vertical, embeddedInInspector ? 10 : MESpacing.md)
    }

    private var suggestedPromptGrid: some View {
        VStack(alignment: .leading, spacing: MESpacing.xs) {
            Text("SUGGESTED QUESTIONS")
                .font(METypography.sidebarSection)
                .foregroundStyle(MEColors.textTertiary)
                .tracking(0.5)

            ForEach(suggestedPrompts, id: \.self) { prompt in
                Button {
                    send(prompt)
                } label: {
                    HStack {
                        Text(prompt)
                            .font(METypography.rowPreview)
                            .foregroundStyle(MEColors.textPrimary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5))
                            .foregroundStyle(MEColors.textTertiary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func chatBubbleRow(_ message: ChatMessage) -> some View {
        VStack(alignment: message.isUser ? .trailing : .leading, spacing: 6) {
            if message.isUser {
                Text(message.text)
                    .font(METypography.transcriptBody)
                    .foregroundStyle(MEColors.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(MEColors.subtleSurface, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
                    .frame(maxWidth: embeddedInInspector ? 290 : 520, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: MESpacing.xs) {
                    HStack(spacing: 6) {
                        MEBrandMark(size: 16)
                        Text("Oats AI-Notepad · Local")
                            .font(METypography.micro)
                            .foregroundStyle(MEColors.textTertiary)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                            store.showToast("Response copied")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(MEColors.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Copy response")
                    }

                    Text(.init(message.text))
                        .font(METypography.transcriptBody)
                        .foregroundStyle(MEColors.textPrimary)
                        .lineSpacing(4)
                        .textSelection(.enabled)

                    if !message.citations.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("SOURCES")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MEColors.textTertiary)
                                .tracking(0.5)
                                .padding(.top, 4)

                            ForEach(message.citations) { citation in
                                Button {
                                    store.jumpToCitation(citation)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(citation.formattedTimestamp)
                                                .font(METypography.monoTimestamp)
                                                .foregroundStyle(MEColors.accent)
                                            Text("\(citation.speakerName) · \(citation.meetingTitle)")
                                                .font(METypography.micro)
                                                .foregroundStyle(MEColors.textSecondary)
                                                .lineLimit(1)
                                            Spacer()
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(MEColors.accent)
                                        }
                                        Text("\"\(citation.excerpt)\"")
                                            .font(METypography.metadata)
                                            .foregroundStyle(MEColors.textSecondary)
                                            .lineLimit(2)
                                    }
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(MEColors.aiSurface, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.aiBorder, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(MESpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MERadius.md, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
    }

    private var inputBar: some View {
        HStack(spacing: MESpacing.xs) {
            TextField(scopeAllMeetings || meeting == nil ? "Ask across all meetings…" : "Ask about this meeting…",
                      text: $draftQuestion)
                .textFieldStyle(.plain)
                .font(METypography.transcriptBody)
                .onSubmit { send(draftQuestion) }

            Button {
                send(draftQuestion)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                     ? MEColors.textTertiary : MEColors.accent)
            }
            .buttonStyle(.plain)
            .disabled(draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MERadius.md, style: .continuous)
                .strokeBorder(MEColors.borderSubtle, lineWidth: 1)
        )
        .padding(.horizontal, MESpacing.sm)
        .padding(.vertical, 10)
        .background(embeddedInInspector ? MEColors.panel : MEColors.canvas)
    }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.sendChatMessage(trimmed, meetingID: meeting?.id, scopeAllMeetings: scopeAllMeetings)
        draftQuestion = ""
    }
}
