import AVFoundation
import Foundation
import XCTest
@testable import MeetingEngine

// MARK: - Minimal Test-Only Reference Providers (NEVER shipped in production app)

/// Minimal contributor example & deterministic test-only streaming transcription provider.
/// Demonstrates how to conform to `TranscriptionProvider` and `TranscriptionSession`
/// without modifying the audio capture engine.
private actor TestOnlyStreamingSession: TranscriptionSession {
    nonisolated let id: UUID
    nonisolated let configuration: TranscriptionConfiguration
    nonisolated let events: AsyncThrowingStream<TranscriptionEvent, Error>

    private let continuation: AsyncThrowingStream<TranscriptionEvent, Error>.Continuation
    private let providerID: String
    private let scriptBySequence: [UInt64: String]
    private let failOnSequence: UInt64?
    private let delayPerChunkNanoseconds: UInt64
    private let emitRevisionOnFinish: Bool
    private let emitSilenceHallucination: Bool

    private var committed: [TranscriptionSegment] = []
    private var discontinuities: [AudioDiscontinuityReference] = []
    private var audioDuration = 0.0
    private var closed = false
    private var cancelled = false

    init(id: UUID = UUID(),
         providerID: String,
         configuration: TranscriptionConfiguration,
         scriptBySequence: [UInt64: String] = [:],
         failOnSequence: UInt64? = nil,
         delayPerChunkNanoseconds: UInt64 = 0,
         emitRevisionOnFinish: Bool = false,
         emitSilenceHallucination: Bool = false) {
        self.id = id
        self.providerID = providerID
        self.configuration = configuration
        self.scriptBySequence = scriptBySequence
        self.failOnSequence = failOnSequence
        self.delayPerChunkNanoseconds = delayPerChunkNanoseconds
        self.emitRevisionOnFinish = emitRevisionOnFinish
        self.emitSilenceHallucination = emitSilenceHallucination
        var cap: AsyncThrowingStream<TranscriptionEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { cap = $0 }
        self.continuation = cap
    }

    func submit(_ chunk: AudioChunk) async throws {
        guard !cancelled else { throw TranscriptionError.cancelled }
        guard !closed else { throw TranscriptionError.sessionClosed }
        guard chunk.sampleRate == AudioChunk.expectedSampleRate,
              chunk.channelCount == AudioChunk.expectedChannels else {
            throw TranscriptionError.invalidAudioFormat("Expected 16 kHz mono PCM16.")
        }
        if delayPerChunkNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayPerChunkNanoseconds)
            if cancelled || Task.isCancelled { throw TranscriptionError.cancelled }
        }
        if let failSeq = failOnSequence, chunk.sequence == failSeq {
            let err = TranscriptionError.inferenceFailed(providerID: providerID, message: "Simulated decoder failure on chunk \(failSeq)")
            closed = true
            continuation.finish(throwing: err)
            throw err
        }

        audioDuration += chunk.durationSeconds
        discontinuities.append(contentsOf: chunk.discontinuities)

        if chunk.isSilence && !emitSilenceHallucination {
            return
        }

        let text = scriptBySequence[chunk.sequence]
            ?? (chunk.isSilence ? "thank you" : "\(configuration.sourceStream.rawValue) chunk \(chunk.sequence)")
        let segmentID = UUID()

        if configuration.enablePartialResults {
            let partial = TranscriptionSegment(
                id: segmentID,
                meetingID: configuration.meetingID,
                sourceStream: configuration.sourceStream,
                startTime: chunk.startTimeSeconds,
                endTime: chunk.endTimeSeconds,
                sourceHostTime: chunk.sourceHostTime,
                text: String(text.prefix(max(1, text.count / 2))) + "...",
                confidence: 0.65,
                detectedLanguage: configuration.language == .auto ? .english : configuration.language,
                isFinal: false,
                revision: 1,
                providerID: providerID,
                modelID: configuration.modelID,
                discontinuityReferences: chunk.discontinuities
            )
            continuation.yield(.partial(partial))
        }

        let finalSegment = TranscriptionSegment(
            id: segmentID,
            meetingID: configuration.meetingID,
            sourceStream: configuration.sourceStream,
            startTime: chunk.startTimeSeconds,
            endTime: chunk.endTimeSeconds,
            sourceHostTime: chunk.sourceHostTime,
            text: text,
            confidence: 0.94,
            detectedLanguage: configuration.language == .auto ? .english : configuration.language,
            isFinal: true,
            revision: 2,
            words: text.split(separator: " ").enumerated().map { idx, word in
                let step = chunk.durationSeconds / Double(max(1, text.split(separator: " ").count))
                return TranscriptionWord(
                    text: String(word),
                    startTime: chunk.startTimeSeconds + Double(idx) * step,
                    endTime: chunk.startTimeSeconds + Double(idx + 1) * step,
                    confidence: 0.92
                )
            },
            providerID: providerID,
            modelID: configuration.modelID,
            discontinuityReferences: chunk.discontinuities
        )
        committed.append(finalSegment)
        continuation.yield(.final(finalSegment))
    }

    func markDiscontinuity(_ reference: AudioDiscontinuityReference) async {
        discontinuities.append(reference)
    }

    func finish() async throws -> TranscriptionResult {
        guard !cancelled else { throw TranscriptionError.cancelled }
        guard !closed else { throw TranscriptionError.sessionClosed }
        closed = true

        if emitRevisionOnFinish, var first = committed.first {
            first.text += " [revised]"
            first.revision += 1
            committed[0] = first
            continuation.yield(.revision(first))
        }

        let result = TranscriptionResult(
            sessionID: id,
            meetingID: configuration.meetingID,
            sourceStream: configuration.sourceStream,
            providerID: providerID,
            modelID: configuration.modelID,
            segments: committed,
            detectedLanguage: configuration.language == .auto ? .english : configuration.language,
            audioDurationSeconds: audioDuration,
            processingDurationSeconds: 0.005,
            droppedChunks: 0,
            lostCoverageSeconds: 0
        )
        continuation.yield(.completed(result))
        continuation.finish()
        return result
    }

    func cancel() async {
        guard !closed else { return }
        cancelled = true
        closed = true
        continuation.finish(throwing: TranscriptionError.cancelled)
    }
}

actor TestOnlyStreamingProvider: TranscriptionProvider {
    nonisolated let id: String
    nonisolated let displayName: String
    nonisolated let capabilities: TranscriptionCapabilities

    private var loadedModel: TranscriptionModel?
    private(set) var loadCount = 0
    private(set) var unloadCount = 0
    private(set) var cleanupCount = 0
    private(set) var sessionsCreated = 0

    var scriptByStream: [TranscriptionSourceStream: [UInt64: String]] = [:]
    var failStreamOnSequence: [TranscriptionSourceStream: UInt64] = [:]
    var delayPerChunkNanoseconds: UInt64 = 0
    var emitRevisionOnFinish = false
    var emitSilenceHallucination = false
    var catalog: [TranscriptionModel] = []

    init(id: String = "test-streaming",
         displayName: String = "Test-Only Streaming Provider",
         supportsOffline: Bool = true) {
        self.id = id
        self.displayName = displayName
        self.capabilities = TranscriptionCapabilities(
            supportsStreaming: true,
            streamingMode: .chunkedWindowed,
            supportsBatch: true,
            supportsPartialResults: true,
            supportsFinalResults: true,
            supportsWordTimestamps: true,
            supportsSegmentTimestamps: true,
            supportsLanguageDetection: true,
            supportsMultipleLanguages: true,
            supportsConfigurableDecoding: true,
            supportsCancellation: true,
            supportsOfflineInference: supportsOffline
        )
    }

    var loadedModelID: String? { loadedModel?.id }

    func configure(scripts: [TranscriptionSourceStream: [UInt64: String]] = [:],
                   failMap: [TranscriptionSourceStream: UInt64] = [:],
                   delayNS: UInt64 = 0,
                   revisionOnFinish: Bool = false,
                   hallucinateOnSilence: Bool = false) {
        scriptByStream = scripts
        failStreamOnSequence = failMap
        delayPerChunkNanoseconds = delayNS
        emitRevisionOnFinish = revisionOnFinish
        emitSilenceHallucination = hallucinateOnSilence
    }

    func discoverModels() async -> [TranscriptionModel] { catalog }

    func loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws {
        if offlineOnly && !capabilities.supportsOfflineInference {
            throw TranscriptionError.offlineRequired("Provider cannot run offline.")
        }
        guard model.installStatus == .installed, let loc = model.location,
              FileManager.default.fileExists(atPath: loc.path) else {
            throw TranscriptionError.modelNotInstalled(model.id)
        }
        loadedModel = model
        loadCount += 1
    }

    func unloadModel() async {
        if loadedModel != nil { unloadCount += 1 }
        loadedModel = nil
    }

    func makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession {
        guard let loaded = loadedModel, loaded.id == configuration.modelID else {
            throw TranscriptionError.modelNotLoaded(configuration.modelID)
        }
        sessionsCreated += 1
        return TestOnlyStreamingSession(
            providerID: id,
            configuration: configuration,
            scriptBySequence: scriptByStream[configuration.sourceStream] ?? [:],
            failOnSequence: failStreamOnSequence[configuration.sourceStream],
            delayPerChunkNanoseconds: delayPerChunkNanoseconds,
            emitRevisionOnFinish: emitRevisionOnFinish,
            emitSilenceHallucination: emitSilenceHallucination
        )
    }

    func cleanup() async {
        loadedModel = nil
        cleanupCount += 1
    }
}

/// Test-only batch engine wrapped by `BatchTranscriptionSessionAdapter`.
/// Explicitly declares `supportsStreaming = false` and `supportsPartialResults = false`.
private struct TestOnlyBatchEngine: BatchTranscriptionEngine {
    let providerID: String
    func transcribeBatch(chunks: [AudioChunk],
                         discontinuities: [AudioDiscontinuityReference],
                         configuration: TranscriptionConfiguration) async throws -> [TranscriptionSegment] {
        guard let first = chunks.first, let last = chunks.last else { return [] }
        return [
            TranscriptionSegment(
                meetingID: configuration.meetingID,
                sourceStream: configuration.sourceStream,
                startTime: first.startTimeSeconds,
                endTime: last.endTimeSeconds,
                sourceHostTime: first.sourceHostTime,
                text: "batch transcribed \(chunks.count) chunks",
                confidence: 0.91,
                detectedLanguage: .english,
                isFinal: true,
                providerID: providerID,
                modelID: configuration.modelID,
                discontinuityReferences: discontinuities
            )
        ]
    }
}

private actor TestOnlyBatchProvider: TranscriptionProvider {
    nonisolated let id = "test-batch"
    nonisolated let displayName = "Test-Only Batch Provider"
    nonisolated let capabilities = TranscriptionCapabilities(
        supportsStreaming: false,
        streamingMode: .none,
        supportsBatch: true,
        supportsPartialResults: false,
        supportsFinalResults: true,
        supportsWordTimestamps: false,
        supportsSegmentTimestamps: true,
        supportsLanguageDetection: false,
        supportsMultipleLanguages: false,
        supportsConfigurableDecoding: false,
        supportsCancellation: true,
        supportsOfflineInference: true
    )

    private var loaded: TranscriptionModel?
    var loadedModelID: String? { loaded?.id }

    func discoverModels() async -> [TranscriptionModel] { [] }
    func loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws {
        guard model.installStatus == .installed else { throw TranscriptionError.modelNotInstalled(model.id) }
        loaded = model
    }
    func unloadModel() async { loaded = nil }
    func makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession {
        guard loaded?.id == configuration.modelID else { throw TranscriptionError.modelNotLoaded(configuration.modelID) }
        return BatchTranscriptionSessionAdapter(
            configuration: configuration,
            engine: TestOnlyBatchEngine(providerID: id)
        )
    }
    func cleanup() async { loaded = nil }
}

// MARK: - Test Suite

final class TranscriptionArchitectureTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingEngine-TranscriptionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: tempRoot.path) {
            try FileManager.default.removeItem(at: tempRoot)
        }
    }

    private func makeLocalModelBundle(name: String, providerID: String = "test-streaming") throws -> (URL, TranscriptionModel) {
        let sourceDir = tempRoot.appendingPathComponent("import-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try Data("fake-weights-payload-\(name)".utf8).write(to: sourceDir.appendingPathComponent("weights.bin"))
        try Data("{\"vocab\":100}".utf8).write(to: sourceDir.appendingPathComponent("tokenizer.json"))

        let descriptor = TranscriptionModel(
            id: name,
            displayName: "Fixture \(name)",
            providerID: providerID,
            version: "1.0.0",
            supportedLanguages: [.auto, .english, .hindi, .hinglish],
            storageBytes: 64,
            recommendedMemoryBytes: 256_000_000,
            location: nil,
            installStatus: .notInstalled,
            license: ModelLicenseInfo(
                spdxIdentifier: "MIT",
                attributionRequired: false,
                attributionText: nil,
                redistributionVerified: true,
                licenseURL: nil
            ),
            sourceURL: nil,
            integrity: nil,
            hardwareCompatibility: ModelHardwareCompatibility(
                minimumMemoryGB: 8, recommendedMemoryGB: 8,
                minimumProfile: .lightweight, requiresAppleSilicon: true, minimumMacOSVersion: "14.2"
            ),
            quantization: "test",
            requiredFiles: ["weights.bin", "tokenizer.json"]
        )
        return (sourceDir, descriptor)
    }

    private func makeTonePCM16Data(frames: Int, amplitude: Float = 0.25) -> Data {
        var samples = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            samples[i] = sin(Float(i) * 0.08) * amplitude
        }
        return AudioChunk.fromFloat32(samples, sequence: 0, sourceStream: .microphone, startTimeSeconds: 0).pcm16Data
    }

    // 1. Provider registration, capability reporting, missing model handling, and offline model import/validation
    func testProviderRegistrationCapabilitiesAndOfflineModelManagement() async throws {
        let modelsRoot = tempRoot.appendingPathComponent("Models", isDirectory: true)
        let modelManager = ModelManager(modelsRoot: modelsRoot)
        let manager = TranscriptionManager(modelManager: modelManager)

        let streamingProvider = TestOnlyStreamingProvider()
        let batchProvider = TestOnlyBatchProvider()
        await manager.register(provider: streamingProvider)
        await manager.register(provider: batchProvider)

        let providers = await manager.registeredProviders()
        XCTAssertEqual(providers.map(\.id), ["test-batch", "test-streaming"])

        // Verify capability reporting distinguishes batch vs streaming honestly.
        let maybeBatchCaps = await manager.capabilities(for: "test-batch")
        let batchCaps = try XCTUnwrap(maybeBatchCaps)
        XCTAssertFalse(batchCaps.supportsStreaming)
        XCTAssertEqual(batchCaps.streamingMode, .none)
        XCTAssertTrue(batchCaps.supportsBatch)
        XCTAssertFalse(batchCaps.supportsPartialResults)
        XCTAssertTrue(batchCaps.supportsOfflineInference)

        let maybeStreamCaps = await manager.capabilities(for: "test-streaming")
        let streamCaps = try XCTUnwrap(maybeStreamCaps)
        XCTAssertTrue(streamCaps.supportsStreaming)
        XCTAssertEqual(streamCaps.streamingMode, .chunkedWindowed)
        XCTAssertTrue(streamCaps.supportsPartialResults)
        XCTAssertTrue(streamCaps.supportsWordTimestamps)
        XCTAssertTrue(streamCaps.supportsOfflineInference)

        // Unverified default must claim zero capabilities.
        XCTAssertFalse(TranscriptionCapabilities.unverifiedDefault.supportsStreaming)
        XCTAssertFalse(TranscriptionCapabilities.unverifiedDefault.supportsOfflineInference)

        // Loading an unknown or uninstalled model must fail cleanly.
        do {
            try await manager.loadModel(modelID: "does-not-exist", providerID: "test-streaming", offlineOnly: true)
            XCTFail("Expected modelNotFound")
        } catch TranscriptionError.modelNotFound {
            // Expected
        }

        // Offline download guard must refuse network download when offlineOnly == true.
        do {
            _ = try await modelManager.downloadModel(id: "openai_whisper-tiny", offlineOnly: true)
            XCTFail("Expected offlineRequired")
        } catch TranscriptionError.offlineRequired {
            // Expected
        }

        // Import a local model completely offline and verify SHA-256 integrity.
        let (bundleDir, descriptor) = try makeLocalModelBundle(name: "fixture-model-v1")
        let installed = try await modelManager.importLocalModel(from: bundleDir, descriptor: descriptor)
        XCTAssertEqual(installed.installStatus, .installed)
        XCTAssertNotNil(installed.location)
        XCTAssertEqual(installed.integrity?.fileChecksums.count, 2)

        let validationOK = try await modelManager.validateModel(id: "fixture-model-v1")
        XCTAssertTrue(validationOK.isValid)
        XCTAssertEqual(validationOK.verifiedFiles, 2)

        // Load installed model cleanly.
        try await manager.loadModel(modelID: "fixture-model-v1", providerID: "test-streaming", offlineOnly: true)
        let loadedID = await streamingProvider.loadedModelID
        XCTAssertEqual(loadedID, "fixture-model-v1")

        // Corrupt a model file on disk -> detect `.corrupted`.
        let weightsURL = try XCTUnwrap(installed.location).appendingPathComponent("weights.bin")
        try Data("tampered-bytes".utf8).write(to: weightsURL)
        let corruptedReport = try await modelManager.validateModel(id: "fixture-model-v1")
        XCTAssertEqual(corruptedReport.status, .corrupted)
        XCTAssertEqual(corruptedReport.corruptedFiles, ["weights.bin"])

        // Delete required file -> detect `.missingFiles`.
        try FileManager.default.removeItem(at: weightsURL)
        let missingReport = try await modelManager.validateModel(id: "fixture-model-v1")
        XCTAssertEqual(missingReport.status, .missingFiles)

        // Reject unsafe executable import (arbitrary code must never be accepted).
        let unsafeDir = tempRoot.appendingPathComponent("unsafe-import", isDirectory: true)
        try FileManager.default.createDirectory(at: unsafeDir, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho pwn\n".utf8).write(to: unsafeDir.appendingPathComponent("weights.bin"))
        try Data("{}".utf8).write(to: unsafeDir.appendingPathComponent("tokenizer.json"))
        do {
            _ = try await modelManager.importLocalModel(from: unsafeDir, descriptor: descriptor)
            XCTFail("Expected unsafeModelImport for shebang executable")
        } catch TranscriptionError.unsafeModelImport {
            // Expected
        }

        // Delete installed model cleanly.
        try await modelManager.deleteModel(id: "fixture-model-v1")
        let afterDelete = await modelManager.registry.model(id: "fixture-model-v1")
        XCTAssertEqual(afterDelete?.installStatus, .notInstalled)
        XCTAssertNil(afterDelete?.location)

        await manager.cleanup()
    }

    // 2. TranscriptTimeline: partial replacement, final commitment, duplicate prevention,
    //    retroactive revisions, overlapping independent streams, chronological ordering, speaker confirmation
    func testTranscriptTimelineOrderingRevisionsOverlapsAndSpeakerAttribution() async {
        let meetingID = UUID()
        let timeline = TranscriptTimeline(meetingID: meetingID)

        let micSegID = UUID()
        let appSegID = UUID()

        // Partial then replacement partial on microphone.
        let p1 = TranscriptionSegment(
            id: micSegID, meetingID: meetingID, sourceStream: .microphone,
            startTime: 2.0, endTime: 3.0, text: "Hello...", isFinal: false,
            providerID: "test", modelID: "m1"
        )
        let p2 = TranscriptionSegment(
            id: micSegID, meetingID: meetingID, sourceStream: .microphone,
            startTime: 2.0, endTime: 3.5, text: "Hello team...", isFinal: false,
            providerID: "test", modelID: "m1"
        )
        await timeline.ingest(.partial(p1))
        await timeline.ingest(.partial(p2))
        var snap = await timeline.snapshot(includePartials: true)
        XCTAssertEqual(snap.segments.count, 1)
        XCTAssertEqual(snap.segments[0].text, "Hello team...")
        XCTAssertEqual(snap.segments[0].revision, 2)
        XCTAssertFalse(snap.segments[0].isFinal)
        XCTAssertEqual(snap.segments[0].speakerAttribution, .sourceStream(.microphone))
        XCTAssertNil(snap.segments[0].speakerDisplayName)

        // Commit final on microphone, then verify stale partial cannot overwrite it.
        let micFinal = TranscriptionSegment(
            id: micSegID, meetingID: meetingID, sourceStream: .microphone,
            startTime: 2.0, endTime: 4.0, text: "Hello team, let's start.", isFinal: true,
            providerID: "test", modelID: "m1"
        )
        await timeline.ingest(.final(micFinal))
        await timeline.ingest(.partial(p1)) // stale partial must be ignored

        // Duplicate final under a new UUID with identical stream/timestamps/text must be deduplicated.
        let duplicateFinal = TranscriptionSegment(
            id: UUID(), meetingID: meetingID, sourceStream: .microphone,
            startTime: 2.0, endTime: 4.0, text: "Hello team, let's start.", isFinal: true,
            providerID: "test", modelID: "m1"
        )
        await timeline.ingest(.final(duplicateFinal))

        // Overlapping segment on application stream (starts earlier at 1.5 s, overlaps through 3.5 s).
        let appFinal = TranscriptionSegment(
            id: appSegID, meetingID: meetingID, sourceStream: .application,
            startTime: 1.5, endTime: 3.5, text: "Sounds good, ready here.", isFinal: true,
            speakerAttribution: .unknown,
            providerID: "test", modelID: "m1"
        )
        await timeline.ingest(.final(appFinal))

        // Chronological order puts application (1.5 s) before microphone (2.0 s) while preserving overlap.
        snap = await timeline.snapshot(includePartials: true)
        XCTAssertEqual(snap.segments.count, 2)
        XCTAssertEqual(snap.segments[0].id, appSegID)
        XCTAssertEqual(snap.segments[0].sourceStream, .application)
        XCTAssertEqual(snap.segments[0].speakerAttribution, .unknown)
        XCTAssertEqual(snap.segments[1].id, micSegID)
        XCTAssertEqual(snap.segments[1].sourceStream, .microphone)
        XCTAssertEqual(snap.segments[1].revision, 3)

        // Retroactive revision updates text and bumps revision.
        var revised = micFinal
        revised.text = "Hello team, let's get started."
        await timeline.ingest(.revision(revised))
        let afterRev = await timeline.segments(for: .microphone)
        XCTAssertEqual(afterRev.count, 1)
        XCTAssertEqual(afterRev[0].text, "Hello team, let's get started.")
        XCTAssertEqual(afterRev[0].revision, 4)

        // Future user-confirmed speaker correction preserves sourceStream while adding confirmed identity.
        let updated = await timeline.confirmSpeaker(segmentIDs: [appSegID], speakerID: "spk-1", displayName: "Remote Participant")
        XCTAssertEqual(updated, 1)
        let appSegs = await timeline.segments(for: .application)
        XCTAssertEqual(appSegs[0].sourceStream, .application)
        XCTAssertEqual(appSegs[0].speakerAttribution, .confirmed(speakerID: "spk-1", displayName: "Remote Participant"))
        XCTAssertEqual(appSegs[0].speakerDisplayName, "Remote Participant")
    }

    // 3. AudioChunkScheduler: independent non-simultaneous starts, monotonic timing, discontinuities, and backpressure
    func testAudioChunkSchedulerBackpressureDiscontinuitiesAndNonSimultaneousStreams() async {
        // Bounded buffer of 2 chunks per stream to deterministically exercise overflow backpressure.
        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.5, maxBufferedChunksPerStream: 2)
        let halfSecPCM = makeTonePCM16Data(frames: 8_000)

        // Microphone starts at t = 10.0 s (1.5 s ahead of application stream!).
        // Enqueue 4 chunks before any consumer drains -> 2 oldest must drop without blocking!
        for i in 0..<4 {
            let host = AVAudioTime.hostTime(forSeconds: 10.0 + Double(i) * 0.5)
            let flags = i == 2 ? ["formatChange"] : []
            scheduler.ingestPCM16(stream: .microphone, pcm16Data: halfSecPCM, frameCount: 8_000,
                                  hostTime: host, sampleTime: Double(i * 8_000), flags: flags)
        }

        // Application audio starts later at t = 11.5 s (independent stream).
        let appHost = AVAudioTime.hostTime(forSeconds: 11.5)
        scheduler.ingestPCM16(stream: .application, pcm16Data: halfSecPCM, frameCount: 8_000,
                              hostTime: appHost, sampleTime: 0, flags: [])

        scheduler.markBoundary("Pause", hostTime: AVAudioTime.hostTime(forSeconds: 12.2))
        scheduler.finish()

        let micMetricsBeforeDrain = scheduler.backpressureMetrics(for: .microphone)
        XCTAssertEqual(micMetricsBeforeDrain.enqueuedChunks, 4)
        XCTAssertEqual(micMetricsBeforeDrain.droppedChunks, 2)
        XCTAssertEqual(micMetricsBeforeDrain.lostCoverageSeconds, 1.0, accuracy: 0.01)

        var micChunks: [AudioChunk] = []
        for await chunk in scheduler.chunkStream(for: .microphone) {
            micChunks.append(chunk)
        }
        var appChunks: [AudioChunk] = []
        for await chunk in scheduler.chunkStream(for: .application) {
            appChunks.append(chunk)
        }

        XCTAssertEqual(micChunks.count, 2)
        XCTAssertEqual(appChunks.count, 1)
        // Application chunk retains its true 1.5 s offset relative to the microphone's session anchor.
        XCTAssertEqual(appChunks[0].startTimeSeconds, 1.5, accuracy: 0.05)
        XCTAssertEqual(appChunks[0].sourceHostTime, appHost)
        // Surviving mic chunks must carry both the formatChange and backpressureDrop discontinuities.
        let allMicDiscontReasons = micChunks.flatMap(\.discontinuities).map(\.reason)
        XCTAssertTrue(allMicDiscontReasons.contains("formatChange"))
        XCTAssertTrue(allMicDiscontReasons.contains("backpressureDrop"))
    }

    // 4. Concurrent dual-stream processing, repeated sessions, cancellation, and batch adapter honesty
    func testConcurrentDualStreamRepeatedSessionsCancellationAndBatchAdapter() async throws {
        let modelsRoot = tempRoot.appendingPathComponent("Models-Dual", isDirectory: true)
        let modelManager = ModelManager(modelsRoot: modelsRoot)
        let manager = TranscriptionManager(modelManager: modelManager)

        let streamProvider = TestOnlyStreamingProvider()
        await streamProvider.configure(
            scripts: [
                .microphone: [0: "Mic first sentence", 1: "Mic second sentence"],
                .application: [0: "Remote reply overlapping"]
            ],
            revisionOnFinish: true
        )
        await manager.register(provider: streamProvider)

        let (dir1, desc1) = try makeLocalModelBundle(name: "dual-model", providerID: "test-streaming")
        _ = try await modelManager.importLocalModel(from: dir1, descriptor: desc1)
        try await manager.loadModel(modelID: "dual-model", providerID: "test-streaming", offlineOnly: true)

        // Session 1: Concurrent dual-stream capture + revision on finish.
        let scheduler1 = AudioChunkScheduler(chunkDurationSeconds: 0.5)
        let meeting1 = UUID()
        let timeline1 = try await manager.startSession(meetingID: meeting1, scheduler: scheduler1)
        let tone = makeTonePCM16Data(frames: 8_000)

        scheduler1.ingestPCM16(stream: .microphone, pcm16Data: tone, frameCount: 8_000,
                               hostTime: AVAudioTime.hostTime(forSeconds: 1.0))
        scheduler1.ingestPCM16(stream: .application, pcm16Data: tone, frameCount: 8_000,
                               hostTime: AVAudioTime.hostTime(forSeconds: 1.2))
        scheduler1.ingestPCM16(stream: .microphone, pcm16Data: tone, frameCount: 8_000,
                               hostTime: AVAudioTime.hostTime(forSeconds: 1.5))

        let results1 = await manager.finishSession()
        XCTAssertEqual(results1.count, 2)
        let snap1 = await timeline1.snapshot(includePartials: true)
        XCTAssertEqual(snap1.segments.count, 3)
        XCTAssertTrue(snap1.segments.allSatisfy(\.isFinal))
        XCTAssertTrue(snap1.segments.contains { $0.sourceStream == .microphone && $0.text.contains("[revised]") })
        XCTAssertTrue(snap1.segments.contains { $0.sourceStream == .application && $0.text.contains("Remote reply") })

        // Session 2: Start and cancel cleanly (repeated session + cancellation).
        let scheduler2 = AudioChunkScheduler(chunkDurationSeconds: 0.5)
        _ = try await manager.startSession(meetingID: UUID(), scheduler: scheduler2)
        await manager.cancelSession()
        let stateAfterCancel = await manager.state
        XCTAssertEqual(stateAfterCancel, .ready(providerID: "test-streaming", modelID: "dual-model"))

        // Session 3: Batch-only provider via BatchTranscriptionSessionAdapter (no fake partials).
        let batchProvider = TestOnlyBatchProvider()
        await manager.register(provider: batchProvider)
        let (dirB, descB) = try makeLocalModelBundle(name: "batch-model", providerID: "test-batch")
        _ = try await modelManager.importLocalModel(from: dirB, descriptor: descB)
        try await manager.loadModel(modelID: "batch-model", providerID: "test-batch", offlineOnly: true)

        let scheduler3 = AudioChunkScheduler(chunkDurationSeconds: 0.5)
        let timeline3 = try await manager.startSession(meetingID: UUID(), streams: [.microphone], scheduler: scheduler3)
        scheduler3.ingestPCM16(stream: .microphone, pcm16Data: tone, frameCount: 8_000,
                               hostTime: AVAudioTime.hostTime(forSeconds: 5.0))
        scheduler3.ingestPCM16(stream: .microphone, pcm16Data: tone, frameCount: 8_000,
                               hostTime: AVAudioTime.hostTime(forSeconds: 5.5))
        let batchResults = await manager.finishSession()
        XCTAssertEqual(batchResults[.microphone]?.segments.count, 1)
        let snap3 = await timeline3.snapshot(includePartials: true)
        XCTAssertEqual(snap3.segments.first?.text, "batch transcribed 2 chunks")
        XCTAssertTrue(snap3.segments.first?.isFinal == true)

        await manager.cleanup()
        let cleanupCount = await streamProvider.cleanupCount
        XCTAssertGreaterThanOrEqual(cleanupCount, 1)
    }

    // 5. End-to-end AudioPipeline + RecordingWorker integration with model failure isolation
    func testAudioPipelineContinuesSafelyWhenTranscriptionModelFails() async throws {
        let modelsRoot = tempRoot.appendingPathComponent("Models-Fail", isDirectory: true)
        let sessionsRoot = tempRoot.appendingPathComponent("Sessions-Fail", isDirectory: true)
        let modelManager = ModelManager(modelsRoot: modelsRoot)
        let manager = TranscriptionManager(modelManager: modelManager)

        let failingProvider = TestOnlyStreamingProvider()
        // Fail microphone decoder on chunk 0 while application audio succeeds cleanly.
        await failingProvider.configure(failMap: [.microphone: 0])
        await manager.register(provider: failingProvider)

        let (dir, desc) = try makeLocalModelBundle(name: "fail-model", providerID: "test-streaming")
        _ = try await modelManager.importLocalModel(from: dir, descriptor: desc)
        try await manager.loadModel(modelID: "fail-model", providerID: "test-streaming", offlineOnly: true)

        let scheduler = AudioChunkScheduler(chunkDurationSeconds: 0.25)
        let timeline = try await manager.startSession(meetingID: UUID(), scheduler: scheduler)

        // Feed real 48 kHz audio through AudioPipeline with save=true and attached AudioChunkScheduler.
        let pipeline = try AudioPipeline(save: true, input: "Synthetic Mic", application: "Synthetic App", root: sessionsRoot)
        pipeline.audioConsumer = { mic, pcm16, host, sample, flags in
            scheduler.ingest(microphone: mic, pcm16Buffer: pcm16, hostTime: host, sampleTime: sample, flags: flags)
        }
        pipeline.boundaryConsumer = { reason, host in
            scheduler.markBoundary(reason, hostTime: host)
        }

        let fmt48 = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt48, frameCapacity: 4_800)!
        buf.frameLength = 4_800
        for i in 0..<4_800 { buf.floatChannelData![0][i] = sin(Float(i) * 0.05) * 0.3 }

        // Push 1.0 s (10 packets of 0.1 s) into both streams -> recording MUST NOT throw!
        for seq in 0..<10 {
            let t = 1.0 + Double(seq) * 0.1
            let host = AVAudioTime.hostTime(forSeconds: t)
            try pipeline.consume(microphone: true, buffer: buf, host: host, sampleTime: Double(seq * 4_800), sequence: UInt64(seq))
            try pipeline.consume(microphone: false, buffer: buf, host: host, sampleTime: Double(seq * 4_800), sequence: UInt64(seq))
        }
        try pipeline.finish("completed despite transcription error")
        _ = await manager.finishSession()

        // Recording persisted complete 16 kHz WAVs for BOTH streams despite mic transcription failing!
        let folder = try XCTUnwrap(pipeline.directory)
        let micWAV = try AVAudioFile(forReading: folder.appendingPathComponent("microphone.wav"))
        let sysWAV = try AVAudioFile(forReading: folder.appendingPathComponent("system.wav"))
        XCTAssertEqual(micWAV.length, 16_000, accuracy: 2)
        XCTAssertEqual(sysWAV.length, 16_000, accuracy: 2)

        // TranscriptionManager recorded degraded error on microphone while still transcribing application stream!
        let errors = await manager.errorsByStream()
        XCTAssertNotNil(errors[.microphone])
        XCTAssertNil(errors[.application])
        let appSegments = await timeline.segments(for: .application)
        XCTAssertGreaterThanOrEqual(appSegments.count, 3)

        await manager.cleanup()
    }

    // 6. HardwareProfile adaptation across 8 GB / 16 GB / 24 GB+, memory pressure, and manual overrides
    func testHardwareProfileAdaptationAndModelRecommendations() {
        let cap8 = HardwareCapabilitiesSnapshot(physicalMemoryBytes: 8 * 1_073_741_824, logicalCPUCount: 8, activeCPUCount: 8, isAppleSilicon: true, osVersionString: "14.2.0")
        let cap16 = HardwareCapabilitiesSnapshot(physicalMemoryBytes: 16 * 1_073_741_824, logicalCPUCount: 12, activeCPUCount: 12, isAppleSilicon: true, osVersionString: "15.0.0")
        let cap32 = HardwareCapabilitiesSnapshot(physicalMemoryBytes: 32 * 1_073_741_824, logicalCPUCount: 12, activeCPUCount: 12, isAppleSilicon: true, osVersionString: "15.0.0")

        let p8 = HardwareProfile.detect(capabilities: cap8, memoryPressure: .normal, thermalRawValue: 0, isLowPowerMode: false)
        XCTAssertEqual(p8.detectedTier, .lightweight)
        XCTAssertEqual(p8.effectiveTier, .lightweight)
        XCTAssertEqual(p8.maxConcurrentInferences, 1)

        let p16 = HardwareProfile.detect(capabilities: cap16, memoryPressure: .normal, thermalRawValue: 0, isLowPowerMode: false)
        XCTAssertEqual(p16.detectedTier, .balanced)
        XCTAssertEqual(p16.effectiveTier, .balanced)
        XCTAssertEqual(p16.maxConcurrentInferences, 2)

        // Under memory pressure warning, balanced steps down conservatively to lightweight.
        let p16Warn = HardwareProfile.detect(capabilities: cap16, memoryPressure: .warning, thermalRawValue: 0, isLowPowerMode: false)
        XCTAssertEqual(p16Warn.detectedTier, .balanced)
        XCTAssertEqual(p16Warn.effectiveTier, .lightweight)
        XCTAssertEqual(p16Warn.maxConcurrentInferences, 1)

        let p32 = HardwareProfile.detect(capabilities: cap32, memoryPressure: .normal, thermalRawValue: 0, isLowPowerMode: false)
        XCTAssertEqual(p32.detectedTier, .performance)
        XCTAssertEqual(p32.effectiveTier, .performance)

        // Manual override takes precedence when explicitly selected by the user.
        let p8Override = HardwareProfile.detect(capabilities: cap8, memoryPressure: .normal, thermalRawValue: 0, isLowPowerMode: false, manualOverride: .balanced)
        XCTAssertEqual(p8Override.detectedTier, .lightweight)
        XCTAssertEqual(p8Override.effectiveTier, .balanced)

        // Check recommendations against the provisional WhisperKit catalog (never auto-downloading).
        let catalog = ModelRegistry.provisionalCatalog
        let tiny = catalog.first { $0.id == "openai_whisper-tiny" }!
        let largeStd = catalog.first { $0.id == "openai_whisper-large-v3-v20240930_turbo" }!
        XCTAssertTrue(p8.recommends(tiny))
        XCTAssertFalse(p8.recommends(largeStd))
        XCTAssertTrue(p16.recommends(largeStd))
        XCTAssertTrue(p32.recommends(largeStd))
    }

    // 7. Benchmark harness: WER/CER calculation, latency/RTF, silence hallucination detection, pending metrics
    func testBenchmarkHarnessMetricsWERAndSilenceHallucinations() async throws {
        // Exact WER & CER checks.
        XCTAssertEqual(try XCTUnwrap(BenchmarkErrorRates.wordErrorRate(reference: "hello world today", hypothesis: "hello world today")), 0.0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(BenchmarkErrorRates.wordErrorRate(reference: "kal ka release freeze", hypothesis: "kal ka release free")), 0.25, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(BenchmarkErrorRates.characterErrorRate(reference: "abc", hypothesis: "abd")), 1.0 / 3.0, accuracy: 1e-6)

        let modelsRoot = tempRoot.appendingPathComponent("Models-Bench", isDirectory: true)
        let modelManager = ModelManager(modelsRoot: modelsRoot)
        let provider = TestOnlyStreamingProvider()
        await provider.configure(scripts: [.microphone: [0: "kal ka release", 1: "freeze kar dete hain"]])

        let (dir, desc) = try makeLocalModelBundle(name: "bench-model", providerID: "test-streaming")
        let installed = try await modelManager.importLocalModel(from: dir, descriptor: desc)

        let chunk0 = AudioChunk.fromFloat32([Float](repeating: 0.2, count: 16_000), sequence: 0, sourceStream: .microphone, startTimeSeconds: 0.0)
        let chunk1 = AudioChunk.fromFloat32([Float](repeating: 0.2, count: 16_000), sequence: 1, sourceStream: .microphone, startTimeSeconds: 1.0)
        let speechFixture = BenchmarkFixture(
            id: "hinglish-sample-1",
            category: .hinglish,
            language: .hinglish,
            audioDurationSeconds: 2.0,
            isSilenceFixture: false,
            referenceText: "kal ka release freeze kar dete hain",
            chunks: [chunk0, chunk1]
        )

        let runner = TranscriptionBenchmarkRunner()
        let speechReport = try await runner.run(provider: provider, model: installed, fixture: speechFixture)
        XCTAssertEqual(try XCTUnwrap(speechReport.wordErrorRate), 0.0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(speechReport.characterErrorRate), 0.0, accuracy: 1e-6)
        XCTAssertNotNil(speechReport.modelLoadSeconds)
        XCTAssertNotNil(speechReport.coldStartSeconds)
        XCTAssertNotNil(speechReport.warmStartSeconds)
        XCTAssertNotNil(speechReport.firstPartialLatencySeconds)
        XCTAssertNotNil(speechReport.realTimeFactor)
        XCTAssertNil(speechReport.hallucinationsDuringSilenceCount)
        XCTAssertTrue(speechReport.pendingMetrics.contains { $0.contains("hallucinationsDuringSilenceCount") })

        // Silence fixture detecting hallucinated output during zero-energy audio.
        await provider.configure(hallucinateOnSilence: true)
        let silentChunk = AudioChunk.fromFloat32([Float](repeating: 0, count: 16_000), sequence: 0, sourceStream: .microphone, startTimeSeconds: 0.0)
        let silenceFixture = BenchmarkFixture(
            id: "silence-1s",
            category: .silence,
            language: .english,
            audioDurationSeconds: 1.0,
            isSilenceFixture: true,
            referenceText: nil,
            chunks: [silentChunk]
        )
        let silenceReport = try await runner.run(provider: provider, model: installed, fixture: silenceFixture, measureWarmStart: false)
        XCTAssertEqual(silenceReport.hallucinationsDuringSilenceCount, 1)
        XCTAssertNil(silenceReport.wordErrorRate)
        XCTAssertTrue(silenceReport.pendingMetrics.contains("wordErrorRate"))
        XCTAssertTrue(silenceReport.pendingMetrics.contains("warmStartSeconds"))
    }
}
