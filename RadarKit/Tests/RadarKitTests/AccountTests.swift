import Foundation
import Testing
@testable import RadarKit

@Suite(.serialized) struct AccountTests {
    @Test func cookiesGoOnlyToTheirPlatform() {
        Accounts.use(Account(.douyin, cookies: ["b": "2", "a": "1"]), for: .douyin)
        defer { Accounts.use(nil, for: .douyin) }
        #expect(Accounts.headers(.douyin, ["Cookie": "x=0"])["Cookie"] == "x=0; a=1; b=2")
        #expect(Accounts.headers(.huya, ["R": "1"]) == ["R": "1"])
    }

    @Test func twitchReplies() {
        #expect(TwitchSender.reply("@badges= :tmi.twitch.tv USERSTATE #abc", channel: "abc") == .joined)
        #expect(TwitchSender.reply(":tmi.twitch.tv NOTICE * :Login authentication failed", channel: "abc") == .refused("登录已失效"))
        #expect(TwitchSender.reply("@msg-id=msg_followersonly :tmi.twitch.tv NOTICE #abc :Followers only", channel: "abc") == .refused("Followers only"))
        #expect(TwitchSender.reply(":a!a@a PRIVMSG #abc :NOTICE me", channel: "abc") == .other)
    }

    @Test func everyPlatformHasASecurePage() {
        for platform in Platform.allCases {
            #expect(platform.signIn.url.scheme == "https" && !platform.signIn.sites.isEmpty)
            // Without a known proof the person says when it is done, which only does where nothing but the platform's own page uses the sign-in.
            #expect(!platform.signIn.proof.isEmpty || platform.isOfficialPage || !platform.hasRooms || platform == .yy)
        }
    }

    @Test func namesAndPictures() throws {
        var huya = Account(.huya, cookies: [:])
        AccountService.readHuya(#"{"isLogined":true,"userName":"hy_1","uid":7,"userNick":"虎牙的我","userLogo":"//huyaimg.msstatic.com/a.jpg"}"#, &huya)
        #expect(huya.name == "虎牙的我")
        #expect(huya.avatar?.absoluteString == "https://huyaimg.msstatic.com/a.jpg")
        AccountService.readHuya(#"{"isLogined":false,"userNick":"","userLogo":""}"#, &huya)
        #expect(huya.name == "虎牙的我")

        var tube = Account(.youtube, cookies: [:])
        AccountService.readYouTube(")]}'\n" + #"{"data":{"actions":[{"contents":[{"accountItem":{"accountName":{"simpleText":"Other"},"isSelected":false}},{"accountItem":{"accountName":{"simpleText":"Me"},"isSelected":true,"accountPhoto":{"thumbnails":[{"url":"https://yt3.example/s48"},{"url":"https://yt3.example/s88"}]}}}]}]}}"#, &tube)
        #expect(tube.name == "Me")
        #expect(tube.avatar?.absoluteString == "https://yt3.example/s88")
        AccountService.readYouTube("<html>sign in</html>", &tube)
        #expect(tube.name == "Me")

        var douyin = Account(.douyin, cookies: [:])
        AccountService.readDouyin(try JSON(text: #"{"error_code":13,"name":"account_info_error","user_id":0}"#), &douyin)
        #expect(douyin.name.isEmpty && douyin.userID.isEmpty)
        AccountService.readDouyin(try JSON(text: #"{"id_str":"9","nickname":"抖音的我","avatar_thumb":{"url_list":["https://p3.example/a.webp"]}}"#), &douyin)
        #expect(douyin.name == "抖音的我" && douyin.userID == "9")
        #expect(douyin.avatar?.absoluteString == "https://p3.example/a.webp")
    }
    @Test func sendingNeedsAnAccount() async {
        Accounts.use(nil, for: .kick)
        await #expect(throws: LiveError.self) { try await AccountService.send("hi", to: RoomKey(.kick, "a")) }
    }

    // MARK: sending

    @Test func huyaWordsAndReplies() throws {
        let me = Account(.huya, cookies: ["yyuid": "77", "udb_biztoken": "t", "guid": "g"])
        let hello = try Tars.read(Huya.hello(77, me)), who = try Tars.read(hello[1].bytes)
        #expect(hello[0].int == 10 && who[0].int == 77 && who[2].text == me.header && who[3].text == "g")
        let sent = try Tars.read(Huya.words("你好", channel: 5, sub: 6, host: 7, me: 77, me)), whole = sent[1].bytes
        #expect(sent[0].int == 3 && sent[6].text == md5(whole) && Array(whole.prefix(4)) == [0, 0, UInt8(whole.count >> 8), UInt8(whole.count & 255)])
        let packet = try Tars.read(Array(whole.dropFirst(4)))
        #expect(packet[5].text == "liveui" && packet[6].text == "sendMessage")
        guard case .map(let parts) = try Tars.read(packet[7].bytes)[0] else { Issue.record("no map"); return }
        let ask = try Tars.read(parts[0].1.bytes)[0]
        #expect(ask[0][0].int == 77 && ask[1].int == 5 && ask[2].int == 6 && ask[3].text == "你好" && ask[8].int == 7 && ask[6][0].int == -1)

        func verdict(_ code: Int64) -> [UInt8] { Tars.write([(0, .int(11)), (1, .bytes(Tars.write([(0, .int(code))])))]) }
        #expect(try Huya.reply(verdict(0)) == .known && Huya.reply(verdict(2)) == .unknown)
        func answer(_ code: Int64, _ note: String) -> [UInt8] {
            let body = Tars.write([(0, .record([0: .int(code), 2: .text(note)]))])
            let packet = Tars.write([(6, .text("sendMessage")), (7, .bytes(Tars.write([(0, .map([(.text("tRsp"), .bytes(body))]))])))])
            return Tars.write([(0, .int(4)), (1, .bytes([0, 0, 0, 0] + packet))])
        }
        #expect(try Huya.reply(answer(0, "")) == .sent && Huya.reply(answer(905, "")) == .refused("虎牙要求先绑定手机号才能发弹幕") && Huya.reply(answer(3, "发得太快")) == .refused("发得太快"))
        #expect(try Huya.reply(Tars.write([(0, .int(7))])) == .other)
    }

    @Test func youTubeDeskAndReplies() throws {
        #expect(YouTube.proof("abc", at: 1) == "SAPISIDHASH 1_" + sha1("1 abc https://www.youtube.com"))
        let start = #"{"INNERTUBE_API_KEY":"K","INNERTUBE_CLIENT_VERSION":"2.1","SESSION_INDEX":"1","LOGGED_IN":"#
        let desk = try YouTube.desk(start + #"true} {"sendLiveChatMessageEndpoint":{"params":"Q2k%3D","clientIdPrefix":"x"}}"#)
        #expect(desk.key == "K" && desk.version == "2.1" && desk.ticket == "Q2k%3D" && desk.seat == "1" && desk.channel == nil)
        #expect(throws: LiveError.refused("登录已失效")) { try YouTube.desk(start + "false}") }
        #expect(throws: LiveError.refused("这个聊天室现在不能发言：Subscribers-only mode")) { try YouTube.desk(start + #"true} {"liveChatRestrictedParticipationRenderer":{"message":{"runs":[{"text":"Subscribers-only mode"}]}}}"#) }
        #expect(YouTube.refusal(try JSON(text: #"{"actions":[{"addChatItemAction":{"item":{"liveChatTextMessageRenderer":{"id":"a"}}}}]}"#)) == nil)
        #expect(YouTube.refusal(try JSON(text: #"{"errorMessage":{"liveChatTextActionsErrorMessageRenderer":{"errorText":{"runs":[{"text":"Slow mode"}]}}}}"#)) == "Slow mode")
        #expect(YouTube.refusal(try JSON(text: "{}")) != nil)
    }

    @Test func everyPlatformKnowsWhereToWrite() {
        #expect(Platform.allCases.allSatisfy { !($0.canSend && $0.writesOnSite) })
        #expect(Platform.douyu.page(of: "57321")?.absoluteString == "https://www.douyu.com/57321")
        #expect(Platform.tiktok.page(of: "abc")?.absoluteString == "https://www.tiktok.com/@abc/live" && Platform.douyin.page(of: "a/../b")?.path() == "/a%2F%2E%2E%2Fb")
    }

    @Test func visitorCookiesAreNotSentTwice() {
        let account = Account(.bilibili, cookies: ["buvid3": "mine", "SESSDATA": "s"])
        #expect(account.header(besides: "buvid3=visitor; b_nut=1") == "SESSDATA=s")
        #expect(Account(.douyu, cookies: ["LTP0": "secret", "acf_uid": "1", "dy_did": "d"]).header == "acf_uid=1; dy_did=d")
    }

    @Test func refusedSignInWatchesAsVisitor() async throws {
        Accounts.use(Account(.huya, cookies: ["yyuid": "1"]), for: .huya)
        defer { Accounts.use(nil, for: .huya) }
        let got = try await Accounts.orVisitor(.huya) {
            if Accounts.current(.huya) != nil { throw LiveError.http(401) }
            return "visitor"
        }
        #expect(got == "visitor" && Accounts.current(.huya) != nil)
        await #expect(throws: LiveError.offline) { try await Accounts.orVisitor(.huya) { throw LiveError.offline } as String }
    }

    @Test func redirectsLoseTheSignIn() throws {
        var next = URLRequest(url: URL(string: "https://elsewhere.example/a")!)
        next.setValue("a=1", forHTTPHeaderField: "Cookie")
        next.setValue("OAuth x", forHTTPHeaderField: "Authorization")
        let out = HTTP.redirected(next, from: URL(string: "https://www.douyu.com/"))
        #expect(out.value(forHTTPHeaderField: "Cookie") == nil && out.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(HTTP.redirected(next, from: URL(string: "https://elsewhere.example/")).value(forHTTPHeaderField: "Cookie") == "a=1")
    }

    @Test func kickRefusals() throws {
        #expect(Kick.refusal(try JSON(text: #"{"message":"User is not authenticated."}"#), code: 403) == "登录已失效")
        #expect(Kick.refusal(try JSON(text: #"{"status":{"error":true,"message":"FOLLOWERS_ONLY_ERROR"}}"#), code: 200) == "这个聊天室只有关注者能发言")
        #expect(Kick.refusal(try JSON(text: #"{"status":{"error":false,"message":""}}"#), code: 200) == nil)
    }
}
