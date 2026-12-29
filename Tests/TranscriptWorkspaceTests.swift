import AVFoundation
import XCTest
@testable import MeetingEngine

@MainActor
final class TranscriptWorkspaceTests: XCTestCase {
    func testExplicitSelectionAndSavedDualSourceTranscript() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var model = try XCTUnwrap(ModelRegistry.provisionalCatalog.first { $0.providerID == "whisperkit" })
        model.location = folder
        model.installStatus = .installed
        let local = model
        let provider = TestOnlyStreamingProvider(id: local.providerID)
        let workspace = TranscriptWorkspace(provider: provider, discover: { _ in [local] })
        XCTAssertNil(workspace.begin(UUID()))
        workspace.enabled = true
        workspace.selectFolder(folder)
        try await waitUntil { !workspace.loading }
        XCTAssertEqual(workspace.selectedID, local.id)
        XCTAssertNil(workspace.loadedID)
        XCTAssertFalse(workspace.canBegin)
        workspace.load()
        try await waitUntil { !workspace.loading }
        XCTAssertTrue(workspace.canBegin, workspace.modelStatus)
        let scheduler = try XCTUnwrap(workspace.begin(UUID()))
        for (stream, time) in [(TranscriptionSourceStream.application, 2.0), (.microphone, 3.0)] {
            let samples = [Int16](repeating: 1600, count: 4000)
            scheduler.ingestPCM16(stream: stream, pcm16Data: samples.withUnsafeBytes { Data($0) },
                                  frameCount: 4000, hostTime: AVAudioTime.hostTime(forSeconds: time))
        }
        workspace.finish(directory: folder)
        await workspace.awaitFinalization()
        XCTAssertEqual(workspace.segments.map(\.sourceStream), [.application, .microphone])
        XCTAssertEqual(workspace.segments.last?.startTime ?? -1, 1.0, accuracy: 0.001)
        XCTAssertTrue(workspace.transcriptText.contains("Application:"))
        let saved = try JSONDecoder().decode([TranscriptionSegment].self,
                                             from: Data(contentsOf: folder.appendingPathComponent("transcript.json")))
        XCTAssertEqual(saved, workspace.segments)
        workspace.clear()
        XCTAssertTrue(workspace.segments.isEmpty)
        workspace.unload()
        try await waitUntil { !workspace.loading }
        XCTAssertNil(workspace.loadedID)
    }

    func testMemoryPressureLeavesACountOfUntranscribedAudio() async throws {
        let folder = FileManager.default.temporaryDirectory
        var model = try XCTUnwrap(ModelRegistry.provisionalCatalog.first { $0.providerID == "whisperkit" })
        model.location = folder
        model.installStatus = .installed
        let local = model
        let workspace = TranscriptWorkspace(provider: TestOnlyStreamingProvider(id: local.providerID), discover: { _ in [local] })
        workspace.enabled = true
        workspace.selectFolder(folder)
        try await waitUntil { !workspace.loading }
        workspace.load()
        try await waitUntil { !workspace.loading }
        let scheduler = try XCTUnwrap(workspace.begin(UUID()))
        workspace.criticalMemoryPressure()
        try await waitUntil { !workspace.active }
        XCTAssertTrue(workspace.status.contains("memory ran low"), workspace.status)
        // The recorder keeps feeding the scheduler it was given.
        scheduler.ingestPCM16(stream: .application, pcm16Data: Data(count: 96_000), frameCount: 48_000, hostTime: 1)
        XCTAssertEqual(workspace.untranscribedSeconds, 3, accuracy: 1e-6)
        workspace.clearDisplay()
        XCTAssertEqual(workspace.untranscribedSeconds, 0)
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The workspace did not finish the requested operation.")
    }
}
