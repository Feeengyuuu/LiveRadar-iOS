import RadarKit
import SwiftUI

/// Everyone who is followed, on one page. In every part of it the favourites come first.
struct LiveWallView: View {
    @Environment(\.theme) private var theme
    private let store = RoomStore.shared, preferences = Preferences.shared
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var platform: Platform?
    @State private var adding = false
    @State private var search = ""
    /// Unless there is plenty of room, the field takes the place of the platforms while it is in use.
    @State private var searching = false
    @State private var slide = SideShift()
    /// Leads to the suggestions.
    let suggest: () -> Void

    private func shown(_ list: [Streamer]) -> [Streamer] {
        list.filter { one in
            (platform == nil || one.key?.platform == platform)
                && (search.isEmpty || one.name.localizedCaseInsensitiveContains(search) || one.roomId.localizedCaseInsensitiveContains(search))
        }
    }

    /// All of them, then every platform someone is followed on.
    private var stops: [Platform?] { [nil] + Platform.allCases.filter { one in store.streamers.contains { $0.platform == one.rawValue } } }

    var body: some View {
        // Without a part of their own, rooms with a recording stand among those who are away, so that nobody goes missing.
        let apart = preferences.options.showReplays, live = few(shown(store.live)), replays = apart ? shown(store.replays) : []
        let offline = shown(apart ? store.offline : store.away)
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 34) {
                    WallHead(stops: stops, platform: $platform, search: $search, searching: $searching).padding(.bottom, -18)
                    Group {
                        if !store.failed.isEmpty { trouble }
                        if store.streamers.isEmpty { welcome } else if !live.isEmpty || search.isEmpty {
                            Zone(.live, after: replays.isEmpty ? Trace.rest.color : Trace.replay.color, gap: 34) {
                                ComicHeading("正在直播", "dot.radiowaves.left.and.right", live.count, .orange)
                                if live.isEmpty { empty } else { Cards(list: live) }
                            }
                        }
                        if !replays.isEmpty {
                            Zone(.replay, before: live.isEmpty && !search.isEmpty ? nil : Trace.live.color, after: Trace.rest.color, gap: 34) {
                                ComicHeading("回放", "play.circle", replays.count, Comic.purple)
                                Cards(list: replays)
                            }
                        }
                        if !offline.isEmpty {
                            Zone(.rest, before: replays.isEmpty ? Trace.live.color : Trace.replay.color, gap: 34) {
                                ComicHeading("未开播", "moon.fill", offline.count, Comic.blue)
                                SmallGrid(list: offline)
                            }
                        }
                    }
                    .slides(slide)
                }
                .padding(.horizontal, theme.edge).padding(.top, 6).padding(.bottom, theme.edge)
                .id(0).animation(still ? nil : .snappy(duration: 0.35), value: (live + replays + offline).map { $0.id + ($0.favourite ? "*" : "") })
            }
            .modifier(WallTurns(slide: slide, stops: stops, searching: searching, platform: $platform))
            // Every platform begins at its top, where the row shows which one it is. A `ScrollPosition` would hold the page to the part in sight whenever the list changes.
            .onChange(of: platform) { reader.scrollTo(0, anchor: .top) }
        }
        .measuresCards()
        .background { Rings().ignoresSafeArea() }
        .overlay { if !search.isEmpty, live.isEmpty, replays.isEmpty, offline.isEmpty { ContentUnavailableView.search(text: search) } }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("直播").branded(live: !store.live.isEmpty)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await store.refresh() } } label: { if store.refreshing { ProgressView() } else { Icon.refresh.image } }
                    .disabled(store.refreshing).accessibilityLabel("刷新").keyboardShortcut("r")
            }
            ToolbarItem(placement: .topBarTrailing) { Button { Stage.shared.pick() } label: { Icon.together.image }.accessibilityLabel("同屏观看") }
            ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Icon.add.image }.accessibilityLabel("添加主播") }
        }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $adding) { AddStreamerView() }
    }

    private func few(_ list: [Streamer]) -> [Streamer] {
        #if DEBUG
        // `-few 2` shows the page as it is when only two are live.
        let count = UserDefaults.standard.integer(forKey: "few")
        if count > 0 { return Array(list.prefix(count)) }
        #endif
        return list
    }

    private var trouble: some View {
        let names = store.streamers.filter { store.failed[$0.id] != nil }.map(\.name)
        let why = store.streamers.lazy.compactMap { store.failed[$0.id] }.first ?? ""
        return HStack(spacing: 10) {
            Label("\(names.prefix(3).joined(separator: "、"))\(names.count > 3 ? " 等 \(names.count) 位" : "")：这次没联系上平台，不知道是否开播，先显示上一次的结果。\(why)", systemImage: Icon.warning.rawValue)
            Spacer(minLength: 0)
            Button("重试") { Task { await store.refresh() } }.font(theme.small.weight(.semibold)).foregroundStyle(theme.text).frame(minHeight: 40).disabled(store.refreshing)
        }
        .font(theme.small).foregroundStyle(theme.quiet)
    }

    /// The first thing on a new phone.
    private var welcome: some View {
        VStack(spacing: 22) {
            Image("Galaxy").resizable().interpolation(.high).scaledToFit().frame(maxWidth: 300).accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("把喜欢的主播放到一起").font(.system(size: 24, weight: .black)).accessibilityAddTraits(.isHeader)
                Text("关注后，谁开播了一打开就能看到。").font(theme.body).foregroundStyle(theme.quiet)
            }
            VStack(spacing: 10) {
                Button(action: suggest) { Text("看看谁在播").font(theme.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(theme.onAccent).background(theme.accent, in: .capsule).contentShape(.capsule) }
                Button { adding = true } label: { Text("按名字或链接添加").font(theme.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(theme.text).background(theme.card, in: .capsule).contentShape(.capsule) }
            }
            .buttonStyle(PressStyle()).frame(maxWidth: 340)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 24)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(store.refreshing || store.refreshedAt == nil ? "正在查询" : "现在没有人开播", systemImage: Icon.offline.rawValue)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }
}

/// Swiping sideways goes from platform to platform, in the order they have at the top.
private struct WallTurns: ViewModifier {
    @Environment(\.cardRoom) private var room
    let slide: SideShift, stops: [Platform?], searching: Bool
    @Binding var platform: Platform?

    func body(content: Content) -> some View {
        let at = stops.firstIndex(of: platform) ?? 0
        // While the field has taken the place of the platforms, nothing would show which one is chosen.
        let shown = room == .wide || !searching
        content.turns(slide, back: shown && at > 0, on: shown && at + 1 < stops.count) { platform = stops[at + $0] }
    }
}

/// Name, platforms and search in one line.
private struct WallHead: View {
    @Environment(\.theme) private var theme
    @Environment(\.cardRoom) private var room
    @Environment(\.accessibilityReduceMotion) private var still
    let stops: [Platform?]
    @Binding var platform: Platform?
    @Binding var search: String
    @Binding var searching: Bool
    @State private var opening = false
    private let store = RoomStore.shared

    var body: some View {
        HStack(spacing: 8) {
            WideBrand(live: !store.live.isEmpty)
            if room == .wide {
                filters
                SearchPill(text: $search).frame(width: 220)
            } else if searching {
                SearchPill(text: $search, opening: $opening) { search = ""; searching = false }.transition(.opacity)
            } else {
                Button { platform = nil; opening = true; searching = true } label: {
                    Icon.search.image.font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40).foregroundStyle(theme.text).background(theme.card, in: .circle).contentShape(.circle)
                }
                .buttonStyle(PressStyle()).accessibilityLabel("搜索")
                filters.padding(.trailing, -theme.edge).transition(.opacity)
            }
        }
        .frame(minHeight: 40).animation(still ? nil : .snappy(duration: 0.25), value: searching)
        // Turned or unfolded while searching: the field is there either way.
        .onChange(of: room) { searching = !search.isEmpty }
    }

    private var filters: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(stops, id: \.self) { item in chip(item?.name ?? "全部", item, item == nil ? store.live.count : store.live.count { $0.key?.platform == item }).id(item) }
                }
            }
            .scrollIndicators(.hidden)
            // The chosen one may be out of sight after a swipe.
            .onChange(of: platform) { withAnimation(still ? nil : .snappy(duration: 0.3)) { reader.scrollTo(platform, anchor: .center) } }
            .onAppear { if platform != nil { reader.scrollTo(platform, anchor: .center) } }
        }
    }

    private func chip(_ name: String, _ item: Platform?, _ count: Int) -> some View {
        let on = platform == item
        return Button { platform = item } label: {
            HStack(spacing: 5) {
                if let item { PlatformMark(platform: item, height: 20, flipped: on) }
                Text(name)
                if count > 0 { Text("\(count)").font(theme.number).opacity(0.7) }
            }
            .font(theme.body.weight(on ? .semibold : .regular))
            .padding(.horizontal, 13).frame(minHeight: 40)
            .foregroundStyle(on ? theme.onAccent : theme.text)
            .background(on ? theme.accent : theme.card, in: .capsule)
        }
        .buttonStyle(PressStyle()).sensoryFeedback(.selection, trigger: on) { _, now in now }.accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("platform")
    }
}

private struct Cards: View {
    @Environment(\.cardRoom) private var room
    let list: [Streamer]
    var body: some View { Rows(room: room) { ForEach(list) { @Sendable in RoomCard($0) } } }
}

/// "直播" or "回放" in the corner of a cover.
struct StateTag: View {
    @Environment(\.theme) private var theme
    var replay = false, tight = false
    var body: some View {
        HStack(spacing: tight ? 3 : 5) {
            if !replay { Circle().fill(.white).frame(width: tight ? 5 : 6, height: tight ? 5 : 6) }
            Text(replay ? "回放" : "直播")
        }
        .font((tight ? theme.tiny : theme.small).weight(.bold)).foregroundStyle(.white)
        .padding(.horizontal, tight ? 6 : 9).padding(.vertical, tight ? 3 : 5).background(replay ? theme.replay : theme.live, in: .capsule)
    }
}

/// Whether someone is a favourite, readable on any cover.
struct StarTag: View {
    @Environment(\.theme) private var theme
    let on: Bool
    var size: CGFloat = 30
    var body: some View {
        (on ? Icon.starFilled : .star).image.font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(on ? theme.star : .white)
            .contentTransition(.symbolEffect(.replace)).frame(width: size, height: size).background(.black.opacity(0.55), in: .circle)
    }
}

/// A room with something to watch. A favourite's card is drawn like a comic.
struct RoomCard: View {
    @Environment(\.cards) private var cards
    @Environment(\.theme) private var theme
    @Environment(\.cardRoom) private var space
    let streamer: Streamer
    /// Set for someone who is only suggested. The card then offers to follow them.
    let suggested: RoomStatus?
    /// SwiftUI makes the rows of lazy lists on its own thread while something is animating. A row that insists on the main thread stops the app.
    nonisolated init(_ streamer: Streamer, suggested: RoomStatus? = nil) { self.streamer = streamer; self.suggested = suggested }

    var body: some View {
        let store = RoomStore.shared, room = suggested ?? store.status[streamer.id], replay = room?.state == .replay, platform = streamer.key?.platform, star = streamer.favourite
        let color = star ? Comic.color(platform) : theme.color(platform), tight = space == .tight
        let place = (suggested == nil ? "wall" : "suggest") + streamer.id
        Button { Stage.shared.open(streamer, from: place) } label: {
            VStack(alignment: .leading, spacing: 0) {
                RemoteImage(url: room?.cover ?? streamer.avatar, pixels: 1000)
                    .aspectRatio(16 / 9, contentMode: .fit).saturation(star && replay ? 0 : 1)
                    .overlay(alignment: .topLeading) { StateTag(replay: replay, tight: tight).padding(tight ? 8 : 10) }
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 8) {
                            if let heat = room?.heat { Label(heat.brief, systemImage: Icon.heat.rawValue) }
                            Spacer(minLength: 0)
                            if let start = room?.startedAt { Label(start.uptime, systemImage: Icon.clock.rawValue) }
                        }
                        .font((tight ? theme.tiny.monospacedDigit() : theme.number).weight(.semibold)).labelStyle(TightLabel()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, tight ? 9 : 12).padding(.top, 24).padding(.bottom, tight ? 7 : 9)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                    }
                    .overlay(alignment: .bottom) { if star { color.frame(height: 3) } }
                    .clipped()
                    .card(place, in: cards)
                let small = space == .tight || space == .middle
                HStack(spacing: small ? 9 : 11) {
                    Face(url: streamer.avatar, name: streamer.name, size: small ? 36 : 44).overlay { Circle().stroke(color, lineWidth: 2) }
                        .overlay(alignment: .bottomTrailing) { if tight, let platform { PlatformMark(platform: platform, height: 18, edged: true, night: star).offset(x: 5, y: 3) } }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(streamer.name.spaced).font((tight ? theme.body : theme.heading).weight(star ? .heavy : .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        // Emoji make a line taller and no title leaves none, so the line is held open by both kinds of letters: all cards are equally tall.
                        Text("字🎮").hidden().frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .leading) { Text((room?.title ?? "").spaced) }.font(small ? theme.small : theme.body).foregroundStyle(star ? .white.opacity(0.72) : theme.quiet).lineLimit(1)
                    }
                    if !tight { if let platform { PlatformMark(platform: platform, height: small ? 21 : 27, night: star, widest: 1.45) } else { PlatformLogo(nil, size: small ? 22 : 30) } }
                }
                .foregroundStyle(star ? .white : theme.text)
                .padding(small ? 10 : 12).background { if !star { PlatformStrip(platform: platform, strength: replay ? 0.6 : 0.9) } }
            }
            .dressed(theme, platform, star: star, edge: replay ? Comic.yellow : color, strong: !replay)
        }
        .buttonStyle(PressStyle()).accessibilityIdentifier(suggested == nil ? "card" : "suggestion")
        .accessibilityLabel("\(streamer.name)，\(platform?.name ?? "")，\(replay ? "回放" : "直播中")\(star ? "，最爱" : "")，\(room?.title ?? "")")
        .contextMenu { if let suggested { SuggestMenu(streamer: streamer, room: suggested) } else { StreamerMenu(streamer: streamer) } }
        .overlay(alignment: .topTrailing) {
            if let suggested {
                let followed = store.streamers.first { $0.id == streamer.id }
                Button { if let followed { store.leaving = followed } else { store.add(streamer, suggested) } } label: { FollowTag(on: followed != nil, size: tight ? 27 : 30).padding(tight ? 7 : 10).contentShape(.rect) }
                    .buttonStyle(PressStyle()).sensoryFeedback(.success, trigger: followed != nil) { _, now in now }.padding(.trailing, 5)
                    .accessibilityLabel(followed != nil ? "已关注\(streamer.name)" : "关注\(streamer.name)").accessibilityIdentifier("follow")
            } else { Button { store.toggleStar(streamer) } label: { StarTag(on: star, size: tight ? 27 : 30).padding(tight ? 7 : 10).contentShape(.rect) }
                .buttonStyle(PressStyle()).sensoryFeedback(.selection, trigger: star).padding(.trailing, 5)
                .accessibilityLabel(star ? "移出最爱" : "加入最爱").accessibilityIdentifier("star")
            }
        }
    }
}

private extension View {
    @ViewBuilder func dressed(_ theme: Theme, _ platform: Platform?, star: Bool, edge: Color, strong: Bool) -> some View {
        if star { comic(edge, doodle: platform, width: strong ? 3 : 2) } else { framed(theme, platform, strong: strong).padding(.trailing, 5).padding(.bottom, 5) }
    }
    /// Every streamer is a card of its own, edged in the platform's colour. Live ones stand out.
    /// The room beside and below it is where a favourite has its shadow, so that both kinds are the same size.
    func framed(_ theme: Theme, _ platform: Platform?, strong: Bool) -> some View {
        background(theme.card).clipShape(.rect(cornerRadius: theme.cardRadius))
            .overlay { RoundedRectangle(cornerRadius: theme.cardRadius).strokeBorder(theme.color(platform).opacity(strong ? 0.95 : 0.4), lineWidth: strong ? 2 : 1) }
            .shadow(color: strong ? theme.color(platform).opacity(0.22) : .clear, radius: 9, y: 3)
            .contentShape(.rect(cornerRadius: theme.cardRadius)).contentShape(.contextMenuPreview, .rect(cornerRadius: theme.cardRadius))
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}

struct Face: View {
    let url: URL?
    let name: String
    let size: CGFloat
    var body: some View {
        RemoteImage(url: url, pixels: Int(size * 3))
            .overlay { if url == nil { Text(name.prefix(1).uppercased()).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.secondary) } }
            .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
    }
}

/// The small card, for everyone who is followed. Its edge is stronger while the room is live.
struct SmallCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.cardRoom) private var space
    let streamer: Streamer
    nonisolated init(_ streamer: Streamer) { self.streamer = streamer }
    var body: some View {
        let store = RoomStore.shared, platform = streamer.key?.platform, star = streamer.favourite, replay = store.state(streamer) == .replay, live = store.state(streamer) == .live
        let words = if platform == nil { "暂不支持" } else if store.missing.contains(streamer.id) { "找不到直播间" } else if store.failed[streamer.id] != nil { "没查到状态" } else if live { "直播中" } else if replay { "回放" } else { "未开播" }
        Button { Stage.shared.open(streamer) } label: {
            let tight = space == .tight
            HStack(spacing: tight ? 11 : 9) {
                Face(url: streamer.avatar, name: streamer.name, size: space == .middle ? 38 : 42).saturation(live || replay ? 1 : 0.25).opacity(live || replay || star ? 1 : 0.85)
                    .overlay { if live { Circle().stroke(theme.live, lineWidth: 2) } }
                    .overlay(alignment: .topLeading) {
                        if star { Icon.starFilled.image.font(.system(size: 11)).foregroundStyle(theme.star).shadow(color: .black.opacity(0.35), radius: 1).offset(x: -3, y: -3) }
                    }
                    .overlay(alignment: .bottomTrailing) { if tight, let platform { PlatformMark(platform: platform, height: 18, edged: true, night: star).offset(x: 5, y: 2) } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(streamer.name.spaced).font(theme.body.weight(star ? .heavy : .semibold)).foregroundStyle(star ? .white : theme.text).lineLimit(1).minimumScaleFactor(0.8)
                    Text(words).font(theme.small.weight(live ? .semibold : .regular)).foregroundStyle(live ? theme.live : replay ? theme.replay : star ? .white.opacity(0.7) : theme.quiet).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !tight { if let platform { PlatformMark(platform: platform, height: 20, night: star, widest: 1.45) } else { PlatformLogo(nil, size: 20) } }
            }
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 57)
            .overlay(alignment: .leading) { if star { Comic.color(platform).frame(width: 5) } }
            .dressed(theme, platform, star: star, edge: Comic.color(platform), strong: live)
        }
        .buttonStyle(PressStyle()).disabled(streamer.key == nil).accessibilityIdentifier("small")
        .accessibilityLabel("\(streamer.name)，\(platform?.name ?? "未支持的平台")，\(words)\(star ? "，最爱" : "")")
        .contextMenu { StreamerMenu(streamer: streamer) }
    }
}

struct StreamerMenu: View {
    let streamer: Streamer
    var body: some View {
        Button(streamer.favourite ? "移出最爱" : "加入最爱", systemImage: streamer.favourite ? Icon.starFilled.rawValue : Icon.star.rawValue) { RoomStore.shared.toggleStar(streamer) }
        if streamer.key?.platform.joins == true, RoomStore.shared.state(streamer) == .live { Button("同屏观看", systemImage: Icon.together.rawValue) { Stage.shared.pick(adding: streamer) } }
        Button("取消关注", systemImage: Icon.trash.rawValue, role: .destructive) { RoomStore.shared.leaving = streamer }
    }
}
