import AVFoundation
import CryptoKit
import XCTest
@testable import MeetingEngine

private struct StubDiarizer: SpeakerDiarizationProvider {
    let id = "stub"
    let modelID = "stub-1"
    let result: @Sendable ([Float]) throws -> [SpeakerTurn]
    func load(from folder: URL) async throws {}
    func diarize(_ samples: [Float], speakers: Int?, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn] { try result(samples) }
    func unload() async {}
}

/// Waits until cancelled, as a long inference would.
private struct WaitingDiarizer: SpeakerDiarizationProvider {
    let id = "waiting"
    let modelID = "waiting-1"
    let unloaded: @Sendable () -> Void
    func load(from folder: URL) async throws {}
    func diarize(_ samples: [Float], speakers: Int?, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn] {
        progress(0.4)
        try await Task.sleep(for: .seconds(60))
        return []
    }
    func unload() async { unloaded() }
}

@MainActor
final class SpeakerTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let a = SpeakerKey.numbered(1), b = SpeakerKey.numbered(2), c = SpeakerKey.numbered(3)
    override func tearDown() { try? FileManager.default.removeItem(at: root); super.tearDown() }

    private func line(_ start: Double, _ end: Double, _ stream: TranscriptionSourceStream = .application, host: UInt64? = nil) -> TranscriptionSegment {
        TranscriptionSegment(meetingID: UUID(), sourceStream: stream, startTime: start, endTime: end, sourceHostTime: host,
                             text: "line at \(start)", isFinal: true, providerID: "fixture", modelID: "fixture")
    }
    private func automatic(_ turns: [(SpeakerKey, Double, Double)]) -> AutomaticSpeakers {
        AutomaticSpeakers(providerID: "stub", modelID: "stub-1", created: Date(timeIntervalSince1970: 0),
                          turns: turns.map { SpeakerTurn(speaker: $0.0, start: $0.1, end: $0.2) })
    }

    func testAlignmentReportsSingleMultipleAndUnknownVoices() {
        let lines = [line(0, 4), line(4, 8), line(8, 12), line(20, 24), line(0, 4, .microphone)]
        let turns = automatic([(a, 0, 5.5), (b, 5.5, 11.9), (a, 9, 9.3), (b, 20, 20.1)]).turns
        let result = SpeakerAlignment.assign(lines.reversed(), turns: turns)
        XCTAssertEqual(result[lines[0].id], .speaker(a))
        XCTAssertEqual(result[lines[1].id], .multiple([b, a]))
        XCTAssertEqual(result[lines[2].id], .speaker(b), "A brief interjection must not relabel the line")
        XCTAssertEqual(result[lines[3].id], .unknown)
        XCTAssertNil(result[lines[4].id], "The microphone channel is never clustered")
    }

    func testAlignmentSeesLongTurnsBehindShortOnes() {
        let lines = [line(10, 12), line(50, 52)]
        let result = SpeakerAlignment.assign(lines, turns: automatic([(a, 0, 60), (b, 1, 2), (b, 3, 4)]).turns)
        XCTAssertEqual(result[lines[0].id], .speaker(a))
        XCTAssertEqual(result[lines[1].id], .speaker(a))
    }

    private func said(_ start: Double, _ end: Double, _ text: String, _ stream: TranscriptionSourceStream = .microphone) -> TranscriptionSegment {
        TranscriptionSegment(meetingID: UUID(), sourceStream: stream, startTime: start, endTime: end, text: text,
                             isFinal: true, providerID: "fixture", modelID: "fixture")
    }

    func testSpeakerLeakageIsHiddenButOwnSpeechIsKept() {
        let played = [
            said(0, 6, "The backup job stops when the disk is nearly full and nobody gets", .application),
            said(6, 12, "a warning. We should fix that before inviting more testers.", .application),
            said(12, 18, "Then update the setup guide because three people asked me about it.", .application),
            said(18, 24, "Search also feels slow after a thousand notes. Right.", .application)]
        let copies = [said(0.1, 7.4, "The backup job stops when the disk is nearly full and nobody gets a warning."),
                      said(7.6, 12, "We should fix that before inviting more testers"), said(12.1, 18, "then update the setup guide because three people asked me about it")]
        // Part of a sentence, or other word breaks. Shown and marked.
        let unsure = [said(0.1, 4.2, "The backup job stops when the disk is nearly full."), said(4.3, 7.4, "And nobody gets a warning."),
                      said(12.1, 18, "Then update the set up guide because three people asked me about it.")]
        // Misheard, very short, mixed with the owner's words, or said later. All stay visible.
        let own = [said(0.1, 4.2, "The backup job stops when the disc is nearly full"), said(23, 24.2, "Right."), said(9, 11, "I can write that change today."), said(18.2, 23, "Search also feels slow, yes I saw that on my laptop too"),
                   said(13, 14, "Okay"), said(40, 44, "The backup job stops when the disk is nearly full")]
        XCTAssertEqual(TranscriptEcho.repeatedLines(played + copies + own), Set(copies.map(\.id)))
        for line in unsure {
            XCTAssertEqual(TranscriptEcho.find(played + copies + [line]), .init(copies: Set(copies.map(\.id)), possible: [line.id]), line.text)
        }
        // Without a pattern of leakage, short agreement is never hidden.
        XCTAssertTrue(TranscriptEcho.repeatedLines([played[3], said(23, 24, "Right."), said(18, 19, "Search feels slow")]).isEmpty)
        XCTAssertTrue(TranscriptEcho.repeatedLines(copies).isEmpty)

        let lines = played + copies + own
        let roster = SpeakerRoster(segments: lines, speakers: nil)
        XCTAssertEqual(roster.entries.first?.lines, own.count)
        let labeled = SpeakerRoster(segments: lines, speakers: MeetingSpeakers(corrections: [.assign(segments: [copies[0].id], speaker: .microphone)]))
        XCTAssertFalse(labeled.echoes.contains(copies[0].id), "A line labeled by hand is always shown")
        var note = LocalNote(title: "Sync")
        func export(_ repeated: Bool = false) -> String {
            MeetingExport.document(note, segments: lines, markdown: false, timestamps: false, repeated: repeated)
        }
        XCTAssertFalse(export().contains("setup guide because three people asked me about it\n"))
        XCTAssertTrue(export().contains("[3 microphone lines that repeat the application audio are not included.]"), "An export never omits lines silently")
        for line in lines { XCTAssertTrue(export(true).contains(line.text)) }
        XCTAssertFalse(export(true).contains("not included"))
        note.showsRepeatedLines = true
        XCTAssertEqual(export(), export(true))
        XCTAssertTrue(SpeakerRoster(segments: lines, speakers: nil, findsRepeats: false).echoes.isEmpty, "Turned off in Preferences")
    }

    func testLeakageInAnotherScript() {
        let texts = ["अगली मीटिंग में हम नई योजना देखेंगे।", "मुझे लगता है कि पहले समस्या ठीक करनी चाहिए।", "ठीक है मैं कल तक जवाब भेज दूँगी।"]
        let played = texts.enumerated().map { said(Double($0.offset) * 6, Double($0.offset) * 6 + 5, $0.element, .application) }
        let copies = texts.enumerated().map { said(Double($0.offset) * 6 + 0.15, Double($0.offset) * 6 + 5, $0.element) }
        XCTAssertEqual(TranscriptEcho.repeatedLines(played + copies).count, 3)
        // Without punctuation nobody can tell where the application's sentence began, so nothing is hidden.
        let unmarked = played.map { said($0.startTime, $0.endTime, String($0.text.dropLast()), .application) }
        let found = TranscriptEcho.find(unmarked + copies)
        XCTAssertTrue(found.copies.isEmpty)
        XCTAssertEqual(found.possible.count, 3)
    }

    /// Meetings in which the microphone has already repeated the application three times.
    func testWrittenEchoCases() throws {
        struct Cases: Decodable {
            struct Case: Decodable {
                let kind: String, language: String, app: String, mic: String, hide: Bool
                var possible: Bool?, offset: Double?, length: Double?
            }
            let cases: [Case]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "EchoCases", withExtension: "json"))
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).cases
        XCTAssertEqual(Set(cases.map(\.language)), ["en", "hi", "hinglish"])
        XCTAssertGreaterThan(cases.filter { !$0.hide }.count, 90)
        let texts = ["The backup job stops when the disk is nearly full.", "Please send the summary to the whole team tonight.",
                     "Search was slow because the list was drawn three times."]
        let pattern = texts.enumerated().flatMap { i, text in
            [said(Double(i) * 6, Double(i) * 6 + 4, text, .application), said(Double(i) * 6 + 0.1, Double(i) * 6 + 4.1, text)]
        }
        for item in cases {
            let size = max(0.5, 0.32 * Double(item.app.split(separator: " ").count))
            let start = 30 + (item.offset ?? 0.1)
            let line = said(start, start + (item.length ?? size * Double(item.mic.count) / Double(item.app.count)), item.mic)
            let lines = pattern + [said(30, 30 + size, item.app, .application), line]
            let found = TranscriptEcho.find(lines), hidden = found.copies
            XCTAssertEqual(found.possible.contains(line.id), item.possible ?? false, "Mark, \(item.kind): \(item.app) | \(item.mic)")
            XCTAssertEqual(hidden.contains(line.id), item.hide, "\(item.kind): \(item.app) | \(item.mic)")
            XCTAssertEqual(hidden.subtracting([line.id]).count, 3, "The copies before it stay hidden")
        }
    }

    func testEchoWordsKeepWhatChangesAValue() {
        func words(_ text: String) -> [String] { var w = TranscriptEcho.Words(); w.append(text); return w.texts }
        XCTAssertEqual(words("We’re paying $50,000 (not 1.5%) at 10:30."), ["we're", "paying", "$50,000", "not", "1.5%", "at", "10:30"])
        XCTAssertEqual(words("It fell -3, then +4. 'Fine,' they said"), ["it", "fell", "-3", "then", "+4", "fine", "they", "said"])
        XCTAssertEqual(words("€5 और ₹५० मैं हूँ।"), ["€5", "और", "₹५०", "मैं", "हूं"])
        XCTAssertEqual(words("a well-known 3-4 split"), ["a", "well", "known", "3", "4", "split"])
        XCTAssertEqual(words(" … "), [])
        func ends(_ text: String) -> [String] {
            var w = TranscriptEcho.Words()
            w.append(text)
            return zip(w.texts, w.words).filter { $0.1.ends }.map(\.0)
        }
        XCTAssertEqual(ends("Do not... wait, stop. It is 1.5 now! Why? ठीक है। Yes"), ["stop", "now", "why", "है"])
    }

    /// Two failures an independent review reproduced after the first repair.
    func testPartsOfSentencesAndOtherWordBreaksAreShownAndMarked() {
        let texts = ["The backup job stops when the disk is nearly full.", "Please send the summary to the whole team tonight.",
                     "Search was slow because the list was drawn three times."]
        let pairs = texts.enumerated().flatMap { i, text in
            [said(Double(i) * 6, Double(i) * 6 + 4, text, .application), said(Double(i) * 6, Double(i) * 6 + 4, text)]
        }
        for (app, mic) in [("Do not approve the final release", "Approve the final release"),
                           ("The missing records are now here", "The missing records are nowhere")] {
            for (app, mic) in [(app, mic), (app + ".", mic + ".")] {
                let line = said(30.2, 32, mic)
                let found = TranscriptEcho.find(pairs + [said(30, 32, app, .application), line])
                XCTAssertFalse(found.copies.contains(line.id), mic)
                XCTAssertTrue(found.possible.contains(line.id), mic)
                XCTAssertEqual(found.copies.count, 3)
                let roster = SpeakerRoster(segments: pairs + [said(30, 32, app, .application), line], speakers: nil)
                XCTAssertEqual(roster.possibleEchoes, [line.id])
                let export = MeetingExport.lines(pairs + [said(30, 32, app, .application), line], timestamps: false)
                XCTAssertTrue(export.contains(mic), "It is always exported")
            }
        }
    }

    /// The application's sentence and the owner's can each be split over two lines.
    func testSentencesThatRunOverLines() {
        let texts = ["The backup job stops when the disk is nearly full.", "Please send the summary to the whole team tonight.",
                     "Search was slow because the list was drawn three times."]
        let pairs = texts.enumerated().flatMap { i, text in
            [said(Double(i) * 6, Double(i) * 6 + 4, text, .application), said(Double(i) * 6, Double(i) * 6 + 4, text)]
        }
        let line = said(31, 33, "Approve the final release.")
        func hides(_ others: [TranscriptionSegment]) -> Bool { TranscriptEcho.find(pairs + others + [line]).copies.contains(line.id) }
        let whole = said(31, 33, "Approve the final release.", .application)
        XCTAssertTrue(hides([whole]))
        XCTAssertFalse(hides([said(30, 31, "Do not", .application), whole]), "The application's sentence began in the line before")
        XCTAssertFalse(hides([said(31, 33, "Approve the final release", .application), said(33, 34, "in no case.", .application)]))
        XCTAssertFalse(hides([whole, said(30, 31, "I would not")]), "The owner's sentence began in the line before")
        XCTAssertTrue(hides([whole, said(30, 31, "Yes, okay.")]), "A finished remark does not change the next sentence")
        XCTAssertTrue(hides([whole, said(33.5, 35, "No, not this week.")]), "The answer itself stays")
    }

    func testChangingAnySingleWordKeepsTheLine() {
        let text = "we should release the new version to every customer on friday."
        let words = text.split(separator: " ").map(String.init)
        let pattern = (0..<3).flatMap { i in
            [said(Double(i) * 6, Double(i) * 6 + 4, text, .application), said(Double(i) * 6 + 0.1, Double(i) * 6 + 4.1, text)]
        }
        let played = said(30, 34, text, .application)
        func hides(_ changed: [String]) -> Bool {
            let line = said(30.1, 34.1, changed.joined(separator: " "))
            return TranscriptEcho.repeatedLines(pattern + [played, line]).contains(line.id)
        }
        XCTAssertTrue(hides(words))
        for i in words.indices {
            var changed = words
            changed[i] = "zebra"
            XCTAssertFalse(hides(changed), "Replaced \(words[i])")
            changed = words
            changed.insert("not", at: i)
            XCTAssertFalse(hides(changed), "Added a word before \(words[i])")
            changed = words
            changed.remove(at: i)
            XCTAssertFalse(hides(changed), "Left out \(words[i])")
        }
    }

    func testCorrectionsReplayInOrderAndKeepSourceChannels() {
        let lines = [line(0, 2, .microphone), line(2, 4), line(4, 6), line(6, 8)]
        var speakers = MeetingSpeakers(automatic: automatic([(a, 2, 4), (b, 4, 6), (c, 6, 8)]))
        func labels() -> [String] {
            let roster = SpeakerRoster(segments: lines, speakers: speakers)
            return lines.map(roster.label)
        }
        XCTAssertEqual(labels(), ["You", "Speaker 1", "Speaker 2", "Speaker 3"])
        speakers.corrections.append(.rename(speaker: b, name: " Priya "))
        speakers.corrections.append(.merge(speaker: b, into: a))
        XCTAssertEqual(labels(), ["You", "Priya", "Priya", "Speaker 3"], "A merge keeps the only given name")
        speakers.corrections.append(.merge(speaker: a, into: c))
        XCTAssertEqual(labels(), ["You", "Priya", "Priya", "Priya"], "Merges chain")
        speakers.corrections.append(.assign(segments: [lines[1].id], speaker: nil))
        speakers.corrections.append(.assign(segments: [lines[0].id], speaker: speakers.nextSpeaker))
        XCTAssertEqual(labels(), ["Speaker 4", "Unknown speaker", "Priya", "Priya"], "Merged numbers are not reused")
        XCTAssertEqual(lines.map(\.sourceStream), [.microphone, .application, .application, .application])
        speakers.corrections.removeLast(5)
        XCTAssertEqual(labels(), ["You", "Speaker 1", "Speaker 2", "Speaker 3"], "Undoing everything restores the automatic result")
    }

    func testRerunKeepsNamesWithTheSameVoice() {
        let lines = [line(0, 10), line(10, 20), line(20, 30)]
        var speakers = MeetingSpeakers(automatic: automatic([(a, 0, 10), (b, 10, 20)]))
        speakers.corrections = [.rename(speaker: a, name: "Priya"), .rename(speaker: b, name: "Daniel")]
        speakers.replaceAutomatic(with: automatic([(b, 0, 9.5), (a, 10, 20), (c, 20, 30)]))
        let roster = SpeakerRoster(segments: lines, speakers: speakers)
        XCTAssertEqual(lines.map(roster.label), ["Priya", "Daniel", "Speaker 3"])
        // A voice that only grazes the old one must not inherit its name.
        speakers.replaceAutomatic(with: automatic([(a, 9, 30)]))
        XCTAssertFalse(SpeakerRoster(segments: [line(22, 28)], speakers: speakers).entries.contains { $0.name == "Priya" })
    }

    func testCorrectionsAndUndoSurviveReopeningAndCrash() throws {
        let library = NoteLibrary(folder: root)
        var note = LocalNote(title: "Sync", isMeeting: true)
        note.transcript = [line(0, 2, .microphone), line(2, 4), line(4, 6)]
        note.speakers = MeetingSpeakers(automatic: automatic([(a, 2, 4), (b, 4, 6)]))
        note.schemaVersion = note.requiredSchema
        try library.save(note)

        var store: MeetingLibraryStore? = MeetingLibraryStore(library: library)
        store?.correctSpeakers(note.id, .rename(speaker: a, name: "प्रिया"))
        store?.correctSpeakers(note.id, .merge(speaker: b, into: a))
        let draft = try String(contentsOf: library.journal(note.id).appending(path: "draft.json"), encoding: .utf8)
        XCTAssertFalse(draft.contains("stub-1"), "Unchanged automatic turns are not rewritten on every edit")
        store = nil // process loss before the canonical save

        let recovered = MeetingLibraryStore(library: library)
        recovered.recover(note.id)
        let reopened = MeetingLibraryStore(library: library)
        let restored = try XCTUnwrap(reopened.note(note.id))
        XCTAssertEqual(restored.speakers?.automatic, note.speakers?.automatic)
        XCTAssertEqual(restored.transcript, note.transcript)
        XCTAssertTrue(restored.matches("प्रिया"))
        XCTAssertTrue(MeetingExport.document(restored, segments: restored.transcript ?? [], markdown: true, timestamps: false)
            .hasSuffix("You: line at 0.0\n\nप्रिया: line at 2.0\n\nप्रिया: line at 4.0\n"))

        reopened.undoSpeakerCorrection(note.id)
        reopened.undoSpeakerCorrection(note.id)
        reopened.undoSpeakerCorrection(note.id)
        XCTAssertTrue(reopened.flush())
        XCTAssertEqual(try library.load().first?.speakers, note.speakers)
    }

    func testSchemaRisesOnlyWithSpeakerDataAndNeedsRetainedTranscript() throws {
        let library = NoteLibrary(folder: root)
        let store = MeetingLibraryStore(library: library)
        let id = store.create(meeting: true)
        store.correctSpeakers(id, .rename(speaker: a, name: "Priya"))
        XCTAssertNil(store.note(id)?.speakers)
        let segment = line(0, 1)
        store.edit(id) { $0.transcript = [segment] }
        XCTAssertEqual(store.note(id)?.schemaVersion, 2)
        store.correctSpeakers(id, .assign(segments: [segment.id], speaker: a))
        XCTAssertEqual(store.note(id)?.schemaVersion, 3)
        store.undoSpeakerCorrection(id)
        XCTAssertNil(store.note(id)?.speakers)
        XCTAssertEqual(store.note(id)?.schemaVersion, 2)
        XCTAssertTrue(store.flush())
        XCTAssertFalse(try String(contentsOf: library.file(id), encoding: .utf8).contains("speakers"))
    }

    func testKeptRecordingIsLinkedToItsMeetingOnly() throws {
        let store = MeetingLibraryStore(library: NoteLibrary(folder: root))
        let session = SessionController(monitor: false)
        session.directory = root.appending(path: UUID().uuidString) // left over from an earlier recording
        store.connect(session)
        let id = store.create(meeting: true)
        XCTAssertNil(store.note(id)?.recording)
        session.onCaptureBegin?()
        session.directory = nil
        let recording = UUID()
        session.directory = root.appending(path: recording.uuidString)
        XCTAssertEqual(store.note(id)?.recording, recording)
        session.onCaptureClosed?()
        XCTAssertEqual(try NoteLibrary(folder: root).load().first?.recording, recording)
        session.directory = root.appending(path: UUID().uuidString)
        XCTAssertEqual(store.note(id)?.recording, recording)
    }

    /// The production pipeline writes the recording, including a pause the WAV leaves out.
    private func makeRecording(origin: Double) throws -> URL {
        let pipeline = try AudioPipeline(save: true, input: "Synthetic", application: "Fixture", root: root)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        buffer.frameLength = 480
        for i in 0..<480 { buffer.floatChannelData![0][i] = 0.25 }
        var sequence: UInt64 = 0
        for (index, start) in [origin, origin + 7].enumerated() {
            for packet in 0..<400 {
                sequence += 1
                let host = AVAudioTime.hostTime(forSeconds: start + Double(packet) / 100)
                for microphone in [true, false] {
                    try pipeline.consume(microphone: microphone, buffer: buffer, host: host, sampleTime: nil, sequence: sequence)
                }
            }
            if index == 0 { try pipeline.boundary("Paused by user") }
        }
        try pipeline.finish("Stopped by user")
        return try XCTUnwrap(pipeline.directory)
    }

    func testRecordedTurnsLandOnTheMeetingTimelineAcrossAPause() async throws {
        let origin = 5000.0
        let recording = try makeRecording(origin: origin)
        // Transcript zero is one second before the first packet.
        let lines = [line(1, 4, host: AVAudioTime.hostTime(forSeconds: origin)),
                     line(8.5, 11, host: AVAudioTime.hostTime(forSeconds: origin + 7.5))]
        let provider = StubDiarizer { samples in
            XCTAssertEqual(Double(samples.count), 8 * 16_000, accuracy: 100)
            XCTAssertEqual(samples[8_000], 0.25, accuracy: 0.01)
            return [SpeakerTurn(speaker: .numbered(9), start: 0.5, end: 6), SpeakerTurn(speaker: .numbered(4), start: 6, end: 30)]
        }
        let output = try await RecordedMeetingDiarizer(provider: provider).run(recording: recording, segments: lines)
        XCTAssertEqual(output.turns.map(\.speaker), [a, a, b], "Labels follow first appearance")
        for (turn, expected) in zip(output.turns, [(1.5, 5.0), (8.0, 10.0), (10.0, 12.0)]) {
            XCTAssertEqual(turn.start, expected.0, accuracy: 0.03)
            XCTAssertEqual(turn.end, expected.1, accuracy: 0.03)
        }
    }

    func testFailuresLeaveRecordingUntouchedAndAreSpecific() async throws {
        let recording = try makeRecording(origin: 100)
        let before = try FileManager.default.contentsOfDirectory(atPath: recording.path).sorted()
        let lines = [line(0, 3, host: AVAudioTime.hostTime(forSeconds: 100))]
        func failure(_ directory: URL, _ segments: [TranscriptionSegment], _ provider: StubDiarizer) async -> SpeakerDiarizationError? {
            do { _ = try await RecordedMeetingDiarizer(provider: provider).run(recording: directory, segments: segments); return nil }
            catch { return error as? SpeakerDiarizationError }
        }
        let valid = StubDiarizer { _ in [] }
        let missing = await failure(root.appending(path: "none"), lines, valid)
        XCTAssertEqual(missing, .recordingUnavailable)
        let untimed = await failure(recording, [line(0, 3)], valid)
        XCTAssertEqual(untimed, .noTimingReference)
        let invalid = await failure(recording, lines, StubDiarizer { _ in [SpeakerTurn(speaker: .numbered(1), start: 2, end: .nan)] })
        XCTAssertEqual(invalid, .invalidOutput)
        let crashed = await failure(recording, lines, StubDiarizer { _ in throw SpeakerDiarizationError.notLoaded })
        XCTAssertEqual(crashed, .notLoaded)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: recording.path).sorted(), before)

        let wave = recording.appending(path: "system.wav")
        try Data(contentsOf: wave).prefix(30).write(to: wave)
        let damaged = await failure(recording, lines, valid)
        XCTAssertEqual(damaged, .unsupportedRecording)
        let metadata = recording.appending(path: "session_metadata.json")
        try Data("{\"status\":\"open\"}".utf8).write(to: metadata)
        let open = await failure(recording, lines, valid)
        XCTAssertEqual(open, .recordingInUse)
    }

    func testDetectionIsUndoneInOrderAndSurvivesACrash() throws {
        let library = NoteLibrary(folder: root)
        var note = LocalNote(title: "Sync", isMeeting: true)
        note.transcript = [line(0, 4), line(4, 8)]
        try library.save(note)
        var store: MeetingLibraryStore? = MeetingLibraryStore(library: library)
        store?.correctSpeakers(note.id, .assign(segments: [note.transcript![0].id], speaker: a))
        store?.correctSpeakers(note.id, .rename(speaker: a, name: "Priya"))
        store?.acceptSpeakers(note.id, automatic([(a, 0, 4), (b, 4, 8)]))
        XCTAssertEqual(store?.flush(), true)
        store?.correctSpeakers(note.id, .assign(segments: [note.transcript![1].id], speaker: nil))
        let draft = try String(contentsOf: library.journal(note.id).appending(path: "draft.json"), encoding: .utf8)
        XCTAssertFalse(draft.contains("stub-1"))
        store = nil

        let recovered = MeetingLibraryStore(library: library)
        recovered.recover(note.id)
        func labels() -> [String] {
            let item = recovered.note(note.id)!
            let roster = SpeakerRoster(segments: item.transcript!, speakers: item.speakers)
            return item.transcript!.map(roster.label)
        }
        XCTAssertEqual(labels(), ["Priya", "Unknown speaker"], "A line the user labeled keeps that label")
        recovered.undoSpeakerCorrection(note.id)
        XCTAssertEqual(labels().first, "Priya")
        XCTAssertTrue(labels()[1].hasPrefix("Speaker "), labels()[1])
        recovered.undoSpeakerCorrection(note.id)
        XCTAssertNil(recovered.note(note.id)?.speakers?.automatic, "The detection run itself is undone")
        XCTAssertEqual(labels(), ["Priya", "Application audio"])
        recovered.undoSpeakerCorrection(note.id)
        recovered.undoSpeakerCorrection(note.id)
        XCTAssertNil(recovered.note(note.id)?.speakers)
    }

    func testUndoRestoresTheEarlierDetection() {
        var speakers = MeetingSpeakers()
        let first = automatic([(a, 0, 4)]), second = automatic([(a, 0, 2), (b, 2, 4)])
        speakers.accept(first)
        speakers.accept(second)
        XCTAssertEqual(speakers.automatic, second)
        speakers.undo()
        XCTAssertEqual(speakers.automatic, first)
        speakers.undo()
        XCTAssertTrue(speakers.isEmpty)
        speakers.undo()
        XCTAssertTrue(speakers.isEmpty)
    }

    private func finder(memory: UInt64 = 16 << 30, _ provider: any SpeakerDiarizationProvider) throws -> SpeakerFinder {
        let name = "oats-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let finder = SpeakerFinder(defaults: defaults, recordings: root, memory: memory, verify: { _ in }, provider: { provider })
        finder.chooseModel(root)
        return finder
    }
    private func settle(_ finder: SpeakerFinder) async throws {
        for _ in 0..<3000 where finder.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(finder.running, "Detection did not finish")
    }
    private func savedMeeting(_ finder: SpeakerFinder, recording: UUID?, _ lines: [TranscriptionSegment]) -> (MeetingLibraryStore, UUID) {
        let store = MeetingLibraryStore(library: NoteLibrary(folder: root.appending(path: "Notes")), speakerFinder: finder)
        let id = store.create(meeting: true)
        store.edit(id) { $0.transcript = lines; $0.recording = recording }
        return (store, id)
    }

    func testFindSpeakersLabelsTheMeetingAndReportsUnmatchedLines() async throws {
        let recording = try makeRecording(origin: 100)
        let lines = [line(0, 3, host: AVAudioTime.hostTime(forSeconds: 100)), line(30, 33, host: AVAudioTime.hostTime(forSeconds: 130))]
        let finder = try finder(StubDiarizer { _ in [SpeakerTurn(speaker: .numbered(3), start: 0, end: 3)] })
        let (store, id) = savedMeeting(finder, recording: UUID(uuidString: recording.lastPathComponent), lines)
        finder.find(in: try XCTUnwrap(store.note(id)), speakers: nil, store: store)
        XCTAssertTrue(finder.running)
        try await settle(finder)
        XCTAssertEqual(finder.state, .finished(id, "Found 1 speaker in the application audio. 1 line could not be matched."))
        let item = try XCTUnwrap(store.note(id))
        XCTAssertEqual(lines.map(SpeakerRoster(segments: lines, speakers: item.speakers).label), ["Speaker 1", "Unknown speaker"])
        XCTAssertEqual(item.transcript, lines)
    }

    func testFindSpeakersFailuresChangeNothing() async throws {
        let folder = try makeRecording(origin: 100)
        let recording = UUID(uuidString: folder.lastPathComponent)
        let lines = [line(0, 3, host: AVAudioTime.hostTime(forSeconds: 100))]
        func outcome(_ finder: SpeakerFinder, _ recording: UUID?) async throws -> String? {
            let (store, id) = savedMeeting(finder, recording: recording, lines)
            finder.find(in: try XCTUnwrap(store.note(id)), speakers: 2, store: store)
            try await settle(finder)
            XCTAssertNil(store.note(id)?.speakers)
            if case .failed(id, let text) = finder.state { return text }
            return nil
        }
        let found = StubDiarizer { _ in [SpeakerTurn(speaker: .numbered(1), start: 0, end: 3)] }
        let missing = try await outcome(finder(found), nil)
        XCTAssertEqual(missing, SpeakerDiarizationError.recordingUnavailable.localizedDescription)
        let deleted = try await outcome(finder(found), UUID())
        XCTAssertEqual(deleted, SpeakerDiarizationError.recordingUnavailable.localizedDescription)
        let silent = try await outcome(finder(StubDiarizer { _ in [] }), recording)
        XCTAssertEqual(silent, SpeakerDiarizationError.noVoices.localizedDescription)
        let small = try finder(memory: 1 << 30, found)
        XCTAssertEqual(small.longestMinutes, 0)
        XCTAssertEqual(try finder(memory: 8 << 30, found).longestMinutes, 91)
        // Sparse file: the length is checked before any audio is read.
        let handle = try FileHandle(forWritingTo: folder.appending(path: "system.wav"))
        try handle.truncate(atOffset: 100 * 60 * 32_000)
        try handle.close()
        let long = try await outcome(finder(memory: 8 << 30, found), recording)
        XCTAssertEqual(long, SpeakerDiarizationError.tooLong(minutes: 91).localizedDescription)
    }

    func testRecordingsAreListedDeletedAndUnlinked() async throws {
        let kept = try makeRecording(origin: 100), other = try makeRecording(origin: 200)
        let id = try XCTUnwrap(UUID(uuidString: kept.lastPathComponent))
        let damaged = root.appending(path: UUID().uuidString)
        try MeetingDisk.directory(damaged)
        try MeetingDisk.directory(root.appending(path: "Not a recording"))
        try FileManager.default.createSymbolicLink(at: root.appending(path: UUID().uuidString), withDestinationURL: other)

        let shelf = RecordingShelf(root: root)
        let store = MeetingLibraryStore(library: NoteLibrary(folder: root.appending(path: "Notes")), recordings: shelf)
        let note = store.create(meeting: true)
        let segment = line(0, 3)
        store.edit(note) { $0.transcript = [segment]; $0.recording = id }
        store.correctSpeakers(note, .assign(segments: [segment.id], speaker: a))
        let modified = store.note(note)?.modified
        try await shelf.refresh()
        XCTAssertEqual(Set(shelf.items.map(\.id.uuidString)), Set([kept, other, damaged].map(\.lastPathComponent)))
        let item = try XCTUnwrap(shelf.items.first { $0.id == id })
        XCTAssertEqual(item.seconds, 8, accuracy: 0.1)
        XCTAssertGreaterThan(item.bytes, 2 * 8 * 32_000)
        XCTAssertEqual(item.application, "Fixture")
        XCTAssertFalse(item.open)
        XCTAssertNotNil(item.started)

        try shelf.delete(id)
        store.unlinkRecording(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appending(path: "system.wav").path))
        XCTAssertNil(store.note(note)?.recording)
        XCTAssertEqual(store.note(note)?.transcript, [segment])
        XCTAssertEqual(store.note(note)?.speakers?.corrections.count, 1, "Labels outlive the audio")
        XCTAssertEqual(store.note(note)?.modified, modified, "Deleting audio does not reorder the library")
        XCTAssertTrue(store.flush())
        XCTAssertNil(try NoteLibrary(folder: root.appending(path: "Notes")).load().first?.recording)
        try shelf.delete(try XCTUnwrap(UUID(uuidString: damaged.lastPathComponent)))
        XCTAssertEqual(shelf.items.map(\.id.uuidString), [other.lastPathComponent])
        try shelf.delete(id) // already gone, for example removed in Finder
    }

    func testARecordingInProgressCannotBeDeleted() async throws {
        let pipeline = try AudioPipeline(save: true, input: "Synthetic", application: "Fixture", root: root)
        let folder = try XCTUnwrap(pipeline.directory)
        let id = try XCTUnwrap(UUID(uuidString: folder.lastPathComponent))
        let shelf = RecordingShelf(root: root)
        try await shelf.refresh()
        XCTAssertEqual(shelf.items.first?.open, true)
        XCTAssertThrowsError(try shelf.delete(id))
        XCTAssertEqual(shelf.items.map(\.id), [id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "system.wav").path))
        try pipeline.finish("Stopped by user")
    }

    func testStartingACaptureCancelsDetection() async throws {
        let recording = try makeRecording(origin: 100)
        let unloaded = expectation(description: "Model unloaded")
        let finder = try finder(WaitingDiarizer { unloaded.fulfill() })
        let (store, id) = savedMeeting(finder, recording: UUID(uuidString: recording.lastPathComponent),
                                       [line(0, 3, host: AVAudioTime.hostTime(forSeconds: 100))])
        let session = SessionController(monitor: false)
        store.connect(session)
        finder.find(in: try XCTUnwrap(store.note(id)), speakers: nil, store: store)
        for _ in 0..<500 where finder.state != .running(id, 0.4) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(finder.state, .running(id, 0.4))
        session.phase = .preparing
        await fulfillment(of: [unloaded], timeout: 5)
        try await settle(finder)
        XCTAssertEqual(finder.state, .idle)
        XCTAssertNil(store.note(id)?.speakers)
    }

    /// Runs the real model inside the app on generated voices. Skipped where the ignored model
    /// or fixture is absent, as in a clean checkout. This checks the path, not accuracy.
    func testRealModelThroughTheAppWhenInstalled() async throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let model = project.appending(path: "LocalModels/SpeakerKit")
        let fixtures = project.appending(path: "DerivedData/SpeakerProbe/fixtures")
        guard (try? LocalSpeakerModels.verify(model)) != nil,
              let audio = try? Data(contentsOf: fixtures.appending(path: "two-alternating.pcm")),
              let manifest = try? JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appending(path: "manifest.json"))) as? [[String: Any]],
              let turns = manifest.first(where: { $0["id"] as? String == "two-alternating" })?["turns"] as? [[Any]] else {
            throw XCTSkip("Speaker model or generated fixture is not installed")
        }
        let origin = 9000.0
        let pipeline = try AudioPipeline(save: true, input: "Synthetic", application: "Fixture", root: root)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let samples = audio.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        for (index, start) in stride(from: 0, to: samples.count - 1599, by: 1600).enumerated() {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
            buffer.frameLength = 1600
            for i in 0..<1600 { buffer.floatChannelData![0][i] = Float(samples[start + i]) / 32_768 }
            try pipeline.consume(microphone: false, buffer: buffer, host: AVAudioTime.hostTime(forSeconds: origin + Double(start) / 16_000),
                                 sampleTime: nil, sequence: UInt64(index + 1))
        }
        try pipeline.finish("Stopped by user")
        let recording = try XCTUnwrap(pipeline.directory.flatMap { UUID(uuidString: $0.lastPathComponent) })
        let lines = turns.map { turn in
            let start = turn[1] as! Double
            return line(start, turn[2] as! Double, host: AVAudioTime.hostTime(forSeconds: origin + start))
        }
        let name = "oats-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let finder = SpeakerFinder(defaults: defaults, recordings: root)
        finder.chooseModel(project.appending(path: "LocalModels"))
        XCTAssertEqual(finder.modelFolder?.lastPathComponent, "SpeakerKit")
        let (store, id) = savedMeeting(finder, recording: recording, lines)
        finder.find(in: try XCTUnwrap(store.note(id)), speakers: nil, store: store)
        try await settle(finder)
        XCTAssertEqual(finder.state, .finished(id, "Found 2 speakers in the application audio."))
        let roster = SpeakerRoster(segments: lines, speakers: store.note(id)?.speakers)
        let first = turns[0][0] as! String
        XCTAssertEqual(lines.map(roster.label), turns.map { $0[0] as! String == first ? "Speaker 1" : "Speaker 2" })
        store.undoSpeakerCorrection(id)
        XCTAssertNil(store.note(id)?.speakers)
    }

    func testSpeakerModelVerificationRejectsMissingAndAlteredFiles() throws {
        for variant in ["W8A16", "W32A32"] {
            let files = LocalSpeakerModels.files(segmenter: variant)
            XCTAssertEqual(files.count, 20)
            XCTAssertThrowsError(try LocalSpeakerModels.verify(root, files: files)) {
                guard case SpeakerDiarizationError.modelMissing(let paths) = $0 else { return XCTFail("\($0)") }
                XCTAssertEqual(paths.count, 20)
            }
        }
        try MeetingDisk.directory(root)
        let data = Data("hello\n".utf8) // known Git blob ID
        let files: [LocalSpeakerModels.File] = [
            .init("a", 6, .gitBlob("ce013625030ba8dba906f756967f9e9ca394464a")),
            .init("b", 6, .sha256(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()))
        ]
        for file in files { try data.write(to: root.appending(path: file.path)) }
        XCTAssertNoThrow(try LocalSpeakerModels.verify(root, files: files))
        for file in files {
            try Data("hellO\n".utf8).write(to: root.appending(path: file.path))
            XCTAssertThrowsError(try LocalSpeakerModels.verify(root, files: files)) {
                XCTAssertEqual($0 as? SpeakerDiarizationError, .modelDamaged(file.path))
            }
            try data.write(to: root.appending(path: file.path))
        }
    }

    func testRosterCostForThreeHourMeeting() {
        let lines = (0..<3600).map { index in
            said(Double(index) * 3, Double(index) * 3 + 2.8, (0..<12).map { "word\(index * 12 + $0)" }.joined(separator: " "),
                 index.isMultiple(of: 2) ? .application : .microphone)
        }
        let turns = automatic((0..<5400).map { (SpeakerKey.numbered($0 % 6 + 1), Double($0) * 2, Double($0) * 2 + 2.2) })
        let speakers = MeetingSpeakers(automatic: turns)
        var times = (0..<20).map { _ -> Double in
            let start = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(SpeakerRoster(segments: lines, speakers: speakers).entries.count, 5)
            return (ProcessInfo.processInfo.systemUptime - start) * 1000
        }
        times.sort()
        print(String(format: "Oats speaker benchmark: 3600 lines, 5400 turns, p50 %.2f ms, max %.2f ms", times[10], times[19]))
    }
}
