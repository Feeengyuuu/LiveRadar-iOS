import RadarKit
import SwiftUI

/// The faint drawings behind one part of a page, and their colour.
struct Trace: Sendable {
    let art: String, color: Color, strength: Double
    static let live = Trace(art: "scene-live", color: .orange, strength: 0.22)
    static let replay = Trace(art: "scene-replay", color: Comic.purple, strength: 0.17)
    static let rest = Trace(art: "scene-rest", color: Comic.blue, strength: 0.15)
    /// A platform's own drawings, in its colour.
    static func of(_ platform: Platform?) -> Trace { Trace(art: Comic.doodle(platform), color: Theme.neutral.color(platform), strength: 0.2) }
    /// The usual space between two parts, where they overlap.
    static let gap: CGFloat = 52
}

/// One part of a page. There is no box: only faint drawings, which begin and end in the space between two parts,
/// so that one kind turns into the next while the colour does the same.
struct Zone<Content: View>: View {
    let trace: Trace, before: Color?, after: Color?, gap: CGFloat, content: Content
    init(_ trace: Trace, before: Color? = nil, after: Color? = nil, gap: CGFloat = Trace.gap, @ViewBuilder _ content: () -> Content) {
        self.trace = trace; self.before = before; self.after = after; self.gap = gap; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { box in
                    let whole = box.size.height, soft = min(0.4, 150 / max(1, whole)), color = trace.color
                    Image(trace.art).resizable(resizingMode: .tile)
                        .foregroundStyle(LinearGradient(stops: [.init(color: (before ?? color).mix(with: color, by: 0.5), location: 0), .init(color: color, location: soft),
                                                                .init(color: color, location: 1 - soft), .init(color: (after ?? color).mix(with: color, by: 0.5), location: 1)], startPoint: .top, endPoint: .bottom))
                        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: soft), .init(color: .black, location: 1 - soft), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                        .opacity(trace.strength)
                }
                // Out to the sides of the screen, and as far as the neighbours' cards.
                .padding(.horizontal, -40).padding(.vertical, -gap).allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

/// A light strip in a platform's colour, with its drawings showing to the right of the words.
struct PlatformStrip: View {
    @Environment(\.theme) private var theme
    let platform: Platform?
    var strength = 1.0
    var body: some View {
        let color = theme.color(platform)
        theme.card
            .overlay { LinearGradient(colors: [color.opacity(0.2 * strength), color.opacity(0.05 * strength)], startPoint: .leading, endPoint: .trailing) }
            .overlay {
                Image(Comic.doodle(platform)).resizable(resizingMode: .tile).foregroundStyle(color)
                    .mask { LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.14), location: 0.5), .init(color: .black.opacity(0.42), location: 0.85)], startPoint: .leading, endPoint: .trailing) }
                    .opacity(strength)
            }
            .clipped().accessibilityHidden(true)
    }
}

/// Behind everything: the rings of a radar, with a few finds on them.
struct Rings: View {
    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width * 0.86, y: 70), finds: [(Int, Double, Platform)] = [(2, 2.7, .twitch), (3, 1.9, .douyu), (4, 2.45, .bilibili), (5, 1.7, .kick), (6, 2.2, .douyin), (8, 1.95, .youtube)]
            for ring in 1...14 {
                let radius = CGFloat(ring) * 74, box = CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: box), with: .color(.primary.opacity(ring % 2 == 0 ? 0.075 : 0.05)), style: StrokeStyle(lineWidth: 1.5, dash: ring % 2 == 0 ? [] : [2, 9], dashPhase: 0))
            }
            for (ring, angle, platform) in finds {
                let radius = CGFloat(ring) * 74, spot = CGPoint(x: middle.x + cos(angle) * radius, y: middle.y + sin(angle) * radius)
                for (wide, strong) in [(CGFloat(11), 0.16), (4.5, 0.6)] {
                    context.fill(Path(ellipseIn: CGRect(x: spot.x - wide, y: spot.y - wide, width: wide * 2, height: wide * 2)), with: .color(Comic.color(platform).opacity(strong)))
                }
            }
        }
        .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.75), location: 0.25), .init(color: .clear, location: 0.7)], startPoint: .top, endPoint: .bottom) }
        .background(Theme.neutral.page).accessibilityHidden(true)
    }
}
