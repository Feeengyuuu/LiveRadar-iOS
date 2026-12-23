import Foundation

public struct YY: LivePlatform {
    public static let shared = YY()
    public let platform = Platform.yy
    private static let headers = ["Referer": "https://wap.yy.com/"]

    /// "channel" or "channel_subchannel", as in the site's own links.
    static func parts(_ id: String) throws -> (String, String) {
        let parts = id.split(separator: "_").map(String.init)
        guard (1...2).contains(parts.count), parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { throw LiveError.notFound }
        return (parts[0], parts.last!)
    }

    public func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>] {
        await eachRoom(ids) { id in
            let (channel, sub) = try Self.parts(id)
            return try Self.status(id, try await HTTP.json("https://www.yy.com/api/liveInfoDetail/\(channel)/\(sub)/0", headers: ["Referer": "https://www.yy.com/"]))
        }
    }

    /// A channel at rest and one that does not exist are answered alike.
    static func status(_ id: String, _ answer: JSON) throws -> RoomStatus {
        guard answer["resultCode"].int == 0 else { throw LiveError.unreadable("直播间") }
        let room = answer["data"]
        return RoomStatus(key: RoomKey(.yy, id), state: room.exists ? .live : .offline, name: room["name"].string, title: room["desc"].string,
                          cover: room["thumb2"].url, heat: room["users"].int)
    }

    public func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback {
        let (channel, sub) = try Self.parts(id)
        return try Self.playback(try await HTTP.text("https://interface.yy.com/hls/new/get/\(channel)/\(sub)/1200?source=wapyy&callback=radar", headers: Self.headers, agent: UserAgent.phone))
    }

    static func playback(_ text: String) throws -> Playback {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), let answer = try? JSON(text: String(text[start...end])) else { throw LiveError.unreadable("播放地址") }
        guard let url = answer["hls"].url else { throw LiveError.offline }
        return Playback(qualities: [], current: nil, sources: [StreamSource(kind: .hls, url: url, headers: headers.merging(["User-Agent": UserAgent.phone]) { $1 }, line: "HLS")])
    }

    public func chat(_ id: String) -> AsyncStream<ChatEvent> { noChat("YY 的弹幕还没有接入") }
}
