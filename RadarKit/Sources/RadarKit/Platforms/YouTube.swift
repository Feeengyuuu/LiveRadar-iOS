import Foundation

public struct YouTube: LivePlatform {
    public static let shared = YouTube()
    public let platform = Platform.youtube

    private func page(_ id: String) async throws -> String {
        let path: String
        if id.wholeMatch(of: /UC[\w-]{22}/) != nil { path = "channel/\(id)" } else if id.wholeMatch(of: /@?[\w.-]{3,40}/) != nil { path = id.hasPrefix("@") ? id : "@\(id)" } else { throw LiveError.notFound }
        return try await HTTP.text("https://www.youtube.com/\(path)/live", headers: ["Accept-Language": "en-US,en;q=0.8"])
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        await eachRoom(ids, limit: 2) { try Self.status($0, try await page($0)) }
    }

    static func details(_ page: String) -> JSON {
        page.jsonObject(after: "ytInitialPlayerResponse = ").flatMap { try? JSON(text: $0) }?["videoDetails"] ?? JSON(nil)
    }

    static func status(_ id: String, _ page: String) throws -> RoomStatus {
        let video = details(page), own = !id.hasPrefix("UC") || video["channelId"].string == id
        let live = video["isLive"].bool && own
        func meta(_ name: String) -> String { page.firstMatch("<meta property=\"og:\(name)\" content=\"([^\"]*)\"")?.htmlUnescaped ?? "" }
        let name = live ? video["author"].string : video.exists ? "" : meta("title")
        guard live || video.exists || !name.isEmpty else { throw LiveError.notFound }
        let face = live ? page.firstMatch(#""videoOwnerRenderer":\{"thumbnail":\{"thumbnails":\[\{"url":"([^"]+)""#)?.replacingOccurrences(of: "=s48-", with: "=s176-") : video.exists ? nil : meta("image")
        var started: Date?
        if live, let ago = page.firstMatch(#"Started streaming ([0-9]+) (?:second|minute|hour)s? ago"#).flatMap(Double.init) {
            let unit = page.firstMatch(#"Started streaming [0-9]+ (second|minute|hour)"#)
            started = .now.addingTimeInterval(-ago * (unit == "hour" ? 3600 : unit == "minute" ? 60 : 1))
        }
        return RoomStatus(key: RoomKey(.youtube, id), state: live ? .live : .offline, name: name, title: live ? video["title"].string : "",
                          avatar: face.flatMap { JSON($0).url },
                          cover: live ? URL(string: "https://i.ytimg.com/vi/\(video["videoId"].string)/hqdefault_live.jpg") : nil,
                          heat: live ? page.firstMatch(#""originalViewCount":"([0-9]+)""#).flatMap(Int.init) : nil, startedAt: started)
    }

    /// YouTube refuses direct stream requests, so its own embedded player is used.
    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let video = Self.details(try await page(id))
        guard video["isLive"].bool, video["videoId"].string.wholeMatch(of: /[\w-]{11}/) != nil,
              let url = URL(string: "https://www.youtube.com/embed/\(video["videoId"].string)?playsinline=1&autoplay=1&rel=0") else { throw LiveError.offline }
        return Playback(qualities: [], current: nil, sources: [StreamSource(kind: .embed, url: url, line: "YouTube 播放器")])
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2000)) { output in
            let task = Task {
                var wait = 2
                while !Task.isCancelled {
                    do { try await poll(id, output) { wait = 2 } } catch {
                        if Task.isCancelled { break }
                        output.yield(.waiting(seconds: wait, reason: error.localizedDescription))
                    }
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(60, wait * 2)
                }
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private func poll(_ id: String, _ output: AsyncStream<ChatEvent>.Continuation, _ worked: () -> Void) async throws {
        let page = try await page(id)
        guard let key = page.firstMatch(#""INNERTUBE_API_KEY":"([^"]+)""#), let version = page.firstMatch(#""INNERTUBE_CLIENT_VERSION":"([^"]+)""#),
              let start = page.range(of: "\"liveChatRenderer\":{"),
              var next = String(page[start.upperBound...].prefix(4000)).firstMatch(#""continuation":"([^"]+)""#) else { throw LiveError.offline }
        output.yield(.connected)
        while !Task.isCancelled {
            let body: [String: Any] = ["context": ["client": ["clientName": "WEB", "clientVersion": version, "hl": "en"]], "continuation": next]
            let answer = try await HTTP.json("https://www.youtube.com/youtubei/v1/live_chat/get_live_chat?key=\(HTTP.escape(key))&prettyPrint=false",
                                             headers: ["Content-Type": "application/json"], body: try JSONSerialization.data(withJSONObject: body))
            let chat = answer["continuationContents"]["liveChatContinuation"]
            guard chat.exists else { throw LiveError.offline }
            for action in chat["actions"].list {
                if let message = Self.message(action["addChatItemAction"]["item"]) ?? Self.standing(action["addLiveChatTickerItemAction"]["item"]) { output.yield(.message(message)) }
                if action["removeChatItemAction"].exists { output.yield(.remove(id: action["removeChatItemAction"]["targetItemId"].string)) }
            }
            worked()
            let follow = chat["continuations"][0]
            let data = follow["invalidationContinuationData"].exists ? follow["invalidationContinuationData"] : follow["timedContinuationData"]
            guard !data["continuation"].string.isEmpty else { throw LiveError.offline }
            next = data["continuation"].string
            try await Task.sleep(for: .milliseconds(min(5000, max(1000, data["timeoutMs"].int ?? 2000))))
        }
    }

    /// The row of paid messages above the chat, which also holds those from before one came in.
    static func standing(_ item: JSON) -> ChatMessage? {
        let row = item["liveChatTickerPaidMessageItemRenderer"]
        guard var message = message(row["showItemEndpoint"]["showLiveChatItemEndpoint"]["renderer"]), let whole = row["fullDurationSec"].int, let left = row["durationSec"].int, left > 3 else { return nil }
        message.tribute?.seconds = whole
        message.at = .now - Double(max(0, whole - left))
        return message
    }

    static func message(_ item: JSON) -> ChatMessage? {
        let paid = item["liveChatPaidMessageRenderer"], sticker = item["liveChatPaidStickerRenderer"], member = item["liveChatMembershipItemRenderer"]
        let crowd = item["liveChatSponsorshipsGiftPurchaseAnnouncementRenderer"]["header"]["liveChatSponsorshipsHeaderRenderer"]
        let body = [paid, sticker, member, crowd].first { $0.exists } ?? item["liveChatTextMessageRenderer"]
        guard body.exists else { return nil }
        var parts = parts(body["message"]), kind = ChatMessage.Kind.chat, tribute: Tribute?
        let face = body["authorPhoto"]["thumbnails"].list.last?["url"].url
        func color(_ key: String) -> UInt32? { body[key].int.map { UInt32(truncatingIfNeeded: $0) & 0xFF_FFFF } }
        if paid.exists || sticker.exists {
            kind = .highlight
            var given = Tribute(.words, name: paid.exists ? "Super Chat" : "Super Sticker")
            given.price = body["purchaseAmountText"]["simpleText"].string
            given.head = color("headerBackgroundColor") ?? color("moneyChipBackgroundColor")
            given.body = color("bodyBackgroundColor") ?? color("backgroundColor")
            given.seconds = stays[given.head ?? 0] ?? 60
            given.picture = sticker["sticker"]["thumbnails"].list.last?["url"].url
            tribute = given
        } else if member.exists {
            kind = .notice
            tribute = Tribute(.member, name: "会员")
            let milestone = Self.parts(member["headerPrimaryText"])
            if let months = milestone.compactMap({ if case .text(let text) = $0 { text.firstMatch("([0-9]+)").flatMap { Int($0) } } else { nil } }).first { tribute?.count = months }
            parts = [.text(milestone.isEmpty ? "加入了会员" : "已是会员 \(tribute?.count ?? 1) 个月") ] + (parts.isEmpty ? [] : [.text("：")] + parts)
        } else if crowd.exists {
            kind = .notice
            let count = Self.parts(crowd["primaryText"]).compactMap { if case .text(let text) = $0 { text.firstMatch("([0-9]+)").flatMap { Int($0) } } else { nil } }.first ?? 1
            tribute = Tribute(.member, name: "赠送会员")
            tribute?.count = count
            tribute?.price = "\(count) 份"
            parts = [.text("送出 \(count) 份会员")]
        }
        guard tribute != nil || !parts.isEmpty else { return nil }
        tribute?.avatar = face
        let id = body["id"].string.isEmpty ? item["liveChatSponsorshipsGiftPurchaseAnnouncementRenderer"]["id"].string : body["id"].string
        return ChatMessage(id: id.isEmpty ? UUID().uuidString : id, kind: kind, user: body["authorName"]["simpleText"].string, parts: parts, badges: badges(body["authorBadges"]), tribute: tribute)
    }

    private static func parts(_ text: JSON) -> [ChatPart] {
        text["runs"].list.compactMap { run -> ChatPart? in
            if run["text"].exists { return .text(run["text"].string) }
            let emoji = run["emoji"]
            if !emoji["isCustomEmoji"].bool, !emoji["emojiId"].string.isEmpty { return .text(emoji["emojiId"].string) }
            guard let url = emoji["image"]["thumbnails"].list.last?["url"].url else { return nil }
            return .emote(name: emoji["shortcuts"][0].string, url: url)
        }
    }

    private static func badges(_ list: JSON) -> [ChatBadge] {
        list.list.compactMap { item in
            let badge = item["liveChatAuthorBadgeRenderer"]
            // A channel's members carry its own picture.
            if let url = badge["customThumbnail"]["thumbnails"].list.last?["url"].url { return ChatBadge(.picture, "会员", picture: url) }
            return switch badge["icon"]["iconType"].string {
            case "OWNER": ChatBadge(.owner, "主播")
            case "MODERATOR": ChatBadge(.moderator, "管理")
            case "VERIFIED": ChatBadge(.verified, "认证")
            default: nil
            }
        }
    }

    /// The colour of the head tells how much was paid, and with it how long it stays.
    private static let stays: [UInt32: Int] = [0x1565C0: 15, 0x00B8D4: 30, 0x00BFA5: 120, 0xFFB300: 300, 0xE65100: 600, 0xC2185B: 1800, 0xD00000: 3600]
}
