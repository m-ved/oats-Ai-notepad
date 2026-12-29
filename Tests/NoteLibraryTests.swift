import XCTest
@testable import MeetingEngine

final class NoteLibraryTests: XCTestCase {
    func testSaveUpdateSearchAndDelete() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = NoteLibrary(folder: folder)
        XCTAssertTrue(try library.load().isEmpty)
        var item = LocalNote(title: "Planning", body: "नमस्ते")
        try library.save(item)
        item.favorite = true
        try library.save(item)
        XCTAssertEqual(try library.load(), [item])
        XCTAssertTrue(item.matches("planning"))
        XCTAssertTrue(item.matches("नमस्ते"))
        try library.remove(item.id)
        XCTAssertTrue(try library.load().isEmpty)
    }

    func testSeparateNotesWithSameTitle() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = NoteLibrary(folder: folder)
        let first = LocalNote(title: "Review", modified: .distantPast)
        let next = LocalNote(title: "Review")
        try library.save(first)
        try library.save(next)
        XCTAssertEqual(try library.load(), [next, first])
    }
}
