import SwiftUI

/// Screen 11 — Focused 6-Step First-Launch Onboarding Flow.
/// Zero mandatory account creation, zero OS permission prompts requested in preview.
struct OnboardingView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var step: Int = 1
    private let totalSteps = 6

    var body: some View {
        VStack(spacing: 0) {
            // Top progress bar
            HStack(spacing: MESpacing.sm) {
                HStack(spacing: 5) {
                    ForEach(1...totalSteps, id: \.self) { idx in
                        Capsule()
                            .fill(idx <= step ? MEColors.accent : MEColors.borderSubtle)
                            .frame(width: idx == step ? 28 : 16, height: 4)
                    }
                }
                Spacer()
                Text("Step \(step) of \(totalSteps)")
                    .font(METypography.micro)
                    .foregroundStyle(MEColors.textTertiary)
                Button("Skip") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(METypography.metadataMedium)
                .foregroundStyle(MEColors.textSecondary)
            }
            .padding(.horizontal, MESpacing.xl)
            .padding(.top, MESpacing.lg)
            .padding(.bottom, MESpacing.md)

            Divider().overlay(MEColors.borderSubtle)

            // Step content
            VStack(alignment: .leading, spacing: MESpacing.lg) {
                switch step {
                case 1: welcomeStep
                case 2: privacyStep
                case 3: modelSelectionStep
                case 4: permissionsExplainerStep
                case 5: sampleMeetingStep
                default: readyStep
                }
            }
            .padding(MESpacing.xxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider().overlay(MEColors.borderSubtle)

            // Bottom navigation
            HStack {
                if step > 1 {
                    MESecondaryButton(title: "Back") {
                        step = max(1, step - 1)
                    }
                }
                Spacer()
                if step < totalSteps {
                    MEPrimaryButton(title: "Continue", trailingImage: "arrow.right") {
                        step = min(totalSteps, step + 1)
                    }
                } else {
                    MEPrimaryButton(title: "Enter workspace", systemImage: "checkmark") {
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, MESpacing.xl)
            .padding(.vertical, MESpacing.md)
            .background(MEColors.panel)
        }
        .frame(width: 640, height: 520)
        .background(MEColors.canvas)
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            MEBrandMark(size: 48)
            Text("Welcome to Oats AI-Notepad")
                .font(METypography.meetingTitle)
                .foregroundStyle(MEColors.textPrimary)
            Text("A calm, open-source macOS notebook for your meetings. Jot rough notes while you talk — Oats AI-Notepad weaves them with private on-device transcripts after every call.")
                .font(METypography.editorBody)
                .foregroundStyle(MEColors.textSecondary)
                .lineSpacing(5)

            VStack(alignment: .leading, spacing: MESpacing.sm) {
                onboardingFeature("doc.text", "Note-first writing experience", "Type quick bullets naturally without staring at a wall of live captions.")
                onboardingFeature("waveform", "No meeting bots", "Captures your microphone and chosen app audio cleanly on Apple Silicon.")
                onboardingFeature("lock.shield", "No account required", "Start taking notes immediately — zero sign-in walls or cloud subscriptions.")
            }
            .padding(.top, MESpacing.xs)
        }
    }

    private var privacyStep: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            METagPill(text: "100% On-Device", systemImage: "lock.shield", tint: MEColors.accent, background: MEColors.accentSoft)
            Text("Built for complete local privacy")
                .font(METypography.pageTitle)
                .foregroundStyle(MEColors.textPrimary)
            Text("Everything happens on your Mac's Apple Silicon — even with Wi-Fi turned completely off.")
                .font(METypography.editorBody)
                .foregroundStyle(MEColors.textSecondary)

            VStack(alignment: .leading, spacing: MESpacing.sm) {
                onboardingFeature("wifi.slash", "Works fully offline", "Import local model files or use installed models without an internet connection.")
                onboardingFeature("eye.slash", "Zero telemetry or cloud uploads", "Your recordings, transcripts, and notes never leave this computer.")
                onboardingFeature("trash", "You own every file", "Standard local folders and Markdown exports you can delete anytime.")
            }
            .padding(.top, MESpacing.xs)
        }
    }

    private var modelSelectionStep: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            Text("Choose your local transcription model")
                .font(METypography.pageTitle)
                .foregroundStyle(MEColors.textPrimary)
            Text("Pick a profile that matches your Mac's memory. You can switch or import local models offline anytime in Settings.")
                .font(METypography.rowPreview)
                .foregroundStyle(MEColors.textSecondary)

            VStack(spacing: MESpacing.xs) {
                ForEach(store.models.prefix(3)) { model in
                    let active = store.selectedModelID == model.id
                    Button {
                        if case .installed = model.installState {
                            store.selectModel(id: model.id)
                        } else {
                            store.simulateDownloadModel(id: model.id)
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(model.name)
                                        .font(METypography.subheading)
                                        .foregroundStyle(MEColors.textPrimary)
                                    METagPill(text: model.tier.rawValue, tint: MEColors.accent, background: MEColors.accentSoft)
                                }
                                Text("\(model.sizeDescription) · \(model.memoryRequirement) · \(model.compatibilityNote)")
                                    .font(METypography.metadata)
                                    .foregroundStyle(MEColors.textSecondary)
                            }
                            Spacer()
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(active ? MEColors.accent : MEColors.textTertiary)
                        }
                        .padding(MESpacing.sm)
                        .background(active ? MEColors.aiSurface : MEColors.elevated,
                                    in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous)
                            .strokeBorder(active ? MEColors.aiBorder : MEColors.borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var permissionsExplainerStep: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            Text("Minimal macOS audio permissions")
                .font(METypography.pageTitle)
                .foregroundStyle(MEColors.textPrimary)
            Text("Oats AI-Notepad asks only for the exact permissions needed when you explicitly start a recording.")
                .font(METypography.rowPreview)
                .foregroundStyle(MEColors.textSecondary)

            VStack(spacing: MESpacing.sm) {
                permissionCard(
                    symbol: "mic",
                    title: "Microphone access",
                    detail: "Captures your voice cleanly on built-in mics, AirPods, Bluetooth headsets, or USB mics.",
                    badge: "Requested on Start"
                )
                permissionCard(
                    symbol: "speaker.wave.2",
                    title: "System Audio Recording (single selected app)",
                    detail: "Captures audio strictly from the meeting application you choose — never your screen or unrelated apps.",
                    badge: "Requested on Start"
                )
            }

            Text("Preview note: This isolated UI prototype never requests real macOS permissions.")
                .font(METypography.micro)
                .foregroundStyle(MEColors.textTertiary)
        }
    }

    private var sampleMeetingStep: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            Text("How your rough notes become clear summaries")
                .font(METypography.pageTitle)
                .foregroundStyle(MEColors.textPrimary)
            Text("Write short fragments during a call. Afterward, compare your original words alongside locally enhanced notes with timestamp citations.")
                .font(METypography.rowPreview)
                .foregroundStyle(MEColors.textSecondary)

            HStack(alignment: .top, spacing: MESpacing.sm) {
                VStack(alignment: .leading, spacing: 6) {
                    METagPill(text: "Your rough notes")
                    Text("- Warm paper canvas feels calm\n- Lock tokens Thu\n- Dark mode contrast Fri 4 PM")
                        .font(METypography.rowPreview)
                        .foregroundStyle(MEColors.textSecondary)
                        .lineSpacing(4)
                }
                .padding(MESpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))

                VStack(alignment: .leading, spacing: 6) {
                    METagPill(text: "Enhanced locally", tint: MEColors.accent, background: MEColors.accentSoft)
                    Text("• Approved warm paper light aesthetic\n• Decision: Lock layout tokens by Thursday afternoon [03:55 · Sarah]\n• Action: Dark mode contrast audit by Friday 4 PM")
                        .font(METypography.rowPreview)
                        .foregroundStyle(MEColors.textPrimary)
                        .lineSpacing(4)
                }
                .padding(MESpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MEColors.aiSurface, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.aiBorder, lineWidth: 1))
            }
        }
    }

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: MESpacing.md) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(MEColors.accent)
            Text("You're ready to explore")
                .font(METypography.meetingTitle)
                .foregroundStyle(MEColors.textPrimary)
            Text("We've loaded 32 realistic sample meetings across Product, Engineering, Research, Interviews, and Clients — including English, Hindi, and Hinglish transcripts. Press ⌘K anytime to jump anywhere.")
                .font(METypography.editorBody)
                .foregroundStyle(MEColors.textSecondary)
                .lineSpacing(5)
        }
    }

    private func onboardingFeature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: MESpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(MEColors.accent)
                .frame(width: 24)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(METypography.subheading).foregroundStyle(MEColors.textPrimary)
                Text(detail).font(METypography.rowPreview).foregroundStyle(MEColors.textSecondary)
            }
        }
    }

    private func permissionCard(symbol: String, title: String, detail: String, badge: String) -> some View {
        HStack(alignment: .top, spacing: MESpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .foregroundStyle(MEColors.accent)
                .frame(width: 32, height: 32)
                .background(MEColors.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(METypography.subheading).foregroundStyle(MEColors.textPrimary)
                    Spacer()
                    METagPill(text: badge)
                }
                Text(detail).font(METypography.rowPreview).foregroundStyle(MEColors.textSecondary)
            }
        }
        .padding(MESpacing.md)
        .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
    }
}
