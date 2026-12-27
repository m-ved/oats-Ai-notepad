import AppKit
import Combine
import UniformTypeIdentifiers

/// Observed by the transcript pane only. Capture and the menu bar do not observe decoder updates.
@MainActor
final class TranscriptWorkspace: ObservableObject {
    @Published var enabled = false {
        didSet { if !enabled, loadedID != nil { unload() } }
    }
    @Published private(set) var models: [TranscriptionModel] = []
    @Published var selectedID: String?
    @Published private(set) var loadedID: String?
    @Published private(set) var modelStatus = "Choose a local model folder."
    @Published private(set) var loading = false
    @Published private(set) var active = false
    @Published private(set) var finishing = false
    @Published private(set) var transcriptionPaused = false
    @Published private(set) var status = ""
    @Published private(set) var segments: [TranscriptionSegment] = []
    @Published private(set) var metrics = ""
    private let manager = TranscriptionManager()
    private let provider: any TranscriptionProvider
    private let discover: @Sendable (URL) throws -> [TranscriptionModel]

    init(provider: any TranscriptionProvider = WhisperKitProvider(),
         discover: @escaping @Sendable (URL) throws -> [TranscriptionModel] = { try LocalWhisperModels.discover(in: $0) }) {
        self.provider = provider
        self.discover = discover
    }
    private var operation: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var sessionStart: Task<Bool, Never>?
    private var sessionEnd: Task<Void, Never>?
    private var scheduler: AudioChunkScheduler?
    private var meeting: UUID?
    private var revision = -1
    private var loadGeneration = UUID()

    var canBegin: Bool {
        !enabled || (!active && !finishing && !loading && loadedID != nil && loadedID == selectedID)
    }

    func chooseFolder() {
        guard !active, !loading, !finishing else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        selectFolder(url)
    }

    func selectFolder(_ url: URL) {
        guard !active, !loading, !finishing else { return }
        let discover = self.discover
        loading = true
        modelStatus = "Checking local model files…"
        operation = Task {
            do {
                let found = try await Task.detached(priority: .utility) { try discover(url) }.value
                try Task.checkCancellation()
                guard !found.isEmpty else { throw TranscriptionError.modelNotFound("Select a supported model or its parent folder.") }
                await manager.unloadActiveModel()
                loadedID = nil
                models = found
                selectedID = found.first?.id
                modelStatus = "Local files found. Select a model and click Load."
            } catch { modelStatus = error.localizedDescription }
            loading = false
            operation = nil
        }
    }

    func load() {
        guard !active, !finishing, !loading, let model = models.first(where: { $0.id == selectedID }) else { return }
        loading = true
        loadedID = nil
        modelStatus = "Preparing \(model.displayName)…"
        let token = UUID()
        loadGeneration = token
        operation = Task {
            let progress = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled else { break }
                    guard let whisper = provider as? WhisperKitProvider else { break }
                    let stage = await whisper.loadingStage
                    guard !Task.isCancelled, loading else { break }
                    if !stage.isEmpty, modelStatus != stage { modelStatus = stage }
                }
            }
            defer { progress.cancel(); loading = false; operation = nil }
            await manager.register(provider: provider)
            do {
                try await manager.loadLocalModel(model)
                try Task.checkCancellation()
                guard token == loadGeneration else { throw CancellationError() }
                loadedID = model.id
                modelStatus = "\(model.displayName) ready"
            } catch {
                await manager.unloadActiveModel()
                modelStatus = Task.isCancelled ? "Loading cancelled." : error.localizedDescription
            }
        }
    }

    func cancelLoading() {
        loadGeneration = UUID()
        operation?.cancel()
        modelStatus = "Cancelling…"
    }

    func unload() {
        guard !active, !finishing, !loading else { return }
        loading = true
        loadedID = nil
        modelStatus = "Unloading…"
        operation = Task {
            await manager.unloadActiveModel()
            loading = false
            modelStatus = "Model unloaded."
            operation = nil
        }
    }

    func begin(_ id: UUID) -> AudioChunkScheduler? {
        guard enabled, canBegin else { return nil }
        let queue = AudioChunkScheduler(chunkDurationSeconds: 0.25, maxBufferedChunksPerStream: 48)
        scheduler = queue
        meeting = id
        active = true
        transcriptionPaused = false
        segments = []
        revision = -1
        metrics = ""
        status = "Listening for speech"
        sessionStart = Task {
            do {
                _ = try await manager.startSession(meetingID: id, scheduler: queue)
                return true
            } catch {
                queue.cancel()
                if meeting == id { status = "Transcription unavailable: " + error.localizedDescription }
                return false
            }
        }
        poll = Task {
            while !Task.isCancelled, meeting == id {
                await refresh(id)
                try? await Task.sleep(nanoseconds: 750_000_000)
            }
        }
        return queue
    }

    private func refresh(_ id: UUID) async {
        let snapshot = await manager.timelineSnapshot(ifChangedSince: revision)
        let counters = await manager.backpressureMetrics()
        let latency = await manager.lastInferenceSeconds
        let errors = await manager.errorsByStream()
        guard meeting == id else { return }
        if let snapshot, snapshot.meetingID == id {
            segments = snapshot.segments
            revision = snapshot.revisionCount
        }
        let values = counters.values
        let queue = values.reduce(0) { $0 + $1.bufferedSeconds }
        let lost = values.reduce(0) { $0 + $1.lostCoverageSeconds }
        var text = String(format: "Queued %.1f s · Lost transcription coverage %.2f s", queue, lost)
        if let latency { text += String(format: " · Last decode %.2f s", latency) }
        if text != metrics { metrics = text }
        if !errors.isEmpty { status = errors.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.displayName): \($0.value)" }.joined(separator: "\n") }
    }

    func toggleRecognizerPause() -> Bool {
        transcriptionPaused.toggle()
        status = transcriptionPaused ? "Transcription paused · audio capture continues" : "Listening for speech"
        return transcriptionPaused
    }

    func paused(_ paused: Bool) {
        guard active, !finishing else { return }
        if paused { status = "Recording paused · processing captured speech" }
        else { status = transcriptionPaused ? "Transcription paused · audio capture continues" : "Listening for speech" }
    }

    /// Called after the worker has stopped its producers and delivered the converter tail.
    func finish(directory: URL? = nil) {
        guard active, !finishing, let id = meeting else { return }
        finishing = true
        status = "Finalizing captured speech…"
        sessionEnd = Task {
            let started = await sessionStart?.value == true
            if started { _ = await manager.finishSession() }
            await refresh(id)
            guard meeting == id else { return }
            if started, await manager.errorsByStream().isEmpty { status = "Transcript complete" }
            if let directory, started {
                do {
                    let output = segments
                    try await Task.detached(priority: .utility) {
                        let data = try JSONEncoder().encode(output)
                        try data.write(to: directory.appendingPathComponent("transcript.json"), options: .atomic)
                    }.value
                } catch { status = "Could not save the transcript: " + error.localizedDescription }
            }
            poll?.cancel()
            scheduler = nil
            sessionStart = nil
            active = false
            finishing = false
            meeting = nil
            sessionEnd = nil
        }
    }

    func criticalMemoryPressure() {
        if loading { cancelLoading(); return }
        guard loadedID != nil, !finishing else { return }
        if !active { unload(); return }
        // Close the bounded channel immediately. The microphone and tap keep running.
        let pending = sessionStart
        let id = meeting
        scheduler?.cancel()
        poll?.cancel()
        finishing = true
        loadedID = nil
        status = "Stopping transcription due to memory pressure."
        sessionEnd = Task {
            _ = await pending?.value
            await manager.cancelSession()
            if let id { await refresh(id) }
            await manager.unloadActiveModel()
            active = false
            finishing = false
            meeting = nil
            scheduler = nil
            sessionStart = nil
            modelStatus = "Model unloaded due to memory pressure."
            status = "Transcription stopped. Audio capture continues."
            sessionEnd = nil
        }
    }

    func clear() {
        guard !active, !finishing else { return }
        segments = []
        metrics = ""
        status = ""
        Task { await manager.clearCompletedTranscript() }
    }

    static func timestamp(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    var transcriptText: String {
        segments.map { item in
            let source = item.sourceStream == .microphone ? "Microphone" : "Application"
            let partial = item.isFinal ? "" : " (partial)"
            return "[\(Self.timestamp(item.startTime))–\(Self.timestamp(item.endTime))] \(source)\(partial): \(item.text)"
        }.joined(separator: "\n")
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcriptText, forType: .string)
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Meeting transcript.txt"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try transcriptText.write(to: file, atomically: true, encoding: .utf8) }
        catch { status = "Export failed: " + error.localizedDescription }
    }

    func awaitFinalization() async {
        if active { finish() }
        await sessionEnd?.value
    }
}
