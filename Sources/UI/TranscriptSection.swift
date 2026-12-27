import SwiftUI

struct TranscriptSection: View {
    @ObservedObject var workspace: TranscriptWorkspace
    let configurable: Bool
    let recording: Bool
    let togglePause: () -> Void
    private var canConfigure: Bool { configurable && !workspace.active && !workspace.finishing }
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Transcribe locally", isOn: $workspace.enabled)
                .font(.headline)
                .disabled(!canConfigure || workspace.loading)
            if workspace.enabled {
                HStack {
                    Button("Choose model folder…") { workspace.chooseFolder() }
                        .disabled(!canConfigure || workspace.loading)
                    if !workspace.models.isEmpty {
                        Picker("Local model", selection: $workspace.selectedID) {
                            ForEach(workspace.models) { Text($0.displayName).tag(Optional($0.id)) }
                        }
                        .disabled(!canConfigure || workspace.loading)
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
            if recording, workspace.active, !workspace.finishing {
                Button(workspace.transcriptionPaused ? "Resume transcription" : "Pause transcription", action: togglePause)
            }
            if !workspace.status.isEmpty { Text(workspace.status).font(.callout) }
            if !workspace.metrics.isEmpty { Text(workspace.metrics).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            if !workspace.segments.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(workspace.segments) { segment in
                            VStack(alignment: .leading, spacing: 2) {
                                let source = segment.sourceStream == .microphone ? "Microphone" : "Application"
                                Text("\(TranscriptWorkspace.timestamp(segment.startTime))  ·  \(source)  ·  \(segment.isFinal ? "Final" : "Partial")")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(segment.text).textSelection(.enabled)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.frame(minHeight: 100, maxHeight: 240)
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
