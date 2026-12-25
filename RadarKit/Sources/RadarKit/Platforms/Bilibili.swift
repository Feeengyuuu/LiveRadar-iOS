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
        let first = try await play(id, quality: prefer ?? "10000", prefer: prefer, maxRank: maxRank)
        if first.sources.first?.kind == .file { return first }
        let wanted = QualityRank.pick(first.qualities, prefer: prefer, maxRank: maxRank)
        if let wanted, wanted != first.current { return try await play(id, quality: wanted.id) }
        return first
    }

    private func play(_ id: String, quality: String, prefer: String? = nil, maxRank: Int = QualityRank.source) async throws -> Playback {
        let query = [("room_id", id), ("protocol", "0,1"), ("format", "0,1,2"), ("codec", "0,1"), ("qn", quality),
                     ("platform", "web"), ("ptype", "8"), ("dolby", "5"), ("panorama", "1")]
        let answer = try await HTTP.json("\(api)/xlive/web-room/v2/index/getRoomPlayInfo", query: query, headers: Accounts.headers(.bilibili, Self.headers))
        guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
        let data = answer["data"]
        let play = data["playurl_info"]["playurl"]
        guard play.exists else {
            guard data["live_status"].int == 2 else { throw LiveError.offline }
            return try await rerun(data["room_id"].string, prefer: prefer, maxRank: maxRank)
        }
        return try Self.playback(play)
    }

    /// Between broadcasts a room can show its own videos in turn, joined where everyone else is.
    private func rerun(_ real: String, prefer: String?, maxRank: Int) async throws -> Playback {
        for round in 0... {
            let turn = try await turn(real)
            // Almost over: wait for the next one rather than show this one again.
            guard round < 2, let left = Self.left(turn), left < 5 else { return try await Self.recording(turn, prefer: prefer, maxRank: maxRank, weight: Self.weight) }
            try await Task.sleep(for: .seconds(max(0, left) + 1))
        }
        throw LiveError.offline
    }

    /// The recording now showing and where it stands: as one file, and in pieces. Either can be missing.
    struct Turn { let file: JSON, pieces: JSON, start: Double }

    /// Seconds until a recording ends, where its length is known.
    static func left(_ turn: Turn) -> Double? { length(turn).map { $0 - turn.start } }
    private static func length(_ turn: Turn) -> Double? { [turn.file, turn.pieces].compactMap { $0["timelength"].double ?? $0["durl"][0]["length"].double }.first { $0 > 0 }.map { $0 / 1000 } }

    private func turn(_ real: String) async throws -> Turn {
        let now = try await HTTP.json("\(api)/live/getRoundPlayVideo", query: [("room_id", real)], headers: Self.headers)["data"]
        // Some rooms say that they show recordings and have none to show.
        guard now["cid"].int ?? 0 > 0 else { throw LiveError.offline }
        func ask(_ more: [(String, String)]) async throws -> JSON {
            try await HTTP.json("https://api.bilibili.com/x/player/playurl", query: [("avid", now["aid"].string), ("cid", now["cid"].string), ("qn", "80")] + more,
                                headers: Accounts.headers(.bilibili, ["Referer": "https://www.bilibili.com/"]))
        }
        async let whole = ask([("fnval", "1"), ("platform", "html5"), ("high_quality", "1")])
        let parts = try? await ask([("fnval", "16"), ("platform", "pc")])
        let file: JSON
        do { file = try await whole } catch { if parts?["data"]["dash"].exists == true { file = JSON(nil) } else { throw error } }
        guard file["code"].int == 0 || parts?["code"].int == 0 else {
            // The video was deleted or hidden since the room was set up.
            if [-404, -403, 62002, 62004, 62012].contains(file["code"].int ?? 0) { throw LiveError.offline }
            throw LiveError.refused(file["message"].string)
        }
        return Turn(file: file["data"], pieces: parts?["data"] ?? JSON(nil), start: now["play_time"].double ?? 0)
    }

    private static let recordingHeaders = ["Referer": "https://www.bilibili.com/", "User-Agent": UserAgent.desktop]

    /// How many bytes of a file have to be there before it shows anything. Nil when the server does not have it.
    private static func weight(_ url: URL) async -> Int? {
        guard var request = try? HTTP.request(url.absoluteString, headers: recordingHeaders) else { return nil }
        request.setValue("bytes=0-63", forHTTPHeaderField: "Range")
        request.timeoutInterval = 4
        guard let (data, _) = try? await HTTP.send(request) else { return nil }
        return table([UInt8](data))
    }

    /// The size of the table at the beginning of a file. None to speak of when something else stands there.
    static func table(_ data: [UInt8]) -> Int {
        guard data.count >= 8 else { return 0 }
        for at in 4...(data.count - 4) where Array(data[at..<at + 4]) == Array("moov".utf8) { return data[at - 4..<at].reduce(0) { $0 << 8 | Int($1) } }
        return 0
    }

    /// The whole file is sharper for visitors. The pieces begin at once however long the recording is, and are there even when a server lost the file.
    static func recording(_ turn: Turn, prefer: String?, maxRank: Int, weight: (URL) async -> Int?) async throws -> Playback {
        // The last seconds would be over before they were shown.
        let from = left(turn).map { $0 < 5 ? 0 : turn.start } ?? turn.start
        func quality(_ code: Int, slow: Bool = false) -> Quality {
            let name = code >= 112 ? "1080P 高码率" : code >= 80 ? "1080P" : code >= 64 ? "720P" : code >= 32 ? "480P" : "360P"
            return Quality(id: String(code), name: slow ? name + "（打开较慢）" : name, rank: code >= 80 ? QualityRank.fullHD : code >= 64 ? QualityRank.hd : code >= 32 ? QualityRank.sd : QualityRank.low)
        }
        var choices = [(quality: Quality, sources: [StreamSource], slow: Bool)]()

        let part = turn.file["durl"][0]
        var addresses = [(url: URL, weight: Int)]()
        for url in ([part["url"].url].compactMap(\.self) + part["backup_url"].list.compactMap(\.url)).prefix(3) { if let heavy = await weight(url) { addresses.append((url, heavy)) } }
        if let code = turn.file["quality"].int, let first = addresses.first {
            let slow = first.weight > 1_000_000
            choices.append((quality(code, slow: slow), addresses.enumerated().map { index, one in
                StreamSource(kind: .file, url: one.url, headers: recordingHeaders, line: "回放 \(index + 1)", start: from)
            }, slow))
        }

        let dash = turn.pieces["dash"], sounds = dash["audio"].list.sorted { ($0["bandwidth"].int ?? 0) > ($1["bandwidth"].int ?? 0) }
        func places(_ track: JSON) -> [URL] { [track["baseUrl"].url].compactMap(\.self) + track["backupUrl"].list.compactMap(\.url) }
        func track(_ track: JSON, _ url: URL?) -> Reel.Track? {
            Reel.Track(url: url, codecs: track["codecs"].string, bandwidth: track["bandwidth"].int ?? 0, head: track["SegmentBase"]["Initialization"].string, index: track["SegmentBase"]["indexRange"].string)
        }
        for picture in dash["video"].list where picture["codecs"].string.hasPrefix("avc") {
            guard let code = picture["id"].int, !choices.contains(where: { $0.quality.id == String(code) && !$0.slow }) else { continue }
            let sound = sounds.first, heard = sound.map(places) ?? []
            let sources = places(picture).prefix(3).enumerated().compactMap { index, url -> StreamSource? in
                guard let shown = track(picture, url) else { return nil }
                let reel = Reel(picture: shown, sound: sound.flatMap { track($0, heard.indices.contains(index) ? heard[index] : heard.first) }, width: picture["width"].int ?? 0, height: picture["height"].int ?? 0)
                return StreamSource(kind: .file, url: url, headers: recordingHeaders, line: "分段回放 \(index + 1)", start: from, reel: reel)
            }
            guard !sources.isEmpty else { continue }
            // The same sharpness without the wait.
            choices.removeAll { $0.quality.id == String(code) }
            choices.append((quality(code), sources, false))
        }
        choices.sort { $0.quality.rank > $1.quality.rank }
        let easy = choices.filter { !$0.slow }
        guard let best = choices.first(where: { $0.quality.id == prefer }) ?? easy.first(where: { $0.quality.rank <= maxRank }) ?? easy.last ?? choices.first else { throw LiveError.offline }
        // The others stand in when this one cannot be had.
        let rest = easy.filter { $0.quality.id != best.quality.id }.flatMap { $0.sources.prefix(1) }
        return Playback(qualities: choices.map(\.quality), current: best.quality, sources: best.sources + rest)
    }

    /// Which of these rooms, all of which claim to show recordings, really have one to show. Takes several requests for each, so nothing should wait for it.
    /// A room that could not be asked is left out.
    public func reruns(_ ids: [String]) async -> [String: Bool] {
        await withTaskGroup(of: (String, Bool?).self) { group in
            var waiting = ids.makeIterator(), out = [String: Bool]()
            func next() {
                guard let id = waiting.next() else { return }
                group.addTask {
                    do {
                        let room = try await HTTP.json("\(api)/room/v1/Room/room_init", query: [("id", id)], headers: Self.headers)["data"]["room_id"].string
                        _ = try await turn(room.isEmpty ? id : room)
                        return (id, true)
                    } catch { return (id, error as? LiveError == .offline ? false : nil) }
                }
            }
            for _ in 0..<3 { next() }
            for await (id, shows) in group { out[id] = shows; next() }
            return out
        }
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
        // Paid comments that are still up. Without an answer the chat starts all the same.
        let standing = try? await HTTP.json("\(api)/av/v1/SuperChat/getMessageList", query: [("room_id", String(room))], headers: Self.headers)
        let before = (standing?["data"]["list"].list ?? []).filter { ($0["time"].int ?? 0) > 3 }.map { ChatEvent.message(Self.paid($0, left: $0["time"].int)) }
        return SocketPlan(url: url,
                          headers: ["User-Agent": UserAgent.desktop, "Origin": "https://live.bilibili.com", "Cookie": visitor.cookie],
                          hello: [.data(Self.packet(7, body))], heartbeat: .data(Self.packet(2, [])), every: 30, silence: 75, before: before,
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
        case "SUPER_CHAT_MESSAGE": return .message(paid(json["data"]))
        case "SUPER_CHAT_MESSAGE_DELETE":
            return json["data"]["ids"][0].exists ? .remove(id: "sc" + json["data"]["ids"][0].string) : nil
        case "SEND_GIFT":
            let data = json["data"]
            let number = max(1, data["num"].int ?? 1), silver = data["coin_type"].string == "silver"
            return .message(gift(data["giftName"].string, number, by: data["uname"].string, face: data["face"].url, verb: data["action"].string,
                                 each: silver ? 0 : data["price"].double.map { $0 / 1000 }, picture: data["gift_info"]["img_basic"].url,
                                 combo: data["batch_combo_id"].string, badges: medal(data["medal_info"])))
        // The same, packed.
        case "SEND_GIFT_V2": return (try? packedGift([UInt8](Data(base64Encoded: json["data"]["pb"].string) ?? Data()))).map { .message($0) }
        // One purchase is announced up to three times; they share an id.
        case "GUARD_BUY":
            let data = json["data"]
            return guardian(data["username"].string, level: data["guard_level"].int, months: data["num"].int, unit: "月", coins: data["price"].double)
        case "USER_TOAST_MSG":
            let data = json["data"]
            return guardian(data["username"].string, level: data["guard_level"].int, months: data["num"].int, unit: data["unit"].string, coins: data["price"].double)
        case "USER_TOAST_MSG_V2":
            let data = json["data"], who = data["sender_uinfo"]["base"], pay = data["pay_info"]
            return guardian(who["name"].string, level: data["guard_info"]["guard_level"].int, months: pay["num"].int, unit: pay["unit"].string, coins: pay["price"].double, face: who["face"].url)
        case "WATCHED_CHANGE": return json["data"]["num"].int.map { .heat($0) }
        default: return nil
        }
    }

    /// A paid comment, just made or from the list of those still up.
    static func paid(_ data: JSON, left: Int? = nil) -> ChatMessage {
        let price = data["price"].double ?? 0, step = steps.last { price >= $0.0 } ?? steps[0]
        var tribute = Tribute(.words, name: "醒目留言")
        tribute.price = Tribute.yuan(price)
        tribute.yuan = price
        tribute.seconds = left.map { max($0, step.1) } ?? data["time"].int ?? step.1
        tribute.avatar = data["user_info"]["face"].url
        tribute.head = hex(data["background_color"].string) ?? step.2
        tribute.body = hex(data["background_bottom_color"].string) ?? step.3
        let gone = left.map { max(0, tribute.seconds - $0) } ?? 0
        return ChatMessage(id: "sc" + data["id"].string, kind: .highlight, user: data["user_info"]["uname"].string, parts: [.text(data["message"].string)],
                           color: tribute.body, badges: medal(data["medal_info"]), tribute: tribute, at: .now - Double(gone))
    }
    /// From this price on: how long it stays, and the two colours, as on the site.
    private static let steps: [(Double, Int, UInt32, UInt32)] = [
        (0, 60, 0xEDF5FF, 0x2A60B2), (50, 120, 0xDBFFFD, 0x427D9E), (100, 300, 0xFFF1C5, 0xE2B52B), (500, 1800, 0xFFEAD2, 0xE09443),
        (1000, 3600, 0xFFE7E4, 0xE54D4D), (2000, 7200, 0xFFD8D8, 0xAB1A32)]

    static func gift(_ name: String, _ number: Int, by user: String, face: URL?, verb: String, each: Double?, picture: URL?, combo: String, badges: [ChatBadge]) -> ChatMessage {
        var tribute = Tribute(.gift, name: name)
        tribute.count = number
        tribute.yuan = each.map { $0 * Double(number) }
        tribute.picture = picture
        tribute.avatar = face
        tribute.combo = combo.isEmpty ? "\(user)-\(name)" : combo
        return ChatMessage(kind: .gift, user: user, parts: [.text("\(verb.isEmpty ? "投喂" : verb) \(number) 个\(name)")], badges: badges, tribute: tribute)
    }

    static func packedGift(_ bytes: [UInt8]) throws -> ChatMessage? {
        let all = try Proto(bytes), item = try Proto(all.bytes(10)), looks = try? Proto(item.bytes(35))
        guard !item.text(2).isEmpty else { return nil }
        var badges = [ChatBadge]()
        if let who = try? Proto(all.bytes(15)), let medal = try? Proto(who.bytes(3)), let level = medal.numbers[2], level > 0 {
            func color(_ field: Int) -> UInt32? { medal.numbers[field].flatMap { UInt32(exactly: $0) } }
            badges = [ChatBadge(.fan, medal.text(1), level: Int(clamping: level), from: color(3), to: color(4), edge: color(5))]
        }
        return gift(item.text(2), max(1, Int(clamping: item.numbers[3] ?? 1)), by: all.text(2), face: JSON(all.text(3)).url, verb: item.text(18),
                    each: item.text(8) == "silver" ? 0 : Double(item.numbers[5] ?? 0) / 1000, picture: JSON(looks?.text(1) ?? "").url, combo: item.text(12), badges: badges)
    }

    static func guardian(_ user: String, level: Int?, months: Int?, unit: String, coins: Double?, face: URL? = nil) -> ChatEvent? {
        guard let level, (1...3).contains(level), !user.isEmpty else { return nil }
        let name = ["总督", "提督", "舰长"][level - 1]
        let number = max(1, months ?? 1)
        var tribute = Tribute(.member, name: name)
        tribute.tier = level
        tribute.count = number
        tribute.yuan = coins.map { $0 / 1000 }
        tribute.price = tribute.yuan.flatMap { $0 > 0 ? Tribute.yuan($0) : nil } ?? ""
        tribute.picture = guards[level]
        tribute.avatar = face
        tribute.seconds = level == 1 ? 600 : level == 2 ? 180 : 60
        return .message(ChatMessage(id: "guard-\(user)-\(level)", kind: .notice, user: user, parts: [.text("开通了\(name)" + (number > 1 ? "，\(number) 个\(unit.isEmpty ? "月" : unit)" : ""))], tribute: tribute))
    }
    private static let guards = [1: "bf4f5ea4b54ca7bb358dec4e6c4afcc300c12eb9", 2: "62ac06fd72b05fe22be26426b9e1a8e1fc2c6b89", 3: "48360c8f3b7de8031e86ff1ef4a2dfc0ec2a61c2"]
        .mapValues { URL(string: "https://i0.hdslb.com/bfs/live/\($0).png")! }

    /// The medal as paid comments and gifts carry it.
    private static func medal(_ info: JSON) -> [ChatBadge] {
        guard let level = info["medal_level"].int, level > 0, !info["medal_name"].string.isEmpty else { return [] }
        func color(_ key: String) -> UInt32? { info[key].int.flatMap { UInt32(exactly: $0) } }
        return [ChatBadge(.fan, info["medal_name"].string, level: level, picture: guards[info["guard_level"].int ?? 0],
                          from: color("medal_color_start"), to: color("medal_color_end"), edge: color("medal_color_border"))]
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
        let medal = info[3], level = medal[0].int ?? 0
        func tint(_ index: Int) -> UInt32? { medal[index].int.flatMap { UInt32(exactly: $0) } }
        var badges = [ChatBadge]()
        if info[2][2].int == 1 { badges.append(ChatBadge(.moderator, "房管")) }
        if level > 0 { badges.append(ChatBadge(.fan, medal[1].string, level: level, picture: guards[medal[10].int ?? 0], from: tint(8), to: tint(9), edge: tint(7))) }
        return ChatMessage(user: info[2][1].string, parts: parts, color: color, badges: badges)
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
