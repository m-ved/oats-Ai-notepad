import CryptoKit
import Foundation

/// The first two reference variants. Fingerprints cover compiled Core ML data and the
/// exact tokenizer vocabulary supplied for this milestone. They are checked on load.
enum WhisperReference: CaseIterable {
    case small, turbo

    var id: String {
        self == .small ? "openai_whisper-small" : "openai_whisper-large-v3-v20240930_turbo_632MB"
    }
    var tokenizerName: String { self == .small ? "whisper-small" : "whisper-large-v3-turbo" }
    var vocabularySize: Int { self == .small ? 51865 : 51866 }
    var embeddingSize: Int { self == .small ? 768 : 1280 }

    var modelDigest: String {
        self == .small ? "86999a73d974b87ef2b0840b9682d641f201843324ad55d9a7e98bed3c035494"
                       : "0af199e67b6fde3958c5a8a1c053ff244dc6b7cf29ea5f47da87a6bf1d20ea3d"
    }
    var tokenizerDigests: [String: String] {
        if self == .small {
            return ["tokenizer.json": "27fc476bfe7f17299480be2273fc0608e4d5a99aba2ab5dec5374b4482d1a566",
                    "tokenizer_config.json": "2a4c4281cf9f51ac6ccc406fdc711a087afe6530f671fa7b80953edc498275ce"]
        }
        return ["tokenizer.json": "297b13372ac43916285644fb9687add3cc62ee2a1adb60da3dc25cc94c1871fd",
                "tokenizer_config.json": "844b642c73a91359722f47b35705f7174686df33d252695d8572cf9ac03a6389"]
    }
    var bundles: [String] {
        var names = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
        if self == .turbo { names.append("TextDecoderContextPrefill.mlmodelc") }
        return names
    }
}

enum LocalWhisperModels {
    private static let fm = FileManager.default

    static func discover(in folder: URL) throws -> [TranscriptionModel] {
        guard folder.isFileURL else { throw TranscriptionError.unsafeModelImport("Choose a local folder.") }
        let folders: [URL]
        if fm.fileExists(atPath: folder.appendingPathComponent("config.json").path)
            || WhisperReference.allCases.contains(where: { $0.id == folder.lastPathComponent }) {
            folders = [folder]
        } else {
            folders = WhisperReference.allCases.map { folder.appendingPathComponent($0.id) }
                .filter { fm.fileExists(atPath: $0.path) }
        }
        guard !folders.isEmpty else {
            throw TranscriptionError.modelNotFound("Choose a Whisper Small or compressed Large V3 Turbo folder, or their parent folder.")
        }
        return try folders.map { url in
            let assets = try resolve(url)
            guard var model = ModelRegistry.provisionalCatalog.first(where: { $0.id == assets.reference.id }) else {
                throw TranscriptionError.modelNotFound(assets.reference.id)
            }
            var bytes: UInt64 = 0
            guard let files = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else {
                throw CocoaError(.fileReadUnknown)
            }
            for case let file as URL in files {
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values.isRegularFile == true { bytes += UInt64(values.fileSize ?? 0) }
            }
            if assets.tokenizer != url {
                for name in assets.reference.tokenizerDigests.keys {
                    bytes += UInt64(try assets.tokenizer.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                }
            }
            model.storageBytes = bytes
            model.location = url
            model.installStatus = .installed
            return model
        }
    }

    struct Assets {
        let reference: WhisperReference
        let folder: URL
        let tokenizer: URL
    }

    static func resolve(_ folder: URL) throws -> Assets {
        let name = folder.lastPathComponent
        func invalid(_ reason: String) -> TranscriptionError {
            .modelCorrupted(modelID: name, reason: reason)
        }
        let configURL = folder.appendingPathComponent("config.json")
        guard try isRegular(configURL), (try configURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < 1024 * 1024,
              let config = try JSONSerialization.jsonObject(with: Data(contentsOf: configURL)) as? [String: Any],
              config["model_type"] as? String == "whisper",
              let reference = WhisperReference.allCases.first(where: {
                  config["vocab_size"] as? Int == $0.vocabularySize && config["d_model"] as? Int == $0.embeddingSize
              }) else { throw invalid("Unsupported or missing Whisper config.json.") }
        for bundle in reference.bundles {
            let base = folder.appendingPathComponent(bundle)
            for name in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
                guard try isRegular(base.appendingPathComponent(name)) else { throw invalid("Missing \(bundle)/\(name).") }
            }
        }
        let colocated = ["tokenizer_config.json", "tokenizer.json"].contains {
            fm.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        let tokenizer = colocated ? folder : folder.deletingLastPathComponent()
            .appendingPathComponent("tokenizers").appendingPathComponent(reference.tokenizerName)
        for name in reference.tokenizerDigests.keys {
            guard try isRegular(tokenizer.appendingPathComponent(name)) else {
                throw invalid("Missing \(name). Place both tokenizer files beside the model or under tokenizers/\(reference.tokenizerName).")
            }
        }
        return Assets(reference: reference, folder: folder, tokenizer: tokenizer)
    }

    private static func isRegular(_ url: URL) throws -> Bool {
        guard fm.fileExists(atPath: url.path) else { return false }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        return info.isRegularFile == true && info.isSymbolicLink != true && (info.fileSize ?? 0) > 0
    }

    static func verify(_ assets: Assets) throws {
        let ref = assets.reference
        func invalid(_ item: String) -> TranscriptionError {
            .modelIntegrityFailed(modelID: ref.id, reason: "\(item) differs from the supported reference assets.")
        }
        var paths: [String] = []
        for bundle in ref.bundles {
            let root = assets.folder.appendingPathComponent(bundle)
            guard (try root.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
                  let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey]) else {
                throw invalid(bundle)
            }
            for case let file as URL in enumerator {
                let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                guard values.isSymbolicLink != true else { throw invalid(file.lastPathComponent) }
                if values.isRegularFile == true && file.lastPathComponent != ".DS_Store" {
                    // Foundation may enumerate /var as /private/var. The manifest
                    // identifies a file by its location inside the compiled bundle.
                    let relative = file.pathComponents.suffix(enumerator.level).joined(separator: "/")
                    paths.append(bundle + "/" + relative)
                }
            }
        }
        var manifest = SHA256()
        for path in paths.sorted() {
            let hash = try digest(assets.folder.appendingPathComponent(path))
            manifest.update(data: Data("\(path)\n\(hash)\n".utf8))
        }
        guard hex(manifest.finalize()) == ref.modelDigest else { throw invalid("Core ML bundle contents") }
        for (name, expected) in ref.tokenizerDigests {
            guard try digest(assets.tokenizer.appendingPathComponent(name)) == expected else { throw invalid(name) }
        }
    }

    private static func digest(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hex(hash.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
