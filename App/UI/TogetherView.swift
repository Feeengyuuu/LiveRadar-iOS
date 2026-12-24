import RadarKit
import SwiftUI

/// Several rooms at once, each with its own comments and its own sound switch. The chat is that of the one that was picked.
struct TogetherView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let stage: Stage
    /// The look of the rest of the app.
    let around: ColorScheme
    @Bindable private var preferences = Preferences.shared
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var roomy = false
    /// The edge of the picked one is lit. It shows what a touch did, and then leaves the pictures alone.
    @State private var lit = true
    private struct Cue: Equatable { let room: String?, controls: Bool }

    var body: some View {
        // Over the whole screen, like the player for one room.
        GeometryReader { outer in GeometryReader { box in
            let size = box.size, edge = outer.safeAreaInsets, broad = size.width > size.height * 1.15
            let plan = plan(size, edge, box.fold, wide: broad), places = plan.places, wide = broad || plan.table
            // On a table they lie below the bend and cover nothing.
            let shown = controls || !wide || plan.table
            ZStack(alignment: .topLeading) {
                (wide ? theme.stage : theme.background).contentShape(.rect).onTapGesture(perform: toggle)
                ForEach(Array(stage.rooms.enumerated()), id: \.element.streamer.id) { index, room in
                    if places.indices.contains(index) {
                        let place = places[index]
                        Tile(room: room, chief: room === stage.session, lit: lit, controls: shown) { if room.phase == .paused { stage.rooms.forEach { $0.resume() } } else if room === stage.session { toggle() } else { stage.choose(room); touch() } }
                            .frame(width: place.width, height: place.height)
                            .position(x: place.midX, y: place.midY)
                    }
                }
                if let session = stage.session, let chat = plan.chat {
                    VStack(spacing: 0) {
                        speaker(session, dark: wide)
                        ChatPanel(session: session, overVideo: wide).id(session.streamer.id)
                    }
                    .background(wide ? theme.onStage.opacity(0.09) : theme.background).clipShape(.rect(cornerRadius: wide ? theme.panelRadius : 0))
                    .frame(width: chat.width, height: chat.height).offset(x: chat.minX, y: chat.minY)
                    .transition(.opacity)
                }
                bar(wide: wide)
                    .frame(width: plan.bar.width).offset(x: plan.bar.minX, y: plan.bar.minY)
                    .foregroundStyle(wide ? theme.onStage : theme.text).environment(\.colorScheme, wide ? .dark : around)
                    .opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown)
            }
            .animation(still ? nil : .spring(duration: 0.38, bounce: 0.12), value: places)
            .animation(still ? nil : .easeOut(duration: 0.2), value: controls)
            .task(id: Cue(room: stage.session?.streamer.id, controls: controls)) {
                withAnimation(.easeOut(duration: controls ? 0.15 : 0.5)) { lit = controls }
                guard controls else { return }
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.6)) { lit = false } }
            }
            .onChange(of: preferences.options.captions) { stage.rooms.forEach { $0.follow() } }
            .onChange(of: size, initial: true) { roomy = min(size.width, size.height) > max(size.width, size.height) * 0.6 }
            .statusBarHidden(wide && !plan.table).persistentSystemOverlays(wide && !controls ? .hidden : .automatic)
            .preferredColorScheme(wide ? .dark : around)
        }
        .edgeBack(close)
        .ignoresSafeArea() }
        .airy()
        .interactiveDismissDisabled()
        .onAppear(perform: touch)
        .onDisappear { hideTask?.cancel() }
        .joining(inside: true)
    }

    private struct Plan { var places: [CGRect], chat: CGRect?, bar: CGRect, table = false }

    /// Where everything goes. Nothing lies across the bend of a phone that is half open.
    private func plan(_ size: CGSize, _ edge: EdgeInsets, _ fold: CGRect?, wide: Bool) -> Plan {
        let chat = stage.session?.key.platform.hasChat == true && preferences.options.sideChat, count = stage.rooms.count
        let main = preferences.options.mosaic == .main ? stage.rooms.firstIndex { $0 === stage.session } : nil
        let left = edge.leading, right = size.width - edge.trailing, width = right - left, end = size.height - edge.bottom
        if let fold, fold.lies {
            // The pictures stand, and what is touched lies: the buttons, then the chat or more pictures.
            let below = fold.maxY + 60
            let upper = CGRect(x: left, y: edge.top, width: width, height: fold.minY - edge.top), lower = CGRect(x: left, y: below, width: width, height: max(0, end - below))
            return Plan(places: Mosaic.places(count, main: main, on: chat ? [upper] : [upper, lower]), chat: chat ? lower.insetBy(dx: 8, dy: 0) : nil,
                        bar: CGRect(x: left + 12, y: fold.maxY + 8, width: width - 24, height: 44), table: true)
        }
        if let fold, fold.stands {
            let one = CGRect(x: left, y: 0, width: fold.minX - left, height: size.height), two = CGRect(x: fold.maxX, y: 0, width: right - fold.maxX, height: size.height)
            let top = max(8, edge.top)
            return Plan(places: Mosaic.places(count, main: main, on: chat ? [one] : [one, two]), chat: chat ? CGRect(x: two.minX + 6, y: top, width: two.width - 12, height: size.height - top - max(8, edge.bottom)) : nil,
                        bar: CGRect(x: left + 12, y: edge.top + 6, width: (chat ? one.width : width) - 24, height: 44))
        }
        let side = wide && chat && size.width > 640, panel = min(340, max(230, size.width * 0.28)), top = edge.top + (wide ? 0 : 56), height = size.height - top - (wide ? 0 : edge.bottom)
        let area = CGSize(width: width - (side ? panel + 12 : 0), height: chat && !wide ? height * 0.62 : height)
        let places = Mosaic.places(count, main: main, in: area), used = places.map(\.maxY).max() ?? 0
        // Below the pictures there is the chat, or as much black as above them.
        let drop = top + (chat && !wide ? 0 : (area.height - used) / 2), under = drop + used + 6
        let box: CGRect? = side ? CGRect(x: right - panel - 6, y: max(8, edge.top), width: panel, height: size.height - max(8, edge.top) - max(8, edge.bottom))
            : chat && !wide ? CGRect(x: left, y: under, width: width, height: max(0, end - under)) : nil
        return Plan(places: places.map { $0.offsetBy(dx: left, dy: drop) }, chat: box, bar: CGRect(x: left + 12, y: edge.top + 6, width: width - 24 - (side ? panel + 6 : 0), height: 44))
    }

    private func bar(wide: Bool) -> some View {
        // On a narrow screen the buttons need the room of the words.
        ViewThatFits(in: .horizontal) { row(wide: wide, words: true); row(wide: wide, words: false) }.frame(height: 44)
    }

    private func row(wide: Bool, words: Bool) -> some View {
        HStack(spacing: 6) {
            round(.back, "返回", close)
            if words { Text("同屏 \(stage.rooms.count)").font(theme.heading).lineLimit(1).fixedSize().shadow(color: .black.opacity(wide ? 0.6 : 0), radius: 3) }
            Spacer(minLength: 0)
            round(.add, "增减直播间") { stage.pick() }
            round(preferences.options.mosaic == .main ? .even : .together, preferences.options.mosaic == .main ? "平分画面" : "一大几小") { preferences.options.mosaic = preferences.options.mosaic == .main ? .even : .main; touch() }
            round(preferences.options.danmaku.on ? .danmakuOn : .danmakuOff, preferences.options.danmaku.on ? "关闭弹幕" : "打开弹幕") { preferences.options.danmaku.on.toggle(); touch() }
            if let session = stage.session {
                CaptionMenu(session: session) {
                    (preferences.options.captions.on ? Icon.captionsOn : .captionsOff).image.contentTransition(.symbolEffect(.replace)).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(PressStyle(scale: 0.88)).floatingControls()
            }
            SleepMenu(counts: words)
            if stage.session?.key.platform.hasChat == true { round(.sideChat, preferences.options.sideChat ? "收起聊天" : "显示聊天") { preferences.options.sideChat.toggle(); touch() } }
        }
    }

    /// Whose chat this is.
    private func speaker(_ session: WatchSession, dark: Bool) -> some View {
        HStack(spacing: 9) {
            Face(url: session.avatar, name: session.name, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name.spaced).font(theme.body.weight(.semibold)).lineLimit(1)
                if let title = session.room?.title, !title.isEmpty { Text(title.spaced).font(theme.small).opacity(0.7).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Button { stage.single() } label: { Text("单独看").font(theme.small.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 32).background(.fill.tertiary, in: .capsule).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(PressStyle())
        }
        .foregroundStyle(dark ? theme.onStage : theme.text).padding(.horizontal, 12).padding(.vertical, 2)
        .environment(\.colorScheme, dark ? .dark : around)
    }

    private func round(_ icon: Icon, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            icon.image.contentTransition(.symbolEffect(.replace)).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.88)).floatingControls().accessibilityLabel(name)
    }

    private func close() {
        if !roomy, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { print("Rotation refused:", $0.localizedDescription) }
        }
        stage.leave()
    }

    private func toggle() { if controls { hideTask?.cancel(); controls = false } else { touch() } }

    private func touch() {
        controls = true
        hideTask?.cancel()
        guard !UIAccessibility.isVoiceOverRunning else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "hold") { return }
        #endif
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, stage.picking == nil { controls = false }
        }
    }
}

/// One of the pictures. A touch picks it.
private struct Tile: View {
    @Environment(\.theme) private var theme
    let room: WatchSession
    let chief: Bool
    let lit: Bool
    let controls: Bool
    let act: () -> Void

    var body: some View {
        GeometryReader { box in
            let width = box.size.width
            ZStack {
                theme.stage
                if room.stats.width == 0 { RemoteImage(url: room.room?.cover, pixels: 700).overlay(.black.opacity(0.4)) }
                VideoSurface(session: room, surfaceID: room.surfaceID, scale: .fit, danmaku: danmaku(width), topInset: 0, shape: CGSize(width: room.stats.width, height: room.stats.height)).allowsHitTesting(false)
                state
            }
            .frame(width: width, height: box.size.height).clipShape(.rect(cornerRadius: 10)).contentShape(.rect)
            .onTapGesture(perform: act)
            .accessibilityElement().accessibilityLabel(room.name).accessibilityHint(chief ? "" : "聊天栏换成这个直播间").accessibilityAddTraits(chief ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("tile")
            .overlay(alignment: .bottom) { captions(width).padding(.horizontal, 6).padding(.bottom, 42) }
            .overlay(alignment: .bottom) {
                HStack(spacing: 0) {
                    Button { room.loud.toggle() } label: {
                        (room.loud ? Icon.sound : .silent).image.contentTransition(.symbolEffect(.replace)).font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28)
                            .foregroundStyle(room.loud ? .black : theme.onStage).background(room.loud ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.55)), in: .circle).frame(width: 40, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle(scale: 0.88)).sensoryFeedback(.selection, trigger: room.loud).accessibilityLabel(room.loud ? "关闭\(room.name)的声音" : "打开\(room.name)的声音").accessibilityIdentifier("sound")
                    HStack(spacing: 5) {
                        PlatformMark(platform: room.key.platform, height: 14, night: true)
                        Text(room.name.spaced).font((width > 170 ? theme.small : theme.tiny).weight(.semibold)).lineLimit(1)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55), in: .capsule).allowsHitTesting(false).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    // A small one has no room for it. Picked, it is large.
                    if controls, width > 170 { TileMenu(room: room).transition(.opacity) }
                }
                .frame(height: 44)
            }
            .overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.14), lineWidth: 1)
                    RoundedRectangle(cornerRadius: 10).strokeBorder(theme.color(room.key.platform), lineWidth: 2.5).opacity(chief && lit ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
        }
        .foregroundStyle(theme.onStage).environment(\.colorScheme, .dark)
    }

    /// Above the name. A small picture has room for the newest words of one language.
    @ViewBuilder private func captions(_ width: CGFloat) -> some View {
        let options = Preferences.shared.options.captions
        if options.on, room.captioned, room.phase == .playing || room.phase == .stalled {
            if room.watched {
                let brief = width < 340
                CaptionView(captions: room.captions, size: brief ? max(10.5, options.size * width / 440) : min(options.size, options.size * width / 480), brief: brief)
            } else if controls {
                // The system listens to no more; the settings say so.
                Text("点一下看字幕").font(theme.tiny).multilineTextAlignment(.center).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6), in: .rect(cornerRadius: 6)).allowsHitTesting(false)
            }
        }
    }

    /// As large as fits the picture.
    private func danmaku(_ width: CGFloat) -> DanmakuOptions {
        var options = Preferences.shared.options.danmaku
        options.size = max(11, min(options.size, options.size * width / 640))
        return options
    }

    @ViewBuilder private var state: some View {
        switch room.phase {
        case .loading, .stalled, .retrying: ProgressView().tint(theme.onStage)
        case .paused: Icon.play.image.font(.system(size: 24, weight: .semibold)).padding(16).background(.black.opacity(0.5), in: .circle)
        case .waiting: note("没有网络")
        case .offline: note("主播下播了")
        case .failed(let why): note(why)
        case .playing: EmptyView()
        }
    }
    private func note(_ text: String) -> some View { Text(text).font(theme.small.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center).padding(8).background(theme.scrim, in: .rect(cornerRadius: 10)).padding(8) }
}

/// A view of its own: the picture's numbers change every second, and a menu that is made anew under the finger loses the touch.
private struct TileMenu: View {
    let room: WatchSession

    var body: some View {
        Menu {
            Button("只听这个", systemImage: Icon.sound.rawValue) { Stage.shared.choose(room); Stage.shared.rooms.forEach { $0.loud = $0 === room } }
            Button("单独看", systemImage: Icon.fullscreen.rawValue) { Stage.shared.choose(room); Stage.shared.single() }
            Button("重新载入", systemImage: Icon.refresh.rawValue) { room.reload() }
            if room.qualities.count > 1 {
                Menu("画质", systemImage: Icon.quality.rawValue) {
                    ForEach(room.qualities) { item in
                        Button { room.choose(item) } label: { if item == room.quality { Label(item.name, systemImage: Icon.check.rawValue) } else { Text(item.name) } }
                    }
                }
            }
            if Preferences.shared.options.captions.on {
                Toggle("显示这里的字幕", systemImage: Icon.captionsOn.rawValue, isOn: Binding { room.captioned } set: { room.captioned = $0 })
                LanguagePicker(session: room)
            }
            Button("移出同屏", systemImage: Icon.close.rawValue, role: .destructive) { Stage.shared.remove(room) }
        } label: {
            Icon.more.image.font(.system(size: 13, weight: .bold)).frame(width: 28, height: 28).background(.black.opacity(0.55), in: .circle).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("\(room.name)的更多操作")
    }
}

/// Who is to be watched at once.
private struct JoinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State var chosen: [Streamer]
    let done: ([Streamer]) -> Void
    /// Those it began with come first, followed or not.
    @State private var first: [Streamer] = []
    private let store = RoomStore.shared
    /// The rooms of the match that is on.
    private let pool = Stage.shared.pool
    private var count: some View { Text("最多 \(Mosaic.most) 个，已选 \(chosen.count) 个") }

    var body: some View {
        let match = pool.map(\.streamer).filter { one in !first.contains { $0.id == one.id } }
        let others = store.live.filter { one in one.key?.platform.joins == true && !(first + match).contains { $0.id == one.id } }
        NavigationStack {
            List {
                if !first.isEmpty { Section { ForEach(first) { row($0) } } header: { count } } else if !match.isEmpty { Section {} header: { count } }
                if !match.isEmpty { Section("这场比赛") { ForEach(match) { row($0) } } }
                Section {
                    ForEach(others) { row($0) }
                    if first.isEmpty, match.isEmpty, others.isEmpty { Text(store.refreshing ? "正在查询谁在播" : "关注的主播里，现在没有能同屏的直播").foregroundStyle(theme.quiet) }
                } header: { if !first.isEmpty || !match.isEmpty { Text("关注的主播") } else { count } } footer: {
                    Text("每个画面都有自己的弹幕、字幕和声音开关，可以同时听几个。点一个画面，聊天栏就换成它的。同时播几个更费流量和电，后加入的直播间会自动降一点画质。YouTube 和只能用官方网页播放的平台不能加入。")
                }
            }
            .navigationTitle("同屏观看").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("开始") { done(chosen); dismiss() }.disabled(chosen.count < 2) }
            }
        }
        .onAppear { if first.isEmpty { first = chosen } }
    }

    private func row(_ one: Streamer) -> some View {
        let on = chosen.contains { $0.id == one.id }, full = !on && chosen.count >= Mosaic.most, room = store.status[one.id] ?? pool.first { $0.streamer.id == one.id }
        return Button { if on { chosen.removeAll { $0.id == one.id } } else if !full { chosen.append(one) } } label: {
            HStack(spacing: 12) {
                Face(url: one.avatar ?? room?.avatar, name: one.name, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(one.name.spaced).font(theme.body.weight(.semibold)).lineLimit(1); if let platform = one.key?.platform { PlatformMark(platform: platform, height: 16) } }
                    Text((room?.title ?? "").spaced).font(theme.small).foregroundStyle(theme.quiet).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(on ? theme.live : theme.quiet).contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(theme.text).contentShape(.rect).opacity(full ? 0.4 : 1)
        }
        .buttonStyle(.plain).disabled(full).accessibilityIdentifier("join").accessibilityLabel(one.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Joining: ViewModifier {
    /// The player covers the page, so each of them asks for itself.
    let inside: Bool
    @State private var stage = Stage.shared
    @State private var chosen: [Streamer]?
    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding { stage.picking != nil && stage.showing == inside } set: { if !$0 { stage.picking = nil } }, onDismiss: {
            // Only now, because the page this was asked on may be replaced.
            if let chosen { self.chosen = nil; stage.together(chosen) }
        }) { JoinView(chosen: stage.picking ?? []) { chosen = $0 } }
    }
}
extension View { func joining(inside: Bool) -> some View { modifier(Joining(inside: inside)) } }
