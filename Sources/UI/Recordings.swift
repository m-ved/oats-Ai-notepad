import SwiftUI

/// One kept recording folder, described without opening its audio.
struct KeptRecording: Identifiable, Equatable, Sendable {
    let id: UUID
    let folder: URL
    let started: Date?
    let application: String?
    let seconds: Double
    let bytes: Int64
    /// The recorder has not closed this folder. It is recording now or was interrupted.
    let open: Bool

    /// Lists the folders deletion accepts. Never takes the recorder's lock, so a scan cannot
    /// get in the way of a recording that is just starting.
    static func scan(_ root: URL) throws -> [KeptRecording] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)).compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  let values = try? folder.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true else { return nil }
            var bytes: Int64 = 0, longest = 0
            // Hidden files count too: an interrupted recording keeps its journals there.
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                bytes += Int64(size)
                if file.pathExtension == "wav" { longest = max(longest, size - 44) }
            }
            let info = (try? Data(contentsOf: folder.appending(path: "session_metadata.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let started = (info?["startedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
            // The recorder stores "Name [PID 123]".
            let application = (info?["application"] as? String)?.replacing(/\ \[PID \d+\]$/, with: "")
            return KeptRecording(id: id, folder: folder, started: started ?? values.creationDate, application: application,
                                 seconds: Double(longest) / 32_000, bytes: bytes, open: info?["status"] as? String == "open")
        }.sorted { ($0.started ?? .distantPast) > ($1.started ?? .distantPast) }
    }
}

@MainActor
final class RecordingShelf: ObservableObject {
    @Published private(set) var items: [KeptRecording] = []
    @Published private(set) var loaded = false
    let root: URL
    init(root: URL = AudioPipeline.sessionsRoot) { self.root = root }

    func refresh() async throws {
        let root = self.root
        items = try await Task.detached(priority: .userInitiated) { try KeptRecording.scan(root) }.value
        loaded = true
    }

    /// Permanent. Refuses a folder the recorder still holds.
    func delete(_ id: UUID) throws {
        let folder = root.appending(path: id.uuidString)
        if FileManager.default.fileExists(atPath: folder.path) { try AudioPipeline.deleteSession(at: folder, root: root) }
        items.removeAll { $0.id == id }
    }
}

struct RecordingsPage: View {
    @ObservedObject var shelf: RecordingShelf
    @ObservedObject var finder: SpeakerFinder
    @ObservedObject var store: MeetingLibraryStore
    @ObservedObject var session: SessionController
    let busy: Bool
    let open: (UUID) -> Void
    @ViewState private var deleting: KeptRecording?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("Recordings").font(.largeTitle.bold())
                Text("Raw audio you chose to keep. It stays on this Mac until you delete it.").foregroundStyle(.secondary)
                if shelf.items.isEmpty {
                    if shelf.loaded {
                        ContentUnavailableView("No kept recordings", systemImage: "waveform",
                            description: Text("Audio is saved only when you turn on Keep raw audio before a meeting."))
                    } else { ProgressView().controlSize(.small) }
                } else {
                    Label("\(shelf.items.count) \(shelf.items.count == 1 ? "recording" : "recordings") · \(size(shelf.items.reduce(0) { $0 + $1.bytes }))",
                          systemImage: "internaldrive").foregroundStyle(.secondary)
                    Divider()
                }
                ForEach(shelf.items) { item in
                    row(item)
                    Divider()
                }
            }.padding(32).frame(maxWidth: 980)
        }
        .task(id: busy) {
            do { try await shelf.refresh() } catch { store.error = error.localizedDescription }
        }
        .alert("Delete this recording?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete recording", role: .destructive) { delete(item) }
        } message: { item in
            Text("This permanently deletes \(size(item.bytes)) of audio and its diagnostics. It cannot be undone. Notes and transcripts in your library stay, but Find speakers will no longer work for this meeting.")
        }
    }

    private func row(_ item: KeptRecording) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.started?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown date").font(.headline)
                Text([Duration.seconds(item.seconds).formatted(.time(pattern: .hourMinuteSecond)), size(item.bytes), item.application]
                    .compactMap { $0 }.joined(separator: " · ")).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                if let note = store.notes.first(where: { $0.recording == item.id }) {
                    Button { open(note.id) } label: { Label(note.heading, systemImage: "doc.text").lineLimit(1) }
                        .buttonStyle(.plain).foregroundStyle(MEColors.accent).help("Open this meeting")
                } else if let note = (store.deleted + store.recovered).first(where: { $0.recording == item.id }) {
                    Label(note.heading + (store.deleted.contains { $0.id == note.id } ? " (recently deleted)" : " (in Recovery)"),
                          systemImage: "doc.text").lineLimit(1).foregroundStyle(.secondary)
                } else {
                    Label("Not linked to a meeting", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                }
                if let reason = blocked(item) { Text(reason).font(.caption).foregroundStyle(MEColors.warning) }
                else if item.open { Text("Interrupted before it finished").font(.caption).foregroundStyle(MEColors.warning) }
            }
            Spacer()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.folder]) }
            Button("Delete…", role: .destructive) { deleting = item }.disabled(blocked(item) != nil)
        }
    }

    private func blocked(_ item: KeptRecording) -> String? {
        if busy, item.open || session.directory?.lastPathComponent == item.id.uuidString { return "In use by the current meeting" }
        if case .running(let id, _) = finder.state, store.note(id)?.recording == item.id { return "In use by Find speakers" }
        return nil
    }

    private func delete(_ item: KeptRecording) {
        guard blocked(item) == nil else { return }
        do {
            try shelf.delete(item.id)
            store.unlinkRecording(item.id)
            if session.directory?.lastPathComponent == item.id.uuidString { session.directory = nil }
        } catch { store.error = "The recording was not deleted. " + error.localizedDescription }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
