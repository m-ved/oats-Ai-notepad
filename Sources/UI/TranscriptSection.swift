import SwiftUI

struct TranscriptSection: View {
    @ObservedObject var workspace: TranscriptWorkspace
    let configurable: Bool
    let recording: Bool
    let togglePause: () -> Void
    var showTranscript = true
    var livePresentation = false
    private var canConfigure: Bool { configurable && !workspace.active && !workspace.finishing }
    @ViewState private var confirmClear = false
    @AppStorage(MeetingExport.hidesRepeatsKey) private var hidesRepeats = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if livePresentation {
                Label(workspace.enabled ? workspace.modelStatus : "Transcription off", systemImage: "cpu")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Toggle("Transcribe locally", isOn: $workspace.enabled)
                    .font(.headline)
                    .disabled(!canConfigure || workspace.loading)
                if workspace.enabled {
                    HStack {
                        Button("Import local folder…") { workspace.chooseFolder() }
                            .disabled(!canConfigure || workspace.loading)
                        if let folder = workspace.installedFolder {
                            Button("Rescan") { workspace.selectFolder(folder) }.disabled(!canConfigure || workspace.loading)
                        }
                    }
                    if !workspace.models.isEmpty {
                        VStack(alignment: .leading) {
                            Picker("Local model", selection: $workspace.selectedID) {
                                ForEach(workspace.models) { Text($0.displayName).tag(Optional($0.id)) }
                            }
                            .disabled(!canConfigure || workspace.loading)
                            if let selected = workspace.models.first(where: { $0.id == workspace.selectedID }) {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(selected.storageBytes), countStyle: .file) + " of local model files")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack {
                        if workspace.loading {
                            ProgressView().controlSize(.small)
                            Button("Cancel") { workspace.cancelLoading() }
                        } else {
                            Button("Load model") { workspace.load() }
                                .disabled(!canConfigure || workspace.selectedID == nil || workspace.selectedID == workspace.loadedID)
                            if workspace.loadedID != nil {
                                Button("Unload") { workspace.unload() }.disabled(!canConfigure)
                            }
                        }
                        Text(workspace.modelStatus).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if showTranscript, recording, workspace.active, !workspace.finishing {
                Button(workspace.transcriptionPaused ? "Resume transcription" : "Pause transcription", action: togglePause)
            }
            if showTranscript, !workspace.status.isEmpty { Text(workspace.status).font(.callout) }
            if showTranscript, !livePresentation, !workspace.metrics.isEmpty { Text(workspace.metrics).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            if showTranscript, !workspace.segments.isEmpty {
                let echo = hidesRepeats ? TranscriptEcho.find(workspace.segments) : TranscriptEcho.Lines()
                if !echo.copies.isEmpty {
                    Label("The microphone is picking up the application audio. Repeated lines are hidden. Use headphones to prevent this.",
                          systemImage: "headphones").font(.callout).foregroundStyle(.secondary)
                }
                TranscriptReader(segments: workspace.segments.filter { !echo.copies.contains($0.id) }, live: recording, possibleEchoes: echo.possible)
                    .frame(minHeight: livePresentation ? 200 : 100, maxHeight: livePresentation ? 460 : 240)
                HStack {
                    Button("Copy transcript") { workspace.copy() }
                    Button("Export…") { workspace.export() }
                    Button("Clear…") { confirmClear = true }
                        .disabled(workspace.active || workspace.finishing)
                }
            }
        }
        .alert("Clear the displayed transcript?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { workspace.clear() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Any transcript you already exported or saved remains on disk.") }
    }
}
