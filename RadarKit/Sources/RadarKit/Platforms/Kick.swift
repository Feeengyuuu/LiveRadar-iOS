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
                          cover: live ? picture(channel["id"]) ?? stream["thumbnail"]["url"].url ?? stream["thumbnail"]["src"].url : channel["offline_banner_image"]["src"].url,
                          heat: live ? stream["viewer_count"].int ?? stream["viewers"].int : nil,
                          startedAt: live ? bilibiliStyleUTC(stream["start_time"].string) ?? isoDate(stream["created_at"].string) : nil,
                          language: stream["language"].string, area: Area(id: kind["id"].string, name: kind["name"].string))
    }

    /// What is on right now. The channel itself no longer names it. The address never changes and takes nothing extra, so the minute stands behind a #, which stays here.
    static func picture(_ channel: JSON, at now: Date = Date()) -> URL? {
        channel.int.flatMap { URL(string: "https://web.kick.com/api/v1/channels/\($0)/thumbnail.jpeg?height=720#\(Int(now.timeIntervalSince1970 / 60))") }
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
                          avatar: owner["profile_pic"].url, cover: picture(owner["id"]) ?? stream["thumbnail"]["src"].url, heat: stream["viewer_count"].int,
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
            let marks = Self.subscriberBadges(channel), number = channel["id"].int ?? 0
            let hello = String(decoding: try JSONSerialization.data(withJSONObject: ["id": 1, "connect": ["token": token]] as [String: Any]), as: UTF8.self)
            return SocketPlan(url: URL(string: "wss://realtime.us-east-1.platform.kick.com/connection/websocket")!,
                              hello: [.text(hello)], every: 15, silence: 60, read: { Self.read($0.string, room: room, channel: number, book: shelf.book, marks: marks) })
        }
    }

    /// The channel's own subscriber pictures, by the months they start at.
    static func subscriberBadges(_ channel: JSON) -> [(months: Int, picture: URL)] {
        channel["subscriber_badges"].list.compactMap { item in item["badge_image"]["src"].url.map { (item["months"].int ?? 0, $0) } }.sorted { $0.months < $1.months }
    }

    private static func badges(_ identity: JSON, _ marks: [(months: Int, picture: URL)]) -> [ChatBadge] {
        let own = identity["badges"].list.compactMap { item -> ChatBadge? in
            let count = item["count"].int
            return switch item["type"].string {
            case "broadcaster": ChatBadge(.owner, "主播")
            case "moderator": ChatBadge(.moderator, "管理")
            case "vip": ChatBadge(.vip, "VIP")
            case "og": ChatBadge(.founder, "OG")
            case "founder": ChatBadge(.founder, "创始订阅")
            case "verified": ChatBadge(.verified, "认证")
            case "staff": ChatBadge(.staff, "Kick 员工")
            case "sub_gifter": ChatBadge(.gifter, "送出订阅", level: count)
            case "subscriber": ChatBadge(.subscriber, "订阅", level: count, picture: marks.last { $0.months <= count ?? 1 }?.picture)
            default: nil
            }
        }
        let general = identity["badges_v2"].list.compactMap { item in
            item["image_url"].url.map { ChatBadge(.picture, item["name"].string == "level" ? "等级" : item["name"].string, level: item["metadata"]["level"].int, picture: $0) }
        }
        return own + general
    }

    /// Joining, staying and giving, none of which carry a chat message.
    private static func gift(_ event: String, _ data: JSON) -> ChatMessage? {
        switch event {
        case "KicksGifted":
            let gift = data["gift"], amount = gift["amount"].int ?? 0, said = data["message"].string, who = data["sender"]
            guard amount > 0 else { return nil }
            let slug = gift["gift_id"].string.replacingOccurrences(of: "_", with: "-")
            var tribute = Tribute(said.isEmpty ? .gift : .words, name: gift["name"].string)
            tribute.price = "\(amount) KICKs"
            // A hundred are sold for a dollar.
            tribute.yuan = Double(amount) * 0.07
            tribute.picture = slug.isEmpty ? nil : URL(string: "https://files.kick.com/kicks/gifts/\(HTTP.escape(slug)).webp")
            tribute.seconds = max(20, gift["pinned_time"].int.map { $0 > 10_000 ? $0 / 1_000_000_000 : $0 } ?? 0)
            return ChatMessage(id: data["gift_transaction_id"].string.isEmpty ? UUID().uuidString : data["gift_transaction_id"].string, kind: said.isEmpty ? .gift : .highlight, user: who["username"].string,
                               parts: said.isEmpty ? [.text("送出 \(gift["name"].string)")] : EmoteText.kick(said), userColor: Bilibili.hex(who["username_color"].string), tribute: tribute)
        case "SubscriptionEvent":
            let months = max(1, data["months"].int ?? 1)
            var tribute = Tribute(.member, name: "订阅")
            tribute.count = months
            return ChatMessage(id: "sub-\(data["username"].string)-\(months)", kind: .notice, user: data["username"].string, parts: [.text(months > 1 ? "已订阅 \(months) 个月" : "订阅了频道")], tribute: tribute)
        case "GiftedSubscriptionsEvent":
            let count = max(1, data["gifted_usernames"].list.count)
            var tribute = Tribute(.member, name: "赠送订阅")
            tribute.count = count
            tribute.price = "\(count) 份"
            return ChatMessage(kind: .notice, user: data["gifter_username"].string.isEmpty ? "匿名观众" : data["gifter_username"].string, parts: [.text("送出 \(count) 份订阅")], tribute: tribute)
        case "StreamHostEvent", "StreamHostedEvent":
            let count = data["number_viewers"].int ?? 0
            var tribute = Tribute(.raid, name: "带队来访")
            tribute.count = count
            return ChatMessage(kind: .notice, user: data["host_username"].string, parts: [.text("带着 \(count) 位观众来了")], tribute: tribute)
        default: return nil
        }
    }

    static func read(_ text: String, room: Int, channel: Int = 0, book: [String: URL], marks: [(months: Int, picture: URL)] = []) -> Decoded {
        var out = Decoded()
        for line in text.split(separator: "\n") {
            if line == "{}" { out.replies.append(.text("{}")); continue }
            guard let json = try? JSON(text: String(line)) else { continue }
            if json["id"].int == 1, json["connect"].exists {
                // Comments come on the first, gifts and subscriptions on the others.
                for (index, name) in ["chatrooms.\(room).v2", "channel_\(channel)", "chatroom_\(room)"].enumerated() {
                    out.replies.append(.text("{\"id\":\(2 + index),\"subscribe\":{\"channel\":\"\(name)\"}}"))
                }
            } else if json["id"].int == 2, json["subscribe"].exists { out.events.append(.connected) }
            let push = json["push"]["pub"]["data"]
            guard push.exists else { continue }
            let event = push["event"].string
            let data = push["data"].raw is String ? (try? JSON(text: push["data"].string)) ?? JSON(nil) : push["data"].exists ? push["data"] : push
            if event.contains("ChatMessage") || (event.isEmpty && data["content"].exists) {
                let content = data["content"].string, sender = data["sender"]
                guard !content.isEmpty else { continue }
                out.events.append(.message(ChatMessage(
                    id: data["id"].string, user: sender["username"].string, parts: EmoteText.words(EmoteText.kick(content), book: book),
                    userColor: Bilibili.hex(sender["identity"]["color"].string), badges: badges(sender["identity"], marks))))
            } else if event.contains("MessageDeleted") { out.events.append(.remove(id: data["message"]["id"].string)) } else if let given = gift(event.split(separator: "\\").last.map(String.init) ?? "", data) { out.events.append(.message(given)) }
        }
        return out
    }
}
