import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import MeetingEngine

// Installed only into a disposable copy of the XCTest target by check-host-recovery.zsh.
@MainActor
final class CrashHostProbe: XCTestCase {
    private let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "host-fixture")

    func testInterruptHostWithPendingNote() throws {
        guard let binary = Bundle.main.executableURL,
              binary.path.contains("/Build/Products/Debug/Oats AI-Notepad.app/"),
              fixture.path.contains("/oats-host-recovery."),
              !FileManager.default.fileExists(atPath: fixture.path) else {
            return XCTFail("A fresh isolated app-host fixture is required.")
        }
        let store = MeetingLibraryStore(library: NoteLibrary(folder: fixture))
        let id = store.create(meeting: true)
        let session = SessionController(monitor: false)
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 1280, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MeetingWorkspace(session: session, store: store, page: .editor))
        window.orderBack(nil)
        store.edit(id) { $0.title = "Interrupted host"; $0.body = "कल review करें" }
        guard store.pending.contains(id), store.error == nil else { return XCTFail("The draft checkpoint was not accepted.") }
        try Data("pending".utf8).write(to: fixture.appending(path: "ready-to-terminate"))
        kill(getpid(), SIGKILL)
        XCTFail("The test host unexpectedly survived SIGKILL")
    }

    func testRecoverInFreshHost() throws {
        let library = NoteLibrary(folder: fixture)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.appending(path: "ready-to-terminate").path))
        let store = MeetingLibraryStore(library: library)
        let restored = try XCTUnwrap(store.recovered.first)
        XCTAssertEqual(store.recovered.count, 1)
        XCTAssertEqual(restored.title, "Interrupted host")
        XCTAssertEqual(restored.body, "कल review करें")
        XCTAssertNil(restored.transcript)
        store.recover(restored.id)
        XCTAssertEqual(try library.load(), [restored])
        XCTAssertTrue(MeetingLibraryStore(library: library).recovered.isEmpty)
    }
}
