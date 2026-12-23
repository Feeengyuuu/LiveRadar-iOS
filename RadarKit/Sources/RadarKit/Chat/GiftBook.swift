import Foundation

struct GiftInfo: Hashable, Sendable {
    let name: String
    let picture: URL?
    /// The price of one in yuan. 0 is free.
    let yuan: Double?
}

/// A value that arrives later. Readers take what there is by now.
final class Shelf<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Value, asked = false
    private let load: @Sendable () async -> Value?
    init(_ start: Value, load: @escaping @Sendable () async -> Value?) { held = start; self.load = load }
    var value: Value { lock.withLock { held } }

    /// Asks for it once, at the first call.
    func want() {
        guard lock.withLock({ () -> Bool in defer { asked = true }; return !asked }) else { return }
        Task {
            for wait in [30, 120, 0] {
                if let found = await load() { lock.withLock { held = found }; return }
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            }
        }
    }
}

/// Names, pictures and prices of gifts. Rooms only send a number.
actor GiftBook {
    static let shared = GiftBook()
    private var douyuAll: [Int: GiftInfo]?, huyaAll: [Int: GiftInfo]?

    // MARK: Douyu

    /// The gifts of one room, laid over all others the site ever had.
    func douyu(_ room: String) async -> [Int: GiftInfo]? {
        async let mine = try? HTTP.json("https://gift.douyucdn.cn/api/gift/v5/web/list", query: [("rid", room)])
        if douyuAll == nil, let text = try? await HTTP.text("https://webconf.douyucdn.cn/resource/common/prop_gift_list/prop_gift_config.json"),
           let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), let all = try? JSON(text: String(text[text.index(after: open)..<close])) {
            douyuAll = Self.readDouyu(props: all)
        }
        let room = Self.readDouyu(room: await mine ?? JSON(nil))
        guard douyuAll != nil || !room.isEmpty else { return nil }
        return (douyuAll ?? [:]).merging(room) { _, new in new }
    }

    static func readDouyu(room answer: JSON) -> [Int: GiftInfo] {
        var book = [Int: GiftInfo]()
        for item in answer["data"]["giftList"].list {
            guard let id = item["id"].int else { continue }
            let base = item["basicInfo"], path = base["giftPic"].list.last?["src"].string ?? ""
            book[id] = GiftInfo(name: item["name"].string, picture: path.isEmpty ? nil : JSON(item["picUrlPrefix"].string + path).url,
                                yuan: item["priceInfo"]["priceType"].string == "YUCHI" ? (item["priceInfo"]["price"].double ?? 0) / 100 : 0)
        }
        return book
    }

    static func readDouyu(props answer: JSON) -> [Int: GiftInfo] {
        var book = [Int: GiftInfo]()
        for (id, item) in answer["data"].object {
            guard let id = Int(id) else { continue }
            let name = item["name"].string
            // Glow sticks come with being a fan, whatever number stands beside them.
            book[id] = GiftInfo(name: name, picture: item["cimg"].url ?? item["bimg"].url, yuan: name.hasSuffix("荧光棒") ? 0 : (item["pc"].double ?? 0) / 100)
        }
        return book
    }

    // MARK: Huya

    func huya() async -> [Int: GiftInfo]? {
        if let huyaAll { return huyaAll }
        let user = Tars.record([0: .int(0), 1: .text(""), 2: .text(""), 3: .text("webh5&0.0.1&websocket"), 4: .text(""), 5: .int(0)])
        let ask = Tars.record([1: user, 2: .text(""), 3: .int(64), 4: .text(""), 5: .int(0), 6: .int(0), 7: .int(0), 8: .int(0), 9: .int(0)])
        let inside = Tars.write([(0, .map([(.text("tReq"), .bytes(Tars.write([(0, ask)])))]))])
        let packet = Tars.write([(1, .int(3)), (2, .int(0)), (3, .int(0)), (4, .int(1)), (5, .text("PropsUIServer")), (6, .text("getPropsList")),
                                 (7, .bytes(inside)), (8, .int(0)), (9, .map([])), (10, .map([]))])
        var whole = [UInt8]()
        whole.be(UInt64(packet.count + 4), 4)
        guard let request = try? HTTP.request("https://wup.huya.com", headers: ["Content-Type": "application/x-wup"], body: Data(whole + packet)),
              let (data, _) = try? await HTTP.send(request) else { return nil }
        let book = (try? Self.readHuya([UInt8](data))) ?? [:]
        guard !book.isEmpty else { return nil }
        huyaAll = book
        return book
    }

    static func readHuya(_ raw: [UInt8]) throws -> [Int: GiftInfo] {
        let bytes = raw.starts(with: [0x1F, 0x8B]) ? try Unpack.gzip(raw) : raw
        let answer = try Tars.read(Array(bytes.dropFirst(4)))
        guard case .map(let parts) = try Tars.read(answer[7].bytes)[0], let body = parts.first(where: { $0.0.text == "tRsp" })?.1.bytes,
              case .list(let items) = try Tars.read(body)[0][1] else { return [:] }
        var book = [Int: GiftInfo]()
        for item in items {
            var picture: URL?
            if case .list(let looks) = item[16], let first = looks.first { picture = JSON(first[23].text).url }
            // Those marked as free are earned by watching.
            book[item[1].int] = GiftInfo(name: item[2].text, picture: picture, yuan: item[7].int == 1 ? 0 : Double(item[3].int) / 100)
        }
        return book
    }
}

/// Twitch's badge pictures by `set/version`, the channel's own over the general ones.
enum BadgeBook {
    static func twitch(_ login: String) async -> [String: ChatBadge]? {
        let fields = "{setID version title imageURL(size:DOUBLE)}"
        guard let answer = try? await Twitch.shared.ask("{badges\(fields) user(login:\"\(login)\"){broadcastBadges\(fields)}}") else { return nil }
        let book = readTwitch(answer)
        return book.isEmpty ? nil : book
    }
    static func readTwitch(_ answer: JSON) -> [String: ChatBadge] {
        var book = [String: ChatBadge]()
        for item in answer["badges"].list + answer["user"]["broadcastBadges"].list {
            if let url = item["imageURL"].url { book["\(item["setID"].string)/\(item["version"].string)"] = ChatBadge(.picture, item["title"].string, picture: url) }
        }
        return book
    }
}
