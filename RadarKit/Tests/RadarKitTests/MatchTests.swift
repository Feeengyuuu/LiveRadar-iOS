import Foundation
import Testing
@testable import RadarKit

@Suite struct MatchTests {
    @Test func reading() throws {
        let one = try #require(Matches.read(JSON(text: #"{"data":{"list":[{"id":5,"game_stage":"小组赛","stime":1798185600,"home_score":2,"away_score":1,"live_room":21144080,"contest_status":2,"special_name":"","title":"小组赛","season":{"title":"2027KPL春季赛"},"home_team":{"title":"西安WE","logo":"/bfs/legacy/a.png"},"away_team":{"title":"待定","logo":""}},{"id":6}]}}"#)).first)
        #expect(one.state == .live && one.room == RoomKey(.bilibili, "21144080") && one.home?.score == 2 && one.home?.logo?.absoluteString == "https://i0.hdslb.com/bfs/legacy/a.png" && one.away?.known == false)
        #expect(one.fits("kpl we") && one.fits("西安") && !one.fits("lpl"))
    }
    @Test func costreams() {
        func room(_ id: String, _ title: String, _ name: String = "某人", _ state: LiveState = .live, heat: Int = 1) -> RoomStatus { RoomStatus(key: RoomKey(.douyu, id), state: state, name: name, title: title, heat: heat) }
        func side(_ name: String) -> Match.Side { Match.Side(name: name, logo: nil, score: 0) }
        let one = Match(id: "b1", event: "2027KPL春季赛", stage: "", start: .now, state: .live, home: side("西安WE"), away: side("待定"), title: "", rooms: [RoomKey(.bilibili, "9")], casters: [RoomKey(.douyu, "8")])
        let rooms = [room("1", "看看比赛打打imba"), room("2", "解说KPL第一周"), room("3", "WE加油！", heat: 5), room("4", "we are back"), room("5", "【重播】KPL决赛"), room("6", "KPL", "甲", .replay),
                     room("7", "巅峰赛", "西安WE小明"), room("8", "春季赛上分"), room("2", "解说KPL第一周")]
        let found = CoStreams.pick(rooms, for: one)
        #expect(found.map(\.room.key.id) == ["3", "2", "8", "1"] && found.map(\.sure) == [true, true, true, false])
        let official = RoomKey(.bilibili, "9"), on = RoomStatus(key: official, state: .live, name: "官方")
        #expect(CoStreams.party(one, own: [official: on], others: found).map(\.key.id) == ["9", "3", "2", "8"])
        #expect(CoStreams.party(one, own: [:], others: found).map(\.key.id) == ["3", "2", "8"] && CoStreams.party(one, own: [official: on], others: []).isEmpty)
        #expect(CoStreams.events("ESL中国区挑战赛 S4") == ["ESL", "中国区挑战赛"] && CoStreams.events("2026王者荣耀世界冠军杯") == ["世界冠军杯"] && CoStreams.events("师徒杯S4") == ["师徒杯"])
        #expect(Matches.game(of: "2026英雄联盟手游超级联赛") == 28 && Matches.game(of: "2027KPL春季赛") == 3 && Matches.game(of: "师徒杯S4") == nil)
        #expect(CoStreams.has("NAVI vs TyLoo", "TYLOO") && !CoStreams.has("TETE", "TE") && !CoStreams.has("te", "TE"))
    }
    @Test func douyu() throws {
        func entry(_ id: Int, _ status: Int, _ start: Int, _ hours: Int, teams: Bool = true) -> String {
            #"{"league_info":{"match_name":"鱼姚妹JOR"},"teams":"# + (teams ? #"[{"id":8,"team_name":"乙","team_icon":""},{"id":7,"team_name":"甲","team_icon":"https://a/b.png"}]"# : "[]")
                + #","match_detail":{"id":\#(id),"camp1_dy_team_id":\#(teams ? 7 : 0),"camp2_dy_team_id":\#(teams ? 8 : 0),"camp1_score":1,"camp2_score":0,"match_status":\#(status),"game_start_time":\#(start),"game_end_time":\#(start + hours * 3600),"match_title":"小组赛","match_rid":5,"sub_match_rids":"5,6,,x","sec_match_rids":""}}"#
        }
        let at = 1_798_106_400, json = #"{"data":{"list":["# + [entry(1, 1, at, 2), entry(2, 1, at - 86400, 2), entry(3, 0, at - 86400, 2), entry(4, 1, at, 24), entry(5, 0, at + 60, 2, teams: false)].joined(separator: ",") + "]}}"
        let all = DouyuMatches.read(try JSON(text: json), game: 7, now: Date(timeIntervalSince1970: Double(at) + 600))
        #expect(all.map(\.id) == ["d1", "d2", "d5"] && all.map(\.state) == [.live, .over, .soon])
        #expect(all[0].home?.name == "甲" && all[0].home?.score == 1 && all[0].away?.name == "乙" && all[0].rooms == [RoomKey(.douyu, "5")] && all[0].casters == [RoomKey(.douyu, "6")] && all[0].game == 7)
        #expect(all[2].home == nil && all[2].title == "小组赛")
    }
    @Test func merging() {
        let at = Date(timeIntervalSince1970: 1_798_106_400)
        func one(_ id: String, _ event: String, _ home: String, _ away: String, _ minutes: Double = 0, _ state: Match.State = .soon, _ scores: (Int, Int) = (0, 0), game: Int? = nil) -> Match {
            Match(id: id, event: event, stage: "", start: at + minutes * 60, state: state, home: .init(name: home, logo: nil, score: scores.0), away: .init(name: away, logo: nil, score: scores.1), title: "",
                  rooms: [RoomKey(id.hasPrefix("b") ? .bilibili : .douyu, id)], game: game)
        }
        // The other way round, a little later, already running.
        let both = Matches.merge([one("b1", "2027KPL春季赛", "西安WE", "GBS")], [one("d1", "KPL", "gbs", "WE", 14, .live, (2, 1), game: 3)])
        #expect(both.count == 1 && both[0].state == .live && both[0].home?.score == 1 && both[0].away?.score == 2 && both[0].rooms.map(\.platform) == [.bilibili, .douyu] && both[0].game == 3)
        #expect(Matches.merge([one("b1", "KPL", "TE", "GBS")], [one("d1", "KPL", "TES", "GBS", game: 3)]).count == 2)
        #expect(Matches.merge([one("b1", "KPL", "WE", "GBS")], [one("d1", "KPL", "WE", "GBS", 60, game: 3)]).count == 2)
        #expect(Matches.merge([one("b1", "KPL", "WE", "GBS")], [one("d1", "LPL", "WE", "GBS", game: 2)]).count == 2)
        #expect(Matches.merge([], [one("d1", "KPL", "WE", "GBS"), one("d2", "KPL", "WE", "GBS")]).count == 2)
    }
    @Test func sports() throws {
        let json = #"{"leagues":[{"calendar":["2026-12-21T08:00Z","2026-12-22T08:00Z","2026-12-23T08:00Z","2026-12-25T08:00Z","2027-03-01T08:00Z"]}],"events":[{"id":"4","date":"2026-12-24T00:00Z","name":"A at B","status":{"type":{"name":"STATUS_IN_PROGRESS","state":"in","shortDetail":"5:12 - 3rd"}},"links":[{"href":"https://www.espn.com/nba/game/_/gameId/4"}],"competitions":[{"timeValid":false,"broadcasts":[{"market":"home","names":["KSBI"]},{"market":"national","names":["NBC","Peacock"]}],"competitors":[{"homeAway":"home","score":"88","team":{"displayName":"Los Angeles Lakers","abbreviation":"LAL","logo":"https://a.espncdn.com/x.png"}},{"homeAway":"away","score":"90","team":{"displayName":"Nobody Town"}}]}]}]}"#
        let answer = try JSON(text: json), one = try #require(Sports.read(answer, Sports.leagues[0]).first), now = try #require(Sports.date("2026-12-23T16:00Z"))
        #expect(one.state == .live && one.home?.name == "湖人" && one.home?.score == 88 && one.away?.name == "Nobody Town" && one.channels == ["NBC", "Peacock", "KSBI"] && !one.timed && one.stage == "5:12 - 3rd")
        #expect(one.fits("lakers nba") && one.fits("湖人") && one.page?.host() == "www.espn.com" && one.start == Sports.date("2026-12-24T00:00Z"))
        #expect(Sports.days(answer, from: now - 5 * 86400, to: now + 14 * 86400, now: now) == ["20261222", "20261223", "20261225"])
    }
    @Test func starters() { #expect(Taste.starters.map(\.name) == ["英雄联盟", "CS2", "王者荣耀", "无畏契约", "三角洲行动"] && Taste.starters.allSatisfy { $0.places.count >= 3 && $0.from.isEmpty }) }
    @Test func games() { #expect(Matches.game("王者") == 3 && Matches.game("LOL") == 2 && Matches.game("无畏") == 48 && Matches.game("WBG") == nil && Matches.game("c") == nil) }
}

@Suite struct WatchLogTests {
    let calendar: Calendar = { var one = Calendar(identifier: .gregorian); one.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return one }()
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }

    @Test func adding() throws {
        var log = WatchLog()
        log.add(RoomKey(.douyu, "1"), name: "甲", avatar: nil, kind: "游戏", from: at(20, 23, 30), to: at(21, 0, 30))
        log.add(RoomKey(.douyu, "1"), name: "", avatar: nil, kind: "游戏", from: at(21, 0, 30), to: at(21, 0, 40))
        log.add(RoomKey(.twitch, "a"), name: "乙", avatar: nil, kind: "", from: at(23, 10), to: at(23, 10, 20))
        log.add(RoomKey(.twitch, "a"), name: "乙", avatar: nil, kind: "", from: at(23, 11), to: at(23, 10))
        #expect(log.pieces.count == 3 && log.rooms["douyu|1"]?.name == "甲")
        let all = log.summary(days: nil, now: at(23, 12), calendar: calendar)
        #expect(all.total == 5400 && all.days.map(\.seconds) == [1800, 2400, 0, 1200] && all.active == 3)
        #expect(all.platforms.map(\.id) == [.douyu, .twitch] && all.kinds.map(\.id) == ["游戏", "其他"] && all.longest?.id == at(21, 0))
        // 20 December 2026 is a Sunday, and the week begins on Monday.
        #expect(all.week[6][23] == 1800 && all.week[0][0] == 2400 && all.peak.map { [$0.day, $0.hour] } == [0, 0])
        let two = log.summary(days: 2, now: at(23, 12), calendar: calendar)
        #expect(two.total == 1200 && two.days.count == 2)
        // The record began later than the stretch asked for.
        #expect(log.summary(days: 30, now: at(23, 12), calendar: calendar).days.count == 4)
        #expect(try JSONDecoder().decode(WatchLog.self, from: JSONEncoder().encode(log)) == log)
        #expect(WatchLog().summary(days: 7).days.isEmpty)
    }
}
