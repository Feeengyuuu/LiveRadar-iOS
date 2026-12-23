import Foundation

/// Emotes that may still be on their way. The chat starts without them rather than wait for a slow site.
final class EmoteShelf: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String: URL], done = false
    init(_ held: [String: URL] = [:]) { self.held = held }
    var book: [String: URL] { lock.withLock { held } }
    private var ready: Bool { lock.withLock { done } }

    /// `load` also says whether it got everything it asked for; if not it is asked once more later.
    static func open(_ start: [String: URL] = [:], load: @escaping @Sendable () async -> (book: [String: URL], whole: Bool)) async -> EmoteShelf {
        let shelf = EmoteShelf(start)
        Task {
            for wait in [60, 300, 0] {
                let found = await load()
                shelf.lock.withLock { shelf.held.merge(found.book) { _, new in new }; shelf.done = true }
                if found.whole || wait == 0 { break }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
        for _ in 0..<25 where !shelf.ready { try? await Task.sleep(for: .milliseconds(100)) }
        return shelf
    }
}

/// 7TV, BetterTTV and FrankerFaceZ emotes for a channel, by name.
actor EmoteBook {
    /// Douyu's and Huya's own emotes, which their pages carry inside their code. Kept with the app.
    static let bundled: [String: [String: URL]] = {
        guard let file = Bundle.module.url(forResource: "Emotes", withExtension: "json"), let data = try? Data(contentsOf: file), let all = try? JSON(data: data) else { return [:] }
        return all.object.mapValues { $0.object.compactMapValues(\.url) }
    }()

    /// The general ones and those of the room.
    func douyuBook(_ room: String) async -> (book: [String: URL], whole: Bool) {
        var book = Self.bundled["douyu"] ?? [:]
        let answer = try? await HTTP.json("https://www.douyu.com/japi/interact/comm/dfans/emojis?rid=\(HTTP.escape(room))", headers: ["Referer": "https://www.douyu.com/\(room)"])
        for item in answer?["data"]["emoList"].list ?? [] { if let url = item["pic"].url { book["[\(item["text"].string)]"] = url } }
        for item in answer?["data"]["popularEmojis"]["list"].list ?? [] { if let url = item["webPic"].url { book["[\(item["name"].string)]"] = url } }
        return (book, answer != nil)
    }

    /// Douyin's own list of `[微笑]` and the like.
    private var douyin: [String: URL]?
    func douyinBook() async -> [String: URL] {
        if let douyin { return douyin }
        let answer = try? await HTTP.json("https://www.douyin.com/aweme/v1/web/emoji/list", query: [("device_platform", "webapp"), ("aid", "6383"), ("channel", "channel_pc_web")], headers: ["Referer": "https://www.douyin.com/"])
        let book = Self.readDouyin(answer ?? JSON(nil))
        if !book.isEmpty { douyin = book }
        return book
    }
    static func readDouyin(_ answer: JSON) -> [String: URL] {
        var book = [String: URL]()
        for item in answer["emoji_list"].list { if let url = item["emoji_url"]["url_list"][0].url { book[item["display_name"].string] = url } }
        return book
    }

    static let shared = EmoteBook()
    private var globals: (until: Date, book: [String: URL], whole: Bool)?
    private var channels = [String: (until: Date, book: [String: URL], whole: Bool)]()
    private var loading = [String: Task<(book: [String: URL], whole: Bool), Never>]()

    /// What a site says, and whether it said anything. "Not found" is an answer: that channel has no emotes there.
    private static func ask(_ url: String) async -> (answer: JSON, heard: Bool) {
        do { return (try await HTTP.json(url), true) } catch LiveError.notFound { return (JSON(nil), true) } catch { return (JSON(nil), false) }
    }

    /// Every source is optional: one that fails only leaves its emotes as text, and only for a while.
    func book(platform: Platform, userID: String) async -> (book: [String: URL], whole: Bool) {
        let key = platform.rawValue + userID
        if let saved = channels[key], saved.until > .now { return (saved.book, saved.whole) }
        if let running = loading[key] { return await running.value }
        let work = Task { await load(platform, userID) }
        loading[key] = work
        let found = await work.value
        loading[key] = nil
        channels[key] = (.now + (found.whole ? 1800 : 45), found.book, found.whole)
        return found
    }

    private func load(_ platform: Platform, _ userID: String) async -> (book: [String: URL], whole: Bool) {
        let twitch = platform == .twitch, none = (answer: JSON(nil), heard: true)
        async let shared = globalBook()
        async let first = Self.ask("https://7tv.io/v3/users/\(platform.rawValue)/\(userID)")
        async let second = twitch ? Self.ask("https://api.betterttv.net/3/cached/users/twitch/\(userID)") : none
        async let third = twitch ? Self.ask("https://api.frankerfacez.com/v1/room/id/\(userID)") : none
        let (general, seven, better, franker) = await (shared, first, second, third)
        var book = general.book
        Self.addBetter(better.answer["channelEmotes"].list + better.answer["sharedEmotes"].list, &book)
        Self.addFranker(franker.answer, &book)
        Self.addSeven(seven.answer["emote_set"]["emotes"].list, &book)
        return (book, general.whole && seven.heard && better.heard && franker.heard)
    }

    private func globalBook() async -> (book: [String: URL], whole: Bool) {
        if let globals, globals.until > .now { return (globals.book, globals.whole) }
        async let first = Self.ask("https://7tv.io/v3/emote-sets/global")
        async let second = Self.ask("https://api.betterttv.net/3/cached/emotes/global")
        async let third = Self.ask("https://api.frankerfacez.com/v1/set/global")
        let (seven, better, franker) = await (first, second, third)
        var book = [String: URL]()
        Self.addFranker(franker.answer, &book)
        Self.addBetter(better.answer.list, &book)
        Self.addSeven(seven.answer["emotes"].list, &book)
        let whole = seven.heard && better.heard && franker.heard
        globals = (whole ? .distantFuture : .now + 45, book, whole)
        return (book, whole)
    }

    static func addSeven(_ list: [JSON], _ book: inout [String: URL]) {
        for item in list {
            let id = item["id"].string
            guard !id.isEmpty, let url = URL(string: "https://cdn.7tv.app/emote/\(HTTP.escape(id))/2x.webp") else { continue }
            book[item["name"].string] = url
        }
    }
    static func addBetter(_ list: [JSON], _ book: inout [String: URL]) {
        for item in list {
            let id = item["id"].string
            guard !id.isEmpty, let url = URL(string: "https://cdn.betterttv.net/emote/\(HTTP.escape(id))/2x") else { continue }
            book[item["code"].string] = url
        }
    }
    static func addFranker(_ answer: JSON, _ book: inout [String: URL]) {
        for set in answer["sets"].object.values {
            for item in set["emoticons"].list {
                if let url = item["animated"]["2"].url ?? item["animated"]["1"].url ?? item["urls"]["2"].url ?? item["urls"]["1"].url { book[item["name"].string] = url }
            }
        }
    }
}
