import Foundation

/// The schedule of Douyu's match centre. It also names the streamers who may show a match.
public enum DouyuMatches {
    private static let base = "https://www.douyu.com/wgapi/live/match/matchcenter/"

    public static func list(from: Date) async throws -> [Match] {
        let answer = try await ask("matchCatesV2", [])
        let tabs = answer["data"]["match_cates"].list.compactMap { tab in tab["id"].int.map { (id: String($0), game: Matches.game(tab["tab_name"].string)) } }
        guard !tabs.isEmpty else { throw LiveError.unreadable("match_cates") }
        return try await withThrowingTaskGroup(of: [Match]?.self) { group in
            for tab in tabs {
                for (path, count) in [("matchlistForOngoing", "50"), ("matchlistForHistory", "20")] {
                    group.addTask { try? await read(ask(path, [("manage_id", tab.id), ("offset", "0"), ("limit", count)]), game: tab.game) }
                }
            }
            var all: [Match] = [], answered = false, seen = Set<String>()
            for try await part in group { if let part { answered = true; all += part } }
            guard answered else { throw LiveError.unreadable("matchlist") }
            return all.filter { $0.start >= from && seen.insert($0.id).inserted }
        }
    }

    private static func ask(_ path: String, _ query: [(String, String)]) async throws -> JSON {
        let answer = try await HTTP.json(base + path, query: query, headers: ["Referer": "https://www.douyu.com/pages/match-center"])
        guard answer["error"].int == 0 else { throw LiveError.refused(answer["msg"].string) }
        return answer
    }

    static func read(_ answer: JSON, game: Int?, now: Date = .now) -> [Match] {
        answer["data"]["list"].list.compactMap { item in
            let one = item["match_detail"]
            guard let id = one["id"].int, let start = one["game_start_time"].double, start > 0 else { return nil }
            let end = max(one["game_end_time"].double ?? 0, start), late = now.timeIntervalSince1970 - end > 3600
            // Whole days are kept free for things that go on all year. They are no matches with a beginning.
            guard end - start < 20 * 3600 else { return nil }
            let state: Match.State
            switch one["match_status"].int {
            case 2: state = .over
            // Nobody switched it off.
            case 1: state = late ? .over : .live
            default: if late { return nil }; state = .soon
            }
            let teams = item["teams"].list
            func side(_ which: String) -> Match.Side? {
                guard let number = one["\(which)_dy_team_id"].int, number > 0, let team = teams.first(where: { $0["id"].int == number }), !team["team_name"].string.isEmpty else { return nil }
                return Match.Side(name: team["team_name"].string, logo: team["team_icon"].url, score: one["\(which)_score"].int ?? 0)
            }
            let home = side("camp1"), away = side("camp2"), both = home != nil && away != nil
            func rooms(_ key: String) -> [RoomKey] { one[key].string.split(separator: ",").filter { Int($0) ?? 0 > 0 }.map { RoomKey(.douyu, String($0)) } }
            let event = item["league_info"]["match_name"].string, stage = one["match_title"].string, round = item["stage_info"]["stage_name"].string, main = rooms("match_rid")
            return Match(id: "d\(id)", event: event, stage: both ? stage : "", start: Date(timeIntervalSince1970: start), state: state, home: both ? home : nil, away: both ? away : nil,
                         title: stage.isEmpty ? event : round.isEmpty || stage.contains(round) ? stage : "\(stage) \(round)", rooms: main, casters: (rooms("sub_match_rids") + rooms("sec_match_rids")).filter { !main.contains($0) }, game: game)
        }
    }
}

extension Matches {
    /// Both lists as one, in which a match that is on both stands once and knows both rooms.
    public static func merge(_ first: [Match], _ second: [Match]) -> [Match] {
        var all = first
        for other in second {
            guard let index = all.firstIndex(where: { same($0, other) != nil }), let turned = same(all[index], other) else { all.append(other); continue }
            let one = all[index], newer = one.state == .soon && other.state != .soon
            let scores = turned ? (other.away?.score, other.home?.score) : (other.home?.score, other.away?.score)
            func side(_ old: Match.Side?, _ score: Int?) -> Match.Side? { old.map { newer ? Match.Side(name: $0.name, logo: $0.logo, score: score ?? $0.score, original: $0.original) : $0 } }
            all[index] = Match(id: one.id, event: one.event, stage: one.stage, start: one.start, state: newer ? other.state : one.state, home: side(one.home, scores.0), away: side(one.away, scores.1), title: one.title,
                               rooms: one.rooms + other.rooms.filter { room in !one.rooms.contains { $0.platform == room.platform } }, casters: one.casters + other.casters, game: one.game ?? other.game)
        }
        return all.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// Nil when they are two matches, otherwise whether the sides stand the other way round.
    static func same(_ one: Match, _ other: Match) -> Bool? {
        let apart = abs(one.start.timeIntervalSince(other.start))
        // A platform has only one entry for a match.
        guard apart <= 45 * 60, one.id.first != other.id.first else { return nil }
        if let game = one.game ?? game(of: one.event), let second = other.game, game != second { return nil }
        guard let home = one.home, let away = one.away, let first = other.home, let last = other.away else {
            guard one.home == nil, other.home == nil, apart <= 10 * 60 else { return nil }
            return CoStreams.events(one.event).contains { CoStreams.has(other.event, $0) } ? false : nil
        }
        guard home.known, away.known, first.known, last.known else { return nil }
        if alike(home.name, first.name), alike(away.name, last.name) { return false }
        return alike(home.name, last.name) && alike(away.name, first.name) ? true : nil
    }

    /// 西安WE is WE, but TES is not TE.
    private static func alike(_ one: String, _ other: String) -> Bool {
        let one = one.uppercased(), other = other.uppercased()
        return one == other || CoStreams.has(one, other) || CoStreams.has(other, one)
    }
}
