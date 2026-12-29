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
        XCTAssertEqual(lengths, [12_800], "0.3 s of lead-in and 0.5 s of speech, decoded once")
        XCTAssertEqual(result.segments.count, 1)
        XCTAssertEqual(result.segments[0].startTime, 12.2, accuracy: 0.001)
        XCTAssertEqual(result.segments[0].endTime, 13, accuracy: 0.001)
    }

    func testLongSpeechIsCutAtTheQuietestMomentAndNothingIsLost() async throws {
        let decoder = TestWindowDecoder()
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture", partialSeconds: 60, windowSeconds: 4) {
            samples, _ in await decoder.decode(samples)
        }
        // Six seconds without a real pause. Speech only dips between 2.5 s and 2.75 s.
        for i in 0..<24 { try await session.submit(chunk(i, level: i == 10 ? 0.02 : 0.2)) }
        let result = try await session.finish()
        let lengths = await decoder.lengths
        XCTAssertEqual(lengths.reduce(0, +), 24 * 4000, "Every sample is decoded exactly once")
        XCTAssertEqual(lengths.count, 2)
        let cut = result.segments[0].endTime - 12
        XCTAssertGreaterThan(cut, 2.5)
        XCTAssertLessThan(cut, 2.75)
        XCTAssertEqual(result.segments[1].startTime, result.segments[0].endTime, accuracy: 1e-6)
        let host = try XCTUnwrap(result.segments[1].sourceHostTime)
        XCTAssertEqual(AVAudioTime.seconds(forHostTime: host), 12 + cut, accuracy: 1e-4)
    }

    func testUnbrokenLoudSpeechStillMovesForward() {
        let cut = WindowedTranscriptionSession.quietestCut([Float](repeating: 0.3, count: 64_000))
        XCTAssertGreaterThan(cut, 32_000)
        XCTAssertLessThanOrEqual(cut, 64_000)
        XCTAssertEqual(WindowedTranscriptionSession.quietestCut([0.1, 0.2]), 2)
    }

    func testPreviewIsRefreshedWhileSpeechContinues() async throws {
        let decoder = TestWindowDecoder()
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture", partialSeconds: 1) {
            samples, _ in await decoder.decode(samples)
        }
        for i in 0..<14 { try await session.submit(chunk(i, level: 0.2)) }
        _ = try await session.finish()
        var previews: [TranscriptionSegment] = [], finals: [TranscriptionSegment] = []
        for try await event in session.events {
            if case .partial(let segment) = event { previews.append(segment) }
            if case .final(let segment) = event { finals.append(segment) }
        }
        XCTAssertEqual(previews.map { $0.endTime - $0.startTime }, [1, 2, 3])
        XCTAssertEqual(Set(previews.map(\.id)), Set(finals.map(\.id)), "Each preview replaces the last")
    }

    private func windows(_ levels: [Float], least: Double = 3, partial: Double = 60) async throws -> (lengths: [Int], segments: [TranscriptionSegment]) {
        let decoder = TestWindowDecoder()
        let session = WindowedTranscriptionSession(configuration: config, providerID: "fixture", partialSeconds: partial, leastSeconds: least) {
            samples, _ in await decoder.decode(samples)
        }
        for (i, level) in levels.enumerated() { try await session.submit(chunk(i, level: level)) }
        let segments = try await session.finish().segments
        return (await decoder.lengths, segments)
    }

    /// A voice across the table can be as quiet as the room. Loudness once kept 73% of such words from the model.
    func testQuietAudioAlwaysReachesTheModel() async throws {
        let steady = try await windows([Float](repeating: 0.003, count: 60))
        XCTAssertEqual(steady.lengths.reduce(0, +), 60 * 4000)
        let mixed = (0..<200).map { i -> Float in [0.0012, 0.0031, 0.0018, 0.02, 0.0009][i * 7 % 5] }
        let result = try await windows(mixed)
        XCTAssertEqual(result.lengths.reduce(0, +), 200 * 4000, "Every sample is decoded exactly once")
        XCTAssertLessThanOrEqual(result.lengths.max()!, 12 * 16_000)
    }

    func testSilenceIsNeverDecoded() async throws {
        let empty = try await windows([Float](repeating: 0, count: 200))
        XCTAssertTrue(empty.lengths.isEmpty, "A muted microphone costs nothing")
        // An application that stops playing ends its line at once, however short.
        let line = try await windows([Float](repeating: 0.1, count: 4) + [Float](repeating: 0, count: 40))
        XCTAssertEqual(line.lengths, [6 * 4000])
    }

    func testAPauseEndsAWindowOnlyWhenItIsLongEnough() async throws {
        let speech = [Float](repeating: 0.05, count: 6), pause = [Float](repeating: 0.0005, count: 2)
        let joined = try await windows(speech + pause + speech + pause)
        XCTAssertEqual(joined.lengths, [8 * 4000, 16 * 4000], "A preview at the first pause, after two seconds. The window ends at the second, after four")
        XCTAssertEqual(joined.segments[0].startTime, 12, accuracy: 0.001)
        let split = try await windows(speech + pause + speech + pause, least: 1)
        XCTAssertEqual(split.lengths, [8 * 4000, 8 * 4000])
        // Room noise alone is not cut into short pieces.
        let room = try await windows([Float](repeating: 0.0005, count: 40))
        XCTAssertEqual(room.lengths, [40 * 4000])
    }

    func testAShortAnswerIsShownAtThePauseBeforeItsWindowEnds() async throws {
        // Half a second of speech, then room noise. The window goes on, the preview does not wait for it.
        let answer = [Float](repeating: 0.05, count: 2) + [Float](repeating: 0.0005, count: 10)
        let result = try await windows(answer, partial: 2)
        XCTAssertEqual(result.lengths, [4 * 4000, 12 * 4000])
        XCTAssertEqual(result.segments.count, 1)
    }

    func testSpeechLeftAfterACutIsShownAtTheNextPause() async throws {
        // Twelve seconds without a pause are cut at the dip after ten. Two seconds stay behind, and then the speaker stops.
        let levels = (0..<48).map { Float($0 == 40 ? 0.02 : 0.05) } + [Float](repeating: 0.0005, count: 3)
        let result = try await windows(levels)
        XCTAssertEqual(result.lengths.count, 2, "The cut window, then a preview at the pause that also serves as the final text")
        XCTAssertEqual(result.lengths.reduce(0, +), 50 * 4000, "The preview comes half a second into the pause")
        XCTAssertEqual(result.segments.count, 2)
    }

    func testAPreviewDoesNotReplaceQuietSpeechAfterIt() async throws {
        // Loud words, a preview, then two seconds too quiet to count as speech, before the window ends.
        let result = try await windows([Float](repeating: 0.05, count: 4) + [Float](repeating: 0.0006, count: 8), partial: 1)
        XCTAssertEqual(result.lengths, [4 * 4000, 12 * 4000])
        XCTAssertEqual(result.segments.map(\.text), ["decoded 48000 samples"])
    }

    func testOnlyQuietWindowsAreMadeLouderAndNeverClipped() {
        func level(_ x: [Float]) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }
        let tone = (0..<16_000).map { sinf(Float($0) * 0.1) }
        let quiet = WindowedTranscriptionSession.louder(tone.map { $0 * 0.005 })
        XCTAssertEqual(level(quiet), 0.05, accuracy: 0.002)
        let loud = tone.map { $0 * 0.3 }
        XCTAssertEqual(WindowedTranscriptionSession.louder(loud), loud)
        // One knock limits the gain, so nothing is clipped.
        var knock = tone.map { $0 * 0.005 }
        knock[8000] = 0.5
        XCTAssertLessThanOrEqual(WindowedTranscriptionSession.louder(knock).map(abs).max()!, 0.951)
        XCTAssertLessThanOrEqual(level(WindowedTranscriptionSession.louder(tone.map { $0 * 0.0001 })), 0.0022, "At most 30 times")
        XCTAssertEqual(WindowedTranscriptionSession.louder([]), [])
        XCTAssertEqual(WindowedTranscriptionSession.louder([0, 0]), [0, 0])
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
    func testCancellationCountsEveryDiscardedSecond() async throws {
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 48)
        func feed(_ frames: Int, at seconds: Double) {
            scheduler.ingestPCM16(stream: .application, pcm16Data: Data(repeating: 0x20, count: frames * 2), frameCount: frames,
                                  hostTime: AVAudioTime.hostTime(forSeconds: seconds))
        }
        let manager = TranscriptionManager()
        await manager.register(provider: WindowFixtureProvider())
        try await manager.loadLocalModel(ModelRegistry.provisionalCatalog[0])
        _ = try await manager.startSession(meetingID: UUID(), scheduler: scheduler)
        feed(16_000, at: 1)
        for _ in 0..<200 where scheduler.backpressureMetrics(for: .application).bufferedChunks > 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50)) // the decoder now holds one second in its open window
        feed(1_600, at: 2) // 0.1 s, not yet a whole chunk
        scheduler.cancel()
        await manager.cancelSession()
        func lost() -> Double { scheduler.backpressureMetrics(for: .application).lostCoverageSeconds }
        XCTAssertEqual(lost(), 1.1, accuracy: 1e-6)
        scheduler.cancel()
        await manager.cancelSession()
        XCTAssertEqual(lost(), 1.1, accuracy: 1e-6, "Cancelling twice counts once")
        feed(8_000, at: 3)
        XCTAssertEqual(lost(), 1.6, accuracy: 1e-6, "Capture continues without a transcript")
        scheduler.markBoundary("Paused", pause: true)
        feed(8_000, at: 4)
        XCTAssertEqual(lost(), 1.6, accuracy: 1e-6, "A pause the user chose is not a loss")
        scheduler.resume()
        feed(8_000, at: 5)
        scheduler.finish()
        XCTAssertEqual(lost(), 2.1, accuracy: 1e-6)
        await manager.cleanup()
    }

    func testCancellingAQueueCountsWhatItDiscards() {
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 48)
        scheduler.ingestPCM16(stream: .microphone, pcm16Data: Data(count: 32_000), frameCount: 16_000, hostTime: AVAudioTime.hostTime(forSeconds: 1))
        scheduler.cancel()
        let metrics = scheduler.backpressureMetrics(for: .microphone)
        XCTAssertEqual(metrics.lostCoverageSeconds, 1, accuracy: 1e-6)
        XCTAssertEqual(metrics.droppedChunks, 4)
        XCTAssertEqual(metrics.bufferedSeconds, 0)
        // A finished queue has nothing left to lose.
        let finished = AudioChunkScheduler()
        finished.finish()
        finished.cancel()
        XCTAssertEqual(finished.backpressureMetrics(for: .microphone).lostCoverageSeconds, 0)
    }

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
