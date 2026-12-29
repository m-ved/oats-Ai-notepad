import Foundation
import WhisperKit

/// WhisperKit's default loader retries a bad local tokenizer through the Hub. This
/// adapter uses the SDK's local-file BPE factory and supplies the tokenizer before
/// loadModels(). No pretrained identifier or network-capable fallback is invoked.
private struct LocalTokenizer: WhisperTokenizer {
    let bpe: TokenizerWrapper
    let specialTokens: SpecialTokens
    let allLanguageTokens: Set<Int>

    /// `languages` limits what automatic detection may choose. Nil allows every language of the model.
    init(folder: URL, languages: Set<String>? = nil) async throws {
        let local = try await AutoTokenizerWrapper.from(
            modelFolder: folder, hubApi: HubApiWrapper(downloadBase: folder, hfToken: "")
        )
        func id(_ names: String...) throws -> Int {
            for name in names {
                if let value = local.convertTokenToId(name), local.convertIdToToken(value) == name { return value }
            }
            throw TranscriptionError.modelCorrupted(modelID: "tokenizer", reason: "Missing \(names.joined(separator: " or ")).")
        }
        specialTokens = try SpecialTokens(
            endToken: id("<|endoftext|>"), englishToken: id("<|en|>"),
            noSpeechToken: id("<|nospeech|>", "<|nocaptions|>"), noTimestampsToken: id("<|notimestamps|>"),
            specialTokenBegin: id("<|endoftext|>"), startOfPreviousToken: id("<|startofprev|>"),
            startOfTranscriptToken: id("<|startoftranscript|>"), timeTokenBegin: id("<|0.00|>"),
            transcribeToken: id("<|transcribe|>"), translateToken: id("<|translate|>"), whitespaceToken: id("Ġ")
        )
        allLanguageTokens = Set(Constants.languages.values.filter { languages?.contains($0) ?? true }.compactMap { code in
            let name = "<|\(code)|>"
            guard let value = local.convertTokenToId(name), local.convertIdToToken(value) == name else { return nil }
            return value
        })
        bpe = local
    }

    func encode(text: String) -> [Int] { bpe.encode(text: text) }
    func decode(tokens: [Int]) -> String { bpe.decode(tokens: tokens) }
    func convertTokenToId(_ token: String) -> Int? { bpe.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { bpe.convertIdToToken(id) }

    // Word alignment is disabled by this provider. Preserve Unicode boundaries if
    // the SDK requests a grouping while decoding a segment.
    func splitToWordTokens(tokenIds: [Int]) -> (words: [String], wordTokens: [[Int]]) {
        var groups: [[Int]] = [], words: [String] = [], pending: [Int] = []
        for token in tokenIds {
            pending.append(token)
            let word = bpe.decode(tokens: pending)
            if word.contains("\u{FFFD}") { continue }
            words.append(word)
            groups.append(pending)
            pending.removeAll(keepingCapacity: true)
        }
        if !pending.isEmpty { words.append(bpe.decode(tokens: pending)); groups.append(pending) }
        return (words, groups)
    }
}

actor WhisperKitProvider: TranscriptionProvider {
    nonisolated let id = "whisperkit"
    nonisolated let displayName = "WhisperKit"
    nonisolated let capabilities: TranscriptionCapabilities = {
        var c = TranscriptionCapabilities.unverifiedDefault
        c.supportsOfflineInference = true
        c.supportsStreaming = true
        c.streamingMode = .chunkedWindowed
        c.supportsPartialResults = true
        c.supportsFinalResults = true
        c.supportsSegmentTimestamps = true
        c.supportsLanguageDetection = true
        c.supportsMultipleLanguages = true
        c.supportsCancellation = true
        return c
    }()
    /// A remainder shorter than this at the end of a window is not decoded a second time. Whisper
    /// invents words for such slivers. Audio that was never read is always decoded once. A window
    /// that ends at a pause leaves half a second to a second of quiet.
    private let unreadTail: Float
    /// Languages that automatic detection may choose from. Nil, the app's setting, allows all.
    private let detectable: Set<String>?
    init(unreadTail: Float = 1, detectable: Set<String>? = nil) {
        self.unreadTail = unreadTail
        self.detectable = detectable
    }

    private(set) var loadedModelID: String?
    private(set) var loadingStage = "Unloaded"
    private var engine: WhisperKit?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var generation: UInt64 = 0

    /// Actor reentrancy alone would allow a second decode during the first prediction.
    /// The worker per source awaits its operation, so each has at most one FIFO ticket.
    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    func discoverModels() async -> [TranscriptionModel] {
        // Filesystem discovery is explicit via LocalWhisperModels.discover(in:).
        ModelRegistry.provisionalCatalog.filter { model in WhisperReference.allCases.contains { $0.id == model.id } }
    }

    func loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws {
        generation &+= 1
        let request = generation
        await acquire()
        defer { release() }
        func check() throws {
            try Task.checkCancellation()
            guard request == generation else { throw TranscriptionError.cancelled }
        }
        try check()
        await engine?.unloadModels()
        engine = nil
        loadedModelID = nil
        var candidate: WhisperKit?
        do {
            loadingStage = "Checking local model and tokenizer"
            guard let folder = model.location, folder.isFileURL else { throw TranscriptionError.modelNotInstalled(model.id) }
            let assets = try LocalWhisperModels.resolve(folder)
            guard assets.reference.id == model.id, model.providerID == id else {
                throw TranscriptionError.modelNotFound(model.id)
            }
            try LocalWhisperModels.verify(assets)
            try check()
            loadingStage = "Loading local vocabulary"
            let tokenizer = try await LocalTokenizer(folder: assets.tokenizer, languages: detectable)
            try check()
            let config = WhisperKitConfig(
                modelFolder: folder.path, tokenizerFolder: assets.tokenizer,
                verbose: false, prewarm: false, load: false, download: false
            )
            let kit = try await WhisperKit(config)
            candidate = kit
            kit.tokenizer = tokenizer
            loadingStage = "Warming Core ML models"
            try await kit.prewarmModels()
            try check()
            loadingStage = "Loading Core ML models"
            try await kit.loadModels()
            try check()
            guard kit.textDecoder.logitsSize == assets.reference.vocabularySize,
                  kit.audioEncoder.embedSize == assets.reference.embeddingSize else {
                throw TranscriptionError.modelCorrupted(modelID: model.id, reason: "Encoder and decoder shapes do not match this model.")
            }
            // Injecting a tokenizer intentionally bypasses SDK variant detection.
            // Both checked model architectures are multilingual.
            kit.textDecoder.isModelMultilingual = true
            engine = kit
            loadedModelID = model.id
            loadingStage = "Ready"
        } catch {
            await candidate?.unloadModels()
            loadingStage = "Unloaded"
            throw error
        }
    }

    func unloadModel() async {
        generation &+= 1
        await acquire()
        defer { release() }
        await engine?.unloadModels()
        engine = nil
        loadedModelID = nil
        loadingStage = "Unloaded"
    }

    func cleanup() async { await unloadModel() }

    func makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession {
        guard loadedModelID == configuration.modelID else { throw TranscriptionError.modelNotLoaded(configuration.modelID) }
        let sessionGeneration = generation
        return WindowedTranscriptionSession(configuration: configuration, providerID: id) { [weak self] samples, config in
            guard let self else { throw TranscriptionError.sessionClosed }
            return try await self.predict(samples: samples, configuration: config, generation: sessionGeneration)
        }
    }

    func decode(samples: [Float], configuration: TranscriptionConfiguration) async throws -> [DecodedSpeechSpan] {
        try await predict(samples: samples, configuration: configuration, generation: generation)
    }

    private func predict(samples: [Float], configuration: TranscriptionConfiguration,
                         generation expected: UInt64) async throws -> [DecodedSpeechSpan] {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard generation == expected, let engine, loadedModelID == configuration.modelID else {
            throw TranscriptionError.modelNotLoaded(configuration.modelID)
        }
        guard !samples.isEmpty else { return [] }
        let language = configuration.language == .auto ? nil : String(configuration.language.code.prefix(while: { $0 != "-" }))
        let options = DecodingOptions(language: language, temperature: Float(configuration.decoding.temperature ?? 0),
                                      temperatureFallbackCount: 0, detectLanguage: language == nil,
                                      skipSpecialTokens: true, wordTimestamps: false, windowClipTime: unreadTail,
                                      suppressBlank: true, concurrentWorkerCount: 1)
        // Every window is independent. No audio or text prompt is retained between sources.
        let results = try await engine.transcribe(audioArray: samples, decodeOptions: options)
        try Task.checkCancellation()
        guard expected == generation else { throw TranscriptionError.cancelled }
        return results.flatMap { result in
            result.segments.compactMap { span -> DecodedSpeechSpan? in
                guard let speech = Self.speechText(span.text) else { return nil }
                return DecodedSpeechSpan(start: Double(span.start), end: Double(span.end),
                                         text: speech, language: result.language)
            }
        }
    }

    /// The Small checkpoint can emit this training label on trailing silence.
    /// A literal bracketed phrase inside an otherwise spoken sentence is retained.
    static func speechText(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != "[BLANK_AUDIO]" else { return nil }
        return withoutLoops(text)
    }

    /// The model sometimes gets stuck and writes the same words until its limit. A phrase of up to eight
    /// words that comes six times or more in a row is kept once. Numbers are left alone.
    static func withoutLoops(_ text: String) -> String {
        let words = text.split(separator: " ")
        guard words.count >= 6 else { return text }
        let plain = words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        var kept: [Substring] = [], i = 0, found = false
        while i < words.count {
            var end = i + 1
            for size in 1...8 where i + size * 6 <= words.count {
                var next = i + size
                while next + size <= words.count, plain[next..<(next + size)] == plain[i..<(i + size)] { next += size }
                guard next - i >= size * 6, plain[i..<(i + size)].contains(where: { $0.contains(where: \.isLetter) }) else { continue }
                // The last round is often cut off in the middle of the phrase.
                var rest = 0
                while next + rest < words.count, rest < size, plain[next + rest] == plain[i + rest] { rest += 1 }
                if next + rest == words.count { next += rest }
                kept += words[i..<(i + size)]
                end = next
                found = true
                break
            }
            if end == i + 1 { kept.append(words[i]) }
            i = end
        }
        return found ? kept.joined(separator: " ") : text
    }
}
