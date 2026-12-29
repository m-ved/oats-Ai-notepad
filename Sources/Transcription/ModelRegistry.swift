import Foundation

enum ModelInstallStatus: String, Codable, Equatable, Sendable {
    case notInstalled = "notInstalled"
    case installed = "installed"
    case missingFiles = "missingFiles"
    case corrupted = "corrupted"
    case updateAvailable = "updateAvailable"
}

struct ModelHardwareCompatibility: Equatable, Codable, Sendable {
    let minimumMemoryGB: Int
    let recommendedMemoryGB: Int
    let minimumProfile: HardwareProfileTier
    let requiresAppleSilicon: Bool
    let minimumMacOSVersion: String
}

struct ModelIntegrityManifest: Equatable, Codable, Sendable {
    let algorithm: String
    /// Relative file paths inside the model directory mapped to lowercase hex SHA-256 digests.
    let fileChecksums: [String: String]

    init(algorithm: String = "SHA-256", fileChecksums: [String: String]) {
        self.algorithm = algorithm
        self.fileChecksums = fileChecksums
    }
}

struct ModelLicenseInfo: Equatable, Codable, Sendable {
    let spdxIdentifier: String
    let attributionRequired: Bool
    let attributionText: String?
    let redistributionVerified: Bool
    let licenseURL: URL?
}

struct TranscriptionModel: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let displayName: String
    let providerID: String
    let version: String
    let supportedLanguages: [TranscriptionLanguage]
    var storageBytes: UInt64
    let recommendedMemoryBytes: UInt64
    var location: URL?
    var installStatus: ModelInstallStatus
    let license: ModelLicenseInfo
    let sourceURL: URL?
    var integrity: ModelIntegrityManifest?
    let hardwareCompatibility: ModelHardwareCompatibility
    let quantization: String?
    let requiredFiles: [String]
}

/// Persistent local catalog and installation registry for offline transcription models.
/// Never bundles model weights and never triggers automatic network downloads.
actor ModelRegistry {
    private var modelsByID: [String: TranscriptionModel] = [:]
    private let registryURL: URL?

    init(registryURL: URL? = nil, seedCatalog: [TranscriptionModel] = ModelRegistry.provisionalCatalog) {
        self.registryURL = registryURL
        for model in seedCatalog {
            modelsByID[model.id] = model
        }
        if let registryURL, FileManager.default.fileExists(atPath: registryURL.path) {
            if let data = try? Data(contentsOf: registryURL),
               let persisted = try? JSONDecoder().decode([TranscriptionModel].self, from: data) {
                for model in persisted {
                    modelsByID[model.id] = model
                }
            }
        }
    }

    func register(_ model: TranscriptionModel) throws {
        modelsByID[model.id] = model
        try persist()
    }

    func update(_ model: TranscriptionModel) throws {
        modelsByID[model.id] = model
        try persist()
    }

    func remove(modelID: String) throws {
        modelsByID.removeValue(forKey: modelID)
        try persist()
    }

    func model(id: String) -> TranscriptionModel? {
        modelsByID[id]
    }

    func allModels() -> [TranscriptionModel] {
        modelsByID.values.sorted {
            if $0.providerID != $1.providerID { return $0.providerID < $1.providerID }
            return $0.storageBytes < $1.storageBytes
        }
    }

    func models(forProvider providerID: String) -> [TranscriptionModel] {
        allModels().filter { $0.providerID == providerID }
    }

    func installedModels() -> [TranscriptionModel] {
        allModels().filter { $0.installStatus == .installed }
    }

    func recommendedModels(for profile: HardwareProfile, language: TranscriptionLanguage? = nil) -> [TranscriptionModel] {
        allModels().filter { model in
            guard profile.recommends(model) else { return false }
            if let language, language != .auto {
                return model.supportedLanguages.contains { $0.code == language.code || $0.code == "auto" }
            }
            return true
        }
    }

    private func persist() throws {
        guard let registryURL else { return }
        let directory = registryURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(allModels())
        try data.write(to: registryURL, options: .atomic)
    }

    /// Reference metadata catalog for upcoming open-source offline providers.
    /// Every entry defaults to `.notInstalled` with `location: nil` until explicitly imported or downloaded.
    static let provisionalCatalog: [TranscriptionModel] = {
        let whisperMIT = ModelLicenseInfo(
            spdxIdentifier: "MIT",
            attributionRequired: true,
            attributionText: "OpenAI Whisper weights and Argmax WhisperKit Core ML conversion (MIT License).",
            redistributionVerified: true,
            licenseURL: URL(string: "https://github.com/argmaxinc/argmax-oss-swift/blob/main/LICENSE")
        )
        let whisperCoreMLURL = URL(string: "https://huggingface.co/argmaxinc/whisperkit-coreml")
        let whisperRequiredFiles = [
            "AudioEncoder.mlmodelc",
            "TextDecoder.mlmodelc",
            "MelSpectrogram.mlmodelc",
            "config.json",
            "tokenizer.json",
            "tokenizer_config.json"
        ]
        let multilingual: [TranscriptionLanguage] = [.auto, .english, .indianEnglish, .hindi, .hinglish]
        let englishBasic: [TranscriptionLanguage] = [.auto, .english, .indianEnglish]

        return [
            TranscriptionModel(
                id: "openai_whisper-tiny",
                displayName: "Whisper Tiny (Core ML)",
                providerID: "whisperkit",
                version: "whisperkit-coreml",
                supportedLanguages: englishBasic,
                storageBytes: 77_000_000,
                recommendedMemoryBytes: 350_000_000,
                location: nil,
                installStatus: .notInstalled,
                license: whisperMIT,
                sourceURL: whisperCoreMLURL,
                integrity: nil,
                hardwareCompatibility: ModelHardwareCompatibility(
                    minimumMemoryGB: 8, recommendedMemoryGB: 8,
                    minimumProfile: .lightweight, requiresAppleSilicon: true, minimumMacOSVersion: "14.2"
                ),
                quantization: "Core ML FP16",
                requiredFiles: whisperRequiredFiles
            ),
            TranscriptionModel(
                id: "openai_whisper-base",
                displayName: "Whisper Base (Core ML)",
                providerID: "whisperkit",
                version: "whisperkit-coreml",
                supportedLanguages: englishBasic,
                storageBytes: 147_000_000,
                recommendedMemoryBytes: 500_000_000,
                location: nil,
                installStatus: .notInstalled,
                license: whisperMIT,
                sourceURL: whisperCoreMLURL,
                integrity: nil,
                hardwareCompatibility: ModelHardwareCompatibility(
                    minimumMemoryGB: 8, recommendedMemoryGB: 8,
                    minimumProfile: .lightweight, requiresAppleSilicon: true, minimumMacOSVersion: "14.2"
                ),
                quantization: "Core ML FP16",
                requiredFiles: whisperRequiredFiles
            ),
            TranscriptionModel(
                id: "openai_whisper-small",
                displayName: "Whisper Small (Core ML)",
                providerID: "whisperkit",
                version: "whisperkit-coreml",
                supportedLanguages: multilingual,
                storageBytes: 487_000_000,
                recommendedMemoryBytes: 1_000_000_000,
                location: nil,
                installStatus: .notInstalled,
                license: whisperMIT,
                sourceURL: whisperCoreMLURL,
                integrity: nil,
                hardwareCompatibility: ModelHardwareCompatibility(
                    minimumMemoryGB: 8, recommendedMemoryGB: 16,
                    minimumProfile: .lightweight, requiresAppleSilicon: true, minimumMacOSVersion: "14.2"
                ),
                quantization: "Core ML FP16 / 216MB compressed variant available",
                requiredFiles: whisperRequiredFiles
            ),
            TranscriptionModel(
                id: "openai_whisper-large-v3-v20240930_turbo_632MB",
                displayName: "Whisper Large V3 Turbo Compressed (632 MB)",
                providerID: "whisperkit",
                version: "v20240930-turbo-632MB",
                supportedLanguages: multilingual,
                storageBytes: 632_000_000,
                recommendedMemoryBytes: 1_500_000_000,
                location: nil,
                installStatus: .notInstalled,
                license: whisperMIT,
                sourceURL: whisperCoreMLURL,
                integrity: nil,
                hardwareCompatibility: ModelHardwareCompatibility(
                    minimumMemoryGB: 8, recommendedMemoryGB: 16,
                    minimumProfile: .balanced, requiresAppleSilicon: true, minimumMacOSVersion: "14.2"
                ),
                quantization: "4-bit compressed with outlier decomposition",
                requiredFiles: whisperRequiredFiles
            ),
            TranscriptionModel(
                id: "openai_whisper-large-v3-v20240930_turbo",
                displayName: "Whisper Large V3 Turbo Standard (Core ML)",
                providerID: "whisperkit",
                version: "v20240930-turbo",
                supportedLanguages: multilingual,
                storageBytes: 1_620_000_000,
                recommendedMemoryBytes: 2_600_000_000,
                location: nil,
                installStatus: .notInstalled,
                license: whisperMIT,
                sourceURL: whisperCoreMLURL,
                integrity: nil,
                hardwareCompatibility: ModelHardwareCompatibility(
                    minimumMemoryGB: 16, recommendedMemoryGB: 24,
                    minimumProfile: .balanced, requiresAppleSilicon: true, minimumMacOSVersion: "14.2"
                ),
                quantization: "Core ML FP16",
                requiredFiles: whisperRequiredFiles
            )
        ]
    }()
}
