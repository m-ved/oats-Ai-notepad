import Foundation

/// A label scoped to one meeting. It carries no voice data and says nothing about
/// whether two meetings share a participant.
struct SpeakerKey: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String
    static let microphone = SpeakerKey(rawValue: "microphone")
    static func numbered(_ number: Int) -> SpeakerKey { SpeakerKey(rawValue: "speaker-\(number)") }

    var number: Int? {
        rawValue.hasPrefix("speaker-") ? Int(rawValue.dropFirst("speaker-".count)) : nil
    }
    var defaultName: String {
        if self == .microphone { return "You" }
        return number.map { "Speaker \($0)" } ?? "Speaker"
    }
}

/// Speech by one anonymous speaker, in seconds on the meeting timeline. Turns may overlap.
struct SpeakerTurn: Codable, Equatable, Sendable {
    var speaker: SpeakerKey
    var start: Double
    var end: Double
}

/// Unedited output of one diarization run over the application channel.
struct AutomaticSpeakers: Codable, Equatable, Sendable {
    let providerID: String
    let modelID: String
    var created = Date()
    var turns: [SpeakerTurn]
}

enum SpeakerCorrection: Codable, Equatable, Sendable {
    case rename(speaker: SpeakerKey, name: String)
    case merge(speaker: SpeakerKey, into: SpeakerKey)
    /// A nil speaker records that the user marked the lines as unknown.
    case assign(segments: [UUID], speaker: SpeakerKey?)
}

/// What one detection run replaced, so undo can remove the run.
struct EarlierDetection: Codable, Equatable, Sendable {
    let automatic: AutomaticSpeakers?
    /// Corrections already present when the run finished. Later ones are undone first.
    let corrections: Int
}

/// Speaker information kept beside the transcript. Recognized text and its source channel
/// are never rewritten. Corrections replay in order over the automatic result, so undo
/// removes the last one and still works after the meeting is reopened.
struct MeetingSpeakers: Codable, Equatable, Sendable {
    var automatic: AutomaticSpeakers?
    var corrections: [SpeakerCorrection] = []
    var earlier: [EarlierDetection]?

    var canUndo: Bool { !corrections.isEmpty || earlier?.isEmpty == false }
    var isEmpty: Bool { automatic == nil && !canUndo }

    mutating func accept(_ detected: AutomaticSpeakers) {
        let previous = EarlierDetection(automatic: automatic, corrections: corrections.count)
        replaceAutomatic(with: detected)
        earlier = (earlier ?? []) + [previous]
    }

    /// Removes the most recent correction or detection run.
    mutating func undo() {
        if let last = earlier?.last, corrections.count <= last.corrections {
            automatic = last.automatic
            earlier?.removeLast()
            if earlier?.isEmpty == true { earlier = nil }
        } else if !corrections.isEmpty { corrections.removeLast() }
    }

    /// Names currently in use, without earlier spellings the user replaced.
    var givenNames: [String] {
        var names: [SpeakerKey: String] = [:]
        for case .rename(let key, let name) in corrections { names[key] = name }
        return names.values.filter { !$0.isEmpty }
    }

    private var usedNumbers: Set<Int> {
        var keys = automatic?.turns.map(\.speaker) ?? []
        for correction in corrections {
            switch correction {
            case .rename(let key, _): keys.append(key)
            case .merge(let key, let target): keys += [key, target]
            case .assign(_, let key): if let key { keys.append(key) }
            }
        }
        return Set(keys.compactMap(\.number))
    }

    /// Never reuses the number of a speaker that was merged away.
    var nextSpeaker: SpeakerKey { .numbered((usedNumbers.max() ?? 0) + 1) }

    /// Cluster numbers are arbitrary in every run. When corrections exist, a new speaker takes
    /// an old label only if at least half of its speech was under that label before. Others get
    /// fresh numbers, so a name can't move to a different voice just because numbering changed.
    mutating func replaceAutomatic(with next: AutomaticSpeakers) {
        guard !corrections.isEmpty else { automatic = next; return }
        let previous = automatic?.turns ?? []
        var duration: [SpeakerKey: Double] = [:]
        var shared: [SpeakerKey: [SpeakerKey: Double]] = [:]
        for turn in next.turns {
            duration[turn.speaker, default: 0] += turn.end - turn.start
            for old in previous {
                let overlap = min(turn.end, old.end) - max(turn.start, old.start)
                if overlap > 0 { shared[turn.speaker, default: [:]][old.speaker, default: 0] += overlap }
            }
        }
        let candidates = shared.flatMap { new, olds in olds.map { (new: new, old: $0.key, seconds: $0.value) } }
            .filter { $0.seconds * 2 >= duration[$0.new, default: .infinity] }
            .sorted { ($1.seconds, $0.new.rawValue, $0.old.rawValue) < ($0.seconds, $1.new.rawValue, $1.old.rawValue) }
        var mapping: [SpeakerKey: SpeakerKey] = [:]
        var taken = Set<SpeakerKey>()
        for item in candidates where mapping[item.new] == nil && !taken.contains(item.old) {
            mapping[item.new] = item.old
            taken.insert(item.old)
        }
        var fresh = (usedNumbers.max() ?? 0) + 1
        var result = next
        for index in result.turns.indices {
            let key = result.turns[index].speaker
            if mapping[key] == nil { mapping[key] = .numbered(fresh); fresh += 1 }
            result.turns[index].speaker = mapping[key]!
        }
        automatic = result
    }
}

enum SpeakerAssignment: Equatable, Sendable {
    case channel(TranscriptionSourceStream)
    case speaker(SpeakerKey)
    /// The recognized line contains speech from more than one person.
    case multiple([SpeakerKey])
    case unknown
}

/// Read model for display, search and export.
struct SpeakerRoster {
    struct Entry: Identifiable, Equatable {
        let key: SpeakerKey
        let name: String
        var lines: Int
        var id: SpeakerKey { key }
    }

    private(set) var entries: [Entry] = []
    private var assignments: [UUID: SpeakerAssignment] = [:]
    private var names: [SpeakerKey: String] = [:]
    /// Microphone lines that repeat the application audio. Labeling a line by hand keeps it.
    let echoes: Set<UUID>
    /// Microphone lines that may be the application audio but could be a person. Always shown, and marked.
    let possibleEchoes: Set<UUID>

    init(segments: [TranscriptionSegment], speakers: MeetingSpeakers?, findsRepeats: Bool = true) {
        var manual: [UUID: SpeakerKey?] = [:]
        var redirects: [SpeakerKey: SpeakerKey] = [:]
        for correction in speakers?.corrections ?? [] {
            switch correction {
            case .rename(let key, let name):
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                names[key] = trimmed.isEmpty ? nil : trimmed
            case .merge(let key, let target):
                guard key != target else { continue }
                for (from, to) in redirects where to == key { redirects[from] = target }
                redirects[key] = target
                redirects[target] = nil
                for (id, current) in manual where current == key { manual[id] = .some(target) }
                if names[target] == nil { names[target] = names[key] }
            case .assign(let ids, let key):
                for id in ids { manual[id] = .some(key) }
            }
        }
        let found = findsRepeats ? TranscriptEcho.find(segments) : TranscriptEcho.Lines()
        echoes = found.copies.filter { manual[$0] == nil }
        possibleEchoes = found.possible.filter { manual[$0] == nil }
        let automatic = speakers?.automatic.map { SpeakerAlignment.assign(segments, turns: $0.turns) } ?? [:]
        var order: [SpeakerKey] = []
        var counts: [SpeakerKey: Int] = [:]
        for segment in segments {
            let value: SpeakerAssignment
            if let choice = manual[segment.id] {
                value = choice.map { .speaker($0) } ?? .unknown
            } else if segment.sourceStream == .microphone {
                value = .speaker(redirects[.microphone] ?? .microphone)
            } else {
                switch automatic[segment.id] {
                case .speaker(let key): value = .speaker(redirects[key] ?? key)
                case .multiple(let keys):
                    var unique: [SpeakerKey] = []
                    for key in keys.map({ redirects[$0] ?? $0 }) where !unique.contains(key) { unique.append(key) }
                    value = unique.count == 1 ? .speaker(unique[0]) : .multiple(unique)
                case .unknown: value = .unknown
                case .channel, .none: value = .channel(segment.sourceStream)
                }
            }
            assignments[segment.id] = value
            if echoes.contains(segment.id) { continue }
            let keys: [SpeakerKey]
            switch value {
            case .speaker(let key): keys = [key]
            case .multiple(let several): keys = several
            case .channel, .unknown: keys = []
            }
            for key in keys {
                if counts[key] == nil { order.append(key) }
                counts[key, default: 0] += 1
            }
        }
        entries = order.map { Entry(key: $0, name: names[$0] ?? $0.defaultName, lines: counts[$0] ?? 0) }
    }

    func assignment(for segment: TranscriptionSegment) -> SpeakerAssignment {
        assignments[segment.id] ?? .channel(segment.sourceStream)
    }

    func name(_ key: SpeakerKey) -> String { names[key] ?? key.defaultName }

    func label(for segment: TranscriptionSegment) -> String {
        switch assignment(for: segment) {
        case .channel(let stream): return stream.displayName
        case .speaker(let key): return name(key)
        case .multiple(let keys): return keys.map(name).joined(separator: " + ")
        case .unknown: return "Unknown speaker"
        }
    }
}
