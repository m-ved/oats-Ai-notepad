import AppKit
import SwiftUI
import XCTest
@testable import MeetingEngine

@MainActor
private func capture<V: View>(_ view: V, _ name: String, _ width: Int, _ height: Int, dark: Bool = false, sidebarWidth: CGFloat? = nil, directory: URL) throws {
    let size = NSSize(width: width, height: height)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height))
    window.contentView = host
    window.setContentSize(size)
    window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
    window.orderBack(nil)
    defer { window.close() }
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    if let sidebarWidth {
        func split(in view: NSView) -> NSSplitView? {
            if let native = view as? NSSplitView { return native }
            return view.subviews.lazy.compactMap { split(in: $0) }.first
        }
        let divider = try XCTUnwrap(split(in: host))
        divider.setPosition(sidebarWidth, ofDividerAt: 0)
        divider.layoutSubtreeIfNeeded()
        XCTAssertEqual(divider.arrangedSubviews[0].frame.width, sidebarWidth, accuracy: 2)
    }
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
}

@MainActor
final class WorkspaceVisualTests: XCTestCase {
    static func captureActive(_ session: SessionController, store: MeetingLibraryStore) throws {
        let images = FileManager.default.temporaryDirectory.appending(path: "OatsWorkspaceScreenshots")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let panel = RecordingControlsPanel.shared.makePanel(session)
        panel.setFrameOrigin(NSPoint(x: -12000, y: -12000))
        panel.orderBack(nil)
        defer { panel.close() }
        let controls = try XCTUnwrap(panel.contentView)
        controls.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(controls.bitmapImageRepForCachingDisplay(in: controls.bounds))
        controls.cacheDisplay(in: controls.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: images.appending(path: "10-floating-panel.png"))
        try capture(MeetingWorkspace(session: session, store: store, page: .editor),
                    "09-active-synthetic", 1440, 900, directory: images)
    }

    func testIdleWorkspaceCost() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 1280, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        func sample() async throws -> (Double, Double) {
            try await Task.sleep(for: .milliseconds(350))
            var sampler = PerformanceSampler()
            _ = sampler.read()
            try await Task.sleep(for: .seconds(3))
            let result = sampler.read()
            return (try XCTUnwrap(result.cpu), try XCTUnwrap(result.memory))
        }
        window.contentView = NSHostingView(rootView: Color.clear)
        let before = try await sample()
        let library = NoteLibrary(folder: root)
        for i in 0..<250 { try library.save(LocalNote(title: "Review \(i)", body: "Synthetic planning notes.")) }
        let store = MeetingLibraryStore(library: library)
        window.contentView = NSHostingView(rootView: MeetingWorkspace(session: SessionController(monitor: false), store: store))
        let after = try await sample()
        print(String(format: "Oats idle UI benchmark: blank %.2f%% %.1f MB; 250-note dashboard %.2f%% %.1f MB", before.0, before.1, after.0, after.1))
    }

    func testProductionViewsWithIsolatedLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = FileManager.default.temporaryDirectory.appending(path: "OatsWorkspaceScreenshots")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        print("Workspace screenshots at " + images.path)
        let store = MeetingLibraryStore(library: NoteLibrary(folder: root))
        let session = SessionController(monitor: false)
        func workspace(_ page: MeetingWorkspace.Page) -> MeetingWorkspace {
            MeetingWorkspace(session: session, store: store, page: page)
        }
        try capture(workspace(.home), "01-empty", 1280, 800, directory: images)
        for (title, body) in [
            ("Design review", "Review the revised sidebar and confirm the next round of interviews."),
            ("Research planning", "Discuss who will facilitate the next study."),
            ("Monday stand-up", "The team reviewed the first field notes.")
        ] {
            let id = store.create(meeting: false)
            store.edit(id) { $0.title = title; $0.body = body; $0.collection = "Design" }
        }
        let meeting = store.create(meeting: true)
        store.edit(meeting) {
            $0.title = "Product and inference sync — multilingual transcription and the December usability review"
            $0.body = "Discussion notes\n\nCompare microphone and application audio labels.\n\nअगली meeting में नई timeline की समीक्षा करेंगे।"
            $0.favorite = true
            $0.collection = "Design"
            $0.duration = 1234
            $0.transcript = (0..<180).map { i in
                TranscriptionSegment(meetingID: meeting, sourceStream: i.isMultiple(of: 2) ? .microphone : .application,
                    startTime: Double(i * 5), endTime: Double(i * 5 + 3),
                    text: i.isMultiple(of: 2) ? "Review the timing of the transcript alongside the written notes." : "हाँ, अगली meeting में इसे फिर देखें।",
                    isFinal: true, providerID: "fixture", modelID: "fixture")
            }
        }
        XCTAssertTrue(store.flush())
        try capture(workspace(.home), "02-library", 1440, 900, directory: images)
        try capture(workspace(.editor), "03-transcript-dark", 1512, 982, dark: true, directory: images)
        try capture(workspace(.editor), "04-transcript-light", 1280, 800, directory: images)
        let lines = store.note(meeting)?.transcript ?? []
        for (offset, name) in ["Priya", "Daniel"].enumerated() {
            let ids = lines.enumerated().filter { $0.offset % 4 == 1 + offset * 2 }.map(\.element.id)
            store.correctSpeakers(meeting, .assign(segments: ids, speaker: .numbered(offset + 1)))
            store.correctSpeakers(meeting, .rename(speaker: .numbered(offset + 1), name: name))
        }
        store.correctSpeakers(meeting, .assign(segments: [lines[3].id], speaker: nil))
        store.edit(meeting) { $0.untranscribedSeconds = 42 }
        try capture(workspace(.editor), "15-speakers", 1440, 900, directory: images)
        try capture(workspace(.editor), "16-speakers-dark-narrow", 640, 760, dark: true, directory: images)
        if let item = store.note(meeting) {
            try capture(FindSpeakersPanel(finder: store.speakerFinder, item: item, busy: false, store: store).background(MEColors.elevated),
                        "17-find-speakers", 412, 330, directory: images)
        }
        let audio = root.appending(path: "Audio")
        for (index, name) in ["Google Chrome [PID 410]", "zoom.us [PID 882]", "Safari [PID 97]"].enumerated() {
            let folder = audio.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let day = ISO8601DateFormatter().string(from: Date().addingTimeInterval(Double(index) * -86_400))
            try JSONSerialization.data(withJSONObject: ["status": index == 2 ? "open" : "finalized", "startedAt": day, "application": name])
                .write(to: folder.appending(path: "session_metadata.json"))
            for wave in ["system.wav", "microphone.wav"] {
                try Data().write(to: folder.appending(path: wave))
                let handle = try FileHandle(forWritingTo: folder.appending(path: wave))
                try handle.truncate(atOffset: UInt64(32_000 * (1234 + index * 700))) // sparse
                try handle.close()
            }
            if index == 0 { store.edit(meeting, touch: false) { $0.recording = UUID(uuidString: folder.lastPathComponent) } }
        }
        let shelf = RecordingShelf(root: audio)
        try capture(RecordingsPage(shelf: shelf, finder: store.speakerFinder, store: store, session: session, busy: false, open: { _ in })
            .background(MEColors.canvas), "18-recordings", 1000, 560, directory: images)
        try capture(workspace(.home), "05-resized-sidebar", 1440, 900, sidebarWidth: 270, directory: images)
        session.transcript.enabled = true
        try capture(workspace(.models), "06-models", 1280, 800, dark: true, directory: images)
        _ = store.create(meeting: true)
        session.phase = .failed
        session.micPermission = "Denied"
        session.message = "Microphone access is required. Review Microphone in Privacy & Security, then retry."
        try capture(workspace(.editor), "07-permission-denied", 1440, 900, directory: images)
        try capture(workspace(.editor), "08-narrow", 640, 760, directory: images)
        try capture(workspace(.preferences), "11-storage", 1280, 800, directory: images)
        try capture(LocalOnboarding(finish: {}, models: {}), "12-onboarding", 500, 260, directory: images)
        XCTAssertTrue(store.delete(meeting))
        try capture(workspace(.trash), "13-deleted", 1280, 800, directory: images)
        let library = NoteLibrary(folder: root)
        let interrupted = LocalNote(title: "Interrupted design review", body: "अगली meeting", isMeeting: true)
        try library.beginCapture(interrupted)
        let relaunched = MeetingLibraryStore(library: library)
        try capture(MeetingWorkspace(session: SessionController(monitor: false), store: relaunched),
                    "14-recovery", 1280, 800, directory: images)

    }
}
