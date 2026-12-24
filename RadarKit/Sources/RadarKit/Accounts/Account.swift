import Foundation

/// A sign-in the person made on the platform's own page. Only its cookies are kept.
public struct Account: Codable, Sendable, Equatable {
    public var platform: Platform
    public var cookies: [String: String]
    public var userID = ""
    public var name = ""
    public var avatar: URL?

    public init(_ platform: Platform, cookies: [String: String]) {
        self.platform = platform
        self.cookies = cookies
    }
    var header: String { header(besides: nil) }

    /// Leaves out names that `other` already has. Douyu gets only its web sign-in, not the long-lived ticket of its sign-in page.
    func header(besides other: String?) -> String {
        let taken = Set((other ?? "").split(separator: ";").map { $0.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces) })
        return cookies.filter { !taken.contains($0.key) && (platform != .douyu || $0.key.hasPrefix("acf_") || $0.key == "dy_did") }
            .sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }
}

/// The sign-ins in use. Each is sent only to its own platform.
public enum Accounts {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var all = [Platform: Account]()

    public static func use(_ account: Account?, for platform: Platform) { lock.withLock { all[platform] = account } }
    public static func current(_ platform: Platform) -> Account? { anonymous ? nil : lock.withLock { all[platform] } }
    @TaskLocal static var anonymous = false

    /// Watching must not depend on the sign-in: when the platform turns the signed-in request away, it is asked again as a visitor.
    static func orVisitor<T: Sendable>(_ platform: Platform, _ act: @Sendable () async throws -> T) async throws -> T {
        do { return try await act() } catch let error as LiveError {
            guard current(platform) != nil else { throw error }
            switch error {
            case .refused, .http, .unreadable: return try await $anonymous.withValue(true) { try await act() }
            default: throw error
            }
        }
    }

    /// For what is public anyway.
    static func asVisitor<T: Sendable>(_ act: @Sendable () async throws -> T) async rethrows -> T { try await $anonymous.withValue(true) { try await act() } }

    /// `headers` with the account's cookies added after any cookies already there.
    static func headers(_ platform: Platform, _ headers: [String: String]) -> [String: String] {
        guard let account = current(platform) else { return headers }
        var out = headers
        out["Cookie"] = [headers["Cookie"], account.header(besides: headers["Cookie"])].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "; ")
        return out
    }
}

/// Where to sign in, and how to tell that it worked.
public struct SignInPage: Sendable {
    public let url: URL
    /// Cookies are read only from these sites.
    public let sites: [String]
    /// All of these being present means signed in. None where that cannot be told, so the person says when it is done.
    public let proof: [String]
    public let desktop: Bool
    /// The button that opens the form, on sites without a page of its own for it.
    public let button: String?
    /// The step in which the site takes over a sign-in made elsewhere. Without it the page looks signed in, but the last proof is missing.
    public let handover: URL?
}

public extension Platform {
    var signIn: SignInPage {
        func page(_ url: String, _ sites: [String], _ proof: [String], desktop: Bool = false, button: String? = nil, handover: String? = nil) -> SignInPage {
            SignInPage(url: URL(string: url)!, sites: sites, proof: proof, desktop: desktop, button: button, handover: handover.flatMap(URL.init(string:)))
        }
        return switch self {
        case .bilibili: page("https://passport.bilibili.com/h5-app/passport/login", ["bilibili.com"], ["SESSDATA", "bili_jct", "DedeUserID"])
        case .twitch: page("https://www.twitch.tv/login", ["twitch.tv"], ["auth-token"])
        case .douyu: page("https://passport.douyu.com/h5/loginActivity", ["douyu.com"], ["acf_uid", "acf_auth"])
        case .huya: page("https://i.huya.com/", ["huya.com"], ["yyuid", "udb_biztoken"], desktop: true)
        case .douyin: page("https://live.douyin.com/", ["douyin.com"], ["sessionid"], desktop: true)
        case .kick: page("https://kick.com/login", ["kick.com"], ["session_token"], desktop: true, button: "[data-testid=login]")
        case .youtube: // The same way as YouTube's own button, `noapp` included, which keeps the YouTube app out of it.
            page("https://accounts.google.com/ServiceLogin?ltmpl=mobile&service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fm.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26app%3Dm%26next%3D%252F%26noapp%3D1",
                 ["youtube.com"], ["SAPISID", "LOGIN_INFO"], handover: "https://m.youtube.com/signin?action_handle_signin=true&app=m&next=%2F&noapp=1")
        case .acfun: page("https://www.acfun.cn/login", ["acfun.cn"], ["acPasstoken", "auth_key"], desktop: true)
        case .kuaishou: page("https://live.kuaishou.com/", ["kuaishou.com"], ["userId", "kuaishou.live.web_st"], desktop: true)
        case .tiktok: page("https://www.tiktok.com/login", ["tiktok.com"], ["sessionid"], desktop: true)
        case .rumble: page("https://rumble.com/login.php", ["rumble.com"], [])
        case .yy: page("https://www.yy.com/", ["yy.com"], [], desktop: true)
        case .cctv: page("https://tv.cctv.com/", ["cctv.com"], [], desktop: true)
        case .migu: page("https://www.miguvideo.com/", ["miguvideo.com"], [], desktop: true)
        case .xiaohongshu: page("https://www.xiaohongshu.com/", ["xiaohongshu.com"], [], desktop: true)
        case .qqsports: page("https://sports.qq.com/", ["qq.com"], [], desktop: true)
        case .espn: page("https://www.espn.com/watch/", ["espn.com"], [], desktop: true)
        }
    }
    /// What signing in adds here, in words for the person.
    var signInBenefit: String {
        switch self {
        case .bilibili: "原画画质、完整昵称、发弹幕、导入关注"
        case .twitch: "发弹幕、导入关注，订阅的频道按订阅权益播放"
        case .douyu: "按账号权限取更高画质，在官网页面里发弹幕"
        case .kick: "发弹幕"
        case .youtube: "发弹幕，官方播放器使用你的账号"
        case .douyin: "用你的账号取流，在官网页面里发弹幕"
        case .huya: "发弹幕"
        case .acfun: "目前登录后没有额外效果，不登录也能看高画质"
        case .yy: "目前登录后没有额外效果，不登录也能看"
        case .kuaishou: "房间页经常要求登录后才能看"
        case .tiktok: "不登录只能试看一小会儿"
        case .rumble: "官方播放器使用你的账号"
        case .cctv: "不登录也能看，部分频道只限中国大陆"
        case .migu: "官方网页使用你的账号，多数节目只限中国大陆"
        case .xiaohongshu, .qqsports: "登录后在官网里看"
        case .espn: "登录后在官网里看，需要你自己的订阅"
        }
    }
    var canSend: Bool { [.bilibili, .twitch, .kick, .huya, .youtube].contains(self) }
    var canImport: Bool { [.bilibili, .twitch].contains(self) }
}

public enum AccountService {
    /// Asks the platform who this is. Throws when the sign-in no longer works.
    public static func identify(_ account: Account) async throws -> Account {
        var out = account
        switch account.platform {
        case .bilibili:
            let answer = try await HTTP.json("https://api.bilibili.com/x/web-interface/nav", headers: Bilibili.headers.merging(["Cookie": account.header]) { _, b in b })
            let me = answer["data"], code = answer["code"].int
            // Any other code is a refusal of the request, not of the sign-in.
            if code == -101 || code == 0 && !me["isLogin"].bool { throw LiveError.refused("登录已失效") }
            guard code == 0 else { throw LiveError.unreadable("账号信息") }
            out.userID = me["mid"].string
            out.name = me["uname"].string
            out.avatar = me["face"].url
        case .twitch:
            let me: JSON
            do { me = try await HTTP.json("https://id.twitch.tv/oauth2/validate", headers: ["Authorization": "OAuth \(account.cookies["auth-token"] ?? "")"]) } catch LiveError.http(401) { throw LiveError.refused("登录已失效") }
            out.userID = me["user_id"].string
            out.name = me["login"].string
            if case .success(let user) = await Twitch.shared.statuses([out.name])[out.name] { out.avatar = user.avatar }
        case .kick:
            let me: JSON
            do { me = try await HTTP.json("https://kick.com/api/v1/user", headers: Kick.signed(account)) } catch LiveError.http(401) { throw LiveError.refused("登录已失效") }
            // A dead sign-in is answered with an empty object, not with an error.
            guard me["id"].int != nil else { throw LiveError.refused("登录已失效") }
            out.userID = me["id"].string
            out.name = me["username"].string
            out.avatar = me["profile_pic"].url ?? me["profilepic"].url
        case .douyu:
            let answer = try await HTTP.json("https://www.douyu.com/wgapi/livenc/liveweb/follow/top3", headers: Douyu.headers.merging(["Cookie": account.header]) { _, b in b })
            // Only this answer means signed out. Any other surprise must not block a good sign-in.
            if answer["error"].int == -1 { throw LiveError.refused("登录已失效") }
            out.userID = account.cookies["acf_uid"] ?? ""
            out.name = account.cookies["acf_nickname"]?.removingPercentEncoding ?? ""
            out.avatar = account.cookies["acf_avatar"]?.removingPercentEncoding.flatMap { URL(string: ($0.hasPrefix("//") ? "https:" + $0 : $0) + "middle.jpg") }
        // For these three the name and picture are an extra, so an odd answer leaves the sign-in as it is.
        case .huya:
            out.userID = account.cookies["yyuid"] ?? ""
            if let text = try? await HTTP.text("https://www.huya.com/udb_web/checkLogin.php", headers: ["Referer": "https://www.huya.com/", "User-Agent": UserAgent.desktop, "Cookie": account.header]) { readHuya(text, &out) }
        case .youtube:
            if let text = try? await HTTP.text("https://www.youtube.com/getAccountSwitcherEndpoint", headers: ["User-Agent": UserAgent.desktop, "Cookie": account.header]) { readYouTube(text, &out) }
        case .acfun:
            out.name = account.cookies["ac_username"]?.removingPercentEncoding ?? ""
            out.userID = account.cookies["auth_key"] ?? ""
            out.avatar = account.cookies["ac_userimg"]?.removingPercentEncoding.flatMap { JSON($0).url }
        case .kuaishou, .yy, .tiktok, .rumble, .cctv, .migu, .xiaohongshu, .qqsports, .espn: break // Only their own pages use the sign-in.
        case .douyin:
            let headers = ["Referer": "https://live.douyin.com/", "User-Agent": UserAgent.desktop, "Cookie": account.header]
            let first = try? await HTTP.json("https://www.douyin.com/passport/account/info/v2/?aid=6383", headers: headers)
            if let first { readDouyin(first["data"], &out) }
            guard first?["data"]["user_id"].string.nilIfZero == nil else { break }
            let second = try? await HTTP.json("https://live.douyin.com/webcast/user/me/?aid=6383&app_name=douyin_web&live_id=1&device_platform=web", headers: headers)
            if let second { readDouyin(second["data"], &out) }
            // Only when both say so.
            if first?["data"]["error_code"].int == 13, second?["status_code"].int == 20003 { throw LiveError.refused("登录已失效") }
        }
        return out
    }

    static func readHuya(_ text: String, _ out: inout Account) {
        guard let me = try? JSON(text: text), me["isLogined"].bool else { return }
        if let name = [me["userNick"].string, me["userName"].string].first(where: { !$0.isEmpty }) { out.name = name }
        out.avatar = me["userLogo"].url ?? out.avatar
    }

    static func readDouyin(_ me: JSON, _ out: inout Account) {
        if let name = [me["screen_name"].string, me["nickname"].string, me["name"].string].first(where: { !$0.isEmpty && $0 != "account_info_error" }) { out.name = name }
        if let id = [me["user_id"].string, me["id_str"].string].compactMap(\.nilIfZero).first { out.userID = id }
        out.avatar = me["avatar_url"].url ?? me["avatar_thumb"]["url_list"][0].url ?? out.avatar
    }

    /// The list behind "switch account", with the one in use marked.
    static func readYouTube(_ text: String, _ out: inout Account) {
        guard let start = text.firstIndex(of: "{"), let answer = try? JSON(text: String(text[start...])) else { return }
        var found = [JSON]()
        func look(_ part: JSON, _ depth: Int) {
            guard depth < 24 else { return }
            for (key, value) in part.object { if key == "accountItem" { found.append(value) } else { look(value, depth + 1) } }
            for value in part.list { look(value, depth + 1) }
        }
        look(answer, 0)
        guard let me = found.first(where: { $0["isSelected"].bool }) ?? (found.count == 1 ? found.first : nil) else { return }
        let name = me["accountName"]["simpleText"].string.isEmpty ? me["accountName"]["runs"][0]["text"].string : me["accountName"]["simpleText"].string
        if !name.isEmpty { out.name = name }
        out.avatar = me["accountPhoto"]["thumbnails"].list.last?["url"].url ?? out.avatar
    }

    /// Says `text` in the room as the signed-in person.
    public static func send(_ text: String, to room: RoomKey) async throws {
        guard let account = Accounts.current(room.platform) else { throw LiveError.refused("还没有登录") }
        let text = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        switch room.platform {
        case .bilibili: try await Bilibili.shared.send(text, room: room.id, account)
        case .twitch: try await TwitchSender.send(text, channel: Twitch.login(room.id), account)
        case .kick: try await Kick.shared.send(text, room: room.id, account)
        case .huya: try await Huya.shared.send(text, room: room.id, account)
        case .youtube: try await YouTube.shared.send(text, room: room.id, account)
        default: throw LiveError.unsupported("这个平台还不能发弹幕")
        }
    }

    /// The rooms this person follows on the platform.
    public static func follows(_ platform: Platform) async throws -> [Streamer] {
        guard let account = Accounts.current(platform) else { throw LiveError.refused("还没有登录") }
        switch platform {
        case .bilibili: return try await Bilibili.shared.follows(account)
        case .twitch: return try await Twitch.shared.follows(account)
        default: throw LiveError.unsupported("这个平台还不能导入关注")
        }
    }
}

extension Bilibili {
    func send(_ text: String, room id: String, _ account: Account) async throws {
        guard text.count <= 40 else { throw LiveError.refused("一条最多 40 个字") }
        let info = try await HTTP.json("https://api.live.bilibili.com/room/v1/Room/get_info", query: [("room_id", id)], headers: Self.headers)
        guard let token = account.cookies["bili_jct"] else { throw LiveError.refused("登录凭证里没有 bili_jct，不能发弹幕，请在登录页重新登录") }
        let body = HTTP.form([("bubble", "0"), ("msg", text), ("color", "16777215"), ("mode", "1"), ("fontsize", "25"), ("rnd", String(Int(Date.now.timeIntervalSince1970))),
                              ("roomid", info["data"]["room_id"].string), ("csrf", token), ("csrf_token", token)])
        let answer = try await HTTP.json("https://api.live.bilibili.com/msg/send", headers: Accounts.headers(.bilibili, Self.headers.merging(["Content-Type": "application/x-www-form-urlencoded"]) { a, _ in a }), body: Data(body.utf8))
        guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
        // Code 0 with one of these letters means that a filter swallowed the message.
        switch answer["message"].string {
        case "f": throw LiveError.refused("含有平台屏蔽词，没有发出")
        case "k": throw LiveError.refused("含有主播设置的屏蔽词，没有发出")
        default: break
        }
    }

    func follows(_ account: Account) async throws -> [Streamer] {
        var all = [Streamer](), page = 1, pages = 1
        repeat {
            let answer = try await HTTP.json("https://api.live.bilibili.com/xlive/web-ucenter/user/following", query: [("page", String(page)), ("page_size", "9"), ("ignoreRecord", "1"), ("hit_ab", "true")],
                                             headers: Accounts.headers(.bilibili, Self.headers))
            guard answer["code"].int == 0 else { throw LiveError.refused(answer["message"].string) }
            for item in answer["data"]["list"].list where item["roomid"].int ?? 0 > 0 {
                all.append(Streamer(RoomKey(.bilibili, item["roomid"].string), name: item["uname"].string, avatar: item["face"].url))
            }
            pages = min(60, answer["data"]["totalPage"].int ?? 1)
            page += 1
        } while page <= pages
        return all
    }
}

extension Twitch {
    func follows(_ account: Account) async throws -> [Streamer] {
        var all = [Streamer](), cursor = ""
        for _ in 0..<10 {
            let after = cursor.isEmpty ? "" : ",after:\"\(cursor)\""
            let list: JSON
            do {
                list = try await ask("{currentUser{follows(first:100\(after)){edges{cursor node{login displayName profileImageURL(width:300)}} pageInfo{hasNextPage}}}}", signedIn: true)["currentUser"]["follows"]
            } catch LiveError.http(401) { throw LiveError.refused("登录已失效") }
            guard list["edges"].exists else { throw LiveError.unreadable("关注列表") }
            for edge in list["edges"].list {
                let node = edge["node"]
                guard !node["login"].string.isEmpty else { continue }
                all.append(Streamer(RoomKey(.twitch, node["login"].string), name: node["displayName"].string, avatar: node["profileImageURL"].url))
                cursor = edge["cursor"].string
            }
            guard list["pageInfo"]["hasNextPage"].bool, cursor.allSatisfy({ $0.isASCII && $0 != "\"" && $0 != "\\" }) else { break }
        }
        return all
    }
}

extension Kick {
    static func signed(_ account: Account) -> [String: String] {
        ["Accept": "application/json", "Authorization": "Bearer \(account.cookies["session_token"]?.removingPercentEncoding ?? "")"]
    }

    func send(_ text: String, room id: String, _ account: Account) async throws {
        guard text.count <= 500 else { throw LiveError.refused("一条最多 500 个字") }
        guard let room = try await channel(id)["chatroom"]["id"].int else { throw LiveError.unreadable("聊天室") }
        let body = try JSONSerialization.data(withJSONObject: ["content": text, "type": "message"])
        // The reason for a refusal is in the body, whatever the status code.
        let (data, raw) = try await HTTP.session.data(for: HTTP.request("https://kick.com/api/v2/messages/send/\(room)", headers: Self.signed(account).merging(["Content-Type": "application/json"]) { a, _ in a }, body: body))
        if let why = Self.refusal((try? JSON(data: data)) ?? JSON(nil), code: (raw as? HTTPURLResponse)?.statusCode ?? 0) { throw LiveError.refused(why) }
    }

    static func refusal(_ answer: JSON, code: Int) -> String? {
        let status = answer["status"]
        guard !(200..<300).contains(code) || status["error"].bool else { return nil }
        let why = status["message"].string.isEmpty ? answer["message"].string : status["message"].string
        if code == 401 || why.contains("not authenticated") { return "登录已失效" }
        for (mark, words) in [("FOLLOWERS_ONLY", "这个聊天室只有关注者能发言"), ("SUBSCRIBERS_ONLY", "这个聊天室只有订阅者能发言"), ("SLOW_MODE", "发得太快，聊天室开了慢速模式"),
                              ("BANNED", "你在这个聊天室被禁言了"), ("EMOTES_ONLY", "这个聊天室只能发表情"), ("NO_LINKS", "这个聊天室不能发链接"), ("RATE_LIMIT", "发得太快，请稍后再试")] where why.uppercased().contains(mark) { return words }
        return why.isEmpty ? "Kick 返回错误 \(code)" : why
    }
}

/// Twitch takes chat over its own socket. One short connection per message is enough for typing by hand.
enum TwitchSender {
    static func send(_ text: String, channel: String, _ account: Account) async throws {
        guard text.count <= 500 else { throw LiveError.refused("一条最多 500 个字") }
        let socket = URLSession.shared.webSocketTask(with: URL(string: "wss://irc-ws.chat.twitch.tv:443")!)
        socket.resume()
        // Waiting on the socket does not end with its task, only with the socket.
        let late = Task { try await Task.sleep(for: .seconds(12)); socket.cancel(with: .goingAway, reason: nil) }
        defer { late.cancel(); socket.cancel(with: .goingAway, reason: nil) }
        do { try await talk(socket, text, channel, account) } catch let error as LiveError { throw error } catch { throw LiveError.refused("Twitch 没有回应，这条可能没有发出") }
    }

    private static func talk(_ socket: URLSessionWebSocketTask, _ text: String, _ channel: String, _ account: Account) async throws {
        for line in ["CAP REQ :twitch.tv/tags twitch.tv/commands", "PASS oauth:\(account.cookies["auth-token"] ?? "")", "NICK \(account.name.lowercased())", "JOIN #\(channel)"] {
            try await socket.send(.string(line))
        }
        let marker = UUID().uuidString.lowercased()
        var sent = false
        while true {
            guard case .string(let lines) = try await socket.receive() else { continue }
            for line in lines.split(whereSeparator: \.isNewline) {
                switch reply(String(line), channel: channel) {
                case .joined where !sent:
                    sent = true
                    try await socket.send(.string("@client-nonce=\(marker) PRIVMSG #\(channel) :\(text)"))
                case .joined: return // The room state comes again once the message is accepted.
                case .refused(let why): throw LiveError.refused(why)
                case .other: break
                }
            }
        }
    }

    enum Reply: Equatable { case joined, refused(String), other }

    static func reply(_ line: String, channel: String) -> Reply {
        let rest = line.hasPrefix("@") ? String(line.drop { $0 != " " }.dropFirst()) : line
        let parts = rest.split(separator: " ", maxSplits: 3).map(String.init)
        guard parts.count > 1 else { return .other }
        if parts[1] == "USERSTATE", parts.count > 2, parts[2] == "#\(channel)" { return .joined }
        guard parts[1] == "NOTICE" else { return .other }
        let why = parts.count > 3 ? String(parts[3].drop { $0 == ":" }) : ""
        return .refused(why.contains("authentication failed") ? "登录已失效" : why)
    }
}

private extension String { var nilIfZero: String? { isEmpty || self == "0" ? nil : self } }
