import Foundation

public struct AcFun: LivePlatform {
    public static let shared = AcFun()
    public let platform = Platform.acfun
    private static let headers = ["Referer": "https://live.acfun.cn/"]

    private func info(_ id: String) async throws -> JSON {
        guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw LiveError.notFound }
        let answer = try await HTTP.json("https://live.acfun.cn/api/live/info", query: [("authorId", id)], headers: Self.headers)
        guard answer["result"].int == 0, answer["user"].exists else { throw LiveError.notFound }
        return answer
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] { await eachRoom(ids) { Self.status($0, try await info($0)) } }

    static func status(_ id: String, _ room: JSON) -> RoomStatus {
        let live = !room["liveId"].string.isEmpty, owner = room["user"]
        return RoomStatus(key: RoomKey(.acfun, id), state: live ? .live : .offline, name: owner["name"].string, title: live ? room["title"].string : "",
                          category: live ? room["type"]["name"].string : "", avatar: owner["headUrl"].url, cover: live ? room["coverUrls"][0].url : nil,
                          heat: live ? room["onlineCount"].int : nil, startedAt: live ? room["createTime"].double.map { Date(timeIntervalSince1970: $0 / 1000) } : nil)
    }

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        guard !(try await info(id))["liveId"].string.isEmpty else { throw LiveError.offline }
        var visitor = try await AcFunVisitor.shared.pass(renew: false), answer = try await start(id, visitor)
        if answer["result"].int != 1 { visitor = try await AcFunVisitor.shared.pass(renew: true); answer = try await start(id, visitor) }
        guard answer["result"].int == 1 else { throw LiveError.refused(answer["error_msg"].string) }
        return try Self.playback(try JSON(text: answer["data"]["videoPlayRes"].string), prefer: prefer, maxRank: maxRank)
    }

    private func start(_ id: String, _ visitor: AcFunVisitor.Pass) async throws -> JSON {
        try await HTTP.json("https://api.kuaishouzt.com/rest/zt/live/web/startPlay",
                            query: [("subBiz", "mainApp"), ("kpn", "ACFUN_APP"), ("kpf", "PC_WEB"), ("userId", visitor.user), ("did", visitor.device), ("acfun.api.visitor_st", visitor.token)],
                            headers: Self.headers.merging(["Content-Type": "application/x-www-form-urlencoded"]) { $1 }, body: Data(HTTP.form([("authorId", id), ("pullStreamType", "FLV")]).utf8))
    }

    static func playback(_ list: JSON, prefer: String?, maxRank: Int) throws -> Playback {
        var qualities = [Quality](), addresses = [String: [URL]]()
        for line in list["liveAdaptiveManifest"].list {
            for item in line["adaptationSet"]["representation"].list {
                guard let url = item["url"].url else { continue }
                let id = item["qualityType"].string
                if addresses[id] == nil { qualities.append(Quality(id: id, name: item["name"].string, rank: rank(id))) }
                addresses[id, default: []].append(url)
            }
        }
        qualities.sort { $0.rank > $1.rank }
        guard let wanted = QualityRank.pick(qualities, prefer: prefer, maxRank: maxRank) else { throw LiveError.offline }
        let headers = headers.merging(["User-Agent": UserAgent.desktop]) { $1 }
        return Playback(qualities: qualities, current: wanted,
                        sources: (addresses[wanted.id] ?? []).enumerated().map { StreamSource(kind: .flv, url: $1, headers: headers, line: "线路 \($0 + 1)") })
    }

    static func rank(_ kind: String) -> Int {
        switch kind {
        case "BLUE_RAY": QualityRank.source
        case "SUPER": QualityRank.fullHD
        case "HIGH": QualityRank.hd
        case "STANDARD": QualityRank.sd
        default: QualityRank.low
        }
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> { noChat("AcFun 的弹幕还没有接入") }
}

/// What the site gives everyone who visits without an account.
actor AcFunVisitor {
    struct Pass: Sendable { let user, device, token: String }
    static let shared = AcFunVisitor()
    private var saved: (at: Date, pass: Pass)?

    func pass(renew: Bool) async throws -> Pass {
        if !renew, let saved, saved.at.timeIntervalSinceNow > -3600 { return saved.pass }
        let (_, response) = try await HTTP.send(HTTP.request("https://live.acfun.cn/"))
        guard let device = HTTP.cookie("_did", in: response) else { throw LiveError.refused("没有访客标识") }
        let answer = try await HTTP.json("https://id.app.acfun.cn/rest/app/visitor/login",
                                         headers: ["Cookie": "_did=\(device)", "Referer": "https://live.acfun.cn/", "Content-Type": "application/x-www-form-urlencoded"], body: Data("sid=acfun.api.visitor".utf8))
        let token = answer["acfun.api.visitor_st"].string
        guard !token.isEmpty else { throw LiveError.refused("没有访客标识") }
        let pass = Pass(user: answer["userId"].string, device: device, token: token)
        saved = (.now, pass)
        return pass
    }
}

/// A room whose comments cannot be read.
func noChat(_ why: String) -> AsyncStream<ChatEvent> { AsyncStream { $0.yield(.unavailable(why)); $0.finish() } }
