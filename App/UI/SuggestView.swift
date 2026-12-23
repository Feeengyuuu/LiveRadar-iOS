import RadarKit
import SwiftUI

/// Who else may be worth watching, one part for each thing the followed streamers have in common.
struct SuggestView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    private let suggestions = Suggestions.shared

    var body: some View {
        let groups = suggestions.groups, traces = groups.map { Trace.of($0.interest.places.first?.platform) }
        ScrollView {
            MatchStrip().padding(.top, theme.edge)
            LazyVStack(alignment: .leading, spacing: 34) {
                ForEach(groups.indices.map { SuggestPart(group: groups[$0], trace: traces[$0], before: $0 > 0 ? traces[$0 - 1].color : nil, after: $0 + 1 < groups.count ? traces[$0 + 1].color : nil) }) { @Sendable in SuggestGroup($0) }
            }
            .padding(theme.edge)
            .animation(still ? nil : .snappy(duration: 0.35), value: groups.map { $0.shown.map(\.key) })
        }
        .measuresCards()
        .background { Rings().ignoresSafeArea() }
        .overlay {
            if groups.isEmpty {
                if let problem = suggestions.problem, !suggestions.loading {
                    ContentUnavailableView { Label("暂时没有推荐", systemImage: Icon.suggest.rawValue) } description: { Text(problem) } actions: { Button("重试") { Task { await suggestions.refresh() } } }
                } else { ProgressView(RoomStore.shared.streamers.isEmpty ? "正在找热门直播" : "正在看看你关注的人都播什么") }
            }
        }
        .navigationTitle("推荐")
        // Pulling down looks for everything anew. No button for it: each part has its own for the next ones.
        .refreshable { async let matches: Void = MatchStore.shared.refresh(); await suggestions.refresh(); await matches }
        .task { await suggestions.refreshIfOlder(than: 300) }
        .task { await MatchStore.shared.refreshIfOlder(than: 300) }
    }
}

private struct SuggestPart: Identifiable, Sendable {
    let group: Suggestions.Group, trace: Trace, before: Color?, after: Color?
    var id: String { group.id }
}

private struct SuggestGroup: View {
    @Environment(\.theme) private var theme
    @Environment(\.cardRoom) private var room
    let part: SuggestPart
    /// Made on any thread; see `RoomCard`.
    nonisolated init(_ part: SuggestPart) { self.part = part }

    var body: some View {
        let group = part.group, from = group.interest.from, platforms = Platform.allCases.filter { one in group.interest.places.contains { $0.platform == one } }
        Zone(part.trace, before: part.before, after: part.after, gap: 34) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    ForEach(platforms, id: \.self) { PlatformLogo($0, size: 22) }
                    Text(group.interest.name.spaced).font(.system(size: 22, weight: .black)).lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(from.isEmpty ? "正在热播，点右上角的加号关注" : "因为你关注了\(from.prefix(2).map(\.name).joined(separator: "、"))\(from.count > 2 ? "等 \(from.count) 位" : "")".spaced).font(theme.small).foregroundStyle(theme.quiet).lineLimit(1)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            Rows(room: room) {
                ForEach(group.shown, id: \.key) { @Sendable one in RoomCard(Streamer(one.key, name: one.name, avatar: one.avatar), suggested: one) }
            }
            // Below the cards, where the eye and the thumb are after looking through them. Every set is equally tall, so it stays under the thumb.
            if group.rooms.count > Suggestions.Group.page {
                Button { Suggestions.shared.turn(group.id) } label: {
                    Label("换一批", systemImage: Icon.turn.rawValue).font(theme.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(theme.text)
                        .background(theme.card, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(PressStyle()).padding(.trailing, 5).sensoryFeedback(.selection, trigger: group.start).accessibilityLabel("\(group.interest.name)换一批")
            }
        }
    }
}

/// Follows someone from their card.
struct FollowTag: View {
    let on: Bool
    var size: CGFloat = 30
    var body: some View {
        (on ? Icon.check : .add).image.font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace)).frame(width: size, height: size).background(on ? AnyShapeStyle(.green) : AnyShapeStyle(.black.opacity(0.55)), in: .circle)
    }
}

struct SuggestMenu: View {
    let streamer: Streamer, room: RoomStatus
    var body: some View {
        if !RoomStore.shared.streamers.contains(where: { $0.id == streamer.id }) {
            Button("关注", systemImage: Icon.add.rawValue) { RoomStore.shared.add(streamer, room) }
            Button("不感兴趣", systemImage: Icon.hide.rawValue) { Suggestions.shared.hide(streamer) }
        }
    }
}
