import RadarKit
import SwiftUI

/// The places a running match can be watched at: its own room and the streamers who show it too.
struct WhereView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let match: Match
    let choose: (Streamer) -> Void
    /// Several of them at once.
    let gather: () -> Void
    private let store = MatchStore.shared

    var body: some View {
        let others = store.others[match.id], sure = (others ?? []).filter(\.sure), maybe = (others ?? []).filter { !$0.sure }
        NavigationStack {
            List {
                if !match.rooms.isEmpty {
                    Section("官方直播") {
                        ForEach(match.rooms, id: \.self) { room in
                            let own = store.own[room]
                            row(own ?? RoomStatus(key: room, state: .live, name: match.event), note: own?.state == .offline ? "还没开播" : nil, name: match.event)
                        }
                    }
                }
                if !sure.isEmpty { Section { ForEach(sure) { row($0.room) } } header: { Text("主播同步直播") } footer: { Text(match.casters.isEmpty ? "直播标题里写了这场比赛的战队或赛事。" : "在斗鱼赛事中心的同步名单里，或直播标题写了这场比赛。") } }
                if !maybe.isEmpty { Section { ForEach(maybe) { row($0.room) } } header: { Text("可能也在看") } footer: { Text("标题只写了在看比赛，不一定是这一场。") } }
                if others == nil { HStack(spacing: 10) { ProgressView(); Text("正在找同步直播的主播").foregroundStyle(theme.quiet) } } else if others?.isEmpty == true {
                    Text("暂时没有找到同步直播的主播").foregroundStyle(theme.quiet)
                }
            }
            .navigationTitle("去哪里看").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .refreshable { await store.look(match) }
            .safeAreaInset(edge: .bottom) {
                let party = store.party(match)
                if !party.isEmpty {
                    Button(action: gather) {
                        HStack(spacing: 9) {
                            Icon.together.image.font(.system(size: 16, weight: .semibold))
                            Text("同屏看这 \(party.count) 个").font(theme.body.weight(.semibold))
                        }
                        .foregroundStyle(.white).padding(.horizontal, 22).frame(minHeight: 50).background(theme.live, in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(PressStyle()).padding(.bottom, 10).accessibilityIdentifier("gather").accessibilityLabel("同屏看" + party.map(\.name).joined(separator: "、"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await store.look(match) }
    }

    private func row(_ room: RoomStatus, note: String? = nil, name: String? = nil) -> some View {
        Button { choose(Streamer(room.key, name: room.name.isEmpty ? name ?? "" : room.name, avatar: room.avatar)) } label: {
            HStack(spacing: 12) {
                Face(url: room.avatar, name: room.name, size: 42).overlay(alignment: .bottomTrailing) { PlatformMark(platform: room.key.platform, height: 18, edged: true).offset(x: 4, y: 2) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(room.name).font(theme.body.weight(.semibold)).foregroundStyle(theme.text).lineLimit(1)
                    Text(room.title.isEmpty ? room.key.platform.name : room.title).font(theme.small).foregroundStyle(theme.quiet).lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(room.key.platform.name).font(theme.small).foregroundStyle(theme.text)
                    if let note { Text(note).font(theme.small).foregroundStyle(theme.quiet) } else if let heat = room.heat { Label(heat.brief, systemImage: Icon.heat.rawValue).labelStyle(.titleAndIcon).font(theme.small).foregroundStyle(theme.quiet) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityIdentifier("where")
    }
}
