import Foundation

/// Active transcription session bound to a single audio source stream and model configuration.
/// Contributors implement this directly for streaming-native engines, or use
/// `BatchTranscriptionSessionAdapter` for batch-only engines.
protocol TranscriptionSession: AnyObject, Sendable {
    var inferenceTiming: InferenceTiming? { get async }
    var unfinalizedAudioSeconds: Double? { get async }
    var id: UUID { get }
    var configuration: TranscriptionConfiguration { get }
    var events: AsyncThrowingStream<TranscriptionEvent, Error> { get }

    func submit(_ chunk: AudioChunk) async throws
    func markDiscontinuity(_ reference: AudioDiscontinuityReference) async
    func finish() async throws -> TranscriptionResult
    func cancel() async
}

struct InferenceTiming: Sendable {
    let endUptime: Double
    let seconds: Double
}

extension TranscriptionSession {
    var inferenceTiming: InferenceTiming? { get async { nil } }
    var unfinalizedAudioSeconds: Double? { get async { nil } }
}

/// Pluggable offline speech recognition provider contract.
/// New providers (e.g., WhisperKit, FluidAudio/Parakeet, MLX Qwen3-ASR, whisper.cpp, Moonshine)
/// conform to this protocol without modifying the audio capture engine.
protocol TranscriptionProvider: AnyObject, Sendable {
    var id: String { get }
    var displayName: String { get }
    var capabilities: TranscriptionCapabilities { get }
    var loadedModelID: String? { get async }

    func discoverModels() async -> [TranscriptionModel]
    func loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws
    func unloadModel() async
    func makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession
    func cleanup() async
}

/// Minimal interface for batch-only speech recognition engines that transcribe accumulated audio
/// windows on finish or explicit flush rather than supporting native token streaming.
protocol BatchTranscriptionEngine: Sendable {
    var providerID: String { get }
    func transcribeBatch(chunks: [AudioChunk],
                         discontinuities: [AudioDiscontinuityReference],
                         configuration: TranscriptionConfiguration) async throws -> [TranscriptionSegment]
}

/// Honest adapter that wraps a `BatchTranscriptionEngine` as a `TranscriptionSession`.
/// Buffers bounded chunks during capture and runs batch inference on `finish()` (never
/// fabricating fake streaming partials).
actor BatchTranscriptionSessionAdapter: TranscriptionSession {
    nonisolated let id: UUID
    nonisolated let configuration: TranscriptionConfiguration
    nonisolated let events: AsyncThrowingStream<TranscriptionEvent, Error>

    private let engine: any BatchTranscriptionEngine
    private let continuation: AsyncThrowingStream<TranscriptionEvent, Error>.Continuation
    private let maxBufferedBytes: Int
    private var chunks: [AudioChunk] = []
    private var bufferedBytes = 0
    private var droppedChunks = 0
    private var lostCoverageSeconds = 0.0
    private var discontinuities: [AudioDiscontinuityReference] = []
    private var closed = false
    private var cancelled = false
    private var abandonedSeconds: Double?
    var unfinalizedAudioSeconds: Double? { abandonedSeconds ?? chunks.reduce(0) { $0 + $1.durationSeconds } }

    init(id: UUID = UUID(),
         configuration: TranscriptionConfiguration,
         engine: any BatchTranscriptionEngine,
         maxBufferedBytes: Int = 32 * 1024 * 1024) {
        self.id = id
        self.configuration = configuration
        self.engine = engine
        self.maxBufferedBytes = max(32_768, maxBufferedBytes)
        var captured: AsyncThrowingStream<TranscriptionEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    func submit(_ chunk: AudioChunk) async throws {
        guard !cancelled else { throw TranscriptionError.cancelled }
        guard !closed else { throw TranscriptionError.sessionClosed }
        guard chunk.sampleRate == AudioChunk.expectedSampleRate,
              chunk.channelCount == AudioChunk.expectedChannels else {
            throw TranscriptionError.invalidAudioFormat(
                "Expected 16 kHz mono PCM16, got \(chunk.sampleRate) Hz / \(chunk.channelCount) ch."
            )
        }
        if !chunk.discontinuities.isEmpty {
            discontinuities.append(contentsOf: chunk.discontinuities)
        }
        let chunkBytes = chunk.pcm16Data.count
        while bufferedBytes + chunkBytes > maxBufferedBytes, !chunks.isEmpty {
            let evicted = chunks.removeFirst()
            bufferedBytes -= evicted.pcm16Data.count
            droppedChunks += 1
            lostCoverageSeconds += evicted.durationSeconds
            discontinuities.append(AudioDiscontinuityReference(
                sourceStream: configuration.sourceStream,
                timestampSeconds: evicted.startTimeSeconds,
                hostTime: evicted.sourceHostTime,
                reason: "batchBufferEviction",
                missingDurationSeconds: evicted.durationSeconds
            ))
        }
        chunks.append(chunk)
        bufferedBytes += chunkBytes
    }

    func markDiscontinuity(_ reference: AudioDiscontinuityReference) async {
        guard !closed, !cancelled else { return }
        discontinuities.append(reference)
    }

    func finish() async throws -> TranscriptionResult {
        guard !cancelled else { throw TranscriptionError.cancelled }
        guard !closed else { throw TranscriptionError.sessionClosed }
        closed = true

        let startWall = ProcessInfo.processInfo.systemUptime
        let audioDuration = chunks.reduce(0.0) { $0 + $1.durationSeconds }
        do {
            let segments = try await engine.transcribeBatch(
                chunks: chunks,
                discontinuities: discontinuities,
                configuration: configuration
            )
            let finalSegments = segments.map { seg -> TranscriptionSegment in
                var copy = seg
                copy.isFinal = true
                return copy
            }
            for segment in finalSegments {
                continuation.yield(.final(segment))
            }
            let elapsed = max(0, ProcessInfo.processInfo.systemUptime - startWall)
            let detected = finalSegments.compactMap(\.detectedLanguage).first
            let result = TranscriptionResult(
                sessionID: id,
                meetingID: configuration.meetingID,
                sourceStream: configuration.sourceStream,
                providerID: engine.providerID,
                modelID: configuration.modelID,
                segments: finalSegments,
                detectedLanguage: detected,
                audioDurationSeconds: audioDuration,
                processingDurationSeconds: elapsed,
                droppedChunks: droppedChunks,
                lostCoverageSeconds: lostCoverageSeconds
            )
            continuation.yield(.completed(result))
            continuation.finish()
            chunks.removeAll(keepingCapacity: false)
            bufferedBytes = 0
            return result
        } catch {
            continuation.finish(throwing: error)
            abandonedSeconds = audioDuration
            chunks.removeAll(keepingCapacity: false)
            bufferedBytes = 0
            throw error
        }
    }

    func cancel() async {
        guard !closed else { return }
        abandonedSeconds = unfinalizedAudioSeconds
        cancelled = true
        closed = true
        chunks.removeAll(keepingCapacity: false)
        bufferedBytes = 0
        continuation.finish(throwing: TranscriptionError.cancelled)
    }
}
