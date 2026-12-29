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
    var onProgress: (([TranscriptionSegment]) -> Void)?
    var onFinalized: (([TranscriptionSegment]) -> Void)?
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
    /// Kept after transcription stops, because capture can go on without it.
    private var coverage: AudioChunkScheduler?

    static let reportableGap = 0.5
    /// The worse channel, since both usually miss the same stretch of the meeting.
    var untranscribedSeconds: Double {
        coverage?.allBackpressureMetrics().values.map(\.lostCoverageSeconds).max() ?? 0
    }
    static func gapDescription(_ seconds: Double) -> String? {
        guard seconds >= reportableGap else { return nil }
        let length = Duration.seconds(max(1, seconds.rounded())).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        return "About \(length) of audio was not transcribed."
    }
    private var meeting: UUID?
    private var revision = -1
    private var loadGeneration = UUID()

    var canBegin: Bool {
        !enabled || (!active && !finishing && !loading && loadedID != nil && loadedID == selectedID)
    }

    var installedFolder: URL? { UserDefaults.standard.url(forKey: "userSelectedModelFolder") }

    static func modelFolderPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use folder"
        return panel
    }

    func chooseFolder() {
        guard !active, !loading, !finishing else { return }
        let panel = Self.modelFolderPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        selectFolder(url, remember: true)
    }

    func selectFolder(_ url: URL, remember: Bool = false) {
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
                if remember { UserDefaults.standard.set(url, forKey: "userSelectedModelFolder") }
                models = found
                selectedID = found.first?.id
                modelStatus = "Local files found. Select a model and click Load."
            } catch {
                if !Task.isCancelled {
                    await manager.unloadActiveModel()
                    models = []; selectedID = nil; loadedID = nil
                }
                modelStatus = error.localizedDescription
            }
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
        coverage = queue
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
            // New text shows within a quarter second. The counters below it change slowly.
            var turn = 0
            while !Task.isCancelled, meeting == id {
                await refresh(id, counters: turn % 3 == 0)
                turn += 1
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        return queue
    }

    private func refresh(_ id: UUID, counters: Bool = true) async {
        let snapshot = await manager.timelineSnapshot(ifChangedSince: revision)
        guard counters else {
            if meeting == id { show(snapshot, for: id) }
            return
        }
        let counters = await manager.backpressureMetrics()
        let latency = await manager.lastInferenceSeconds
        let errors = await manager.errorsByStream()
        guard meeting == id else { return }
        show(snapshot, for: id)
        let values = counters.values
        let queue = values.reduce(0) { $0 + $1.bufferedSeconds }
        let lost = values.reduce(0) { $0 + $1.lostCoverageSeconds }
        var text = String(format: "Queued %.1f s · Lost transcription coverage %.2f s", queue, lost)
        if let latency { text += String(format: " · Last decode %.2f s", latency) }
        if text != metrics { metrics = text }
        if !errors.isEmpty { status = errors.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.displayName): \($0.value)" }.joined(separator: "\n") }
    }

    private func show(_ snapshot: TranscriptSnapshot?, for id: UUID) {
        guard let snapshot, snapshot.meetingID == id else { return }
        segments = snapshot.segments
        onProgress?(segments)
        revision = snapshot.revisionCount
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
            if started, await manager.errorsByStream().isEmpty {
                status = Self.gapDescription(untranscribedSeconds) ?? "Transcript complete"
            }
            if let directory, started {
                do {
                    let output = segments
                    try await Task.detached(priority: .utility) {
                        let data = try JSONEncoder().encode(output)
                        try data.write(to: directory.appendingPathComponent("transcript.json"), options: .atomic)
                    }.value
                } catch { status = "Could not save the transcript: " + error.localizedDescription }
            }
            onFinalized?(segments)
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
            onFinalized?(segments)
            active = false
            finishing = false
            meeting = nil
            scheduler = nil
            sessionStart = nil
            modelStatus = "Model unloaded due to memory pressure."
            status = "Transcription stopped because memory ran low. Audio capture continues, but the rest of this meeting will not be transcribed."
            sessionEnd = nil
        }
    }

    func clearDisplay() { segments = []; metrics = ""; status = ""; coverage = nil }

    func clear() {
        guard !active, !finishing else { return }
        segments = []
        metrics = ""
        status = ""
        coverage = nil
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
