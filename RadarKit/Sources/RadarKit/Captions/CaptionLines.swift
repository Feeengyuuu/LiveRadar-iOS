import Foundation

/// A recognised word with the moments it is spoken.
public struct Spoken: Sendable, Equatable {
    public var text: String
    public var start: Double, end: Double
    public init(_ text: String, _ start: Double, _ end: Double) { self.text = text; self.start = start; self.end = end }
}

/// What the recogniser says about a stretch of sound. Anything not final is replaced by the next one.
public struct Heard: Sendable, Equatable {
    public let words: [Spoken]
    public let final: Bool
    public init(_ words: [Spoken], final: Bool) { self.words = words; self.final = final }
}

public struct CaptionLine: Sendable, Equatable, Identifiable {
    public let id: Int
    public let words: [Spoken]
    /// No more words will change.
    public let settled: Bool
    public var start: Double { words.first?.start ?? 0 }
    public var end: Double { words.last?.end ?? 0 }
    public var text: String { words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Only what has been said by then, so that a line never runs ahead of the voice.
    public func text(until time: Double) -> String { words.prefix { $0.start <= time }.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Cuts the running words into lines short enough to read.
public struct CaptionLines: Sendable {
    private var closed = [CaptionLine](), open = [Spoken](), loose = [Spoken]()
    private var count = 0
    public init() {}

    public private(set) var lines = [CaptionLine]()

    public mutating func take(_ heard: Heard) {
        if heard.final {
            open += heard.words.flatMap(Self.split)
            loose = []
            var groups = Self.cut(open)
            // The last one may still go on, unless it ended with a full stop.
            let rest = groups.last.map { Self.stops($0.last?.text ?? "") } == true ? nil : groups.popLast()
            for words in groups { closed.append(CaptionLine(id: count, words: words, settled: true)); count += 1 }
            open = rest ?? []
            if closed.count > 12 { closed.removeFirst(closed.count - 12) }
        } else { loose = Self.spread(heard.words, after: loose) }
        lines = closed + Self.cut(open + loose).enumerated().map { CaptionLine(id: count + $0.offset, words: $0.element, settled: false) }
    }

    /// The line to show at a moment, or nothing once the voice has been silent for a while.
    public func line(at time: Double) -> CaptionLine? {
        lines.last { $0.start <= time }.flatMap { time - $0.end < 3.5 ? $0 : nil }
    }

    /// Words still in doubt come as one piece with one time. Those known before keep their moment, and new ones share what was added.
    static func spread(_ words: [Spoken], after old: [Spoken]) -> [Spoken] {
        guard words.count == 1, let whole = words.first else { return words.flatMap(split) }
        var parts = split(whole)
        let same = zip(parts, old).prefix { $0.text == $1.text }.count
        guard same > 0, abs(old[0].start - whole.start) < 0.5 else { return parts }
        for index in 0..<same { parts[index] = old[index] }
        let from = old[same - 1].end, step = max(0, whole.end - from) / Double(max(1, parts.count - same))
        for index in same..<parts.count { parts[index].start = from + step * Double(index - same); parts[index].end = parts[index].start + step }
        return parts
    }

    /// One piece per word, or per character in scripts that have no spaces. Marks stay with what they follow.
    static func split(_ word: Spoken) -> [Spoken] {
        var parts = [String]()
        for character in word.text {
            let wide = character.unicodeScalars.first!.value > 0x2E80, mark = character.isPunctuation
            if mark, parts.count > 1, parts.last?.allSatisfy(\.isWhitespace) == true { parts.removeLast() }
            if mark, let last = parts.last { parts[parts.count - 1] = wide ? last.trimmingCharacters(in: .whitespaces) + String(character) : last + String(character) }
            else if parts.isEmpty || wide || character.isWhitespace || (parts.last?.last?.unicodeScalars.first?.value ?? 0) > 0x2E80 { parts.append(String(character)) }
            else { parts[parts.count - 1].append(character) }
        }
        let step = (word.end - word.start) / Double(max(1, parts.count))
        return parts.enumerated().map { Spoken($0.element, word.start + step * Double($0.offset), word.start + step * Double($0.offset + 1)) }
    }

    static func cut(_ words: [Spoken]) -> [[Spoken]] {
        var groups = [[Spoken]](), now = [Spoken](), width = 0
        for word in words {
            if let last = now.last, word.start - last.end > 1.2 || width > 84 { groups.append(now); now = []; width = 0 }
            now.append(word)
            width += word.text.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E80 ? 2 : 1) }
            if stops(word.text) || (width > 44 && pauses(word.text)) { groups.append(now); now = []; width = 0 }
        }
        if !now.isEmpty { groups.append(now) }
        return groups
    }
    private static func mark(_ text: String, _ marks: String) -> Bool { text.last { !$0.isWhitespace }.map(marks.contains) ?? false }
    static func stops(_ text: String) -> Bool { mark(text, "。！？.!?…") }
    static func pauses(_ text: String) -> Bool { mark(text, "，、；：,;:") }
}
