import Foundation

public struct Bilibili: LivePlatform {
    public static let shared = Bilibili()
    public let platform = Platform.bilibili
    static let headers = ["Referer": "https://live.bilibili.com/", "Origin": "https://live.bilibili.com"]
    private let api = "https://api.live.bilibili.com"

    // MARK: status

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        var all = [String: Result<RoomStatus, any Error>]()
        for start in stride(from: 0, to: ids.count, by: 40) {
            let part = Array(ids[start..<min(start + 40, ids.count)])
            do {
                let found = try await batch(part)
                for id in part { all[id] = found[id].map { .success($0) } ?? .failure(LiveError.notFound) }
            } catch { for id in part { all[id] = .failure(error) } }
        }
        return all
    }

    private func batch(_ ids: [String]) async throws -> [String: RoomStatus] {
        let query = ids.map { ("room_ids", $0) } + [("req_biz", "web_room_componet")]
        let answer = try await HTTP.json("\(api)/xlive/web-room/v1/index/getRoomBaseInfo", query: query, headers: Self.headers)
        guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
        let rooms = answer["data"]["by_room_ids"].object.values
        // Faces and the pictures of what is on right now come from a second call; without it the rest still stands.
        let owners = Set(rooms.map { $0["uid"].string }).filter { !$0.isEmpty && $0 != "0" }
        let faces = owners.isEmpty ? nil : try? await HTTP.json("\(api)/room/v1/Room/get_status_info_by_uids",
                                                               query: owners.map { ("uids[]", $0) }, headers: Self.headers)
        var result = [String: RoomStatus]()
        for room in rooms {
            let long = room["room_id"].string, short = room["short_id"].string
            let state: LiveState = switch room["live_status"].int { case 1: .live; case 2: .replay; default: .offline }
            for id in ids where id == long || (id == short && short != "0") {
                result[id] = RoomStatus(
                    key: RoomKey(.bilibili, id), state: state, name: room["uname"].string,
                    title: room["title"].string, category: room["area_name"].string,
                    avatar: faces?["data"][room["uid"].string]["face"].url,
                    cover: Self.cover(state, room, faces?["data"][room["uid"].string]),
                    heat: state == .live ? room["online"].int : nil,
                    startedAt: state == .live ? Self.time(room["live_time"].string) : nil,
                    area: Area(id: "\(room["parent_area_id"].string)/\(room["area_id"].string)", name: room["area_name"].string))
            }
        }
        return result
    }

    /// While something is on, the picture the site takes of it about once a minute. Otherwise the one the streamer chose.
    static func cover(_ state: LiveState, _ room: JSON, _ owner: JSON?) -> URL? {
        (state == .offline ? nil : owner?["keyframe"].url) ?? room["cover"].url ?? owner?["cover_from_user"].url ?? room["background"].url
    }

    static func time(_ text: String) -> Date? {
        guard !text.hasPrefix("0000") else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Asia/Shanghai")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return format.date(from: text)
    }

    public func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus] {
        let ids = area.id.split(separator: "/").map(String.init)
        guard ids.count == 2 else { return [] }
        let answer = try await HTTP.json("\(api)/room/v3/area/getRoomList", query: [("platform", "web"), ("parent_area_id", ids[0]), ("area_id", ids[1]), ("sort_type", "online"), ("page", "1"), ("page_size", "40")], headers: Self.headers)
        guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
        return answer["data"]["list"].list.map { Self.listed($0, area) }
    }

    static func listed(_ room: JSON, _ area: Area) -> RoomStatus {
        RoomStatus(key: RoomKey(.bilibili, room["roomid"].string), state: .live, name: room["uname"].string, title: room["title"].string, category: area.name,
                   avatar: room["face"].url, cover: room["system_cover"].url ?? room["user_cover"].url, heat: room["online"].int, area: area)
    }

    // MARK: playback

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        try await Accounts.orVisitor(.bilibili) { try await best(id, prefer: prefer, maxRank: maxRank) }
    }

    private func best(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let first = try await play(id, quality: prefer ?? "10000")
        let wanted = QualityRank.pick(first.qualities, prefer: prefer, maxRank: maxRank)
        if let wanted, wanted != first.current { return try await play(id, quality: wanted.id) }
        return first
    }

    private func play(_ id: String, quality: String) async throws -> Playback {
        let query = [("room_id", id), ("protocol", "0,1"), ("format", "0,1,2"), ("codec", "0,1"), ("qn", quality),
                     ("platform", "web"), ("ptype", "8"), ("dolby", "5"), ("panorama", "1")]
        let answer = try await HTTP.json("\(api)/xlive/web-room/v2/index/getRoomPlayInfo", query: query, headers: Accounts.headers(.bilibili, Self.headers))
        guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
        let data = answer["data"]
        let play = data["playurl_info"]["playurl"]
        guard play.exists else {
            guard data["live_status"].int == 2 else { throw LiveError.offline }
            return try await rerun(data["room_id"].string)
        }
        return try Self.playback(play)
    }

    /// Between broadcasts a room can show its own videos in turn. They are ordinary files, joined where everyone else is.
    private func rerun(_ real: String) async throws -> Playback {
        for round in 0... {
            let (file, start) = try await turn(real)
            // Almost over: wait for the next one rather than show this one again.
            guard round < 2, let left = Self.left(file, start), left < 5 else { return try Self.recording(file, at: start) }
            try await Task.sleep(for: .seconds(max(0, left) + 1))
        }
        throw LiveError.offline
    }

    /// Seconds until a recording ends, where its length is known.
    static func left(_ file: JSON, _ start: Double) -> Double? { file["durl"].list.first?["length"].double.flatMap { $0 > 0 ? $0 / 1000 - start : nil } }

    /// The recording now showing, and where it stands.
    private func turn(_ real: String) async throws -> (JSON, Double) {
        let now = try await HTTP.json("\(api)/live/getRoundPlayVideo", query: [("room_id", real)], headers: Self.headers)["data"]
        guard now["cid"].int ?? 0 > 0 else { throw LiveError.offline }
        let query = [("avid", now["aid"].string), ("cid", now["cid"].string), ("qn", "80"), ("fnval", "1"), ("platform", "html5"), ("high_quality", "1")]
        let page = ["Referer": "https://www.bilibili.com/"]
        let file = try await HTTP.json("https://api.bilibili.com/x/player/playurl", query: query, headers: Accounts.headers(.bilibili, page))
        guard file["code"].int == 0 else { throw LiveError.refused(file["message"].string) }
        return (file["data"], now["play_time"].double ?? 0)
    }

    static func recording(_ file: JSON, at start: Double) throws -> Playback {
        guard let part = file["durl"].list.first else { throw LiveError.offline }
        let addresses = [part["url"].url].compactMap(\.self) + part["backup_url"].list.compactMap(\.url)
        guard !addresses.isEmpty else { throw LiveError.offline }
        // The last seconds would be over before they were shown.
        let length = (part["length"].double ?? 0) / 1000, from = length > 0 && start > length - 5 ? 0 : start
        let code = file["quality"].int ?? 0
        let quality = Quality(id: String(code), name: code >= 80 ? "1080P" : code >= 64 ? "720P" : "360P", rank: rank(code))
        return Playback(qualities: [quality], current: quality, sources: addresses.enumerated().map { index, url in
            StreamSource(kind: .file, url: url, headers: ["Referer": "https://www.bilibili.com/", "User-Agent": UserAgent.desktop], line: "回放 \(index + 1)", start: from)
        })
    }

    static func playback(_ play: JSON) throws -> Playback {
        let names = Dictionary(play["g_qn_desc"].list.map { ($0["qn"].string, $0["desc"].string) }, uniquingKeysWith: { a, _ in a })
        var found = [(score: Int, source: StreamSource, codec: JSON)]()
        for stream in play["stream"].list {
            for format in stream["format"].list {
                let kind = format["format_name"].string
                guard kind == "flv" || kind == "fmp4" || kind == "ts" else { continue }
                for codec in format["codec"].list {
                    let hevc = codec["codec_name"].string == "hevc"
                    for (index, host) in codec["url_info"].list.enumerated() {
                        let address = host["host"].string + codec["base_url"].string + host["extra"].string
                        guard let url = URL(string: address) else { continue }
                        // FLV starts faster and has no segment delay. Peer-assisted hosts are the least steady.
                        let score = (kind == "flv" ? 0 : 100) + (hevc ? 40 : 0) + (url.host()?.contains("mcdn") == true ? 20 : 0) + index
                        found.append((score, StreamSource(kind: kind == "flv" ? .flv : .hls, url: url,
                                                          headers: ["Referer": "https://live.bilibili.com/", "User-Agent": UserAgent.desktop],
                                                          line: "线路 \(index + 1) · \(kind.uppercased())\(hevc ? " · H.265" : "")"), codec))
                    }
                }
            }
        }
        found.sort { $0.score < $1.score }
        guard let best = found.first else { throw LiveError.offline }
        let qualities = best.codec["accept_qn"].list.compactMap { item -> Quality? in
            guard let code = item.int else { return nil }
            return Quality(id: String(code), name: names[String(code)] ?? "画质 \(code)", rank: rank(code))
        }
        let now = best.codec["current_qn"].string
        return Playback(qualities: qualities, current: qualities.first { $0.id == now }, sources: found.map(\.source))
    }

    static func rank(_ code: Int) -> Int {
        switch code {
        case 10_000...: QualityRank.source
        case 400...: QualityRank.fullHD
        case 250...: QualityRank.hd
        case 150...: QualityRank.sd
        default: QualityRank.low
        }
    }

    // MARK: chat

    public func chat(_ id: String) -> AsyncStream<ChatEvent> {
        SocketChat.stream { try await connect(id) }
    }

    /// The server drops a connection whose user does not match its token, so a dead sign-in joins as a visitor.
    private func connect(_ id: String) async throws -> SocketPlan {
        if let account = Accounts.current(.bilibili) {
            do { _ = try await AccountService.identify(account) } catch { return try await Accounts.$anonymous.withValue(true) { try await join(id) } }
        }
        return try await join(id)
    }

    private func join(_ id: String) async throws -> SocketPlan {
        let info = try await HTTP.json("\(api)/room/v1/Room/get_info", query: [("room_id", id)], headers: Self.headers)
        guard let room = info["data"]["room_id"].int, room > 0 else { throw LiveError.notFound }
        let visitor = try await BilibiliVisitor.shared.identity()
        let signed = BilibiliVisitor.sign(["id": String(room), "type": "0", "web_location": "444.8"],
                                          key: visitor.key, at: Int(Date.now.timeIntervalSince1970))
        let answer = try await HTTP.json("\(api)/xlive/web-room/v1/index/getDanmuInfo?\(signed)",
                                         headers: Accounts.headers(.bilibili, Self.headers.merging(["Cookie": visitor.cookie]) { a, _ in a }))
        guard answer["code"].int == 0 else {
            await BilibiliVisitor.shared.forget()
            throw LiveError.refused("弹幕令牌 \(answer["code"].string)")
        }
        let hosts = answer["data"]["host_list"].list.filter { $0["wss_port"].int != nil }
        guard let host = hosts.randomElement(), let url = URL(string: "wss://\(host["host"].string):\(host["wss_port"].string)/sub") else {
            throw LiveError.unreadable("弹幕服务器")
        }
        let join: [String: Any] = ["uid": Int(Accounts.current(.bilibili)?.userID ?? "") ?? 0, "roomid": room, "protover": 3, "buvid": visitor.buvid, "platform": "web",
                                   "type": 2, "key": answer["data"]["token"].string]
        let body = [UInt8](try JSONSerialization.data(withJSONObject: join))
        return SocketPlan(url: url,
                          headers: ["User-Agent": UserAgent.desktop, "Origin": "https://live.bilibili.com", "Cookie": visitor.cookie],
                          hello: [.data(Self.packet(7, body))], heartbeat: .data(Self.packet(2, [])), every: 30, silence: 75,
                          read: { try Self.read($0.bytes) })
    }

    static func packet(_ operation: Int, _ body: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        out.be(UInt64(16 + body.count), 4)
        out.be(16, 2)
        out.be(1, 2)
        out.be(UInt64(operation), 4)
        out.be(1, 4)
        return out + body
    }

    static func read(_ bytes: [UInt8], nested: Bool = false) throws -> Decoded {
        var out = Decoded()
        var reader = ByteReader(bytes)
        while reader.left >= 16 {
            let size = Int(try reader.be(4)), head = Int(try reader.be(2))
            let version = try reader.be(2), operation = try reader.be(4)
            _ = try reader.be(4)
            guard head >= 16, size >= head else { throw ByteError.malformed }
            try reader.skip(head - 16)
            let body = try reader.take(size - head)
            switch operation {
            case 8: out.events.append(.connected)
            case 5:
                switch version {
                case 2 where !nested: out.events += try read(Unpack.zlib(body), nested: true).events
                case 3 where !nested: out.events += try read(Unpack.brotli(body), nested: true).events
                default: if let event = event(body) { out.events.append(event) }
                }
            default: break
            }
        }
        return out
    }

    static func event(_ body: [UInt8]) -> ChatEvent? {
        guard let json = try? JSON(data: Data(body)) else { return nil }
        let command = json["cmd"].string
        SocketChat.trace?(command)
        if command.hasPrefix("DANMU_MSG") { return message(json["info"]).map { .message($0) } }
        switch command {
        case "SUPER_CHAT_MESSAGE":
            let data = json["data"]
            return .message(ChatMessage(
                id: "sc" + data["id"].string,
                kind: .highlight(price: "¥" + data["price"].string, seconds: data["time"].int ?? 60),
                user: data["user_info"]["uname"].string, parts: [.text(data["message"].string)],
                color: hex(data["background_bottom_color"].string)))
        case "SUPER_CHAT_MESSAGE_DELETE":
            return json["data"]["ids"][0].exists ? .remove(id: "sc" + json["data"]["ids"][0].string) : nil
        case "SEND_GIFT":
            let data = json["data"]
            return .message(ChatMessage(kind: .gift, user: data["uname"].string,
                                        parts: [.text("\(data["action"].string.isEmpty ? "投喂" : data["action"].string) \(data["num"].string) 个\(data["giftName"].string)")]))
        case "WATCHED_CHANGE": return json["data"]["num"].int.map { .heat($0) }
        default: return nil
        }
    }

    private static func message(_ info: JSON) -> ChatMessage? {
        let text = info[1].string, meta = info[0]
        guard !text.isEmpty else { return nil }
        // Room-wide stickers replace the text. Small emotes sit inside it.
        var parts: [ChatPart]
        if let sticker = meta[13]["url"].url { parts = [.emote(name: text, url: sticker)] } else {
            let extra = try? JSON(text: meta[15]["extra"].string)
            var book = [String: URL]()
            for (name, item) in extra?["emots"].object ?? [:] { book[name] = item["url"].url }
            parts = EmoteText.brackets(text, book: book)
        }
        let color = meta[3].int.flatMap { $0 > 0 && $0 < 0xFF_FFFF ? UInt32($0) : nil }
        let level = info[3][0].int ?? 0
        return ChatMessage(user: info[2][1].string, parts: parts, color: color,
                           badge: level > 0 ? "\(info[3][1].string) \(level)" : nil)
    }

    static func hex(_ text: String) -> UInt32? { UInt32(text.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) }
}

/// An anonymous browser identity and the daily signing key.
actor BilibiliVisitor {
    static let shared = BilibiliVisitor()
    struct Identity: Sendable { let buvid: String; let cookie: String; let key: String }
    private var saved: (at: Date, value: Identity)?

    func forget() { saved = nil }

    func identity() async throws -> Identity {
        if let saved, saved.at.timeIntervalSinceNow > -6 * 3600 { return saved.value }
        let finger = try await HTTP.json("https://api.bilibili.com/x/frontend/finger/spi", headers: Bilibili.headers)
        let buvid = finger["data"]["b_3"].string
        guard !buvid.isEmpty else { throw LiveError.unreadable("访客标识") }
        let cookie = "buvid3=\(buvid); buvid4=\(HTTP.escape(finger["data"]["b_4"].string))"
        let nav = try await HTTP.json("https://api.bilibili.com/x/web-interface/nav", headers: Bilibili.headers.merging(["Cookie": cookie]) { a, _ in a })
        let names = [nav["data"]["wbi_img"]["img_url"], nav["data"]["wbi_img"]["sub_url"]].map {
            URL(string: $0.string)?.deletingPathExtension().lastPathComponent ?? ""
        }
        guard let key = Self.mix(names.joined()) else { throw LiveError.unreadable("签名密钥") }
        let value = Identity(buvid: buvid, cookie: cookie, key: key)
        saved = (.now, value)
        return value
    }

    private static let order = [46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13]

    static func mix(_ raw: String) -> String? {
        let letters = Array(raw)
        guard letters.count >= 64 else { return nil }
        return String(order.map { letters[$0] })
    }

    static func sign(_ values: [String: String], key: String, at time: Int) -> String {
        var all = values
        all["wts"] = String(time)
        let query = HTTP.form(all.sorted { $0.key < $1.key }.map { ($0.key, $0.value.filter { !"!'()*".contains($0) }) })
        return query + "&w_rid=" + md5(query + key)
    }
}
