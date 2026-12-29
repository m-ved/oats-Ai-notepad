import Foundation

/// Applies the app's echo filter, and optionally an earlier version, to prepared transcripts.
/// Usage: echo-probe <meetings.json>. Prints the indices of hidden lines for each meeting.
@main
enum EchoProbe {
    struct Line: Decodable { let mic: Bool; let start: Double; let end: Double; let text: String }

    static func main() throws {
        let meetings = try JSONDecoder().decode([[Line]].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let output = meetings.map { lines -> [String: [Int]] in
            let segments = lines.map {
                TranscriptionSegment(meetingID: UUID(), sourceStream: $0.mic ? .microphone : .application, startTime: $0.start,
                                     endTime: $0.end, text: $0.text, isFinal: true, providerID: "probe", modelID: "probe")
            }
            func indices(_ ids: Set<UUID>) -> [Int] { segments.indices.filter { ids.contains(segments[$0].id) } }
            var row: [String: [Int]] = [:]
            for tolerance in CommandLine.arguments.dropFirst(2).compactMap(Double.init) {
                row["tolerance \(tolerance)"] = indices(TranscriptEcho.repeatedLines(segments, tolerance: tolerance))
            }
            let found = TranscriptEcho.find(segments)
            row["current"] = indices(found.copies)
            row["possible"] = indices(found.possible)
            #if PREVIOUS
            row["previous"] = indices(PreviousTranscriptEcho.repeatedLines(segments))
            #endif
            return row
        }
        FileHandle.standardOutput.write(try JSONEncoder().encode(output))
    }
}
