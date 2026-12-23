import SwiftUI

/// The mark, moving: the platforms go round the lamp, and once in a while a shooting star passes behind it.
/// It stands still for those who asked for less motion, and while the phone saves power.
struct Satellites: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// How far to the right a shooting star may begin: the end of the name.
    let reach: CGFloat

    var body: some View {
        Sky(reach: reach, moving: !still && !saving)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in saving = ProcessInfo.processInfo.isLowPowerModeEnabled }
    }

    private struct Sky: UIViewRepresentable {
        let reach: CGFloat, moving: Bool
        func makeUIView(context: Context) -> SkyView { SkyView() }
        func updateUIView(_ view: SkyView, context: Context) { view.reach = reach; view.moving = moving }
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: SkyView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
    }
}

/// Core Animation turns the layers by itself, so the app does no work for it.
final class SkyView: UIView {
    var reach: CGFloat = 0
    var moving = false { didSet { if moving != oldValue { spin(); watch() } } }

    private let orbits = BrandShapes.moons.indices.map { UIImageView(image: UIImage(named: "Orbit-\($0)")) }
    private let moons = BrandShapes.moons.map { $0.map { UIImageView(image: UIImage(named: $0.name)) } }
    private let lamp = UIImageView(image: UIImage(named: "Lamp"))
    /// Seconds for one round. What is further out takes longer.
    private let rounds: [Double] = [96, 54]
    private var stars: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for (orbit, own) in zip(orbits, moons) { addSubview(orbit); own.forEach(orbit.addSubview) }
        addSubview(lamp)
        for picture in orbits + moons.joined() + [lamp] { picture.layer.minificationFilter = .trilinear }
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = bounds.width, middle = CGPoint(x: side / 2, y: side / 2)
        for (orbit, (own, places)) in zip(orbits, zip(moons, BrandShapes.moons)) {
            // Not the frame: it means nothing while the layer is turned.
            orbit.bounds.size = CGSize(width: side, height: side)
            orbit.center = middle
            for (moon, place) in zip(own, places) {
                let angle = place.angle * .pi / 180
                moon.bounds.size = CGSize(width: place.side * side, height: place.side * side)
                moon.center = CGPoint(x: middle.x + cos(angle) * place.radius * side, y: middle.y + sin(angle) * place.radius * side)
            }
        }
        lamp.bounds.size = CGSize(width: BrandShapes.lamp * side, height: BrandShapes.lamp * side)
        lamp.center = middle
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        spin()
        watch()
    }

    private func spin() {
        for (index, orbit) in orbits.enumerated() {
            turn(orbit, seconds: rounds[index], by: 1)
            // Each moon turns back as much as its orbit turns, and so stays upright.
            moons[index].forEach { turn($0, seconds: rounds[index], by: -1) }
        }
    }

    private func turn(_ view: UIView, seconds: Double, by direction: Double) {
        guard moving, window != nil else { return view.layer.removeAnimation(forKey: "round") }
        guard view.layer.animation(forKey: "round") == nil else { return }
        let round = CABasicAnimation(keyPath: "transform.rotation.z")
        round.fromValue = 0
        round.toValue = direction * 2 * Double.pi
        round.duration = seconds
        round.repeatCount = .infinity
        // By the clock, so that every page shows the same sky.
        round.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: seconds)
        round.isRemovedOnCompletion = false
        // Slow enough for few pictures a second, which spares the battery.
        round.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        view.layer.add(round, forKey: "round")
    }

    // MARK: Shooting stars

    private func watch() {
        stars?.cancel()
        guard moving, window != nil else { return }
        var pause = 8.0, chance = 0.14      // one a minute or so
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "stars") { pause = 2; chance = 1 }
        #endif
        stars = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled, let self else { return }
                if Double.random(in: 0..<1) < chance { shoot() }
            }
        }
    }

    /// From above the name down to the left, behind the letters and the lamp.
    private func shoot() {
        guard UIApplication.shared.applicationState == .active, bounds.width > 0 else { return }
        let side = bounds.width, seconds = Double.random(in: 0.9...1.2)
        let from = CGPoint(x: reach * .random(in: 0.7...1), y: 0), to = CGPoint(x: -side * 0.35, y: side * .random(in: 0.72...0.95))
        let long = side * 1.1, thick = side * 0.07, dark = traitCollection.userInterfaceStyle == .dark
        let gold = UIColor(red: 1, green: 0.66, blue: 0, alpha: 1), head = dark ? UIColor.white : UIColor(red: 1, green: 0.42, blue: 0, alpha: 1)

        let star = CALayer()
        star.bounds = CGRect(x: 0, y: 0, width: long, height: thick)
        star.anchorPoint = CGPoint(x: 0, y: 0.5)
        star.position = from
        star.transform = CATransform3DMakeRotation(atan2(from.y - to.y, from.x - to.x), 0, 0, 1)
        let tail = CAGradientLayer()
        tail.frame = star.bounds
        tail.cornerRadius = thick / 2
        tail.colors = [head.cgColor, gold.withAlphaComponent(0.7).cgColor, gold.withAlphaComponent(0).cgColor]
        tail.locations = [0, 0.25, 1]
        tail.startPoint = CGPoint(x: 0, y: 0.5)
        tail.endPoint = CGPoint(x: 1, y: 0.5)
        let core = CALayer(), wide = thick * 1.7
        core.frame = CGRect(x: -wide * 0.3, y: (thick - wide) / 2, width: wide, height: wide)
        core.cornerRadius = wide / 2
        core.backgroundColor = head.cgColor
        core.shadowColor = gold.cgColor
        core.shadowOpacity = 1
        core.shadowRadius = thick * 1.2
        core.shadowOffset = .zero
        star.addSublayer(tail)
        star.addSublayer(core)
        star.opacity = 0
        layer.insertSublayer(star, at: 0)

        let path = CABasicAnimation(keyPath: "position")
        path.fromValue = from
        path.toValue = to
        path.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, 1, 1, 0]
        light.keyTimes = [0, 0.15, 0.8, 1]
        let flight = CAAnimationGroup()
        flight.animations = [path, light]
        flight.duration = seconds
        CATransaction.begin()
        CATransaction.setCompletionBlock { star.removeFromSuperlayer() }
        star.add(flight, forKey: "flight")
        // The lamp lights up as it is passed.
        let glow = CAKeyframeAnimation(keyPath: "transform.scale")
        glow.values = [1, 1.13, 1]
        glow.keyTimes = [0, 0.35, 1]
        glow.duration = 0.6
        glow.beginTime = CACurrentMediaTime() + seconds * 0.82
        lamp.layer.add(glow, forKey: "glow")
        CATransaction.commit()
    }
}
