import Foundation

/// Finds microphone lines that only repeat what the application was playing, which happens
/// when a call plays through the Mac's speakers. Nothing is removed from the transcript.
/// The result only decides what is shown, counted and exported.
///
/// A line is a copy only if it says one or more whole sentences the application played, word for
/// word, at the same moment. One different word can reverse a sentence ("should", "should not"),
/// and no list of such words is complete in every language, so any difference keeps the line.
/// A part of a sentence is not a copy either: "approve the release" was played inside "do not
/// approve the release". Nor is the same run of letters divided differently: "now here" is not
/// "nowhere". Those two look like echo but could be a person, so they are shown and marked.
/// Misheard echoes stay visible. That is the intended side to err on: a repeated line is a
/// nuisance, a missing objection is a wrong record.
enum TranscriptEcho {
    /// How far apart the two channels may place the same words, in seconds. An echo is
    /// simultaneous. Someone repeating a sentence has to hear it first.
    static let tolerance = 1.0
    /// Shorter lines are often real answers, and people do say "yes, okay" at the same time.
    static let shortestLine = 4
    /// Copies needed before any line is hidden. A single match can be a coincidence.
    static let pattern = 3
    /// An unfinished sentence can go on in the next line if that starts within this many seconds.
    static let pause = 2.0

    struct Lines: Equatable {
        /// Whole sentences the application was saying. Safe to hide.
        var copies: Set<UUID> = []
        /// Everything was played, but as part of a sentence or divided into other words. Never hidden.
        var possible: Set<UUID> = []
    }

    static func repeatedLines(_ segments: [TranscriptionSegment], tolerance: Double = tolerance) -> Set<UUID> {
        find(segments, tolerance: tolerance).copies
    }

    static func find(_ segments: [TranscriptionSegment], tolerance: Double = tolerance) -> Lines {
        let application = segments.filter { $0.sourceStream == .application }.sorted { $0.startTime < $1.startTime }
        guard !application.isEmpty else { return Lines() }
        var played = Words()
        var firstWord: [Int] = [], reach: [Double] = []
        for segment in application {
            firstWord.append(played.words.count)
            reach.append(max(reach.last ?? -.infinity, segment.endTime))
            played.append(segment)
        }
        firstWord.append(played.words.count)

        let microphone = segments.filter { $0.sourceStream == .microphone }.sorted { $0.startTime < $1.startTime }
        var spoken: [Words] = [], found: [Match] = []
        var lower = 0
        for segment in microphone {
            while lower < application.count, reach[lower] < segment.startTime - tolerance { lower += 1 }
            var upper = lower
            while upper < application.count, application[upper].startTime <= segment.endTime + tolerance { upper += 1 }
            var words = Words()
            words.append(segment)
            spoken.append(words)
            found.append(upper > lower && words.words.count >= shortestLine
                         ? played.match(words, in: firstWord[lower]..<firstWord[upper], tolerance: tolerance) : .none)
        }

        /// The owner's sentence may run over several lines: "Do not", then "approve the release".
        func continues(_ a: Int, _ b: Int) -> Bool {
            (-0.5...pause).contains(microphone[b].startTime - microphone[a].endTime) && !(spoken[a].words.last?.ends ?? true)
        }
        func partOfSpeech(_ i: Int) -> Bool {
            (i > 0 && found[i - 1] == .none && continues(i - 1, i)) || (i + 1 < found.count && found[i + 1] == .none && continues(i, i + 1))
        }
        var lines = Lines()
        for i in microphone.indices where found[i] != .none {
            if found[i] == .whole, !partOfSpeech(i) { lines.copies.insert(microphone[i].id) }
            else { lines.possible.insert(microphone[i].id) }
        }
        if lines.copies.count + lines.possible.count < pattern { return Lines() }
        if lines.copies.count < pattern { // too few certain ones to hide anything
            lines.possible.formUnion(lines.copies)
            lines.copies = []
        }
        return lines
    }

    enum Match { case none, partial, whole }

    /// Words as one run of letters, which also finds "set up" in "setup". A number is kept apart
    /// from its neighbours: "1 5" is not "15".
    struct Words {
        struct Word {
            let from: Int
            var to: Int
            var number: Bool
            /// Followed by the end of a sentence. An ellipsis is a pause, not an end.
            var ends = false, asks = false
            var start = 0.0, end = 0.0
        }
        private(set) var letters: [UInt8] = []
        private(set) var words: [Word] = []
        var texts: [String] { words.map { String(decoding: letters[$0.from..<$0.to], as: UTF8.self) } }

        mutating func append(_ segment: TranscriptionSegment) {
            let firstLetter = letters.count, firstWord = words.count
            append(segment.text)
            // Without word times, assume an even pace through the line.
            let pace = (segment.endTime - segment.startTime) / Double(max(1, letters.count - firstLetter))
            for i in firstWord..<words.count {
                words[i].start = segment.startTime + Double(words[i].from - firstLetter) * pace
                words[i].end = segment.startTime + Double(words[i].to - firstLetter) * pace
            }
        }

        /// Lowercase words without sentence punctuation. Signs that change a value stay: currencies,
        /// percent, a leading minus or plus, and separators inside a number or time.
        mutating func append(_ text: String) {
            var text = text
            let ascii = text.withUTF8 { bytes in bytes.allSatisfy { $0 < 128 } }
            if ascii {
                let bytes = Array(text.utf8)
                add(bytes.count) { i in
                    let c = bytes[i]
                    switch c {
                    case 97...122: return (.letter, UInt32(c))
                    case 65...90: return (.letter, UInt32(c) + 32)
                    case 48...57: return (.digit, UInt32(c))
                    default: return Self.sign(UInt32(c))
                    }
                }
            } else {
                let scalars = Array(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars)
                add(scalars.count) { i in
                    let scalar = scalars[i]
                    switch scalar.properties.generalCategory {
                    case .decimalNumber, .letterNumber, .otherNumber: return (.digit, scalar.value)
                    case .lowercaseLetter, .uppercaseLetter, .titlecaseLetter, .otherLetter, .modifierLetter,
                         .nonspacingMark, .spacingMark, .enclosingMark:
                        // Two spellings of the same nasal vowel in Devanagari.
                        return (.letter, scalar.value == 0x901 ? 0x902 : scalar.value)
                    case .currencySymbol: return (.letter, scalar.value)
                    default: return Self.sign(scalar.value)
                    }
                }
            }
        }

        private enum Kind { case letter, digit, apostrophe, separator, sign, space, stop, other }

        private static func sign(_ value: UInt32) -> (Kind, UInt32) {
            switch Unicode.Scalar(value) {
            case "'", "’": return (.apostrophe, 39)
            case ".", ",", ":", "/": return (.separator, value)
            case "-", "−": return (.sign, 45)
            case "+": return (.sign, value)
            case "$", "%", "&", "@", "#", "°", "‰", "*", "=", "<", ">", "~", "^", "|": return (.letter, value)
            case "?", "!", "।", "॥", "？", "。": return (.stop, value)
            case " ", "\n", "\t", "\r", "\u{a0}": return (.space, value)
            default: return (.other, value)
            }
        }

        private mutating func add(_ count: Int, _ read: (Int) -> (Kind, UInt32)) {
            var open = false, previous = Kind.space
            var current = count > 0 ? read(0) : (.space, 0)
            for i in 0..<count {
                let next = i + 1 < count ? read(i + 1) : (.space, 0)
                let keep: Bool
                switch current.0 {
                case .letter, .digit: keep = true
                case .apostrophe: keep = open && next.0 == .letter // "we're" is not "were"
                case .separator: keep = previous == .digit && next.0 == .digit
                case .sign: keep = previous == .space && next.0 == .digit
                case .space, .stop, .other: keep = false
                }
                if keep {
                    let number = current.0 == .digit
                    if !open {
                        words.append(Word(from: letters.count, to: letters.count, number: number))
                        open = true
                    }
                    if number { words[words.count - 1].number = true }
                    if current.1 < 128 { letters.append(UInt8(current.1)) }
                    else { letters.append(contentsOf: String(Unicode.Scalar(current.1)!).utf8) }
                    words[words.count - 1].to = letters.count
                } else {
                    open = false
                    // A full stop also ends a sentence, unless it is inside or next to another one.
                    let dot = current.0 == .separator && current.1 == 46 && (next.0 == .space || next.0 == .other) && !(previous == .separator)
                    if !words.isEmpty, current.0 == .stop || dot {
                        words[words.count - 1].ends = true
                        if current.1 == 63 || current.1 == 0xFF1F { words[words.count - 1].asks = true }
                    }
                }
                previous = current.0
                current = next
            }
        }

        /// Whether `line` was said here at the same time, and whether as whole sentences.
        func match(_ line: Words, in range: Range<Int>, tolerance: Double) -> Match {
            guard let first = line.words.first, let last = line.words.last else { return .none }
            var best = Match.none
            for i in range where abs(words[i].start - first.start) <= tolerance && letters[words[i].from] == line.letters[0] {
                guard let j = matches(line, from: i, before: range.upperBound), abs(words[j].end - last.end) <= tolerance else { continue }
                best = .partial
                // Sentences, not lines: a line can break anywhere. Text without punctuation has no certain start or end.
                guard i == 0 || words[i - 1].ends, words[j].ends, words[j].asks == last.asks || !last.ends,
                      j - i + 1 == line.words.count,
                      zip(words[i...j], line.words).allSatisfy({ $0.from - words[i].from == $1.from && $0.to - $0.from == $1.to - $1.from })
                else { continue }
                return .whole
            }
            return best
        }

        /// The last word of a run starting at `index` that spells `line`, or nil.
        private func matches(_ line: Words, from index: Int, before limit: Int) -> Int? {
            let from = words[index].from, to = from + line.letters.count
            guard to <= letters.count else { return nil }
            for k in 0..<line.letters.count where letters[from + k] != line.letters[k] { return nil }
            // Both must divide numbers from their neighbours in the same places, and end together.
            var mine = index, theirs = 0
            while mine < limit, words[mine].to <= to {
                if words[mine].number || (mine > index && words[mine - 1].number) {
                    while theirs < line.words.count, line.words[theirs].from + from < words[mine].from { theirs += 1 }
                    guard theirs < line.words.count, line.words[theirs].from + from == words[mine].from else { return nil }
                }
                if words[mine].to == to { break }
                mine += 1
            }
            guard mine < limit, words[mine].to == to else { return nil }
            for (k, word) in line.words.enumerated() where word.number || (k > 0 && line.words[k - 1].number) {
                guard words[index...mine].contains(where: { $0.from == word.from + from }) else { return nil }
            }
            return mine
        }
    }
}
