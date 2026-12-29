import SwiftUI

@MainActor
final class RecordingControlsPanel {
    static let shared = RecordingControlsPanel()
    private var panel: NSPanel?
    func show(_ session: SessionController) {
        if let panel { panel.orderFrontRegardless(); return }
        let window = makePanel(session)
        window.center()
        window.orderFrontRegardless()
        panel = window
    }

    func makePanel(_ session: SessionController) -> NSPanel {
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 130),
                             styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
                             backing: .buffered, defer: false)
        window.title = "Meeting controls"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: RecordingStrip(session: session, compact: true))
        return window
    }
}

struct RecordingStrip: View {
    @ObservedObject var session: SessionController
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(session.finalizingTranscript ? "Finalizing transcript" : session.phase.rawValue,
                      systemImage: session.phase == .recording ? "record.circle.fill" : "waveform")
                    .foregroundStyle(session.phase == .recording ? MEColors.recording : MEColors.accent)
                Spacer()
                StripTime(clock: session.clock)
                if !compact {
                    Button("Float controls", systemImage: "macwindow.on.rectangle") { RecordingControlsPanel.shared.show(session) }
                }
                if compact {
                    if session.phase == .recording { Button("Pause") { session.pause() } }
                    if session.phase.canResume { Button("Resume") { session.resume() } }
                    if !session.phase.canStart && session.phase != .stopping { Button("Stop") { session.stop() } }
                }
            }
            if compact { MeetingLevels(live: session.live) }
            else if !session.phase.canStart {
                HStack(spacing: 14) {
                    RecognitionStatus(workspace: session.transcript)
                    Label(session.keepCurrentTranscript ? "Retain transcript" : "Transcript in memory", systemImage: "text.bubble")
                    if session.directory != nil { Label("Saving audio", systemImage: "externaldrive") }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).background(MEColors.panel)
    }
}

private struct RecognitionStatus: View {
    @ObservedObject var workspace: TranscriptWorkspace
    var body: some View {
        let status = workspace.finishing ? "Finalizing speech" : workspace.transcriptionPaused ? "Transcription paused" :
            workspace.active ? "Local transcription" : workspace.loading ? "Preparing model" : "Audio capture"
        Label(status, systemImage: "cpu")
    }
}

private struct StripTime: View {
    @ObservedObject var clock: ElapsedClock
    var body: some View { Text(clock.formatted).monospacedDigit().foregroundStyle(.secondary) }
}

struct LocalOnboarding: View {
    let finish: () -> Void
    let models: () -> Void
    @ViewState private var step = 0
    private let entries = [
        ("square.and.pencil", "Your meeting notebook", "Write a note at any time. Notes save on this Mac as you type."),
        ("externaldrive", "Choose a local model", "Transcription is optional. Import a compatible model and its tokenizer from disk when you are ready."),
        ("mic", "Choose what to capture", "Select a microphone and one application. macOS may ask for microphone and system audio access when you explicitly start."),
        ("lock.shield", "Decide what to keep", "Confirm participant consent for each capture. Saving raw audio and retaining transcript text are separate choices."),
        ("arrow.counterclockwise", "Return to your work", "Interrupted drafts appear in Recovery. Deleted meetings stay in Recently Deleted until you permanently remove them.")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: entries[step].0).font(.largeTitle).foregroundStyle(MEColors.accent)
            Text(entries[step].1).font(.largeTitle.bold())
            Text(entries[step].2).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Skip setup", action: finish)
                if step == 1 { Button("Open local models", action: models) }
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                Button(step == 4 ? "Open notebook" : "Continue") {
                    if step == 4 { finish() } else { step += 1 }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(30).frame(width: 480).background(MEColors.canvas)
    }
}
