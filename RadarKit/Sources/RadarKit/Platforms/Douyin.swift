import Foundation

public struct Douyin: LivePlatform {
    public static let shared = Douyin()
    public let platform = Platform.douyin

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        // Asked as a visitor: who is live is public, and a sign-in the site turns down would take every room with it.
        await eachRoom(ids, limit: 2) { id in try Self.status(id, try await Accounts.asVisitor { try await enter(id) }) }
    }

    private func enter(_ id: String) async throws -> JSON {
        let query = [("aid", "6383"), ("app_name", "douyin_web"), ("live_id", "1"), ("device_platform", "web"), ("language", "zh-CN"),
                     ("enter_from", "web_live"), ("cookie_enabled", "true"), ("screen_width", "1920"), ("screen_height", "1080"),
                     ("browser_language", "zh-CN"), ("browser_platform", "Win32"), ("browser_name", "Chrome"),
                     ("browser_version", "140.0.0.0"), ("web_rid", id)]
        // An empty reply or a refusal can mean that the visitor cookie is no longer liked; a dropped connection is common from abroad.
        // Either way it is worth one more try with a fresh one.
        return try await Self.twice { again in
            let cookie = try await DouyinVisitor.shared.cookie(renew: again)
            let request = try HTTP.request("https://live.douyin.com/webcast/room/web/enter/", query: query,
                                           headers: Accounts.headers(.douyin, ["Referer": "https://live.douyin.com/", "Cookie": "ttwid=\(cookie)"]))
            let data = try await HTTP.send(request).0
            guard !data.isEmpty else { throw LiveError.refused("没有返回内容") }
            let answer = try JSON(data: data)
            guard answer["status_code"].int ?? 0 == 0 else { throw LiveError.refused(answer["data"]["prompts"].string) }
            return answer["data"]
        }
    }

    static func twice<T>(_ act: (_ again: Bool) async throws -> T) async throws -> T {
        do { return try await act(false) } catch LiveError.notFound { throw LiveError.notFound } catch {
            try Task.checkCancellation()
            return try await act(true)
        }
    }

    static func status(_ id: String, _ data: JSON) throws -> RoomStatus {
        let room = data["data"][0], user = data["user"].exists ? data["user"] : room["owner"]
        guard room.exists || user.exists else { throw LiveError.notFound }
        let live = room["status"].int == 2
        return RoomStatus(key: RoomKey(.douyin, id), state: live ? .live : .offline, name: user["nickname"].string,
                          title: live ? room["title"].string : "", category: data["partition_road_map"]["partition"]["title"].string,
                          avatar: user["avatar_thumb"]["url_list"][0].url, cover: live ? room["cover"]["url_list"][0].url : nil,
                          heat: live ? count(room["room_view_stats"]["display_value"].string) ?? count(room["user_count_str"].string) : nil)
    }

    /// "1.2万" and plain numbers.
    static func count(_ text: String) -> Int? {
        if let plain = Int(text) { return plain }
        guard let number = Double(text.prefix { "0123456789.".contains($0) }) else { return nil }
        return Int(number * (text.contains("亿") ? 1e8 : text.contains("万") ? 1e4 : 1))
    }

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let room = try await Accounts.orVisitor(.douyin) { try await enter(id) }["data"][0]
        guard room["status"].int == 2 else { throw LiveError.offline }
        return try Self.playback(room["stream_url"], prefer: prefer, maxRank: maxRank)
    }

    static func playback(_ stream: JSON, prefer: String?, maxRank: Int) throws -> Playback {
        let headers = ["Referer": "https://live.douyin.com/", "User-Agent": UserAgent.desktop]
        let pull = stream["live_core_sdk_data"]["pull_data"]
        let data = (try? JSON(text: pull["stream_data"].string))?["data"] ?? JSON(nil)
        var addresses = [String: (flv: URL?, hls: URL?)]()
        for (key, item) in data.object { addresses[key] = (item["main"]["flv"].url, item["main"]["hls"].url) }
        var qualities = pull["options"]["qualities"].list.compactMap { item -> Quality? in
            let key = item["sdk_key"].string
            guard addresses[key] != nil else { return nil }
            return Quality(id: key, name: item["name"].string, rank: rank(key))
        }
        if qualities.isEmpty {
            let names = [("FULL_HD1", "蓝光", QualityRank.source), ("HD1", "超清", QualityRank.hd), ("SD1", "高清", QualityRank.sd), ("SD2", "标清", QualityRank.low)]
            for (key, name, rank) in names {
                let pair = (stream["flv_pull_url"][key].url, stream["hls_pull_url_map"][key].url)
                guard pair.0 != nil || pair.1 != nil else { continue }
                addresses[key] = pair
                qualities.append(Quality(id: key, name: name, rank: rank))
            }
        }
        qualities.sort { $0.rank > $1.rank }
        guard let wanted = QualityRank.pick(qualities, prefer: prefer, maxRank: maxRank), let pair = addresses[wanted.id] else { throw LiveError.offline }
        var sources = [StreamSource]()
        if let url = pair.flv { sources.append(StreamSource(kind: .flv, url: url, headers: headers, line: "FLV")) }
        if let url = pair.hls { sources.append(StreamSource(kind: .hls, url: url, headers: headers, line: "HLS")) }
        guard !sources.isEmpty else { throw LiveError.offline }
        return Playback(qualities: qualities, current: wanted, sources: sources)
    }

    static func rank(_ key: String) -> Int {
        switch key {
        case "origin": QualityRank.source
        case "uhd": QualityRank.fullHD
        case "hd": QualityRank.hd
        case "sd": QualityRank.sd
        default: QualityRank.low
        }
    }

    /// The chat only accepts connections made by Douyin's own page, so that page is opened out of sight and read along with.
    public func chat(_ id: String) -> AsyncStream<ChatEvent> { DouyinPage.chat(id) }
}

/// The anonymous visitor cookie that live.douyin.com sets on a first visit.
actor DouyinVisitor {
    static let shared = DouyinVisitor()
    private var saved: (at: Date, value: String)?
    private var asking: Task<String, any Error>?

    func cookie(renew: Bool) async throws -> String {
        if !renew, let saved, saved.at.timeIntervalSinceNow > -12 * 3600 { return saved.value }
        if let asking { return try await asking.value }
        let task = Task {
            let (_, response) = try await HTTP.send(HTTP.request("https://live.douyin.com/"))
            guard let value = HTTP.cookie("ttwid", in: response) else { throw LiveError.refused("没有访客标识") }
            return value
        }
        asking = task
        defer { asking = nil }
        let value = try await task.value
        saved = (.now, value)
        return value
    }
}
