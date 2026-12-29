// Standalone process-loss probe. Compile with the same document and recovery sources as the app.
import Darwin
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[2])
let library = NoteLibrary(folder: root)
let mode = CommandLine.arguments[1]
if mode == "seed-profile" {
    guard !FileManager.default.fileExists(atPath: root.path) else { exit(4) }
    for index in 0..<1000 {
        var note = LocalNote(title: "Review \(index)", body: String(repeating: "Hindi और English. ", count: 24), isMeeting: true)
        note.transcript = (0..<100).map { position in
            TranscriptionSegment(meetingID: note.id, sourceStream: position.isMultiple(of: 2) ? .application : .microphone,
                startTime: Double(position * 5), endTime: Double(position * 5 + 3), text: "We will review अगली meeting में।",
                isFinal: true, providerID: "synthetic", modelID: "synthetic")
        }
        try library.save(note)
    }
} else if mode == "measure-profile" {
    func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let slots = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: slots) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1e6 : -1
    }
    let before = footprint()
    let start = ProcessInfo.processInfo.systemUptime
    let records = try library.load()
    let loaded = ProcessInfo.processInfo.systemUptime
    guard records.count == 1000, records.reduce(0, { $0 + ($1.transcript?.count ?? 0) }) == 100000,
          var note = records.first, let segments = note.transcript else { exit(6) }
    let after = footprint()
    var edits: [Double] = []
    for _ in 0..<100 {
        note.body.append("अ")
        let begin = ProcessInfo.processInfo.systemUptime
        try library.checkpoint(note, inheritsTranscript: true)
        edits.append((ProcessInfo.processInfo.systemUptime - begin) * 1000)
    }
    edits.sort()
    let begin = ProcessInfo.processInfo.systemUptime
    for segment in segments { try library.writeSegment(segment, for: note.id) }
    let written = ProcessInfo.processInfo.systemUptime
    print(String(format: "Release 1000 meetings / 100000 segments: load %.1f ms, footprint %.1f to %.1f MB; edit journal p50 %.2f ms p95 %.2f ms; 100 segment commits %.1f ms",
        (loaded - start) * 1000, before, after, edits[49], edits[94], (written - begin) * 1000))
    withExtendedLifetime(records) {}
} else if mode == "verify" {
    var damaged: [String] = []
    let restored = try library.interrupted(base: library.load(), damaged: &damaged)
    guard damaged.isEmpty, restored.count == 1, let meeting = restored.first,
          meeting.body == "कल review करें", meeting.transcript?.map(\.text) == ["Decision one"] else { exit(2) }
    try library.save(meeting)
    try MeetingDisk.removeIfPresent(library.journal(meeting.id))
    guard try library.load() == [meeting] else { exit(3) }
    print("Recovery passed: one note, one final segment, original Unicode text.")
} else {
    guard !FileManager.default.fileExists(atPath: root.path) else { exit(4) }
    var meeting = LocalNote(title: "Isolated recovery fixture", isMeeting: true)
    try library.save(meeting)
    try library.beginCapture(meeting)
    meeting.body = "कल review करें"
    try library.checkpoint(meeting)
    let segment = TranscriptionSegment(meetingID: meeting.id, sourceStream: .microphone, startTime: 0, endTime: 1,
                                       text: "Decision one", isFinal: true, providerID: "fixture", modelID: "fixture")
    try library.writeSegment(segment, for: meeting.id)
    try library.writeSegment(segment, for: meeting.id)
    meeting.body = "This uncommitted replacement must not win."
    try MeetingDisk.write(meeting, to: library.file(meeting.id)) {
        if mode == "force" { kill(getpid(), SIGKILL) }
        if mode == "crash" { raise(SIGABRT) }
        _exit(91)
    }
    exit(5)
}
