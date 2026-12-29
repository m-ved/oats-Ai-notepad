import SwiftUI

struct TranscriptReader: View {
    let segments: [TranscriptionSegment]
    let live: Bool
    var roster: SpeakerRoster?
    /// Microphone lines that may be the application audio. They stay readable and are only marked.
    var possibleEchoes: Set<UUID> = []
    var newSpeaker: SpeakerKey?
    var correct: ((SpeakerCorrection) -> Void)?
    @ViewState private var filter = ""
    @ViewState private var follow = true
    var body: some View {
        let visible = filter.isEmpty ? segments : segments.filter {
            $0.text.localizedCaseInsensitiveContains(filter)
                || roster?.label(for: $0).localizedCaseInsensitiveContains(filter) == true
        }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                TextField("Find in transcript", text: $filter).textFieldStyle(.roundedBorder)
                if live { Toggle("Follow", isOn: $follow).toggleStyle(.checkbox) }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if visible.isEmpty {
                            Text(filter.isEmpty ? "Waiting for speech" : "No matching passages").foregroundStyle(.secondary)
                        }
                        ForEach(visible) { segment in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    if let roster, let newSpeaker, let correct {
                                        SpeakerLineMenu(segment: segment, roster: roster, newSpeaker: newSpeaker, correct: correct)
                                    } else { SpeakerLineLabel(segment: segment, roster: roster) }
                                    Text(TranscriptWorkspace.timestamp(segment.startTime)).monospacedDigit().foregroundStyle(.secondary)
                                    if !segment.isFinal { Text("Partial").foregroundStyle(.secondary) }
                                    if possibleEchoes.contains(segment.id) {
                                        Text("Possible echo").foregroundStyle(.secondary)
                                            .help("The application was playing these words at this moment. Kept because it could be someone speaking.")
                                    }
                                }.font(.caption.weight(.medium))
                                Text(segment.text).italic(!segment.isFinal).lineSpacing(3).textSelection(.enabled)
                            }.frame(maxWidth: .infinity, alignment: .leading).id(segment.id)
                            Divider()
                        }
                    }.padding(.vertical, 5)
                }
                .onChange(of: visible.last?.id, initial: true) { _, id in
                    if live && follow, let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                if live && !follow, let last = visible.last {
                    Button("Jump to latest") { proxy.scrollTo(last.id, anchor: .bottom); follow = true }
                }
            }
        }
    }
}

struct LocalModelsPage: View {
    @ObservedObject var workspace: TranscriptWorkspace
    let busy: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("On-device speech recognition", systemImage: "cpu").font(.headline)
            Text("Choose Whisper Small or compressed Large V3 Turbo and its matching tokenizer. Importing a folder keeps the files in place.")
            if workspace.models.isEmpty {
                Label(workspace.loading ? "Checking local files" : "No local model selected", systemImage: "externaldrive")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Import model folder…", systemImage: "folder.badge.plus") { workspace.chooseFolder() }
                if let folder = workspace.installedFolder {
                    Button("Rescan") { workspace.selectFolder(folder) }
                }
            }.disabled(busy || workspace.loading)
            ForEach(workspace.models) { model in
                Button {
                    workspace.selectedID = model.id
                } label: {
                    HStack {
                        Image(systemName: workspace.selectedID == model.id ? "largecircle.fill.circle" : "circle")
                        VStack(alignment: .leading) {
                            Text(model.displayName).font(.headline)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(model.storageBytes), countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if workspace.loadedID == model.id { Label("Ready", systemImage: "checkmark.circle") }
                    }.padding(10).background(MEColors.panel, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).disabled(busy || workspace.loading)
            }
            HStack {
                if workspace.loading {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { workspace.cancelLoading() }
                } else if let selected = workspace.selectedID {
                    if workspace.loadedID == selected {
                        Button("Unload model") { workspace.unload() }.disabled(busy)
                    } else {
                        Button("Load for transcription") { workspace.enabled = true; workspace.load() }.disabled(busy)
                    }
                }
                Text(workspace.modelStatus).font(.callout).foregroundStyle(.secondary)
            }

            Divider()
            Text("Hardware guidance").font(.headline)
            Text("This Mac · \(ProcessInfo.processInfo.physicalMemory / (1 << 30)) GB unified memory")
                .font(.caption).foregroundStyle(.secondary)
            Text("Compressed Turbo had lower word error than Small in the four paced M2 Pro / 16 GB tests. Performance on 8 GB Macs is awaiting measurement.")
                .foregroundStyle(.secondary)
        }.padding(20).background(MEColors.elevated, in: RoundedRectangle(cornerRadius: 12))
    }
}
