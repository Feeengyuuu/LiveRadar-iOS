import Foundation

/// Someone who shows a match besides its own room.
public struct CoStream: Identifiable, Sendable, Equatable {
    public let room: RoomStatus
    /// The title names this match. Otherwise it only says that a match of this game is being watched.
    public let sure: Bool
    public var id: RoomKey { room.key }
}

/// Finds streamers who show a match, by what they write in their titles. No platform keeps a list of them.
public enum CoStreams {
    /// Where each platform lists a game. The keys are the numbers of `Matches.game(_:)`.
    static let places: [Int: [(Platform, String)]] = [
        2: [(.bilibili, "2/86"), (.douyu, "1"), (.huya, "1"), (.twitch, "21779")], 3: [(.bilibili, "3/35"), (.douyu, "181"), (.huya, "2336"), (.twitch, "497301")],
        4: [(.bilibili, "2/92"), (.douyu, "3"), (.huya, "7"), (.twitch, "29595")], 5: [(.twitch, "493057")],
        6: [(.bilibili, "2/91"), (.douyu, "2"), (.huya, "393"), (.twitch, "138585")], 7: [(.bilibili, "2/89"), (.douyu, "6"), (.huya, "862"), (.twitch, "32399")],
        8: [(.bilibili, "2/93"), (.douyu, "4"), (.huya, "5"), (.twitch, "490422")], 9: [(.bilibili, "2/87"), (.douyu, "148"), (.huya, "2174"), (.twitch, "515025")],
        12: [(.bilibili, "2/181"), (.douyu, "55"), (.huya, "4615"), (.twitch, "12924")], 14: [(.bilibili, "2/88"), (.douyu, "33"), (.huya, "4"), (.twitch, "27101")],
        22: [(.bilibili, "3/163"), (.douyu, "356"), (.huya, "3115")], 24: [(.bilibili, "3/256"), (.douyu, "350"), (.huya, "3203")],
        29: [(.bilibili, "2/666"), (.douyu, "1227"), (.huya, "6219"), (.twitch, "515474")], 39: [(.bilibili, "2/240"), (.douyu, "651"), (.huya, "5011"), (.twitch, "511224")],
        48: [(.bilibili, "2/329"), (.douyu, "1554"), (.huya, "5937"), (.twitch, "516575")], 56: [(.twitch, "55453844")], 62: [(.bilibili, "2/601"), (.douyu, "4275")],
        63: [(.bilibili, "3/984"), (.douyu, "4290")], 67: [(.bilibili, "2/878"), (.douyu, "4133"), (.huya, "9449"), (.twitch, "1282866981")]]

    /// Everyone who is live with this game now. A platform that does not answer is left out; nil when none did.
    public static func rooms(game: Int) async -> [RoomStatus]? {
        // Bilibili also has a place for tournaments of any game.
        let all = (places[game] ?? []) + [(.bilibili, "13/561")]
        return await withTaskGroup(of: [RoomStatus]?.self) { group in
            for (platform, id) in all {
                guard let area = Area(id: id, name: "赛事") else { continue }
                group.addTask { await soon { try? await Platforms.service(platform).browse(area, languages: []) } }
            }
            var found: [RoomStatus]?
            for await part in group { if let part { found = (found ?? []) + part } }
            return found
        }
    }

    /// One slow platform must not hold up the others.
    private static func soon(_ ask: @escaping @Sendable () async -> [RoomStatus]?) async -> [RoomStatus]? {
        await withTaskGroup(of: [RoomStatus]?.self) { group in
            group.addTask { await ask() }
            group.addTask { try? await Task.sleep(for: .seconds(6)); return nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// Those of the rooms that seem to show this match, the certain ones first.
    public static func pick(_ rooms: [RoomStatus], for match: Match) -> [CoStream] {
        let names = words(match)
        var seen = Set<RoomKey>()
        seen.formUnion(match.rooms)
        let listed = Set(match.casters)
        return rooms.compactMap { room in
            guard room.state == .live, !old.contains(where: room.title.contains) else { return nil }
            let sure = listed.contains(room.key) || names.contains { has(room.title, $0) } || events(match.event).contains { has(room.name, $0) }
            guard sure || watching.contains(where: room.title.contains), seen.insert(room.key).inserted else { return nil }
            return CoStream(room: room, sure: sure)
        }.sorted { ($0.sure ? 1 : 0, $0.room.heat ?? 0) > ($1.sure ? 1 : 0, $1.room.heat ?? 0) }
    }

    /// Who to put side by side: the match's own picture first, one is enough, then the largest rooms that surely show it. Empty when that is not at least two.
    public static func party(_ match: Match, own: [RoomKey: RoomStatus], others: [CoStream]) -> [RoomStatus] {
        let official = match.rooms.compactMap { own[$0] }.filter { $0.state == .live && $0.key.platform.joins }
        let list = Array((official.prefix(1) + others.filter { $0.sure && $0.room.key.platform.joins }.map(\.room)).prefix(Mosaic.most))
        return list.count > 1 ? list : []
    }

    private static let old = ["重播", "回放", "录播", "回顾", "录像", "预告", "集锦", "恭喜", "轮播", "RERUN", "Rerun", "REPLAY"]
    private static let watching = ["看比赛", "看看比赛", "看会比赛", "解说比赛", "比赛解说", "二路", "陪看", "watch party", "Watch Party", "WATCH PARTY", "watchparty", "co-stream", "costream", "CO-STREAM"]

    static func words(_ match: Match) -> [String] {
        [match.home, match.away].compactMap { $0 }.filter(\.known).flatMap { [$0.name] + short($0.name) } + events(match.event)
    }

    /// Letters inside a longer name, such as the WE of 西安WE.
    private static func short(_ name: String) -> [String] {
        guard name.contains(where: { !$0.isASCII }) else { return [] }
        return name.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init).filter { $0.count >= 2 && $0.contains(where: \.isLetter) }
    }

    /// What people call a tournament: its letters, and its name without the year, the season and the game.
    static func events(_ event: String) -> [String] {
        let common = Set(["春季赛", "夏季赛", "秋季赛", "冬季赛", "总决赛", "常规赛", "季后赛", "公开赛", "邀请赛", "联赛", "世界赛", "预选赛"])
        var rest = event.replacingOccurrences(of: #"(19|20)\d\d(年)?|第.{1,3}(赛季|届|季)|\b?S\d+$"#, with: " ", options: .regularExpression)
        for name in Matches.games.flatMap(\.names) where name.count > 2 { rest = rest.replacingOccurrences(of: name, with: " ", options: .caseInsensitive) }
        let letters = rest.split { !($0.isASCII && $0.isLetter) }.map(String.init).filter { $0.count >= 3 }
        let signs = rest.split { $0.isASCII }.map(String.init).filter { $0.count >= 3 && !common.contains($0) }
        return letters + signs
    }

    /// Letters have to stand alone, and short ones in capitals: "we" is not the team WE.
    static func has(_ text: String, _ word: String) -> Bool {
        guard word.allSatisfy(\.isASCII) else { return text.range(of: word, options: [.caseInsensitive, .widthInsensitive]) != nil }
        let pattern = "(?<![A-Za-z0-9])\(NSRegularExpression.escapedPattern(for: word))(?![A-Za-z0-9])"
        return text.range(of: pattern, options: word.count < 4 ? .regularExpression : [.regularExpression, .caseInsensitive]) != nil
    }
}
