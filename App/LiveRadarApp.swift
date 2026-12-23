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
        WindowGroup { RootView() }
    }
}

/// Which room is open. The player covers everything else, or goes on in a corner once it was left.
@Observable final class Stage {
    static let shared = Stage()
    private(set) var session: WatchSession?
    var showing = false { didSet { attend() } }
    /// The player is still in front, even while it is on its way out. Until it is gone it keeps the picture.
    private(set) var covered = false
    /// The room was left and goes on in the corner.
    private(set) var small = false { didSet { attend() } }
    /// The card it was opened from, if one is on screen.
    private(set) var card: String?

    /// Captions are read in the corner too, and in the system's window when that shows them.
    private func attend() { if let session { session.watched = showing || (small && (!session.inPiP || session.lent)) } }

    func open(_ streamer: Streamer, from card: String? = nil) {
        if session?.streamer.id == streamer.id { return expand(from: card) }
        end()
        guard let next = WatchSession(streamer) else { return }
        session = next
        next.pip.onRestore = { [weak self] in self?.expand(from: nil, restoring: true) }
        // The system's window was closed, not opened up: that ends the room.
        next.onPiPEnd = { [weak self] in if self?.showing == false { self?.end() } }
        expand(from: card)
        next.start()
    }

    func expand(from card: String?, restoring: Bool = false) {
        guard let session else { return }
        self.card = card
        covered = true
        showing = true
        // The picture comes back from the system's window. Expanding that window brings it back by itself.
        if session.inPiP, !restoring { session.pip.toggle() }
    }

    /// Goes on in the corner, or in the system's window if it is already there.
    func leave() {
        guard let session, !session.inPiP else { showing = false; return }
        // The corner first: with a gap between the two the captions would stop and have to start again.
        if Preferences.shared.options.miniPlayer, session.phase != .offline, !session.failed { small = true; showing = false } else { end() }
    }

    /// The player has left the screen.
    func uncovered() {
        guard !showing else { return }
        covered = false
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
        session?.close()
        session = nil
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
        // The screen stays on while there is something to see.
        .onChange(of: stage.showing || (stage.small && stage.session?.phase == .playing)) { UIApplication.shared.isIdleTimerDisabled = $1 }
        .fullScreenCover(isPresented: $stage.showing, onDismiss: stage.uncovered) {
            if let session = stage.session { WatchView(session: session, around: scheme).playerTransition(from: stage.card, in: cards) }
        }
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
        }
        .onOpenURL { url in
            if let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value, let key = RoomLink.parse(text) {
                stage.open(store.streamers.first { $0.key == key } ?? Streamer(key, name: key.id))
            }
        }
    }
}
