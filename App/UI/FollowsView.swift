import RadarKit
import SwiftUI

/// Everyone who is followed, platform by platform. The favourites are a group of their own at the top.
/// In each group whoever is live comes first, and it goes from A to Z.
struct FollowsView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    private let store = RoomStore.shared
    @State private var search = ""
    @State private var adding = false

    private var groups: [(String, [Streamer])] {
        let found = search.isEmpty ? store.streamers : store.streamers.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.roomId.localizedCaseInsensitiveContains(search) }
        let sorted = found.fromAToZ { store.state($0) == .live }
        let stars = sorted.filter(\.favourite)
        let byPlatform = Dictionary(grouping: sorted.filter { !$0.favourite }, by: \.platform)
        let order = Platform.allCases.map(\.rawValue)
        return (stars.isEmpty ? [] : [("最爱", stars)]) + byPlatform.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
            .map { (Platform(rawValue: $0)?.name ?? "\($0)（暂不支持）", byPlatform[$0]!) }
    }

    private var parts: [FollowPart] {
        let all = groups, traces = all.map { $0.0 == "最爱" ? Trace.live : .of($0.1.first?.key?.platform) }
        return all.indices.map { FollowPart(name: all[$0].0, list: all[$0].1, trace: traces[$0], before: $0 > 0 ? traces[$0 - 1].color : nil, after: $0 + 1 < all.count ? traces[$0 + 1].color : nil) }
    }

    var body: some View {
        let parts = parts
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 34) {
                ForEach(parts) { @Sendable in FollowGroup($0) }
            }
            .padding(theme.edge)
            .animation(still ? nil : .snappy(duration: 0.35), value: parts.map { $0.list.map(\.id) })
        }
        .measuresCards()
        .background { Rings().ignoresSafeArea() }
        .overlay {
            if store.streamers.isEmpty {
                ContentUnavailableView { Label("还没有关注主播", systemImage: Icon.follows.rawValue) } description: { Text("可以从推荐里挑，也可以按名字或直播间链接添加。") } actions: { Button("添加主播") { adding = true } }
            } else if parts.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .navigationTitle("关注")
        .scrollDismissesKeyboard(.immediately)
        .searchable(text: $search, prompt: "名字或房间号")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Icon.add.image }.accessibilityLabel("添加主播") } }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $adding) { AddStreamerView() }
    }
}

private struct FollowPart: Identifiable, Sendable {
    let name: String, list: [Streamer], trace: Trace, before: Color?, after: Color?
    var id: String { name }
}

/// Everyone on one platform, over a trace of that platform's own drawings.
private struct FollowGroup: View {
    @Environment(\.theme) private var theme
    let part: FollowPart
    /// Made on any thread; see `RoomCard`.
    nonisolated init(_ part: FollowPart) { self.part = part }

    var body: some View {
        Zone(part.trace, before: part.before, after: part.after, gap: 34) {
            HStack(spacing: 7) {
                if part.name == "最爱" { Icon.starFilled.image.foregroundStyle(theme.star) } else { PlatformLogo(part.list.first?.key?.platform, size: 20) }
                Text("\(part.name) · \(part.list.count)").font(theme.heading)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            SmallGrid(list: part.list)
        }
    }
}
