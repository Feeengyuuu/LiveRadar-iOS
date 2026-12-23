import RadarKit
import SafariServices
import SwiftUI

/// The next matches, on top of the suggestions.
struct MatchStrip: View {
    @Environment(\.theme) private var theme
    private let store = MatchStore.shared

    var body: some View {
        let next = Array(store.next.prefix(12))
        if !next.isEmpty || store.loading || store.problem != nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    Icon.match.image.font(.system(size: 18, weight: .bold)).frame(width: 24)
                    Text("赛事").font(.system(size: 22, weight: .black)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    NavigationLink { MatchesView() } label: {
                        Label("搜索和全部", systemImage: Icon.search.rawValue).font(theme.body.weight(.semibold)).foregroundStyle(theme.text).padding(.horizontal, 14).frame(minHeight: 36).background(theme.card, in: .capsule)
                            .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(.horizontal, theme.edge)
                if next.isEmpty {
                    Group { if let problem = store.problem, !store.loading { Text("没有查到赛程：\(problem)") } else { HStack(spacing: 8) { ProgressView(); Text("正在查近期的比赛") } } }
                        .font(theme.body).foregroundStyle(theme.quiet).padding(.horizontal, theme.edge)
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: theme.gap) { ForEach(next) { MatchCard(match: $0).frame(width: 248) } }.scrollTargetLayout().padding(.horizontal, theme.edge)
                    }
                    .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }
}

/// Everything from a week ago to a month ahead, and the way to look for a team, a tournament or a game. Sports have a side of their own.
struct MatchesView: View {
    enum Part: String, CaseIterable { case next = "接下来", over = "已结束" }
    @Environment(\.theme) private var theme
    @State private var words = ""
    @State private var part = Part.next
    @State private var kind = Match.Kind.esports
    /// The only league to show.
    @State private var league: String?
    private let store = MatchStore.shared

    private struct Day: Identifiable { let id: Date, matches: [Match] }
    private var days: [Day] {
        let some = found.filter { ($0.state == .over) == (part == .over) && (kind == .esports || league == nil || $0.event == league) }
        let days = Dictionary(grouping: some) { Calendar.current.startOfDay(for: $0.start) }.map { Day(id: $0.key, matches: $0.value) }
        return days.sorted { part == .over ? $0.id > $1.id : $0.id < $1.id }
    }

    private var found: [Match] {
        let words = words.trimmingCharacters(in: .whitespaces)
        return kind == .esports ? store.found(words) : words.isEmpty ? store.sports : store.sports.filter { $0.fits(words) }
    }
    private var loading: Bool { kind == .esports ? store.loading : store.loadingSports }
    private var problem: String? { kind == .esports ? (store.all.isEmpty ? store.problem : nil) : (store.sports.isEmpty ? store.sportsProblem : nil) }
    private func refresh() async { if kind == .esports { await store.refresh() } else { await store.refreshSports() } }

    private var leagues: some View {
        let some = Sports.leagues.map(\.name).filter { name in store.sports.contains { $0.event == name } }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("全部", nil)
                ForEach(some, id: \.self) { chip($0, $0) }
            }
            .padding(.horizontal, theme.edge)
        }
        .scrollIndicators(.hidden).padding(.horizontal, -theme.edge)
    }

    private func chip(_ name: String, _ which: String?) -> some View {
        let on = league == which
        return Button { league = which } label: {
            Text(name).font(theme.body.weight(on ? .semibold : .regular)).padding(.horizontal, 15).frame(minHeight: 40)
                .foregroundStyle(on ? theme.onAccent : theme.text).background(on ? theme.accent : theme.card, in: .capsule)
        }
        .buttonStyle(PressStyle()).sensoryFeedback(.selection, trigger: on) { _, now in now }.accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        let days = days
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if kind == .sport, !store.sports.isEmpty { leagues.padding(.bottom, -8) }
                Picker("时间", selection: $part) { ForEach(Part.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                ForEach(days) { day in
                    VStack(alignment: .leading, spacing: theme.gap) {
                        Text(day.id.near).font(theme.heading).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: theme.gap)], spacing: theme.gap) { ForEach(day.matches) { MatchCard(match: $0) } }
                    }
                }
            }
            .padding(theme.edge)
        }
        .background(theme.background)
        .overlay {
            if days.isEmpty {
                if loading { ProgressView() } else if let problem {
                    ContentUnavailableView { Label("没有查到赛程", systemImage: Icon.match.rawValue) } description: { Text(problem) } actions: { Button("重试") { Task { await refresh() } } }
                } else if words.isEmpty { ContentUnavailableView(part == .over ? "最近没有结束的比赛" : "近期没有比赛", systemImage: Icon.match.rawValue) } else {
                    ContentUnavailableView { Label("没有找到“\(words)”", systemImage: Icon.search.rawValue) } description: { Text(kind == .esports ? "这里有最近一周到未来一个月的比赛。可以搜战队、赛事或游戏的名字。" : "这里有前三天到未来两周的比赛。可以搜球队或联赛，中文和英文名都行。") }
                }
            }
        }
        .navigationTitle("赛事").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("类别", selection: $kind) { Text("电竞").tag(Match.Kind.esports); Text("体育").tag(Match.Kind.sport) }.pickerStyle(.segmented).frame(width: 170)
            }
        }
        .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: kind == .esports ? "战队、赛事或游戏" : "球队或联赛")
        .refreshable { await refresh() }
        .task(id: kind) { if kind == .esports { await store.refreshIfOlder(than: 120) } else { await store.refreshSports(ifOlderThan: 120) } }
        .task(id: words) {
            guard kind == .esports, !words.isEmpty, (try? await Task.sleep(for: .seconds(0.4))) != nil else { return }
            await store.search(words.trimmingCharacters(in: .whitespaces))
        }
    }
}

struct MatchCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    let match: Match
    @State private var choosing = false
    @State private var chosen: Streamer?
    @State private var gathering = false
    @State private var reading = false
    private let store = MatchStore.shared

    /// Straight in when there is only one place, or while it is not on yet. Otherwise a choice.
    private func enter() {
        if match.kind == .sport { reading = match.page != nil } else if match.state == .live, store.others[match.id]?.isEmpty != true { choosing = true } else if let room = match.room { Stage.shared.open(Streamer(room, name: match.event)) }
    }

    var body: some View {
        Button(action: enter) {
            VStack(alignment: .leading, spacing: 10) {
                // The time has a line to itself: beside a long name it was cut short.
                when.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(match.event).fontWeight(.semibold).foregroundStyle(theme.text).layoutPriority(1)
                    if !match.stage.isEmpty { Text(match.stage).foregroundStyle(theme.quiet) }
                }
                .font(theme.small).lineLimit(1)
                if let home = match.home, let away = match.away {
                    side(home, against: away)
                    side(away, against: home)
                } else { Text(match.title).font(theme.heading).foregroundStyle(theme.text).lineLimit(2).frame(maxWidth: .infinity, minHeight: 62, alignment: .leading) }
                if match.kind == .sport { page } else if match.state != .over { door }
            }
            .padding(14).background(theme.card, in: .rect(cornerRadius: theme.cardRadius)).contentShape(.rect(cornerRadius: theme.cardRadius))
        }
        .buttonStyle(PressStyle()).disabled(match.kind == .sport ? match.page == nil : match.room == nil && match.state != .live)
        .task(id: match.state) { if match.kind == .esports, match.state == .live { await store.look(match) } }
        // The room opens once the list is gone, or it would come up behind it.
        .sheet(isPresented: $choosing, onDismiss: { if gathering { Stage.shared.gather(match) } else if let chosen { Stage.shared.open(chosen, of: match) }; chosen = nil; gathering = false }) { WhereView(match: match) { chosen = $0; choosing = false } gather: { gathering = true; choosing = false } }
        .sheet(isPresented: $reading) { if let page = match.page { SitePage(url: page).ignoresSafeArea() } }
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityIdentifier("match").accessibilityLabel(words)
        .accessibilityHint(match.kind == .sport ? "打开 ESPN 比赛页" : match.state == .live ? "选择在哪里看" : match.room == nil ? "没有直播间" : "打开直播间")
        // A button of its own on top of the card, in the place the card keeps free for it.
        .overlay(alignment: .bottomTrailing) {
            if several { Button { Stage.shared.gather(match) } label: { sideBySide.padding(.vertical, 7).padding(.leading, 6).contentShape(.rect) }.buttonStyle(PressStyle()).padding(.trailing, 14).padding(.bottom, 7).accessibilityLabel("同屏看官方和主播").accessibilityIdentifier("gather") }
        }
    }

    private var several: Bool { match.kind == .esports && match.state == .live && !store.party(match).isEmpty }
    private var sideBySide: some View {
        HStack(spacing: 5) { Icon.together.image.font(.system(size: 11, weight: .bold)); Text("同屏").fontWeight(.semibold) }
            .font(theme.small).lineLimit(1).fixedSize().foregroundStyle(theme.text).padding(.horizontal, 11).frame(minHeight: 30).background(Color.gray.opacity(0.16), in: .capsule)
    }

    /// Where it is shown, and the way there. The whole card leads there too.
    private var door: some View {
        HStack(spacing: 6) {
            let more = match.state == .live ? store.others[match.id]?.count ?? 0 : 0
            if match.room != nil || more > 0 {
                ForEach(match.rooms, id: \.self) { PlatformLogo($0.platform, size: 18) }
                // Two buttons may leave it no room. Then the number alone says it.
                ViewThatFits(in: .horizontal) {
                    Text(more > 0 ? (match.room == nil ? "\(more) 位主播" : "官方和 \(more) 位主播") : "官方直播")
                    Text(more > 0 ? "+\(more)" : "")
                }
                .foregroundStyle(theme.quiet)
                Spacer(minLength: 4)
                HStack(spacing: 5) { Icon.play.image.font(.system(size: 10, weight: .bold)); Text(match.state == .live ? "看直播" : "进直播间").fontWeight(.semibold) }
                    .foregroundStyle(match.state == .live ? .white : theme.text)
                    .padding(.horizontal, 12).frame(minHeight: 30).background(match.state == .live ? theme.live : Color.gray.opacity(0.16), in: .capsule).fixedSize()
                if several { sideBySide.hidden() }
            } else { Text("暂无直播").foregroundStyle(theme.quiet).frame(minHeight: 30) }
        }
        .font(theme.small).lineLimit(1)
    }

    /// Sports are shown by broadcasters. Their page tells the rest.
    private var page: some View {
        HStack(spacing: 6) {
            if match.state != .over, !match.channels.isEmpty {
                Image(systemName: "tv").foregroundStyle(theme.quiet).accessibilityHidden(true)
                Text(match.channels.prefix(2).joined(separator: "、")).foregroundStyle(theme.quiet)
            } else { PlatformLogo(.espn, size: 18); Text("ESPN").foregroundStyle(theme.quiet) }
            Spacer(minLength: 4)
            if match.page != nil { Text(match.state == .over ? "看战报" : "比赛页").fontWeight(.semibold).foregroundStyle(theme.text).padding(.horizontal, 12).frame(minHeight: 30).background(Color.gray.opacity(0.16), in: .capsule).fixedSize() }
        }
        .font(theme.small).lineLimit(1)
    }

    /// The day alone while the hour is open.
    private var time: String { match.timed ? match.start.fullTime : "\(match.start.near) 时间待定" }

    @ViewBuilder private var when: some View {
        HStack(spacing: 7) {
            if match.state == .live { Text("进行中").font(theme.small.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2).background(theme.live, in: .capsule).fixedSize() }
            Text(time + (match.state == .live ? " 开始" : "")).font((match.state == .soon ? theme.body : theme.small).weight(.semibold).monospacedDigit())
                .foregroundStyle(match.state == .soon ? theme.text : theme.quiet).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func side(_ one: Match.Side, against other: Match.Side) -> some View {
        let lost = match.state == .over && match.scored && one.score < other.score
        return HStack(spacing: 9) {
            // A thin light keeps a dark crest visible at night, and a thin shade a white one by day.
            Group { if one.known, one.logo != nil { RemoteImage(url: one.logo, pixels: 120, bare: true).shadow(color: scheme == .dark ? .white.opacity(0.55) : .black.opacity(0.35), radius: 0.8) } else { Image(systemName: "questionmark").font(.callout.weight(.semibold)).foregroundStyle(theme.quiet) } }
                .frame(width: 32, height: 32)
            Text(one.name).font(theme.body.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 4)
            if match.scored { Text("\(one.score)").font(.headline.monospacedDigit()) }
        }
        .foregroundStyle(lost ? theme.quiet : theme.text)
    }

    private var words: String {
        let state = switch match.state { case .live: "进行中"; case .soon: time; case .over: "已结束" }
        guard let home = match.home, let away = match.away else { return "\(match.event)，\(match.title)，\(state)" }
        return "\(match.event)，\(match.stage)，\(home.name)对\(away.name)，\(!match.scored ? "" : "\(home.score) 比 \(away.score)，")\(state)"
    }
}

/// A page of another site, with the way back in the corner.
private struct SitePage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

extension Date {
    /// The whole of it: "明天 12月24日周四 17:00".
    var fullTime: String {
        let day = formatted(.dateTime.month().day().weekday().locale(Locale(identifier: "zh_CN")))
        return near == day ? "\(day) \(clock)" : "\(near) \(day) \(clock)"
    }
    /// "今天", "明天", or the date with its weekday.
    var near: String {
        let calendar = Calendar.current
        return calendar.isDateInToday(self) ? "今天" : calendar.isDateInTomorrow(self) ? "明天" : calendar.isDateInYesterday(self) ? "昨天" : formatted(.dateTime.month().day().weekday().locale(Locale(identifier: "zh_CN")))
    }
    /// Hours and minutes with both digits. The system's own style leaves a zero out when nothing else is asked for.
    var clock: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: self)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
