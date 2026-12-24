import Foundation

/// What stands before a name in the chat.
public struct ChatBadge: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// A fan's medal: a short name and a level.
        case fan
        /// The platform's own drawing, complete in itself.
        case picture
        case owner, moderator, vip, noble, subscriber, founder, gifter, verified, staff
    }
    public let kind: Kind
    public let name: String
    public let level: Int?
    /// For a medal the small sign at its left end, otherwise the whole badge.
    public let picture: URL?
    /// 0xRRGGBB where the platform sends its own colours: from left, to right, and the edge.
    public let from: UInt32?, to: UInt32?, edge: UInt32?

    public init(_ kind: Kind, _ name: String, level: Int? = nil, picture: URL? = nil, from: UInt32? = nil, to: UInt32? = nil, edge: UInt32? = nil) {
        (self.kind, self.name, self.level, self.picture, self.from, self.to, self.edge) = (kind, name, level, picture, from, to, edge)
    }

    /// The badge in words.
    public var label: String { level.map { "\(name) \($0)" } ?? name }
}

/// What someone gave: paid words, a gift, a membership or a crowd of viewers.
public struct Tribute: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case words, gift, member, raid }
    public var kind: Kind
    /// What the platform calls it: 醒目留言, 火箭, 舰长.
    public var name: String
    /// As people of that platform say it: `¥30`, `500 Bits`.
    public var price = ""
    /// Its worth in yuan, 0 when it was free and nil when nobody says.
    public var yuan: Double?
    public var count = 1
    /// The platform's own step, where it has steps: 1 to 3 for a guard, 1000 to 3000 for a subscription.
    public var tier = 0
    public var picture: URL?
    /// The same picture moving, where the platform has one.
    public var motion: URL?
    public var avatar: URL?
    /// How long the platform keeps it up.
    public var seconds = 0
    /// 0xRRGGBB as the platform sends them: behind the name, and behind the words.
    public var head: UInt32?, body: UInt32?
    /// The same gift given again and again in one go shares this.
    public var combo: String?
    /// Each message of a run says how many there are by now. Otherwise each adds its own.
    public var running = false
    /// The platform's own number for a gift.
    var code: Int?

    public init(_ kind: Kind, name: String) { (self.kind, self.name) = (kind, name) }

    /// Both together, `next` being the later one of the same run.
    public func joined(by next: Tribute) -> Tribute {
        var all = next
        all.count = next.running ? max(count, next.count) : count + next.count
        if let each = next.yuan.map({ $0 / Double(max(1, next.count)) }) { all.yuan = each * Double(all.count) }
        return all
    }

    static func yuan(_ value: Double) -> String { "¥" + (value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)) }
}
