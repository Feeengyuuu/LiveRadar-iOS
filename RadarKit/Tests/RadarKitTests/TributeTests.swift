import Foundation
import Testing
@testable import RadarKit

/// Badges, gifts and paid words. Every person in these packets is made up.
@Suite struct TributeTests {
    private func one(_ decoded: Decoded, _ index: Int = 0) throws -> ChatMessage {
        guard decoded.events.indices.contains(index), case .message(let message) = decoded.events[index] else { throw LiveError.unreadable("no message") }
        return message
    }
    private func varint(_ value: UInt64) -> [UInt8] {
        var out = [UInt8](), rest = value
        while rest > 127 { out.append(UInt8(rest & 127) | 128); rest >>= 7 }
        return out + [UInt8(rest)]
    }
    private func field(_ number: Int, _ value: [UInt8]) -> [UInt8] { varint(UInt64(number << 3 | 2)) + varint(UInt64(value.count)) + value }
    private func text(_ number: Int, _ value: String) -> [UInt8] { field(number, Array(value.utf8)) }
    private func number(_ number: Int, _ value: UInt64) -> [UInt8] { varint(UInt64(number << 3)) + varint(value) }

    // MARK: Bilibili

    private func bilibili(_ body: String) throws -> ChatMessage { try one(Bilibili.read(Bilibili.packet(5, Array(body.utf8)))) }

    @Test func bilibiliMedal() throws {
        let said = try bilibili(#"{"cmd":"DANMU_MSG","info":[[0,1,25,16777215],"你好",[1,"小明",1],[26,"测试","主播",1,398668,"",0,6809855,398668,6850801,3,1,9]]}"#)
        #expect(said.badges.map(\.kind) == [.moderator, .fan])
        let medal = said.badges[1]
        #expect(medal.label == "测试 26" && medal.from == 398668 && medal.to == 6850801 && medal.edge == 6809855 && medal.picture != nil)
    }

    @Test func bilibiliPaidWords() throws {
        let said = try bilibili(##"{"cmd":"SUPER_CHAT_MESSAGE","data":{"id":7,"price":100,"time":300,"message":"加油","background_color":"#FFF1C5","background_bottom_color":"#E2B52B","user_info":{"uname":"小明","face":"https://a.example/f.jpg"},"medal_info":{"medal_level":6,"medal_name":"测试","medal_color_start":6126494,"guard_level":0}}}"##)
        #expect(said.id == "sc7" && said.kind == .highlight && said.text == "加油" && said.badges.map(\.label) == ["测试 6"])
        #expect(said.tribute?.price == "¥100" && said.tribute?.seconds == 300 && said.tribute?.head == 0xFFF1C5 && said.tribute?.body == 0xE2B52B && said.tribute?.avatar != nil)
        // One from the list of those still up has used some of its time.
        let old = Bilibili.paid(try JSON(text: #"{"id":8,"price":30,"message":"早","user_info":{"uname":"小红"}}"#), left: 20)
        #expect(old.tribute?.seconds == 60 && abs(old.at.timeIntervalSinceNow + 40) < 2 && old.tribute?.body == 0x2A60B2)
    }

    @Test func bilibiliPackedGift() throws {
        let medal = text(1, "测试") + number(2, 27) + number(3, 398668) + number(4, 6850801) + number(5, 398668)
        let item = number(1, 31164) + text(2, "灯牌") + number(3, 4) + number(5, 1500) + text(8, "gold") + text(12, "run1") + text(18, "投喂") + field(35, text(1, "https://a.example/g.png"))
        let packed = Data(text(2, "小明") + text(3, "https://a.example/f.jpg") + field(10, item) + field(15, field(3, medal))).base64EncodedString()
        let given = try bilibili("{\"cmd\":\"SEND_GIFT_V2\",\"data\":{\"pb\":\"\(packed)\"}}")
        #expect(given.kind == .gift && given.user == "小明" && given.text == "投喂 4 个灯牌" && given.badges.map(\.label) == ["测试 27"])
        #expect(given.tribute?.count == 4 && given.tribute?.yuan == 6 && given.tribute?.combo == "run1" && given.tribute?.picture != nil && given.tribute?.avatar != nil)
        // Each packet of a run adds its own number here.
        let sum = given.tribute!.joined(by: given.tribute!)
        #expect(sum.count == 8 && sum.yuan == 12)
        #expect(try Bilibili.read(Bilibili.packet(5, Array(#"{"cmd":"SEND_GIFT_V2","data":{"pb":"AAAA"}}"#.utf8))).events.isEmpty)
    }

    @Test func bilibiliGuard() throws {
        let first = try bilibili(#"{"cmd":"GUARD_BUY","data":{"username":"小明","guard_level":3,"num":1,"price":198000}}"#)
        let again = try bilibili(#"{"cmd":"USER_TOAST_MSG_V2","data":{"sender_uinfo":{"base":{"name":"小明","face":"https://a.example/f.jpg"}},"guard_info":{"guard_level":3},"pay_info":{"num":1,"price":198000,"unit":"月"}}}"#)
        #expect(first.id == again.id && first.kind == .notice && first.tribute?.name == "舰长" && first.tribute?.price == "¥198" && again.tribute?.avatar != nil)
        #expect(Bilibili.guardian("小明", level: 0, months: 1, unit: "", coins: nil) == nil && Bilibili.guardian("小明", level: 4, months: 1, unit: "", coins: nil) == nil)
    }

    // MARK: Douyu

    @Test func douyuBadgesGiftsAndPaidWords() throws {
        let said = try one(Douyu.read(Douyu.packet("type@=chatmsg/nn@=小明/txt@=好/cid@=1/rg@=4/nl@=3/bl@=24/bnn@=测试/diaf@=1/")))
        #expect(said.badges.map(\.kind) == [.moderator, .noble, .fan] && said.badges[2].edge != nil)
        let room = GiftBook.readDouyu(room: try JSON(text: #"{"data":{"giftList":[{"id":20003,"name":"飞机","picUrlPrefix":"https://a.example/g","basicInfo":{"giftPic":[{"src":"/a.webp"},{"src":"/a.png"}],"focusPic":[{"src":"/m.gif/fmtwebp"},{"src":"/m.gif"}]},"priceInfo":{"price":10000,"priceType":"YUCHI"}}]}}"#))
        #expect(room[20003] == GiftInfo(name: "飞机", picture: URL(string: "https://a.example/g/a.png"), yuan: 100, motion: URL(string: "https://a.example/g/m.gif/fmtwebp")))
        let props = GiftBook.readDouyu(props: try JSON(text: #"{"data":{"824":{"name":"粉丝荧光棒","pc":10,"cimg":"https://a.example/s.gif"}}}"#))
        #expect(props[824]?.yuan == 0)
        func gift(_ hits: Int) throws -> ChatMessage { try one(Douyu.read(Douyu.packet("type@=dgb/gfid@=20003/gfn@=飞机/uid@=5/nn@=小明/ic@=avatar_v3@S2026@Sab/gfcnt@=1/hits@=\(hits)/"), [:], room)) }
        let first = try gift(1), third = try gift(3)
        #expect(first.tribute?.combo == third.tribute?.combo && first.tribute!.joined(by: third.tribute!).count == 3 && first.tribute!.joined(by: third.tribute!).yuan == 300)
        #expect(first.tribute?.avatar?.absoluteString == "https://apic.douyucdn.cn/upload/avatar_v3/2026/ab_middle.jpg")
        let loud = try one(Douyu.read(Douyu.packet("type@=comm_chatmsg/vrid@=9/btype@=voiceDanmu/cprice@=3000/cet@=60/chatmsg@=nn@A=小明@Slevel@A=25@Stxt@A=高能@Sic@A=avatar@ASdefault@AS13@S/")))
        #expect(loud.kind == .highlight && loud.user == "小明" && loud.text == "高能" && loud.tribute?.price == "¥30" && loud.tribute?.seconds == 60)
        #expect(loud.tribute?.avatar?.absoluteString == "https://apic.douyucdn.cn/upload/avatar/default/13_middle.jpg")
    }

    @Test func earlyGiftsWaitForTheirPicture() async throws {
        let look = GiftInfo(name: "火箭", picture: URL(string: "https://a.example/r.png"), yuan: 500, motion: URL(string: "https://a.example/r.webp"))
        let shelf = Shelf([Int: GiftInfo]()) { [20004: look] }, early = EarlyGifts(shelf)
        let packet = Douyu.packet("type@=dgb/gfid@=20004/gfn@=火箭/uid@=5/nn@=小明/gfcnt@=1/hits@=2/"), words = Douyu.packet("type@=chatmsg/nn@=小红/txt@=好/cid@=1/")
        // Words go on, the gift stays behind.
        let before = early.pass(try Douyu.read(packet + words), patient: true)
        #expect(before.events.count == 1)
        shelf.want()
        for _ in 0..<200 where !shelf.filled { try await Task.sleep(for: .milliseconds(10)) }
        let after = early.pass(try Douyu.read(words), patient: true)
        #expect(after.events.count == 2)
        let given = try one(after).tribute
        #expect(given?.picture == look.picture && given?.motion == look.motion && given?.yuan == 1000 && given?.count == 2)
        #expect(early.pass(Decoded(), patient: true).events.isEmpty)
        // Without a list it is shown all the same, only later.
        let never = EarlyGifts(Shelf([Int: GiftInfo]()) { nil })
        #expect(never.pass(try Douyu.read(packet), patient: true).events.isEmpty && never.pass(Decoded(), patient: false).events.count == 1)
    }

    // MARK: Huya

    private func huya(_ items: [(Int, [UInt8])]) -> [UInt8] {
        Tars.write([(0, .int(22)), (1, .bytes(Tars.write([(0, .text("live:1")), (1, .list(items.map { .record([0: .int(Int64($0.0)), 1: .bytes($0.1)]) }))])))])
    }

    @Test func huyaBadgesGiftsAndMicrophone() throws {
        let medal = Tars.write([(3, .text("测试")), (4, .int(19))])
        let said = Tars.write([(0, .record([2: .text("小明")])), (3, .text("好")), (6, .record([0: .int(-1)])), (8, .list([.record([0: .int(10400), 2: .bytes(medal)]), .record([0: .int(5010), 2: .bytes(medal)])]))])
        let gift = Tars.write([(0, .int(4)), (2, .int(10)), (4, .int(5)), (6, .text("小红")), (9, .int(3)), (14, .text("http://a.example/f.jpg")), (20, .text("虎粮"))])
        let words = Tars.write([(1, .list([.record([0: .record([1: .text("小刚"), 2: .text("https://a.example/f.jpg")]), 1: .text("加油"), 2: .int(1), 4: .int(60), 5: .int(57), 6: .text("77")])]))])
        let decoded = try Huya.read(huya([(1400, said), (6501, gift), (2_001_314, words), (9999, [1, 2])]))
        #expect(decoded.events.count == 3)
        #expect(try one(decoded).badges.map(\.label) == ["测试 19"])
        let given = try one(decoded, 1)
        #expect(given.kind == .gift && given.tribute?.count == 30 && given.tribute?.yuan == 0 && given.tribute?.running == true && given.text == "送出 10 个虎粮")
        let loud = try one(decoded, 2)
        #expect(loud.id == "huya-77" && loud.kind == .highlight && loud.user == "小刚" && loud.tribute?.name == "金话筒" && loud.tribute?.price == "¥1" && loud.tribute?.seconds == 60)
        // The list of gifts, and a gift that it knows.
        let look = Tars.record([23: .text("https://a.example/g.png")]), item = Tars.record([1: .int(33797), 2: .text("玉笛"), 3: .int(30000), 7: .int(0), 16: .list([look])])
        let answer = Tars.write([(7, .bytes(Tars.write([(0, .map([(.text("tRsp"), .bytes(Tars.write([(0, .record([1: .list([item])]))])))]))])))])
        let book = try GiftBook.readHuya([0, 0, 0, 0] + answer)
        #expect(book[33797] == GiftInfo(name: "玉笛", picture: URL(string: "https://a.example/g.png"), yuan: 300))
    }

    // MARK: Twitch and Kick

    @Test func twitchBadgesBitsAndSubscriptions() throws {
        let marks = BadgeBook.readTwitch(try JSON(text: #"{"badges":[{"setID":"vip","version":"1","title":"VIP","imageURL":"https://a.example/v"}],"user":{"broadcastBadges":[{"setID":"subscriber","version":"18","title":"1.5-Year Subscriber","imageURL":"https://a.example/s"}]}}"#))
        func read(_ tags: String, _ rest: String) throws -> ChatMessage { try one(Twitch.read("@\(tags) :moo!moo@moo.tmi.twitch.tv \(rest)\r\n", book: [:], marks: marks)) }
        let cheer = try read("badge-info=subscriber/19;badges=vip/1,subscriber/18,unknown/1;bits=150;display-name=Moo;emotes=;id=a", "PRIVMSG #x :Cheer100 good luck Cheer50 2026")
        #expect(cheer.badges.map(\.label) == ["VIP", "订阅 19"] && cheer.badges.allSatisfy { $0.picture != nil })
        #expect(cheer.kind == .highlight && cheer.text == "good luck 2026" && cheer.tribute?.price == "150 Bits" && cheer.tribute?.tier == 100)
        // Nothing but bits is still worth a card.
        let bare = try read("bits=1;display-name=Moo;emotes=;id=b", "PRIVMSG #x :Cheer1")
        #expect(bare.parts.isEmpty && bare.tribute?.tier == 1)
        let stayed = try read("badges=;display-name=Moo;emotes=;id=c;msg-id=resub;msg-param-cumulative-months=9;msg-param-sub-plan=3000;system-msg=Moo\\ssubscribed", "USERNOTICE #x :hello")
        #expect(stayed.kind == .notice && stayed.text == "已订阅 9 个月：hello" && stayed.tribute?.kind == .member && stayed.tribute?.price == "3 级" && stayed.tribute?.count == 9)
        let crowd = try read("display-name=Moo;id=d;msg-id=submysterygift;msg-param-mass-gift-count=50;msg-param-sub-plan=1000;system-msg=x", "USERNOTICE #x")
        #expect(crowd.text == "送出 50 份订阅" && crowd.tribute?.count == 50)
        #expect(Twitch.read("@display-name=Moo;id=e;msg-id=subgift;msg-param-community-gift-id=1;system-msg=x :tmi.twitch.tv USERNOTICE #x\r\n", book: [:]).events.isEmpty)
        let raid = try read("display-name=Moo;id=f;msg-id=raid;msg-param-viewerCount=1200;system-msg=x", "USERNOTICE #x")
        #expect(raid.tribute?.kind == .raid && raid.tribute?.count == 1200)
        // Anything else keeps the site's own words.
        #expect(try read("display-name=Moo;id=g;msg-id=viewermilestone;system-msg=Moo\\swatched\\s5", "USERNOTICE #x").text == "Moo watched 5")
    }

    @Test func kickBadgesAndGifts() throws {
        let marks = Kick.subscriberBadges(try JSON(text: #"{"subscriber_badges":[{"months":6,"badge_image":{"src":"https://a.example/6.png"}},{"months":1,"badge_image":{"src":"https://a.example/1.png"}}]}"#))
        func read(_ event: String, _ data: [String: Any]) throws -> ChatMessage {
            let inner = String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
            let push = try JSONSerialization.data(withJSONObject: ["push": ["pub": ["data": ["event": event, "data": inner]]]])
            return try one(Kick.read(String(decoding: push, as: UTF8.self), room: 1, book: [:], marks: marks))
        }
        let badges: [[String: Any]] = [["type": "moderator"], ["type": "subscriber", "count": 5], ["type": "something new"]]
        let said = try read("App\\Events\\ChatMessageEvent", ["id": "1", "content": "hi", "sender": ["username": "Moo", "identity": ["color": "#75FD46", "badges": badges, "badges_v2": [["name": "level", "image_url": "https://a.example/l.png", "metadata": ["level": 21]] as [String: Any]]] as [String: Any]] as [String: Any]])
        #expect(said.badges.map(\.label) == ["管理", "订阅 5", "等级 21"] && said.badges[1].picture?.absoluteString == "https://a.example/1.png" && said.badges[2].picture != nil)
        let kicks = try read("KicksGifted", ["gift_transaction_id": "t-1", "message": "let's go", "sender": ["username": "Moo", "username_color": "#FF0000"], "gift": ["gift_id": "full_send", "name": "Full Send", "amount": 100] as [String: Any]])
        #expect(kicks.id == "t-1" && kicks.kind == .highlight && kicks.tribute?.price == "100 KICKs" && kicks.tribute?.picture?.absoluteString == "https://files.kick.com/kicks/gifts/full-send.webp")
        let crowd = try read("App\\Events\\GiftedSubscriptionsEvent", ["gifter_username": "Moo", "gifted_usernames": ["a", "b", "c"]])
        #expect(crowd.kind == .notice && crowd.tribute?.count == 3 && crowd.text == "送出 3 份订阅")
        #expect(Kick.read(#"{"id":1,"connect":{}}"#, room: 7, channel: 8, book: [:]).replies.count == 3)
    }

    // MARK: YouTube

    @Test func youTubeSuperChat() throws {
        let renderer = #"{"liveChatPaidMessageRenderer":{"id":"a","authorName":{"simpleText":"Moo"},"authorPhoto":{"thumbnails":[{"url":"https://a.example/f.jpg"}]},"purchaseAmountText":{"simpleText":"US$5.00"},"headerBackgroundColor":4278239141,"bodyBackgroundColor":4280150454,"message":{"runs":[{"text":"hi"}]},"authorBadges":[{"liveChatAuthorBadgeRenderer":{"icon":{"iconType":"MODERATOR"}}},{"liveChatAuthorBadgeRenderer":{"customThumbnail":{"thumbnails":[{"url":"https://a.example/m"}]}}}]}}"#
        let said = YouTube.message(try JSON(text: renderer))
        #expect(said?.kind == .highlight && said?.tribute?.price == "US$5.00" && said?.tribute?.head == 0x00BFA5 && said?.tribute?.body == 0x1DE9B6 && said?.tribute?.seconds == 120)
        #expect(said?.badges.map(\.kind) == [.moderator, .picture])
        let old = YouTube.standing(try JSON(text: "{\"liveChatTickerPaidMessageItemRenderer\":{\"fullDurationSec\":\"300\",\"durationSec\":\"100\",\"showItemEndpoint\":{\"showLiveChatItemEndpoint\":{\"renderer\":\(renderer)}}}}"))
        #expect(old?.id == "a" && old?.tribute?.seconds == 300 && abs((old?.at.timeIntervalSinceNow ?? 0) + 200) < 2)
        let stayed = YouTube.message(try JSON(text: #"{"liveChatMembershipItemRenderer":{"id":"b","authorName":{"simpleText":"Moo"},"headerPrimaryText":{"runs":[{"text":"Member for "},{"text":"12"},{"text":" months"}]},"message":{"runs":[{"text":"yay"}]}}}"#))
        #expect(stayed?.kind == .notice && stayed?.text == "已是会员 12 个月：yay" && stayed?.tribute?.count == 12)
    }

    // MARK: Douyin

    @Test func douyinGiftAndClub() throws {
        let user = text(3, "观众") + field(9, text(1, "https://a.example/f.jpg")) + field(24, field(1, text(1, "测试团") + number(2, 12)))
        let gift = field(1, text(1, "https://a.example/g.png")) + number(12, 10) + text(16, "小礼物")
        let body = number(4, 2) + number(5, 3) + field(7, user) + number(11, 99) + field(15, gift)
        let found = try DouyinChat.read(text(7, "msg") + field(8, field(1, text(1, "WebcastGiftMessage") + field(2, body) + number(3, 5))))
        #expect(found.count == 1 && found[0].kind == .gift && found[0].badges.map(\.label) == ["测试团 12"] && found[0].text == "送出 2 个小礼物")
        #expect(found[0].tribute?.count == 6 && found[0].tribute?.yuan == 6 && found[0].tribute?.picture != nil && found[0].tribute?.avatar != nil)
    }
}
