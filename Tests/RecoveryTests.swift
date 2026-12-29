import AppKit
import XCTest
@testable import MeetingEngine

@MainActor
final class RecoveryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: root); super.tearDown() }

    func testInterruptedEditCanBeRecoveredTwiceAcrossProcessLifetimes() throws {
        let library = NoteLibrary(folder: root)
        let original = LocalNote(title: "Weekly", body: "old")
        try library.save(original)
        var store: MeetingLibraryStore? = MeetingLibraryStore(library: library)
        store?.edit(original.id) { $0.body = "अगली बार review" }
        store = nil
        let recovered = MeetingLibraryStore(library: library)
        XCTAssertEqual(recovered.recovered.first?.body, "अगली बार review")
        XCTAssertTrue(recovered.notes.isEmpty)
        recovered.recover(original.id)
        recovered.recover(original.id)
        let clean = MeetingLibraryStore(library: library)
        XCTAssertEqual(clean.notes.map(\.body), ["अगली बार review"])
        XCTAssertTrue(clean.recovered.isEmpty)
    }

    func testPartialCaptureKeepsHighestRevisionOnceAndRecoverIsIdempotent() throws {
        let library = NoteLibrary(folder: root)
        let note = LocalNote(isMeeting: true)
        try library.save(note)
        try library.beginCapture(note)
        var line = TranscriptionSegment(meetingID: UUID(), sourceStream: .application, startTime: 2,
                                        endTime: 3, text: "draft", isFinal: true, providerID: "fixture", modelID: "fixture")
        try library.writeSegment(line, for: note.id)
        line.revision += 1
        line.text = "नमस्ते team"
        try library.writeSegment(line, for: note.id)
        var item = note
        item.transcript = [line]
        try library.save(item) // crash after committing the document but before removing the journal
        let store = MeetingLibraryStore(library: library)
        XCTAssertEqual(store.recovered.first?.transcript, [line])
        store.recover(item.id)
        XCTAssertEqual(try library.load().first?.transcript, [line])
    }

    func testCorruptJournalSalvagesReadableWorkAndRetainsOriginalUntilPurge() throws {
        let library = NoteLibrary(folder: root)
        let item = LocalNote(title: "Salvage", body: "Saved notes")
        try library.save(item)
        try library.beginCapture(item)
        let bad = library.journal(item.id).appending(path: UUID().uuidString + ".segment")
        try Data("{".utf8).write(to: bad)
        let store = MeetingLibraryStore(library: library)
        XCTAssertNotNil(store.error)
        XCTAssertEqual(store.recovered, [item])
        store.recover(item.id)
        let preserved = root.appending(path: "Preserved journals").appending(path: item.id.uuidString)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: preserved.path).count, 1)
        XCTAssertEqual(store.note(item.id)?.body, "Saved notes")
        XCTAssertTrue(store.delete(item.id))
        store.purge(item.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: preserved.path))
    }

    func testEditingHistoricalTranscriptStagesOnlyNewNoteText() throws {
        let library = NoteLibrary(folder: root)
        var item = LocalNote(title: "Earlier")
        item.transcript = [TranscriptionSegment(meetingID: item.id, sourceStream: .application, startTime: 0, endTime: 1,
            text: "historical segment", isFinal: true, providerID: "fixture", modelID: "fixture")]
        try library.save(item)
        let store = MeetingLibraryStore(library: library)
        store.edit(item.id) { $0.body = "Updated" }
        let draft = try String(contentsOf: library.journal(item.id).appending(path: "draft.json"), encoding: .utf8)
        XCTAssertFalse(draft.contains("historical segment"))
        let resumed = MeetingLibraryStore(library: library)
        XCTAssertEqual(resumed.recovered.first?.transcript, item.transcript)
    }

    func testTrashRestorePurgeAndRelaunch() throws {
        let library = NoteLibrary(folder: root)
        let store = MeetingLibraryStore(library: library)
        let id = store.create(meeting: true)
        store.edit(id) { $0.body = "Keep पहचान" }
        XCTAssertTrue(store.delete(id))
        let next = MeetingLibraryStore(library: library)
        XCTAssertNil(next.note(id))
        XCTAssertEqual(next.deleted.first?.body, "Keep पहचान")
        next.restore(id)
        XCTAssertEqual(next.note(id)?.body, "Keep पहचान")
        next.purge(id) // live records cannot be purged
        XCTAssertNotNil(next.note(id))
        XCTAssertTrue(next.delete(id))
        next.purge(id)
        XCTAssertTrue(try library.trash.load().isEmpty)
        XCTAssertTrue(try library.load().isEmpty)
    }

    func testRealPermissionFailureCancelsQuitAndRetryPersists() throws {
        let library = NoteLibrary(folder: root)
        let store = MeetingLibraryStore(library: library)
        let id = store.create(meeting: false)
        let delegate = AppDelegate()
        delegate.library = store
        var presentedFailure = false
        delegate.reopenLibrary = { presentedFailure = true }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        store.edit(id) { $0.body = "Pending" }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateCancel)
        XCTAssertTrue(store.pending.contains(id))
        XCTAssertTrue(presentedFailure)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
        XCTAssertEqual(try library.load().first?.body, "Pending")
    }

    func testFullDiskAtCommitKeepsPriorFileAndRemovesTemporaryCopy() throws {
        let library = NoteLibrary(folder: root)
        let note = LocalNote(body: "Saved")
        try library.save(note)
        var replacement = note
        replacement.body = "Pending"
        XCTAssertThrowsError(try MeetingDisk.write(replacement, to: library.file(note.id)) {
            throw POSIXError(.ENOSPC)
        })
        XCTAssertEqual(try library.load(), [note])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [note.id.uuidString + ".json"])
    }

    func testNativeSaveAndFolderDialogsCanCancel() async throws {
        try MeetingDisk.directory(root)
        let note = LocalNote(title: "अगली meeting")
        let save = MeetingExport.makePanel(for: note, markdown: true)
        let folder = TranscriptWorkspace.modelFolderPanel()
        XCTAssertEqual(save.nameFieldStringValue, "अगली meeting.md")
        XCTAssertTrue(folder.canChooseDirectories)
        XCTAssertFalse(folder.canChooseFiles)
        let parent = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.orderBack(nil)
        defer { parent.close() }
        for panel in [save, folder] {
            panel.directoryURL = root
            let response = await withCheckedContinuation { continuation in
                panel.beginSheetModal(for: parent) { continuation.resume(returning: $0) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { panel.cancel(nil) }
            }
            XCTAssertEqual(response, .cancel)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testNativeSaveDialogWritesUnicodeExport() throws {
        try MeetingDisk.directory(root)
        let item = LocalNote(title: "Decision", body: "कल review")
        let panel = MeetingExport.makePanel(for: item, markdown: true)
        panel.directoryURL = root
        let destination = root.resolvingSymlinksInPath()
        let accept = Timer(timeInterval: 0.6, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard panel.directoryURL?.resolvingSymlinksInPath().path == destination.path,
                      NSApp.modalWindow === panel else { panel.cancel(nil); return }
                NSApp.stopModal(withCode: .OK)
            }
        }
        let cancel = Timer(timeInterval: 4, repeats: false) { _ in MainActor.assumeIsolated { panel.cancel(nil) } }
        RunLoop.main.add(accept, forMode: .modalPanel)
        RunLoop.main.add(cancel, forMode: .modalPanel)
        defer { accept.invalidate(); cancel.invalidate() }
        try MeetingExport.save(item, segments: [], markdown: true, timestamps: true, using: panel)
        XCTAssertEqual(try String(contentsOf: root.appending(path: "Decision.md"), encoding: .utf8),
                       MeetingExport.document(item, segments: [], markdown: true, timestamps: true))
    }

    func testLargeLibraryAndEditJournalCost() throws {
        let library = NoteLibrary(folder: root)
        for index in 0..<1000 { try library.save(LocalNote(title: "Meeting \(index)", body: String(repeating: "Hindi और English. ", count: 24))) }
        let start = ProcessInfo.processInfo.systemUptime
        let store = MeetingLibraryStore(library: library)
        let load = ProcessInfo.processInfo.systemUptime - start
        XCTAssertEqual(store.notes.count, 1000)
        let id = try XCTUnwrap(store.notes.first?.id)
        var timings: [Double] = []
        for _ in 0..<100 {
            let before = ProcessInfo.processInfo.systemUptime
            store.edit(id) { $0.body.append("अ") }
            timings.append((ProcessInfo.processInfo.systemUptime - before) * 1000)
        }
        XCTAssertTrue(store.flush())
        timings.sort()
        print(String(format: "Oats storage benchmark: 1000 notes load %.1f ms, 100 edits p50 %.2f ms p95 %.2f ms max %.2f ms", load * 1000, timings[49], timings[94], timings[99]))
    }
}
