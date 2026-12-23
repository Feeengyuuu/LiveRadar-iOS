import RadarKit
import SwiftUI

/// Something that stays up for a while.
struct Pinned: Identifiable, Equatable {
    var message: ChatMessage
    let from: Date
    let until: Date
    var id: String { message.id }
    init(_ message: ChatMessage) {
        self.message = message
        from = message.at
        until = message.at + Double(max(10, message.tribute?.seconds ?? 0))
    }
    func left(_ now: Date) -> Double { min(1, max(0, until.timeIntervalSince(now) / max(1, until.timeIntervalSince(from)))) }
}

/// How a platform dresses what its viewers pay for. Each keeps its own habits, so a glance tells where it comes from.
nonisolated struct TributeStyle {
    var head: Color, headInk: Color
    var body: [Color], ink: Color
    /// Drawn round the card, and along its left edge.
    var line: Color?, edge: Color?
    /// The colour that counts down, and that of a sign.
    var mark: Color
    var radius: CGFloat = 10
    var sign: String
    var label: String?

    init(_ message: ChatMessage, _ platform: Platform) {
        let tribute = message.tribute, kind = tribute?.kind ?? .gift, tier = tribute?.tier ?? 0, yuan = tribute?.yuan ?? 0
        func rgb(_ value: UInt32) -> Color { Color(uiColor: UIColor(rgb: value)) }
        switch platform {
        // A pale head over a strong body, in the colours that the site gives to each price.
        case .bilibili:
            if kind == .member {
                let colors: [UInt32] = tier == 1 ? [0xC8372D, 0xF0A03C] : tier == 2 ? [0x6A3FC4, 0xC07BEF] : [0x1F6FD6, 0x5CC3F2]
                (head, headInk, body, ink, mark, sign) = (rgb(colors[0]), .white, colors.map(rgb), .white, .white.opacity(0.85), "helm")
                line = rgb(tier == 1 ? 0xFFD98A : tier == 2 ? 0xE3C8FF : 0xBDEBFF)
            } else if kind == .words {
                (head, headInk, body, ink) = (rgb(tribute?.head ?? 0xEDF5FF), Color(white: 0.13), [rgb(tribute?.body ?? 0x2A60B2)], .white)
                // White on the yellow of a hundred is hard to read.
                if let body = tribute?.body, 0.3 * Double(body >> 16 & 255) + 0.59 * Double(body >> 8 & 255) + 0.11 * Double(body & 255) > 165 { ink = Color(white: 0.13) }
                (mark, sign) = (rgb(tribute?.head ?? 0xEDF5FF), "yensign.circle.fill")
            } else { (head, headInk, body, ink, mark, sign) = (rgb(0xFB7299), .white, [rgb(0xFB7299), rgb(0xF25D8E)], .white, .white, "gift.fill") }
            radius = 8
        // Loud, orange and struck by lightning; hotter the more it cost.
        case .douyu:
            let hot: [UInt32] = yuan >= 500 ? [0x5B1FD1, 0xE0219A] : yuan >= 100 ? [0xD3123F, 0xFF5A1F] : [0xFF5D23, 0xFFA31A]
            (head, headInk, body, ink, mark, sign) = (rgb(hot[0]), .white, kind == .words ? [rgb(0x2A1A12), rgb(0x1A1210)] : hot.map(rgb), .white, rgb(hot[1]), kind == .words ? "bolt.fill" : "airplane")
            (label, line, radius) = (kind == .words ? "高能弹幕" : nil, rgb(hot[1]), 6)
        // A golden microphone.
        case .huya:
            (head, headInk, body, ink) = (rgb(0xFFB400), rgb(0x432800), [rgb(0xFFE28A), rgb(0xFFC93C)], rgb(0x3A2300))
            (mark, sign, label, radius) = (rgb(0xE07B00), kind == .words ? "music.mic" : "gift.fill", kind == .words ? "金话筒" : nil, 16)
        // Quiet and dark; only the gem and the edge carry the step's colour.
        case .twitch:
            let gem: UInt32 = kind == .words ? (tier >= 10_000 ? 0xF43021 : tier >= 5000 ? 0x0099FE : tier >= 1000 ? 0x1DB2A5 : tier >= 100 ? 0x9C3EE8 : 0x979797) : 0x9146FF
            (head, headInk, body, ink) = (rgb(0x26262C), rgb(0xEFEFF1), [rgb(0x18181B)], rgb(0xEFEFF1))
            (mark, edge, sign, radius) = (rgb(gem), rgb(gem), kind == .words ? "diamond.fill" : kind == .raid ? "person.3.fill" : tribute?.name == "赠送订阅" ? "gift.fill" : "star.fill", 4)
        // Black and neon, with corners like its pixels.
        case .kick:
            (head, headInk, body, ink) = (rgb(0x53FC18), rgb(0x0B0E0F), [rgb(0x14191A), rgb(0x0B0E0F)], .white)
            (mark, line, sign, radius) = (rgb(0x53FC18), rgb(0x53FC18), kind == .raid ? "person.3.fill" : kind == .member ? "star.fill" : "k.square.fill", 2)
        // The two colours of a Super Chat, which the site sends along.
        case .youtube:
            let dark = [0x1565C0, 0xC2185B, 0xE65100, 0xD00000, 0x0F9D58].contains(tribute?.head ?? 0x0F9D58)
            (head, headInk, body, ink) = (rgb(tribute?.head ?? 0x0A8043), dark ? .white : Color(white: 0.1), [rgb(tribute?.body ?? 0x0F9D58)], dark ? .white : Color(white: 0.1))
            (mark, sign, radius) = (dark ? .white.opacity(0.85) : Color(white: 0.1).opacity(0.7), kind == .words ? "dollarsign.circle.fill" : "star.circle.fill", 12)
        // Red with a blue ghost beside it.
        case .douyin, .tiktok:
            (head, headInk, body, ink) = (rgb(0xFE2C55), .white, [rgb(0x25141F), rgb(0x161823)], .white)
            (mark, edge, sign, radius) = (rgb(0x25F4EE), rgb(0x25F4EE), "gift.fill", 14)
        default:
            (head, headInk, body, ink, mark, sign) = (.orange, .white, [Color(white: 0.16)], .white, .orange, "gift.fill")
        }
    }

    var fill: LinearGradient { LinearGradient(colors: body, startPoint: .leading, endPoint: .trailing) }
}

/// Words with their pictures, which arrive when they arrive.
struct PartsText: View {
    let parts: [ChatPart]
    var height: CGFloat = 20
    @Environment(\.displayScale) private var scale
    @State private var pictures: [URL: Emote] = [:]

    var body: some View {
        parts.reduce(Text("")) { text, part in
            switch part {
            case .text(let words): return Text("\(text)\(words.spaced)")
            case .emote(let name, let url):
                guard let emote = pictures[url] ?? ImageStore.shared.emote(url) else { return Text("\(text)\(name)") }
                return Text("\(text)\(Text(Image(uiImage: emote.still.fitted(height, scale: scale))).baselineOffset(-5))")
            }
        }
        .task(id: parts) { for case .emote(_, let url) in parts where pictures[url] == nil { if let emote = await ImageStore.shared.loadEmote(url) { pictures[url] = emote } } }
    }
}

extension UIImage {
    func fitted(_ height: CGFloat, scale: CGFloat) -> UIImage {
        let box = CGSize(width: min(height * 5.4, size.width / max(1, size.height) * height), height: height), format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: box, format: format).image { _ in draw(in: CGRect(origin: .zero, size: box)) }
    }
}

/// A gift's or a sticker's picture, whole and on nothing.
struct GiftPicture: View {
    let url: URL?
    let sign: String
    let size: CGFloat
    let ink: Color
    @State private var emote: Emote?
    var body: some View {
        ZStack {
            if let ready = emote ?? url.flatMap({ ImageStore.shared.emote($0) }) { Image(uiImage: ready.still).resizable().scaledToFit() } else {
                // The helm is ours: the system has no sign for a ship's crew.
                Image(systemName: sign == "helm" ? "sailboat.fill" : sign).font(.system(size: size * 0.62, weight: .bold)).foregroundStyle(ink)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
        .task(id: url) { if let url { emote = await ImageStore.shared.loadEmote(url) } }
    }
}

/// Paid words or a membership, dressed as on its platform. `left` runs from 1 to 0.
struct TributeCard: View {
    @Environment(\.theme) private var theme
    let message: ChatMessage
    let platform: Platform
    var left: Double?
    var lines: Int? = 3
    var close: (() -> Void)?

    var body: some View {
        let style = TributeStyle(message, platform), words = message.tribute?.kind == .words
        VStack(spacing: 0) {
            if words { head(style).background { style.head } } else { deed(style) }
            if words, !message.parts.isEmpty {
                PartsText(parts: message.parts(original: Preferences.shared.options.talk.original)).font(theme.body.weight(.medium)).foregroundStyle(style.ink).lineLimit(lines)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 9)
            }
        }
        .background { style.fill }
        .overlay(alignment: .leading) { if let edge = style.edge { edge.frame(width: 4) } }
        .overlay(alignment: .bottomLeading) {
            if let left { GeometryReader { box in style.mark.frame(width: box.size.width * left, height: 3).frame(maxHeight: .infinity, alignment: .bottom) }.animation(.linear(duration: 1), value: left) }
        }
        .clipShape(.rect(cornerRadius: style.radius))
        .overlay { if let line = style.line { RoundedRectangle(cornerRadius: style.radius).strokeBorder(line.opacity(0.9), lineWidth: 1) } }
        .contentShape(.rect(cornerRadius: style.radius))
        .accessibilityElement(children: .ignore).accessibilityLabel(spoken).accessibilityIdentifier("醒目留言")
        .accessibilityActions { if let close { Button("关闭", action: close) } }
    }

    private var spoken: String {
        [message.tribute?.name ?? "", message.user, message.tribute?.price ?? "", message.text].filter { !$0.isEmpty }.joined(separator: "，")
    }

    private func head(_ style: TributeStyle) -> some View {
        HStack(spacing: 7) {
            Face(url: message.tribute?.avatar, name: message.user, size: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(message.user.spaced).font(theme.small.weight(.bold)).lineLimit(1)
                if let label = style.label { Text(label).font(theme.tiny.weight(.semibold)).opacity(0.85) }
            }
            Spacer(minLength: 4)
            if message.tribute?.picture != nil || style.edge != nil || style.label != nil {
                GiftPicture(url: message.tribute?.picture, sign: style.sign, size: message.tribute?.picture == nil ? 18 : 30, ink: style.edge ?? style.headInk)
            }
            Text(message.tribute?.price ?? "").font(theme.body.weight(.heavy)).monospacedDigit().fixedSize()
            if let close { cross(close) }
        }
        .foregroundStyle(style.headInk).padding(.leading, style.edge == nil ? 9 : 12).padding(.trailing, close == nil ? 10 : 2).padding(.vertical, close == nil ? 6 : 1).frame(minHeight: 36)
    }

    /// Memberships and visits: what was done stands beside a large sign.
    private func deed(_ style: TributeStyle) -> some View {
        HStack(spacing: 9) {
            GiftPicture(url: message.tribute?.picture, sign: style.sign, size: 32, ink: style.edge ?? (platform == .kick ? style.head : style.ink))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(message.user.spaced).font(theme.small.weight(.bold)).lineLimit(1)
                    if let price = message.tribute?.price, !price.isEmpty {
                        Text(price).font(theme.tiny.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 1.5).background(style.ink.opacity(0.18), in: .capsule).fixedSize()
                    }
                }
                PartsText(parts: message.parts(original: Preferences.shared.options.talk.original)).font(theme.small).opacity(0.95).lineLimit(lines)
            }
            Spacer(minLength: 0)
            if let close { cross(close) }
        }
        .foregroundStyle(style.ink).padding(.leading, style.edge == nil ? 10 : 13).padding(.trailing, close == nil ? 10 : 2).padding(.vertical, 8)
    }

    private func cross(_ close: @escaping () -> Void) -> some View {
        Button(action: close) { Icon.close.image.font(.system(size: 11, weight: .bold)).opacity(0.75).frame(width: 34, height: 34).contentShape(.rect) }.buttonStyle(.plain)
    }
}

/// A gift in the chat: one line, or a banner when it was a large one.
struct GiftRow: View {
    @Environment(\.theme) private var theme
    let message: ChatMessage
    let platform: Platform
    let ink: Color

    var body: some View {
        if let gift = message.tribute {
            let style = TributeStyle(message, platform), large = (gift.yuan ?? 0) >= 100
            HStack(spacing: 7) {
                if large { Face(url: gift.avatar, name: message.user, size: 30) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(message.user.spaced).font(theme.small.weight(.bold)).lineLimit(1)
                    Text("\(platform == .bilibili ? "投喂" : "送出")\(gift.name)".spaced).font(theme.small).opacity(0.85).lineLimit(1)
                }
                Spacer(minLength: 0)
                GiftPicture(url: gift.picture, sign: style.sign, size: large ? 44 : 30, ink: large ? style.ink : style.head)
                Text("×\(gift.count)").font((large ? theme.heading : theme.body).weight(.heavy).italic()).monospacedDigit().contentTransition(.numericText(value: Double(gift.count)))
                    .foregroundStyle(large ? style.ink : ink).fixedSize().animation(.snappy, value: gift.count)
            }
            .foregroundStyle(large ? style.ink : ink).padding(.horizontal, 10).padding(.vertical, large ? 7 : 5)
            .background { if large { style.fill } else { theme.color(platform).opacity(0.13) } }
            .clipShape(.rect(cornerRadius: style.radius))
            .overlay { if large, let line = style.line { RoundedRectangle(cornerRadius: style.radius).strokeBorder(line, lineWidth: 1) } }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(message.user) 送出 \(gift.count) 个\(gift.name)")
        }
    }
}

/// Calls its content once a second, and only while there is something to count down.
private struct Countdown<Content: View>: View {
    @ViewBuilder let content: (Date) -> Content
    var body: some View { TimelineView(.periodic(from: .now, by: 1)) { content($0.date) } }
}

/// A small token that empties as its time runs out. It stands for a card that would be in the way.
private struct Token: View {
    @Environment(\.theme) private var theme
    let item: Pinned
    let platform: Platform
    let left: Double
    let chosen: Bool
    let act: () -> Void

    var body: some View {
        let style = TributeStyle(item.message, platform), member = item.message.tribute?.kind != .words, back = member ? style.body[0] : style.head, ink = member ? style.ink : style.headInk
        Button(action: act) {
            HStack(spacing: 5) {
                Face(url: item.message.tribute?.avatar, name: item.message.user, size: 22)
                if member { GiftPicture(url: item.message.tribute?.picture, sign: style.sign, size: 18, ink: style.edge ?? ink) }
                Text(member ? item.message.tribute?.name ?? "" : item.message.tribute?.price ?? "").font(theme.small.weight(.heavy)).monospacedDigit().fixedSize()
            }
            .foregroundStyle(ink).padding(.leading, 4).padding(.trailing, 10).frame(height: 30)
            .background {
                ZStack(alignment: .leading) {
                    back
                    // What has run out is dimmed from the right.
                    GeometryReader { box in Color.black.opacity(0.32).frame(width: box.size.width * (1 - left)).frame(maxWidth: .infinity, alignment: .trailing) }.animation(.linear(duration: 1), value: left)
                }
            }
            .clipShape(.capsule)
            .overlay { Capsule().strokeBorder(chosen ? theme.accent : style.edge ?? .white.opacity(0.25), lineWidth: chosen ? 2 : 1) }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .accessibilityLabel("\(item.message.tribute?.name ?? "")，\(item.message.user)，\(item.message.tribute?.price ?? "")").accessibilityHint(chosen ? "收起" : "展开").accessibilityIdentifier("醒目牌")
    }
}

/// Above the chat: what is still up, as tokens. A tap opens one of them.
struct TributeBar: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let session: WatchSession
    @State private var open: String?

    var body: some View {
        let chosen = session.pinned.first { $0.id == open }
        Countdown { now in
            VStack(spacing: 2) {
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(session.pinned.reversed()) { item in
                            Token(item: item, platform: session.key.platform, left: item.left(now), chosen: open == item.id) { open = open == item.id ? nil : item.id }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .scrollIndicators(.hidden)
                if let chosen {
                    TributeCard(message: chosen.message, platform: session.key.platform, left: chosen.left(now), lines: 8) { open = nil }
                        .padding(.horizontal, 12).padding(.bottom, 6).transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .clipped()
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: open)
        .animation(still ? nil : .spring(duration: 0.4, bounce: 0.2), value: session.pinned)
    }
}

/// Over a picture that fills the screen: new cards slide in from the left, and become tokens before they are in the way.
struct TributeDock: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let session: WatchSession
    @State private var open: String?
    @State private var gone: Set<String> = []
    /// How long a card shows itself.
    private static let shown = 12.0

    var body: some View {
        let platform = session.key.platform, items = session.pinned.filter { !gone.contains($0.id) }.suffix(4).reversed()
        VStack(alignment: .leading, spacing: 6) {
            if !items.isEmpty {
                Countdown { now in
                    // The two newest at most; the rest wait as tokens.
                    let fresh = Set(items.filter { now.timeIntervalSince($0.from) < Self.shown }.prefix(2).map(\.id))
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(items.filter { fresh.contains($0.id) || open == $0.id }) { item in
                            TributeCard(message: item.message, platform: platform, left: item.left(now), lines: open == item.id ? 8 : 3) { gone.insert(item.id) }
                                .frame(width: 262).onTapGesture { open = open == item.id ? nil : item.id }
                                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        HStack(spacing: 6) {
                            ForEach(items.filter { !fresh.contains($0.id) && open != $0.id }) { item in
                                Token(item: item, platform: platform, left: item.left(now), chosen: false) { open = item.id }.transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                    }
                    .animation(still ? nil : .spring(duration: 0.42, bounce: 0.18), value: fresh)
                }
            }
        }
        .animation(still ? nil : .spring(duration: 0.42, bounce: 0.18), value: session.pinned)
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.15), value: open)
        .animation(still ? nil : .easeOut(duration: 0.2), value: gone)
    }
}

/// Gifts as they are given, two at a time, counting up while someone goes on.
struct GiftTray: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let session: WatchSession

    var body: some View {
        let platform = session.key.platform
        VStack(alignment: .leading, spacing: 6) {
            ForEach(session.tray) { message in
                if let gift = message.tribute {
                    let style = TributeStyle(message, platform)
                    HStack(spacing: 8) {
                        Face(url: gift.avatar, name: message.user, size: 32)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(message.user.spaced).font(theme.small.weight(.bold)).lineLimit(1)
                            Text(gift.name.spaced).font(theme.tiny).opacity(0.85).lineLimit(1)
                        }
                        .frame(maxWidth: 110, alignment: .leading)
                        GiftPicture(url: gift.picture, sign: style.sign, size: 36, ink: .white)
                        Text("×\(gift.count)").font(.system(size: 20, weight: .black, design: .rounded).italic()).monospacedDigit().contentTransition(.numericText(value: Double(gift.count)))
                            .shadow(color: .black.opacity(0.5), radius: 1, y: 1).fixedSize()
                            .phaseAnimator([1, 1.35, 1], trigger: still ? 0 : gift.count) { text, size in text.scaleEffect(size, anchor: .leading) } animation: { _ in .spring(duration: 0.18, bounce: 0.4) }
                    }
                    .foregroundStyle(.white).padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 4)
                    .background(LinearGradient(colors: [(platform == .huya ? style.mark : style.edge == nil ? style.head : theme.color(platform)).opacity(0.92), .black.opacity(0.35)], startPoint: .leading, endPoint: .trailing), in: .rect(cornerRadius: platform == .kick || platform == .twitch ? style.radius : 22))
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .accessibilityElement(children: .ignore).accessibilityLabel("\(message.user) 送出 \(gift.count) 个\(gift.name)")
                }
            }
        }
        .animation(still ? nil : .spring(duration: 0.4, bounce: 0.2), value: session.tray)
    }
}
