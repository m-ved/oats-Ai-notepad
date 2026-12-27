import AVFoundation
import XCTest
@testable import MeetingEngine

private actor TestWindowDecoder {
    var lengths: [Int] = []
    func decode(_ samples: [Float]) -> [DecodedSpeechSpan] {
        lengths.append(samples.count)
        return [DecodedSpeechSpan(start: 0, end: Double(samples.count) / 16_000,
                                  text: "decoded \(samples.count) samples")]
    }
}

final class LiveWindowTests: XCTestCase {
    private let config = TranscriptionConfiguration(meetingID: UUID(), sourceStream: .application, modelID: "fixture")
    private func chunk(_ index: Int, level: Float, start: Double = 12) -> AudioChunk {
        let t = start + 0.25 * Double(index)
        return .fromFloat32([Float](repeating: level, count: 4000), sequence: UInt64(index), sourceStream: .application,
                            startTimeSeconds: t, sourceHostTime: AVAudioTime.hostTime(forSeconds: t))
    }

    func testPartialReplacedByFinalWithoutDuplicateText() async throws {
        let decoder = TestWindowDecoder()
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture", partialSeconds: 0.5) {
            samples, _ in await decoder.decode(samples)
        }
        let timeline = TranscriptTimeline(meetingID: config.meetingID)
        let collector = Task {
            for try await event in session.events { await timeline.ingest(event) }
        }
        for i in 0..<3 { try await session.submit(chunk(i, level: 0.2)) }
        let result = try await session.finish()
        try await collector.value
        let final = await timeline.snapshot()
        let lengths = await decoder.lengths
        XCTAssertEqual(lengths, [8_000, 12_000])
        XCTAssertEqual(result.segments, final.segments.map { s in var v = s; v.revision = 1; return v })
        XCTAssertEqual(final.segments.count, 1)
        XCTAssertEqual(final.segments[0].startTime, 12, accuracy: 0.001)
        XCTAssertEqual(final.segments[0].endTime, 12.75, accuracy: 0.001)
        XCTAssertEqual(final.segments[0].sourceStream, .application)
        XCTAssertTrue(final.segments[0].isFinal)
    }

    func testSilenceSkipsInferenceAndCachedPrefixFinalizesWithoutReprocessing() async throws {
        let decoder = TestWindowDecoder()
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture", partialSeconds: 0.5) {
            samples, _ in await decoder.decode(samples)
        }
        for i in 0..<15 { try await session.submit(chunk(i, level: (2...3).contains(i) ? 0.25 : 0)) }
        let result = try await session.finish()
        let lengths = await decoder.lengths
        XCTAssertEqual(lengths, [8000])
        XCTAssertEqual(result.segments.count, 1)
        XCTAssertEqual(result.segments[0].startTime, 12.5, accuracy: 0.001)
        XCTAssertEqual(result.segments[0].endTime, 13, accuracy: 0.001)
    }

    func testOrderedBoundaryFlushSeparatesDiscontinuousSpeech() async throws {
        let decoder = TestWindowDecoder()
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture") {
            samples, _ in await decoder.decode(samples)
        }
        try await session.submit(chunk(0, level: 0.2))
        let gap = AudioDiscontinuityReference(sourceStream: .application, timestampSeconds: 28, hostTime: 0, reason: "resume")
        await session.markDiscontinuity(gap)
        try await session.submit(chunk(0, level: 0.2, start: 28))
        let result = try await session.finish()
        XCTAssertEqual(result.segments.map(\.startTime), [12, 28])
        XCTAssertEqual(result.segments[1].discontinuityReferences, [gap])
    }

    func testExplicitAnchorSurvivesReverseArrivalAndAccurateSplitHostTimes() async {
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25)
        scheduler.anchorIfNeeded(at: AVAudioTime.hostTime(forSeconds: 10))
        let pcm = Data(repeating: 0, count: 16_000)
        scheduler.ingestPCM16(stream: .application, pcm16Data: pcm, frameCount: 8000, hostTime: AVAudioTime.hostTime(forSeconds: 13))
        scheduler.ingestPCM16(stream: .microphone, pcm16Data: pcm, frameCount: 8000, hostTime: AVAudioTime.hostTime(forSeconds: 11))
        scheduler.finish()
        var mic: [AudioChunk] = []
        for await c in scheduler.chunkStream(for: .microphone) { mic.append(c) }
        var app: [AudioChunk] = []
        for await c in scheduler.chunkStream(for: .application) { app.append(c) }
        XCTAssertEqual(mic.map(\.startTimeSeconds), [1, 1.25])
        XCTAssertEqual(app.map(\.startTimeSeconds), [3, 3.25])
        XCTAssertEqual(AVAudioTime.seconds(forHostTime: app[1].sourceHostTime), 13.25, accuracy: 0.000001)
    }

    func testSlowConsumerCannotBypassBoundedQueue() async {
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 2)
        var iterator = scheduler.chunkStream(for: .application).makeAsyncIterator()
        let pcm = Data(repeating: 0, count: 8_000)
        for i in 0..<12 {
            scheduler.ingestPCM16(stream: .application, pcm16Data: pcm, frameCount: 4000,
                                  hostTime: AVAudioTime.hostTime(forSeconds: 10 + 0.25 * Double(i)))
            await Task.yield()
        }
        scheduler.finish()
        let counts = scheduler.backpressureMetrics(for: .application)
        XCTAssertEqual(counts.bufferedChunks, 2)
        XCTAssertEqual(counts.droppedChunks, 10)
        let first = await iterator.next()
        XCTAssertEqual(first?.discontinuities.first?.missingDurationSeconds, 2.5)
    }
}

private actor WindowFixtureProvider: TranscriptionProvider {
    nonisolated let id = "whisperkit"
    nonisolated let displayName = "Window fixture"
    nonisolated let capabilities: TranscriptionCapabilities = {
        var value = TranscriptionCapabilities.unverifiedDefault
        value.supportsOfflineInference = true
        return value
    }()
    var loadedModelID: String?
    func discoverModels() async -> [TranscriptionModel] { [] }
    func loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws { loadedModelID = model.id }
    func unloadModel() async { loadedModelID = nil }
    func cleanup() async { loadedModelID = nil }
    func makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession {
        WindowedTranscriptionSession(configuration: configuration, providerID: id) { samples, config in
            if config.sourceStream == .microphone { throw TranscriptionError.inferenceFailed(providerID: "fixture", message: "Fixture failure") }
            return [DecodedSpeechSpan(start: 0, end: Double(samples.count) / 16_000, text: "fixture speech")]
        }
    }
}

extension LiveWindowTests {
    func testManagerFinishReportsTransportLossAndIsolatesDecoderFailure() async throws {
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 2)
        let tone = chunk(0, level: 0.25)
        for i in 0..<4 {
            for source in TranscriptionSourceStream.allCases {
                scheduler.ingestPCM16(stream: source, pcm16Data: tone.pcm16Data, frameCount: tone.frameCount,
                                      hostTime: AVAudioTime.hostTime(forSeconds: 1 + Double(i) / 4))
            }
        }
        let manager = TranscriptionManager()
        await manager.register(provider: WindowFixtureProvider())
        try await manager.loadLocalModel(ModelRegistry.provisionalCatalog[0])
        _ = try await manager.startSession(meetingID: UUID(), scheduler: scheduler)
        let results = await manager.finishSession()
        let app = try XCTUnwrap(results[.application])
        XCTAssertEqual(app.droppedChunks, 2)
        XCTAssertEqual(app.lostCoverageSeconds, 0.5, accuracy: 1e-6)
        let errors = await manager.errorsByStream()
        XCTAssertNotNil(errors[.microphone])
        XCTAssertNil(errors[.application])
        let metrics = await manager.backpressureMetrics()
        XCTAssertEqual(metrics[.microphone]?.lostCoverageSeconds, 1)
        XCTAssertEqual(app.segments.first?.text, "fixture speech")
        await manager.clearCompletedTranscript()
        let cleared = await manager.timelineSnapshot()
        XCTAssertNil(cleared)
        await manager.cleanup()
    }
}
