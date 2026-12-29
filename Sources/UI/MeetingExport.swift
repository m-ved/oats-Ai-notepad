import AppKit
import UniformTypeIdentifiers

enum MeetingExport {
    /// Whether microphone lines that repeat the application audio are hidden. On unless turned off in Preferences.
    static let hidesRepeatsKey = "oats.hidesRepeatedLines"

    /// Leaves out repeated microphone lines unless `repeated` is set, and says so in the text.
    @MainActor static func lines(_ segments: [TranscriptionSegment], timestamps: Bool, speakers: MeetingSpeakers? = nil,
                                 repeated: Bool = false) -> String {
        let roster = SpeakerRoster(segments: segments, speakers: speakers)
        let text = segments.filter { repeated || !roster.echoes.contains($0.id) }.map { segment in
            let time = timestamps ? "[\(TranscriptWorkspace.timestamp(segment.startTime))] " : ""
            return time + roster.label(for: segment) + ": " + segment.text
        }.joined(separator: "\n\n")
        guard !repeated, !roster.echoes.isEmpty else { return text }
        let count = roster.echoes.count
        return text + "\n\n[\(count) microphone \(count == 1 ? "line that repeats" : "lines that repeat") the application audio \(count == 1 ? "is" : "are") not included.]"
    }

    @MainActor static func document(_ note: LocalNote, segments: [TranscriptionSegment], markdown: Bool, timestamps: Bool, repeated: Bool = false) -> String {
        let header = markdown ? "## " : ""
        return (markdown ? "# " : "") + note.heading + "\n\n" + header + "Notes\n\n" + note.body +
            (segments.isEmpty ? "" : "\n\n" + header + "Transcript\n\n" + lines(segments, timestamps: timestamps, speakers: note.speakers,
                                                                                repeated: repeated || note.showsRepeatedLines == true)) + "\n"
    }

    @MainActor static func makePanel(for note: LocalNote, markdown: Bool) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [markdown ? (UTType(filenameExtension: "md") ?? .plainText) : .plainText]
        panel.nameFieldStringValue = note.heading.replacingOccurrences(of: "/", with: "-") + (markdown ? ".md" : ".txt")
        return panel
    }

    @MainActor static func save(_ note: LocalNote, segments: [TranscriptionSegment], markdown: Bool, timestamps: Bool, repeated: Bool = false, using preparedPanel: NSSavePanel? = nil) throws {
        let panel = preparedPanel ?? makePanel(for: note, markdown: markdown)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try document(note, segments: segments, markdown: markdown, timestamps: timestamps, repeated: repeated).write(to: url, atomically: true, encoding: .utf8)
    }

    @MainActor static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
