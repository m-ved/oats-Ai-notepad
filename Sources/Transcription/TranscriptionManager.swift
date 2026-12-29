import Foundation

enum TranscriptionState: Equatable, Sendable {
    case idle
    case loadingModel(providerID: String, modelID: String)
    case ready(providerID: String, modelID: String)
    case running(meetingID: UUID)
    case paused(meetingID: UUID)
    case degraded(reason: String)
    case failed(reason: String)
}

/// Coordinates pluggable offline transcription providers, local model lifecycle, independent
/// dual-stream audio consumption, graceful failure isolation, and transcript timeline updates.
///
/// Recording continues safely even if a transcription provider fails or falls behind.
actor TranscriptionManager {
    private var providersByID: [String: any TranscriptionProvider] = [:]
    private let modelManager: ModelManager
    private let resourceMonitor: ResourceMonitor
    private var manualProfileOverride: HardwareProfileTier?

    private var loadGeneration = UUID()
    private var loadingProviderID: String?
    private var activeProviderID: String?
    private var activeModel: TranscriptionModel?
    private(set) var state: TranscriptionState = .idle

    private var activeMeetingID: UUID?
    private var activeTimeline: TranscriptTimeline?
    private var activeScheduler: AudioChunkScheduler?
    private var activeSessions: [TranscriptionSourceStream: any TranscriptionSession] = [:]
    private var consumerTasks: [TranscriptionSourceStream: Task<Void, Never>] = [:]
    private var eventTasks: [TranscriptionSourceStream: Task<Void, Never>] = [:]
    private var streamErrors: [TranscriptionSourceStream: String] = [:]
    private var lastResults: [TranscriptionSourceStream: TranscriptionResult] = [:]

    init(modelManager: ModelManager = ModelManager(),
         resourceMonitor: ResourceMonitor = ResourceMonitor()) {
        self.modelManager = modelManager
        self.resourceMonitor = resourceMonitor
    }

    // MARK: - Provider Registry

    func register(provider: any TranscriptionProvider) {
        providersByID[provider.id] = provider
    }

    func unregister(providerID: String) async {
        if activeProviderID == providerID {
            await cleanup()
        }
        if let provider = providersByID.removeValue(forKey: providerID) {
            await provider.cleanup()
        }
    }

    func registeredProviders() -> [any TranscriptionProvider] {
        providersByID.values.sorted { $0.id < $1.id }
    }

    func provider(id: String) -> (any TranscriptionProvider)? {
        providersByID[id]
    }

    func capabilities(for providerID: String) -> TranscriptionCapabilities? {
        providersByID[providerID]?.capabilities
    }

    // MARK: - Hardware Profile

    func setManualHardwareProfileOverride(_ tier: HardwareProfileTier?) {
        manualProfileOverride = tier
    }

    func currentHardwareProfile() -> HardwareProfile {
        let sample = resourceMonitor.sample()
        return HardwareProfile.detect(
            memoryPressure: sample.memoryPressure,
            thermalRawValue: sample.thermalRawValue,
            isLowPowerMode: sample.isLowPowerMode,
            manualOverride: manualProfileOverride
        )
    }

    // MARK: - Explicit Model Loading (Never Automatic)

    func loadModel(modelID: String, providerID: String, offlineOnly: Bool = true) async throws {
        guard let provider = providersByID[providerID] else {
            throw TranscriptionError.providerNotFound(providerID)
        }
        if offlineOnly && !provider.capabilities.supportsOfflineInference {
            throw TranscriptionError.unsupportedCapability(providerID: providerID, capability: "offline inference")
        }

        // Validate local model installation & SHA-256 integrity before loading.
        let model = try await modelManager.selectActiveModel(id: modelID)
        guard model.providerID == providerID else {
            throw TranscriptionError.modelNotFound("\(modelID) for provider \(providerID)")
        }

        try await loadLocalModel(model, offlineOnly: offlineOnly)
    }

    /// The provider validates the selected local assets before loading them.
    func loadLocalModel(_ model: TranscriptionModel, offlineOnly: Bool = true) async throws {
        let providerID = model.providerID
        guard let provider = providersByID[providerID] else {
            throw TranscriptionError.providerNotFound(providerID)
        }
        guard !offlineOnly || provider.capabilities.supportsOfflineInference else {
            throw TranscriptionError.unsupportedCapability(providerID: providerID, capability: "offline inference")
        }
        guard activeMeetingID == nil else { throw TranscriptionError.resourceConstrained("Stop transcription before switching models.") }
        guard loadingProviderID == nil else { throw TranscriptionError.resourceConstrained("A model is already loading.") }
        let generation = UUID()
        loadGeneration = generation
        loadingProviderID = providerID
        state = .loadingModel(providerID: providerID, modelID: model.id)
        defer {
            if generation == loadGeneration { loadingProviderID = nil }
        }
        if let prevID = activeProviderID, let previous = providersByID[prevID] {
            await previous.unloadModel()
        }
        activeProviderID = nil
        activeModel = nil
        do {
            try Task.checkCancellation()
            guard generation == loadGeneration else { throw CancellationError() }
            try await provider.loadModel(model, offlineOnly: offlineOnly)
            guard generation == loadGeneration else { throw CancellationError() }
            if Task.isCancelled {
                await provider.unloadModel()
                throw CancellationError()
            }
            activeProviderID = providerID
            activeModel = model
            state = .ready(providerID: providerID, modelID: model.id)
        } catch {
            guard generation == loadGeneration else { throw CancellationError() }
            activeProviderID = nil
            activeModel = nil
            state = .failed(reason: error.localizedDescription)
            throw error
        }
    }

    func unloadActiveModel() async {
        loadGeneration = UUID()
        let loading = loadingProviderID
        loadingProviderID = nil
        if let loading, loading != activeProviderID { await providersByID[loading]?.unloadModel() }
        await stopAndCancelActiveTasks()
        if let prevID = activeProviderID, let provider = providersByID[prevID] {
            await provider.unloadModel()
        }
        activeProviderID = nil
        activeModel = nil
        state = .idle
    }

    // MARK: - Meeting Transcription Lifecycle

    func startSession(meetingID: UUID,
                      streams: [TranscriptionSourceStream] = [.microphone, .application],
                      language: TranscriptionLanguage = .auto,
                      decoding: TranscriptionDecodingOptions = TranscriptionDecodingOptions(),
                      scheduler: AudioChunkScheduler,
                      requireOffline: Bool = true) async throws -> TranscriptTimeline {
        guard let providerID = activeProviderID,
              let provider = providersByID[providerID],
              let model = activeModel else {
            throw TranscriptionError.modelNotLoaded("No transcription model is loaded.")
        }
        if requireOffline && !provider.capabilities.supportsOfflineInference {
            throw TranscriptionError.unsupportedCapability(providerID: providerID, capability: "offline inference")
        }

        await stopAndCancelActiveTasks()

        let timeline = TranscriptTimeline(meetingID: meetingID)
        finalTiming = nil
        activeMeetingID = meetingID
        activeTimeline = timeline
        activeScheduler = scheduler
        streamErrors.removeAll(keepingCapacity: false)
        lastResults.removeAll(keepingCapacity: false)

        // Create independent sessions per audio source stream (preserving channel independence).
        for stream in streams {
            let config = TranscriptionConfiguration(
                meetingID: meetingID,
                sourceStream: stream,
                modelID: model.id,
                language: language,
                decoding: decoding,
                enablePartialResults: provider.capabilities.supportsPartialResults,
                chunkDurationSeconds: scheduler.chunkDurationSeconds,
                requireOffline: requireOffline
            )
            let session: any TranscriptionSession
            do {
                session = try await provider.makeSession(configuration: config)
            } catch {
                await cancelSession()
                throw error
            }
            activeSessions[stream] = session

            // Event collector task routes partial/final/revision events into the shared TranscriptTimeline.
            let eventTask = Task { [weak self] in
                do {
                    for try await event in session.events {
                        if case .completed(let result) = event {
                            await self?.recordCompletedResult(result, for: stream)
                        } else {
                            await timeline.ingest(event)
                        }
                    }
                } catch is CancellationError {
                    // Clean cancellation.
                } catch TranscriptionError.cancelled {
                    // Clean session cancellation.
                } catch {
                    await self?.handleStreamFailure(stream: stream, error: error)
                }
            }
            eventTasks[stream] = eventTask

            // Chunk consumer task feeds bounded chunks from AudioChunkScheduler into the session.
            let chunkStream = scheduler.chunkStream(for: stream)
            let consumerTask = Task { [weak self] in
                for await chunk in chunkStream {
                    if Task.isCancelled {
                        scheduler.recordLoss(for: stream, seconds: chunk.durationSeconds, chunks: 1)
                        break
                    }
                    for discont in chunk.discontinuities {
                        await timeline.recordDiscontinuity(discont)
                        await session.markDiscontinuity(discont)
                    }
                    do {
                        try await session.submit(chunk)
                        #if ASR_OBSERVABILITY
                        await BenchmarkMeter.shared.consumed(chunk)
                        #endif
                    } catch is CancellationError {
                        break
                    } catch TranscriptionError.cancelled {
                        break
                    } catch {
                        scheduler.markDecoderFailed(for: stream, unfinalizedSeconds: await session.unfinalizedAudioSeconds ?? chunk.durationSeconds)
                        await self?.handleStreamFailure(stream: stream, error: error)
                        await session.cancel()
                        break
                    }
                }
            }
            consumerTasks[stream] = consumerTask
        }

        state = .running(meetingID: meetingID)
        return timeline
    }

    func pauseSession(reason: String = "Paused by user") {
        guard let meetingID = activeMeetingID else { return }
        activeScheduler?.markBoundary(reason, pause: true)
        state = .paused(meetingID: meetingID)
    }

    func resumeSession() {
        guard let meetingID = activeMeetingID else { return }
        activeScheduler?.resume()
        state = .running(meetingID: meetingID)
    }

    /// Gracefully finishes audio distribution, awaits remaining queued chunks, finalizes each
    /// provider session, and returns per-stream results without throwing on individual degraded streams.
    @discardableResult
    func finishSession() async -> [TranscriptionSourceStream: TranscriptionResult] {
        guard activeMeetingID != nil else { return lastResults }
        activeScheduler?.finish()

        for (_, task) in consumerTasks {
            await task.value
        }
        consumerTasks.removeAll(keepingCapacity: false)

        for (stream, session) in activeSessions {
            if streamErrors[stream] == nil {
                do {
                    let result = try await session.finish()
                    lastResults[stream] = result
                } catch {
                    activeScheduler?.markDecoderFailed(for: stream, unfinalizedSeconds: await session.unfinalizedAudioSeconds ?? 0)
                    handleStreamFailure(stream: stream, error: error)
                    await session.cancel()
                }
            }
        }

        for (_, task) in eventTasks {
            await task.value
        }
        // Completed events may arrive after finish() returns. Fold transport losses
        // into the authoritative per-stream result only after event collectors drain.
        for (stream, counts) in activeScheduler?.allBackpressureMetrics() ?? [:] {
            lastResults[stream]?.droppedChunks += counts.droppedChunks
            lastResults[stream]?.lostCoverageSeconds += counts.lostCoverageSeconds
        }
        finalTiming = await latestTiming()
        eventTasks.removeAll(keepingCapacity: false)
        activeSessions.removeAll(keepingCapacity: false)
        activeMeetingID = nil

        if streamErrors.isEmpty {
            if let providerID = activeProviderID, let model = activeModel {
                state = .ready(providerID: providerID, modelID: model.id)
            } else {
                state = .idle
            }
        }
        return lastResults
    }

    func cancelSession() async {
        activeScheduler?.cancel()
        await stopAndCancelActiveTasks()
        activeMeetingID = nil
        if let providerID = activeProviderID, let model = activeModel {
            state = .ready(providerID: providerID, modelID: model.id)
        } else {
            state = .idle
        }
    }

    func cleanup() async {
        await cancelSession()
        await unloadActiveModel()
        for provider in providersByID.values {
            await provider.cleanup()
        }
        activeTimeline = nil
        activeScheduler = nil
        streamErrors.removeAll(keepingCapacity: false)
        lastResults.removeAll(keepingCapacity: false)
        state = .idle
    }

    func backpressureMetrics() -> [TranscriptionSourceStream: AudioBackpressureMetrics] {
        activeScheduler?.allBackpressureMetrics() ?? [:]
    }

    func clearCompletedTranscript() {
        guard activeMeetingID == nil else { return }
        activeTimeline = nil
        activeScheduler = nil
        finalTiming = nil
        lastResults.removeAll()
        streamErrors.removeAll()
    }

    func errorsByStream() -> [TranscriptionSourceStream: String] {
        streamErrors
    }

    func timelineSnapshot(includePartials: Bool = true) async -> TranscriptSnapshot? {
        await activeTimeline?.snapshot(includePartials: includePartials)
    }

    private var finalTiming: InferenceTiming?

    private func latestTiming() async -> InferenceTiming? {
        var latest = finalTiming
        for session in activeSessions.values {
            if let t = await session.inferenceTiming, t.endUptime > (latest?.endUptime ?? 0) { latest = t }
        }
        return latest
    }

    var lastInferenceSeconds: Double? {
        get async { await latestTiming()?.seconds }
    }

    func timelineSnapshot(ifChangedSince revision: Int) async -> TranscriptSnapshot? {
        await activeTimeline?.snapshot(ifChangedSince: revision)
    }

    private func recordCompletedResult(_ result: TranscriptionResult, for stream: TranscriptionSourceStream) {
        lastResults[stream] = result
    }

    private func handleStreamFailure(stream: TranscriptionSourceStream, error: Error) {
        streamErrors[stream] = error.localizedDescription
        state = .degraded(reason: "\(stream.displayName) transcription failed (recording unaffected): \(error.localizedDescription)")
    }

    private func stopAndCancelActiveTasks() async {
        activeScheduler?.cancel()
        activeMeetingID = nil
        for (_, task) in consumerTasks {
            task.cancel()
        }
        for (stream, session) in activeSessions {
            await session.cancel()
            // A failed stream already reported what its decoder was holding.
            if streamErrors[stream] == nil {
                activeScheduler?.recordLoss(for: stream, seconds: await session.unfinalizedAudioSeconds ?? 0)
            }
        }
        for (_, task) in eventTasks {
            task.cancel()
        }
        for (_, task) in consumerTasks {
            await task.value
        }
        for (_, task) in eventTasks {
            await task.value
        }
        consumerTasks.removeAll(keepingCapacity: false)
        eventTasks.removeAll(keepingCapacity: false)
        activeSessions.removeAll(keepingCapacity: false)
    }
}
