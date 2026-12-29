import Darwin
import Foundation

/// Sibling files are replaced on the same volume. A failed write leaves the old pathname valid.
enum MeetingDisk {
    static let fm = FileManager.default
    static func directory(_ url: URL) throws {
        if fm.fileExists(atPath: url.path) { return }
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        syncDirectory(url.deletingLastPathComponent())
    }

    static func write<T: Encodable>(_ value: T, to url: URL, beforeReplace: () throws -> Void = {}) throws {
        let bytes = try JSONEncoder().encode(value)
        let parent = url.deletingLastPathComponent()
        try directory(parent)
        let temp = parent.appending(path: "." + url.lastPathComponent + "." + UUID().uuidString + ".partial")
        defer { try? fm.removeItem(at: temp) }
        try bytes.write(to: temp, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: temp)
        do { try handle.synchronize() } catch { try? handle.close(); throw error }
        try handle.close()
        try beforeReplace()
        guard rename(temp.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        syncDirectory(parent)
    }

    static func syncDirectory(_ url: URL) {
        let fd = open(url.path, O_RDONLY)
        if fd >= 0 { _ = fsync(fd); close(fd) }
    }

    static func removeIfPresent(_ url: URL) throws {
        do { try fm.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
        syncDirectory(url.deletingLastPathComponent())
    }
}

private struct DraftCheckpoint: Codable {
    let version: Int
    var note: LocalNote
    let inheritsTranscript: Bool
    /// Absent in journals written before schema 3.
    var inheritsSpeakerTurns: Bool?
}

extension NoteLibrary {
    var trash: NoteLibrary { NoteLibrary(folder: folder.appending(path: "Recently Deleted")) }
    var recoveryRoot: URL { folder.appending(path: "Recovery-v1") }
    func journal(_ id: UUID) -> URL { recoveryRoot.appending(path: id.uuidString) }

    func checkpoint(_ note: LocalNote, inheritsTranscript: Bool = false, inheritsSpeakerTurns: Bool = false) throws {
        var draft = DraftCheckpoint(version: 1, note: note, inheritsTranscript: inheritsTranscript,
                                    inheritsSpeakerTurns: inheritsSpeakerTurns)
        if inheritsTranscript { draft.note.transcript = nil }
        if inheritsSpeakerTurns {
            draft.note.speakers?.automatic = nil
            draft.note.speakers?.earlier = nil
        }
        try MeetingDisk.write(draft, to: journal(note.id).appending(path: "draft.json"))
    }

    func beginCapture(_ note: LocalNote) throws {
        try MeetingDisk.write(note, to: journal(note.id).appending(path: "start.json"))
    }

    func writeSegment(_ segment: TranscriptionSegment, for id: UUID) throws {
        try MeetingDisk.write(segment, to: journal(id).appending(path: segment.id.uuidString + ".segment"))
    }

    /// Reads stable snapshots only. Hidden staging files never participate in replay.
    func interrupted(base: [LocalNote], damaged: inout [String]) throws -> [LocalNote] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: recoveryRoot.path) else { return [] }
        let existing = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
        var recovered: [LocalNote] = []
        for dir in try fm.contentsOfDirectory(at: recoveryRoot, includingPropertiesForKeys: nil) {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue }
            do {
                let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                guard !files.isEmpty else { continue }
                var note = existing[id]
                var needsInspection = false
                for name in ["start.json", "draft.json"] {
                    guard let url = files.first(where: { $0.lastPathComponent == name }) else { continue }
                    do {
                        let data = try Data(contentsOf: url)
                        let candidate: LocalNote
                        if name == "draft.json" {
                            let draft = try JSONDecoder().decode(DraftCheckpoint.self, from: data)
                            guard draft.version == 1 else { throw CocoaError(.fileReadUnknown) }
                            var item = draft.note
                            if draft.inheritsTranscript { item.transcript = note?.transcript }
                            if draft.inheritsSpeakerTurns == true {
                                item.speakers?.automatic = note?.speakers?.automatic
                                item.speakers?.earlier = note?.speakers?.earlier
                            }
                            candidate = item
                        } else { candidate = try JSONDecoder().decode(LocalNote.self, from: data) }
                        guard candidate.id == id, LocalNote.readableSchemas.contains(candidate.schemaVersion ?? 1) else { throw CocoaError(.fileReadCorruptFile) }
                        if name == "draft.json" || note == nil { note = candidate }
                    } catch { needsInspection = true }
                }
                guard var item = note else { throw CocoaError(.fileReadCorruptFile) }
                let segments = files.filter { $0.pathExtension == "segment" }.compactMap { url -> TranscriptionSegment? in
                    do {
                        let segment = try JSONDecoder().decode(TranscriptionSegment.self, from: Data(contentsOf: url))
                        guard segment.isFinal, segment.id.uuidString == url.deletingPathExtension().lastPathComponent else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        return segment
                    } catch { needsInspection = true; return nil }
                }
                if needsInspection { damaged.append("Recovery-v1/" + id.uuidString) }
                if !segments.isEmpty { item.mergeFinals(segments) }
                recovered.append(item)
            } catch { damaged.append("Recovery-v1/" + id.uuidString) }
        }
        return recovered.sorted { $0.modified > $1.modified }
    }

    func move(_ id: UUID, to destination: NoteLibrary) throws {
        try MeetingDisk.directory(destination.folder)
        try FileManager.default.moveItem(at: file(id), to: destination.file(id))
        MeetingDisk.syncDirectory(destination.folder)
        MeetingDisk.syncDirectory(folder)
    }
}

extension LocalNote {
    mutating func mergeFinals(_ incoming: [TranscriptionSegment]) {
        var byID: [UUID: TranscriptionSegment] = [:]
        for segment in (transcript ?? []) + incoming where segment.isFinal {
            if let prior = byID[segment.id], prior.revision > segment.revision { continue }
            byID[segment.id] = segment
        }
        transcript = byID.values.sorted {
            if $0.startTime != $1.startTime { return $0.startTime < $1.startTime }
            if $0.sourceStream != $1.sourceStream { return $0.sourceStream.rawValue < $1.sourceStream.rawValue }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}
