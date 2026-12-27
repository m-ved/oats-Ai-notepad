import XCTest
@testable import MeetingEngine

final class ASRBaselineTests: XCTestCase {
    func testProductionWindowDefaultsRemainUnchanged() async {
        let config = TranscriptionConfiguration(meetingID: UUID(), sourceStream: .microphone, modelID: "fixture")
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture") { _, _ in [] }
        XCTAssertEqual(session.configuration.chunkDurationSeconds, 1.0)
        XCTAssertEqual(session.configuration.modelID, "fixture")
        XCTAssertEqual(session.configuration.language, .auto)
        let unfinalized = await session.unfinalizedAudioSeconds
        XCTAssertEqual(unfinalized, 0)
    }

    func testExistingWERHelperStillRequiresReferenceText() {
        XCTAssertNil(BenchmarkErrorRates.wordErrorRate(reference: "", hypothesis: "hello"))
        XCTAssertEqual(BenchmarkErrorRates.wordErrorRate(reference: "the blue folder", hypothesis: "the blue folder"), 0)
        XCTAssertEqual(BenchmarkErrorRates.characterErrorRate(reference: "abc", hypothesis: "abc"), 0)
    }

    func testSchedulerDefaultsUsedByTheLiveAppAreDocumented() {
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 48)
        XCTAssertEqual(scheduler.chunkDurationSeconds, 0.25)
        XCTAssertEqual(scheduler.targetFramesPerChunk, 4000)
    }
}
