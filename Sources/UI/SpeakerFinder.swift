import Combine
import Foundation

/// Runs speaker detection when the user asks for it, on one meeting at a time.
/// Capture always comes first: starting a recording or running short of memory cancels a run.
@MainActor
final class SpeakerFinder: ObservableObject {
    enum State: Equatable {
        case idle
        /// Nil progress while files are checked and the model loads.
        case running(UUID, Double?)
        case finished(UUID, String)
        case failed(UUID, String)
    }
    @Published private(set) var state = State.idle
    @Published private(set) var modelFolder: URL?
    @Published private(set) var modelStatus = ""
    var running: Bool { if case .running = state { true } else { false } }

    private static let folderKey = "oats.speakerModelFolder"
    private let defaults: UserDefaults
    private let recordings: URL
    private let memory: UInt64
    private let verify: @Sendable (URL) throws -> Void
    private let provider: @Sendable () -> any SpeakerDiarizationProvider
    private var task: Task<Void, Never>?
    private var captureWatch: AnyCancellable?
    private var transcriptionModelLoaded: () -> Bool = { false }

    init(defaults: UserDefaults = .standard, recordings: URL = AudioPipeline.sessionsRoot,
         memory: UInt64 = ProcessInfo.processInfo.physicalMemory,
         verify: @escaping @Sendable (URL) throws -> Void = { try LocalSpeakerModels.verify($0) },
         provider: @escaping @Sendable () -> any SpeakerDiarizationProvider = { SpeakerKitProvider() }) {
        self.defaults = defaults
        self.recordings = recordings
        self.memory = memory
        self.verify = verify
        self.provider = provider
        modelFolder = defaults.url(forKey: Self.folderKey)
    }

    func yield(to session: SessionController) {
        captureWatch = session.$phase.sink { [weak self] phase in if !phase.canStart { self?.cancel() } }
        session.onCriticalMemory = { [weak self] in self?.cancel() }
        transcriptionModelLoaded = { [weak session] in session?.transcript.loadedID != nil }
    }

    /// Accepts the model folder or the folder that contains it.
    func chooseModel(_ url: URL) {
        let candidates = [url, url.appending(path: "SpeakerKit")]
        do {
            guard let folder = candidates.first(where: { (try? verify($0)) != nil }) else { try verify(url); return }
            modelFolder = folder
            defaults.set(folder, forKey: Self.folderKey)
            modelStatus = "Speaker model verified."
        } catch { modelStatus = error.localizedDescription }
    }

    /// Measured peak was 1,033 MB for 30 minutes and 1,585 MB for 62. Rounded up, and
    /// allowed at most a quarter of this Mac's memory.
    var longestMinutes: Int { max(0, Int((Double(memory) / 4 / 1_000_000 - 500) / 18)) }

    func find(in item: LocalNote, speakers: Int?, store: MeetingLibraryStore) {
        guard !running, let segments = item.transcript, !segments.isEmpty, let folder = modelFolder else { return }
        let id = item.id
        guard let recording = item.recording.map({ recordings.appending(path: $0.uuidString) }) else {
            state = .failed(id, SpeakerDiarizationError.recordingUnavailable.localizedDescription)
            return
        }
        state = .running(id, nil)
        let provider = self.provider()
        let limit = longestMinutes
        let crowded = memory < 12 << 30 && transcriptionModelLoaded()
        task = Task { [weak self] in
            var outcome: State
            do {
                if crowded { throw SpeakerDiarizationError.transcriptionModelLoaded }
                let bytes = try? recording.appending(path: "system.wav").resourceValues(forKeys: [.fileSizeKey]).fileSize
                if (bytes ?? 0) / 32_000 / 60 > limit { throw SpeakerDiarizationError.tooLong(minutes: limit) }
                try await provider.load(from: folder)
                try Task.checkCancellation()
                let detected = try await RecordedMeetingDiarizer(provider: provider)
                    .run(recording: recording, segments: segments, speakers: speakers) { [weak self] value in
                        Task { @MainActor [weak self] in
                            guard let self, case .running(id, let shown) = self.state, value > shown ?? -1 else { return }
                            self.state = .running(id, value)
                        }
                    }
                try Task.checkCancellation()
                guard !detected.turns.isEmpty else { throw SpeakerDiarizationError.noVoices }
                guard store.note(id)?.transcript == segments else { throw CancellationError() }
                store.acceptSpeakers(id, detected)
                outcome = .finished(id, Self.summary(detected, segments))
            } catch {
                outcome = error is CancellationError || Task.isCancelled ? .idle : .failed(id, error.localizedDescription)
            }
            await provider.unload()
            self?.state = outcome
            self?.task = nil
        }
    }

    func cancel() { task?.cancel() }

    /// SpeakerKit can skip audio it fails to process without reporting it. Unmatched lines
    /// are the visible sign, so they are always counted.
    private static func summary(_ detected: AutomaticSpeakers, _ segments: [TranscriptionSegment]) -> String {
        let speakers = Set(detected.turns.map(\.speaker)).count
        let unmatched = SpeakerAlignment.assign(segments, turns: detected.turns).values.filter { $0 == .unknown }.count
        return "Found \(speakers) \(speakers == 1 ? "speaker" : "speakers") in the application audio."
            + (unmatched == 0 ? "" : " \(unmatched) \(unmatched == 1 ? "line" : "lines") could not be matched.")
    }
}
