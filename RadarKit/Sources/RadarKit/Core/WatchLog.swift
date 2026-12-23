import Foundation

/// How long which rooms were watched, hour by hour.
public struct WatchLog: Codable, Sendable, Equatable {
    public struct Room: Codable, Sendable, Equatable { public var name: String, avatar: URL? }
    struct Piece: Codable, Sendable, Equatable { let hour: Int, room, kind: String; var seconds: Double }
    /// By the room's "platform|number".
    public private(set) var rooms: [String: Room] = [:]
    /// In the order they were watched.
    private(set) var pieces: [Piece] = []
    public init() {}
    public var isEmpty: Bool { pieces.isEmpty }

    public mutating func add(_ key: RoomKey, name: String, avatar: URL?, kind: String, from: Date, to: Date) {
        guard to > from else { return }
        let id = "\(key.platform.rawValue)|\(key.id)"
        rooms[id] = Room(name: name.isEmpty ? rooms[id]?.name ?? key.id : name, avatar: avatar ?? rooms[id]?.avatar)
        var at = from.timeIntervalSince1970
        let end = to.timeIntervalSince1970
        while at < end {
            let hour = Int(at / 3600), next = min(end, Double(hour + 1) * 3600)
            if let index = pieces.lastIndex(where: { $0.hour <= hour }), let same = pieces[...index].lastIndex(where: { $0.hour == hour && $0.room == id && $0.kind == kind }) { pieces[same].seconds += next - at } else {
                pieces.append(Piece(hour: hour, room: id, kind: kind, seconds: next - at))
            }
            at = next
        }
    }

    public struct Share<Key: Hashable & Sendable>: Identifiable, Sendable { public let id: Key, seconds: Double }
    public struct Day: Identifiable, Sendable, Equatable {
        public let id: Date, seconds: Double
        public init(id: Date, seconds: Double) { self.id = id; self.seconds = seconds }
    }

    public struct Summary: Sendable {
        public var total = 0.0
        /// Every day of the stretch, also those without anything.
        public var days: [Day] = []
        public var platforms: [Share<Platform>] = [], rooms: [Share<String>] = [], kinds: [Share<String>] = []
        /// Seven rows from Monday on, 24 hours each.
        public var week = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        public var active: Int { days.count { $0.seconds >= 30 } }
        public var average: Double { days.isEmpty ? 0 : total / Double(days.count) }
        public var longest: Day? { days.max { $0.seconds < $1.seconds } }
        /// The weekday and the hour watched most.
        public var peak: (day: Int, hour: Int)? {
            guard total > 0 else { return nil }
            let best = (0..<168).max { week[$0 / 24][$0 % 24] < week[$1 / 24][$1 % 24] }!
            return (best / 24, best % 24)
        }
    }

    /// The last `days` days with today, or everything. Days before the first record are left out, so they do not pull the average down.
    public func summary(days: Int?, now: Date = .now, calendar: Calendar = .current) -> Summary {
        var out = Summary()
        guard let first = pieces.map(\.hour).min() else { return out }
        let today = calendar.startOfDay(for: now), beginning = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(first) * 3600))
        let from = max(beginning, days.flatMap { calendar.date(byAdding: .day, value: 1 - $0, to: today) } ?? beginning)
        var perDay = [Date: Double](), platforms = [Platform: Double](), rooms = [String: Double](), kinds = [String: Double]()
        for piece in pieces {
            let time = Date(timeIntervalSince1970: Double(piece.hour) * 3600)
            guard time >= from, time <= now else { continue }
            out.total += piece.seconds
            perDay[calendar.startOfDay(for: time), default: 0] += piece.seconds
            if let platform = Platform(rawValue: String(piece.room.prefix { $0 != "|" })) { platforms[platform, default: 0] += piece.seconds }
            rooms[piece.room, default: 0] += piece.seconds
            kinds[piece.kind.isEmpty ? "其他" : piece.kind, default: 0] += piece.seconds
            // Sunday is 1 in the calendar.
            out.week[(calendar.component(.weekday, from: time) + 5) % 7][calendar.component(.hour, from: time)] += piece.seconds
        }
        var day = from
        while day <= today, let next = calendar.date(byAdding: .day, value: 1, to: day) { out.days.append(Day(id: day, seconds: perDay[day] ?? 0)); day = next }
        out.platforms = platforms.map { Share(id: $0.key, seconds: $0.value) }.sorted { ($0.seconds, $1.id.rawValue) > ($1.seconds, $0.id.rawValue) }
        out.rooms = rooms.map { Share(id: $0.key, seconds: $0.value) }.sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
        out.kinds = kinds.map { Share(id: $0.key, seconds: $0.value) }.sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
        return out
    }
}
