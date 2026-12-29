import Foundation

/// A local engine that separates anonymous voices in one 16 kHz mono recording.
/// Implementations load files the user already has. They must not use the network,
/// and must not return or store voice embeddings.
protocol SpeakerDiarizationProvider: Sendable {
    var id: String { get }
    func load(from folder: URL) async throws
    var modelID: String { get async }
    /// Turn times are seconds from the first sample. Overlapping turns are allowed.
    /// A nil speaker count lets the engine decide. Progress runs from 0 to 1.
    func diarize(_ samples: [Float], speakers: Int?, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn]
    func unload() async
}

enum SpeakerDiarizationError: Error, LocalizedError, Equatable {
    case modelMissing([String])
    case modelDamaged(String)
    case notLoaded
    case recordingUnavailable
    case recordingInUse
    case unsupportedRecording
    case noTimingReference
    case invalidOutput
    case noVoices
    case tooLong(minutes: Int)
    case transcriptionModelLoaded

    var errorDescription: String? {
        switch self {
        case .modelMissing(let files):
            return "The speaker model is incomplete: \(files.count) files missing, including \(files.first ?? "")."
        case .modelDamaged(let file): return "\(file) differs from the supported speaker model."
        case .notLoaded: return "Load the speaker model first."
        case .recordingUnavailable: return "This meeting has no saved recording. Speaker detection needs the raw audio."
        case .recordingInUse: return "Wait until the recording has finished."
        case .unsupportedRecording: return "The saved recording is damaged or uses an unsupported format."
        case .noTimingReference: return "The recording could not be matched to the transcript's timeline."
        case .invalidOutput: return "The speaker model returned unusable timings."
        case .noVoices: return "No voices were found in the application audio. Nothing was changed."
        case .tooLong(let minutes): return "This recording is too long for this Mac's memory. The limit here is about \(minutes) minutes."
        case .transcriptionModelLoaded: return "Unload the transcription model in Local models first. This Mac has too little memory for both."
        }
    }
}

enum SpeakerAlignment {
    /// Provisional limits. Checked against six public meetings, not tuned.
    static let minimumShare = 0.25
    static let minimumOverlap = 0.25

    /// Matches application lines to turns by shared time. A line with too little matching
    /// speech is unknown. A line where a second voice has a substantial share is multiple.
    static func assign(_ segments: [TranscriptionSegment], turns: [SpeakerTurn]) -> [UUID: SpeakerAssignment] {
        let turns = turns.sorted { $0.start < $1.start }
        var latestEnd = -Double.infinity
        let reach = turns.map { turn -> Double in latestEnd = max(latestEnd, turn.end); return latestEnd }
        var lower = 0
        var result: [UUID: SpeakerAssignment] = [:]
        for segment in segments.filter({ $0.sourceStream == .application }).sorted(by: { $0.startTime < $1.startTime }) {
            while lower < turns.count, reach[lower] <= segment.startTime { lower += 1 }
            var seconds: [SpeakerKey: Double] = [:]
            var index = lower
            while index < turns.count, turns[index].start < segment.endTime {
                let overlap = min(turns[index].end, segment.endTime) - max(turns[index].start, segment.startTime)
                if overlap > 0 { seconds[turns[index].speaker, default: 0] += overlap }
                index += 1
            }
            let ranked = seconds.sorted { ($1.value, $0.key.rawValue) < ($0.value, $1.key.rawValue) }
            let needed = min(minimumOverlap, (segment.endTime - segment.startTime) * 0.2)
            guard let first = ranked.first, first.value >= needed else { result[segment.id] = .unknown; continue }
            let total = ranked.reduce(0) { $0 + $1.value }
            let voices = ranked.filter { $0.value >= total * minimumShare }.map(\.key)
            result[segment.id] = voices.count > 1 ? .multiple(voices) : .speaker(first.key)
        }
        return result
    }
}

/// Runs after a meeting, on its explicitly retained recording. A failure throws and leaves
/// the transcript and any existing speaker labels as they were. Reads audio, never writes it.
struct RecordedMeetingDiarizer {
    let provider: any SpeakerDiarizationProvider

    func run(recording: URL, segments: [TranscriptionSegment], speakers: Int? = nil,
             progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> AutomaticSpeakers {
        let recording = try RecordedApplicationAudio(directory: recording, segments: segments)
        try Task.checkCancellation()
        let raw = try await provider.diarize(recording.samples, speakers: speakers, progress: progress)
        try Task.checkCancellation()
        let limit = Double(recording.samples.count) / RecordedApplicationAudio.rate
        guard raw.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }) else {
            throw SpeakerDiarizationError.invalidOutput
        }
        var numbers: [SpeakerKey: SpeakerKey] = [:]
        var turns: [SpeakerTurn] = []
        for turn in raw.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            // Models pad the last window, so output can run past the recording.
            let pieces = recording.meetingTimes(from: max(0, turn.start), to: min(limit, turn.end))
            guard !pieces.isEmpty else { continue }
            let key = numbers[turn.speaker] ?? .numbered(numbers.count + 1)
            numbers[turn.speaker] = key
            turns += pieces.map { SpeakerTurn(speaker: key, start: $0.lowerBound, end: $0.upperBound) }
        }
        return AutomaticSpeakers(providerID: provider.id, modelID: await provider.modelID,
                                 turns: turns.sorted { ($0.start, $0.end) < ($1.start, $1.end) })
    }
}
