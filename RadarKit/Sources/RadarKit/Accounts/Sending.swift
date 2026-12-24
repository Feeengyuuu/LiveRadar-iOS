import Foundation

// MARK: Huya

extension Huya {
    private static let agent = "webh5&2611251004&websocket"
    private static let mute = "虎牙没有回应，这条可能没有发出"

    /// Over a connection of its own: first the sign-in, then the words.
    func send(_ text: String, room id: String, _ account: Account) async throws {
        guard text.utf16.count <= 30 else { throw LiveError.refused("一条最多 30 个字") }
        guard let me = Int64(account.cookies["yyuid"] ?? ""), me > 0 else { throw LiveError.refused("登录凭证不完整，请重新登录虎牙") }
        let room = try await room(id), channel = room["chTopId"].int ?? 0, sub = room["subChId"].int ?? channel
        guard channel > 0 else { throw LiveError.offline }
        let words = Self.words(text, channel: channel, sub: sub, host: room["profileInfo"]["uid"].int ?? channel, me: me, account)
        let plan = SocketPlan(url: URL(string: "wss://cdnws.api.huya.com")!, headers: ["Origin": "https://www.huya.com", "User-Agent": UserAgent.desktop],
                              hello: [.data(Self.hello(me, account))], plain: true, read: { _ in Decoded() })
        do {
            let why: String = try await SocketChat.talk(plan, within: 12) { frame in
                switch try Self.reply(frame.bytes) {
                case .known: ([.data(words)], nil)
                case .unknown: throw LiveError.refused("登录已失效")
                case .sent: ([], "")
                case .refused(let why): ([], why)
                case .other: ([], nil)
                }
            }
            if !why.isEmpty { throw LiveError.refused(why) }
        } catch let error as LiveError { throw error } catch { throw LiveError.refused(Self.mute) }
    }

    static func hello(_ me: Int64, _ account: Account) -> [UInt8] {
        let who = Tars.write([(0, .int(me)), (1, .text(agent)), (2, .text(account.header)), (3, .text(account.cookies["guid"] ?? "")), (4, .int(1)), (5, .text(""))])
        return Tars.write([(0, .int(10)), (1, .bytes(who)), (2, .int(0))])
    }

    static func words(_ text: String, channel: Int, sub: Int, host: Int, me: Int64, _ account: Account) -> [UInt8] {
        let user = Tars.record([0: .int(me), 1: .text(account.cookies["guid"] ?? ""), 2: .text(""), 3: .text(agent), 4: .text(account.header), 5: .int(0), 6: .text("Chrome"), 7: .text("")])
        // White, and nothing special about size or place.
        let look = Tars.record([0: .int(-1), 1: .int(4), 2: .int(0), 3: .int(-1), 4: .int(-1), 5: .int(-1)])
        let edge = Tars.record([0: .int(0), 1: .int(0), 2: .int(-1), 3: .int(100), 4: .int(-1), 5: .int(100), 6: .text(""), 7: .int(-1), 8: .int(-1)])
        let flight = Tars.record([0: .int(-1), 1: .int(4), 2: .int(0), 3: .int(1), 4: .int(0), 5: edge, 6: .list([]), 7: .int(0), 8: .int(-1)])
        let ask = Tars.record([0: user, 1: .int(Int64(channel)), 2: .int(Int64(sub)), 3: .text(text), 4: .int(0), 5: look, 6: flight, 7: .list([]), 8: .int(Int64(host)), 9: .list([]),
                               10: .record([0: .int(0), 1: .int(0), 2: .int(0)]), 11: .int(0)])
        let inside = Tars.write([(0, .map([(.text("tReq"), .bytes(Tars.write([(0, ask)])))]))])
        let packet = Tars.write([(1, .int(3)), (2, .int(0)), (3, .int(0)), (4, .int(1)), (5, .text("liveui")), (6, .text("sendMessage")), (7, .bytes(inside)), (8, .int(0)), (9, .map([])), (10, .map([]))])
        var whole = [UInt8]()
        whole.be(UInt64(packet.count + 4), 4)
        whole += packet
        return Tars.write([(0, .int(3)), (1, .bytes(whole)), (2, .int(0)), (3, .text("")), (4, .int(0)), (5, .int(0)), (6, .text(md5(whole)))])
    }

    enum Reply: Equatable { case known, unknown, sent, refused(String), other }

    static func reply(_ bytes: [UInt8]) throws -> Reply {
        guard let outer = try? Tars.read(bytes) else { return .other }
        switch outer[0].int {
        case 11: return try Tars.read(outer[1].bytes)[0].int == 0 ? .known : .unknown
        case 4:
            let answer = try Tars.read(Array(outer[1].bytes.dropFirst(4)))
            guard answer[6].text == "sendMessage" else { return .other }
            guard case .map(let parts) = try Tars.read(answer[7].bytes)[0], let body = parts.first(where: { $0.0.text == "tRsp" })?.1.bytes else { return .refused(mute) }
            let result = try Tars.read(body)[0], code = result[0].int
            if code == 0 { return .sent }
            return .refused(!result[2].text.isEmpty ? result[2].text : code == 905 ? "虎牙要求先绑定手机号才能发弹幕" : "虎牙没有接受这条弹幕（\(code)）")
        default: return .other
        }
    }
}

// MARK: YouTube

extension YouTube {
    private static let site = "https://www.youtube.com"

    /// The same two steps as the site's chat window: it is opened with the sign-in, and what it holds goes along with the words.
    func send(_ text: String, room id: String, _ account: Account) async throws {
        guard text.count <= 200 else { throw LiveError.refused("一条最多 200 个字") }
        guard let secret = account.cookies["SAPISID"] ?? account.cookies["__Secure-3PAPISID"] else { throw LiveError.refused("登录凭证不完整，请重新登录 YouTube") }
        let video = Self.details(try await page(id))
        guard video["isLive"].bool else { throw LiveError.offline }
        let room = try await HTTP.text("\(Self.site)/live_chat?is_popout=1&v=\(HTTP.escape(video["videoId"].string))", headers: ["Accept-Language": "en-US,en;q=0.8", "Cookie": account.header])
        let desk = try Self.desk(room)
        var headers = ["Content-Type": "application/json", "Cookie": account.header, "Origin": Self.site, "X-Origin": Self.site, "X-Goog-AuthUser": desk.seat,
                       "Authorization": Self.proof(secret, at: Int(Date.now.timeIntervalSince1970))]
        if let channel = desk.channel { headers["X-Goog-PageId"] = channel }
        let body: [String: Any] = ["context": ["client": ["clientName": "WEB", "clientVersion": desk.version, "hl": "en"]], "params": desk.ticket,
                                   "richMessage": ["textSegments": [["text": text]]], "clientMessageId": UUID().uuidString.lowercased()]
        let answer: JSON
        do {
            answer = try await HTTP.json("\(Self.site)/youtubei/v1/live_chat/send_message?key=\(HTTP.escape(desk.key))&prettyPrint=false", headers: headers, body: try JSONSerialization.data(withJSONObject: body))
        } catch LiveError.http(401) { throw LiveError.refused("登录已失效") } catch LiveError.http(403) { throw LiveError.refused("YouTube 没有接受这条留言，可能需要先为账号创建频道") }
        if let why = Self.refusal(answer) { throw LiveError.refused(why) }
    }

    static func proof(_ secret: String, at time: Int) -> String { "SAPISIDHASH \(time)_\(sha1("\(time) \(secret) \(site)"))" }

    struct Desk { let key, version, ticket, seat: String, channel: String? }

    /// What the chat window needs for sending. It is only there for those who may write.
    static func desk(_ page: String) throws -> Desk {
        guard let key = page.firstMatch(#""INNERTUBE_API_KEY":"([^"]+)""#), let version = page.firstMatch(#""INNERTUBE_CLIENT_VERSION":"([^"]+)""#) else { throw LiveError.unreadable("聊天室") }
        guard page.firstMatch(#""LOGGED_IN":(true)"#) != nil else { throw LiveError.refused("登录已失效") }
        guard let ticket = page.firstMatch(#""sendLiveChatMessageEndpoint":\{"params":"([^"]+)""#) else {
            let start = page.range(of: "\"liveChatRestrictedParticipationRenderer\":{")
            let why = start.flatMap { String(page[$0.upperBound...].prefix(1500)).firstMatch(#""text":"([^"]+)""#) }
            throw LiveError.refused(why.map { "这个聊天室现在不能发言：\($0)" } ?? "这个聊天室现在不能发言")
        }
        return Desk(key: key, version: version, ticket: ticket.replacingOccurrences(of: "\\u003d", with: "="), seat: page.firstMatch(#""SESSION_INDEX":"?([0-9]+)"#) ?? "0",
                    channel: page.firstMatch(#""DELEGATED_SESSION_ID":"([^"]+)""#))
    }

    /// Nil when the words are in the chat.
    static func refusal(_ answer: JSON) -> String? {
        if answer["actions"].list.contains(where: { $0["addChatItemAction"]["item"].exists }) { return nil }
        if let time = answer["timeoutDurationUsec"].double { return "你被禁言了，还剩 \(max(1, Int(time / 1_000_000))) 秒" }
        let note = answer["errorMessage"]["liveChatTextActionsErrorMessageRenderer"]["errorText"]
        let why = note["simpleText"].string.isEmpty ? note["runs"].list.map { $0["text"].string }.joined() : note["simpleText"].string
        return why.isEmpty ? "YouTube 没有接受这条留言" : why
    }
}
