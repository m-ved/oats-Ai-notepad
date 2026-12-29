import XCTest
@testable import MeetingEngine

@MainActor
final class MeetingLibraryIntegrationTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: folder); super.tearDown() }

    func testDebouncePersistsLatestUnicodeEditAndCollection() async throws {
        let library = NoteLibrary(folder: folder)
        let store = MeetingLibraryStore(library: library)
        let id = store.create(meeting: true)
        store.edit(id) { $0.title = "Planning"; $0.body = "पहला" }
        store.edit(id) { $0.body = "अगली meeting"; $0.collection = "Research"; $0.favorite = true }
        XCTAssertTrue(store.pending.contains(id))
        try await Task.sleep(for: .seconds(1))
        let note = try XCTUnwrap(library.load().first)
        XCTAssertEqual(note.body, "अगली meeting")
        XCTAssertEqual(note.collection, "Research")
        XCTAssertTrue(note.matches("planning") && note.favorite && note.matches("अगली"))
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.delete(id))
        XCTAssertTrue(try library.load().isEmpty)
    }

    func testFailedSaveRetainsDraftForRetry() throws {
        try Data().write(to: folder)
        let store = MeetingLibraryStore(library: NoteLibrary(folder: folder))
        let id = store.create(meeting: false)
        store.edit(id) { $0.body = "Keep this draft" }
        XCTAssertFalse(store.flush())
        XCTAssertNotNil(store.error)
        XCTAssertTrue(store.pending.contains(id))
        try FileManager.default.removeItem(at: folder)
        XCTAssertTrue(store.flush())
        XCTAssertEqual(try NoteLibrary(folder: folder).load().first?.body, "Keep this draft")
    }

    func testOneFailingNoteDoesNotBlockTheOthers() throws {
        let library = NoteLibrary(folder: folder)
        let store = MeetingLibraryStore(library: library)
        let blocked = store.create(meeting: false), other = store.create(meeting: false)
        store.edit(blocked) { $0.title = "Budget"; $0.body = "Keep me" }
        store.edit(other) { $0.body = "Save me" }
        // A folder in the way makes only this note's file impossible to replace.
        try FileManager.default.removeItem(at: library.file(blocked))
        try FileManager.default.createDirectory(at: library.file(blocked).appending(path: "x"), withIntermediateDirectories: true)
        XCTAssertFalse(store.flush())
        XCTAssertEqual(store.pending, [blocked])
        XCTAssertEqual(store.failing, [blocked])
        XCTAssertTrue(store.error?.contains("“Budget”") == true, store.error ?? "")
        XCTAssertEqual(try library.read(library.file(other)).body, "Save me")

        store.error = nil
        XCTAssertFalse(store.flush())
        XCTAssertNil(store.error, "Automatic retries stay quiet")
        XCTAssertFalse(store.flush(requested: true))
        XCTAssertNotNil(store.error, "A requested save reports the problem again")
        XCTAssertTrue(store.delete(other), "Other notes can still be deleted")
        XCTAssertFalse(store.delete(blocked), "Unsaved edits are never moved to the trash")
        XCTAssertEqual(store.note(blocked)?.body, "Keep me")

        try FileManager.default.removeItem(at: library.file(blocked))
        XCTAssertTrue(store.flush())
        XCTAssertTrue(store.failing.isEmpty)
        XCTAssertEqual(try library.read(library.file(blocked)).body, "Keep me")
    }

    func testUntranscribedAudioIsRecordedWithTheMeeting() throws {
        let library = NoteLibrary(folder: folder)
        let store = MeetingLibraryStore(library: library)
        let id = store.create(meeting: true)
        store.edit(id) { $0.transcript = []; $0.untranscribedSeconds = 754.4 }
        XCTAssertTrue(store.flush())
        let note = try library.read(library.file(id))
        XCTAssertEqual(note.untranscribedSeconds, 754.4)
        XCTAssertEqual(note.schemaVersion, 2)
        XCTAssertNil(TranscriptWorkspace.gapDescription(0.4))
        XCTAssertEqual(TranscriptWorkspace.gapDescription(754.4), "About 12 minutes, 34 seconds of audio was not transcribed.")
    }

    func testLegacyDocumentAndInterruptedReplacement() throws {
        let library = NoteLibrary(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID()
        let file = folder.appending(path: id.uuidString + ".json")
        try JSONSerialization.data(withJSONObject: ["id": id.uuidString, "title": "Legacy", "modified": 123,
                                                    "body": "Original", "favorite": true]).write(to: file)
        try Data("{".utf8).write(to: folder.appending(path: "replacement.tmp"))
        let store = MeetingLibraryStore(library: library)
        XCTAssertEqual(store.note(id)?.body, "Original")
        store.edit(id) { $0.title = "Renamed" }
        XCTAssertTrue(store.flush())
        let note = try XCTUnwrap(library.load().first)
        XCTAssertEqual(note.schemaVersion, 2)
        XCTAssertNil(note.transcript)
        XCTAssertTrue(note.favorite)
    }

    func testFailedReplacementPreservesLastReadableDocument() throws {
        let library = NoteLibrary(folder: folder)
        var note = LocalNote(title: "Review", body: "Last saved text")
        try library.save(note)
        let original = note
        note.duration = .nan
        note.body = "Uncommitted replacement"
        XCTAssertThrowsError(try library.save(note))
        XCTAssertEqual(try library.load(), [original])
    }

    func testUnreadableItemLeavesOtherRecordsAvailable() throws {
        let library = NoteLibrary(folder: folder)
        let note = LocalNote(title: "Readable")
        try library.save(note)
        let damaged = folder.appending(path: UUID().uuidString + ".json")
        let contents = Data("{".utf8)
        try contents.write(to: damaged)
        let store = MeetingLibraryStore(library: library)
        XCTAssertEqual(store.notes, [note])
        XCTAssertNotNil(store.error)
        XCTAssertEqual(try Data(contentsOf: damaged), contents)
    }

    func testUnicodeExportsIncludeRequestedSectionsAndTiming() {
        let note = LocalNote(title: "निर्णय", body: "Next steps लिखें")
        let line = TranscriptionSegment(meetingID: note.id, sourceStream: .application, startTime: 2.5,
            endTime: 3, text: "आज review करें", isFinal: true, providerID: "test", modelID: "test")
        let markdown = MeetingExport.document(note, segments: [line], markdown: true, timestamps: true)
        XCTAssertEqual(markdown, "# निर्णय\n\n## Notes\n\nNext steps लिखें\n\n## Transcript\n\n[00:00:02.500] Application audio: आज review करें\n")
        let plain = MeetingExport.document(note, segments: [line], markdown: false, timestamps: false)
        XCTAssertEqual(plain, "निर्णय\n\nNotes\n\nNext steps लिखें\n\nTranscript\n\nApplication audio: आज review करें\n")
    }
}
