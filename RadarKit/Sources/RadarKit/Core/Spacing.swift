import Foundation

/// One set of spacing rules for all text. Chinese and Latin letters or digits that touch look crammed, so a gap goes between them.
public enum Spacing {
    /// Shares of the type size.
    public static let wide = 0.05, narrow = 0.035, gap = 0.2

    enum Kind { case wide, narrow, other }

    static func kind(_ character: Character) -> Kind {
        guard let value = character.unicodeScalars.first?.value else { return .other }
        switch value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x323AF: return .wide
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x370...0x52F: return .narrow
        default: return .other
        }
    }

    /// How much room to leave after each character, as a share of the type size.
    public static func after(_ text: String) -> [Double] {
        let kinds = text.map(kind)
        return kinds.indices.map { index in
            let here = kinds[index], next = index + 1 < kinds.count ? kinds[index + 1] : .other
            let base = here == .wide ? wide : narrow
            return (here == .wide && next == .narrow) || (here == .narrow && next == .wide) ? base + gap : base
        }
    }
}

public extension String {
    /// The same gap for text the system lays out: a thin space between Chinese and Latin letters or digits.
    var spaced: String {
        var out = "", last = Spacing.Kind.other
        for character in self {
            let now = Spacing.kind(character)
            if (last == .wide && now == .narrow) || (last == .narrow && now == .wide) { out.append("\u{2009}") }
            out.append(character)
            last = now
        }
        return out
    }
}
