import Foundation

public enum ChatPart: Hashable, Sendable {
    case text(String)
    /// An emote. `name` is shown until, or unless, the picture loads.
    case emote(name: String, url: URL)
}

public struct ChatMessage: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case chat
        /// Words that were paid for.
        case highlight
        case gift
        /// Someone joined, stayed on or brought others along.
        case notice
    }
    public let id: String
    public var kind: Kind
    public let user: String
    public let parts: [ChatPart]
    /// 0xRRGGBB for the message, nil for the default.
    public let color: UInt32?
    /// 0xRRGGBB for the sender's name, where the platform has one.
    public let userColor: UInt32?
    public let badges: [ChatBadge]
    /// What was given, with a highlight, a gift or a notice.
    public var tribute: Tribute?
    /// The words in the language of whoever watches. `text` stays what was written.
    public var translation: String?
    public var at: Date

    public init(id: String = UUID().uuidString, kind: Kind = .chat, user: String, parts: [ChatPart],
                color: UInt32? = nil, userColor: UInt32? = nil, badges: [ChatBadge] = [], tribute: Tribute? = nil, at: Date = .now) {
        self.id = id
        self.kind = kind
        self.user = user
        self.parts = parts
        self.color = color
        self.userColor = userColor
        self.badges = badges
        self.tribute = tribute
        self.at = at
    }

    /// What to show: the translation with the emotes, or below what was written.
    public func parts(original: Bool) -> [ChatPart] {
        guard let translation else { return parts }
        if original { return parts + [.text("\n" + translation)] }
        return [.text(translation)] + parts.filter { if case .emote = $0 { true } else { false } }
    }

    public var text: String {
        parts.map { if case .text(let text) = $0 { text } else if case .emote(let name, _) = $0 { name } else { "" } }.joined()
    }
}

public enum ChatEvent: Sendable {
    case connected
    case message(ChatMessage)
    case heat(Int)
    /// A moderator removed one message.
    case remove(id: String)
    /// The connection dropped. It is retried after this many seconds.
    case waiting(seconds: Int, reason: String)
    /// This room has no chat to show. Nothing more follows.
    case unavailable(String)
}

/// Splits text on emote names or on a platform's own markup.
enum EmoteText {
    /// Third-party emotes are whole words.
    static func words(_ parts: [ChatPart], book: [String: URL]) -> [ChatPart] {
        guard !book.isEmpty else { return parts }
        return parts.flatMap { part -> [ChatPart] in
            guard case .text(let text) = part else { return [part] }
            var result = [ChatPart](), plain = ""
            for (index, word) in text.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                if index > 0 { plain += " " }
                if let url = book[String(word)] {
                    if !plain.isEmpty { result.append(.text(plain)); plain = "" }
                    result.append(.emote(name: String(word), url: url))
                } else { plain += word }
            }
            if !plain.isEmpty { result.append(.text(plain)) }
            return result
        }
    }

    /// Huya writes `/{dx`, with nothing to end it, beside `[大笑]`.
    static func huya(_ text: String, book: [String: URL]) -> [ChatPart] {
        var result = [ChatPart](), rest = text[...], plain = ""
        while let open = rest.range(of: "/{") {
            plain += rest[..<open.lowerBound]
            let letters = rest[open.upperBound...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
            // The longest known name wins, since other letters may follow at once.
            let found = stride(from: letters.count, to: 0, by: -1).lazy.map { "/{" + letters.prefix($0) }.first { book[$0] != nil }
            if let found, let url = book[found] {
                if !plain.isEmpty { result += brackets(plain, book: book); plain = "" }
                result.append(.emote(name: found, url: url))
                rest = rest[rest.index(open.lowerBound, offsetBy: found.count)...]
            } else { plain += "/{"; rest = rest[open.upperBound...] }
        }
        plain += rest
        return plain.isEmpty ? result : result + brackets(plain, book: book)
    }

    /// `[doge]`-style markers, where only names in `book` are pictures.
    static func brackets(_ text: String, book: [String: URL]) -> [ChatPart] {
        guard !book.isEmpty, text.contains("[") else { return [.text(text)] }
        var result = [ChatPart](), plain = "", rest = text[...]
        while let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]") {
            let name = String(rest[open...close])
            plain += rest[..<open]
            if let url = book[name] {
                if !plain.isEmpty { result.append(.text(plain)); plain = "" }
                result.append(.emote(name: name, url: url))
                rest = rest[rest.index(after: close)...]
            } else {
                plain += "["
                rest = rest[rest.index(after: open)...]
            }
        }
        plain += rest
        if !plain.isEmpty { result.append(.text(plain)) }
        return result
    }

    private static let kickMarkup = try! NSRegularExpression(pattern: #"\[emote:([0-9]{1,12}):([^\[\]:]{0,64})\]"#)

    static func kick(_ text: String) -> [ChatPart] {
        var result = [ChatPart](), last = text.startIndex
        for match in kickMarkup.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let id = Range(match.range(at: 1), in: text),
                  let name = Range(match.range(at: 2), in: text),
                  let url = URL(string: "https://files.kick.com/emotes/\(text[id])/fullsize") else { continue }
            if last < whole.lowerBound { result.append(.text(String(text[last..<whole.lowerBound]))) }
            result.append(.emote(name: String(text[name]), url: url))
            last = whole.upperBound
        }
        if last < text.endIndex { result.append(.text(String(text[last...]))) }
        return result
    }

    /// Twitch sends positions counted in Unicode scalars: `25:0-4,12-16/1902:6-10`.
    static func twitch(_ text: String, tag: String) -> [ChatPart] {
        var spots = [(Int, Int, String)]()
        for group in tag.split(separator: "/") {
            let pair = group.split(separator: ":", maxSplits: 1)
            guard pair.count == 2 else { continue }
            for range in pair[1].split(separator: ",") {
                let ends = range.split(separator: "-").compactMap { Int($0) }
                if ends.count == 2, ends[0] <= ends[1] { spots.append((ends[0], ends[1], String(pair[0]))) }
            }
        }
        guard !spots.isEmpty else { return text.isEmpty ? [] : [.text(text)] }
        let scalars = Array(text.unicodeScalars)
        func slice(_ from: Int, _ to: Int) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars[from..<to])
            return String(view)
        }
        var result = [ChatPart](), last = 0
        for (from, to, id) in spots.sorted(by: { $0.0 < $1.0 }) where from >= last && to < scalars.count {
            guard let url = URL(string: "https://static-cdn.jtvnw.net/emoticons/v2/\(HTTP.escape(id))/default/dark/2.0") else { continue }
            if last < from { result.append(.text(slice(last, from))) }
            result.append(.emote(name: slice(from, to + 1), url: url))
            last = to + 1
        }
        if last < scalars.count { result.append(.text(slice(last, scalars.count))) }
        return result
    }
}

public extension ChatPart {
    /// Reads a text the way a platform's chat does, for trying out how it looks.
    static func sample(_ text: String, on platform: Platform) async -> [ChatPart] {
        switch platform {
        case .huya: EmoteText.huya(text, book: EmoteBook.bundled["huya"] ?? [:])
        case .douyin: EmoteText.brackets(text, book: await EmoteBook.shared.douyinBook())
        case .kick: EmoteText.kick(text)
        default: EmoteText.brackets(text, book: EmoteBook.bundled["douyu"] ?? [:])
        }
    }
}
