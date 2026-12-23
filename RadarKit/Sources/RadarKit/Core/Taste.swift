import Foundation

/// Something the followed streamers have in common: a game or a subject, on one platform or several.
public struct Interest: Sendable, Hashable, Identifiable {
    public struct Place: Sendable, Hashable {
        public let platform: Platform, area: Area
        /// How much of the interest comes from here.
        public let weight: Int
    }
    public let name: String
    public let places: [Place]
    /// Who it was learned from, the favourites first.
    public let from: [Streamer]
    public var weight: Int { places.reduce(0) { $0 + $1.weight } }
    public var id: String { Taste.plain(name) }
}

/// Learns from who is followed what else may be worth watching. It all happens on the phone: a platform only sees that one of its areas is looked at.
public enum Taste {
    /// A favourite says more than someone who is merely followed.
    static let favourite = 3

    /// The same subject is written in different ways, as in "Dota 2" and "DOTA2".
    static func plain(_ name: String) -> String { String(name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains)) }

    /// What to show somebody who follows nobody yet: games that are played everywhere.
    public static let starters: [Interest] = [2, 7, 3, 48, 67].compactMap { number in
        guard let name = Matches.games.first(where: { $0.id == number })?.names[0], let all = CoStreams.places[number] else { return nil }
        let title = name == "csgo" ? "CS2" : name
        return Interest(name: title, places: all.compactMap { place in Area(id: place.1, name: title).map { Interest.Place(platform: place.0, area: $0, weight: 1) } }, from: [])
    }

    /// The strongest interests first.
    public static func interests(_ streamers: [Streamer], _ status: [String: RoomStatus]) -> [Interest] {
        var groups = [String: [(Streamer, Platform, Area)]]()
        for one in streamers {
            guard let platform = one.key?.platform, let area = status[one.id]?.area else { continue }
            groups[plain(area.name), default: []].append((one, platform, area))
        }
        return groups.values.map { group in
            var places = [Platform: [String: (Area, Int)]]()
            for (one, platform, area) in group { places[platform, default: [:]][area.id, default: (area, 0)].1 += one.favourite ? favourite : 1 }
            let all = places.flatMap { platform, areas in areas.values.map { Interest.Place(platform: platform, area: $0.0, weight: $0.1) } }
                .sorted { ($1.weight, $0.platform.rawValue, $0.area.id) < ($0.weight, $1.platform.rawValue, $1.area.id) }
            return Interest(name: all[0].area.name, places: all, from: group.map(\.0).filter(\.favourite) + group.map(\.0).filter { !$0.favourite })
        }
        .sorted { ($1.weight, $0.name) < ($0.weight, $1.name) }
    }

    /// The languages that are listened to on platforms with many, most frequent first.
    public static func languages(_ streamers: [Streamer], _ status: [String: RoomStatus]) -> [String] {
        let spoken = streamers.compactMap { status[$0.id]?.language?.lowercased() }.filter { $0.count == 2 }
        return Dictionary(grouping: spoken, by: \.self).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
    }

    /// Who to show for an interest. Viewer numbers mean something different on every platform, so only the place in each list counts,
    /// and a platform where more of the interest comes from gets more of the page.
    public static func pick(_ interest: Interest, _ found: [Platform: [RoomStatus]], followed: [Streamer], hidden: Set<String>) -> [RoomStatus] {
        let ids = Set(followed.map(\.id)), names = Set(followed.map { plain($0.name) })
        var ranked = [(Double, RoomStatus)](), seen = Set<String>()
        for (index, place) in interest.places.enumerated() {
            let fresh = (found[place.platform] ?? []).filter { room in
                let id = Streamer(room.key, name: "").id
                // Someone followed here who also streams there is no discovery.
                return room.area?.id == place.area.id && room.state == .live && !room.key.id.isEmpty && !ids.contains(id) && !hidden.contains(id) && !names.contains(plain(room.name)) && seen.insert(id).inserted
            }
            for (rank, room) in fresh.enumerated() { ranked.append((Double(rank + 1) / Double(place.weight) + Double(index) / 1000, room)) }
        }
        return ranked.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
