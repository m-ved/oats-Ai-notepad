import Combine
import Foundation

@MainActor
final class MeetingLibraryStore: ObservableObject {
    @Published private(set) var notes: [LocalNote] = []
    @Published private(set) var pending: Set<UUID> = []
    /// Notes whose last save failed. Their edits stay in memory and are retried with every save.
    @Published private(set) var failing: Set<UUID> = []
    private var unjournaled: Set<UUID> = []
    @Published var error: String?
    @Published private(set) var recovered: [LocalNote] = []
    @Published private(set) var deleted: [LocalNote] = []
    @Published private(set) var damagedJournals: Set<UUID> = []
    var hasRecovery: Bool { !recovered.isEmpty || !damagedJournals.isEmpty }
    private var changedTranscripts: Set<UUID> = []
    private var changedSpeakerTurns: Set<UUID> = []
    private var recordingLink: AnyCancellable?
    let speakerFinder: SpeakerFinder
    let recordings: RecordingShelf
    private let segmentWriter = DispatchQueue(label: "local.oats.transcript-storage", qos: .utility)
    private var activeJournal: UUID?
    private var recordedRevisions: [UUID: Int] = [:]
    private let library: NoteLibrary
    private var timer: Task<Void, Never>?
    private(set) var captureNote: UUID?
    @Published var selected: UUID?

    init(library: NoteLibrary = NoteLibrary(), speakerFinder: SpeakerFinder? = nil,
         recordings: RecordingShelf? = nil) {
        self.library = library
        self.speakerFinder = speakerFinder ?? SpeakerFinder()
        self.recordings = recordings ?? RecordingShelf()
        do {
            var damaged: [String] = []
            notes = try library.load { damaged.append($0) }
            deleted = try library.trash.load { damaged.append($0) }
            recovered = try library.interrupted(base: notes, damaged: &damaged)
            let damagedIDs = damaged.compactMap { entry -> UUID? in
                guard entry.hasPrefix("Recovery-v1/") else { return nil }
                return UUID(uuidString: String(entry.dropFirst("Recovery-v1/".count)))
            }
            damagedJournals = Set(damagedIDs)
            let interruptedIDs = Set(recovered.map(\.id) + damagedIDs)
            notes.removeAll { interruptedIDs.contains($0.id) }
            if !damaged.isEmpty { error = "Could not open " + damaged.joined(separator: ", ") + ". Original files are preserved." }
        } catch { self.error = error.localizedDescription }
    }

    func note(_ id: UUID?) -> LocalNote? { notes.first { $0.id == id } }

    @discardableResult func create(meeting: Bool) -> UUID {
        let note = LocalNote(title: meeting ? "Untitled meeting" : "", isMeeting: meeting)
        notes.insert(note, at: 0)
        selected = note.id
        pending.insert(note.id)
        _ = flush()
        return note.id
    }

    /// Housekeeping passes `touch: false` so the note keeps its place in the library.
    func edit(_ id: UUID, touch: Bool = true, _ change: (inout LocalNote) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let previousTranscript = notes[index].transcript
        let previousTurns = notes[index].speakers
        change(&notes[index])
        if previousTranscript != notes[index].transcript { changedTranscripts.insert(id) }
        if previousTurns?.automatic != notes[index].speakers?.automatic || previousTurns?.earlier != notes[index].speakers?.earlier {
            changedSpeakerTurns.insert(id)
        }
        if touch { notes[index].modified = Date() }
        notes[index].schemaVersion = notes[index].requiredSchema
        pending.insert(id)
        do { try library.checkpoint(notes[index], inheritsTranscript: !changedTranscripts.contains(id),
                                    inheritsSpeakerTurns: !changedSpeakerTurns.contains(id))
            unjournaled.remove(id)
        } catch where unjournaled.insert(id).inserted { self.error = error.localizedDescription } catch {}
        timer?.cancel()
        timer = Task {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            _ = flush()
        }
    }

    /// Labels refer to retained transcript lines, so they are never stored without them.
    func correctSpeakers(_ id: UUID, _ correction: SpeakerCorrection) {
        guard note(id)?.transcript?.isEmpty == false else { return }
        edit(id) { $0.speakers = $0.speakers ?? MeetingSpeakers(); $0.speakers?.corrections.append(correction) }
    }

    /// The audio is gone. Existing speaker labels stay, since they refer to the transcript.
    func unlinkRecording(_ recording: UUID) {
        for id in notes.filter({ $0.recording == recording }).map(\.id) { edit(id, touch: false) { $0.recording = nil } }
    }

    func acceptSpeakers(_ id: UUID, _ detected: AutomaticSpeakers) {
        guard note(id)?.transcript?.isEmpty == false else { return }
        edit(id) { $0.speakers = $0.speakers ?? MeetingSpeakers(); $0.speakers?.accept(detected) }
    }

    func undoSpeakerCorrection(_ id: UUID) {
        guard note(id)?.speakers?.canUndo == true else { return }
        edit(id) {
            $0.speakers?.undo()
            if $0.speakers?.isEmpty == true { $0.speakers = nil }
        }
    }

    /// Saves every pending note. One failure does not stop the others. Returns false if any
    /// note is still unsaved. The user is told when a note starts failing, and again whenever
    /// they ask for a save, but not on every automatic retry.
    @discardableResult func flush(requested: Bool = false) -> Bool {
        timer?.cancel()
        var problems: [String] = []
        for id in pending {
            do {
                if let item = note(id) { try library.save(item) }
                if activeJournal == id {
                    try MeetingDisk.removeIfPresent(library.journal(id).appending(path: "draft.json"))
                } else {
                    try MeetingDisk.removeIfPresent(library.journal(id))
                }
                changedTranscripts.remove(id)
                changedSpeakerTurns.remove(id)
                pending.remove(id)
                failing.remove(id)
            } catch {
                if failing.insert(id).inserted || requested {
                    problems.append("“\(note(id)?.heading ?? "A note")” is not saved. " + error.localizedDescription)
                }
            }
        }
        if !problems.isEmpty { error = problems.sorted().joined(separator: "\n") }
        return pending.isEmpty
    }

    func delete(_ id: UUID) -> Bool {
        do {
            guard activeJournal != id, let item = note(id) else { return false }
            flush(requested: true)
            guard !pending.contains(id) else { return false }
            try library.move(id, to: library.trash)
            deleted.insert(item, at: 0)
            notes.removeAll { $0.id == id }
            pending.remove(id)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func restore(_ id: UUID) {
        guard let item = deleted.first(where: { $0.id == id }) else { return }
        do {
            try library.trash.move(id, to: library)
            deleted.removeAll { $0.id == id }
            notes.append(item)
        } catch { self.error = error.localizedDescription }
    }

    func purge(_ id: UUID) {
        guard deleted.contains(where: { $0.id == id }) else { return }
        do {
            try library.removeStagingFiles(id)
            try library.trash.removeStagingFiles(id)
            for name in try FileManager.default.contentsOfDirectory(atPath: library.folder.path)
                where name.hasPrefix(id.uuidString + ".preserved-") {
                try MeetingDisk.removeIfPresent(library.folder.appending(path: name))
            }
            try MeetingDisk.removeIfPresent(library.folder.appending(path: "Preserved journals").appending(path: id.uuidString))
            try library.trash.remove(id)
            deleted.removeAll { $0.id == id }
        }
        catch { self.error = error.localizedDescription }
    }

    func recover(_ id: UUID) {
        guard let item = recovered.first(where: { $0.id == id }) else { return }
        do {
            if FileManager.default.fileExists(atPath: library.file(id).path), (try? library.read(library.file(id))) == nil {
                let backup = library.folder.appending(path: id.uuidString + ".preserved-" + UUID().uuidString)
                try FileManager.default.copyItem(at: library.file(id), to: backup)
            }
            try library.save(item)
            if damagedJournals.contains(id) {
                let preserved = library.folder.appending(path: "Preserved journals").appending(path: id.uuidString)
                try MeetingDisk.directory(preserved)
                try FileManager.default.moveItem(at: library.journal(id), to: preserved.appending(path: UUID().uuidString))
                MeetingDisk.syncDirectory(preserved)
                MeetingDisk.syncDirectory(library.recoveryRoot)
                damagedJournals.remove(id)
            } else {
                try MeetingDisk.removeIfPresent(library.journal(id))
            }
            recovered.removeAll { $0.id == id }
            notes.append(item)
        } catch { self.error = error.localizedDescription }
    }

    private func finishJournal(untranscribed: Double) {
        guard let id = activeJournal else { return }
        segmentWriter.sync {}
        if note(id)?.transcript != nil, untranscribed >= TranscriptWorkspace.reportableGap {
            edit(id) { $0.untranscribedSeconds = untranscribed }
        }
        activeJournal = nil
        pending.insert(id)
        flush()
    }

    func connect(_ session: SessionController) {
        speakerFinder.yield(to: session)
        session.onRecordingDeleted = { [weak self] in self?.unlinkRecording($0) }
        session.onCaptureBegin = { [weak self] in
            guard let self else { return }
            if let draft = note(selected), draft.isMeeting == true, draft.duration == nil, draft.transcript == nil {
                captureNote = draft.id
            } else {
                captureNote = create(meeting: true)
            }
            if let draft = note(captureNote) {
                activeJournal = draft.id
                recordedRevisions.removeAll()
                do { try library.beginCapture(draft) } catch { self.error = error.localizedDescription }
            }
        }
        session.onCaptureClosed = { [weak self, weak session] in
            self?.finishJournal(untranscribed: session?.transcript.untranscribedSeconds ?? 0)
        }
        // Published once the recorder has created the folder the user asked to keep.
        recordingLink = session.$directory.sink { [weak self] folder in
            guard let self, let id = activeJournal, id == captureNote,
                  let recording = folder.flatMap({ UUID(uuidString: $0.lastPathComponent) }),
                  note(id)?.recording != recording else { return }
            edit(id) { $0.recording = recording }
        }
        session.transcript.onProgress = { [weak self, weak session] segments in
            guard let self, session?.keepCurrentTranscript == true, let id = activeJournal else { return }
            let updates = segments.filter { $0.isFinal && self.recordedRevisions[$0.id] != $0.revision }
            guard !updates.isEmpty else { return }
            for segment in updates { recordedRevisions[segment.id] = segment.revision }
            let destination = library
            segmentWriter.async { [weak self] in
                for segment in updates {
                    do { try destination.writeSegment(segment, for: id) }
                    catch {
                        let message = error.localizedDescription
                        Task { @MainActor [weak self] in
                            guard let self, self.activeJournal == id else { return }
                            self.recordedRevisions.removeValue(forKey: segment.id)
                            self.error = message
                        }
                    }
                }
            }
        }
        session.onDuration = { [weak self] seconds in
            guard let self, let id = captureNote, seconds > 0 else { return }
            edit(id) { $0.duration = ($0.duration ?? 0) + seconds }
            flush()
        }
        session.transcript.onFinalized = { [weak self, weak session] segments in
            guard let self, let id = activeJournal else { return }
            if session?.keepCurrentTranscript == true {
                // The authoritative timeline already has ordering and reconciliation applied.
                edit(id) { $0.transcript = segments.filter(\.isFinal) }
            }
            if session?.closingCaptureJournal == true { finishJournal(untranscribed: session?.transcript.untranscribedSeconds ?? 0) }
            else { flush() }

        }
    }
}
