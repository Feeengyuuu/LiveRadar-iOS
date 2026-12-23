import Foundation

public extension String {
    /// How a name is looked up from A to Z: 玩机器 is "wan ji qi", xQc is "xqc". Signs in front do not count.
    var spelling: String {
        let latin = (applyingTransform(.toLatin, reverse: false) ?? self).folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        return String(latin.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
    }
}

public extension Sequence<Streamer> {
    /// Whoever is live comes first. Within both parts it goes from A to Z, and names that do not begin with a letter come last.
    func fromAToZ(live: (Streamer) -> Bool) -> [Streamer] {
        map { one in
            let name = one.name.spelling
            return (one: one, away: live(one) ? 0 : 1, odd: name.first?.isLetter == true ? 0 : 1, name: name)
        }
        .sorted { ($0.away, $0.odd, $0.name, $0.one.id) < ($1.away, $1.odd, $1.name, $1.one.id) }
        .map(\.one)
    }
}
