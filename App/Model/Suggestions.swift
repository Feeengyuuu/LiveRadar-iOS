import Foundation
import Observation
import RadarKit

/// People nobody here follows yet, found through what the followed ones have in common.
@Observable final class Suggestions {
    static let shared = Suggestions()
    struct Group: Identifiable, Sendable {
        let interest: Interest
        var rooms: [RoomStatus]
        /// The first of those on the page.
        var start = 0
        var id: String { interest.id }
        /// Even rows with two cards in a row as well as with three.
        static let page = 6
        var shown: [RoomStatus] { Array(rooms.dropFirst(start).prefix(Self.page)) }
    }
    private(set) var groups: [Group] = []
    private(set) var loading = false
    /// Why nothing could be found.
    private(set) var problem: String?
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var hidden = Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [])
    private static let hiddenKey = "notInterested", most = 10

    func refreshIfOlder(than seconds: Double) async {
        if let loadedAt, -loadedAt.timeIntervalSinceNow < seconds { return }
        await refresh()
    }

    func refresh() async {
        if let task { return await task.value }
        let next = Task { await load() }
        task = next
        await next.value
        task = nil
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let store = RoomStore.shared
        // The areas come with the answers about the followed ones.
        await store.refreshIfOlder(than: 120)
        let nobody = store.streamers.isEmpty
        let interests = nobody ? Taste.starters : Array(Taste.interests(store.streamers, store.status).prefix(Self.most)), languages = nobody ? ["zh"] : Taste.languages(store.streamers, store.status)
        let places = Set(interests.flatMap { $0.places.map { Spot(platform: $0.platform, area: $0.area) } })
        var found = [Platform: [RoomStatus]](), trouble: String?
        await withTaskGroup(of: Result<(Platform, [RoomStatus]), any Error>.self) { group in
            for place in places {
                group.addTask {
                    do { return .success((place.platform, try await Platforms.service(place.platform).browse(place.area, languages: languages))) } catch { return .failure(error) }
                }
            }
            for await answer in group {
                switch answer {
                case .success(let (platform, rooms)): found[platform, default: []] += rooms
                case .failure(let error): trouble = error.localizedDescription
                }
            }
        }
        let fresh = interests.map { Group(interest: $0, rooms: Taste.pick($0, found, followed: store.streamers, hidden: hidden)) }.filter { !$0.rooms.isEmpty }
        // What is already on the page is better than nothing.
        if !fresh.isEmpty { groups = fresh; loadedAt = .now }
        problem = groups.isEmpty ? trouble ?? store.failed.values.first ?? "关注几位斗鱼、哔哩哔哩、Twitch 或 Kick 的主播后，这里会按他们播的内容推荐。" : nil
    }

    private struct Spot: Hashable, Sendable { let platform: Platform, area: Area }

    /// Goes on to the next ones, and from the last back to the first. The page is always full.
    func turn(_ id: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let last = max(0, groups[index].rooms.count - Group.page), start = groups[index].start
        groups[index].start = start < last ? min(start + Group.page, last) : 0
    }

    func hide(_ streamer: Streamer) {
        hidden.insert(streamer.id)
        UserDefaults.standard.set(Array(hidden), forKey: Self.hiddenKey)
        for index in groups.indices {
            groups[index].rooms.removeAll { Streamer($0.key, name: "").id == streamer.id }
            groups[index].start = min(groups[index].start, max(0, groups[index].rooms.count - Group.page))
        }
        groups.removeAll(where: \.rooms.isEmpty)
    }
}
