import SwiftUI
import UIKit

/// Settings inside the player: up from below while the phone is upright, in from the right while it lies on its side, so the picture stays in sight.
/// It is laid out ahead of time and then only moved, and it follows the finger.
struct PlayerPanel<Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let title: String
    @Binding var open: Bool
    let side: Bool
    let size: CGSize
    /// Kept free for the home indicator, the keyboard and the camera.
    let inside: EdgeInsets
    @ViewBuilder let content: Content
    /// How far it is away from its place, from 0 to 1.
    @State private var away: CGFloat = 1
    @State private var ready = false
    /// Out of sight and at rest. Being beside the screen alone would not hide it from VoiceOver.
    @State private var gone = true

    private var whole: CGFloat { (side ? size.width : size.height) + 24 }

    var body: some View {
        ZStack {
            if ready {
                VStack(spacing: 0) {
                    ZStack {
                        Text(title).font(theme.heading).accessibilityAddTraits(.isHeader)
                        HStack { Spacer(); Button { open = false } label: { Text("完成").font(theme.body.weight(.semibold)).foregroundStyle(theme.text).frame(minWidth: 60, minHeight: 44).contentShape(.rect) }.buttonStyle(PressStyle()) }
                    }
                    // The system keeps the outermost edge of the screen for itself, and a button there would not answer.
                    .padding(.horizontal, 12).padding(.top, side ? max(16, 6 + inside.top) : 12)
                    .overlay(alignment: .top) { if !side { Capsule().fill(.secondary.opacity(0.45)).frame(width: 38, height: 5).padding(.top, 7) } }
                    content.contentMargins(.top, 6, for: .scrollContent).contentMargins(.bottom, 20 + inside.bottom, for: .scrollContent)
                }
                .padding(.trailing, side ? inside.trailing : 0)
                .frame(width: size.width, height: size.height)
                .background(theme.background)
                .clipShape(.rect(topLeadingRadius: theme.panelRadius, bottomLeadingRadius: side ? theme.panelRadius : 0, topTrailingRadius: side ? 0 : theme.panelRadius))
                .overlay(alignment: side ? .leading : .top) { if side { Capsule().fill(.secondary.opacity(0.45)).frame(width: 5, height: 38).padding(.leading, 6) } }
                // No shape of its own: that would become the shape of the button in it as well.
                .gesture(PanelPull(side: side) { moved in away = min(1, max(0, moved / whole)) } ended: { moved, speed in
                    if moved + speed * 0.18 > min(180, whole * 0.4) { open = false } else { settle(0, speed) }
                    if !open { settle(1, speed) }
                })
                .geometryGroup()
                .offset(x: side && !still ? away * whole : 0, y: side || still ? 0 : away * whole)
                .opacity(gone ? 0 : still ? 1 - away : 1)
                .shadow(color: .black.opacity(away < 1 ? 0.22 : 0), radius: 14)
                .allowsHitTesting(open)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(!open)
        .task {
            // Made in a quiet moment, so that the first opening has nothing left to do.
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { ready = true }
        }
        .onChange(of: open) {
            if open, !ready {
                ready = true
                Task { try? await Task.sleep(for: .milliseconds(40)); if open { settle(0) } }
            } else { settle(open ? 0 : 1) }
            if !open { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
    }

    /// Goes on at the speed the finger had.
    private func settle(_ goal: CGFloat, _ speed: CGFloat = 0) {
        guard away != goal else { return }
        if goal == 0 { gone = false }
        let push = min(12, max(-12, speed / whole / (goal - away)))
        withAnimation(still ? .easeOut(duration: 0.15) : .interpolatingSpring(duration: 0.36, bounce: 0, initialVelocity: push)) { away = goal } completion: { if away == 1, !open { gone = true } }
    }
}

/// Pulls the panel away from anywhere on it. A list first scrolls to its beginning, and sliders keep their finger.
private struct PanelPull: UIGestureRecognizerRepresentable {
    let side: Bool
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var side = false
        private weak var list: UIScrollView?
        private var slider = false
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            list = nil
            slider = false
            var view = touch.view
            while let now = view, now !== recognizer.view {
                if now is UISlider || now is UITextField { slider = true }
                if list == nil, let found = now as? UIScrollView { list = found }
                view = now.superview
            }
            return true
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view?.window)
            if side { return !slider && speed.x > abs(speed.y) * 1.3 }
            guard speed.y > abs(speed.x) * 1.3 else { return false }
            return list.map { $0.contentOffset.y <= -$0.adjustedContentInset.top + 1 } ?? true
        }
        /// Once the panel moves, the list holds still.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other === list?.panGestureRecognizer }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.side = side
        return pan
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.side = side }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let moved = recognizer.translation(in: recognizer.view?.window), speed = recognizer.velocity(in: recognizer.view?.window)
        switch recognizer.state {
        case .began, .changed: changed(side ? moved.x : moved.y)
        case .ended: ended(side ? moved.x : moved.y, side ? speed.x : speed.y)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
