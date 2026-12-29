import Foundation
import XCTest
@testable import MeetingEngine

final class WhisperKitProviderTests: XCTestCase {
    func testStandaloneBlankAudioMarkerDoesNotBecomeSpeech() {
        XCTAssertNil(WhisperKitProvider.speechText(" \n[BLANK_AUDIO] "))
        XCTAssertNil(WhisperKitProvider.speechText("  "))
        XCTAssertEqual(WhisperKitProvider.speechText(" Blank audio. "), "Blank audio.")
        XCTAssertEqual(WhisperKitProvider.speechText("It reads [BLANK_AUDIO]."), "It reads [BLANK_AUDIO].")
    }

    func testRepetitionLoopsAreKeptOnce() {
        func fixed(_ text: String) -> String { WhisperKitProvider.withoutLoops(text) }
        XCTAssertEqual(fixed("दन, " + String(repeating: "जाएगा, ", count: 23)), "दन, जाएगा,")
        XCTAssertEqual(fixed("I have to write down the line" + String(repeating: " of the line", count: 40) + " of the"), "I have to write down the line of")
        XCTAssertEqual(fixed(String(repeating: "Thank you. ", count: 8) + "We start now."), "Thank you. We start now.")
        // People repeat themselves too.
        for text in ["No, no, no, no, no.", "It is very, very, very good", "we should not not release this", "5 5 5 5 5 5 5 5", "", "okay",
                     "We should NOT release this on Friday, and we should not release it on Monday either."] {
            XCTAssertEqual(fixed(text), text)
        }
        XCTAssertEqual(WhisperKitProvider.speechText(" go go go go go go go now "), "go now")
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    private func write(_ name: String, data: Data = Data([1])) throws {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func skeleton(includeTokenizer: Bool = true) throws -> URL {
        let ref = WhisperReference.small
        let folder = root.appendingPathComponent(ref.id)
        try write(ref.id + "/config.json", data: Data(#"{"d_model":768,"model_type":"whisper","vocab_size":51865}"#.utf8))
        for bundle in ref.bundles {
            for file in ["coremldata.bin", "weights/weight.bin", "model.mil"] {
                try write(ref.id + "/" + bundle + "/" + file)
            }
        }
        if includeTokenizer {
            for name in ref.tokenizerDigests.keys { try write("tokenizers/whisper-small/" + name) }
        }
        return folder
    }

    func testDiscoveryFromParentAndIndividualSelection() throws {
        let folder = try skeleton()
        let fromParent = try LocalWhisperModels.discover(in: root)
        let fromModel = try LocalWhisperModels.discover(in: folder)
        XCTAssertEqual(fromParent.map(\.id), [WhisperReference.small.id])
        XCTAssertEqual(fromModel.map(\.id), fromParent.map(\.id))
        XCTAssertEqual(fromModel.first?.location?.standardizedFileURL.path, fromParent.first?.location?.standardizedFileURL.path)
        XCTAssertEqual(try LocalWhisperModels.resolve(folder).tokenizer.lastPathComponent, "whisper-small")
        for name in WhisperReference.small.tokenizerDigests.keys {
            try write(WhisperReference.small.id + "/" + name)
        }
        XCTAssertEqual(try LocalWhisperModels.resolve(folder).tokenizer, folder)
    }

    func testMissingTokenizerAndMissingModelReportLocalError() throws {
        XCTAssertThrowsError(try LocalWhisperModels.discover(in: root))
        let folder = try skeleton(includeTokenizer: false)
        XCTAssertThrowsError(try LocalWhisperModels.resolve(folder)) {
            XCTAssertTrue($0.localizedDescription.contains("tokenizer"))
        }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin"))
        XCTAssertThrowsError(try LocalWhisperModels.resolve(folder)) {
            XCTAssertTrue($0.localizedDescription.contains("AudioEncoder"))
        }
    }

    func testInvalidConfigurationAndUntrustedCoreMLFailBeforeInference() async throws {
        let folder = try skeleton()
        let provider = WhisperKitProvider()
        let models = try LocalWhisperModels.discover(in: folder)
        do {
            try await provider.loadModel(try XCTUnwrap(models.first), offlineOnly: true)
            XCTFail("Placeholder model data must fail integrity validation")
        } catch TranscriptionError.modelIntegrityFailed { }
        let loaded = await provider.loadedModelID
        XCTAssertNil(loaded)
        try write(WhisperReference.small.id + "/config.json", data: Data("{}".utf8))
        XCTAssertThrowsError(try LocalWhisperModels.discover(in: folder))
    }

    func testCancellationAndRegistrationDoNotInitializeModels() async throws {
        let folder = try skeleton()
        let model = try XCTUnwrap(LocalWhisperModels.discover(in: folder).first)
        let provider = WhisperKitProvider()
        let manager = TranscriptionManager()
        await manager.register(provider: provider)
        let capabilities = await manager.capabilities(for: provider.id)
        XCTAssertEqual(capabilities?.streamingMode, .chunkedWindowed)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await provider.loadModel(model, offlineOnly: true)
        }
        do { try await task.value; XCTFail("Cancelled load must terminate") } catch is CancellationError {}
        await provider.unloadModel()
        let loaded = await provider.loadedModelID
        XCTAssertNil(loaded)
    }
}
