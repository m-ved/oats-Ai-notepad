import Foundation
import SpeakerKit

/// Experimental. Measured in Documentation/SPEAKER_BENCHMARK_RESULTS.md. Runs only when the
/// user asks for it, on a recording they kept.
actor SpeakerKitProvider: SpeakerDiarizationProvider {
    nonisolated let id = "speakerkit"
    let modelID = LocalSpeakerModels.modelID
    private let threshold: Float?
    private var engine: SpeakerKit?

    /// The threshold is a benchmark experiment. Nil keeps the model's own value.
    init(threshold: Float? = nil) { self.threshold = threshold }

    func load(from folder: URL) async throws {
        try LocalSpeakerModels.verify(folder)
        // An explicit modelFolder makes SpeakerKit return before its download path.
        engine = try await SpeakerKit(PyannoteConfig(modelFolder: folder.path, download: false,
                                                     load: true, verbose: false, logLevel: .none))
    }

    func diarize(_ samples: [Float], speakers: Int?, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn] {
        guard let engine else { throw SpeakerDiarizationError.notLoaded }
        guard !samples.isEmpty else { return [] }
        // The default exclusive mode keeps one speaker per frame and hides overlapping speech.
        let options = PyannoteDiarizationOptions(numberOfSpeakers: speakers, clusterDistanceThreshold: threshold,
                                                 useExclusiveReconciliation: false)
        let result = try await engine.diarize(audioArray: samples, options: options) { progress($0.fractionCompleted) }
        return result.segments.flatMap { segment in
            segment.speaker.speakerIds.map {
                SpeakerTurn(speaker: .numbered($0 + 1), start: Double(segment.startTime), end: Double(segment.endTime))
            }
        }
    }

    func unload() async {
        await engine?.unloadModels()
        engine = nil
    }
}
