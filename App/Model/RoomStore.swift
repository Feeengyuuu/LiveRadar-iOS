import Foundation
import Observation
import RadarKit

/// The followed streamers and what each platform last said about them.
@Observable final class RoomStore {
    static let shared: RoomStore = {
        #if DEBUG
        // Interface tests start from the built-in list and leave the real one alone.
        if UserDefaults.standard.bool(forKey: "scratch") { return RoomStore(folder: .temporaryDirectory.appending(path: UUID().uuidString)) }
        #endif
        return RoomStore()
    }()

    /// `-fresh YES` starts as on a new phone, with the copy that is given to others.
    static var fresh: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "fresh")
        #else
        false
        #endif
    }

    private(set) var streamers: [Streamer] = []
    private(set) var status: [String: RoomStatus] = [:]
    private(set) var failed: [String: String] = [:]
    /// Rooms their platform no longer knows. Shown in the list, not as trouble.
    private(set) var missing: Set<String> = []
    private(set) var refreshing = false
    /// Asked about before it is removed.
    var leaving: Streamer?
    private(set) var refreshedAt: Date?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private let folder: URL

    init(folder: URL = .applicationSupportDirectory) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file("streamers.json")), let saved = try? JSONDecoder().decode([Streamer].self, from: data) {
            streamers = saved
        } else if !Self.fresh, let url = Bundle.main.url(forResource: "Streamers", withExtension: "json"), let data = try? Data(contentsOf: url) {
            streamers = (try? StreamerList.read(data)) ?? []
        }
        #if DEBUG
        // `-list "platform|id,platform|id*|name"` follows just these, the ones with a star as favourites. For pictures that are shown to others.
        if let text = UserDefaults.standard.string(forKey: "list") {
            streamers = text.split(separator: ",").compactMap { one in
                let part = one.split(separator: "|").map(String.init)
                guard part.count > 1, let platform = Platform(rawValue: part[0]) else { return nil }
                let id = part[1].replacingOccurrences(of: "*", with: "")
                var streamer = Streamer(RoomKey(platform, id), name: part.count > 2 ? part[2] : id)
                streamer.favourite = id != part[1]
                return streamer
            }
        }
        #endif
        // The last known answers make the first screen useful before the network replies.
        if let data = try? Data(contentsOf: file("status.json")), let saved = try? JSONDecoder().decode([String: RoomStatus].self, from: data) { status = saved }
    }

    private func file(_ name: String) -> URL { folder.appending(path: name) }

    private func save() {
        do { try JSONEncoder().encode(streamers).write(to: file("streamers.json"), options: .atomic) } catch { print("Could not save the list:", error) }
    }

    // MARK: list

    func contains(_ key: RoomKey) -> Bool { streamers.contains { $0.key == key } }

    /// `room` is what is already known about them.
    func add(_ streamer: Streamer, _ room: RoomStatus? = nil) {
        guard !streamers.contains(where: { $0.id == streamer.id }) else { return }
        streamers.insert(streamer, at: 0)
        if let room { status[streamer.id] = room }
        save()
    }

    func remove(_ streamer: Streamer) {
        streamers.removeAll { $0.id == streamer.id }
        status[streamer.id] = nil
        failed[streamer.id] = nil
        save()
    }

    func toggleStar(_ streamer: Streamer) {
        guard let index = streamers.firstIndex(where: { $0.id == streamer.id }) else { return }
        streamers[index].favourite.toggle()
        save()
    }

    /// Adds what is missing and keeps everything already here.
    @discardableResult func merge(_ list: [Streamer]) -> Int {
        let known = Set(streamers.map(\.id)), fresh = list.filter { !known.contains($0.id) }
        streamers += fresh
        if !fresh.isEmpty { save() }
        return fresh.count
    }

    // MARK: status

    var live: [Streamer] { sorted(.live) }
    var replays: [Streamer] { sorted(.replay) }
    /// While the first answers are on their way, rooms nobody has asked about yet are not called offline.
    var offline: [Streamer] { streamers.filter { state($0) == .offline && !(refreshing && unknown($0)) }.sorted { rank($0) > rank($1) } }
    /// Everyone who is not live, those with a recording included.
    var away: [Streamer] { (replays + offline).sorted { rank($0) > rank($1) } }
    private func unknown(_ streamer: Streamer) -> Bool { status[streamer.id] == nil && failed[streamer.id] == nil && !missing.contains(streamer.id) }

    func state(_ streamer: Streamer) -> LiveState { status[streamer.id]?.state ?? .offline }

    private func rank(_ streamer: Streamer) -> Int { streamer.favourite ? 1 : 0 }

    private func sorted(_ wanted: LiveState) -> [Streamer] {
        streamers.filter { state($0) == wanted }.sorted {
            rank($0) != rank($1) ? rank($0) > rank($1) : (status[$0.id]?.heat ?? 0) > (status[$1.id]?.heat ?? 0)
        }
    }

    func refresh() async {
        if let refreshTask { return await refreshTask.value }
        let task = Task { await load() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    func refreshIfOlder(than seconds: Double) async {
        if let refreshedAt, -refreshedAt.timeIntervalSinceNow < seconds { return }
        await refresh()
    }

    private func load() async {
        refreshing = true
        var answered = false
        defer { refreshing = false }
        let groups = Dictionary(grouping: streamers.compactMap(\.key), by: \.platform)
        // Every change can reorder the cards, so answers are shown together: once all are in, or the early ones
        // after a short wait and the rest at the end. Otherwise cards would keep moving away from the finger.
        await withTaskGroup(of: (Platform, [String: Result<RoomStatus, any Error>])?.self) { group in
            var waiting = [(Platform, [String: Result<RoomStatus, any Error>])](), left = groups.count
            group.addTask { try? await Task.sleep(for: .seconds(1)); return nil }
            for (platform, keys) in groups {
                let ids = keys.map(\.id)
                group.addTask { (platform, await Platforms.service(platform).statuses(ids)) }
            }
            for await answer in group {
                if let answer { waiting.append(answer); left -= 1 }
                guard answer == nil || left == 0 else { continue }
                for (platform, answers) in waiting {
                    take(platform, answers)
                    if answers.values.contains(where: { if case .success = $0 { true } else { false } }) { answered = true }
                }
                waiting = []
                if left == 0 { group.cancelAll() }
            }
        }
        // With no answer at all, as before the phone allows network use, the next look asks again at once.
        if answered { refreshedAt = .now }
        keep()
        checkReruns()
    }

    private func keep() { if let data = try? JSONEncoder().encode(status) { try? data.write(to: file("status.json"), options: .atomic) } }

    // MARK: recordings

    /// Rooms on Bilibili that say they show recordings. Not all of them have one.
    @ObservationIgnored private var claims: Set<String> = []
    @ObservationIgnored private var verdicts: [String: (shows: Bool, until: Date)] = [:]
    @ObservationIgnored private var checking = false

    /// Who is live is shown first; only then, and with nobody waiting for it, is it asked which rooms really have a recording.
    private func checkReruns() {
        let due = streamers.filter { claims.contains($0.id) && (verdicts[$0.id]?.until ?? .distantPast) < .now }.compactMap(\.key)
        guard !checking, !due.isEmpty else { return }
        checking = true
        Task(priority: .utility) {
            let found = await Bilibili.shared.reruns(due.map(\.id))
            checking = false
            var next = status
            for key in due {
                guard let shows = found[key.id] else { continue }
                let id = Streamer(key, name: "").id
                verdicts[id] = (shows, .now + (shows ? 600 : 180))
                if claims.contains(id) { next[id]?.state = shows ? .replay : .offline }
            }
            // All at once, so that the cards move once.
            if next != status { status = next; keep() }
        }
    }

    /// A room moves to the recordings when it is known to have one. Until then it stays where it was.
    private func placed(_ room: RoomStatus, _ id: String) -> RoomStatus {
        guard room.key.platform == .bilibili else { return room }
        guard room.state == .replay else { claims.remove(id); verdicts[id] = nil; return room }
        claims.insert(id)
        var room = room
        if !(verdicts[id]?.shows ?? (status[id]?.state == .replay)) { room.state = .offline }
        return room
    }

    private func take(_ platform: Platform, _ answers: [String: Result<RoomStatus, any Error>]) {
        var changed = false
        for (id, answer) in answers {
            let key = Streamer(RoomKey(platform, id), name: "").id
            switch answer {
            case .success(let room):
                status[key] = placed(room, key)
                failed[key] = nil
                missing.remove(key)
                guard let index = streamers.firstIndex(where: { $0.id == key }) else { continue }
                if !room.name.isEmpty, streamers[index].name != room.name { streamers[index].name = room.name; changed = true }
                if let avatar = room.avatar, streamers[index].avatar != avatar { streamers[index].avatar = avatar; changed = true }
            // A failed request keeps the last answer and says so.
            case .failure(LiveError.notFound):
                failed[key] = nil
                missing.insert(key)
            case .failure(let error): failed[key] = error.localizedDescription
            }
        }
        if changed { save() }
    }
}
