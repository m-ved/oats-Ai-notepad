import SwiftUI

/// Screen 09 — Native macOS Grouped Preferences Experience.
/// Strictly isolated in-memory preview state — never modifies macOS defaults or production settings.
struct SettingsView: View {
    @EnvironmentObject private var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeleteLocalData = false

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
            Divider().overlay(MEColors.borderSubtle)
            VStack(spacing: 0) {
                HStack {
                    Text(store.selectedSettingsCategory.rawValue)
                        .font(METypography.sectionHeading)
                        .foregroundStyle(MEColors.textPrimary)
                    Spacer()
                    METagPill(text: "Isolated Preview Settings", systemImage: "lock")
                    MEIconButton(systemImage: "xmark", helpText: "Close Settings") {
                        dismiss()
                    }
                }
                .padding(.horizontal, MESpacing.xl)
                .padding(.vertical, 14)
                .background(MEColors.canvas)

                Divider().overlay(MEColors.borderSubtle)

                if store.selectedSettingsCategory == .models {
                    ModelManagerView()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: MESpacing.xl) {
                            switch store.selectedSettingsCategory {
                            case .general: generalPane
                            case .audio: audioPane
                            case .transcription: transcriptionPane
                            case .models: EmptyView()
                            case .privacy: privacyPane
                            case .advanced: advancedPane
                            case .about: aboutPane
                            }
                        }
                        .padding(MESpacing.xl)
                        .frame(maxWidth: 640, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MEColors.canvas)
                }
            }
        }
        .frame(minWidth: 820, minHeight: 580)
        .background(MEColors.canvas)
        .confirmationDialog("Delete all preview local data?", isPresented: $confirmDeleteLocalData, titleVisibility: .visible) {
            Button("Simulate local wipe", role: .destructive) {
                store.showToast("Preview simulation only — no files on disk were modified")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In the production application, this deletes local recordings and transcripts from Application Support.")
        }
    }

    private var settingsSidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                MEBrandMark(size: 20)
                Text("Preferences")
                    .font(METypography.subheading)
                    .foregroundStyle(MEColors.textPrimary)
            }
            .padding(.horizontal, MESpacing.sm)
            .padding(.top, MESpacing.md)
            .padding(.bottom, MESpacing.sm)

            ForEach(SettingsCategory.allCases) { category in
                let active = store.selectedSettingsCategory == category
                Button {
                    store.selectedSettingsCategory = category
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: category.symbol)
                            .font(.system(size: 13))
                            .foregroundStyle(active ? MEColors.accent : MEColors.textSecondary)
                            .frame(width: 18)
                        Text(category.rawValue)
                            .font(active ? METypography.sidebarItemSelected : METypography.sidebarItem)
                            .foregroundStyle(active ? MEColors.textPrimary : MEColors.textSecondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(active ? MEColors.selected : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, MESpacing.xs)
        .frame(width: 196)
        .background(MEColors.sidebar)
    }

    // MARK: - General
    private var generalPane: some View {
        VStack(alignment: .leading, spacing: MESpacing.lg) {
            settingsGroup("Appearance") {
                settingsRow("Theme", subtitle: "Adapts warm paper light mode and warm charcoal dark mode") {
                    Picker("Theme", selection: $store.settings.appearance) {
                        ForEach(AppearancePreference.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }

            settingsGroup("Behavior") {
                settingsToggle("Launch at login (preview)", subtitle: "Keep Oats AI-Notepad quietly available in the menu bar", isOn: $store.settings.launchAtLoginPreview)
                Divider().overlay(MEColors.borderSubtle)
                settingsToggle("Open meeting notes automatically on capture", subtitle: "Bring your active notepad forward when a recording begins", isOn: $store.settings.autoOpenNotesOnMeetingStart)
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Interface language", subtitle: "Menus, labels, and system messaging") {
                    Picker("", selection: $store.settings.interfaceLanguage) {
                        Text("English").tag("English")
                        Text("Hindi (Preview)").tag("Hindi (Preview)")
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
            }

            settingsGroup("Keyboard shortcuts") {
                shortcutRow("New blank note", keys: "⌘ N")
                Divider().overlay(MEColors.borderSubtle)
                shortcutRow("Command palette & search", keys: "⌘ K")
                Divider().overlay(MEColors.borderSubtle)
                shortcutRow("Search workspace", keys: "⌘ F")
                Divider().overlay(MEColors.borderSubtle)
                shortcutRow("Preferences", keys: "⌘ ,")
                Divider().overlay(MEColors.borderSubtle)
                shortcutRow("Dismiss overlays", keys: "Esc")
            }
        }
    }

    // MARK: - Audio
    private var audioPane: some View {
        VStack(alignment: .leading, spacing: MESpacing.lg) {
            settingsGroup("Simulated audio sources") {
                settingsRow("Microphone", subtitle: "Bluetooth headsets use input-only AUHAL to protect playback") {
                    Picker("", selection: $store.selectedMicrophoneName) {
                        ForEach(store.availableMicrophones, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Application audio", subtitle: "Explicitly scoped to one meeting app — never global capture") {
                    Picker("", selection: $store.selectedApplicationName) {
                        ForEach(store.availableApplications, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }
            }

            settingsGroup("Recording & retention") {
                settingsToggle("Retain local audio archives", subtitle: "Keep 16 kHz mono WAV recordings on this Mac for replay", isOn: $store.settings.retainLocalAudio)
                Divider().overlay(MEColors.borderSubtle)
                settingsToggle("Suggest notes when a meeting starts (preview)", subtitle: "Shows a quiet local banner — never joins calls as a bot", isOn: $store.settings.autoDetectMeetingsPreview)
            }
        }
    }

    // MARK: - Transcription
    private var transcriptionPane: some View {
        VStack(alignment: .leading, spacing: MESpacing.lg) {
            settingsGroup("Model & language") {
                settingsRow("Default local model", subtitle: "Switch or import models offline in AI Models") {
                    HStack(spacing: 8) {
                        Text(store.selectedModel?.name ?? "None selected")
                            .font(METypography.metadataMedium)
                            .foregroundStyle(MEColors.textPrimary)
                        MESecondaryButton(title: "Manage…") {
                            store.selectedSettingsCategory = .models
                        }
                    }
                }
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Transcription language", subtitle: "Supports English, Indian English, Hindi, and Hinglish") {
                    Picker("", selection: $store.settings.transcriptionLanguage) {
                        Text("Auto-detect (English / Hindi / Hinglish)").tag("Auto-detect (English / Hindi / Hinglish)")
                        Text("English only").tag("English only")
                        Text("Hindi (Devanagari)").tag("Hindi (Devanagari)")
                        Text("Hinglish (Latin + Hindi)").tag("Hinglish (Latin + Hindi)")
                    }
                    .labelsHidden()
                    .frame(width: 250)
                }
                Divider().overlay(MEColors.borderSubtle)
                settingsToggle("Automatic language detection", subtitle: "Detect spoken language per segment locally", isOn: $store.settings.autoLanguageDetection)
            }

            settingsGroup("Live transcript display") {
                settingsToggle("Show transcript drawer during active meetings", subtitle: "Keep collapsed if you prefer a distraction-free notepad", isOn: $store.settings.showLiveTranscriptDuringMeeting)
                Divider().overlay(MEColors.borderSubtle)
                settingsToggle("Show timestamps in transcript", subtitle: "Display mm:ss anchors on every spoken entry", isOn: $store.settings.showTimestampsInTranscript)
                Divider().overlay(MEColors.borderSubtle)
                settingsToggle("Show Mic / App channel badges", subtitle: "Distinguish microphone and application audio origin", isOn: $store.settings.showSourceChannelTags)
            }
        }
    }

    // MARK: - Privacy
    private var privacyPane: some View {
        VStack(alignment: .leading, spacing: MESpacing.lg) {
            settingsGroup("Offline & local-first guarantees") {
                VStack(alignment: .leading, spacing: 8) {
                    privacyBullet("Zero cloud audio transmission — audio stays in local RAM and optional local folders.")
                    privacyBullet("No account, no API keys, no telemetry, and no mandatory internet connection.")
                    privacyBullet("Session-only speaker attribution — zero persistent biometric voiceprints.")
                }
                .padding(.vertical, 4)
            }

            settingsGroup("Consent & local ownership") {
                settingsToggle("Require explicit recording consent before capture", subtitle: "Confirms participant consent prior to activating microphone and app tap", isOn: $store.settings.consentReminderBeforeCapture)
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Export personal data (preview)", subtitle: "Download all local notes and transcripts as Markdown + JSON") {
                    MESecondaryButton(title: "Export preview…", systemImage: "square.and.arrow.up") {
                        store.showToast("Export preview prepared (zero disk writes)")
                    }
                }
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Delete local preview data", subtitle: "Preview confirmation flow for removing local archives") {
                    MESecondaryButton(title: "Delete local data…", systemImage: "trash", tint: MEColors.recording) {
                        confirmDeleteLocalData = true
                    }
                }
            }
        }
    }

    // MARK: - Advanced
    private var advancedPane: some View {
        VStack(alignment: .leading, spacing: MESpacing.lg) {
            settingsGroup("Hardware & performance profile") {
                settingsRow("Processing profile", subtitle: "Automatically detected from unified memory; manual override supported") {
                    Picker("", selection: $store.settings.activePerformanceProfile) {
                        ForEach(ModelPerformanceTier.allCases) { tier in
                            Text(tier.rawValue).tag(tier)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Detected hardware (preview)", subtitle: "Never hardcoded to chip branding strings") {
                    Text(store.hardwareSummary)
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                }
            }

            settingsGroup("Diagnostics & experiments") {
                settingsToggle("Enable verbose audio route logging (preview)", subtitle: "Inspect Core Audio format negotiations in session diagnostics", isOn: $store.settings.diagnosticLoggingPreview)
                Divider().overlay(MEColors.borderSubtle)
                settingsToggle("Hinglish Romanized script cleanup (experimental)", subtitle: "Preview preference for smoother Hindi-English code-switched transcripts", isOn: $store.settings.experimentalHinglishNormalization)
                Divider().overlay(MEColors.borderSubtle)
                settingsRow("Meeting detection banners (preview)", subtitle: "Trigger any notification state inside the UI preview") {
                    Menu("Preview banner…") {
                        ForEach(DetectionBannerScenario.allCases) { scenario in
                            Button(scenario.rawValue) {
                                store.showDetectionBanner(scenario)
                                dismiss()
                            }
                        }
                    }
                    .frame(width: 170)
                }
            }
        }
    }

    // MARK: - About
    private var aboutPane: some View {
        VStack(alignment: .leading, spacing: MESpacing.lg) {
            HStack(spacing: MESpacing.md) {
                MEBrandMark(size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Oats AI-Notepad UI Preview")
                        .font(METypography.sectionHeading)
                        .foregroundStyle(MEColors.textPrimary)
                    Text("Version 0.1.0-preview · Isolated SwiftUI Prototype (local.meetingengine.uipreview)")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                }
            }

            settingsGroup("Open-source information") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Oats AI-Notepad is an open-source, 100% offline-first macOS meeting assistant built natively for Apple Silicon in Swift and SwiftUI.")
                        .font(METypography.rowPreview)
                        .foregroundStyle(MEColors.textPrimary)
                    Text("License: MIT. Third-party dependencies and model weights retain their respective licenses.")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                    Text("Acknowledgments: Designed around pluggable local open-source ASR providers including WhisperKit (MIT), FluidAudio/Parakeet, MLX Swift Qwen3-ASR, whisper.cpp, and Moonshine.")
                        .font(METypography.metadata)
                        .foregroundStyle(MEColors.textSecondary)
                }
            }
        }
    }

    // MARK: - Group Helpers

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MESpacing.xs) {
            Text(title.uppercased())
                .font(METypography.sidebarSection)
                .foregroundStyle(MEColors.textTertiary)
                .tracking(0.5)
            VStack(alignment: .leading, spacing: MESpacing.sm) {
                content()
            }
            .padding(MESpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MEColors.elevated, in: RoundedRectangle(cornerRadius: MERadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MERadius.md, style: .continuous).strokeBorder(MEColors.borderSubtle, lineWidth: 1))
        }
    }

    private func settingsRow<Control: View>(_ title: String, subtitle: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: MESpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(METypography.controlLabel).foregroundStyle(MEColors.textPrimary)
                Text(subtitle).font(METypography.micro).foregroundStyle(MEColors.textSecondary)
            }
            Spacer()
            control()
        }
    }

    private func settingsToggle(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: MESpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(METypography.controlLabel).foregroundStyle(MEColors.textPrimary)
                Text(subtitle).font(METypography.micro).foregroundStyle(MEColors.textSecondary)
            }
            Spacer(minLength: MESpacing.md)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(MEColors.accent)
        }
    }

    private func shortcutRow(_ title: String, keys: String) -> some View {
        HStack {
            Text(title).font(METypography.controlLabel).foregroundStyle(MEColors.textPrimary)
            Spacer()
            MEShortcutBadge(keys: keys)
        }
    }

    private func privacyBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(MEColors.accent)
                .padding(.top, 2)
            Text(text).font(METypography.rowPreview).foregroundStyle(MEColors.textPrimary)
        }
    }
}
