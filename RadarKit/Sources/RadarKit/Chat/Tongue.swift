import Foundation
import NaturalLanguage

/// Which language a comment is written in, if it says anything that could be translated.
public enum Tongue {
    private static let known: [NLLanguage] = [.english, .spanish, .portuguese, .french, .german, .italian, .russian, .ukrainian, .polish, .turkish, .dutch, .indonesian, .vietnamese, .thai, .arabic, .hindi]

    /// The words alone: no names that are called, no addresses.
    public static func words(_ message: ChatMessage) -> String {
        let text = message.parts.map { if case .text(let text) = $0 { text } else { " " } }.joined()
        return text.replacingOccurrences(of: #"(https?://\S+|@\S+)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// `expected` is what is usual in the room; short comments are taken for that.
    public static func of(_ words: String, expected: String) -> String? {
        var kana = 0, hangul = 0, han = 0, letters = 0
        for one in words.unicodeScalars {
            switch one.value {
            case 0x3041...0x30FF: kana += 1
            case 0xAC00...0xD7A3: hangul += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: han += 1
            default: if one.properties.isAlphabetic { letters += 1 }
            }
        }
        if hangul > 1, hangul >= kana { return "ko" }
        if kana > 1 { return "ja" }
        if han > 0 { return expected == "ja" && han > 1 ? "ja" : "zh-Hans" }
        guard letters > 2 else { return nil }
        let each = words.split(separator: " ").filter { $0.contains(where: \.isLetter) }
        // One word alone is mostly a cheer or the name of an emote: KEKW, peepoPhoto, lol.
        if each.count == 1 {
            let one = each[0].filter(\.isLetter)
            guard one.count > 4, one.dropFirst().allSatisfy(\.isLowercase) else { return nil }
        }
        // The same thing over and over is a cheer as well.
        if each.count > 1, Set(each).count == 1 { return nil }
        let guess = NLLanguageRecognizer()
        guess.languageConstraints = known
        // A language without a hint would count as impossible.
        var hints = Dictionary(uniqueKeysWithValues: known.map { ($0, 0.05) })
        hints[.english] = 0.2
        hints[NLLanguage(rawValue: expected)] = 0.4
        guess.languageHints = hints
        guess.processString(words)
        guard let best = guess.languageHypotheses(withMaximum: 1).first else { return nil }
        return best.value > 0.55 ? best.key.rawValue : known.contains(NLLanguage(rawValue: expected)) ? expected : nil
    }
}
