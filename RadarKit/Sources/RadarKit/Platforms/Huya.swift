import Foundation

public struct Huya: LivePlatform {
    public static let shared = Huya()
    public let platform = Platform.huya

    private func room(_ id: String) async throws -> JSON {
        let answer = try await HTTP.json("https://mp.huya.com/cache.php", query: [("m", "Live"), ("do", "profileRoom"), ("roomid", id), ("showSecret", "1")],
                                         agent: UserAgent.phone)
        guard answer["status"].int == 200, !answer["data"]["profileInfo"]["nick"].string.isEmpty else { throw LiveError.notFound }
        return answer["data"]
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        await eachRoom(ids) { Self.status($0, try await room($0)) }
    }

    static func status(_ id: String, _ room: JSON) -> RoomStatus {
        let owner = room["profileInfo"], live = room["liveData"]
        let state: LiveState = room["realLiveStatus"].string == "ON" ? .live : room["liveStatus"].string == "REPLAY" ? .replay : .offline
        let title = live["introduction"].string
        return RoomStatus(key: RoomKey(.huya, id), state: state, name: owner["nick"].string,
                          title: title.isEmpty ? live["roomName"].string : title, category: live["gameFullName"].string,
                          avatar: owner["avatar180"].url, cover: live["screenshot"].url,
                          heat: state == .live ? live["totalCount"].int ?? live["userCount"].int : nil,
                          startedAt: state == .live ? live["startTime"].double.map { Date(timeIntervalSince1970: $0) } : nil)
    }

    public func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus] {
        let answer = try await HTTP.json("https://live.cdn.huya.com/liveHttpUI/getLiveList", query: [("iGid", area.id), ("iPageNo", "1"), ("iPageSize", "120")], headers: ["Referer": "https://www.huya.com/"])
        return answer["vList"].list.compactMap(Self.listed)
    }

    static func listed(_ room: JSON) -> RoomStatus? {
        let id = room["lProfileRoom"].string, title = room["sIntroduction"].string
        guard !id.isEmpty, id != "0" else { return nil }
        return RoomStatus(key: RoomKey(.huya, id), state: title.contains("重播") || title.contains("回放") ? .replay : .live, name: room["sNick"].string, title: title.isEmpty ? room["sRoomName"].string : title,
                          category: room["sGameFullName"].string, avatar: room["sAvatar180"].url, cover: room["sScreenshot"].url, heat: room["lTotalCount"].int)
    }

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let room = try await room(id)
        guard room["liveStatus"].string != "OFF" else { throw LiveError.offline }
        let rates = (try? JSON(text: room["liveData"]["bitRateInfo"].string)) ?? room["stream"]["flv"]["rateArray"]
        let qualities = rates.list.compactMap { item -> Quality? in
            let name = item["sDisplayName"].string, rate = item["iBitRate"].int ?? 0
            guard !name.isEmpty, !name.contains("HDR") else { return nil }
            return Quality(id: String(rate), name: name, rank: Self.rank(rate))
        }
        // The first "source" is the untouched one.
        let wanted = QualityRank.pick(qualities, prefer: prefer, maxRank: maxRank)
        let sources = room["stream"]["baseSteamInfoList"].list.compactMap { line -> StreamSource? in
            let base = line["sFlvUrl"].string.replacingOccurrences(of: "http://", with: "https://"), name = line["sStreamName"].string
            guard !base.isEmpty, !name.isEmpty, ["AL", "TX", "HS", "HW", "WS"].contains(line["sCdnType"].string) else { return nil }
            var query = Self.sign(line["sFlvAntiCode"].string.htmlUnescaped, stream: name,
                                  user: Int.random(in: 1_400_000_000_000..<1_500_000_000_000), now: Int(Date.now.timeIntervalSince1970 * 1000))
            if let rate = wanted.flatMap({ Int($0.id) }), rate > 0 { query += "&ratio=\(rate)" }
            guard let url = URL(string: "\(base)/\(name).flv?\(query)") else { return nil }
            return StreamSource(kind: .flv, url: url, headers: ["Referer": "https://www.huya.com/", "User-Agent": UserAgent.desktop],
                                line: line["sCdnType"].string)
        }
        guard !sources.isEmpty else { throw LiveError.offline }
        return Playback(qualities: qualities, current: wanted, sources: sources)
    }

    static func rank(_ rate: Int) -> Int {
        switch rate {
        case 0, 8000...: QualityRank.source
        case 4000...: QualityRank.fullHD
        case 2000...: QualityRank.hd
        case 1000...: QualityRank.sd
        default: QualityRank.low
        }
    }

    static func sign(_ code: String, stream: String, user: Int, now: Int) -> String {
        let query = HTTP.parse(query: code)
        guard let packed = query["fm"], let raw = Data(base64Encoded: packed), let time = query["wsTime"],
              let prefix = String(decoding: raw, as: UTF8.self).split(separator: "_").first else { return code }
        let kind = query["ctype"] ?? "huya_live", type = query["t"] ?? "100", sequence = String(user + now), turned = turn(user)
        let secret = md5("\(prefix)_\(turned)_\(stream)_\(md5("\(sequence)|\(kind)|\(type)"))_\(time)")
        return HTTP.form([("wsSecret", secret), ("wsTime", time), ("seqid", sequence), ("ctype", kind), ("ver", "1"),
                          ("fs", query["fs"] ?? ""), ("fm", packed), ("t", type), ("u", String(turned))])
    }

    /// The lower 32 bits turned left by one byte, as Huya's own player sends the viewer id.
    static func turn(_ user: Int) -> Int {
        let low = user & 0xFFFF_FFFF
        return (user & ~0xFFFF_FFFF) | ((low << 8 | low >> 24) & 0xFFFF_FFFF)
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> {
        SocketChat.stream {
            let room = try await room(id)
            let user = room["profileInfo"]["yyid"].int ?? 0, channel = room["chTopId"].int ?? 0, sub = room["subChId"].int ?? channel
            guard channel > 0 else { throw LiveError.offline }
            let join = Tars.write([(0, .int(Int64(user))), (1, .int(1)), (2, .text("")), (3, .text("")), (4, .int(Int64(channel))),
                                   (5, .int(Int64(sub))), (6, .int(0)), (7, .int(0))])
            let host = room["profileInfo"]["uid"].int ?? user, gifts = Shelf([Int: GiftInfo]()) { await GiftBook.shared.huya() }
            gifts.want()
            // Gifts and paid words are only sent to those who also join these two groups.
            let groups = Tars.write([(0, .list([.text("live:\(host)"), .text("chat:\(host)")])), (1, .text(""))])
            return SocketPlan(url: URL(string: "wss://cdnws.api.huya.com")!,
                              hello: [.data(Tars.write([(0, .int(1)), (1, .bytes(join))])), .data(Tars.write([(0, .int(16)), (1, .bytes(groups))]))],
                              heartbeat: .data([UInt8](Data(base64Encoded: "ABQdAAwsNgBM")!)), every: 60, silence: 150, plain: true,
                              read: { try Self.read($0.bytes, gifts.value) })
        }
    }

    static func read(_ bytes: [UInt8], _ gifts: [Int: GiftInfo] = [:]) throws -> Decoded {
        let outer = try Tars.read(bytes)
        switch outer[0].int {
        case 2: return Decoded(events: [.connected])
        case 7:
            let push = try Tars.read(outer[1].bytes)
            return try message(push[1].int, push[2].bytes, gifts)
        // Several at once, for the groups.
        case 22:
            guard case .list(let items) = try Tars.read(outer[1].bytes)[1] else { return Decoded() }
            return Decoded(events: items.flatMap { (try? message($0[0].int, $0[1].bytes, gifts))?.events ?? [] })
        default: return Decoded()
        }
    }

    private static func message(_ kind: Int, _ body: [UInt8], _ gifts: [Int: GiftInfo]) throws -> Decoded {
        switch kind {
        case 1400:
            let note = try Tars.read(body)
            guard !note[3].text.isEmpty else { return Decoded() }
            let color = note[6][0].int
            return Decoded(events: [.message(ChatMessage(user: note[0][2].text, parts: EmoteText.huya(note[3].text, book: EmoteBook.bundled["huya"] ?? [:]),
                                                         color: color > 0 && color < 0xFF_FFFF ? UInt32(color) : nil, badges: badges(note[8])))])
        case 6501: return Decoded(events: gift(try Tars.read(body), gifts).map { [.message($0)] } ?? [])
        case 2_001_314: return Decoded(events: paid(try Tars.read(body)).map { .message($0) })
        case 8006: return Decoded(events: [.heat(try Tars.read(body)[0].int)])
        default: return Decoded()
        }
    }

    /// Decorations before the name, each with a number for its kind and a packed body.
    private static func badges(_ list: Tars) -> [ChatBadge] {
        guard case .list(let items) = list else { return [] }
        return items.compactMap { item in
            guard let body = try? Tars.read(item[2].bytes) else { return nil }
            switch item[0].int {
            case 10400: return body[3].text.isEmpty ? nil : ChatBadge(.fan, body[3].text, level: body[4].int)
            case 10200: return ChatBadge(.noble, "贵族", level: body[2].int)
            default: return nil
            }
        }
    }

    static let microphone = 20823

    static func gift(_ body: Tars, _ book: [Int: GiftInfo]) -> ChatMessage? {
        let id = body[0].int, info = book[id], name = body[20].text.isEmpty ? info?.name ?? "" : body[20].text, number = max(1, body[2].int), user = body[6].text
        // The microphone's words arrive on their own.
        guard !name.isEmpty, id != microphone else { return nil }
        var tribute = Tribute(.gift, name: name)
        tribute.count = number * max(1, body[9].int)
        tribute.running = true
        tribute.yuan = id == 4 ? 0 : info?.yuan.map { $0 * Double(tribute.count) }
        tribute.picture = info?.picture
        tribute.avatar = JSON(body[14].text).url
        tribute.combo = "\(body[4].int)-\(id)-\(number)"
        return ChatMessage(kind: .gift, user: user, parts: [.text("送出 \(number) 个\(name)")], tribute: tribute)
    }

    /// 金话筒: words that stay up for a minute.
    static func paid(_ body: Tars) -> [ChatMessage] {
        guard case .list(let items) = body[1] else { return [] }
        return items.compactMap { item in
            guard !item[1].text.isEmpty else { return nil }
            var tribute = Tribute(.words, name: "金话筒")
            tribute.count = max(1, item[2].int)
            tribute.yuan = Double(tribute.count)
            tribute.price = Tribute.yuan(Double(tribute.count))
            tribute.seconds = max(10, item[4].int)
            tribute.avatar = JSON(item[0][2].text).url
            let gone = max(0, tribute.seconds - item[5].int)
            return ChatMessage(id: "huya-\(item[6].text.isEmpty ? UUID().uuidString : item[6].text)", kind: .highlight, user: item[0][1].text,
                               parts: EmoteText.huya(item[1].text, book: EmoteBook.bundled["huya"] ?? [:]), tribute: tribute, at: .now - Double(gone))
        }
    }
}
