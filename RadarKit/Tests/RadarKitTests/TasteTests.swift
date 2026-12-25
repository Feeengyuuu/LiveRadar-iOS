import Foundation
import Testing
@testable import RadarKit

@Suite struct TasteTests {
    private func one(_ platform: Platform, _ id: String, star: Bool = false) -> Streamer {
        var one = Streamer(RoomKey(platform, id), name: id)
        one.favourite = star
        return one
    }
    private func room(_ platform: Platform, _ id: String, _ area: (String, String), name: String? = nil, state: LiveState = .live, language: String? = nil) -> RoomStatus {
        RoomStatus(key: RoomKey(platform, id), state: state, name: name ?? id, language: language, area: Area(id: area.0, name: area.1))
    }

    @Test func learnsFromWhoIsFollowed() {
        let list = [one(.douyu, "1"), one(.twitch, "a"), one(.bilibili, "2", star: true), one(.douyin, "3"), one(.douyu, "4")]
        let status = Dictionary(uniqueKeysWithValues: zip(list, [
            room(.douyu, "1", ("3", "DOTA2")), room(.twitch, "a", ("29595", "Dota 2"), state: .offline, language: "EN"), room(.bilibili, "2", ("6/236", "主机游戏")),
            RoomStatus(key: RoomKey(.douyin, "3"), state: .live, name: "3"), room(.douyu, "4", ("3", "DOTA2"))]).map { ($0.id, $1) })
        let all = Taste.interests(list, status)
        #expect(all.map(\.name) == ["DOTA2", "主机游戏"] && all.map(\.weight) == [3, 3])
        #expect(all[0].places.map(\.platform) == [.douyu, .twitch] && all[0].from.count == 3)
        #expect(Taste.languages(list, status) == ["en"])
    }

    @Test func leavesOutWhoIsKnown() throws {
        let list = [one(.douyu, "9999"), one(.douyu, "5"), one(.twitch, "a")], dota = ("3", "DOTA2")
        let status = Dictionary(uniqueKeysWithValues: zip(list, [room(.douyu, "9999", dota), room(.douyu, "5", dota), room(.twitch, "a", ("29595", "Dota 2"))]).map { ($0.id, $1) })
        let interest = try #require(Taste.interests(list, status).first)
        let found: [Platform: [RoomStatus]] = [
            .douyu: [room(.douyu, "9999", dota), room(.douyu, "11", dota), room(.douyu, "12", dota, state: .replay), room(.douyu, "13", dota), room(.douyu, "14", dota), room(.douyu, "11", dota)],
            .twitch: [room(.twitch, "A", ("29595", "Dota 2")), room(.twitch, "b", ("29595", "Dota 2")), room(.twitch, "c", ("29595", "Dota 2"), name: "9999"), room(.twitch, "d", ("1", "Chess"))]]
        // Two of the three come from Douyu, so it goes first twice.
        #expect(Taste.pick(interest, found, followed: list, hidden: ["douyu|13"]).map(\.key.id) == ["11", "14", "b"])
    }

    @Test func readsTheLists() throws {
        let area = try #require(Area(id: "3", name: "DOTA2"))
        let douyu = Douyu.listed(try JSON(text: #"{"type":1,"rid":74960,"rn":"【重播】决赛","nn":"A&amp;B","av":"avatar_v3/x","ol":7,"rs16":"https://a.example/c.jpg"}"#), area)
        #expect(douyu.key.id == "74960" && douyu.state == .replay && douyu.name == "A&B" && douyu.avatar?.absoluteString == "https://apic.douyucdn.cn/upload/avatar_v3/x_middle.jpg")
        let bilibili = Bilibili.listed(try JSON(text: #"{"roomid":5,"uname":"n","title":"t","online":9,"system_cover":"https://a.example/now.jpg","user_cover":"https://a.example/user.jpg"}"#), area)
        #expect(bilibili.cover?.lastPathComponent == "now.jpg" && bilibili.heat == 9)
        #expect(Twitch.listed(try JSON(text: #"{"viewersCount":3}"#)) == nil)
        let kick = Kick.listed(try JSON(text: #"{"channel":{"slug":"s","username":"S"},"viewer_count":4,"start_time":"2026-12-23T13:01:11Z"}"#), area)
        #expect(kick.key.id == "s" && kick.heat == 4 && kick.startedAt != nil)
        // A live channel comes without a picture, so its address is made from the number.
        let room = Kick.status("s", try JSON(text: #"{"id":7,"livestream":{"is_live":true,"thumbnail":null},"offline_banner_image":{"src":"https://a.example/off.jpg"}}"#))
        #expect(room.cover?.absoluteString.hasPrefix("https://web.kick.com/api/v1/channels/7/thumbnail.jpeg?height=720#") == true)
        #expect(Kick.status("s", try JSON(text: #"{"id":7,"livestream":null,"offline_banner_image":{"src":"https://a.example/off.jpg"}}"#)).cover?.lastPathComponent == "off.jpg")
        #expect(Area(id: "0", name: "x") == nil && Area(id: "1", name: "") == nil)
    }
}
