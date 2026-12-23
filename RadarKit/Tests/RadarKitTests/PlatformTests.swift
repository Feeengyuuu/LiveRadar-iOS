import Foundation
import Testing
@testable import RadarKit

@Suite struct PlatformTests {
    /// The place in the list names the web storage that holds a sign-in, so it must never change.
    @Test func olderPlatformsKeepTheirPlace() {
        #expect(Array(Platform.allCases.prefix(7)) == [.bilibili, .douyu, .huya, .douyin, .twitch, .kick, .youtube])
        #expect(Platform.allCases.allSatisfy { !$0.name.isEmpty && !$0.signInBenefit.isEmpty && $0.home.scheme == "https" && $0.signIn.url.scheme == "https" })
    }
    @Test func links() {
        let links = [("https://live.acfun.cn/live/36626547", RoomKey(.acfun, "36626547")), ("https://live.kuaishou.com/u/KPL704668133?x=1", RoomKey(.kuaishou, "KPL704668133")),
                     ("https://www.yy.com/54880976/54880976", RoomKey(.yy, "54880976")), ("https://www.yy.com/123/456", RoomKey(.yy, "123_456")),
                     ("看 https://www.tiktok.com/@Tv_Asahi_News/live 吧", RoomKey(.tiktok, "tv_asahi_news")), ("https://rumble.com/c/RTNews", RoomKey(.rumble, "RTNews")),
                     ("https://rumble.com/user/RealAmericasVoice", RoomKey(.rumble, "user_RealAmericasVoice")), ("https://rumble.com/v7i8vjy-watch-live.html", RoomKey(.rumble, "v7i8vjy")),
                     ("https://tv.cctv.com/live/cctv5/", RoomKey(.cctv, "cctv5")), ("https://www.miguvideo.com/p/live/641886683", RoomKey(.migu, "641886683"))]
        for (text, key) in links { #expect(RoomLink.parse(text) == key) }
        #expect(RoomLink.parse("https://www.tiktok.com/live") == nil && RoomLink.parse("https://rumble.com/browse/live") == nil && RoomLink.parse("https://www.yy.com/catalog/1") == nil)
    }
    @Test func pages() throws {
        #expect(try OfficialPage.address(.rumble, "user_A") == "https://rumble.com/user/A/live" && OfficialPage.address(.rumble, "v7i8vjy") == "https://rumble.com/v7i8vjy")
        #expect(throws: LiveError.notFound) { try OfficialPage.address(.cctv, "cctv99") }
        #expect(throws: LiveError.notFound) { try OfficialPage.address(.tiktok, "a/../b") }
        #expect(throws: (any Error).self) { try OfficialPage.address(.espn, "1") }
    }
    @Test func rumble() throws {
        func page(_ length: String) -> String { "<script type=application/ld+json>[{\"@type\":\"VideoObject\",\"name\":\"A &amp; B\",\"duration\":\"\(length)\",\"embedUrl\":\"https://rumble.com/embed/v7g2img/\"}]</script><div class=\"media-heading-name-wrapper\">\n\t<div class=\"media-heading-name truncate\">\n\t\tRT News\t\n</div>" }
        let live = try OfficialPage.rumble("RT", page("PT00H00M00S"))
        #expect(live.status.state == .live && live.status.title == "A & B" && live.status.name == "RT News" && live.player == "https://rumble.com/embed/v7g2img/")
        #expect(try OfficialPage.rumble("RT", page("PT01H02M00S")).status.state == .offline)
    }
    @Test func kuaishou() throws {
        func page(_ room: String) -> String { "<script>window.__INITIAL_STATE__={\"a\":undefined,\"liveroom\":{\"playList\":[\(room)]}};(function(){})()</script>" }
        let live = try OfficialPage.kuaishou("k", page(#"{"isLiving":true,"author":{"name":"骚白"},"liveStream":{"caption":"上分","watchingCount":"7.9万"},"gameInfo":{"name":"王者荣耀"}}"#))
        #expect(live.state == .live && live.name == "骚白" && live.heat == 79000 && live.category == "王者荣耀")
        #expect(throws: LiveError.refused("快手说查得太快，请过一会儿再看")) { try OfficialPage.kuaishou("k", page(#"{"isLiving":false,"author":{},"errorType":{"title":"请求过快，请稍后重试"}}"#)) }
    }
    @Test func yy() throws {
        #expect(try YY.status("1", JSON(text: #"{"resultCode":0,"data":null}"#)).state == .offline)
        #expect(try YY.playback(#"radar({"code":0,"hls":"https://sslproxy.yy.com:4443/a.m3u8?t=1"})"#).sources.first?.kind == .hls)
        #expect(throws: LiveError.offline) { try YY.playback(#"radar({"code":0,"video":""})"#) }
        #expect(throws: LiveError.notFound) { try YY.parts("abc") }
    }
}
