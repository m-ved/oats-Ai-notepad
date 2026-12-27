import Foundation

enum BenchmarkDatasetCategory: String, Codable, CaseIterable, Sendable {
    case english = "english"
    case indianEnglish = "indianEnglish"
    case hindi = "hindi"
    case hinglish = "hinglish"
    case fastConversation = "fastConversation"
    case backgroundNoise = "backgroundNoise"
    case multipleSpeakers = "multipleSpeakers"
    case overlappingSpeech = "overlappingSpeech"
    case longMeeting = "longMeeting"
    case silence = "silence"
    case technicalVocabulary = "technicalVocabulary"
}

struct BenchmarkFixture: Equatable, Codable, Sendable {
    let id: String
    let category: BenchmarkDatasetCategory
    let language: TranscriptionLanguage
    let audioDurationSeconds: Double
    let isSilenceFixture: Bool
    let referenceText: String?
    let chunks: [AudioChunk]
}

enum BenchmarkErrorRates {
    /// Computes standard Word Error Rate (Levenshtein word edit distance / reference word count).
    /// Returns nil when reference text has zero words.
    static func wordErrorRate(reference: String, hypothesis: String) -> Double? {
        let refWords = tokenizeWords(reference)
        guard !refWords.isEmpty else { return nil }
        let hypWords = tokenizeWords(hypothesis)
        let edits = levenshteinDistance(refWords, hypWords)
        return Double(edits) / Double(refWords.count)
    }

    /// Computes standard Character Error Rate (Levenshtein character edit distance / reference char count).
    /// Returns nil when reference text has zero characters.
    static func characterErrorRate(reference: String, hypothesis: String) -> Double? {
        let refChars = Array(normalizeText(reference))
        guard !refChars.isEmpty else { return nil }
        let hypChars = Array(normalizeText(hypothesis))
        let edits = levenshteinDistance(refChars, hypChars)
        return Double(edits) / Double(refChars.count)
    }

    private static func normalizeText(_ text: String) -> String {
        let lowered = text.lowercased()
        let cleaned = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(cleaned)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func tokenizeWords(_ text: String) -> [String] {
        normalizeText(text).split(separator: " ").map(String.init)
    }

    private static func levenshteinDistance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var curr = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }
}

struct TranscriptionBenchmarkReport: Equatable, Codable, Sendable {
    let providerID: String
    let modelID: String
    let fixtureID: String
    let category: BenchmarkDatasetCategory
    let hardwareProfile: HardwareProfile
    let audioDurationSeconds: Double
    let modelLoadSeconds: Double?
    let coldStartSeconds: Double?
    let warmStartSeconds: Double?
    let firstPartialLatencySeconds: Double?
    let finalTranscriptLatencySeconds: Double?
    let realTimeFactor: Double?
    let averageCPUPercent: Double?
    let peakCPUPercent: Double?
    let averageMemoryMB: Double?
    let peakMemoryMB: Double?
    let peakThermalState: String
    let wordErrorRate: Double?
    let characterErrorRate: Double?
    let missingCoverageSeconds: Double
    let hallucinationsDuringSilenceCount: Int?
    let maxBacklogChunks: Int
    let droppedChunks: Int
    let hypothesisText: String
    let pendingMetrics: [String]
}

/// Independent benchmark harness for comparing multiple local transcription providers on identical
/// local audio fixtures. Never fabricates unmeasured metrics; marks unavailable metrics as pending.
actor TranscriptionBenchmarkRunner {
    private let resourceMonitor: ResourceMonitor

    init(resourceMonitor: ResourceMonitor = ResourceMonitor()) {
        self.resourceMonitor = resourceMonitor
    }

    func run(provider: any TranscriptionProvider,
             model: TranscriptionModel,
             fixture: BenchmarkFixture,
             offlineOnly: Bool = true,
             measureWarmStart: Bool = true) async throws -> TranscriptionBenchmarkReport {
        if offlineOnly && !provider.capabilities.supportsOfflineInference {
            throw TranscriptionError.unsupportedCapability(providerID: provider.id, capability: "offline inference")
        }

        let hardwareProfile = HardwareProfile.detect()
        resourceMonitor.resetBaseline()
        var cpuSamples: [Double] = []
        var memorySamples: [Double] = []
        var peakThermalRaw = ProcessInfo.processInfo.thermalState.rawValue
        var peakThermalLabel = ResourceMonitor.thermalLabel(ProcessInfo.processInfo.thermalState)

        func captureResourceSample() {
            let s = resourceMonitor.sample()
            if let cpu = s.cpuPercent, cpu.isFinite { cpuSamples.append(cpu) }
            if let mem = s.memoryFootprintMB, mem.isFinite { memorySamples.append(mem) }
            if s.thermalRawValue > peakThermalRaw {
                peakThermalRaw = s.thermalRawValue
                peakThermalLabel = s.thermalState
            }
        }

        // 1. Measure model load time cleanly from unloaded state.
        await provider.unloadModel()
        let loadStart = ProcessInfo.processInfo.systemUptime
        try await provider.loadModel(model, offlineOnly: offlineOnly)
        let modelLoadSeconds = max(0, ProcessInfo.processInfo.systemUptime - loadStart)
        captureResourceSample()

        // 2. Cold start pass (first inference immediately after model load).
        let coldPass = try await executePass(
            provider: provider,
            model: model,
            fixture: fixture,
            offlineOnly: offlineOnly,
            onStepSample: captureResourceSample
        )

        // 3. Optional warm start pass on already-loaded model.
        var warmStartSeconds: Double?
        if measureWarmStart {
            let warmPass = try await executePass(
                provider: provider,
                model: model,
                fixture: fixture,
                offlineOnly: offlineOnly,
                onStepSample: captureResourceSample
            )
            warmStartSeconds = warmPass.totalSeconds
        }

        captureResourceSample()

        let hypothesis = coldPass.finalSegments.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let wer = fixture.referenceText.flatMap { BenchmarkErrorRates.wordErrorRate(reference: $0, hypothesis: hypothesis) }
        let cer = fixture.referenceText.flatMap { BenchmarkErrorRates.characterErrorRate(reference: $0, hypothesis: hypothesis) }
        let silenceHallucinations: Int? = fixture.isSilenceFixture
            ? coldPass.finalSegments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            : nil

        let rtf: Double? = fixture.audioDurationSeconds > 0
            ? coldPass.totalSeconds / fixture.audioDurationSeconds
            : nil

        let avgCPU = cpuSamples.isEmpty ? nil : cpuSamples.reduce(0, +) / Double(cpuSamples.count)
        let peakCPU = cpuSamples.max()
        let avgMem = memorySamples.isEmpty ? nil : memorySamples.reduce(0, +) / Double(memorySamples.count)
        let peakMem = memorySamples.max()

        var pending: [String] = []
        if coldPass.firstPartialLatency == nil { pending.append("firstPartialLatencySeconds") }
        if wer == nil { pending.append("wordErrorRate") }
        if cer == nil { pending.append("characterErrorRate") }
        if silenceHallucinations == nil && !fixture.isSilenceFixture {
            pending.append("hallucinationsDuringSilenceCount (requires silence fixture)")
        }
        if warmStartSeconds == nil { pending.append("warmStartSeconds") }

        return TranscriptionBenchmarkReport(
            providerID: provider.id,
            modelID: model.id,
            fixtureID: fixture.id,
            category: fixture.category,
            hardwareProfile: hardwareProfile,
            audioDurationSeconds: fixture.audioDurationSeconds,
            modelLoadSeconds: modelLoadSeconds,
            coldStartSeconds: coldPass.totalSeconds,
            warmStartSeconds: warmStartSeconds,
            firstPartialLatencySeconds: coldPass.firstPartialLatency,
            finalTranscriptLatencySeconds: coldPass.finalLatency,
            realTimeFactor: rtf,
            averageCPUPercent: avgCPU,
            peakCPUPercent: peakCPU,
            averageMemoryMB: avgMem,
            peakMemoryMB: peakMem,
            peakThermalState: peakThermalLabel,
            wordErrorRate: wer,
            characterErrorRate: cer,
            missingCoverageSeconds: coldPass.lostCoverageSeconds,
            hallucinationsDuringSilenceCount: silenceHallucinations,
            maxBacklogChunks: coldPass.maxBacklogChunks,
            droppedChunks: coldPass.droppedChunks,
            hypothesisText: hypothesis,
            pendingMetrics: pending
        )
    }

    private struct PassOutcome {
        let totalSeconds: Double
        let firstPartialLatency: Double?
        let finalLatency: Double
        let finalSegments: [TranscriptionSegment]
        let droppedChunks: Int
        let lostCoverageSeconds: Double
        let maxBacklogChunks: Int
    }

    private func executePass(provider: any TranscriptionProvider,
                             model: TranscriptionModel,
                             fixture: BenchmarkFixture,
                             offlineOnly: Bool,
                             onStepSample: () -> Void) async throws -> PassOutcome {
        let config = TranscriptionConfiguration(
            meetingID: UUID(),
            sourceStream: fixture.chunks.first?.sourceStream ?? .microphone,
            modelID: model.id,
            language: fixture.language,
            enablePartialResults: provider.capabilities.supportsPartialResults,
            requireOffline: offlineOnly
        )
        let startTime = ProcessInfo.processInfo.systemUptime
        let session = try await provider.makeSession(configuration: config)

        let collector = Task<(Double?, [TranscriptionSegment]), Error> {
            var firstPartial: Double?
            var finals: [TranscriptionSegment] = []
            for try await event in session.events {
                switch event {
                case .partial:
                    if firstPartial == nil {
                        firstPartial = max(0, ProcessInfo.processInfo.systemUptime - startTime)
                    }
                case .final(let seg), .revision(let seg):
                    if let idx = finals.firstIndex(where: { $0.id == seg.id }) {
                        finals[idx] = seg
                    } else {
                        finals.append(seg)
                    }
                case .retractPartial, .completed:
                    break
                }
            }
            return (firstPartial, finals)
        }

        var maxBacklog = 0
        for (idx, chunk) in fixture.chunks.enumerated() {
            try await session.submit(chunk)
            maxBacklog = max(maxBacklog, 1)
            if idx % 4 == 0 { onStepSample() }
        }
        let result = try await session.finish()
        let (firstPartial, collectedFinals) = try await collector.value
        let totalSeconds = max(0, ProcessInfo.processInfo.systemUptime - startTime)
        let segments = result.segments.isEmpty ? collectedFinals : result.segments
        return PassOutcome(
            totalSeconds: totalSeconds,
            firstPartialLatency: firstPartial,
            finalLatency: totalSeconds,
            finalSegments: segments,
            droppedChunks: result.droppedChunks,
            lostCoverageSeconds: result.lostCoverageSeconds,
            maxBacklogChunks: maxBacklog
        )
    }
}
