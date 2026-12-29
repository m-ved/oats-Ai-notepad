import Foundation

struct LocalNote: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var body = ""
    var modified = Date()
    var favorite = false

    // Absent in the original on-disk format.
    var schemaVersion: Int? = 2
    var created: Date? = Date()
    var collection: String?
    var duration: Double?
    var transcript: [TranscriptionSegment]?
    var isMeeting: Bool?

    // Schema 3. The folder name of an explicitly kept recording, and speaker labels for the
    // retained transcript.
    var recording: UUID?
    var speakers: MeetingSpeakers?

    /// Captured audio missing from the retained transcript. Informational, so it does not
    /// raise the schema.
    var untranscribedSeconds: Double?

    /// Set when the user asks to see microphone lines that repeat the application audio.
    var showsRepeatedLines: Bool?

    static let readableSchemas = 1...3
    /// Notes without schema 3 content stay readable by earlier builds. Marking the others
    /// makes an earlier build refuse them instead of dropping speaker edits when it saves.
    var requiredSchema: Int { recording == nil && speakers == nil ? 2 : 3 }

    var heading: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled note" : trimmed
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || heading.localizedCaseInsensitiveContains(query) || body.localizedCaseInsensitiveContains(query)
            || transcript?.contains { $0.text.localizedCaseInsensitiveContains(query) } == true
            || speakers?.givenNames.contains { $0.localizedCaseInsensitiveContains(query) } == true
    }
}

struct NoteLibrary {
    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "MeetingEngine/Notes")) {
        self.folder = folder
    }

    func file(_ id: UUID) -> URL {
        folder.appending(path: id.uuidString + ".json")
    }

    func save(_ note: LocalNote) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try MeetingDisk.write(note, to: file(note.id))
    }

    func remove(_ id: UUID) throws {
        try FileManager.default.removeItem(at: file(id))
        MeetingDisk.syncDirectory(folder)
    }

    func read(_ url: URL) throws -> LocalNote {
        let note = try JSONDecoder().decode(LocalNote.self, from: Data(contentsOf: url))
        guard LocalNote.readableSchemas.contains(note.schemaVersion ?? 1), url.lastPathComponent == file(note.id).lastPathComponent else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return note
    }

    func removeStagingFiles(_ id: UUID) throws {
        let prefix = "." + file(id).lastPathComponent + "."
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
            where name.hasPrefix(prefix) && name.hasSuffix(".partial") {
            try MeetingDisk.removeIfPresent(folder.appending(path: name))
        }
    }

    func load(onUnreadable: ((String) -> Void)? = nil) throws -> [LocalNote] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return try urls.filter { $0.pathExtension == "json" }.compactMap { url -> LocalNote? in
            do {
                return try read(url)
            } catch {
                guard let onUnreadable else { throw error }
                onUnreadable(url.lastPathComponent)
                return nil
            }
        }.sorted { $0.modified > $1.modified }
    }
}
