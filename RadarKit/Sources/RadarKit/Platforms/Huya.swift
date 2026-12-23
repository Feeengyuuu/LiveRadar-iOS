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
            return SocketPlan(url: URL(string: "wss://cdnws.api.huya.com")!, hello: [.data(Tars.write([(0, .int(1)), (1, .bytes(join))]))],
                              heartbeat: .data([UInt8](Data(base64Encoded: "ABQdAAwsNgBM")!)), every: 60, silence: 150, plain: true,
                              read: { try Self.read($0.bytes) })
        }
    }

    static func read(_ bytes: [UInt8]) throws -> Decoded {
        let outer = try Tars.read(bytes)
        guard outer[0].int == 7 else { return outer[0].int == 2 ? Decoded(events: [.connected]) : Decoded() }
        let push = try Tars.read(outer[1].bytes)
        switch push[1].int {
        case 1400:
            let note = try Tars.read(push[2].bytes)
            guard !note[3].text.isEmpty else { return Decoded() }
            let color = note[6][0].int
            return Decoded(events: [.message(ChatMessage(user: note[0][2].text, parts: EmoteText.huya(note[3].text, book: EmoteBook.bundled["huya"] ?? [:]),
                                                         color: color > 0 && color < 0xFF_FFFF ? UInt32(color) : nil))])
        case 8006: return Decoded(events: [.heat(try Tars.read(push[2].bytes)[0].int)])
        default: return Decoded()
        }
    }
}
