#if DEBUG
import RadarKit
import SwiftUI

/// Made-up viewers and what they give, for looking at every platform's style without waiting for a real one.
enum TributeSamples {
    private static func link(_ text: String) -> URL? { URL(string: text) }

    private static func words(_ user: String, _ text: String, _ name: String, _ price: String, yuan: Double, seconds: Int, tier: Int = 0, head: UInt32? = nil, body: UInt32? = nil, picture: String? = nil) -> ChatMessage {
        var given = Tribute(.words, name: name)
        (given.price, given.yuan, given.seconds, given.tier, given.head, given.body, given.picture) = (price, yuan, seconds, tier, head, body, picture.flatMap(link))
        return ChatMessage(kind: .highlight, user: user, parts: [.text(text)], tribute: given)
    }
    private static func gift(_ user: String, _ name: String, _ count: Int, yuan: Double, picture: String? = nil, motion: String? = nil) -> ChatMessage {
        var given = Tribute(.gift, name: name)
        (given.count, given.yuan, given.picture, given.motion, given.combo, given.running) = (count, yuan * Double(count), picture.flatMap(link), motion.flatMap(link), "\(user)-\(name)", true)
        return ChatMessage(kind: .gift, user: user, parts: [.text("送出 \(count) 个\(name)")], tribute: given)
    }
    private static func deed(_ user: String, _ text: String, _ kind: Tribute.Kind, _ name: String, _ price: String = "", tier: Int = 0, seconds: Int = 0, picture: String? = nil) -> ChatMessage {
        var given = Tribute(kind, name: name)
        (given.price, given.tier, given.seconds, given.picture) = (price, tier, seconds, picture.flatMap(link))
        return ChatMessage(kind: .notice, user: user, parts: [.text(text)], tribute: given)
    }
    private static func said(_ user: String, _ text: String, _ badges: [ChatBadge], color: UInt32? = nil) -> ChatMessage { ChatMessage(user: user, parts: [.text(text)], userColor: color, badges: badges) }

    static func all(_ platform: Platform) -> [ChatMessage] {
        let sea = "https://gfs-op.douyucdn.cn/dygift/"
        let captain = "https://i0.hdslb.com/bfs/live/", chat = "https://static-cdn.jtvnw.net/badges/v1/", kicks = "https://files.kick.com/kicks/gifts/", general = "https://ext.cdn.kick.com/chat/badges/"
        switch platform {
        case .bilibili: return [
            said("路过的猫", "晚上好呀", [ChatBadge(.fan, "雷达", level: 7)]),
            said("小鱼干", "来了来了", [ChatBadge(.moderator, "房管"), ChatBadge(.fan, "雷达", level: 26, picture: link(captain + "48360c8f3b7de8031e86ff1ef4a2dfc0ec2a61c2.png"), from: 398668, to: 6850801, edge: 6809855)]),
            said("北极星", "这局稳了", [ChatBadge(.fan, "雷达", level: 41, picture: link(captain + "62ac06fd72b05fe22be26426b9e1a8e1fc2c6b89.png"), from: 16736523, to: 16765060, edge: 16771156)]),
            words("海盐汽水", "主播加油，这局一定能赢！", "醒目留言", "¥30", yuan: 30, seconds: 60, head: 0xEDF5FF, body: 0x2A60B2),
            words("三分糖", "生日快乐，今天可以唱首歌吗？", "醒目留言", "¥100", yuan: 100, seconds: 300, head: 0xFFF1C5, body: 0xE2B52B),
            words("月球车", "支持一下！", "醒目留言", "¥1000", yuan: 1000, seconds: 3600, head: 0xFFE7E4, body: 0xE54D4D),
            deed("南极企鹅", "开通了舰长", .member, "舰长", "¥198", tier: 3, seconds: 60, picture: captain + "48360c8f3b7de8031e86ff1ef4a2dfc0ec2a61c2.png"),
            gift("一颗糖", "粉丝团灯牌", 3, yuan: 1, picture: "https://s1.hdslb.com/bfs/live/e051dfd4557678f8edcac4993ed00a0935cbd9cc.png")]
        case .douyu: return [
            said("老水友", "这波可以", [ChatBadge(.fan, "雷达", level: 12)]),
            said("钻石粉", "稳住", [ChatBadge(.moderator, "房管"), ChatBadge(.noble, "贵族", level: 3), ChatBadge(.fan, "雷达", level: 28, edge: 0x7FE3FF)]),
            words("晚风", "这个残局打得太漂亮了", "高能弹幕", "¥30", yuan: 30, seconds: 60),
            words("长安", "冠军！", "高能弹幕", "¥100", yuan: 100, seconds: 120),
            gift("小水手", "赞", 66, yuan: 0.1, picture: "https://gfs-op.douyucdn.cn/dygift/2018/11/29/c7b50fe3e472edeb9e21b1a3fc877321.png/rs144"),
            gift("没有图", "神秘礼物", 1, yuan: 6),
            gift("小飞侠", "办卡", 5, yuan: 6, picture: sea + "2026/02/04/2047ae0d9ad47cd5c732b55df296222f.png/rs70"),
            gift("没有图的老板", "新礼物", 1, yuan: 200),
            gift("大老板", "火箭", 2, yuan: 500, picture: sea + "2024/01/19/c25c9f2a5db817de27e510de582d9cf7.png/rs144", motion: sea + "2024/01/19/29aca372f77c976a98fcaaaca3cd445f.gif/fmtwebp")]
        case .huya: return [
            said("虎牙新人", "主播好", [ChatBadge(.fan, "雷达", level: 5)]),
            said("老虎", "上分上分", [ChatBadge(.noble, "贵族", level: 1), ChatBadge(.fan, "雷达", level: 24)]),
            words("小橘子", "为你支持的主播撑腰", "金话筒", "¥1", yuan: 1, seconds: 60),
            gift("森林", "金话筒", 10, yuan: 1, picture: "https://fileserver.cdn.huya.com/admin_gift_merge/cc6d492406964592a5f39f02183a86b2/150.png"),
            gift("云海", "仙乐玉笛", 1, yuan: 300, picture: "https://fileserver.cdn.huya.com/admin_gift_merge/64ac3164db0148348054ae937991f43e/150.png")]
        case .douyin: return [
            said("抖音用户", "主播辛苦了", [ChatBadge(.fan, "雷达团", level: 6)]),
            said("夏天", "好听", [ChatBadge(.fan, "雷达团", level: 17)]),
            gift("一片云", "小心心", 20, yuan: 0.1), gift("流星", "嘉年华", 1, yuan: 3000)]
        case .twitch: return [
            said("moonwalker", "let's gooo", [ChatBadge(.subscriber, "订阅", level: 54, picture: link(chat + "7ba3c522-6d27-483a-b87d-0deafb88f8a3/2")), ChatBadge(.picture, "007", picture: link(chat + "6ae7ce40-99e6-4d83-8487-f8b990bf5f32/2"))], color: 0x1E90FF),
            said("orbit_mod", "be nice in chat", [ChatBadge(.moderator, "管理"), ChatBadge(.vip, "VIP")], color: 0xFF7F50),
            words("stardust", "good luck in the finals", "Bits", "100 Bits", yuan: 7, seconds: 30, tier: 100),
            words("comet", "that was insane", "Bits", "5000 Bits", yuan: 350, seconds: 120, tier: 5000),
            deed("nebula", "已订阅 23 个月：hello again", .member, "订阅", "Prime"), deed("jupiter", "送出 50 份订阅", .member, "赠送订阅", "50 份"), deed("big_streamer", "带着 1200 位观众来了", .raid, "带队来访")]
        case .kick: return [
            said("greenlight", "W stream", [ChatBadge(.subscriber, "订阅", level: 6, picture: link("https://files.kick.com/channel_subscriber_badges/13792/conversion/original-fullsize.png")), ChatBadge(.picture, "等级", level: 44, picture: link(general + "44_8c25d1e2-7f6b-45a6-8b37-87243e6f90b6.png"))], color: 0x53FC18),
            said("kick_mod", "chill", [ChatBadge(.moderator, "管理"), ChatBadge(.verified, "认证"), ChatBadge(.gifter, "送出订阅", level: 71)], color: 0xBC66FF),
            words("neon", "let's go!", "Full Send", "100 KICKs", yuan: 7, seconds: 60, picture: kicks + "full-send.webp"),
            deed("pixel", "送出 10 份订阅", .member, "赠送订阅", "10 份")]
        case .youtube: return [
            said("Viewer", "hello from Japan", [ChatBadge(.moderator, "管理"), ChatBadge(.verified, "认证")]),
            words("Aurora", "Thank you for the stream!", "Super Chat", "US$5.00", yuan: 36, seconds: 120, head: 0x00BFA5, body: 0x1DE9B6),
            words("Zenith", "Amazing performance", "Super Chat", "US$50.00", yuan: 360, seconds: 1800, head: 0xC2185B, body: 0xE91E63),
            deed("Member", "已是会员 12 个月", .member, "会员")]
        default: return []
        }
    }

    /// One round, with a run of gifts that counts up.
    static func play(_ platform: Platform, _ round: Int) -> [ChatMessage] {
        all(platform).flatMap { message -> [ChatMessage] in
            let next = ChatMessage(id: "\(platform)\(round)\(message.id)", kind: message.kind, user: message.user, parts: message.parts, color: message.color, userColor: message.userColor, badges: message.badges, tribute: message.tribute)
            guard let gift = message.tribute, gift.kind == .gift, (gift.yuan ?? 0) < 500 else { return [next] }
            return (1...3).map { step in var one = next; one.tribute?.count = gift.count * step; one.tribute?.yuan = (gift.yuan ?? 0) * Double(step); return one }
        }
    }
}

/// `-gallery YES`: every platform's badges, cards and gifts on one page.
struct TributeGallery: View {
    @Environment(\.theme) private var theme
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 18, alignment: .top)], spacing: 22) {
                ForEach([Platform.bilibili, .douyu, .huya, .douyin, .twitch, .kick, .youtube]) { platform in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack { PlatformLogo(platform, size: 20); Text(platform.name).font(theme.heading) }
                        ForEach(TributeSamples.all(platform)) { ChatRow($0, ink: theme.text, on: platform) }
                    }
                }
            }
            .padding(16)
        }
        .background(theme.background).airy()
    }
}
#endif
