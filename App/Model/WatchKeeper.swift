import Foundation
import Observation
import RadarKit

/// Writes down what is being watched, on this device only.
@Observable final class WatchKeeper {
    static let shared = WatchKeeper()
    private(set) var log = WatchLog()
    @ObservationIgnored private weak var session: WatchSession?
    @ObservationIgnored private var since: Date?
    @ObservationIgnored private var beat: Task<Void, Never>?
    @ObservationIgnored private var savedAt = Date.distantPast
    @ObservationIgnored private let file: URL
    private static let step = 20.0

    init() {
        var folder = URL.applicationSupportDirectory
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "scratch") || UserDefaults.standard.bool(forKey: "stats") { folder = .temporaryDirectory.appending(path: UUID().uuidString) }
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "watched.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(WatchLog.self, from: data) { log = saved }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "stats") { pretend() }
        #endif
    }

    /// Only a playing picture counts, not a paused, waiting or failed one.
    func follow(_ one: WatchSession, playing: Bool) {
        if playing {
            guard session !== one || since == nil else { return }
            settle()
            session = one
            since = .now
            beat?.cancel()
            beat = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(Self.step))
                    guard !Task.isCancelled else { return }
                    self?.settle()
                }
            }
        } else if session === one {
            settle()
            since = nil
            session = nil
            beat?.cancel()
            save()
        }
    }

    private func settle() {
        guard let session, let from = since else { return }
        let now = Date.now
        since = now
        guard Preferences.shared.options.recordsWatching else { return }
        // The app may have been asleep in between, and nobody watched then.
        let began = now.timeIntervalSince(from) > Self.step * 3 ? now.addingTimeInterval(-Self.step) : from
        log.add(session.key, name: session.name, avatar: session.avatar, kind: session.room?.category ?? "", from: began, to: now)
        if now.timeIntervalSince(savedAt) > 60 { save() }
    }

    private func save() {
        savedAt = .now
        do { try JSONEncoder().encode(log).write(to: file, options: .atomic) } catch { print("Could not save what was watched:", error) }
    }

    func clear() { log = WatchLog(); save() }

    #if DEBUG
    /// `-stats YES`: made-up weeks, to look at the page. Kept apart from the real record.
    private func pretend() {
        let rooms = Array(RoomStore.shared.streamers.prefix(14)), day = 86400.0, start = Calendar.current.startOfDay(for: .now)
        guard !rooms.isEmpty else { return }
        var seed: UInt64 = 7
        func roll(_ below: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % below }
        for back in 0..<45 where back % 9 != 4 {
            for _ in 0..<(1 + roll(3)) {
                let one = rooms[min(roll(rooms.count), roll(rooms.count))], from = start.addingTimeInterval(-Double(back) * day + Double(18 + roll(6)) * 3600 + Double(roll(50)) * 60)
                guard let key = one.key, from < .now else { continue }
                log.add(key, name: one.name, avatar: one.avatar ?? RoomStore.shared.status[one.id]?.avatar, kind: ["英雄联盟", "户外", "DOTA2", "聊天", "绝地求生", ""][roll(6)], from: from, to: min(.now, from.addingTimeInterval(Double(10 + roll(110)) * 60)))
            }
        }
    }
    #endif
}

extension Double {
    /// Seconds in words.
    var spent: String {
        let minutes = Int((self / 60).rounded())
        return self <= 0 ? "0 分钟" : minutes < 1 ? "不到 1 分钟" : minutes < 60 ? "\(minutes) 分钟" : minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(minutes % 60) 分"
    }
}
