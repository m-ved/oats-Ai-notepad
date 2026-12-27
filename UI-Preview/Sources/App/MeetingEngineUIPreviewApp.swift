import AppKit
import SwiftUI

/// Isolated entry point for MeetingEngine UI Preview (local.meetingengine.uipreview).
/// Strictly decoupled from the production MeetingEngine application, audio engine,
/// transcription models, and user preferences.
@main
@MainActor
struct MeetingEngineUIPreviewApp: App {
    @StateObject private var store = WorkspaceStore()
    @Environment(\.openWindow) private var openWindow

    init() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--export-screenshots"), args.indices.contains(idx + 1) {
            let outputDir = args[idx + 1]
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let code = ScreenshotExporter.exportAll(to: outputDir)
            exit(code)
        }
    }

    var body: some Scene {
        Window("oats-Ai notepad UI Preview", id: "preview-workspace") {
            RootWorkspaceView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
                .onAppear {
                    applyOptionalPreviewLaunchScenario()
                }
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Blank Note") {
                    store.createNewNote(startRecording: false)
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Start New Meeting (Simulated)") {
                    store.createNewNote(startRecording: true, title: "New Meeting Notes")
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            CommandGroup(after: .textEditing) {
                Button("Command Palette") {
                    store.isCommandPalettePresented.toggle()
                }
                .keyboardShortcut("k", modifiers: [.command])

                Button("Search Meetings") {
                    store.isCommandPalettePresented = true
                }
                .keyboardShortcut("f", modifiers: [.command])

                Divider()

                Button("Bold Selection Marker") {
                    if let id = store.selectedMeetingID, let current = store.selectedMeeting?.userNotes {
                        store.updateMeetingNotes(id, newText: current + " **bold**")
                    }
                }
                .keyboardShortcut("b", modifiers: [.command])

                Button("Italic Selection Marker") {
                    if let id = store.selectedMeetingID, let current = store.selectedMeeting?.userNotes {
                        store.updateMeetingNotes(id, newText: current + " *italic*")
                    }
                }
                .keyboardShortcut("i", modifiers: [.command])
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    store.isSettingsPresented = true
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
        }

        // Distinct Menu Bar Extra for the UI Preview (distinct icon + title from production app)
        MenuBarExtra {
            MenuBarPreviewView {
                openWindow(id: "preview-workspace")
                NSApp.activate(ignoringOtherApps: true)
            }
            .environmentObject(store)
            .preferredColorScheme(store.preferredColorScheme)
        } label: {
            Image(systemName: "doc.text.magnifyingglass")
                .accessibilityLabel("oats-Ai notepad UI Preview")
        }
        .menuBarExtraStyle(.window)
    }

    private func applyOptionalPreviewLaunchScenario() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--dark") {
            store.settings.appearance = .dark
        } else if args.contains("--light") {
            store.settings.appearance = .light
        }
        if let idx = args.firstIndex(of: "--screen"), args.indices.contains(idx + 1) {
            let screen = args[idx + 1]
            switch screen {
            case "home":
                store.navigateToDestination(.home)
            case "active":
                store.openMeeting(MockMeetingsCatalog.activeMeetingID)
                store.rightPanelMode = .transcript
            case "completed":
                store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .enhanced)
                store.rightPanelMode = .none
            case "compare":
                store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .compare)
                store.rightPanelMode = .none
            case "transcript":
                store.openMeeting(MockMeetingsCatalog.hinglishSprintID, preferredTab: .transcript)
                store.rightPanelMode = .none
            case "chat":
                store.openMeeting(MockMeetingsCatalog.designReviewID, preferredTab: .enhanced)
                store.rightPanelMode = .chat
                store.sendChatMessage("What did Sarah say about the deadline?", meetingID: MockMeetingsCatalog.designReviewID, scopeAllMeetings: false)
            case "palette":
                store.navigateToDestination(.home)
                store.isCommandPalettePresented = true
            case "settings":
                store.selectedSettingsCategory = .general
                store.isSettingsPresented = true
            case "models":
                store.selectedSettingsCategory = .models
                store.isSettingsPresented = true
            case "onboarding":
                store.isOnboardingPresented = true
            case "pill":
                store.openMeeting(MockMeetingsCatalog.activeMeetingID)
                store.isFloatingPillVisible = true
                store.isFloatingPillExpanded = true
            case "calendar":
                store.navigateToDestination(.calendar)
            default:
                break
            }
        }
    }
}
