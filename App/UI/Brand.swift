import SwiftUI

/// The name beside the mark, as it stands at the top of a page.
struct Brand: View {
    /// Something is live: the dot sends out a ring now and then.
    var live = false
    var height: CGFloat = 20
    var body: some View {
        HStack(spacing: height * 0.45) {
            Image("Mark").resizable().interpolation(.high).scaledToFit().frame(width: height * 1.85, height: height * 1.85)
            Wordmark(live: live).frame(width: height * Wordmark.ratio, height: height)
        }
        .fixedSize().accessibilityElement().accessibilityLabel("LiveRadar").accessibilityAddTraits(.isHeader)
    }
}

/// The name in Outfit. The dot of its i is the lamp in the mark.
struct Wordmark: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.theme) private var theme
    var live = false
    static let ratio = BrandShapes.size.width / BrandShapes.size.height

    var body: some View {
        GeometryReader { box in
            let scale = box.size.height / BrandShapes.size.height, wide = BrandShapes.radius * 2 * scale
            let spot = CGPoint(x: BrandShapes.dot.x * scale, y: BrandShapes.dot.y * scale)
            Self.letters.applying(CGAffineTransform(scaleX: scale, y: scale)).fill(theme.ink, style: FillStyle(eoFill: true))
            if live, !still {
                Circle().stroke(theme.mark, lineWidth: 5 * scale).frame(width: wide, height: wide)
                    .phaseAnimator([0, 1, 2]) { ring, step in ring.scaleEffect(step == 1 ? 3.4 : 1).opacity(step == 0 ? 0.8 : 0) } animation: { step in
                        step == 1 ? .easeOut(duration: 1.4) : step == 2 ? .linear(duration: 0.01) : .linear(duration: 0.01).delay(1.8)
                    }
                    .position(spot)
            }
            Circle().fill(theme.mark).frame(width: wide, height: wide).position(spot)
        }
    }

    private static let letters: Path = {
        var path = Path()
        for ring in BrandShapes.letters { path.addLines(ring.map { CGPoint(x: $0.0, y: $0.1) }); path.closeSubpath() }
        return path
    }()
}

extension View {
    /// The name at the head of a page. On a narrow screen it stands in line with the buttons.
    /// On a wide one the tabs take that place, so the page itself shows it: see `WideBrand`.
    func branded(live: Bool) -> some View { modifier(Branded(live: live)) }
}

private struct Branded: ViewModifier {
    @Environment(\.horizontalSizeClass) private var width
    let live: Bool
    func body(content: Content) -> some View {
        content.navigationBarTitleDisplayMode(.inline).toolbar {
            if width != .regular {
                if #available(iOS 26, *) {
                    ToolbarItem(placement: .topBarLeading) { Brand(live: live) }.sharedBackgroundVisibility(.hidden)
                } else { ToolbarItem(placement: .topBarLeading) { Brand(live: live) } }
            }
            // Hides the title. On a wide screen the tabs are in the middle, and this would open a second, empty line below them.
            if width != .regular { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
        }
        .toolbar(removing: width == .regular ? .title : nil)
    }
}

struct WideBrand: View {
    @Environment(\.horizontalSizeClass) private var width
    let live: Bool
    var body: some View { if width == .regular { Brand(live: live, height: 25).padding(.trailing, 14) } }
}
