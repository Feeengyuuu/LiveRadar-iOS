import Foundation
import Observation
import RadarKit

/// The matches of the days around today.
@Observable final class MatchStore {
    static let shared = MatchStore()
    private(set) var all: [Match] = []
    private(set) var loading = false
    private(set) var problem: String?
    /// Sports are only asked for once somebody wants to see them.
    private(set) var sports: [Match] = []
    private(set) var loadingSports = false
    private(set) var sportsProblem: String?
    @ObservationIgnored private var sportsAt = Date.distantPast
    /// What each source said last. One that does not answer keeps its matches.
    @ObservationIgnored private var bilibili: [Match] = []
    @ObservationIgnored private var douyu: [Match] = []
    /// Matches of the game that was searched for, which the matches themselves do not name.
    private(set) var ofGame: (words: String, found: [Match])?
    @ObservationIgnored private var at = Date.distantPast
    private static let back = 7.0, ahead = 30.0

    /// Running ones, then what comes next.
    var next: [Match] { all.filter { $0.state == .live } + all.filter { $0.state == .soon && $0.start.timeIntervalSinceNow > -3 * 3600 } }

    func refreshIfOlder(than seconds: Double) async { if -at.timeIntervalSinceNow > seconds { await refresh() } }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            async let first = Result.of { try await Self.list(0) }
            async let second = Result.of { try await DouyuMatches.list(from: .now.addingTimeInterval(-Self.back * 86400)) }
            let (one, two) = await (first, second)
            if case .failure(let error) = one, case .failure = two { throw error }
            if case .success(let some) = one { bilibili = some }
            if case .success(let some) = two { douyu = some }
            all = Matches.merge(bilibili, douyu)
            #if DEBUG
            // `-match "event|game number|team|team|room"` pretends that a match is on.
            if let words = UserDefaults.standard.string(forKey: "match")?.components(separatedBy: "|"), words.count == 5, let game = Int(words[1]) {
                games[words[0]] = game
                all.insert(Match(id: "test", event: words[0], stage: "决赛", start: .now, state: .live, home: .init(name: words[2], logo: nil, score: 1), away: .init(name: words[3], logo: nil, score: 0), title: "", rooms: [RoomKey(.bilibili, words[4])]), at: 0)
            }
            #endif
            at = .now
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    func refreshSports(ifOlderThan seconds: Double = 0) async {
        guard !loadingSports, -sportsAt.timeIntervalSinceNow > seconds else { return }
        loadingSports = true
        defer { loadingSports = false }
        do {
            sports = try await Sports.list(from: .now.addingTimeInterval(-3 * 86400), to: .now.addingTimeInterval(14 * 86400))
            sportsAt = .now
            sportsProblem = nil
        } catch { if !Task.isCancelled { sportsProblem = error.localizedDescription } }
    }

    func search(_ words: String) async {
        guard let game = Matches.game(words) else { ofGame = nil; return }
        guard ofGame?.words != words, let found = try? await Self.list(game), !Task.isCancelled else { return }
        ofGame = (words, found)
    }

    func found(_ words: String) -> [Match] {
        let words = words.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return all }
        let answer = ofGame?.words == words ? ofGame!.found : [], named = Set(answer.map(\.id)), known = Set(all.map(\.id)), game = Matches.game(words)
        // Those in `all` may know a second room.
        return (all.filter { named.contains($0.id) || $0.fits(words) || (game != nil && $0.game == game) } + answer.filter { !known.contains($0.id) }).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private static func list(_ game: Int) async throws -> [Match] { try await Matches.list(from: .now.addingTimeInterval(-back * 86400), to: .now.addingTimeInterval(ahead * 86400), game: game) }

    // MARK: where to watch

    /// Who else shows a running match, by the match. Missing until it was looked up.
    private(set) var others: [Match.ID: [CoStream]] = [:]
    /// What the match's own rooms say.
    private(set) var own: [RoomKey: RoomStatus] = [:]
    @ObservationIgnored private var games: [String: Int] = [:]
    @ObservationIgnored private var lists: [Int: (at: Date, rooms: [RoomStatus])] = [:]
    @ObservationIgnored private var asking: [Int: Task<[RoomStatus]?, Never>] = [:]

    /// Titles change while a match goes on, so an answer is good for two minutes.
    func look(_ match: Match) async {
        async let official = Self.ask(match.rooms)
        let game: Int?
        if let known = match.game ?? games[match.event] ?? Matches.game(of: "\(match.event) \(match.title)") { game = known } else {
            // Only Bilibili can be asked game by game.
            game = match.id.hasPrefix("d") ? nil : await Matches.findGame(of: match)
            if let game { games[match.event] = game }
        }
        var rooms: [RoomStatus]?
        if let game {
            if let list = lists[game], -list.at.timeIntervalSinceNow < 120 { rooms = list.rooms } else {
                // Several matches of a game are often shown at once and share the answer.
                let task = asking[game] ?? Task { await CoStreams.rooms(game: game) }
                asking[game] = task
                rooms = await task.value
                asking[game] = nil
                if let rooms { lists[game] = (.now, rooms) }
            }
        }
        // Without a game there is no list to look them up in.
        if rooms == nil, !match.casters.isEmpty { rooms = await Self.ask(Array(match.casters.prefix(12))) }
        for status in await official { own[status.key] = status }
        if let rooms { others[match.id] = CoStreams.pick(rooms, for: match) } else if others[match.id] == nil, !Task.isCancelled { others[match.id] = [] }
    }

    func party(_ match: Match) -> [RoomStatus] { CoStreams.party(match, own: own, others: others[match.id] ?? []) }

    /// Every room of the match that can be one of several, the likely ones too.
    func pool(_ match: Match) -> [RoomStatus] {
        (match.rooms.compactMap { own[$0] }.filter { $0.state == .live } + (others[match.id] ?? []).map(\.room)).filter(\.key.platform.joins)
    }

    private static func ask(_ rooms: [RoomKey]) async -> [RoomStatus] {
        await withTaskGroup(of: RoomStatus?.self) { group in
            for room in rooms { group.addTask { try? await Platforms.service(room.platform).statuses([room.id])[room.id]?.get() } }
            var all: [RoomStatus] = []
            for await one in group { if let one { all.append(one) } }
            return all
        }
    }
}

extension RoomStatus {
    var streamer: Streamer { Streamer(key, name: name, avatar: avatar) }
}

private extension Result where Failure == any Error {
    static func of(_ work: () async throws -> Success) async -> Self { do { return .success(try await work()) } catch { return .failure(error) } }
}
