import Foundation

/// One match of an esports tournament or of a sports league.
public struct Match: Identifiable, Sendable, Equatable {
    public enum State: Sendable { case soon, live, over }
    public enum Kind: Sendable { case esports, sport }
    public struct Side: Sendable, Equatable {
        public let name: String, logo: URL?, score: Int
        /// The name where it comes from, to be found by as well.
        public let original: String
        public init(name: String, logo: URL?, score: Int, original: String = "") { self.name = name; self.logo = logo; self.score = score; self.original = original }
        /// The place is there before it is known who takes it.
        public var known: Bool { !name.isEmpty && name != "待定" && name.uppercased() != "TBD" }
    }
    /// Begins with a letter for where it comes from.
    public let id: String
    public let kind: Kind
    public let event, stage: String
    public let start: Date
    /// False while only the day is fixed.
    public let timed: Bool
    public let state: State
    /// Missing for shows and draws, which have a title only.
    public let home, away: Side?
    public let title: String
    /// Where it is broadcast, one room on each platform.
    public let rooms: [RoomKey]
    /// Streamers whom the organiser lists as showing it too.
    public let casters: [RoomKey]
    /// A number from `Matches.game(_:)`, when the source tells.
    public let game: Int?
    /// For sports: the match's own page and the channels that carry it.
    public let page: URL?, channels: [String]
    public var room: RoomKey? { rooms.first }
    /// An esports result of 0 to 0 only means that nobody entered it.
    public var scored: Bool { state == .live || (state == .over && (kind == .sport || (home?.score ?? 0) + (away?.score ?? 0) > 0)) }

    public init(id: String, kind: Kind = .esports, event: String, stage: String, start: Date, timed: Bool = true, state: State, home: Side?, away: Side?, title: String,
                rooms: [RoomKey] = [], casters: [RoomKey] = [], game: Int? = nil, page: URL? = nil, channels: [String] = []) {
        (self.id, self.kind, self.event, self.stage, self.start, self.timed, self.state) = (id, kind, event, stage, start, timed, state)
        (self.home, self.away, self.title, self.rooms, self.casters, self.game, self.page, self.channels) = (home, away, title, rooms, casters, game, page, channels)
    }

    public func fits(_ words: String) -> Bool {
        let all = [event, stage, title, home?.name ?? "", away?.name ?? "", home?.original ?? "", away?.original ?? ""].joined(separator: " ")
        return words.split(separator: " ").allSatisfy { all.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
    }
}

/// Bilibili's public list of matches, with the rooms they are shown in.
public enum Matches {
    /// The games by the names people look for them with. The list itself only names the tournaments.
    static let games: [(id: Int, names: [String])] = [
        (2, ["英雄联盟", "lol", "撸啊撸"]), (3, ["王者荣耀", "王者", "农药"]), (4, ["dota2", "dota", "刀塔"]), (5, ["绝地求生", "pubg", "吃鸡"]), (6, ["炉石传说", "炉石"]),
        (7, ["csgo", "cs2", "cs", "反恐精英"]), (8, ["星际争霸2", "星际争霸", "星际"]), (9, ["守望先锋", "ow", "overwatch"]), (12, ["魔兽争霸3", "魔兽争霸", "war3"]), (14, ["穿越火线", "cf"]),
        (22, ["第五人格"]), (24, ["和平精英"]), (28, ["英雄联盟手游"]), (29, ["永劫无间"]), (39, ["apex", "apex英雄"]), (48, ["无畏契约", "valorant", "瓦罗兰特", "瓦"]), (55, ["金铲铲之战", "金铲铲"]),
        (56, ["街霸6", "街霸", "街头霸王"]), (62, ["彩虹六号", "r6"]), (63, ["无畏契约手游"]), (67, ["三角洲行动", "三角洲"])]

    public static func game(_ words: String) -> Int? {
        let word = words.lowercased().filter { !$0.isWhitespace }
        return games.first { $0.names.contains(word) }?.id ?? (word.count < 2 ? nil : games.first { $0.names[0].hasPrefix(word) }?.id)
    }

    /// The game a tournament is played in, as far as its name tells. Unlike a search it may stand anywhere in there.
    public static func game(of event: String) -> Int? {
        let leagues = [("KPL", 3), ("LPL", 2), ("LCK", 2), ("LEC", 2), ("LCS", 2), ("LDL", 2), ("IVL", 22), ("IVC", 22), ("PEL", 24), ("VCT", 48), ("OWCS", 9), ("ALGS", 39), ("DreamLeague", 4), ("IEM", 7)]
        // The longest name first: 英雄联盟手游 is not 英雄联盟.
        let named = games.flatMap { game in game.names.filter { $0.count > 2 }.map { ($0, game.id) } }.sorted { $0.0.count > $1.0.count }
        return (named.first { event.range(of: $0.0, options: .caseInsensitive) != nil } ?? leagues.first { event.contains($0.0) })?.1
    }

    /// Asks game by game which one has this match. Only for tournaments whose name does not tell.
    public static func findGame(of match: Match) async -> Int? {
        if let known = game(of: match.event) { return known }
        let first = [4, 7, 5, 2, 3, 12, 8]
        for id in first + games.map(\.id).filter({ !first.contains($0) }) {
            if Task.isCancelled { return nil }
            if let found = try? await list(from: match.start, to: match.start, game: id), found.contains(where: { $0.id == match.id }) { return id }
        }
        return nil
    }

    /// In order of their beginning. `game` is a number from `game(_:)`.
    public static func list(from: Date, to: Date, game: Int = 0) async throws -> [Match] {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(identifier: "Asia/Shanghai")
        day.dateFormat = "yyyy-MM-dd"
        let range = (day.string(from: from), day.string(from: to))
        func page(_ number: Int) async throws -> (all: [Match], total: Int) {
            let answer = try await HTTP.json("https://api.bilibili.com/x/esports/matchs/list",
                                             query: [("mid", "0"), ("gid", String(game)), ("tid", "0"), ("pn", String(number)), ("ps", "50"), ("contest_status", ""), ("stime", range.0), ("etime", range.1)],
                                             headers: ["Referer": "https://www.bilibili.com/v/game/match/schedule"])
            guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
            return (read(answer), answer["data"]["page"]["total"].int ?? 0)
        }
        let first = try await page(1), pages = min(6, (first.total + 49) / 50)
        var all = first.all
        if pages > 1 {
            try await withThrowingTaskGroup(of: [Match].self) { group in
                for number in 2...pages { group.addTask { try await page(number).all } }
                for try await more in group { all += more }
            }
        }
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    static func read(_ answer: JSON) -> [Match] {
        answer["data"]["list"].list.compactMap { item in
            guard let id = item["id"].int, let start = item["stime"].double, start > 0 else { return nil }
            func side(_ which: String) -> Match.Side? {
                let team = item["\(which)_team"], name = team["title"].string
                guard !name.isEmpty else { return nil }
                let logo = team["logo"].string
                return Match.Side(name: name, logo: logo.hasPrefix("/bfs/") ? URL(string: "https://i0.hdslb.com" + logo) : team["logo"].url, score: item["\(which)_score"].int ?? 0)
            }
            let special = item["special_name"].string, room = item["live_room"].int ?? 0
            let state: Match.State = switch item["contest_status"].int { case 2: .live; case 3: .over; default: .soon }
            return Match(id: "b\(id)", event: item["season"]["title"].string, stage: item["game_stage"].string, start: Date(timeIntervalSince1970: start), state: state,
                         home: side("home"), away: side("away"), title: special.isEmpty ? item["title"].string : special, rooms: room > 0 ? [RoomKey(.bilibili, String(room))] : [])
        }
    }
}
