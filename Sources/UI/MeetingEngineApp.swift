import AppKit
import SwiftUI

@main
@MainActor
struct MeetingEngineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var session: SessionController
    private let library: MeetingLibraryStore
    private let hostedTest: Bool
    init() {
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil || NSClassFromString("XCTestCase") != nil
        hostedTest = testing
        _session = StateObject(wrappedValue: SessionController(monitor: !testing))
        library = testing ? MeetingLibraryStore(library: NoteLibrary(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))) : MeetingLibraryStore()
    }
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Oats AI-Notepad", id: "capture") {
            MeetingWorkspace(session: session, store: library, firstLaunch: !hostedTest)
                .onAppear {
                    delegate.session = session
                    delegate.library = library
                    delegate.reopenLibrary = {
                        openWindow(id: "capture")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    library.connect(session)
                    if !hostedTest { session.refresh() }
                }
        }
        .defaultSize(width: 1220, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Preferences…") {
                    openWindow(id: "capture")
                    DispatchQueue.main.async { NotificationCenter.default.post(name: .oatsPreferences, object: nil) }
                }.keyboardShortcut(",")
            }
            CommandMenu("Notebook") {
                Button("Search library") {
                    openWindow(id: "capture")
                    DispatchQueue.main.async { NotificationCenter.default.post(name: .oatsFind, object: nil) }
                }.keyboardShortcut("k")
                Button("Toggle meeting panel") {
                    NotificationCenter.default.post(name: .oatsMeetingPanel, object: nil)
                }.keyboardShortcut("\\")
                if !session.phase.canStart {
                    Button("Float recording controls") { RecordingControlsPanel.shared.show(session) }
                }
            }
        }

        MenuBarExtra {
            Text("Oats AI-Notepad · " + session.phase.rawValue)
            if session.phase == .recording {
                Button("Pause capture") { session.pause() }
            }
            if session.phase.canResume {
                Button("Resume capture") { session.resume() }
            }
            if session.phase.canStop {
                Button("Stop capture") { session.stop() }
            }
            Divider()
            Button("Show capture window") {
                openWindow(id: "capture")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit Oats AI-Notepad") { NSApp.terminate(nil) }
        } label: {
            if session.phase == .recording {
                Label("Recording", systemImage: "record.circle.fill").labelStyle(.titleAndIcon)
            } else {
                Image(systemName: session.phase == .paused ? "pause.circle" : "waveform.circle")
                    .accessibilityLabel("Oats AI-Notepad, " + session.phase.rawValue)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var session: SessionController?

    weak var library: MeetingLibraryStore?
    var reopenLibrary: (() -> Void)?
    private var waitingForTranscript = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard library?.flush(requested: true) != false else {
            reopenLibrary?()
            return .terminateCancel
        }
        guard let session, !session.phase.canStart || session.transcript.active else { return .terminateNow }
        if !waitingForTranscript {
            waitingForTranscript = true
            session.shutdown()
            Task {
                await session.transcript.awaitFinalization()
                waitingForTranscript = false
                let saved = library?.flush(requested: true) != false
                if !saved { reopenLibrary?() }
                sender.reply(toApplicationShouldTerminate: saved)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !waitingForTranscript, session?.phase.canStart == true { session?.shutdown() }
    }
}

extension SessionPhase {
    fileprivate var canStop: Bool { !canStart && self != .stopping }
}

@MainActor
struct CaptureWindow: View {
    @ObservedObject var session: SessionController
    var developer = true
    var showTranscript = true
    @ViewState private var showPermissions = false
    @ViewState private var confirmDeletion = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(developer ? "Audio capture" : (session.phase.canStart ? "Meeting setup" : "Live transcript")).font(.largeTitle.weight(.semibold))
                            Label(session.phase.rawValue, systemImage: statusSymbol)
                                .foregroundStyle(session.phase == .recording ? Color.red : Color.secondary)
                                .font(.headline)
                        }
                        Spacer()
                        ElapsedReadout(clock: session.clock)
                    }
                    Divider()
                    if developer || session.phase.canStart { sourceSettings }
                    if developer { LiveSignalsSection(live: session.live) }
                    else if !session.phase.canStart { MeetingLevels(live: session.live) }
                    if developer { diagnostics }
                    Divider()
                    TranscriptSection(workspace: session.transcript, configurable: session.phase.canStart,
                                      recording: session.phase == .recording, togglePause: session.toggleTranscriptionPause, showTranscript: showTranscript, livePresentation: !developer && !session.phase.canStart)
                    if developer, let summary = session.lastSummary, session.phase.canStart,
                       summary.activeSeconds > 0 || summary.mic.inputFrames > 0 || summary.system.inputFrames > 0 {
                        SessionSummarySection(summary: summary)
                    }
                    if developer || session.phase.canStart { permissions }
                    if session.directory != nil && session.phase.canStart {
                        HStack {
                            Button("Reveal in Finder", systemImage: "folder") { session.reveal() }
                            Button("Delete recording…", systemImage: "trash", role: .destructive) {
                                confirmDeletion = true
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            controls
        }
        .frame(minWidth: developer ? 480 : 320, minHeight: developer ? 480 : 300)
        .alert("Delete this diagnostic recording?", isPresented: $confirmDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete recording", role: .destructive) { session.deleteRecording() }
        } message: {
            Text("This removes both audio files and the session diagnostics from this Mac.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if session.phase.canStart { session.refresh() }
        }
    }

    private var statusSymbol: String {
        switch session.phase {
        case .recording: "record.circle.fill"
        case .paused: "pause.circle"
        case .failed, .interrupted: "exclamationmark.triangle"
        case .completed: "checkmark.circle"
        default: "circle"
        }
    }

    private var sourceSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Capture sources").font(.headline)
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { session.refresh() }
                    .disabled(!session.phase.canStart)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Microphone")
                    Picker("Microphone", selection: $session.input) {
                        Text("Select a microphone").tag(nil as UInt32?)
                        ForEach(session.inputs, id: \.id) { input in
                            Text(input.name).tag(Optional(input.id))
                        }
                    }
                }
                GridRow {
                    Text("Application")
                    Picker("Meeting application", selection: $session.process) {
                        Text("Select an audio process").tag(nil as Int32?)
                        ForEach(session.applications, id: \.id) { process in
                            Text(process.name).tag(Optional(process.id))
                        }
                    }
                }
            }
            .labelsHidden()
            .disabled(!session.phase.canStart)
            Text("Capture includes audio from the selected process. Multiple browser tabs can share a process, and helper processes can carry meeting audio.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diagnostics").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 14) {
                ProcessReadouts(telemetry: session.telemetry)
                LiveDiagnosticsReadouts(diagnostics: session.liveDiagnostics)
            }
        }
    }

    private var permissions: some View {
        DisclosureGroup("Permissions", isExpanded: $showPermissions) {
            VStack(alignment: .leading, spacing: 8) {
                permissionRow("Microphone", session.micPermission, "Privacy_Microphone")
                permissionRow("System audio recording", session.systemPermission, "Privacy_ScreenCapture")
            }.padding(.top, 4)
        }
    }

    private func permissionRow(_ label: String, _ status: String, _ anchor: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading) {
                Text(label)
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + anchor) {
                Link("Open Settings", destination: url).accessibilityLabel("Open \(label) settings")
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !session.message.isEmpty {
                Text(session.message).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if session.phase.canStart {
                Toggle("I have consent from all participants to capture this audio.", isOn: $session.consent)
                Toggle("Keep raw audio and diagnostics", isOn: $session.save)
                Toggle("Save final transcript with this meeting", isOn: $session.retainTranscript)
            }
            HStack {
                Spacer()
                switch session.phase {
                case .idle, .failed, .completed:
                    Button(session.phase == .failed ? "Retry capture" : "Start capture", systemImage: "record.circle") {
                        session.start()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(!session.consent || session.input == nil || session.process == nil)
                case .recording:
                    Button("Pause", systemImage: "pause.fill") { session.pause() }
                case .paused, .interrupted:
                    Button("Resume", systemImage: "play.fill") { session.resume() }
                case .stopping:
                    ProgressView().controlSize(.small)
                    Text("Stopping…")
                default: EmptyView()
                }
                if session.phase.canStop {
                    Button(cancelPreparation ? "Cancel" : "Stop capture", systemImage: "stop.fill") { session.stop() }
                        .keyboardShortcut(".", modifiers: .command)
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 24)
        .background(.bar)
    }

    private var cancelPreparation: Bool {
        session.phase == .preparing || session.phase == .checkingPermissions || session.phase == .ready
    }
}

@MainActor
private struct ElapsedReadout: View {
    @ObservedObject var clock: ElapsedClock
    var body: some View {
        Text(clock.formatted)
            .font(.system(.title, design: .monospaced).weight(.light))
            .accessibilityLabel("Elapsed capture time " + clock.formatted)
    }
}

@MainActor
struct MeetingLevels: View {
    @ObservedObject var live: LiveCaptureState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            level("Microphone", live.signals.mic, color: MEColors.accent)
            level("Application audio", live.signals.system, color: MEColors.info)
        }
    }

    private func level(_ name: String, _ reading: StreamReading, color: Color) -> some View {
        let db = 20 * log10(max(reading.rms, 0.000001))
        return HStack {
            Text(name).frame(width: 108, alignment: .leading)
            ProgressView(value: min(1, max(0, (db + 60) / 60))).tint(color)
            Text(reading.rms > 0 ? String(format: "%.0f dBFS", db) : "Silent")
                .font(.caption.monospacedDigit()).frame(width: 58, alignment: .trailing)
        }
    }
}

@MainActor
private struct LiveSignalsSection: View {
    @ObservedObject var live: LiveCaptureState
    var body: some View {
        VStack(spacing: 0) {
            SignalView(title: "Microphone", symbol: "mic", reading: live.signals.mic, color: .teal)
            Divider()
            SignalView(title: "Application audio", symbol: "speaker.wave.2", reading: live.signals.system, color: .indigo)
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor
private struct LiveDiagnosticsReadouts: View {
    @ObservedObject var diagnostics: LiveDiagnosticsState
    var body: some View {
        let s = diagnostics.reading
        Group {
            diagnosticValue("Relative drift", s.driftMS.map { String(format: "%+.2f ms", $0) } ?? "—")
            diagnosticValue("Startup offset", s.startupOffsetMS.map { String(format: "%+.1f ms", $0) } ?? "—")
            diagnosticValue("Mic loss / gaps", "\(s.micDropped) / \(s.micDiscontinuities)")
            diagnosticValue("App loss / gaps", "\(s.systemDropped) / \(s.systemDiscontinuities)")
            diagnosticValue("Buffer use", String(format: "%.0f%%", s.occupancy * 100))
            if s.micPreRollFrames > 0 || s.systemPreRollFrames > 0 {
                let label = s.systemPreRollMS >= s.micPreRollMS
                    ? String(format: "App %.0f ms", s.systemPreRollMS)
                    : String(format: "Mic %.0f ms", s.micPreRollMS)
                diagnosticValue("Startup pre-roll", label)
            }
        }
    }
}

@MainActor
private struct ProcessReadouts: View {
    @ObservedObject var telemetry: ProcessTelemetry
    var body: some View {
        Group {
            diagnosticValue("Process CPU", telemetry.reading.cpu.map { String(format: "%.1f%%", $0) } ?? "—")
            diagnosticValue("Memory footprint", telemetry.reading.footprint.map { String(format: "%.1f MB", $0) } ?? "—")
            diagnosticValue("Thermal state", telemetry.reading.thermal)
        }
    }
}

@MainActor
private struct SessionSummarySection: View {
    let summary: SessionSummary

    private func pair(_ mean: Double?, _ peak: Double?, _ unit: String) -> String {
        guard let mean, let peak else { return "—" }
        return String(format: "%.1f%@ / %.1f%@", mean, unit, peak, unit)
    }

    private func preRollText() -> String {
        if summary.mic.preRollFrames == 0 && summary.system.preRollFrames == 0 { return "0 ms" }
        var parts: [String] = []
        if summary.mic.preRollFrames > 0 {
            parts.append(String(format: "Mic %.0f ms", summary.mic.preRollMS))
        }
        if summary.system.preRollFrames > 0 {
            parts.append(String(format: "App %.0f ms", summary.system.preRollMS))
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Last session summary").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 12) {
                diagnosticValue("Active CPU (avg / peak)", pair(summary.telemetry.cpuMeanPercent, summary.telemetry.cpuPeakPercent, "%"))
                diagnosticValue("Memory (avg / peak)", pair(summary.telemetry.footprintMeanMB, summary.telemetry.footprintPeakMB, " MB"))
                diagnosticValue("Peak thermal", summary.telemetry.peakThermal)
                diagnosticValue("Active duration", String(format: "%.1f s", summary.activeSeconds))
                diagnosticValue("Mic drops / gaps", "\(summary.mic.droppedFrames) / \(summary.mic.discontinuities)")
                diagnosticValue("App drops / gaps", "\(summary.system.droppedFrames) / \(summary.system.discontinuities)")
                diagnosticValue("Startup offset", summary.startupOffsetMS.map { String(format: "%+.1f ms", $0) } ?? "—")
                diagnosticValue("Startup pre-roll", preRollText())
                diagnosticValue("Drift (final / peak)", summary.finalDriftMS.map {
                    let peakText = summary.peakAbsDriftMS.map { String(format: "%.2f ms", $0) } ?? "—"
                    return String(format: "%+.2f ms / %@", $0, peakText)
                } ?? "—")
                diagnosticValue("Peak buffer / callbacks", String(format: "%.0f%% · %.2f / %.2f ms",
                                                                 summary.peakBufferOccupancy * 100,
                                                                 summary.mic.maxCallbackMS,
                                                                 summary.system.maxCallbackMS))
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor
private func diagnosticValue(_ name: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.caption).foregroundStyle(.secondary)
        Text(value).monospacedDigit()
    }.accessibilityElement(children: .combine)
}
