import Foundation

public struct Streamer: Codable, Hashable, Sendable, Identifiable {
    /// Kept as text so that a list naming a platform this app lacks loses nothing.
    public var platform: String
    public var roomId: String
    public var name: String
    public var avatar: URL?
    public var favourite: Bool
    public var note: String?

    public init(platform: String, roomId: String, name: String, avatar: URL? = nil, favourite: Bool = false, note: String? = nil) {
        self.platform = platform
        self.roomId = roomId
        self.name = name
        self.avatar = avatar
        self.favourite = favourite
        self.note = note
    }
    public init(_ key: RoomKey, name: String, avatar: URL? = nil) {
        self.init(platform: key.platform.rawValue, roomId: key.id, name: name, avatar: avatar)
    }
    public var id: String { platform + "|" + roomId.lowercased() }
    public var key: RoomKey? { Platform(rawValue: platform).map { RoomKey($0, roomId) } }
}

/// The shared streamer-list format, version 1: a JSON object with `entries`.
public enum StreamerList {
    static let limit = 20 << 20
    static let star = "star"

    /// Entries without a platform, room or name are skipped. Unknown fields are ignored.
    public static func read(_ data: Data) throws -> [Streamer] {
        guard data.count <= limit else { throw LiveError.unreadable("名单太大") }
        guard let root = try? JSON(data: data), root["entries"].exists else { throw LiveError.unreadable("不是主播名单文件") }
        guard root["schemaVersion"].int ?? 1 == 1 else { throw LiveError.unreadable("名单版本 \(root["schemaVersion"].string)") }
        let stars = Set(root["sections"].list.filter { section in
            [star, "fav", "favorite", "favourite"].contains(section["id"].string.lowercased()) || section["name"].string.contains("星标") || section["name"].string.contains("收藏")
        }.map { $0["id"].string })
        var seen = Set<String>()
        return root["entries"].list.compactMap { item in
            let platform = item["platform"].string.trimmingCharacters(in: .whitespaces).lowercased()
            let room = item["roomId"].string.trimmingCharacters(in: .whitespaces), name = item["name"].string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !platform.isEmpty, !room.isEmpty, !name.isEmpty else { return nil }
            let note = item["note"].string
            let streamer = Streamer(platform: platform, roomId: room, name: name, avatar: item["avatar"].url,
                                    favourite: item["sections"].list.contains { stars.contains($0.string) }, note: note.isEmpty ? nil : note)
            return seen.insert(streamer.id).inserted ? streamer : nil
        }
    }

    public static func write(_ streamers: [Streamer], name: String = "LiveRadar") throws -> Data {
        let entries = streamers.map { streamer -> [String: Any] in
            var item: [String: Any] = ["platform": streamer.platform, "roomId": streamer.roomId, "name": streamer.name]
            if let avatar = streamer.avatar { item["avatar"] = avatar.absoluteString }
            if let note = streamer.note { item["note"] = note }
            if streamer.favourite { item["sections"] = [star] }
            return item
        }
        let root: [String: Any] = ["schemaVersion": 1, "name": name, "author": ["name": "LiveRadar"], "updatedAt": ISO8601DateFormatter().string(from: .now),
                                   "sections": [["id": star, "name": "星标"]], "entries": entries]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

/// Finds a room in a pasted link or share text.
public enum RoomLink {
    public static func parse(_ text: String) -> RoomKey? {
        guard let found = text.range(of: #"(?:https?://)?[A-Za-z0-9.-]+\.(?:com|tv|cn)/[^\s，。]+"#, options: .regularExpression) else { return nil }
        var address = String(text[found])
        if !address.hasPrefix("http") { address = "https://" + address }
        guard let url = URL(string: address), let host = url.host()?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        func site(_ name: String) -> Bool { host == name || host.hasSuffix("." + name) }
        guard let first = path.first else { return nil }
        if site("live.bilibili.com") {
            let id = ["h5", "blanc"].contains(first) && path.count > 1 ? path[1] : first
            return id.allSatisfy(\.isNumber) ? RoomKey(.bilibili, id) : nil
        }
        if site("douyu.com") {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            if let room = query?.first(where: { $0.name == "rid" })?.value { return RoomKey(.douyu, room) }
            return first == "topic" ? nil : RoomKey(.douyu, first == "beta" && path.count > 1 ? path[1] : first)
        }
        if site("huya.com") { return RoomKey(.huya, first) }
        if site("live.douyin.com") { return RoomKey(.douyin, first) }
        if site("twitch.tv") { return ["videos", "directory", "p"].contains(first) ? nil : RoomKey(.twitch, first.lowercased()) }
        if site("kick.com") { return ["browse", "video", "category"].contains(first) ? nil : RoomKey(.kick, first.lowercased()) }
        if site("live.acfun.cn") { return path.count > 1 && first == "live" ? RoomKey(.acfun, path[1]) : nil }
        if site("live.kuaishou.com") { return path.count > 1 && first == "u" ? RoomKey(.kuaishou, path[1]) : nil }
        if site("yy.com") { return first.allSatisfy(\.isNumber) ? RoomKey(.yy, path.count > 1 && path[1] != first && path[1].allSatisfy(\.isNumber) ? "\(first)_\(path[1])" : first) : nil }
        if site("tiktok.com") { return first.hasPrefix("@") && first.count > 1 ? RoomKey(.tiktok, String(first.dropFirst()).lowercased()) : nil }
        if site("rumble.com") {
            if ["c", "user"].contains(first) { return path.count > 1 ? RoomKey(.rumble, first == "c" ? path[1] : "user_" + path[1]) : nil }
            return first.firstMatch("^(v[0-9a-z]{6})-").map { RoomKey(.rumble, $0) }
        }
        if site("tv.cctv.com") { return path.count > 1 && first == "live" ? RoomKey(.cctv, path[1]) : nil }
        if site("miguvideo.com") { return path.last.flatMap { $0.count > 5 && $0.allSatisfy(\.isNumber) ? RoomKey(.migu, $0) : nil } }
        if site("youtube.com") {
            if first.hasPrefix("@") { return RoomKey(.youtube, first) }
            return first == "channel" && path.count > 1 ? RoomKey(.youtube, path[1]) : nil
        }
        return nil
    }
}
