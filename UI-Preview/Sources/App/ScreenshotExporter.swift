import AppKit
import SwiftUI

/// Isolated offscreen AppKit/SwiftUI renderer for visual QA of all 14 preview screens
/// across Light Mode, Dark Mode, and multiple macOS window sizes.
/// Invoked only when passing `--export-screenshots <dir>` to `MeetingEngine UI Preview`.
@MainActor
enum ScreenshotExporter {
    static func exportAll(to directoryPath: String) -> Int32 {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            fputs("Failed to create screenshots directory: \(error)\n", stderr)
            return 1
        }

        // Capture every required screen in Light Mode, Dark Mode, and responsive sizes.
        captureWorkspace(name: "01_home_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.navigateToDestination(.home)
        }

        captureWorkspace(name: "02_active_meeting_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.activeMeetingID)
            store.rightPanelMode = .transcript
        }

        captureWorkspace(name: "03_live_transcript_hinglish.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.hinglishSprintID, preferredTab: .transcript)
            store.rightPanelMode = .none
        }

        captureWorkspace(name: "04_completed_enhanced_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .enhanced)
            store.rightPanelMode = .none
        }

        captureWorkspace(name: "04b_completed_compare_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .compare)
            store.rightPanelMode = .none
        }

        captureWorkspace(name: "05_meeting_chat_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .enhanced)
            store.rightPanelMode = .chat
            store.sendChatMessage("What did Sarah say about the deadline?",
                                  meetingID: MockMeetingsCatalog.designReviewID,
                                  scopeAllMeetings: false)
        }

        captureWorkspace(name: "06_command_palette_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.navigateToDestination(.home)
            store.isCommandPalettePresented = true
        }

        captureWorkspace(name: "07_calendar_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.navigateToDestination(.calendar)
        }

        captureWorkspace(name: "08_folders_engineering_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.navigateToDestination(.folder(MockParticipantsAndFolders.engineeringFolderID))
        }

        // Modal & chrome screens rendered cleanly at full resolution
        captureStandalone(name: "09_settings_general_light.png", size: CGSize(width: 960, height: 680), dark: false, to: dirURL) { store in
            store.selectedSettingsCategory = .general
            return AnyView(SettingsView().environmentObject(store))
        }

        captureStandalone(name: "10_model_manager_light.png", size: CGSize(width: 1020, height: 820), dark: false, to: dirURL) { store in
            store.selectedSettingsCategory = .models
            return AnyView(SettingsView().environmentObject(store))
        }

        captureStandalone(name: "11_onboarding_light.png", size: CGSize(width: 720, height: 580), dark: false, to: dirURL) { store in
            return AnyView(
                ZStack {
                    MEColors.sidebar
                    OnboardingView()
                        .environmentObject(store)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(MEColors.borderStrong, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.16), radius: 24, y: 8)
                }
            )
        }

        captureWorkspace(name: "12_floating_controls_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.activeMeetingID)
            store.rightPanelMode = .none
            store.isFloatingPillVisible = true
            store.isFloatingPillExpanded = true
        }

        captureStandalone(name: "13_menubar_dropdown_light.png", size: CGSize(width: 350, height: 470), dark: false, to: dirURL) { store in
            return AnyView(
                ZStack {
                    MEColors.sidebar
                    MenuBarPreviewView(onOpenMainWindow: {})
                        .environmentObject(store)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MEColors.borderStrong, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.14), radius: 16, y: 6)
                }
            )
        }

        captureWorkspace(name: "14_detection_banner_light.png", size: CGSize(width: 1440, height: 900), dark: false, to: dirURL) { store in
            store.navigateToDestination(.home)
            store.showDetectionBanner(.calendarStarting)
        }

        // Dark mode & responsive window sizes
        captureWorkspace(name: "15_home_dark.png", size: CGSize(width: 1440, height: 900), dark: true, to: dirURL) { store in
            store.navigateToDestination(.home)
        }

        captureWorkspace(name: "16_completed_transcript_dark.png", size: CGSize(width: 1440, height: 900), dark: true, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .enhanced)
            store.rightPanelMode = .transcript
            store.highlightedTranscriptEntryID = MockTranscripts.designReviewDeadlineID
        }

        captureWorkspace(name: "17_responsive_1280x800_light.png", size: CGSize(width: 1280, height: 800), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.activeMeetingID)
            store.rightPanelMode = .transcript
        }

        captureWorkspace(name: "18_model_manager_dark.png", size: CGSize(width: 1020, height: 820), dark: true, to: dirURL) { store in
            store.selectedSettingsCategory = .models
        } customRoot: { store in
            AnyView(SettingsView().environmentObject(store))
        }

        captureWorkspace(name: "19_responsive_1512x982_dark.png", size: CGSize(width: 1512, height: 982), dark: true, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.activeMeetingID)
            store.rightPanelMode = .transcript
        }

        captureWorkspace(name: "20_responsive_1728x1117_light.png", size: CGSize(width: 1728, height: 1117), dark: false, to: dirURL) { store in
            store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .compare)
            store.rightPanelMode = .none
        }

        return 0
    }

    private static func captureWorkspace(name: String,
                                         size: CGSize,
                                         dark: Bool,
                                         to directory: URL,
                                         configure: (WorkspaceStore) -> Void,
                                         customRoot: ((WorkspaceStore) -> AnyView)? = nil) {
        let store = WorkspaceStore()
        store.settings.appearance = dark ? .dark : .light
        configure(store)
        let content = customRoot?(store) ?? AnyView(RootWorkspaceView().environmentObject(store))
        renderView(content.preferredColorScheme(dark ? .dark : .light),
                   size: size,
                   dark: dark,
                   outputURL: directory.appendingPathComponent(name))
    }

    private static func captureStandalone(name: String,
                                          size: CGSize,
                                          dark: Bool,
                                          to directory: URL,
                                          build: (WorkspaceStore) -> AnyView) {
        let store = WorkspaceStore()
        store.settings.appearance = dark ? .dark : .light
        let content = build(store)
        renderView(content.preferredColorScheme(dark ? .dark : .light),
                   size: size,
                   dark: dark,
                   outputURL: directory.appendingPathComponent(name))
    }

    private static func renderView<V: View>(_ view: V, size: CGSize, dark: Bool, outputURL: URL) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = true
        window.backgroundColor = dark ? NSColor(srgbRed: 0.082, green: 0.082, blue: 0.075, alpha: 1)
                                      : NSColor(srgbRed: 0.980, green: 0.976, blue: 0.961, alpha: 1)

        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.setContentSize(size)
        window.orderBack(nil)

        // Allow SwiftUI layout & Async state updates to settle cleanly.
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let bounds = hosting.bounds
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) else {
            fputs("Failed to allocate bitmap rep for \(outputURL.lastPathComponent)\n", stderr)
            window.close()
            return
        }
        hosting.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            do {
                try png.write(to: outputURL, options: .atomic)
                print("CAPTURED \(outputURL.lastPathComponent) (\(Int(size.width))x\(Int(size.height)))")
            } catch {
                fputs("Failed writing \(outputURL.lastPathComponent): \(error)\n", stderr)
            }
        }
        window.orderOut(nil)
        window.close()
    }
}
