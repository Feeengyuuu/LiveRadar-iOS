import Foundation

public enum Platform: String, Codable, CaseIterable, Sendable, Identifiable {
    // New ones go to the end: each one's place in this list names its web storage, sign-in included.
    case bilibili, douyu, huya, douyin, twitch, kick, youtube, acfun, kuaishou, yy, tiktok, rumble, cctv, migu, xiaohongshu, qqsports, espn

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .bilibili: "哔哩哔哩"
        case .douyu: "斗鱼"
        case .huya: "虎牙"
        case .douyin: "抖音"
        case .twitch: "Twitch"
        case .kick: "Kick"
        case .youtube: "YouTube"
        case .acfun: "AcFun"
        case .kuaishou: "快手"
        case .yy: "YY"
        case .tiktok: "TikTok"
        case .rumble: "Rumble"
        case .cctv: "央视网"
        case .migu: "咪咕视频"
        case .xiaohongshu: "小红书"
        case .qqsports: "腾讯体育"
        case .espn: "ESPN"
        }
    }
}

public struct RoomKey: Hashable, Codable, Sendable {
    public let platform: Platform
    public let id: String
    public init(_ platform: Platform, _ id: String) {
        self.platform = platform
        self.id = id
    }
}

public enum LiveState: String, Codable, Sendable {
    case live, replay, offline
}

/// A part of a platform, such as one game. The id is the platform's own.
public struct Area: Codable, Sendable, Hashable {
    public let id: String, name: String
    public init?(id: String, name: String) {
        guard !id.isEmpty, id != "0", !name.isEmpty else { return nil }
        self.id = id
        self.name = name
    }
}

/// What a platform says about one room right now.
public struct RoomStatus: Codable, Sendable, Hashable {
    public var key: RoomKey
    public var state: LiveState
    public var name: String
    public var title: String
    public var category: String
    public var avatar: URL?
    public var cover: URL?
    public var heat: Int?
    public var startedAt: Date?
    /// The platform's own word for the language spoken, such as `EN` or `English`.
    public var language: String?
    /// Where the room is listed, or was last. Nil on platforms that cannot be browsed.
    public var area: Area?

    public init(key: RoomKey, state: LiveState, name: String, title: String = "", category: String = "",
                avatar: URL? = nil, cover: URL? = nil, heat: Int? = nil, startedAt: Date? = nil, language: String? = nil, area: Area? = nil) {
        self.key = key
        self.state = state
        self.name = name
        self.title = title
        self.category = category
        self.avatar = avatar
        self.cover = cover
        self.heat = heat
        self.startedAt = startedAt
        self.language = language
        self.area = area
    }
}

public struct Quality: Hashable, Sendable, Identifiable, Codable {
    /// The platform's own code for this quality.
    public let id: String
    public let name: String
    /// Higher is better. Used to match a preference across platforms.
    public let rank: Int
    public init(id: String, name: String, rank: Int) {
        self.id = id
        self.name = name
        self.rank = rank
    }
}

public struct StreamSource: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// Continuous FLV over HTTP, played by FLVEngine.
        case flv
        /// A playlist that names its next pieces early, played by FLVEngine while they are being made.
        case pieces
        /// Played by AVPlayer.
        case hls
        /// A recording, played by AVPlayer from `start`.
        case file
        /// The platform's own embedded player.
        case embed
    }
    public let kind: Kind
    public let url: URL
    public let headers: [String: String]
    public let line: String
    /// The playlist offers pieces early, which `LiveList` can use.
    public let early: Bool
    /// A playlist with the same sound and as little else as possible.
    public let sound: URL?
    /// Where a recording is being shown right now, in seconds.
    public let start: Double
    /// A recording in pieces, to be played instead of the file at `url`.
    public let reel: Reel?
    public init(kind: Kind, url: URL, headers: [String: String] = [:], line: String, early: Bool = false, sound: URL? = nil, start: Double = 0, reel: Reel? = nil) {
        self.reel = reel
        self.start = start
        self.kind = kind
        self.url = url
        self.headers = headers
        self.line = line
        self.early = early
        self.sound = sound
    }
}

/// Everything needed to start watching. Addresses expire, so ask again for each attempt.
public struct Playback: Sendable {
    public let qualities: [Quality]
    public let current: Quality?
    public let sources: [StreamSource]
    public init(qualities: [Quality], current: Quality?, sources: [StreamSource]) {
        self.qualities = qualities
        self.current = current
        self.sources = sources
    }
}

public enum LiveError: LocalizedError, Sendable, Equatable {
    case offline
    case notFound
    case http(Int)
    case refused(String)
    case unreadable(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .offline: "主播没有开播"
        case .notFound: "找不到这个直播间"
        case .http(let code): "平台返回错误 \(code)"
        case .refused(let why): "平台拒绝了请求：\(why)"
        case .unreadable(let what): "看不懂平台的返回：\(what)"
        case .unsupported(let what): what
        }
    }
}

public protocol LivePlatform: Sendable {
    var platform: Platform { get }
    /// One failed room must not hide the others.
    func statuses(_ ids: [String]) async -> [String: Result<RoomStatus, any Error>]
    /// `prefer` is a quality id from an earlier answer, or nil for the best one up to `maxRank`.
    func playback(_ id: String, prefer: String?, maxRank: Int) async throws -> Playback
    /// Reconnects by itself. Ends only when the reader stops.
    func chat(_ id: String) -> AsyncStream<ChatEvent>
    /// Who is live in one area, the most watched first. `languages` are two letters each; none means all.
    func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus]
}

public extension LivePlatform {
    func browse(_ area: Area, languages: [String]) async throws -> [RoomStatus] { [] }
}

public enum QualityRank {
    public static let low = 1, sd = 2, hd = 3, fullHD = 4, source = 5

    public static func pick(_ all: [Quality], prefer: String?, maxRank: Int) -> Quality? {
        if let prefer, let same = all.first(where: { $0.id == prefer }) { return same }
        let sorted = all.sorted { $0.rank > $1.rank }
        return sorted.first { $0.rank <= maxRank } ?? sorted.last
    }

    static func of(height: Int) -> Int {
        switch height {
        case 1081...: source
        case 1080: fullHD
        case 720..<1080: hd
        case 480..<720: sd
        default: low
        }
    }
}

public enum Platforms {
    public static func service(_ platform: Platform) -> any LivePlatform {
        switch platform {
        case .bilibili: Bilibili.shared
        case .douyu: Douyu.shared
        case .huya: Huya.shared
        case .douyin: Douyin.shared
        case .twitch: Twitch.shared
        case .kick: Kick.shared
        case .youtube: YouTube.shared
        case .acfun: AcFun.shared
        case .yy: YY.shared
        case .kuaishou, .tiktok, .rumble, .cctv, .migu, .xiaohongshu, .qqsports, .espn: OfficialPage(platform: platform)
        }
    }
}

/// Runs one request per room with a limit on how many are open at once.
func eachRoom(_ ids: [String], limit: Int = 5,
              _ fetch: @escaping @Sendable (String) async throws -> RoomStatus) async -> [String: Result<RoomStatus, any Error>] {
    await withTaskGroup(of: (String, Result<RoomStatus, any Error>).self) { group in
        var waiting = ids.makeIterator()
        func addNext() {
            guard let id = waiting.next() else { return }
            group.addTask {
                do { return (id, .success(try await fetch(id))) } catch { return (id, .failure(error)) }
            }
        }
        for _ in 0..<limit { addNext() }
        var all = [String: Result<RoomStatus, any Error>]()
        for await (id, result) in group {
            all[id] = result
            addNext()
        }
        return all
    }
}
