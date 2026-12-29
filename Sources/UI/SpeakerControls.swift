import SwiftUI

/// The icon always shows the source channel, whoever the line is attributed to.
struct SpeakerLineLabel: View {
    let segment: TranscriptionSegment
    let roster: SpeakerRoster?
    private var microphone: Bool { segment.sourceStream == .microphone }

    var body: some View {
        Label(roster?.label(for: segment) ?? (microphone ? "Microphone" : "Application"),
              systemImage: microphone ? "mic" : "speaker.wave.2")
            .foregroundStyle(microphone ? MEColors.accent : MEColors.info)
            .help(microphone ? "From the microphone" : "From the application")
    }
}

struct SpeakerLineMenu: View {
    let segment: TranscriptionSegment
    let roster: SpeakerRoster
    let newSpeaker: SpeakerKey
    let correct: (SpeakerCorrection) -> Void

    var body: some View {
        Menu {
            ForEach(roster.entries) { entry in
                Button { assign(entry.key) } label: {
                    if roster.assignment(for: segment) == .speaker(entry.key) { Label(entry.name, systemImage: "checkmark") }
                    else { Text(entry.name) }
                }
            }
            Divider()
            Button("New speaker") { assign(newSpeaker) }
            Button("Unknown speaker") { assign(nil) }
        } label: { SpeakerLineLabel(segment: segment, roster: roster) }
            .menuStyle(.borderlessButton).fixedSize()
            .tint(segment.sourceStream == .microphone ? MEColors.accent : MEColors.info)
            .accessibilityLabel("Speaker: " + roster.label(for: segment))
            .accessibilityHint("Changes who said this line")
    }

    private func assign(_ key: SpeakerKey?) {
        guard key == nil || roster.assignment(for: segment) != .speaker(key!) else { return }
        correct(.assign(segments: [segment.id], speaker: key))
    }
}

struct SpeakerSummary: View {
    let roster: SpeakerRoster
    let canUndo: Bool
    let correct: (SpeakerCorrection) -> Void
    let undo: () -> Void
    @ViewState private var renaming: SpeakerKey?
    @ViewState private var name = ""

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(roster.entries) { entry in
                        Menu {
                            Button("Rename…") { name = entry.name; renaming = entry.key }
                            if roster.entries.count > 1 {
                                Menu("Merge into") {
                                    ForEach(roster.entries.filter { $0.key != entry.key }) { target in
                                        Button(target.name) { correct(.merge(speaker: entry.key, into: target.key)) }
                                    }
                                }
                            }
                        } label: { Text("\(entry.name) · \(entry.lines)") }
                            .fixedSize()
                            .accessibilityLabel("\(entry.name), \(entry.lines) lines")
                    }
                }
            }
            Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                .disabled(!canUndo).help("Undo the last speaker change")
        }.controlSize(.small)
        .alert("Rename speaker", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { key in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if name != roster.name(key) { correct(.rename(speaker: key, name: name)) } }
        } message: { _ in Text("The name applies to this meeting only. Leave it empty to restore the original label.") }
    }
}

struct SpeakerModelRow: View {
    @ObservedObject var finder: SpeakerFinder
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(finder.modelFolder == nil ? "No speaker model selected" : "Speaker model: \(finder.modelFolder!.lastPathComponent)",
                      systemImage: "externaldrive")
                Spacer(minLength: 12)
                Button(finder.modelFolder == nil ? "Choose folder…" : "Change…") {
                    let panel = TranscriptWorkspace.modelFolderPanel()
                    if panel.runModal() == .OK, let url = panel.url { finder.chooseModel(url) }
                }.disabled(finder.running)
            }
            if !finder.modelStatus.isEmpty {
                Text(finder.modelStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct FindSpeakersPanel: View {
    @ObservedObject var finder: SpeakerFinder
    let item: LocalNote
    let busy: Bool
    let store: MeetingLibraryStore
    @ViewState private var count = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Find speakers").font(.headline)
                Text("Experimental").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                    .foregroundStyle(MEColors.warning).background(MEColors.warningSoft, in: Capsule())
            }
            Text("Separates the voices in this meeting's saved application audio. Everything stays on this Mac. Labels can be wrong, so check them. Undo removes the result.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("People on the call, besides you", selection: $count) {
                Text("Automatic").tag(0)
                ForEach(1...10, id: \.self) { Text("\($0)").tag($0) }
            }.disabled(finder.running)
            SpeakerModelRow(finder: finder)
            Divider()
            if case .running(let id, let progress) = finder.state {
                HStack {
                    if let progress { ProgressView(value: progress) } else { ProgressView().controlSize(.small); Text("Loading the model…") }
                    Spacer(minLength: 0)
                    Button("Cancel") { finder.cancel() }
                }
                if id != item.id { Text("Working on another meeting.").font(.caption).foregroundStyle(.secondary) }
            } else {
                HStack {
                    Button("Find speakers") { finder.find(in: item, speakers: count == 0 ? nil : count, store: store) }
                        .keyboardShortcut(.defaultAction).disabled(busy || finder.modelFolder == nil)
                    if busy { Text("Available after the current meeting ends.").font(.caption).foregroundStyle(.secondary) }
                }
            }
            switch finder.state {
            case .finished(item.id, let text): Label(text, systemImage: "checkmark.circle").foregroundStyle(MEColors.accent)
            case .failed(item.id, let text):
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(MEColors.warning).fixedSize(horizontal: false, vertical: true)
            default: EmptyView()
            }
        }.padding(16).frame(width: 380)
    }
}

struct FindSpeakersButton: View {
    let item: LocalNote
    let busy: Bool
    let store: MeetingLibraryStore
    @ViewState private var shown = false

    var body: some View {
        Button("Find speakers…", systemImage: "person.2.wave.2") { shown = true }
            .controlSize(.small).disabled(item.recording == nil)
            .help(item.recording == nil ? "Needs this meeting's raw audio, which is not saved" : "Label the voices in the saved application audio")
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                FindSpeakersPanel(finder: store.speakerFinder, item: item, busy: busy, store: store)
            }
    }
}
