import Foundation

public struct Twitch: LivePlatform {
    public static let shared = Twitch()
    public let platform = Platform.twitch
    /// The public id that twitch.tv's own pages use for signed-out visitors.
    private static let client = "kimne78kx3ncx6brgo4mv6wki5h1ko"

    static func login(_ id: String) throws -> String {
        let name = id.lowercased()
        guard (1...25).contains(name.count), name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { throw LiveError.notFound }
        return name
    }

    func ask(_ query: String, signedIn: Bool = false) async throws -> JSON {
        let body = try JSONSerialization.data(withJSONObject: ["query": query])
        var headers = ["Client-ID": Self.client, "Content-Type": "application/json"]
        if signedIn, let token = Accounts.current(.twitch)?.cookies["auth-token"] { headers["Authorization"] = "OAuth \(token)" }
        let answer = try await HTTP.json("https://gql.twitch.tv/gql", headers: headers, body: body)
        guard answer["data"].exists else { throw LiveError.refused(answer["errors"][0]["message"].string) }
        return answer["data"]
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        var all = [String: Result<RoomStatus, any Error>]()
        let valid = ids.filter { (try? Self.login($0)) != nil }
        for id in ids where !valid.contains(id) { all[id] = .failure(LiveError.notFound) }
        for start in stride(from: 0, to: valid.count, by: 30) {
            let part = Array(valid[start..<min(start + 30, valid.count)])
            let fields = "id login displayName profileImageURL(width:300) stream{title viewersCount createdAt previewImageURL(width:640,height:360) game{id displayName}} lastBroadcast{game{id displayName}} broadcastSettings{title language}"
            let query = "{" + part.enumerated().map { "u\($0.offset):user(login:\"\($0.element.lowercased())\"){\(fields)}" }.joined(separator: " ") + "}"
            do {
                let data = try await ask(query)
                for (index, id) in part.enumerated() {
                    let user = data["u\(index)"]
                    all[id] = user.exists ? .success(Self.status(id, user)) : .failure(LiveError.notFound)
                }
            } catch { for id in part { all[id] = .failure(error) } }
        }
        return all
    }

    static func status(_ id: String, _ user: JSON) -> RoomStatus {
        let stream = user["stream"], game = stream["game"].exists ? stream["game"] : user["lastBroadcast"]["game"]
        // The preview address never changes, so mark it by the minute to get a new picture.
        let minute = Int(Date.now.timeIntervalSince1970 / 60)
        return RoomStatus(key: RoomKey(.twitch, id), state: stream.exists ? .live : .offline,
                          name: user["displayName"].string, title: stream.exists ? stream["title"].string : user["broadcastSettings"]["title"].string,
                          category: stream["game"]["displayName"].string, avatar: user["profileImageURL"].url,
                          cover: stream["previewImageURL"].url.map { $0.appending(queryItems: [URLQueryItem(name: "t", value: String(minute))]) },
                          heat: stream["viewersCount"].int, startedAt: isoDate(stream["createdAt"].string), language: user["broadcastSettings"]["language"].string,
                          area: Area(id: game["id"].string, name: game["displayName"].string))
    }

    public func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus] {
        guard area.id.allSatisfy(\.isNumber) else { return [] }
        // The words go into the query as they are, so only letters may.
        let spoken = languages.filter { $0.count == 2 && $0.allSatisfy { $0.isASCII && $0.isLetter } }.map { $0.uppercased() }.joined(separator: ",")
        let fields = "title viewersCount createdAt previewImageURL(width:640,height:360) game{id displayName} broadcaster{login displayName profileImageURL(width:300) broadcastSettings{language}}"
        let data = try await ask("{game(id:\"\(area.id)\"){streams(first:30,options:{sort:VIEWER_COUNT\(spoken.isEmpty ? "" : ",broadcasterLanguages:[\(spoken)]")}){edges{node{\(fields)}}}}}")
        return data["game"]["streams"]["edges"].list.compactMap { Self.listed($0["node"]) }
    }

    static func listed(_ stream: JSON) -> RoomStatus? {
        let user = stream["broadcaster"], login = user["login"].string
        guard !login.isEmpty else { return nil }
        let minute = Int(Date.now.timeIntervalSince1970 / 60)
        return RoomStatus(key: RoomKey(.twitch, login), state: .live, name: user["displayName"].string, title: stream["title"].string, category: stream["game"]["displayName"].string,
                          avatar: user["profileImageURL"].url, cover: stream["previewImageURL"].url.map { $0.appending(queryItems: [URLQueryItem(name: "t", value: String(minute))]) },
                          heat: stream["viewersCount"].int, startedAt: isoDate(stream["createdAt"].string), language: user["broadcastSettings"]["language"].string,
                          area: Area(id: stream["game"]["id"].string, name: stream["game"]["displayName"].string))
    }

    /// The players that Twitch itself has. The one of its site opens with half a minute of advertisements, the others usually do not.
    private static let players = ["embed", "popout", "frontpage"]

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let login = try Self.login(id)
        var first: Playback?
        for player in Self.players {
            do {
                let found = try await playback(login, as: player, prefer: prefer, maxRank: maxRank)
                if await !Self.advertises(found) { return found }
                first = first ?? found
            } catch { if let first, !(error is CancellationError) { return first }; throw error }
        }
        // There is no way round it this time, so it is shown.
        guard let first else { throw LiveError.offline }
        return first
    }

    private static func advertises(_ playback: Playback) async -> Bool {
        guard let source = playback.sources.first, source.kind == .pieces, let text = try? await HTTP.text(source.url.absoluteString) else { return false }
        return PlaylistSound.pieces(text, at: source.url).last?.ad == true
    }

    private func playback(_ login: String, as player: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let data = try await Accounts.orVisitor(.twitch) { try await ask("{streamPlaybackAccessToken(channelName:\"\(login)\",params:{platform:\"web\",playerBackend:\"mediaplayer\",playerType:\"\(player)\"}){value signature}}", signedIn: true) }
        let token = data["streamPlaybackAccessToken"]
        guard !token["value"].string.isEmpty else { throw LiveError.notFound }
        let address = "https://usher.ttvnw.net/api/channel/hls/\(login).m3u8?" + HTTP.form([
            ("sig", token["signature"].string), ("token", token["value"].string), ("allow_source", "true"), ("allow_audio_only", "true"),
            ("fast_bread", "true"), ("p", String(Int.random(in: 1_000_000...9_999_999)))])
        do { return try HLSMaster.playback(try await HTTP.text(address), master: address, prefer: prefer, maxRank: maxRank) } catch LiveError.notFound { throw LiveError.offline }
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> {
        SocketChat.stream {
            let login = try Self.login(id)
            let user = try await ask("{user(login:\"\(login)\"){id}}")["user"]["id"].string
            let shelf = user.isEmpty ? EmoteShelf() : await EmoteShelf.open { await EmoteBook.shared.book(platform: .twitch, userID: user) }
            let marks = Shelf([String: ChatBadge]()) { await BadgeBook.twitch(login) }
            marks.want()
            return SocketPlan(
                url: URL(string: "wss://irc-ws.chat.twitch.tv:443")!,
                hello: [.text("CAP REQ :twitch.tv/tags twitch.tv/commands"), .text("NICK justinfan\(Int.random(in: 10_000...99_999))"), .text("JOIN #\(login)")],
                heartbeat: .text("PING :radar"), every: 60, silence: 150, read: { Self.read($0.string, book: shelf.book, marks: marks.value) })
        }
    }

    static func read(_ text: String, book: [String: URL], marks: [String: ChatBadge] = [:]) -> Decoded {
        var out = Decoded()
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("PING") { out.replies.append(.text("PONG" + line.dropFirst(4))); continue }
            var rest = line[...], tags = [String: String]()
            if rest.first == "@", let space = rest.firstIndex(of: " ") {
                for tag in rest[rest.index(after: rest.startIndex)..<space].split(separator: ";") {
                    let pair = tag.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    if pair.count == 2 { tags[String(pair[0])] = String(pair[1]) }
                }
                rest = rest[rest.index(after: space)...]
            }
            var nick = ""
            if rest.first == ":", let space = rest.firstIndex(of: " ") {
                nick = String(rest.dropFirst().prefix { $0 != "!" && $0 != " " })
                rest = rest[rest.index(after: space)...]
            }
            let command = rest.prefix { $0 != " " }
            let body = rest.range(of: " :").map { String(rest[$0.upperBound...]) } ?? ""
            switch command {
            case "366": out.events.append(.connected)
            case "PRIVMSG", "USERNOTICE":
                var said = body
                if said.hasPrefix("\u{1}ACTION ") { said = String(said.dropFirst(8).prefix { $0 != "\u{1}" }) }
                var parts = EmoteText.words(EmoteText.twitch(said, tag: tags["emotes"] ?? ""), book: book)
                let name = tags["display-name"].flatMap { $0.isEmpty ? nil : $0 } ?? nick
                var kind = ChatMessage.Kind.chat, tribute: Tribute?
                if command == "USERNOTICE" {
                    let notice = unescape(tags["system-msg"] ?? "")
                    guard !notice.isEmpty || !parts.isEmpty else { continue }
                    // A crowd of gifted subscriptions is announced as one and then again one by one.
                    if tags["msg-id"] == "subgift", tags["msg-param-community-gift-id"]?.isEmpty == false { continue }
                    kind = .notice
                    tribute = given(tags)
                    let words = tribute == nil ? notice : told(tribute!, tags)
                    if !words.isEmpty { parts = [.text(words + (parts.isEmpty ? "" : "："))] + parts }
                } else if let bits = tags["bits"], let count = Int(bits), count > 0 {
                    kind = .highlight
                    tribute = Tribute(.words, name: "Bits")
                    tribute?.price = "\(count) Bits"
                    tribute?.yuan = Double(count) * 0.07
                    tribute?.tier = [10_000, 5000, 1000, 100].first { count >= $0 } ?? 1
                    tribute?.seconds = count >= 5000 ? 120 : count >= 1000 ? 60 : count >= 100 ? 30 : 15
                    parts = withoutCheers(parts, count)
                }
                guard !parts.isEmpty || tribute != nil else { continue }
                out.events.append(.message(ChatMessage(
                    id: tags["id"] ?? UUID().uuidString, kind: kind, user: name, parts: parts,
                    userColor: Bilibili.hex(tags["color"] ?? ""), badges: badges(tags, marks), tribute: tribute)))
            case "CLEARMSG": if let id = tags["target-msg-id"] { out.events.append(.remove(id: id)) }
            default: break
            }
        }
        return out
    }

    private static func badges(_ tags: [String: String], _ marks: [String: ChatBadge]) -> [ChatBadge] {
        (tags["badges"] ?? "").split(separator: ",").compactMap { item in
            let key = String(item), kind = item.prefix { $0 != "/" }
            if kind == "subscriber" || kind == "founder" {
                // The picture stands for a step; the exact months are told apart.
                let months = (tags["badge-info"] ?? "").firstMatch(#"(?:subscriber|founder)/([0-9]+)"#).flatMap { Int($0) }
                return ChatBadge(kind == "founder" ? .founder : .subscriber, "订阅", level: months, picture: marks[key]?.picture)
            }
            if let mark = marks[key] { return mark }
            return switch kind {
            case "broadcaster": ChatBadge(.owner, "主播")
            case "moderator", "lead_moderator": ChatBadge(.moderator, "管理")
            case "vip": ChatBadge(.vip, "VIP")
            case "partner": ChatBadge(.verified, "认证")
            case "staff": ChatBadge(.staff, "Twitch 员工")
            default: nil
            }
        }
    }

    private static func given(_ tags: [String: String]) -> Tribute? {
        func number(_ key: String) -> Int { Int(tags["msg-param-" + key] ?? "") ?? 0 }
        let plan = tags["msg-param-sub-plan"] ?? "", step = Int(plan) ?? 1000
        var tribute: Tribute
        switch tags["msg-id"] {
        case "sub", "resub":
            tribute = Tribute(.member, name: "订阅")
            tribute.count = max(1, number("cumulative-months"))
            tribute.price = plan == "Prime" ? "Prime" : "\(step / 1000) 级"
        case "subgift", "submysterygift":
            tribute = Tribute(.member, name: "赠送订阅")
            tribute.count = max(1, number("mass-gift-count"))
            tribute.price = "\(tribute.count) 份"
        case "raid":
            tribute = Tribute(.raid, name: "带队来访")
            tribute.count = number("viewerCount")
        default: return nil
        }
        tribute.tier = step
        return tribute
    }

    private static func told(_ tribute: Tribute, _ tags: [String: String]) -> String {
        switch tags["msg-id"] {
        case "raid": "带着 \(tribute.count) 位观众来了"
        case "submysterygift": "送出 \(tribute.count) 份订阅"
        case "subgift": "送给 \(tags["msg-param-recipient-display-name"] ?? "一位观众") 一份订阅"
        default: tribute.count > 1 ? "已订阅 \(tribute.count) 个月" : "订阅了频道"
        }
    }

    /// `Cheer100` is how the bits were typed, not something that was said.
    static func withoutCheers(_ parts: [ChatPart], _ bits: Int) -> [ChatPart] {
        var left = bits
        return parts.compactMap { part in
            guard case .text(let text) = part else { return part }
            let words = text.split(separator: " ", omittingEmptySubsequences: false).filter { word in
                let digits = word.reversed().prefix { $0.isASCII && $0.isNumber }.count
                guard digits > 0, digits < word.count, word.dropLast(digits).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), let count = Int(word.suffix(digits)), count > 0, count <= left else { return true }
                left -= count
                return false
            }
            let rest = words.joined(separator: " ")
            return rest.trimmingCharacters(in: .whitespaces).isEmpty ? nil : .text(rest)
        }
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s", with: " ").replacingOccurrences(of: "\\:", with: ";").replacingOccurrences(of: "\\\\", with: "\\")
    }
}

func isoDate(_ text: String) -> Date? {
    guard !text.isEmpty else { return nil }
    let format = ISO8601DateFormatter()
    if let date = format.date(from: text) { return date }
    format.formatOptions.insert(.withFractionalSeconds)
    return format.date(from: text)
}

/// Reads the list of variants in a master playlist.
enum HLSMaster {
    static func playback(_ text: String, master: String, prefer: String?, maxRank: Int) throws -> Playback {
        guard text.hasPrefix("#EXTM3U"), let root = URL(string: master) else { throw LiveError.unreadable("播放列表") }
        let auto = Quality(id: "auto", name: "自动", rank: 0)
        var names = [String: String](), urls = ["auto": root], qualities = [Quality](), pending: String?
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-MEDIA:"), let group = line.firstMatch(#"GROUP-ID="([^"]*)""#), let name = line.firstMatch(#"NAME="([^"]*)""#) {
                names[group] = name
            } else if line.hasPrefix("#EXT-X-STREAM-INF:") { pending = line } else if !line.hasPrefix("#"), let info = pending {
                pending = nil
                guard let url = URL(string: line, relativeTo: root)?.absoluteURL else { continue }
                let height = Int(info.firstMatch(#"RESOLUTION=[0-9]+x([0-9]+)"#) ?? "") ?? 0
                let fps = Double(info.firstMatch(#"FRAME-RATE=([0-9.]+)"#) ?? "") ?? 0
                let group = info.firstMatch(#"VIDEO="([^"]*)""#) ?? ""
                let first = qualities.isEmpty
                let label = height == 0 ? "仅音频" : "\(height)p\(fps > 40 ? String(Int(fps.rounded())) : "")"
                let source = group == "chunked" || names[group]?.contains("source") == true || (group.isEmpty && first)
                let id = group.isEmpty ? label : group
                guard urls[id] == nil else { continue }
                urls[id] = url
                qualities.append(Quality(id: id, name: source ? "原画 \(label)" : label,
                                         rank: height == 0 ? -1 : source ? QualityRank.source : min(QualityRank.fullHD, QualityRank.of(height: height))))
            }
        }
        qualities.append(auto)
        let playable = qualities.filter { $0.rank > 0 }
        let wanted = prefer.flatMap { id in qualities.first { $0.id == id } } ?? QualityRank.pick(playable, prefer: nil, maxRank: maxRank) ?? auto
        let sound = qualities.filter { $0.id != "auto" }.min { $0.rank < $1.rank }.flatMap { urls[$0.id] }
        // Followed piece by piece, as close to live as the line allows. Only a single quality can be.
        var sources = wanted.id == "auto" ? [] : [StreamSource(kind: .pieces, url: urls[wanted.id] ?? root, line: "低延迟线路")]
        // The same picture with the system's player, about six seconds behind, and without any shortcut, for when these do not hold.
        sources.append(StreamSource(kind: .hls, url: urls[wanted.id] ?? root, line: "系统播放器", early: true, sound: sound))
        sources.append(StreamSource(kind: .hls, url: urls[wanted.id] ?? root, line: "标准线路", sound: sound))
        if wanted.id != "auto" { sources.append(StreamSource(kind: .hls, url: root, line: "自动画质", sound: sound)) }
        return Playback(qualities: qualities, current: wanted, sources: sources)
    }
}
