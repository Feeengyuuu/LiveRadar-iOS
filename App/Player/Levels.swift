import MediaPlayer
import Observation
import SwiftUI

/// How loud and how bright it is, changed by sliding up and down on the picture.
@Observable final class Levels {
    enum Kind { case volume, brightness }
    struct Shown: Equatable { var kind: Kind, value: Double }
    /// What to show on the picture, for as long as it changes and a moment longer.
    private(set) var shown: Shown?

    /// The system's own slider is the only way for an app to set the volume of the device. It has to be on screen, where nobody sees it.
    @ObservationIgnored fileprivate let knob = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 120, height: 30))
    @ObservationIgnored private var slider: UISlider? { knob.subviews.lazy.compactMap { $0 as? UISlider }.first }
    @ObservationIgnored private var watch: NSKeyValueObservation?
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var sliding = false
    @ObservationIgnored private weak var screen: UIScreen?
    @ObservationIgnored private var before: Double?
    @ObservationIgnored private var set = 0.0

    init() {
        // With that slider on screen the system does not show the volume when its buttons are pressed, so this does.
        watch = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in self?.pressed(Double(value)) }
        }
    }

    private func pressed(_ value: Double) {
        guard !sliding else { return }
        shown = Shown(kind: .volume, value: value)
        hide()
    }

    func begin(_ kind: Kind, on screen: UIScreen?) {
        hiding?.cancel()
        sliding = true
        if kind == .brightness, let screen {
            self.screen = screen
            if before == nil { before = screen.brightness }
        }
        shown = Shown(kind: kind, value: kind == .volume ? Double(AVAudioSession.sharedInstance().outputVolume) : screen?.brightness ?? 0.5)
    }

    func move(_ part: Double) {
        guard sliding, var now = shown else { return }
        now.value = min(1, max(0, now.value + part))
        guard now != shown else { return }
        shown = now
        switch now.kind {
        case .volume:
            slider?.setValue(Float(now.value), animated: false)
            slider?.sendActions(for: .valueChanged)
        case .brightness:
            screen?.brightness = now.value
            set = now.value
        }
    }

    func end() {
        sliding = false
        hide()
    }

    private func hide() {
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(Self.linger))
            if !Task.isCancelled { shown = nil }
        }
    }

    /// `-linger 4` keeps it longer, because checks are slow to look.
    private static var linger: Double {
        #if DEBUG
        let asked = UserDefaults.standard.double(forKey: "linger")
        return asked > 0 ? asked : 0.9
        #else
        0.9
        #endif
    }

    /// Leaves the screen as bright as it was, unless someone has changed it elsewhere since.
    func restore() {
        if let before, let screen, abs(screen.brightness - set) < 0.03 { screen.brightness = before }
        before = nil
    }
}

struct VolumeKnob: UIViewRepresentable {
    let levels: Levels
    func makeUIView(context: Context) -> MPVolumeView {
        levels.knob.alpha = 0.001
        levels.knob.isUserInteractionEnabled = false
        levels.knob.accessibilityElementsHidden = true
        return levels.knob
    }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

struct LevelView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let levels: Levels

    var body: some View {
        ZStack {
            if let shown = levels.shown {
                HStack(spacing: 11) {
                    Image(systemName: icon(shown)).font(.system(size: 17, weight: .bold)).frame(width: 26).contentTransition(.symbolEffect(.replace))
                    Capsule().fill(.white.opacity(0.25)).frame(width: 124, height: 6)
                        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(shown.value > 0 ? 6 : 0, 124 * shown.value)) }
                    Text("\(Int((shown.value * 100).rounded()))").font(.system(size: 15, weight: .bold)).monospacedDigit().frame(width: 32, alignment: .trailing)
                }
                .foregroundStyle(theme.onStage).padding(.horizontal, 15).frame(height: 46).background(.black.opacity(0.84), in: .capsule)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                .accessibilityElement().accessibilityIdentifier("调节").accessibilityLabel(shown.kind == .volume ? "音量" : "亮度").accessibilityValue("\(Int((shown.value * 100).rounded()))")
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.18), value: levels.shown == nil)
        .sensoryFeedback(.impact(weight: .light), trigger: levels.shown.map { $0.value == 0 || $0.value == 1 } ?? false) { _, end in end }
        .allowsHitTesting(false)
    }

    private func icon(_ shown: Levels.Shown) -> String {
        switch (shown.kind, shown.value) {
        case (.volume, 0): "speaker.slash.fill"
        case (.volume, ..<0.34): "speaker.wave.1.fill"
        case (.volume, ..<0.67): "speaker.wave.2.fill"
        case (.volume, _): "speaker.wave.3.fill"
        case (.brightness, ..<0.5): "sun.min.fill"
        case (.brightness, _): "sun.max.fill"
        }
    }
}

/// Sliding up or down with one finger: on the left half for the volume, on the right half for the brightness.
struct LevelDrag: UIGestureRecognizerRepresentable {
    let levels: Levels
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let window = pan.view?.window else { return false }
            let speed = pan.velocity(in: pan.view?.window), y = pan.location(in: pan.view?.window).y - pan.translation(in: pan.view?.window).y
            // The very top and bottom belong to the system.
            return abs(speed.y) > abs(speed.x) * 1.3 && y > 26 && y < window.bounds.height - 26
        }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard let view = recognizer.view else { return }
        switch recognizer.state {
        case .began:
            let x = recognizer.location(in: view).x - recognizer.translation(in: view).x
            levels.begin(x < view.bounds.midX ? .volume : .brightness, on: view.window?.windowScene?.screen)
            recognizer.setTranslation(.zero, in: view)
        case .changed:
            // The same reach of the thumb on a small and on a large picture.
            levels.move(-recognizer.translation(in: view).y / min(360, max(200, view.bounds.height * 0.75)))
            recognizer.setTranslation(.zero, in: view)
        case .ended, .cancelled, .failed: levels.end()
        default: break
        }
    }
}
