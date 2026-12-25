import RadarKit
import SwiftUI

@main struct LiveRadarApp: App {
    init() {
        // The saved sign-ins have to be in place before the first room is opened.
        _ = AccountStore.shared
        #if DEBUG
        setvbuf(stdout, nil, _IOLBF, 0)
        if UserDefaults.standard.bool(forKey: "trace") { SocketChat.trace = { print("   ~", $0) } }
        #endif
    }
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "gallery") { TributeGallery() } else { RootView() }
            #else
            RootView()
            #endif
        }
    }
}

/// Which room is open. The player covers everything else, or goes on in a corner once it was left.
@Observable final class Stage {
    static let shared = Stage()
    /// The room that is watched, or of several the one that was picked.
    private(set) var session: WatchSession?
    /// All of them while there are several, in the order they are shown.
    private(set) var rooms: [WatchSession] = []
    /// Who is to be watched at once is being asked, starting with these.
    var picking: [Streamer]?
    /// The other rooms of the match that is watched. They are offered along with those that are followed.
    private(set) var pool: [RoomStatus] = []
    var showing = false { didSet { attend() } }
    /// The player is still in front, even while it is on its way out. Until it is gone it keeps the picture.
    private(set) var covered = false
    /// The room was left and goes on in the corner.
    private(set) var small = false { didSet { attend() } }
    /// The card it was opened from, if one is on screen.
    private(set) var card: String?

    /// Captions are read in the corner too, and in the system's window when that shows them. Of several rooms each has its own.
    func attend() {
        guard let session else { return }
        let corner = small && (!session.inPiP || session.lent)
        guard !rooms.isEmpty else { session.watched = showing || corner; return }
        // Where the system listens to fewer than are shown, the picked one comes first, then those that are heard, then those that have captions already.
        func rank(_ room: WatchSession) -> Int { (room === session ? 0 : 4) + (room.loud ? 0 : 2) + (room.watched ? 0 : 1) }
        let wanted = rooms.enumerated().filter { showing && $0.element.captioned }.sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.prefix(Captions.most).map(\.element)
        let served = rooms.filter { room in wanted.contains { $0 === room } || (corner && room === session) }
        // Those that give up their place go first.
        for room in rooms where !served.contains(where: { $0 === room }) { room.watched = false }
        for room in served { room.watched = true }
    }

    func open(_ streamer: Streamer, from card: String? = nil) {
        if session?.streamer.id == streamer.id { return expand(from: card) }
        end()
        guard let next = make(streamer) else { return }
        session = next
        expand(from: card)
        next.start()
    }

    private func make(_ streamer: Streamer) -> WatchSession? {
        guard let next = WatchSession(streamer) else { return nil }
        next.pip.onRestore = { [weak self] in self?.expand(from: nil, restoring: true) }
        // The system's window was closed, not opened up: that ends the room.
        next.onPiPEnd = { [weak self] in if self?.showing == false { self?.end() } }
        return next
    }

    // MARK: sleep

    /// When everything stops. It belongs to no room, so changing or closing one leaves it alone.
    private(set) var sleepAt: Date?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?

    func sleep(after minutes: Double?) {
        sleepTask?.cancel()
        sleepAt = minutes.map { .now.addingTimeInterval($0 * 60) }
        guard let minutes else { return }
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled else { return }
            sleepAt = nil
            // The official player cannot be paused from here.
            if let session, case .embed = session.surface { return end() }
            session?.pause()
            rooms.forEach { $0.pause() }
        }
    }

    // MARK: several rooms

    /// Asks who is to be watched at once. Whatever plays now is among them.
    func pick(adding streamer: Streamer? = nil) {
        var start = rooms.isEmpty ? [session].compactMap { $0 } .filter { $0.key.platform.joins }.map(\.entry) : rooms.map(\.entry)
        if let streamer, !start.contains(where: { $0.id == streamer.id }), start.count < Mosaic.most { start.append(streamer) }
        picking = start
    }

    /// A match from several sides.
    func gather(_ match: Match) {
        let store = MatchStore.shared, party = store.party(match).map(\.streamer)
        guard party.count > 1 else { return }
        together(party)
        pool = store.pool(match)
        // The match's own picture is the one that is heard and large.
        if let first = rooms.first { choose(first) }
    }

    /// One room of a match. More of it can join later.
    func open(_ streamer: Streamer, of match: Match) {
        open(streamer)
        pool = MatchStore.shared.pool(match)
    }

    func together(_ list: [Streamer]) {
        let list = list.filter { $0.key?.platform.joins == true }.prefix(Mosaic.most), before = rooms.isEmpty ? [session].compactMap { $0 } : rooms
        guard list.count > 1 else { if let one = list.first { open(one) }; return }
        let next = list.compactMap { one in before.first { $0.streamer.id == one.id } ?? make(one) }
        guard next.count > 1 else { return }
        // Four large pictures would be more than the line and the phone need.
        next.forEach { $0.join(next.count > 2 ? .high : .fullHD) }
        let going = !rooms.isEmpty
        rooms = next
        for room in before where !next.contains(where: { $0 === room }) { room.join(.high); room.close() }
        if !next.contains(where: { $0 === session }) { session = next[0] }
        for room in next {
            room.chief = room === session
            // One is heard to begin with. Those that are here already stay as they were set.
            if !going || !before.contains(where: { $0 === room }) { room.loud = room === session }
        }
        if !next.contains(where: \.loud) { session?.loud = true }
        small = false
        expand(from: nil)
        for room in next where !before.contains(where: { $0 === room }) { room.start() }
    }

    /// Its chat is shown now. The sound comes along if the last one was the only one to be heard; a mix that was set by hand stays.
    func choose(_ room: WatchSession) {
        guard let old = session, room !== old, rooms.contains(where: { $0 === room }) else { return }
        if rooms.filter(\.loud).map(\.streamer.id) == [old.streamer.id] { old.loud = false; room.loud = true }
        old.chief = false
        session = room
        room.chief = true
        attend()
        // Captions that had given up try again.
        room.follow()
    }

    func remove(_ room: WatchSession) {
        guard rooms.count > 1 else { return }
        if room === session, let other = rooms.first(where: { $0 !== room }) { choose(other) }
        rooms.removeAll { $0 === room }
        room.close()
        if rooms.count == 1 { single() } else { attend() }
    }

    /// Goes on with the one that was picked.
    func single() {
        scatter()
        attend()
        session?.sharpen()
    }

    private func scatter() {
        guard !rooms.isEmpty else { return }
        for room in rooms where room !== session { room.close() }
        rooms = []
        session?.part()
    }

    func expand(from card: String?, restoring: Bool = false) {
        guard let session else { return }
        self.card = card
        covered = true
        showing = true
        session.sharpen()
        // The picture comes back from the system's window. Expanding that window brings it back by itself.
        if session.inPiP, !restoring { session.pip.toggle() }
    }

    /// Goes on in the corner, or in the system's window if it is already there.
    func leave() {
        guard let session, !session.inPiP else { showing = false; return }
        // The corner first: with a gap between the two the captions would stop and have to start again.
        if Preferences.shared.options.miniPlayer, session.phase != .offline, !session.failed { small = true; showing = false } else { end() }
    }

    /// Into the corner, over the pages, because it was asked for: even when leaving a room is set to end it.
    func shrink() {
        guard let session, !session.inPiP else { return leave() }
        small = true
        showing = false
    }

    /// The player has left the screen.
    func uncovered() {
        guard !showing else { return }
        covered = false
        scatter()
        if !small { leave() }
    }

    /// Back from another app: the picture returns from the system's window to where it was.
    func returned() {
        guard let session, session.inPiP else { return }
        if !showing, !small {
            guard Preferences.shared.options.miniPlayer else { return }
            small = true
        }
        session.pip.comeBack()
    }

    func end() {
        scatter()
        session?.close()
        session = nil
        pool = []
        showing = false
        small = false
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scene
    @State private var stage = Stage.shared
    @State private var away = false
    @State private var tab = UserDefaults.standard.integer(forKey: "tab")
    @Namespace private var cards
    /// What the app looks like around the player, which is dark while it fills the screen.
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    private let store = RoomStore.shared

    var body: some View {
        TabView(selection: $tab) {
            Tab("直播", systemImage: Icon.live.rawValue, value: 0) { NavigationStack { LiveWallView { tab = 3 } } }
                .badge(store.live.count)
            Tab("关注", systemImage: Icon.follows.rawValue, value: 1) { NavigationStack { FollowsView() } }
            // The numbers are saved in shortcuts, so a new page gets a new one.
            Tab("推荐", systemImage: Icon.suggest.rawValue, value: 3) { NavigationStack { SuggestView() } }
            Tab("设置", systemImage: Icon.settings.rawValue, value: 2) { NavigationStack { SettingsView() } }
        }
        .tint(Theme.neutral.accent).toggleStyle(SwitchToggleStyle(tint: .green)) // The accent is white in the dark, as is the knob.
        // With so few pages a side bar would only take room from the cards.
        .tabViewStyle(.tabBarOnly)
        .overlay {
            ZStack {
                if stage.small, let session = stage.session, !session.inPiP {
                    MiniPlayer(session: session, covered: stage.covered).id(session.streamer.id).transition(.scale(scale: 0.7, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .animation(still ? nil : .spring(duration: 0.35, bounce: 0.12), value: stage.small)
            .ignoresSafeArea(.keyboard)
        }
        .environment(\.cards, cards).airy()
        .preferredColorScheme(Preferences.shared.options.appearance.scheme)
        // The screen stays on while there is something to see. Paused, by hand or by the sleep timer, the phone may lock.
        .onChange(of: (stage.showing && stage.session?.phase != .paused) || (stage.small && stage.session?.phase == .playing)) { UIApplication.shared.isIdleTimerDisabled = $1 }
        .fullScreenCover(isPresented: $stage.showing, onDismiss: stage.uncovered) {
            Group {
                if stage.rooms.count > 1 { TogetherView(stage: stage, around: scheme) } else if let session = stage.session { WatchView(session: session, around: scheme) }
            }
            .playerTransition(from: stage.card, in: cards)
        }
        .joining(inside: false)
        .alert("取消关注\(store.leaving?.name ?? "")？", isPresented: Binding { store.leaving != nil } set: { if !$0 { store.leaving = nil } }, presenting: store.leaving) { streamer in
            Button("取消关注", role: .destructive) { store.remove(streamer) }
            Button("保留", role: .cancel) {}
        }
        .task { await AccountStore.shared.adopt(); await AccountStore.shared.check() }
        .onChange(of: scene) { _, now in
            // A look at the notifications is not leaving.
            if now == .background { away = true } else if now == .active, away { away = false; stage.returned() }
        }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                await store.refreshIfOlder(than: 45)
                try? await Task.sleep(for: .seconds(store.refreshedAt == nil ? 8 : 60))
            }
        }
        .task {
            // `-open platform|id` starts in a room, for checks and shortcuts.
            if let text = UserDefaults.standard.string(forKey: "open"), let split = text.firstIndex(of: "|"), let platform = Platform(rawValue: String(text[..<split])) {
                let key = RoomKey(platform, String(text[text.index(after: split)...]))
                stage.open(store.streamers.first { $0.key == key } ?? Streamer(key, name: key.id))
            }
            #if DEBUG
            // `-sleep 0.5` sets the sleep timer, in minutes.
            let minutes = UserDefaults.standard.double(forKey: "sleep")
            if minutes > 0 { stage.sleep(after: minutes) }
            // `-less 12` closes the first of several after so many seconds.
            let less = UserDefaults.standard.double(forKey: "less")
            if less > 0 { Task { try? await Task.sleep(for: .seconds(less)); print("closing one of", stage.rooms.count); if let first = stage.rooms.first { stage.remove(first) } } }
            // `-together "platform|id,platform|id"` starts with several.
            if let text = UserDefaults.standard.string(forKey: "together") {
                stage.together(text.split(separator: ",").compactMap { one in
                    let part = one.split(separator: "|").map(String.init)
                    guard part.count == 2, let platform = Platform(rawValue: part[0]) else { return nil }
                    return store.streamers.first { $0.key == RoomKey(platform, part[1]) } ?? Streamer(RoomKey(platform, part[1]), name: part[1])
                })
            }
            #endif
        }
        .onOpenURL { url in
            if let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value, let key = RoomLink.parse(text) {
                stage.open(store.streamers.first { $0.key == key } ?? Streamer(key, name: key.id))
            }
        }
    }
}
