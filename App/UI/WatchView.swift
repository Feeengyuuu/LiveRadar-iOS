import RadarKit
import SwiftUI

struct WatchView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let session: WatchSession
    /// The look of the rest of the app.
    let around: ColorScheme
    @Bindable private var preferences = Preferences.shared
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var danmakuSheet = false
    @State private var site = false
    @State private var topBar: CGFloat = 60
    /// The controls below take two rows where there is little room.
    @State private var bottomBar: CGFloat = 58
    /// The pause button is in the lower of the two rows.
    @State private var lowPlay = false
    @State private var hasPicture = false
    /// Full screen chosen by hand, on screens too square for turning the device to mean anything.
    @State private var chosen: Bool?
    @State private var roomy = false
    @State private var levels = Levels()
    /// Kept here because turning the phone replaces the chat, and with it anything it had opened.
    @State private var signingIn: Platform?
    /// The room on the platform's own site, opened to write there.
    @State private var visiting = false
    @State private var pinch: CGFloat = 1
    /// The flying comment that was touched.
    @State private var touched: Touched?
    /// Something is being written, so the field stands above the keyboard.
    @State private var writing = false
    @State private var foot: CGFloat = 54
    /// The keyboard's own movement, so that the field rides on it.
    private static let ride = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0)

    /// The screen's edges, held at their widest. The status bar comes and goes with the controls, and nothing may move with it.
    private struct Held: Equatable { var size = CGSize.zero, edges = EdgeInsets() }
    @State private var held = Held()

    private func settle(_ size: CGSize, _ now: EdgeInsets) -> Held {
        guard held.size == size else { return Held(size: size, edges: now) }
        let old = held.edges
        return Held(size: size, edges: EdgeInsets(top: max(old.top, now.top), leading: max(old.leading, now.leading), bottom: max(old.bottom, now.bottom), trailing: max(old.trailing, now.trailing)))
    }

    var body: some View {
        // Laid out over the whole screen, so that neither the status bar nor the keyboard can change the picture. Only the outer reader knows the edges.
        GeometryReader { outer in GeometryReader { box in
            let size = box.size, bare = outer.safeAreaInsets
            let keyboard = bare.bottom > 150 ? bare.bottom : 0
            let now = EdgeInsets(top: bare.top, leading: bare.leading, bottom: keyboard > 0 ? 0 : bare.bottom, trailing: bare.trailing)
            let edge = settle(size, now).edges
            let fold = box.fold
            // Half open on a table: the picture takes the upper half and everything to touch lies on the lower one.
            let creased = fold?.lies ?? false
            let table = chosen != true && creased
            let book = fold?.stands ?? false
            // A platform's own page keeps its controls.
            let desk = table && !embedded
            // Beside the picture when it is wide enough to leave the video its room, below it otherwise.
            let lying = book || size.width > size.height * 1.15
            let wide = !table && ((roomy ? chosen : nil) ?? lying)
            // An unfolded phone held sideways is always full screen; there the chat button alone opens and closes the side.
            let always = roomy && lying && !creased
            let side = wide && session.key.platform.hasChat && preferences.options.sideChat && size.width - edge.leading - edge.trailing > 560
            let panel = book ? size.width - fold!.maxX - edge.trailing : min(340, max(230, size.width * 0.3))
            let tall = table ? fold!.minY - edge.top : min(size.width * 9 / 16, (size.height - edge.top - edge.bottom) * 0.6)
            let lift = writing ? max(keyboard, edge.bottom) : edge.bottom
            let layout = wide ? AnyLayout(HStackLayout(spacing: side && book ? fold!.width : 0)) : AnyLayout(VStackLayout(spacing: table ? fold!.height : 0))
            layout {
                stage(full: wide, always: always, docked: wide && !side && preferences.options.cards, desk: desk, inside: wide ? EdgeInsets(top: edge.top, leading: side ? 0 : edge.leading, bottom: edge.bottom, trailing: side ? 0 : edge.trailing) : EdgeInsets(top: 0, leading: edge.leading, bottom: 0, trailing: edge.trailing)).sealed
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(height: wide ? nil : tall)
                    .padding(.top, wide ? 0 : edge.top).padding(.leading, side ? edge.leading : 0)
                    // Comments moved up over the keyboard are cut off for the eye only. What lies above them keeps its touches.
                    .zIndex(1)
                if desk {
                    VStack(spacing: 6) {
                        topRow(full: true, desk: true).sealed
                        bottomRow(full: false, always: false, desk: true).sealed
                        ChatPanel(session: session, overVideo: true).scrollDismissesKeyboard(.immediately).offset(y: edge.bottom - lift).clipped()
                    }
                    .foregroundStyle(theme.onStage).padding(.top, 8).padding(.bottom, edge.bottom + (session.key.platform.takesWords ? foot : 0)).padding(.leading, edge.leading).padding(.trailing, edge.trailing)
                    .background(theme.stage)
                    .environment(\.colorScheme, .dark).sealed
                } else if !wide {
                    // The keyboard covers this. The newest comments are only moved up in front of it, nothing is laid out anew.
                    VStack(spacing: 0) { header.zIndex(1); ChatPanel(session: session).scrollDismissesKeyboard(.immediately).offset(y: edge.bottom - lift).clipped() }
                        .padding(.bottom, edge.bottom + (session.key.platform.takesWords ? foot : 0)).padding(.leading, edge.leading).padding(.trailing, edge.trailing)
                        .background(theme.background).sealed.transition(.move(edge: .bottom).combined(with: .opacity))
                } else if side {
                    ChatPanel(session: session, overVideo: true).scrollDismissesKeyboard(.immediately)
                        .background(theme.onStage.opacity(0.09)).clipShape(.rect(cornerRadius: theme.panelRadius))
                        .padding(.top, max(8, edge.top)).padding(.bottom, max(8, edge.bottom)).padding(.horizontal, 8)
                        .frame(width: panel).padding(.trailing, edge.trailing)
                        .gesture(Across { if keyboard == 0 { chat($0, full: wide) } }).sealed
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            // Folded, or on the other screen, everything is in its new place at once. Fading over would show two chats on top of each other.
            .transaction(value: Shape(table: table, screen: size.width + size.height)) { $0.animation = nil }
            .background { wide || table ? theme.stage : theme.background }
            // One field for every layout, always there: turning the phone keeps what is written, and it can take the keyboard at once.
            .overlay(alignment: .bottom) { if session.key.platform.takesWords { field(wide: wide, desk: desk).padding(.leading, edge.leading).padding(.trailing, edge.trailing).offset(y: -lift) } }
            .animation(still ? nil : Self.ride, value: lift)
            .sealed
            .overlay(alignment: wide ? .trailing : .bottom) {
                PlayerPanel(title: "弹幕设置", open: $danmakuSheet, side: wide,
                            size: wide ? CGSize(width: min(400, size.width * 0.5) + edge.trailing, height: size.height) : CGSize(width: size.width, height: max(300, size.height - edge.top - tall - (table ? fold!.height : 0))),
                            inside: EdgeInsets(top: edge.top, leading: 0, bottom: max(keyboard, edge.bottom), trailing: edge.trailing)) { DanmakuSettingsView() }
            }
            .overlay {
                if let touched {
                    ChatMenu(touched: touched, platform: session.key.platform, edges: edge) { deed in letGo(); session.desk.carry(out: deed, touched.message) } close: { letGo() }
                }
            }
            .animation(still ? nil : .spring(duration: 0.26, bounce: 0.2), value: touched)
            .sensoryFeedback(.selection, trigger: touched) { _, now in now != nil }
            .chatDesk(session.desk, session, bottom: max(keyboard, edge.bottom))
            .animation(still ? nil : .spring(duration: 0.38, bounce: 0.12), value: side)
            .animation(still ? nil : .spring(duration: 0.4, bounce: 0.1), value: chosen)
            .animation(still ? nil : Self.ride, value: keyboard)
            .onChange(of: Held(size: size, edges: now), initial: true) { held = settle(size, now) }
            .onChange(of: always) { if always { chosen = nil } }
            // The place it was touched at is another one then.
            .onChange(of: size) { letGo() }
            .onChange(of: size, initial: true) { roomy = min(size.width, size.height) > max(size.width, size.height) * 0.6 }
            .statusBarHidden(wide && !controls)
            .persistentSystemOverlays(wide && !controls ? .hidden : .automatic)
            // Like the rest of the app, except that the clock over a dark picture has to be white.
            .preferredColorScheme(wide || desk ? .dark : around)
            .sealed
        }
        .edgeBack { if danmakuSheet { danmakuSheet = false } else { close() } }
        .ignoresSafeArea() }
        .sealed
        .airy()
        // Pulling down is for the volume and the brightness; the button and the left edge close the player.
        .interactiveDismissDisabled()
        .joining(inside: true)
        .onAppear {
            touch()
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "wide") { Task { try? await Task.sleep(for: .seconds(1.5)); turn(true) } }
            #endif
        }
        .onDisappear { levels.restore(); hideTask?.cancel(); letGo() }
        .environment(session.desk)
        .onChange(of: session.desk.signIn) { if let platform = session.desk.signIn { signingIn = platform; session.desk.signIn = nil } }
        .onChange(of: session.desk.settings) { if session.desk.settings { danmakuSheet = true; session.desk.settings = false } }
        .onChange(of: danmakuSheet) { touch() }
        .onChange(of: writing) { if writing { hide() } }
        #if DEBUG
        .onChange(of: danmakuSheet) { FrameWatch.shared?.mark(danmakuSheet ? "open" : "closed") }
        .onChange(of: session.phase) { if session.phase == .playing, let watch = FrameWatch.shared { watch.mark("playing"); watch.play { danmakuSheet.toggle() } } }
        #endif
        .onChange(of: session.phase) { touch() }
        .onChange(of: preferences.options.captions) { session.follow() }
        .onChange(of: session.guessedLanguage) { session.follow() }
        .onChange(of: AccountStore.shared.accounts[session.key.platform]?.cookies) { session.reload(); session.openChat() }
        .sensoryFeedback(.impact(weight: .light), trigger: preferences.options.danmaku.on)
        .sensoryFeedback(.impact(weight: .light), trigger: preferences.options.sideChat)
        .sensoryFeedback(.impact(weight: .light), trigger: preferences.options.scale)
        .sensoryFeedback(.impact(weight: .light), trigger: session.phase == .paused)
        .sheet(item: $signingIn) { SignInView(platform: $0) }
        .onChange(of: session.desk.visiting) {
            guard session.desk.visiting else { return }
            session.desk.visiting = false
            // Where the picture is a page itself, that page is the one to write on.
            if session.key.platform.isOfficialPage { site = true } else { visiting = true }
        }
        .sheet(isPresented: $visiting, onDismiss: { Task { await AccountStore.shared.adopt() } }) {
            if let page = session.key.platform.page(of: session.key.id) { SiteView(platform: session.key.platform, url: page, writing: true) }
        }
    }

    private func field(wide: Bool, desk: Bool) -> some View {
        Composer(session: session, signingIn: $signingIn, writing: $writing)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { foot = $0 }
            .background { if wide { RoundedRectangle(cornerRadius: 27).fill(.ultraThinMaterial) } else if desk { theme.stage } else { theme.background } }
            .frame(maxWidth: wide ? 620 : .infinity).padding(.bottom, wide ? 6 : 0)
            // Over the picture it only shows while something is written; until then a button of the controls stands for it.
            .opacity(wide && !writing ? 0 : 1).allowsHitTesting(!wide || writing).accessibilityHidden(wide && !writing)
            .animation(still ? nil : .easeOut(duration: 0.18), value: writing)
            .environment(\.colorScheme, wide || desk ? .dark : around)
    }

    private func write() {
        let platform = session.key.platform
        if platform.writesOnSite, Composer.onSite(platform) { session.desk.visiting = true } else if Composer.ready(platform) { session.desk.typing = true } else { signingIn = platform }
    }

    private func stopWriting() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

    private func letGo() { if touched != nil { touched = nil; session.letDanmakuGo?() } }

    /// How the phone is folded. The sum of the sides stays the same when it is only turned.
    private struct Shape: Equatable { let table: Bool, screen: CGFloat }

    // MARK: picture

    private var embedded: Bool { if case .embed = session.surface { true } else { false } }

    /// With `desk` the controls are not on the picture but on the half below it.
    private func stage(full: Bool, always: Bool, docked: Bool, desk: Bool, inside: EdgeInsets) -> some View {
        // What a card shows need not fly past as well.
        var danmaku = preferences.options.danmaku
        if docked { danmaku.highlights = false }
        return ZStack {
            theme.stage
            if case .embed(let url) = session.surface {
                EmbedPlayer(url: url, session: session)
                VideoSurface(session: session, surfaceID: session.surfaceID, scale: preferences.options.scale, danmaku: danmaku, topInset: 0, shape: .zero).allowsHitTesting(false)
                VStack {
                    HStack {
                        round(.back, "返回", close).floatingControls()
                        if full, session.key.platform.hasChat { round(.sideChat, preferences.options.sideChat ? "收起聊天" : "显示聊天") { preferences.options.sideChat.toggle() }.floatingControls() }
                        Spacer()
                        if Stage.shared.sleepAt != nil { SleepMenu() }
                        // For whatever the page wants from the person: signing in, a check, its own chat.
                        if session.key.platform.isOfficialPage { round(.site, "打开官方网页") { site = true }.floatingControls() }
                    }
                    Spacer()
                }
                .padding(8).padding(inside)
                .sheet(isPresented: $site, onDismiss: { session.pageURL = nil; session.reload() }) { SiteView(platform: session.key.platform, url: url) }
                .onChange(of: site) { if site { session.page?.loadHTMLString("", baseURL: nil) } }
            } else {
                VideoSurface(session: session, surfaceID: session.surfaceID, scale: preferences.options.scale, danmaku: danmaku, topInset: controls && !desk ? topBar : 0, shape: CGSize(width: session.stats.width, height: session.stats.height))
                    .scaleEffect(pinch)
                    .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: pinch == 1)
                if preferences.options.captions.on, !over {
                    CaptionView(captions: session.captions, size: full ? preferences.options.captions.size : preferences.options.captions.size * 0.8)
                        .frame(maxWidth: 760).padding(.horizontal, 16).padding(.leading, inside.leading).padding(.trailing, inside.trailing)
                        .padding(.bottom, controls && !desk ? bottomBar + 6 : inside.bottom + 12).frame(maxHeight: .infinity, alignment: .bottom)
                        .animation(still ? nil : .spring(duration: 0.32, bounce: 0.1), value: controls)
                }
                // The card's picture carries the opening until the stream has one of its own.
                if !hasPicture {
                    RemoteImage(url: session.room?.cover, pixels: 700).overlay(.black.opacity(0.35)).allowsHitTesting(false).transition(.opacity)
                }
                Color.clear.contentShape(.rect)
                    // One tap answers at once. There is no double tap, because waiting for one would delay it.
                    .gesture(Tap { place in if writing { stopWriting() } else if danmakuSheet { danmakuSheet = false } else if let (message, frame) = session.holdDanmaku?(place) { touched = Touched(message: message, frame: frame) } else if controls { hide() } else { touch() } })
                    .gesture(Pinch { size in pinch = min(1.25, max(0.9, size)) } ended: { size in
                        pinch = 1
                        if size > 1.06 { preferences.options.scale = .fill } else if size < 0.95 { preferences.options.scale = .fit }
                    })
                    .accessibilityElement().accessibilityLabel("画面").accessibilityHint("显示或隐藏控制栏").accessibilityAddTraits(.isButton)
                    .accessibilityAction { controls ? hide() : touch() }
                if !desk, full || !over { shade }
                if docked, !over { tributes(inside).sealed.transition(.opacity) }
                message.sealed.animation(.easeOut(duration: 0.2), value: session.phase)
                // Kept in place while hidden, so an open menu survives and showing it again costs nothing.
                if !desk { overlay(full: full, always: always, inside: inside).sealed.allowsHitTesting(controls).accessibilityHidden(!controls) }
            }
        }
        // In the middle, because the comments fly at the top.
        .overlay { LevelView(levels: levels) }
        .background { VolumeKnob(levels: levels).frame(width: 120, height: 30).allowsHitTesting(false) }
        .clipped()
        .gesture(LevelDrag(levels: levels))
        // The official player has a progress bar of its own to drag.
        .gesture(Across { if !embedded { chat($0, full: full) } })
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.25), value: hasPicture)
        .onChange(of: session.phase, initial: true) { if session.phase == .playing { hasPicture = true } }
    }

    /// Paid words at the upper left and gifts at the lower left, clear of the controls while those are there.
    private func tributes(_ inside: EdgeInsets) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TributeDock(session: session).padding(.top, controls ? topBar : inside.top + 12)
            Spacer(minLength: 0)
            GiftTray(session: session).padding(.bottom, controls ? bottomBar + 8 : inside.bottom + 48)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, inside.leading + 14)
        .animation(still ? nil : .spring(duration: 0.32, bounce: 0.1), value: controls)
    }

    /// Keeps the controls readable over bright pictures.
    private var shade: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.3), .init(color: .clear, location: 0.68), .init(color: .black.opacity(0.55), location: 1)], startPoint: .top, endPoint: .bottom)
            .opacity(controls ? 1 : 0).allowsHitTesting(false).animation(.easeOut(duration: 0.25), value: controls)
    }

    @ViewBuilder private var message: some View {
        switch session.phase {
        case .loading: ProgressView().controlSize(.large).tint(theme.onStage)
        case .stalled: Late { status("正在缓冲", spinning: true) }
        case .retrying(let count): status(count == 1 ? "正在重新连接" : "第 \(count) 次重新连接", spinning: true)
        case .waiting: status("没有网络，恢复后接着播", spinning: true)
        case .offline: ending("主播没有开播", Icon.offline)
        case .failed(let why): ending(why, Icon.warning)
        case .playing, .paused: EmptyView()
        }
    }

    private func status(_ text: String, spinning: Bool) -> some View {
        HStack(spacing: 8) { ProgressView().tint(theme.onStage); Text(text) }
            .font(theme.body).foregroundStyle(theme.onStage).padding(.horizontal, 14).padding(.vertical, 9).background(theme.scrim, in: .capsule).allowsHitTesting(false)
    }

    private func ending(_ text: String, _ icon: Icon) -> some View {
        VStack(spacing: 12) {
            Group {
                icon.image.font(.title)
                Text(text).font(theme.body).multilineTextAlignment(.center)
                if session.expects { Text(session.phase == .offline ? "开播后会自动播放" : "会继续自动重试").font(theme.small).opacity(0.75) }
            }
            .allowsHitTesting(false)
            Button("重试") { stopWriting(); session.reload() }.buttonStyle(.bordered).tint(theme.onStage)
        }
        .foregroundStyle(theme.onStage).padding(.horizontal, 24).padding(.vertical, 16)
        // The comments go on flying behind it. Only the button is there to be touched: everywhere else the touch is for the picture.
        .background { RoundedRectangle(cornerRadius: 18).fill(theme.scrim).allowsHitTesting(false) }.padding(8)
    }

    // MARK: controls

    /// The same places in every layout: leaving and the room on top, the picture's own controls below, playing in the middle.
    private func overlay(full: Bool, always: Bool, inside: EdgeInsets) -> some View {
        ZStack {
            VStack(spacing: 0) {
                topRow(full: full, desk: false).sealed
                .padding(.horizontal, 12).padding(.top, 8 + inside.top).padding(.bottom, 6)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topBar = $0 }
                .modifier(Slide(shown: controls, from: -14))
                Spacer(minLength: 0)
                bottomRow(full: full, always: always, desk: false).sealed
                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8 + inside.bottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomBar = $0 }
                .onPreferenceChange(LowPlay.self) { [$lowPlay] low in $lowPlay.wrappedValue = low }
                .modifier(Slide(shown: controls, from: 14))
            }
            .padding(.leading, inside.leading).padding(.trailing, inside.trailing)
            if !lowPlay, session.phase == .playing || session.phase == .paused {
                playButton(large: true)
                .modifier(Slide(shown: controls, from: 0)).transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .foregroundStyle(theme.onStage)
        .animation(still ? nil : controls ? .spring(duration: 0.32, bounce: 0.18) : .easeOut(duration: 0.2), value: controls)
        .animation(.easeOut(duration: 0.2), value: session.phase)
    }

    @ViewBuilder private var heat: some View {
        if let heat = session.heat { Label(heat.brief, systemImage: Icon.heat.rawValue).labelStyle(TightLabel()).font(theme.number).contentTransition(.numericText()).fixedSize() }
    }

    private func topRow(full: Bool, desk: Bool) -> some View {
        HStack(spacing: 8) {
            round(.back, "返回", close)
            Face(url: session.avatar, name: session.name, size: 34).overlay { Circle().stroke(theme.color(session.key.platform), lineWidth: 2) }.shadow(color: .black.opacity(0.4), radius: 3)
            VStack(alignment: .leading, spacing: 2) {
                // The name comes first. Where both have no room, the number of viewers gives way; upright it stands below the picture.
                ViewThatFits(in: .horizontal) {
                    if full { HStack(spacing: 8) { Text(session.name.spaced).font(theme.heading).lineLimit(1); heat } }
                    Text(session.name.spaced).font(theme.heading).lineLimit(1)
                }
                // None of it may push the row over the edge, so it says less where there is less room.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        if !over { DelayMark(session: session) }
                        if full { HStack(spacing: 5) { PlatformLogo(session.key.platform, size: 15); Text((session.room?.title ?? "").spaced).font(theme.small).opacity(0.9).lineLimit(1).frame(minWidth: 0, idealWidth: 24, maxWidth: .infinity, alignment: .leading) }.transition(.opacity) }
                    }
                    if !over { ForEach(DelayMark.Words.allCases, id: \.self) { DelayMark(session: session, words: $0) } }
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 3)
            // Otherwise the empty space beside it takes half, and the name is cut short.
            .layoutPriority(1)
            Spacer(minLength: 0)
            if !over { round(.mini, "缩成小窗") { if !roomy { turn(false) }; Stage.shared.shrink() } }
            if session.key.platform.joins { round(.together, "同屏观看") { Stage.shared.pick() } }
            SleepMenu()
            if desk { followButton }
        }
        .padding(.horizontal, desk ? 12 : 0)
    }

    private func bottomRow(full: Bool, always: Bool, desk: Bool) -> some View {
        let writes = full && session.key.platform.takesWords
        return Group {
            if full {
                // A row that is too long would make the picture wider than the screen. The outer screen of a folding phone needs two.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { tools; if writes { writeField } else { Spacer(minLength: 0) }; picks(full: true); ends(full: true, always: always) }.sealed
                    HStack(spacing: 8) { tools; if writes { round(.write, "写弹幕", write) }; Spacer(minLength: 0); picks(full: true); ends(full: true, always: always) }.sealed
                    VStack(spacing: 8) {
                        HStack(spacing: 8) { if writes { writeField } else { Spacer(minLength: 0) }; picks(full: true) }
                        // Two rows leave the caption only the middle of the picture, so the pause button comes down where it fits.
                        ViewThatFits(in: .horizontal) {
                            lowerRow(always: always, play: true).preference(key: LowPlay.self, value: true)
                            lowerRow(always: always, play: false)
                        }
                    }
                    .sealed
                }
            } else {
                HStack(spacing: 8) {
                    tools
                    Spacer(minLength: 0)
                    if desk, session.phase == .playing || session.phase == .paused { playButton(large: false); Spacer(minLength: 0) }
                    picks(full: false)
                    ends(full: false, always: always)
                }
            }
        }
        .padding(.horizontal, desk ? 12 : 0)
    }

    private func lowerRow(always: Bool, play: Bool) -> some View {
        HStack(spacing: 8) {
            tools
            Spacer(minLength: 0)
            if play, session.phase == .playing || session.phase == .paused { playButton(large: false); Spacer(minLength: 0) }
            ends(full: true, always: always)
        }
    }

    @ViewBuilder private var tools: some View {
        round(.refresh, "重新载入") { session.reload(); touch() }
        round(preferences.options.danmaku.on ? .danmakuOn : .danmakuOff, preferences.options.danmaku.on ? "关闭弹幕" : "打开弹幕") { preferences.options.danmaku.on.toggle(); touch() }
        round(.danmakuSettings, "弹幕设置") { danmakuSheet = true }
        CaptionMenu(session: session) {
            (preferences.options.captions.on ? Icon.captionsOn : .captionsOff).image.contentTransition(.symbolEffect(.replace)).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .floatingControls()
    }

    private var writeField: some View {
        Button(action: write) {
            Text(session.draft.isEmpty ? "发弹幕" : session.draft).lineLimit(1).font(theme.body).opacity(0.85)
                .padding(.horizontal, 16).frame(minWidth: 120, idealWidth: 150, maxWidth: 340, minHeight: 44, alignment: .leading).contentShape(.capsule).floatingControls()
        }
        .buttonStyle(PressStyle()).accessibilityLabel("写弹幕").frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func picks(full: Bool) -> some View {
        if !over { qualityMenu }
        if full { scaleMenu }
    }

    @ViewBuilder private func ends(full: Bool, always: Bool) -> some View {
        if full, session.key.platform.hasChat {
            round(.sideChat, preferences.options.sideChat ? "收起聊天" : "显示聊天") { preferences.options.sideChat.toggle(); touch() }
        }
        if !always { round(full ? .shrink : .fullscreen, full ? "退出全屏" : "全屏") { turn(!full) } }
    }

    private func playButton(large: Bool) -> some View {
        Button { session.phase == .paused ? session.resume() : session.pause(); touch() } label: {
            (session.phase == .paused ? Icon.play : .pause).image.contentTransition(.symbolEffect(.replace)).font(.system(size: large ? 28 : 21, weight: .semibold)).frame(width: large ? 68 : 54, height: large ? 68 : 54).contentShape(.circle)
        }
        .buttonStyle(PressStyle(scale: 0.9)).floatingControls().keyboardShortcut(.space, modifiers: [])
        .accessibilityLabel(session.phase == .paused ? "播放" : "暂停")
    }

    private var over: Bool { switch session.phase { case .offline, .failed: true; default: false } }

    private func round(_ icon: Icon, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            icon.image.contentTransition(.symbolEffect(.replace)).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.88)).floatingControls().accessibilityLabel(name)
    }

    private var qualityMenu: some View {
        Menu {
            if !session.qualities.isEmpty {
                Section("画质") {
                    ForEach(session.qualities) { item in
                        Button { session.choose(item) } label: { if item == session.quality { Label(item.name, systemImage: Icon.check.rawValue) } else { Text(item.name) } }
                    }
                }
            }
            if session.sources.count > 1 {
                Section("线路") {
                    ForEach(Array(session.sources.enumerated()), id: \.offset) { index, source in
                        Button { session.chooseLine(index) } label: { if index == session.line { Label(source.line, systemImage: Icon.check.rawValue) } else { Text(source.line) } }
                    }
                }
            }
            if session.stats.width > 0 {
                Section("\(session.stats.width)×\(session.stats.height) · \(Int(session.stats.fps.rounded())) 帧 · \(String(format: "%.1f", session.stats.bitrate / 1e6)) Mbps · \(session.stats.behind.map { "延迟 " + String(format: "%.1f", $0) } ?? "缓冲 " + String(format: "%.1f", session.stats.buffer)) 秒") {}
            }
        } label: { pill(session.quality?.name ?? "画质") }
        .accessibilityLabel("画质和线路").accessibilityValue(session.quality?.name ?? "")
    }

    private var scaleMenu: some View {
        Menu { Picker("画面比例", selection: $preferences.options.scale) { ForEach(VideoScale.allCases) { Text($0.rawValue).tag($0) } } } label: { pill(preferences.options.scale.rawValue.replacingOccurrences(of: "屏幕", with: "")) }
        .accessibilityLabel("画面比例")
    }

    private func pill(_ text: String) -> some View {
        HStack(spacing: 5) { Text(text.spaced).lineLimit(1); Icon.choose.image.imageScale(.small).opacity(0.7) }
            .font(theme.small.weight(.semibold)).padding(.horizontal, 13).frame(minHeight: 44).contentShape(.capsule).floatingControls()
    }

    /// Who is on, dressed in the platform's colour and drawings, so that one look tells where this is.
    private var header: some View {
        let platform = session.key.platform, color = theme.color(platform)
        return HStack(spacing: 13) {
            Face(url: session.avatar, name: session.name, size: 48).padding(3).overlay { Circle().strokeBorder(color, lineWidth: 2.5) }
                .overlay(alignment: .bottomTrailing) { PlatformMark(platform: platform, height: 23, edged: true).offset(x: 4, y: 2) }
            VStack(alignment: .leading, spacing: 5) {
                Text((session.room?.title.isEmpty == false ? session.room!.title : session.name).spaced).font(theme.heading).lineLimit(2)
                HStack(spacing: 7) {
                    Text(platform.name.spaced).font(theme.small.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 2.5)
                        .background(color, in: .rect(cornerRadius: 6)).fixedSize()
                    Text([session.name, session.room?.category, session.room?.startedAt?.uptime].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ").spaced)
                        .font(theme.small).foregroundStyle(theme.quiet).lineLimit(1)
                    heat.font(theme.small).foregroundStyle(theme.quiet)
                }
            }
            Spacer(minLength: 0)
            followButton
        }
        .padding(.leading, theme.edge).padding(.trailing, 10).padding(.vertical, 11)
        .background { PlatformStrip(platform: platform) }
        .overlay(alignment: .bottom) { LinearGradient(colors: [color, color.opacity(0.25)], startPoint: .leading, endPoint: .trailing).frame(height: 2.5).allowsHitTesting(false) }
    }

    private var followButton: some View {
        let saved = RoomStore.shared.streamers.first { $0.id == session.streamer.id }
        return Button {
            if let saved { RoomStore.shared.toggleStar(saved) } else { RoomStore.shared.add(session.entry); Task { await RoomStore.shared.refresh() } }
        } label: {
            if let saved { (saved.favourite ? Icon.starFilled : .star).image.contentTransition(.symbolEffect(.replace)).font(.system(size: 23, weight: .semibold))
                .foregroundStyle(saved.favourite ? theme.star : theme.quiet).frame(width: 44, height: 44).contentShape(.rect) } else {
                Text("关注").font(theme.body.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 36).foregroundStyle(theme.onAccent).background(theme.accent, in: .capsule)
            }
        }
        .buttonStyle(PressStyle(scale: 0.88)).sensoryFeedback(.success, trigger: saved?.favourite ?? false) { _, now in now }.accessibilityLabel(saved == nil ? "关注" : saved?.favourite == true ? "移出最爱" : "加入最爱")
    }

    // MARK: acts

    /// A swipe to the left brings the chat in from the right, the other way sends it off.
    private func chat(_ open: Bool, full: Bool) {
        // Upright the chat is below the picture and always there.
        guard full, preferences.options.sideChat != open else { return }
        preferences.options.sideChat = open
    }

    private func close() {
        if !roomy { turn(false) }
        Stage.shared.leave()
    }

    private func touch() {
        controls = true
        hideTask?.cancel()
        guard session.phase == .playing, !UIAccessibility.isVoiceOverRunning else { return }
        #if DEBUG
        // `-hold YES` keeps the controls, so that a check cannot tap just as they leave.
        if UserDefaults.standard.bool(forKey: "hold") { return }
        #endif
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, !danmakuSheet { controls = false }
        }
    }

    private func hide() {
        hideTask?.cancel()
        controls = false
    }

    private func turn(_ wide: Bool) {
        if roomy { chosen = wide; return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: wide ? .landscape : .portrait)) { error in print("Rotation refused:", error.localizedDescription) }
    }
}

/// Controls come in from their own edge and leave the same way. A new tap turns the movement round wherever it is.
private struct LowPlay: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct Slide: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let shown: Bool
    let from: CGFloat
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown || still ? 0 : from).scaleEffect(shown || still || from != 0 ? 1 : 0.85)
    }
}

// UIKit's own recognizers: the pinch takes no part until there are two fingers, so it cannot compete with dragging the player away.
private struct Tap: UIGestureRecognizerRepresentable {
    /// With the place in the window. The window is always named: without one, a phone held sideways gives places that have not turned with it.
    let act: (CGPoint) -> Void
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer { UITapGestureRecognizer() }
    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) { if recognizer.state == .ended { act(recognizer.location(in: recognizer.view?.window)) } }
}

/// A sideways swipe with one finger, answered while the finger is still moving. True is to the left.
private struct Across: UIGestureRecognizerRepresentable {
    let act: (Bool) -> Void
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var done = false
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        /// Text fields and rows that scroll sideways keep the swipe for themselves, and the left edge is for leaving.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.location(in: touch.window).x < 30 { return false }
            var view = touch.view
            while let now = view, now !== recognizer.view {
                if now is UITextField || now is UITextView { return false }
                if let row = now as? UIScrollView, row.contentSize.width > row.bounds.width + 1 { return false }
                view = now.superview
            }
            return true
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .began { context.coordinator.done = false }
        guard recognizer.state == .changed || recognizer.state == .ended, !context.coordinator.done else { return }
        let moved = recognizer.translation(in: recognizer.view?.window)
        guard abs(moved.x) > 56, abs(moved.x) > abs(moved.y) * 1.8 else { return }
        context.coordinator.done = true
        act(moved.x < 0)
    }
}

private struct Pinch: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    let ended: (CGFloat) -> Void
    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer { UIPinchGestureRecognizer() }
    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: changed(recognizer.scale)
        case .ended: ended(recognizer.scale)
        case .cancelled, .failed: ended(1)
        default: break
        }
    }
}

/// How far the picture is behind live, where the platform says when it was taken, and otherwise what is waiting to be shown.
/// With several seconds to spare a touch takes the viewer to live.
private struct DelayMark: View {
    enum Words: CaseIterable { case all, number, least }
    @Environment(\.theme) private var theme
    let session: WatchSession
    var words = Words.all

    var body: some View {
        let stats = session.stats
        if session.phase == .playing, !session.recorded, stats.width > 0, stats.buffer > 0 {
            let seconds = stats.behind ?? stats.buffer, name = stats.behind == nil ? "缓冲" : "延迟"
            let far = stats.spare > 3
            let mark = HStack(spacing: 4) {
                if words != .least || !far { Text("\(words == .all ? name + " " : "")\(seconds, format: .number.precision(.fractionLength(1))) 秒").contentTransition(.numericText()) }
                if far { Icon.live.image.imageScale(.small); Text("追直播") } else if stats.rate > 1.001 { Icon.catching.image.imageScale(.small).transition(.opacity) }
            }
            .font(theme.number).lineLimit(1).fixedSize()
            Group {
                if far {
                    Button { session.catchUp() } label: { mark.foregroundStyle(.orange).padding(.vertical, 4).contentShape(.rect) }
                        .buttonStyle(PressStyle()).accessibilityLabel("\(name) \(Int(seconds.rounded())) 秒，追到最新直播")
                } else {
                    mark.opacity(0.9).accessibilityElement(children: .ignore).accessibilityLabel("\(name) \(seconds.formatted(.number.precision(.fractionLength(1)))) 秒").accessibilityValue(stats.rate > 1.001 ? "正在追直播" : "")
                }
            }
            .animation(.easeOut(duration: 0.25), value: far)
        }
    }
}

/// Appears only when the wait is long enough to notice.
private struct Late<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var shown = false
    var body: some View {
        ZStack { if shown { content.transition(.opacity) } }
            .task { try? await Task.sleep(for: .milliseconds(500)); withAnimation(.easeOut(duration: 0.2)) { shown = true } }
    }
}

/// Stops whatever plays after a while, in one room or in several.
struct SleepMenu: View {
    @Environment(\.theme) private var theme
    /// Shows what is left. Without room for that the menu tells when it ends.
    var counts = true
    private let stage = Stage.shared

    var body: some View {
        let end = stage.sleepAt, shown = counts ? end : nil
        Menu {
            Section(end.map { "\($0.formatted(date: .omitted, time: .shortened)) 关闭" } ?? "定时关闭") {
                ForEach([15, 30, 60, 90], id: \.self) { minutes in Button("\(minutes) 分钟后") { stage.sleep(after: Double(minutes)) } }
                if end != nil { Button("取消定时", role: .destructive) { stage.sleep(after: nil) } }
            }
        } label: {
            HStack(spacing: 3) {
                Icon.sleep.image.font(.system(size: 17, weight: .semibold)).foregroundStyle(end != nil && shown == nil ? AnyShapeStyle(theme.live) : AnyShapeStyle(.foreground))
                if let shown { Text(shown, style: .timer).font(theme.number).fixedSize() }
            }
            .padding(.horizontal, shown == nil ? 0 : 12).frame(minWidth: 44, minHeight: 44)
        }
        .floatingControls().accessibilityLabel("定时关闭").accessibilityValue(end.map { "\($0.formatted(date: .omitted, time: .shortened)) 关闭" } ?? "")
    }
}
