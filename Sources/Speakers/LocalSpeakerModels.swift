import CryptoKit
import Foundation

/// The SpeakerKit Core ML files this version supports, pinned by content. Nothing here
/// downloads. See Documentation/SPEAKERKIT_MODEL_SETUP.md for the source and licenses.
enum LocalSpeakerModels {
    static let repository = "argmaxinc/speakerkit-coreml"
    static let revision = "556fc52a13327837688f02289457cded017802e9"

    enum Digest: Sendable {
        case sha256(String)
        /// The repository publishes only a Git object ID for its small text files.
        case gitBlob(String)
    }
    struct File: Sendable {
        let path: String
        let bytes: Int
        let digest: Digest
        init(_ path: String, _ bytes: Int, _ digest: Digest) {
            self.path = path
            self.bytes = bytes
            self.digest = digest
        }
    }

    /// SpeakerKit picks the segmenter variant from the OS version. Verify the one it will load.
    static var segmenterVariant: String {
        if #available(macOS 15, *) { return "W8A16" }
        return "W32A32"
    }
    static var modelID: String { "speakerkit-coreml@\(revision.prefix(8))/\(segmenterVariant)" }

    static func files(segmenter: String = segmenterVariant) -> [File] {
        catalog.filter { !$0.path.hasPrefix("speaker_segmenter/") || $0.path.contains("/\(segmenter)/") }
    }

    static func verify(_ folder: URL, files: [File] = files()) throws {
        let fm = FileManager.default
        let missing = files.filter { !fm.fileExists(atPath: folder.appendingPathComponent($0.path).path) }
        guard missing.isEmpty else { throw SpeakerDiarizationError.modelMissing(missing.map(\.path)) }
        for file in files {
            try Task.checkCancellation()
            let url = folder.appendingPathComponent(file.path)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, values.fileSize == file.bytes else {
                throw SpeakerDiarizationError.modelDamaged(file.path)
            }
            let data = try Data(contentsOf: url)
            let matches: Bool
            switch file.digest {
            case .sha256(let expected): matches = hex(SHA256.hash(data: data)) == expected
            case .gitBlob(let expected):
                var hash = Insecure.SHA1()
                hash.update(data: Data("blob \(data.count)\0".utf8))
                hash.update(data: data)
                matches = hex(hash.finalize()) == expected
            }
            guard matches else { throw SpeakerDiarizationError.modelDamaged(file.path) }
        }
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let catalog: [File] = [
        .init("speaker_clusterer/pyannote-v4/W32A32/PldaProjector.mlmodelc/analytics/coremldata.bin", 243, .sha256("3e13c8f4df77ea27cbbcdd6d083c63f5e7b3f32566cc5bf223fab92d40b81b8b")),
        .init("speaker_clusterer/pyannote-v4/W32A32/PldaProjector.mlmodelc/coremldata.bin", 327, .sha256("6f6820ccf221d4cc7c107101d0ae4d716eb224e4fdffaf8f7ca36af70ae64c40")),
        .init("speaker_clusterer/pyannote-v4/W32A32/PldaProjector.mlmodelc/metadata.json", 1766, .gitBlob("7f62e72b27bd0709860ef2dcbaeb18750348ec36")),
        .init("speaker_clusterer/pyannote-v4/W32A32/PldaProjector.mlmodelc/model.mil", 8128, .gitBlob("860a885a2b6a461570d8580c4ef8bb32f74be725")),
        .init("speaker_clusterer/pyannote-v4/W32A32/PldaProjector.mlmodelc/weights/weight.bin", 199040, .sha256("a1dbbb651a0a67fcfe5334672f459df090fa960917a6ee3a5423245a7ab92ced")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedder.mlmodelc/analytics/coremldata.bin", 243, .sha256("ba8405dfc9b9348ade705e052888b4bdc7fb8d079ef3ff71108a5f692d0209f2")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedder.mlmodelc/coremldata.bin", 370, .sha256("1597d6c037ac52436b5c2e1abc47e6c68483c19eeac75267dfb8795a78ec07c5")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedder.mlmodelc/metadata.json", 2367, .gitBlob("9cba75642fae5eb180fb875a4c33ed994d1b8562")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedder.mlmodelc/model.mil", 451487, .gitBlob("10e869fd4cb6b96bdf378ad7b9a0d965182d152e")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedder.mlmodelc/weights/weight.bin", 6661888, .sha256("a02861969f47cf3a67e3b0d276e54b3c8bc3a6e43d40d77d1cccbd57da0e5795")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedderPreprocessor.mlmodelc/analytics/coremldata.bin", 243, .sha256("ce9bef9fb3125a5401300b5c5998c5d8f211094692cae780645d3e2757410f2c")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedderPreprocessor.mlmodelc/coremldata.bin", 330, .sha256("b4ebd0b9ce5a84768672663aff426eb19f9648d4b9f74286f0e19fc753ad76ba")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedderPreprocessor.mlmodelc/metadata.json", 1979, .gitBlob("c02bf57b58519e991a1763545a5790d0066187b8")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedderPreprocessor.mlmodelc/model.mil", 14224, .gitBlob("37391f6a0a980f0fb0da50b729dd76ae9cfd3d07")),
        .init("speaker_embedder/pyannote-v3/W8A16/SpeakerEmbedderPreprocessor.mlmodelc/weights/weight.bin", 2181696, .sha256("5f2c284bd22f1f7ab76901c1c6e57f82d4ebbf057fa0b924aad057f124f77a89")),
        .init("speaker_segmenter/pyannote-v3/W32A32/SpeakerSegmenter.mlmodelc/analytics/coremldata.bin", 243, .sha256("42e2434809899abce6a3947f4f3b1365af7c8d3762e4c4bfc0df886f1dca8347")),
        .init("speaker_segmenter/pyannote-v3/W32A32/SpeakerSegmenter.mlmodelc/coremldata.bin", 497, .sha256("ed53832ecc7af1c0eb6bc1bc8a475c369d6103ea08f21a40302a57f06966c6c8")),
        .init("speaker_segmenter/pyannote-v3/W32A32/SpeakerSegmenter.mlmodelc/metadata.json", 3674, .gitBlob("66914365a7ef4cec907ef82e829ac2b20ad33163")),
        .init("speaker_segmenter/pyannote-v3/W32A32/SpeakerSegmenter.mlmodelc/model.mil", 178974, .gitBlob("a107a322375eeabf72a1f71ba6c7a383bb1cc366")),
        .init("speaker_segmenter/pyannote-v3/W32A32/SpeakerSegmenter.mlmodelc/weights/weight.bin", 5760346, .sha256("1584619d1180ef89807b66c2c96605720365c02d4fbdcc9be02bbad91d188128")),
        .init("speaker_segmenter/pyannote-v3/W8A16/SpeakerSegmenter.mlmodelc/analytics/coremldata.bin", 243, .sha256("40637aa0cb2a073bc303c7ca9ee79da35fa81d2cad1ead180e93b134005b95de")),
        .init("speaker_segmenter/pyannote-v3/W8A16/SpeakerSegmenter.mlmodelc/coremldata.bin", 497, .sha256("6c356ed983b2a3332ce51299ca0f9747a35cb6c2a67b0ac24c69dbef3f989634")),
        .init("speaker_segmenter/pyannote-v3/W8A16/SpeakerSegmenter.mlmodelc/metadata.json", 3757, .gitBlob("8c71ca244a2d67d993ac9c2a6aa2dafd97a9522c")),
        .init("speaker_segmenter/pyannote-v3/W8A16/SpeakerSegmenter.mlmodelc/model.mil", 193092, .gitBlob("158ce216548ccddd75173c13609948457715cc92")),
        .init("speaker_segmenter/pyannote-v3/W8A16/SpeakerSegmenter.mlmodelc/weights/weight.bin", 1520986, .sha256("75ff1725ef4e58dacf9176466ec274a8a13a6132c296d6b571fb78ddad5455c4"))
    ]
}
