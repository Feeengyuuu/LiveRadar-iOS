import Foundation

/// Platforms that are watched in their own web page, with the person's own sign-in there. Whatever the page asks for, it asks the person.
public struct OfficialPage: LivePlatform {
    public let platform: Platform

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        var address = try Self.address(platform, id)
        if platform == .rumble {
            let room = try Self.rumble(id, try await HTTP.text(address))
            guard room.status.state == .live, let player = room.player else { throw LiveError.offline }
            address = player + "?autoplay=2"
        }
        guard let url = URL(string: address) else { throw LiveError.notFound }
        return Playback(qualities: [], current: nil, sources: [StreamSource(kind: .embed, url: url, line: "官方网页")])
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> { noChat("\(platform.name)用官方网页播放，这里没有弹幕") }

    /// The room's own page.
    public static func address(_ platform: Platform, _ id: String) throws -> String {
        func check(_ pattern: String) throws { guard id.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil else { throw LiveError.notFound } }
        switch platform {
        case .tiktok: try check("[A-Za-z0-9_.]{2,30}"); return "https://www.tiktok.com/@\(id)/live"
        case .kuaishou: try check("[A-Za-z0-9_-]{3,40}"); return "https://live.kuaishou.com/u/\(id)"
        case .rumble:
            try check("(?:user_)?[A-Za-z0-9_-]{1,60}")
            if id.range(of: "^v[0-9a-z]{6}$", options: .regularExpression) != nil, id.contains(where: \.isNumber) { return "https://rumble.com/\(id)" }
            return id.hasPrefix("user_") ? "https://rumble.com/user/\(id.dropFirst(5))/live" : "https://rumble.com/c/\(id)/live"
        case .cctv: guard Platform.cctv.channels.contains(where: { $0.id == id }) else { throw LiveError.notFound }; return "https://tv.cctv.com/live/\(id)/"
        case .migu: try check("[0-9]{6,12}"); return "https://www.miguvideo.com/p/live/\(id)"
        default: throw LiveError.unsupported("\(platform.name)只能在官网里看")
        }
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        // Kuaishou soon asks a hasty visitor to slow down.
        await eachRoom(ids, limit: platform == .kuaishou ? 1 : 3) { try await status($0) }
    }

    private func status(_ id: String) async throws -> RoomStatus {
        let address = try Self.address(platform, id)
        switch platform {
        case .tiktok: return try Self.tiktok(id, try await HTTP.json("https://www.tiktok.com/api-live/user/room/", query: [("aid", "1988"), ("uniqueId", id), ("sourceType", "54")]))
        case .kuaishou: return try Self.kuaishou(id, try await HTTP.text(address, headers: Accounts.headers(.kuaishou, ["Referer": "https://live.kuaishou.com/"])))
        case .rumble: return try Self.rumble(id, try await HTTP.text(address)).status
        default:
            // Television is always on.
            let name = platform.channels.first { $0.id == id }?.name ?? "\(platform.name) \(id)"
            return RoomStatus(key: RoomKey(platform, id), state: .live, name: name, title: "电视直播", category: "电视")
        }
    }

    static func tiktok(_ id: String, _ answer: JSON) throws -> RoomStatus {
        let user = answer["data"]["user"], room = answer["data"]["liveRoom"]
        guard answer["statusCode"].int == 0, user["uniqueId"].exists else { throw answer["message"].string == "user_not_found" ? LiveError.notFound : LiveError.refused(answer["message"].string) }
        let live = room["status"].int == 2
        return RoomStatus(key: RoomKey(.tiktok, id), state: live ? .live : .offline, name: user["nickname"].string, title: live ? room["title"].string : "",
                          avatar: user["avatarThumb"].url, cover: live ? room["coverUrl"].url : nil, heat: live ? room["liveRoomStats"]["userCount"].int : nil,
                          startedAt: live ? room["startTime"].double.map { Date(timeIntervalSince1970: $0) } : nil)
    }

    static func kuaishou(_ id: String, _ page: String) throws -> RoomStatus {
        // The page holds a script, not strict JSON.
        guard let text = page.jsonObject(after: "window.__INITIAL_STATE__="), let state = try? JSON(text: text.replacingOccurrences(of: ":undefined", with: ":null")) else { throw LiveError.unreadable("直播间") }
        let room = state["liveroom"]["playList"][0], owner = room["author"], stream = room["liveStream"], live = room["isLiving"].bool
        guard !owner["name"].string.isEmpty else {
            let why = room["errorType"]["title"].string
            throw why.contains("过快") ? LiveError.refused("快手说查得太快，请过一会儿再看") : why.isEmpty ? LiveError.notFound : LiveError.refused(why)
        }
        return RoomStatus(key: RoomKey(.kuaishou, id), state: live ? .live : .offline, name: owner["name"].string, title: live ? stream["caption"].string : "",
                          category: live ? room["gameInfo"]["name"].string : "", avatar: owner["avatar"].url, cover: live ? stream["poster"].url : nil,
                          heat: live ? Douyin.count(stream["watchingCount"].string) : nil)
    }

    /// The newest video of a channel. While it is being broadcast it has no length yet.
    static func rumble(_ id: String, _ page: String) throws -> (status: RoomStatus, player: String?) {
        guard let text = page.firstMatch(#"application/ld\+json"?>\s*(\[.*?\])\s*</script>"#), let list = try? JSON(text: text),
              let video = list.list.first(where: { $0["@type"].string == "VideoObject" }) else { throw LiveError.notFound }
        let live = video["duration"].string == "PT00H00M00S", player = video["embedUrl"].string
        let name = page.firstMatch(#"class="?media-heading-name[" >][^<]*?>?\s*([^<>\s][^<>]*?)\s*</div>"#)?.htmlUnescaped ?? id
        return (RoomStatus(key: RoomKey(.rumble, id), state: live ? .live : .offline, name: name, title: live ? video["name"].string.htmlUnescaped : "",
                           cover: live ? video["thumbnailUrl"].url : nil, startedAt: live ? isoDate(video["uploadDate"].string) : nil),
                player.hasPrefix("https://rumble.com/embed/") ? player : nil)
    }
}

public extension Platform {
    /// Watched in the platform's own page.
    var isOfficialPage: Bool { [.kuaishou, .tiktok, .rumble, .cctv, .migu].contains(self) }
    /// Can be watched beside others. A page of the platform's own cannot be muted from here.
    var joins: Bool { hasRooms && !isOfficialPage && self != .youtube }
    /// Whether comments can be read here. Where they cannot, no room is kept for them beside the picture.
    var hasChat: Bool { hasRooms && !isOfficialPage && self != .acfun && self != .yy }
    /// Whether single rooms can be opened and followed. The others are only there as a site to sign in to and look around.
    var hasRooms: Bool { ![.xiaohongshu, .qqsports, .espn].contains(self) }
    /// Has a chat, but takes comments only from its own page: Douyu and Douyin have the page itself vouch for every one. So that page is opened for it.
    var writesOnSite: Bool { [.douyu, .douyin, .kuaishou, .tiktok, .rumble].contains(self) }
    /// Whether a comment can be written at all, here or there.
    var takesWords: Bool { canSend || writesOnSite }
    /// Where the chat stands on that page, which is made for a computer's screen.
    var chatColumn: String? {
        switch self {
        case .douyu: "#js-player-asideMain"
        case .douyin: "#chatroom"
        default: nil
        }
    }
    /// The room on the platform's own site.
    func page(of id: String) -> URL? {
        func plain(_ base: String) -> URL? { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: base + $0) } }
        return switch self {
        case .douyu: plain("https://www.douyu.com/")
        case .douyin: plain("https://live.douyin.com/")
        default: (try? OfficialPage.address(self, id)).flatMap { URL(string: $0) }
        }
    }
    var isChinese: Bool { ![.twitch, .kick, .youtube, .tiktok, .rumble, .espn].contains(self) }
    var home: URL {
        let address = switch self {
        case .bilibili: "https://live.bilibili.com/"
        case .douyu: "https://www.douyu.com/"
        case .huya: "https://www.huya.com/"
        case .douyin: "https://live.douyin.com/"
        case .twitch: "https://www.twitch.tv/"
        case .kick: "https://kick.com/"
        case .youtube: "https://www.youtube.com/live"
        case .acfun: "https://live.acfun.cn/"
        case .kuaishou: "https://live.kuaishou.com/"
        case .yy: "https://www.yy.com/"
        case .tiktok: "https://www.tiktok.com/live"
        case .rumble: "https://rumble.com/browse/live"
        case .cctv: "https://tv.cctv.com/live/cctv5/"
        case .migu: "https://www.miguvideo.com/p/home/"
        case .xiaohongshu: "https://www.xiaohongshu.com/livelist"
        case .qqsports: "https://sports.qq.com/"
        case .espn: "https://www.espn.com/watch/"
        }
        return URL(string: address)!
    }
    /// Television channels, which nobody could know the numbers of.
    var channels: [(id: String, name: String)] {
        switch self {
        case .cctv: [("cctv5", "CCTV-5 体育"), ("cctv5plus", "CCTV-5+ 体育赛事"), ("cctv16", "CCTV-16 奥林匹克"), ("cctv13", "CCTV-13 新闻"), ("cctv1", "CCTV-1 综合"), ("cctv2", "CCTV-2 财经"),
                     ("cctv3", "CCTV-3 综艺"), ("cctv4", "CCTV-4 中文国际"), ("cctv6", "CCTV-6 电影"), ("cctv7", "CCTV-7 国防军事"), ("cctv8", "CCTV-8 电视剧"), ("cctvjilu", "CCTV-9 纪录"),
                     ("cctv10", "CCTV-10 科教"), ("cctv11", "CCTV-11 戏曲"), ("cctv12", "CCTV-12 社会与法"), ("cctvchild", "CCTV-14 少儿"), ("cctv15", "CCTV-15 音乐"), ("cctv17", "CCTV-17 农业农村")]
        case .migu: [("641886683", "CCTV5 体育"), ("641886773", "CCTV5+ 体育赛事"), ("646596895", "赛事最经典"), ("629943305", "体坛名栏汇"), ("608807420", "CCTV1 综合")]
        default: []
        }
    }
}
