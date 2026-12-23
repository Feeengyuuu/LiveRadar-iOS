import Foundation

public struct Kick: LivePlatform {
    public static let shared = Kick()
    public let platform = Platform.kick

    static func slug(_ id: String) throws -> String {
        let name = id.lowercased()
        guard (1...40).contains(name.count), name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { throw LiveError.notFound }
        return name
    }

    func channel(_ id: String) async throws -> JSON {
        let answer = try await HTTP.json("https://kick.com/api/v2/channels/\(try Self.slug(id))", headers: ["Accept": "application/json"])
        guard answer["id"].int != nil else { throw LiveError.notFound }
        return answer
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        await eachRoom(ids, limit: 3) { Self.status($0, try await channel($0)) }
    }

    static func status(_ id: String, _ channel: JSON) -> RoomStatus {
        let stream = channel["livestream"], live = stream.exists && (stream["is_live"].exists ? stream["is_live"].bool : true)
        let kind = stream["categories"][0].exists ? stream["categories"][0] : channel["recent_categories"][0]
        return RoomStatus(key: RoomKey(.kick, id), state: live ? .live : .offline, name: channel["user"]["username"].string,
                          title: live ? stream["session_title"].string : "", category: stream["categories"][0]["name"].string,
                          avatar: channel["user"]["profile_pic"].url,
                          cover: live ? stream["thumbnail"]["url"].url ?? stream["thumbnail"]["src"].url : channel["offline_banner_image"]["src"].url,
                          heat: live ? stream["viewer_count"].int ?? stream["viewers"].int : nil,
                          startedAt: live ? bilibiliStyleUTC(stream["start_time"].string) ?? isoDate(stream["created_at"].string) : nil,
                          language: stream["language"].string, area: Area(id: kind["id"].string, name: kind["name"].string))
    }

    public func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus] {
        // It takes one language at a time.
        var found = [RoomStatus]()
        for language in languages.isEmpty ? [""] : Array(languages.prefix(2)) {
            var query = [("limit", "30"), ("sort", "viewer_count_desc"), ("category_id", area.id)]
            if !language.isEmpty { query.append(("language", language.lowercased())) }
            let answer = try await HTTP.json("https://web.kick.com/api/v1/livestreams", query: query, headers: ["Accept": "application/json"])
            found += answer["data"]["livestreams"].list.map { Self.listed($0, area) }
        }
        return found.sorted { ($0.heat ?? 0) > ($1.heat ?? 0) }
    }

    static func listed(_ stream: JSON, _ area: Area) -> RoomStatus {
        let owner = stream["channel"]
        return RoomStatus(key: RoomKey(.kick, owner["slug"].string), state: .live, name: owner["username"].string, title: stream["title"].string, category: area.name,
                          avatar: owner["profile_pic"].url, cover: stream["thumbnail"]["src"].url, heat: stream["viewer_count"].int,
                          startedAt: isoDate(stream["start_time"].string), language: stream["language"].string, area: area)
    }

    private static func bilibiliStyleUTC(_ text: String) -> Date? { isoDate(text.replacingOccurrences(of: " ", with: "T") + (text.hasSuffix("Z") ? "" : "Z")) }

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let channel = try await channel(id)
        guard channel["livestream"].exists else { throw LiveError.offline }
        guard let url = channel["playback_url"].url else { throw LiveError.unreadable("播放地址") }
        do { return try HLSMaster.playback(try await HTTP.text(url.absoluteString), master: url.absoluteString, prefer: prefer, maxRank: maxRank) } catch LiveError.notFound { throw LiveError.offline }
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> {
        SocketChat.stream {
            let channel = try await channel(id)
            guard let room = channel["chatroom"]["id"].int else { throw LiveError.unreadable("聊天室") }
            let guest = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let answer = try await HTTP.json("https://mobile.kick.com/api/v1/realtime/auth/connection",
                                             headers: ["Accept": "application/json", "Content-Type": "application/json"],
                                             body: try JSONSerialization.data(withJSONObject: ["client_id": guest]))
            let token = answer["data"]["token"].string
            guard !token.isEmpty else { throw LiveError.refused("游客聊天令牌") }
            let user = channel["user_id"].string, shelf = await EmoteShelf.open { await EmoteBook.shared.book(platform: .kick, userID: user) }
            let hello = String(decoding: try JSONSerialization.data(withJSONObject: ["id": 1, "connect": ["token": token]] as [String: Any]), as: UTF8.self)
            return SocketPlan(url: URL(string: "wss://realtime.us-east-1.platform.kick.com/connection/websocket")!,
                              hello: [.text(hello)], every: 15, silence: 60, read: { Self.read($0.string, room: room, book: shelf.book) })
        }
    }

    static func read(_ text: String, room: Int, book: [String: URL]) -> Decoded {
        var out = Decoded()
        for line in text.split(separator: "\n") {
            if line == "{}" { out.replies.append(.text("{}")); continue }
            guard let json = try? JSON(text: String(line)) else { continue }
            if json["id"].int == 1, json["connect"].exists {
                out.replies.append(.text("{\"id\":2,\"subscribe\":{\"channel\":\"chatrooms.\(room).v2\"}}"))
            } else if json["id"].int == 2, json["subscribe"].exists { out.events.append(.connected) }
            let push = json["push"]["pub"]["data"]
            guard push.exists else { continue }
            let event = push["event"].string
            let data = push["data"].raw is String ? (try? JSON(text: push["data"].string)) ?? JSON(nil) : push["data"].exists ? push["data"] : push
            if event.contains("ChatMessage") || (event.isEmpty && data["content"].exists) {
                let content = data["content"].string, sender = data["sender"]
                guard !content.isEmpty else { continue }
                let badges = sender["identity"]["badges"].list
                let months = badges.first { $0["type"].string == "subscriber" }?["count"].int
                out.events.append(.message(ChatMessage(
                    id: data["id"].string, user: sender["username"].string, parts: EmoteText.words(EmoteText.kick(content), book: book),
                    userColor: Bilibili.hex(sender["identity"]["color"].string),
                    badge: badges.contains { $0["type"].string == "moderator" } ? "管理" : months.map { "订阅 \($0)" })))
            } else if event.contains("MessageDeleted") { out.events.append(.remove(id: data["message"]["id"].string)) }
        }
        return out
    }
}
