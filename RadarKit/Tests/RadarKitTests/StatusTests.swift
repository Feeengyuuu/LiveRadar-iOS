import Foundation
import Testing
@testable import RadarKit

@Suite struct StatusTests {
    @Test func bilibiliShowsWhatIsOn() throws {
        let room = try JSON(text: #"{"cover":"https://a.example/chosen.jpg","background":""}"#)
        let owner = try JSON(text: #"{"keyframe":"https://a.example/now.jpg","cover_from_user":"https://a.example/user.jpg"}"#)
        let quiet = try JSON(text: #"{"keyframe":""}"#)
        #expect(Bilibili.cover(.live, room, owner)?.lastPathComponent == "now.jpg")
        #expect(Bilibili.cover(.offline, room, owner)?.lastPathComponent == "chosen.jpg")
        #expect(Bilibili.cover(.live, room, quiet)?.lastPathComponent == "chosen.jpg")
        #expect(Bilibili.cover(.live, room, nil)?.lastPathComponent == "chosen.jpg")
    }

    @Test func douyinAsksTwiceButNotForMissingRooms() async throws {
        var asked = [Bool]()
        let answer = try await Douyin.twice { again in
            asked.append(again)
            guard again else { throw LiveError.refused("") }
            return 7
        }
        #expect(answer == 7 && asked == [false, true])
        asked = []
        await #expect(throws: LiveError.notFound) { try await Douyin.twice { again in asked.append(again); throw LiveError.notFound } }
        #expect(asked == [false])
    }

    @Test func visitorsLeaveTheSignInOut() async throws {
        Accounts.use(Account(.twitch, cookies: ["a": "b"]), for: .twitch)
        defer { Accounts.use(nil, for: .twitch) }
        #expect(Accounts.headers(.twitch, [:])["Cookie"] == "a=b")
        #expect(await Accounts.asVisitor { Accounts.headers(.twitch, [:])["Cookie"] } == nil)
    }

    @Test func liveFirstThenFromAToZ() {
        #expect("玩机器".spelling == "wan ji qi")
        #expect("⭐ xQc".spelling == "xqc")
        let names = ["玩机器", "6号主播", "zard1991", "电棍", "Asmongold", "摸鱼奎恩", "勇哥"]
        let list = names.map { Streamer(platform: "douyu", roomId: $0, name: $0) }
        #expect(list.fromAToZ { _ in false }.map(\.name) == ["Asmongold", "电棍", "摸鱼奎恩", "玩机器", "勇哥", "zard1991", "6号主播"])
        #expect(list.fromAToZ { ["zard1991", "勇哥"].contains($0.name) }.map(\.name) == ["勇哥", "zard1991", "Asmongold", "电棍", "摸鱼奎恩", "玩机器", "6号主播"])
    }
}
