import SwiftUI

/// The name beside the mark, as it stands at the top of a page.
struct Brand: View {
    /// Something is live: the dot sends out a ring now and then.
    var live = false
    var height: CGFloat = 20
    var body: some View {
        HStack(spacing: height * 0.4) {
            Satellites(reach: height * (1.97 + 0.4 + Wordmark.ratio)).frame(width: height * 1.97, height: height * 1.97)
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
                Signal(color: UIColor(theme.mark), line: 5 * scale).frame(width: wide, height: wide)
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

/// A ring that leaves the dot every three seconds. Core Animation draws it: in SwiftUI it kept the app busy on every frame.
private struct Signal: UIViewRepresentable {
    let color: UIColor, line: CGFloat
    func makeUIView(context: Context) -> SignalView { SignalView() }
    func updateUIView(_ view: SignalView, context: Context) { view.color = color; view.ring.lineWidth = line }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SignalView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

private final class SignalView: UIView {
    let ring = CAShapeLayer()
    var color = UIColor.red { didSet { ring.strokeColor = color.resolvedColor(with: traitCollection).cgColor } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        ring.fillColor = nil
        ring.opacity = 0
        layer.addSublayer(ring)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.frame = bounds
        ring.path = CGPath(ellipseIn: bounds, transform: nil)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, ring.animation(forKey: "signal") == nil else { return }
        let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity")
        grow.fromValue = 1
        grow.toValue = 3.4
        fade.fromValue = 0.8
        fade.toValue = 0
        for part in [grow, fade] { part.duration = 1.4; part.timingFunction = CAMediaTimingFunction(name: .easeOut) }
        let signal = CAAnimationGroup()
        signal.animations = [grow, fade]
        signal.duration = 3.2
        signal.repeatCount = .infinity
        signal.isRemovedOnCompletion = false
        ring.add(signal, forKey: "signal")
    }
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
