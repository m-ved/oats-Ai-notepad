import AVFoundation
import Foundation

/// Independent audio source stream captured by MeetingEngine.
/// A source stream identifies the audio origin only; it does NOT imply a single human speaker.
enum TranscriptionSourceStream: String, Codable, Hashable, Sendable, CaseIterable {
    case microphone = "microphone"
    case application = "application"

    var displayName: String {
        switch self {
        case .microphone: return "Microphone"
        case .application: return "Application audio"
        }
    }
}

/// Explicit distinction between audio channel origin, unknown speaker, and confirmed speaker identity.
/// MeetingEngine must never fabricate personal speaker identities.
enum SpeakerAttribution: Equatable, Hashable, Codable, Sendable {
    case sourceStream(TranscriptionSourceStream)
    case unknown
    case confirmed(speakerID: String, displayName: String)

    var confirmedSpeakerID: String? {
        if case .confirmed(let id, _) = self { return id }
        return nil
    }

    var confirmedDisplayName: String? {
        if case .confirmed(_, let name) = self { return name }
        return nil
    }
}

struct TranscriptionLanguage: Equatable, Hashable, Codable, Sendable {
    let code: String
    let displayName: String

    static let auto = TranscriptionLanguage(code: "auto", displayName: "Auto-detect")
    static let english = TranscriptionLanguage(code: "en", displayName: "English")
    static let indianEnglish = TranscriptionLanguage(code: "en-IN", displayName: "English (India)")
    static let hindi = TranscriptionLanguage(code: "hi", displayName: "Hindi")
    static let hinglish = TranscriptionLanguage(code: "hi-Latn", displayName: "Hinglish (Hindi-English)")
}

/// Honest classification of how a provider produces incremental output.
/// Batch-only engines wrapped in an adapter must report `.none` rather than claiming native streaming.
enum TranscriptionStreamingMode: String, Codable, Equatable, Sendable {
    case none = "none"
    case chunkedWindowed = "chunkedWindowed"
    case nativeStreaming = "nativeStreaming"
}

/// Capabilities declared by a transcription provider.
/// Providers must only enable flags that have been verified for their implementation.
struct TranscriptionCapabilities: Equatable, Codable, Sendable {
    var supportsStreaming: Bool
    var streamingMode: TranscriptionStreamingMode
    var supportsBatch: Bool
    var supportsPartialResults: Bool
    var supportsFinalResults: Bool
    var supportsWordTimestamps: Bool
    var supportsSegmentTimestamps: Bool
    var supportsLanguageDetection: Bool
    var supportsMultipleLanguages: Bool
    var supportsConfigurableDecoding: Bool
    var supportsCancellation: Bool
    var supportsOfflineInference: Bool

    static let unverifiedDefault = TranscriptionCapabilities(
        supportsStreaming: false,
        streamingMode: .none,
        supportsBatch: false,
        supportsPartialResults: false,
        supportsFinalResults: false,
        supportsWordTimestamps: false,
        supportsSegmentTimestamps: false,
        supportsLanguageDetection: false,
        supportsMultipleLanguages: false,
        supportsConfigurableDecoding: false,
        supportsCancellation: false,
        supportsOfflineInference: false
    )
}

struct TranscriptionDecodingOptions: Equatable, Codable, Sendable {
    var temperature: Double?
    var beamSize: Int?
    var initialPrompt: String?
    var suppressBlank: Bool
    var enableWordTimestamps: Bool
    var detectLanguage: Bool

    init(temperature: Double? = nil,
         beamSize: Int? = nil,
         initialPrompt: String? = nil,
         suppressBlank: Bool = true,
         enableWordTimestamps: Bool = false,
         detectLanguage: Bool = true) {
        self.temperature = temperature
        self.beamSize = beamSize
        self.initialPrompt = initialPrompt
        self.suppressBlank = suppressBlank
        self.enableWordTimestamps = enableWordTimestamps
        self.detectLanguage = detectLanguage
    }
}

struct TranscriptionConfiguration: Equatable, Codable, Sendable {
    let meetingID: UUID
    let sourceStream: TranscriptionSourceStream
    let modelID: String
    let language: TranscriptionLanguage
    let decoding: TranscriptionDecodingOptions
    let enablePartialResults: Bool
    let chunkDurationSeconds: TimeInterval
    let requireOffline: Bool

    init(meetingID: UUID,
         sourceStream: TranscriptionSourceStream,
         modelID: String,
         language: TranscriptionLanguage = .auto,
         decoding: TranscriptionDecodingOptions = TranscriptionDecodingOptions(),
         enablePartialResults: Bool = true,
         chunkDurationSeconds: TimeInterval = 1.0,
         requireOffline: Bool = true) {
        self.meetingID = meetingID
        self.sourceStream = sourceStream
        self.modelID = modelID
        self.language = language
        self.decoding = decoding
        self.enablePartialResults = enablePartialResults
        self.chunkDurationSeconds = max(0.1, chunkDurationSeconds)
        self.requireOffline = requireOffline
    }
}

struct AudioDiscontinuityReference: Identifiable, Equatable, Hashable, Codable, Sendable {
    let id: UUID
    let sourceStream: TranscriptionSourceStream
    let timestampSeconds: Double
    let hostTime: UInt64
    let reason: String
    let missingDurationSeconds: Double?

    init(id: UUID = UUID(),
         sourceStream: TranscriptionSourceStream,
         timestampSeconds: Double,
         hostTime: UInt64,
         reason: String,
         missingDurationSeconds: Double? = nil) {
        self.id = id
        self.sourceStream = sourceStream
        self.timestampSeconds = timestampSeconds
        self.hostTime = hostTime
        self.reason = reason
        self.missingDurationSeconds = missingDurationSeconds
    }
}

struct TranscriptionWord: Equatable, Codable, Sendable {
    let text: String
    let startTime: Double
    let endTime: Double
    let confidence: Double?

    init(text: String, startTime: Double, endTime: Double, confidence: Double? = nil) {
        self.text = text
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.confidence = confidence
    }
}

struct TranscriptionSegment: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let meetingID: UUID
    let sourceStream: TranscriptionSourceStream
    var startTime: Double
    var endTime: Double
    var sourceHostTime: UInt64?
    var text: String
    var confidence: Double?
    var detectedLanguage: TranscriptionLanguage?
    var isFinal: Bool
    var revision: Int
    var speakerAttribution: SpeakerAttribution
    var speakerID: String?
    var speakerDisplayName: String?
    var words: [TranscriptionWord]?
    let providerID: String
    let modelID: String
    var discontinuityReferences: [AudioDiscontinuityReference]

    init(id: UUID = UUID(),
         meetingID: UUID,
         sourceStream: TranscriptionSourceStream,
         startTime: Double,
         endTime: Double,
         sourceHostTime: UInt64? = nil,
         text: String,
         confidence: Double? = nil,
         detectedLanguage: TranscriptionLanguage? = nil,
         isFinal: Bool,
         revision: Int = 1,
         speakerAttribution: SpeakerAttribution? = nil,
         speakerID: String? = nil,
         speakerDisplayName: String? = nil,
         words: [TranscriptionWord]? = nil,
         providerID: String,
         modelID: String,
         discontinuityReferences: [AudioDiscontinuityReference] = []) {
        self.id = id
        self.meetingID = meetingID
        self.sourceStream = sourceStream
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.sourceHostTime = sourceHostTime
        self.text = text
        self.confidence = confidence
        self.detectedLanguage = detectedLanguage
        self.isFinal = isFinal
        self.revision = max(1, revision)
        if let explicitAttribution = speakerAttribution {
            self.speakerAttribution = explicitAttribution
            self.speakerID = speakerID ?? explicitAttribution.confirmedSpeakerID
            self.speakerDisplayName = speakerDisplayName ?? explicitAttribution.confirmedDisplayName
        } else if let speakerID, let speakerDisplayName {
            self.speakerAttribution = .confirmed(speakerID: speakerID, displayName: speakerDisplayName)
            self.speakerID = speakerID
            self.speakerDisplayName = speakerDisplayName
        } else {
            self.speakerAttribution = .sourceStream(sourceStream)
            self.speakerID = nil
            self.speakerDisplayName = nil
        }
        self.words = words
        self.providerID = providerID
        self.modelID = modelID
        self.discontinuityReferences = discontinuityReferences
    }
}

struct TranscriptionResult: Equatable, Codable, Sendable {
    let sessionID: UUID
    let meetingID: UUID
    let sourceStream: TranscriptionSourceStream
    let providerID: String
    let modelID: String
    let segments: [TranscriptionSegment]
    let detectedLanguage: TranscriptionLanguage?
    let audioDurationSeconds: Double
    let processingDurationSeconds: Double
    var droppedChunks: Int
    var lostCoverageSeconds: Double
}

enum TranscriptionEvent: Equatable, Sendable {
    case retractPartial(UUID)
    case partial(TranscriptionSegment)
    case final(TranscriptionSegment)
    case revision(TranscriptionSegment)
    case completed(TranscriptionResult)
}

enum TranscriptionError: Error, LocalizedError, Equatable, Sendable {
    case providerNotFound(String)
    case modelNotFound(String)
    case modelNotInstalled(String)
    case modelNotLoaded(String)
    case modelIntegrityFailed(modelID: String, reason: String)
    case modelCorrupted(modelID: String, reason: String)
    case unsafeModelImport(String)
    case offlineRequired(String)
    case unsupportedCapability(providerID: String, capability: String)
    case invalidAudioFormat(String)
    case sessionClosed
    case cancelled
    case inferenceFailed(providerID: String, message: String)
    case resourceConstrained(String)
    case storageError(String)

    var errorDescription: String? {
        switch self {
        case .providerNotFound(let id):
            return "Transcription provider \"\(id)\" is not registered."
        case .modelNotFound(let id):
            return "Transcription model \"\(id)\" was not found in the local registry."
        case .modelNotInstalled(let id):
            return "Transcription model \"\(id)\" is not installed locally. Import or download the model before loading."
        case .modelNotLoaded(let id):
            return "Transcription model \"\(id)\" is not currently loaded."
        case .modelIntegrityFailed(let id, let reason):
            return "Integrity check failed for model \"\(id)\": \(reason)"
        case .modelCorrupted(let id, let reason):
            return "Local model \"\(id)\" is corrupted or incomplete: \(reason)"
        case .unsafeModelImport(let reason):
            return "Rejected local model import for safety: \(reason)"
        case .offlineRequired(let reason):
            return "Offline mode prevented a network operation: \(reason)"
        case .unsupportedCapability(let providerID, let capability):
            return "Provider \"\(providerID)\" does not support \(capability)."
        case .invalidAudioFormat(let reason):
            return "Unsupported transcription audio format: \(reason)"
        case .sessionClosed:
            return "The transcription session is already closed."
        case .cancelled:
            return "The transcription session was cancelled."
        case .inferenceFailed(let providerID, let message):
            return "Transcription failed in provider \"\(providerID)\": \(message)"
        case .resourceConstrained(let reason):
            return "Insufficient local resources for transcription: \(reason)"
        case .storageError(let reason):
            return "Model or transcript storage error: \(reason)"
        }
    }
}

/// Immutable 16 kHz mono signed PCM16 audio chunk distributed from AudioPipeline to transcription consumers.
/// Preserves original Core Audio host time and sample time for downstream alignment and diarization.
struct AudioChunk: Equatable, Codable, Sendable {
    static let expectedSampleRate: Double = 16_000
    static let expectedChannels: Int = 1

    let sequence: UInt64
    let sourceStream: TranscriptionSourceStream
    let sampleRate: Double
    let channelCount: Int
    let pcm16Data: Data
    let frameCount: Int
    let startTimeSeconds: Double
    let durationSeconds: Double
    let sourceHostTime: UInt64
    let sourceSampleTime: Double?
    var discontinuities: [AudioDiscontinuityReference]
    let rmsLevel: Double
    let isSilence: Bool

    var endTimeSeconds: Double { startTimeSeconds + durationSeconds }

    /// Converts PCM16 little-endian payload into normalized Float32 samples in [-1.0, 1.0].
    func float32Samples() -> [Float] {
        guard frameCount > 0, pcm16Data.count >= frameCount * 2 else { return [] }
        return pcm16Data.withUnsafeBytes { raw in
            let int16Ptr = raw.bindMemory(to: Int16.self)
            var out = [Float](repeating: 0, count: frameCount)
            let scale: Float = 1.0 / 32_768.0
            for i in 0..<frameCount {
                out[i] = Float(Int16(littleEndian: int16Ptr[i])) * scale
            }
            return out
        }
    }

    /// Creates an AudioChunk from normalized Float32 samples (useful for tests and local fixtures).
    static func fromFloat32(_ samples: [Float],
                            sequence: UInt64,
                            sourceStream: TranscriptionSourceStream,
                            sampleRate: Double = expectedSampleRate,
                            startTimeSeconds: Double,
                            sourceHostTime: UInt64 = 0,
                            sourceSampleTime: Double? = nil,
                            discontinuities: [AudioDiscontinuityReference] = [],
                            silenceThresholdRMS: Double = 1e-4) -> AudioChunk {
        var data = Data(capacity: samples.count * 2)
        var squareSum = 0.0
        for s in samples {
            let clamped = max(-1.0, min(1.0, Double(s.isFinite ? s : 0)))
            squareSum += clamped * clamped
            let scaled = Int16(max(Double(Int16.min), min(Double(Int16.max), (clamped * 32_767.0).rounded())))
            var le = scaled.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        let rms = samples.isEmpty ? 0.0 : sqrt(squareSum / Double(samples.count))
        return AudioChunk(
            sequence: sequence,
            sourceStream: sourceStream,
            sampleRate: sampleRate,
            channelCount: expectedChannels,
            pcm16Data: data,
            frameCount: samples.count,
            startTimeSeconds: startTimeSeconds,
            durationSeconds: sampleRate > 0 ? Double(samples.count) / sampleRate : 0,
            sourceHostTime: sourceHostTime,
            sourceSampleTime: sourceSampleTime,
            discontinuities: discontinuities,
            rmsLevel: rms,
            isSilence: rms < silenceThresholdRMS
        )
    }
}
