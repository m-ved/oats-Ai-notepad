import SwiftUI

/// Screen 14 — Compact In-App Meeting Detection Suggestion Banner.
/// Renders inside the isolated preview without sending macOS system notifications or inspecting other apps.
struct MeetingDetectionBannerView: View {
    @EnvironmentObject private var store: WorkspaceStore
    let suggestion: MeetingDetectionSuggestion

    var body: some View {
        HStack(spacing: MESpacing.sm) {
            ZStack {
                Circle()
                    .fill(suggestion.isWarning ? MEColors.warningSoft : MEColors.accentSoft)
                    .frame(width: 30, height: 30)
                Image(systemName: suggestion.isWarning ? "exclamationmark.triangle" : "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(suggestion.isWarning ? MEColors.warning : MEColors.accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title)
                    .font(METypography.controlLabel)
                    .foregroundStyle(MEColors.textPrimary)
                    .lineLimit(1)
                Text(suggestion.subtitle)
                    .font(METypography.metadata)
                    .foregroundStyle(MEColors.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: MESpacing.sm)

            HStack(spacing: MESpacing.xs) {
                if let secondary = suggestion.secondaryActionLabel {
                    MESecondaryButton(title: secondary) {
                        if suggestion.scenario == .missingMicPermission || secondary == "Dismiss" {
                            store.dismissDetectionBanner()
                        } else if secondary == "Record notes only" {
                            store.dismissDetectionBanner()
                            store.createNewNote(startRecording: false, title: "Quick Meeting Notes")
                        } else {
                            store.selectedSettingsCategory = .audio
                            store.isSettingsPresented = true
                            store.dismissDetectionBanner()
                        }
                    }
                }

                MEPrimaryButton(title: suggestion.primaryActionLabel) {
                    if suggestion.scenario == .modelUnavailable {
                        store.selectedSettingsCategory = .models
                        store.isSettingsPresented = true
                    } else if suggestion.scenario == .missingMicPermission {
                        store.selectedSettingsCategory = .privacy
                        store.isSettingsPresented = true
                    } else {
                        store.openMeeting(MockMeetingsCatalog.activeMeetingID)
                        store.startSimulatedRecording(for: MockMeetingsCatalog.activeMeetingID)
                    }
                    store.dismissDetectionBanner()
                }

                MEIconButton(systemImage: "xmark", helpText: "Dismiss notification") {
                    store.dismissDetectionBanner()
                }
            }
        }
        .padding(.horizontal, MESpacing.md)
        .padding(.vertical, 10)
        .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MERadius.md, style: .continuous)
                .strokeBorder(suggestion.isWarning ? MEColors.warning.opacity(0.35) : MEColors.borderStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 12, y: 4)
    }
}
