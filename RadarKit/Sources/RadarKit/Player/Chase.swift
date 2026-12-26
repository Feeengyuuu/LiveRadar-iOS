import Foundation

/// Keeps a live stream as close to live as its line allows, without the viewer noticing.
///
/// What is in hand rises and falls as pieces arrive. Only what was left at the lowest point is really spare, whatever the platform and the length
/// of its pieces, so that is what gets used up: by playing a little faster, or, when there is a lot of it, by skipping once. A line that runs dry
/// once goes on from live as before. One that does so again soon is given more room, which it has to earn back. Playing a little slower makes room
/// without a hold-up.
public struct Chase: Sendable {
    public enum Move: Equatable, Sendable {
        case play(Double)
        /// Go forward by this many seconds, and on at normal speed.
        case skip(Double)
    }

    /// Seconds that stay in hand at the lowest point on a line that never failed.
    private let floor: Double
    /// The fastest it may play. Speech sounds natural up to about 1.08.
    private let top: Double
    /// How much more the captions may ask for.
    private let patience: Double

    private var seen = [(time: Double, held: Double, gained: Double)]()
    /// Seconds won by playing faster and by skipping, so that what was measured before still counts.
    private var gained = 0.0
    private var rate = 1.0, turned = -Double.infinity
    private var last: Double?, since = 0.0, skipped = -Double.infinity
    /// Until then a skip hardly disturbs, because the viewer has just arrived or was held up anyway.
    private var loose = (until: 0.0, from: 1.5)
    private var eased = 0.0, wait = 40.0, gave = false, dried = -Double.infinity
    private var lead = 0.0

    /// Seconds added after the line ran dry.
    public private(set) var cushion: Double
    private let base: Double
    /// Seconds that could be given up right now. Below zero there is too little in hand.
    public private(set) var spare = 0.0

    /// `cushion` is what a line is given from the start, for networks that are known to waver.
    public init(floor: Double, top: Double, captions: Double, cushion: Double = 0) {
        self.floor = floor
        self.top = top
        patience = captions
        base = cushion
        self.cushion = cushion
    }

    /// The least that should be in hand.
    public var keep: Double { max(floor + cushion, lead) }

    /// Called several times a second while the stream plays, with the seconds in hand.
    public mutating func step(_ now: Double, held: Double) -> Move {
        guard let before = last else {
            last = now
            since = now
            eased = now
            loose = (now + 12, 1.5)
            return .play(rate)
        }
        last = now
        if now - before > 3 { start(now) } else { gained += (rate - 1) * (now - before) }
        // Far behind, as after the app was suspended. There is no need to measure for long. This may be a peak, so the length of a piece stays.
        if held > keep + 12, now - skipped > 3 { return skip(held - keep - 5, now) }
        // The first moments show how it filled up, not how it holds.
        guard now - since > 2 else { return play(1, now) }
        seen.append((now, held, gained))
        seen.removeAll { $0.time < now - 15 }
        if cushion > base, now - eased > wait { cushion = max(base, cushion - 0.25); eased = now; gave = true }
        guard now - seen[0].time >= 4 else { return play(1, now) }
        spare = lowest - keep
        if spare > (now < loose.until ? loose.from : 8), now - skipped > 20 { return skip(spare, now) }
        if spare > (rate > 1 ? 0.1 : 0.4) { return play(1 + (top - 1) * (spare > 3 ? 1 : spare > 1 ? 0.7 : 0.4), now) }
        if spare < (rate < 1 ? -0.1 : -0.4) { return play(0.96, now) }
        return play(1, now)
    }

    /// The stream ran dry.
    public mutating func dry(_ now: Double) {
        // Being moved also interrupts it for a moment.
        guard now - skipped > 3 else { return }
        // A single hold-up says little about the line. More room is for one that wavers, or that got its room back too early.
        if gave || now - dried < 60 { cushion = max(cushion, min(3, cushion + 0.7)) }
        // Then the next try takes longer.
        if gave { wait = min(600, wait * 2); gave = false }
        dried = now
        eased = now
        start(now)
        loose = (now + 12, 1.5)
    }

    /// How late the words of the captions come, in seconds. Nil when there are none to wait for.
    public mutating func captions(late: Double?) {
        guard let late else { lead = 0; return }
        guard seen.count > 1 else { return }
        let wanted = min(lowest + late, floor + cushion + patience)
        if abs(wanted - lead) > 0.2 { lead = max(0, wanted) }
    }

    /// The viewer asks to be taken to live.
    public mutating func now(_ time: Double) -> Double? {
        guard spare > 0.5, seen.count > 1 else { return nil }
        guard case .skip(let seconds) = skip(spare, time) else { return nil }
        return seconds
    }

    private var lowest: Double { seen.lazy.map { [gained] in $0.held - (gained - $0.gained) }.min() ?? 0 }

    private mutating func start(_ now: Double) {
        seen = []
        since = now
        rate = 1
        spare = 0
    }

    private mutating func skip(_ seconds: Double, _ now: Double) -> Move {
        start(now)
        skipped = now
        return .skip(seconds)
    }

    /// Changes in small steps, a second apart, which nobody hears.
    private mutating func play(_ wanted: Double, _ now: Double) -> Move {
        if abs(wanted - rate) > 0.001, now - turned >= 1 {
            rate += min(0.02, max(-0.02, wanted - rate))
            turned = now
        }
        return .play(rate)
    }
}

/// Measures how far the recognised words trail the voice.
public struct Trail: Sendable {
    private var late = [Double](), newest = -Double.infinity
    public init() {}

    /// `end` is when the newest word was spoken and `position` what is being heard right now. Gives an answer every few words.
    public mutating func heard(_ end: Double, at position: Double) -> Double? {
        // Another stream has another clock.
        if abs(end - newest) > 30 { late = [] } else if end <= newest + 0.05 { return nil }
        newest = end
        late.append(position - end)
        guard late.count >= 8 else { return nil }
        defer { late = [] }
        // Most of the words are to be there in time, not every last one. A little late still reads well.
        return late.sorted()[5] - 0.3
    }
}

/// Comments arrive at once while the picture trails behind. They wait here, so that nobody reads about a goal before seeing it.
public struct CommentQueue: Sendable {
    private var waiting = [(message: ChatMessage, at: Double)]()
    public init() {}
    public var isEmpty: Bool { waiting.isEmpty }

    /// The others who write are behind as well, by about this much on a good line.
    public static func hold(behind: Double?) -> Double { min(30, max(0, (behind ?? 0) - 2)) }

    public mutating func add(_ message: ChatMessage, at now: Double) {
        waiting.append((message, now))
        if waiting.count > 1500 { waiting.removeFirst(waiting.count - 1500) }
    }

    /// Those whose moment has come. After a skip the ones of the part that was left out are dropped, except where someone paid.
    public mutating func due(_ now: Double, hold: Double) -> [ChatMessage] {
        let ready = waiting.filter { $0.at + hold <= now }
        waiting.removeAll { $0.at + hold <= now }
        return ready.filter { $0.message.kind != .chat || $0.at + hold > now - 2.5 }.map(\.message)
    }

    public mutating func remove(where gone: (ChatMessage) -> Bool) { waiting.removeAll { gone($0.message) } }
}
