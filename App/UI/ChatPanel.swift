import RadarKit
import SwiftUI

struct ChatPanel: View {
    @Environment(\.theme) private var theme
    let session: WatchSession
    /// Over video the panel is always dark.
    var overVideo = false
    @State private var following = true

    var body: some View {
        let ink = overVideo ? theme.onStage : theme.text
        VStack(spacing: 0) {
            if !session.pinned.isEmpty { TributeBar(session: session).transition(.opacity) }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        let platform = session.key.platform
                        ForEach(session.messages) { @Sendable in ChatRow($0, ink: ink, on: platform) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
                // While someone reads further up, new comments below must not push the text.
                .defaultScrollAnchor(.bottom).defaultScrollAnchor(following ? .bottom : .top, for: .sizeChanges)
                .onChange(of: following) { session.reading = !following }
                .onDisappear { session.reading = false }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height + $0.contentInsets.bottom - 60 } action: { _, near in
                    if near { following = true }
                }
                .onScrollPhaseChange { old, new, context in
                    // Only a finger stops the list from following.
                    if new == .interacting { following = false } else if new == .idle, old != .idle {
                        let place = context.geometry
                        following = place.contentOffset.y + place.containerSize.height >= place.contentSize.height + place.contentInsets.bottom - 60
                    }
                }
                .onChange(of: session.messages.last?.id) { if following { reader.scrollTo("end", anchor: .bottom) } }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button { following = true; withAnimation { reader.scrollTo("end", anchor: .bottom) } } label: {
                            Label("回到最新", systemImage: Icon.down.rawValue).font(theme.small.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 36)
                                .foregroundStyle(theme.onAccent).background(theme.accent, in: .capsule)
                        }
                        .padding(.bottom, 10)
                    }
                }
            }
            if let note = session.chatNote {
                Text(note).font(theme.small).foregroundStyle(overVideo ? theme.onStage.opacity(0.7) : theme.quiet).padding(8).frame(maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, overVideo ? .dark : scheme)
    }
    @Environment(\.colorScheme) private var scheme
}

struct ChatRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    let message: ChatMessage
    let platform: Platform
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pictures: [URL: Emote]
    /// Made on any thread; see `RoomCard`.
    nonisolated init(_ message: ChatMessage, ink: Color, on platform: Platform) {
        self.message = message
        self.platform = platform
        self.ink = ink
        _pictures = State(initialValue: [:])
    }

    @Environment(ChatDesk.self) private var desk: ChatDesk?

    var body: some View {
        if let desk {
            content.contentShape(.rect).contextMenu {
                ForEach(ChatDeed.all(message, on: platform).filter { $0 != .settings }) { deed in Button(deed.rawValue, systemImage: deed.icon) { desk.carry(out: deed, message) } }
            }
        } else { content }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .gift where message.tribute != nil: GiftRow(message: message, platform: platform, ink: ink)
        case .highlight, .notice: if message.tribute != nil { TributeCard(message: message, platform: platform, lines: nil) } else { said }
        default: said
        }
    }

    private var said: some View {
        text.font(theme.body).foregroundStyle(ink)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(marked ? 7 : 0)
            .background(marked ? theme.highlight.opacity(0.18) : .clear, in: .rect(cornerRadius: 8))
            .accessibilityElement().accessibilityLabel(spoken)
            .task(id: message.id) {
                for url in message.badges.compactMap(\.picture) + message.parts.compactMap({ if case .emote(_, let url) = $0 { url } else { nil } }) where pictures[url] == nil {
                    if let emote = await ImageStore.shared.loadEmote(url) { pictures[url] = emote }
                }
            }
    }

    private var spoken: String {
        var all = message.badges.map(\.label).filter { !$0.isEmpty }
        all.append("\(message.user)：\(message.text)")
        if let translation = message.translation { all.append("译文：\(translation)") }
        return all.joined(separator: "，")
    }

    private var marked: Bool { message.kind == .notice }

    @ViewBuilder private var text: some View {
        let line = line, moving = still ? [:] : emotes.filter { $0.value.moves }
        if moving.isEmpty { line } else {
            // Only rows on screen with a moving picture run a clock, and only the pictures are drawn anew.
            TimelineView(.animation(minimumInterval: 1 / 24)) { moment in line.textRenderer(EmoteRenderer(emotes: moving, time: moment.date.timeIntervalSinceReferenceDate)) }
        }
    }

    private var emotes: [URL: Emote] {
        var all = pictures
        for case .emote(_, let url) in message.parts where all[url] == nil { all[url] = ImageStore.shared.emote(url) }
        return all
    }

    private var line: Text {
        let emotes = emotes
        var text = Text("")
        for badge in message.badges.prefix(4) {
            let picture = badge.picture.flatMap { pictures[$0] ?? ImageStore.shared.emote($0) }
            // A complete drawing has nothing to say before it is there.
            if badge.kind == .picture, picture == nil { continue }
            text = Text("\(text)\(Text(Image(uiImage: BadgePainter.image(badge, on: platform, picture: picture?.still, scale: scale))).baselineOffset(-4)) ")
        }
        if !message.user.isEmpty { text = Text("\(text)\(Text(message.user.spaced).fontWeight(.semibold).foregroundStyle(nameColor))\(Text(message.kind == .gift ? " " : "：").foregroundStyle(theme.quiet))") }
        for part in message.parts(original: Preferences.shared.options.talk.original) {
            switch part {
            case .text(let words): text = Text("\(text)\(words.spaced)")
            case .emote(let name, let url):
                if let emote = emotes[url] { text = Text("\(text)\(Text(Image(uiImage: emote.still.fitted(24, scale: scale))).baselineOffset(-6).customAttribute(EmoteMark(url: url)))") } else { text = Text("\(text)\(name)") }
            }
        }
        return text
    }

    private var nameColor: Color {
        guard let value = message.userColor else { return theme.quiet }
        // Viewers pick these colours, so they are moved into a readable range.
        let color = UIColor(rgb: value)
        var hue: CGFloat = 0, full: CGFloat = 0, light: CGFloat = 0
        color.getHue(&hue, saturation: &full, brightness: &light, alpha: nil)
        return scheme == .dark ? Color(hue: hue, saturation: min(full, 0.6), brightness: max(light, 0.85)) : Color(hue: hue, saturation: full, brightness: min(light, 0.6))
    }
}
