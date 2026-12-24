import Foundation
import JavaScriptCore

public struct Douyu: LivePlatform {
    public static let shared = Douyu()
    public let platform = Platform.douyu
    static let headers = ["Referer": "https://www.douyu.com/", "Origin": "https://www.douyu.com"]
    static let visitor = "10000000000000000000000000001501"

    // MARK: status

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        await eachRoom(ids) { Self.status($0, try await room($0)) }
    }

    private func room(_ id: String) async throws -> JSON {
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { throw LiveError.notFound }
        let answer = try await HTTP.json("https://www.douyu.com/betard/\(id)", headers: Self.headers)
        guard answer["room"]["room_id"].int != nil else { throw LiveError.notFound }
        return answer["room"]
    }

    static func status(_ id: String, _ room: JSON) -> RoomStatus {
        let state: LiveState = room["show_status"].int != 1 ? .offline : room["videoLoop"].int == 1 ? .replay : .live
        return RoomStatus(
            key: RoomKey(.douyu, id), state: state, name: room["nickname"].string.htmlUnescaped, title: room["room_name"].string.htmlUnescaped,
            category: room["second_lvl_name"].string,
            avatar: room["avatar"]["big"].url ?? room["avatar_mid"].url ?? room["owner_avatar"].url,
            cover: room["room_pic"].url ?? room["coverSrc"].url,
            heat: state == .live ? room["room_biz_all"]["hot"].int : nil,
            startedAt: state == .live ? room["show_time"].double.map { Date(timeIntervalSince1970: $0) } : nil,
            area: Area(id: room["cate2_id"].string, name: room["second_lvl_name"].string))
    }

    public func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus] {
        let answer = try await HTTP.json("https://www.douyu.com/gapi/rkc/directory/mixList/2_\(area.id)/1", headers: Self.headers)
        guard answer["code"].int == 0 else { throw LiveError.refused(answer["msg"].string) }
        return answer["data"]["rl"].list.filter { $0["type"].int == 1 }.map { Self.listed($0, area) }
    }

    /// The list does not mark recordings, but their titles do.
    static func listed(_ room: JSON, _ area: Area) -> RoomStatus {
        let title = room["rn"].string.htmlUnescaped, face = room["av"].string
        return RoomStatus(key: RoomKey(.douyu, room["rid"].string), state: ["重播", "回放", "录播"].contains(where: title.contains) ? .replay : .live,
                          name: room["nn"].string.htmlUnescaped, title: title, category: area.name,
                          avatar: face.isEmpty ? nil : URL(string: "https://apic.douyucdn.cn/upload/\(face)_middle.jpg"),
                          cover: room["rs16"].url ?? room["rs1"].url, heat: room["ol"].int, area: area)
    }

    // MARK: playback

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let room = try await room(id)
        guard room["show_status"].int == 1 else { throw LiveError.offline }
        let real = room["room_id"].string
        let script = try await HTTP.json("https://www.douyu.com/swf_api/homeH5Enc", query: [("rids", real)], headers: Self.headers)
        let source = script["data"]["room\(real)"].string
        guard !source.isEmpty else { throw LiveError.unreadable("斗鱼签名脚本") }
        let signed = try Self.sign(script: source, room: real, at: Int(Date.now.timeIntervalSince1970))
        // Signed-out visitors are often given less than they ask for. The answer names what was granted.
        return try await Accounts.orVisitor(.douyu) { try await best(real, signed, prefer: prefer, maxRank: maxRank) }
    }

    private func best(_ real: String, _ signed: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let first = try await play(real, signed, rate: prefer ?? "0")
        let wanted = QualityRank.pick(first.qualities, prefer: prefer, maxRank: maxRank)
        guard let wanted, wanted.id != prefer ?? "0", wanted != first.current else { return first }
        return try await play(real, signed, rate: wanted.id)
    }

    private func play(_ room: String, _ signed: String, rate: String) async throws -> Playback {
        let body = signed + "&cdn=&rate=\(HTTP.escape(rate))&ver=Douyu_223061205&iar=1&ive=1&hevc=0&fa=0"
        let answer = try await HTTP.json("https://www.douyu.com/lapi/live/getH5Play/\(room)",
                                         headers: Accounts.headers(.douyu, Self.headers.merging(["Content-Type": "application/x-www-form-urlencoded"]) { a, _ in a }),
                                         body: Data(body.utf8))
        guard answer["error"].int == 0 else {
            if answer["error"].int == -5 { throw LiveError.offline }
            throw LiveError.refused(answer["msg"].string)
        }
        return try Self.playback(answer["data"])
    }

    static func playback(_ data: JSON) throws -> Playback {
        let address = data["rtmp_url"].string + "/" + data["rtmp_live"].string.htmlUnescaped
        guard let url = URL(string: address.replacingOccurrences(of: "http://", with: "https://")), url.host() != nil else { throw LiveError.offline }
        let qualities = data["multirates"].list.map {
            Quality(id: $0["rate"].string, name: $0["name"].string, rank: rank($0["rate"].int ?? 0, $0["name"].string))
        }
        let used = data["rtmp_cdn"].string
        let source = StreamSource(kind: .flv, url: url, headers: ["Referer": "https://www.douyu.com/", "User-Agent": UserAgent.desktop],
                                  line: data["cdnsWithName"].list.first { $0["cdn"].string == used }?["name"].string ?? used)
        let rate = data["rate"].string
        return Playback(qualities: qualities, current: qualities.first { $0.id == rate }, sources: [source])
    }

    static func rank(_ rate: Int, _ name: String) -> Int {
        if rate == 0 || name.contains("原画") { return QualityRank.source }
        if name.contains("蓝光") { return QualityRank.fullHD }
        if name.contains("超清") { return QualityRank.hd }
        if name.contains("高清") { return QualityRank.sd }
        return QualityRank.low
    }

    /// Runs the script the site serves for this room. It asks only for an MD5 function.
    static func sign(script: String, room: String, at time: Int) throws -> String {
        guard room.allSatisfy(\.isNumber), let context = JSContext() else { throw LiveError.unreadable("斗鱼签名") }
        let digest: @convention(block) (String) -> String = { md5($0) }
        context.setObject(digest, forKeyedSubscript: "radarMD5" as NSString)
        context.evaluateScript("var CryptoJS={MD5:function(s){return {toString:function(){return radarMD5(String(s))}}}};")
        context.evaluateScript(script)
        guard let result = context.evaluateScript("ub98484234('\(room)','\(visitor)','\(time)')")?.toString(),
              result.contains("sign=") else { throw LiveError.unreadable("斗鱼签名") }
        return result
    }

    // MARK: chat

    public func chat(_ id: String) -> AsyncStream<ChatEvent> {
        SocketChat.stream {
            let real = try await room(id)["room_id"].string, shelf = await EmoteShelf.open(EmoteBook.bundled["douyu"] ?? [:]) { await EmoteBook.shared.douyuBook(real) }
            let gifts = Shelf.parts([Int: GiftInfo]()) { await GiftBook.shared.douyu(real, $0) }, early = EarlyGifts(gifts)
            gifts.want()
            return SocketPlan(
                url: URL(string: "wss://danmuproxy.douyu.com:8506")!, headers: ["Origin": "https://www.douyu.com", "User-Agent": UserAgent.desktop],
                hello: [.data(Self.packet("type@=loginreq/roomid@=\(real)/")), .data(Self.packet("type@=joingroup/rid@=\(real)/gid@=-9999/"))],
                heartbeat: .data(Self.packet("type@=mrkl/")), every: 45, silence: 100, read: { early.pass(try Self.read($0.bytes, shelf.book, gifts.value)) })
        }
    }

    static func packet(_ text: String) -> [UInt8] {
        let body = Array(text.utf8)
        var out = [UInt8]()
        out.le(UInt64(body.count + 9), 4)
        out.le(UInt64(body.count + 9), 4)
        out.le(689, 2)
        return out + [0, 0] + body + [0]
    }

    static func read(_ bytes: [UInt8], _ book: [String: URL] = EmoteBook.bundled["douyu"] ?? [:], _ gifts: [Int: GiftInfo] = [:]) throws -> Decoded {
        var out = Decoded(), reader = ByteReader(bytes)
        while reader.left >= 12 {
            let size = Int(try reader.le(4))
            guard size >= 9 else { throw ByteError.malformed }
            try reader.skip(8)
            let body = try reader.take(size - 8).dropLast()
            let fields = fields(String(decoding: body, as: UTF8.self))
            switch fields["type"] {
            case "loginres": out.events.append(.connected)
            case "chatmsg":
                guard let text = fields["txt"], !text.isEmpty else { break }
                out.events.append(.message(ChatMessage(id: fields["cid"] ?? UUID().uuidString, user: fields["nn"] ?? "", parts: EmoteText.brackets(text, book: book),
                                                       color: colors[fields["col"] ?? ""], badges: badges(fields))))
            case "dgb": if let given = gift(fields, gifts) { out.events.append(.message(given)) }
            case "comm_chatmsg": if let said = paid(fields, book) { out.events.append(.message(said)) }
            default: break
            }
        }
        return out
    }

    private static func badges(_ fields: [String: String]) -> [ChatBadge] {
        var all = [ChatBadge]()
        func number(_ key: String) -> Int { Int(fields[key] ?? "") ?? 0 }
        if number("rg") == 4 { all.append(ChatBadge(.moderator, "房管")) } else if number("rg") == 5 { all.append(ChatBadge(.owner, "主播")) }
        if number("nl") > 0 { all.append(ChatBadge(.noble, "贵族", level: number("nl"))) }
        // A diamond fan's medal has a stone in it.
        if number("bl") > 0, let name = fields["bnn"], !name.isEmpty { all.append(ChatBadge(.fan, name, level: number("bl"), edge: number("diaf") == 1 ? 0x7FE3FF : nil)) }
        return all
    }

    private static func face(_ name: String?) -> URL? {
        guard let name, !name.isEmpty else { return nil }
        return URL(string: "https://apic.douyucdn.cn/upload/\(name)_middle.jpg")
    }

    static func gift(_ fields: [String: String], _ book: [Int: GiftInfo]) -> ChatMessage? {
        let id = Int(fields["gfid"] ?? "") ?? 0, info = book[id], name = fields["gfn"].flatMap { $0.isEmpty ? nil : $0 } ?? info?.name ?? ""
        guard !name.isEmpty, let user = fields["nn"] else { return nil }
        let number = max(1, Int(fields["gfcnt"] ?? "") ?? 1)
        var tribute = Tribute(.gift, name: name)
        tribute.count = max(number, Int(fields["hits"] ?? "") ?? 1)
        tribute.running = true
        tribute.yuan = name.hasSuffix("荧光棒") ? 0 : nil
        tribute.code = id
        tribute.avatar = face(fields["ic"])
        tribute.combo = "\(fields["uid"] ?? user)-\(id)"
        return GiftBook.dress(ChatMessage(kind: .gift, user: user, parts: [.text("赠送 \(number) 个\(name)")], badges: badges(fields), tribute: tribute), book)
    }

    /// 高能弹幕: an ordinary comment inside an envelope that says what it cost and how long it stays.
    static func paid(_ fields: [String: String], _ book: [String: URL]) -> ChatMessage? {
        let inside = Self.fields(fields["chatmsg"] ?? "")
        guard fields["btype"] == "voiceDanmu", let text = inside["txt"], !text.isEmpty, let cost = Int(fields["cprice"] ?? "") else { return nil }
        var tribute = Tribute(.words, name: "高能弹幕")
        tribute.yuan = Double(cost) / 100
        tribute.price = Tribute.yuan(Double(cost) / 100)
        tribute.seconds = Int(fields["cet"] ?? "") ?? 60
        tribute.avatar = face(inside["ic"])
        return ChatMessage(id: "douyu-\(fields["vrid"] ?? UUID().uuidString)", kind: .highlight, user: inside["nn"] ?? "", parts: EmoteText.brackets(text, book: book),
                           badges: badges(inside), tribute: tribute)
    }

    private static let colors: [String: UInt32] = ["1": 0xFF0000, "2": 0x1E87F0, "3": 0x7AC84B, "4": 0xFF7F00, "5": 0x9B39F4, "6": 0xFF69B4]

    /// `key@=value/` pairs, where @S is a slash and @A an at sign.
    static func fields(_ text: String) -> [String: String] {
        var result = [String: String]()
        for item in text.split(separator: "/") {
            guard let split = item.range(of: "@=") else { continue }
            result[plain(item[..<split.lowerBound])] = plain(item[split.upperBound...])
        }
        return result
    }
    private static func plain(_ text: Substring) -> String {
        text.contains("@") ? text.replacingOccurrences(of: "@S", with: "/").replacingOccurrences(of: "@A", with: "@") : String(text)
    }
}
