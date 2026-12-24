import Foundation

struct GiftInfo: Hashable, Sendable {
    let name: String
    let picture: URL?
    /// The price of one in yuan. 0 is free.
    let yuan: Double?
    var motion: URL? = nil
}

/// A value that arrives later. Readers take what there is by now.
final class Shelf<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Value, asked = false, came = false
    private let fill: @Sendable (_ put: @escaping @Sendable (Value) -> Void) async -> Bool
    private init(_ start: Value, fill: @escaping @Sendable (@escaping @Sendable (Value) -> Void) async -> Bool) { held = start; self.fill = fill }
    convenience init(_ start: Value, load: @escaping @Sendable () async -> Value?) {
        self.init(start, fill: { put in
            guard let found = await load() else { return false }
            put(found)
            return true
        })
    }
    /// For what comes in parts: `fill` hands over what there is each time, and says whether that was all.
    static func parts(_ start: Value, fill: @escaping @Sendable (@escaping @Sendable (Value) -> Void) async -> Bool) -> Shelf { Shelf(start, fill: fill) }
    var value: Value { lock.withLock { held } }
    /// Whether anything has arrived yet.
    var filled: Bool { lock.withLock { came } }

    /// Asks for it once, at the first call.
    func want() {
        guard lock.withLock({ () -> Bool in defer { asked = true }; return !asked }) else { return }
        Task {
            for wait in [2, 5, 15, 60, 300, 0] {
                if await fill({ found in self.lock.withLock { self.held = found; self.came = true } }) { return }
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            }
        }
    }
}

/// Keeps the gifts that are given before anyone knows what they look like, until the list is there.
final class EarlyGifts: @unchecked Sendable {
    private let shelf: Shelf<[Int: GiftInfo]>, lock = NSLock(), began = Stamp()
    private var held = [ChatMessage]()
    init(_ shelf: Shelf<[Int: GiftInfo]>) { self.shelf = shelf }

    func pass(_ decoded: Decoded) -> Decoded { pass(decoded, patient: began.age < 12) }

    func pass(_ decoded: Decoded, patient: Bool) -> Decoded {
        lock.withLock {
            var out = decoded
            if !shelf.filled, patient {
                out.events.removeAll { event in
                    guard case .message(let message) = event, message.tribute?.kind == .gift, message.tribute?.picture == nil else { return false }
                    held.append(message)
                    return true
                }
            } else if !held.isEmpty {
                let book = shelf.value
                out.events = held.map { .message(GiftBook.dress($0, book)) } + out.events
                held = []
            }
            return out
        }
    }
}

/// Names, pictures and prices of gifts. Rooms only send a number.
actor GiftBook {
    static let shared = GiftBook()
    private var douyuAll: [Int: GiftInfo]?, douyuSeen = [Int: GiftInfo](), huyaAll: [Int: GiftInfo]?

    /// Gives a gift what the list knows about it.
    static func dress(_ message: ChatMessage, _ book: [Int: GiftInfo]) -> ChatMessage {
        guard var tribute = message.tribute, let info = tribute.code.flatMap({ book[$0] }) else { return message }
        tribute.picture = info.picture ?? tribute.picture
        tribute.motion = info.motion
        tribute.yuan = tribute.yuan ?? info.yuan.map { $0 * Double(tribute.count) }
        var out = message
        out.tribute = tribute
        return out
    }

    // MARK: Douyu

    /// The gifts of one room, laid over all others. The long list of the site leaves out what rooms offer today, the rocket included, so both are needed.
    /// The room's own is short and comes first.
    func douyu(_ room: String, _ put: @Sendable ([Int: GiftInfo]) -> Void) async -> Bool {
        async let long = douyuLong()
        let mine = Self.readDouyu(room: (try? await HTTP.json("https://gift.douyucdn.cn/api/gift/v5/web/list", query: [("rid", room)])) ?? JSON(nil))
        douyuSeen.merge(mine) { _, new in new }
        if !douyuSeen.isEmpty { put(douyuSeen.merging(mine) { _, new in new }) }
        let all = await long
        if let all { put(all.merging(douyuSeen) { _, new in new }.merging(mine) { _, new in new }) }
        return !mine.isEmpty && all != nil
    }

    private func douyuLong() async -> [Int: GiftInfo]? {
        if let douyuAll { return douyuAll }
        guard let text = try? await HTTP.text("https://webconf.douyucdn.cn/resource/common/prop_gift_list/prop_gift_config.json"),
              let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), let all = try? JSON(text: String(text[text.index(after: open)..<close])) else { return nil }
        let book = Self.readDouyu(props: all)
        guard !book.isEmpty else { return nil }
        douyuAll = book
        return book
    }

    static func readDouyu(room answer: JSON) -> [Int: GiftInfo] {
        var book = [Int: GiftInfo]()
        for item in answer["data"]["giftList"].list {
            guard let id = item["id"].int else { continue }
            let base = item["basicInfo"], path = base["giftPic"].list.last?["src"].string ?? ""
            let moving = base["focusPic"][0]["src"].string, front = item["picUrlPrefix"].string
            book[id] = GiftInfo(name: item["name"].string, picture: path.isEmpty ? nil : JSON(front + path).url,
                                yuan: item["priceInfo"]["priceType"].string == "YUCHI" ? (item["priceInfo"]["price"].double ?? 0) / 100 : 0,
                                motion: moving.isEmpty ? nil : JSON(front + moving).url)
        }
        return book
    }

    static func readDouyu(props answer: JSON) -> [Int: GiftInfo] {
        var book = [Int: GiftInfo]()
        for (id, item) in answer["data"].object {
            guard let id = Int(id) else { continue }
            let name = item["name"].string
            // Glow sticks come with being a fan, whatever number stands beside them.
            book[id] = GiftInfo(name: name, picture: item["cimg"].url ?? item["bimg"].url, yuan: name.hasSuffix("荧光棒") ? 0 : (item["pc"].double ?? 0) / 100, motion: item["himg"].url)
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
