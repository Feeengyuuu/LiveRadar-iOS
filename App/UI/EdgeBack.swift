import SwiftUI
import UIKit

extension View {
    /// Drawing a finger in from the left edge goes back. An arrow comes along, and nothing happens before the finger is lifted.
    func edgeBack(_ act: @escaping () -> Void) -> some View { modifier(EdgeBack(act: act)) }
}

private struct EdgeBack: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let act: () -> Void
    @State private var pull: CGFloat = 0
    @State private var height: CGFloat = 0
    static let enough: CGFloat = 80

    func body(content: Content) -> some View {
        let ready = pull >= Self.enough
        content
            .overlay(alignment: .topLeading) {
                Icon.back.image.font(.system(size: 18, weight: .bold)).foregroundStyle(ready ? .black : .white).frame(width: 46, height: 46)
                    .background(ready ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.7)), in: .circle).shadow(color: .black.opacity(0.3), radius: 6)
                    .scaleEffect(ready && !still ? 1.12 : 1).opacity(pull > 0 ? 1 : 0)
                    .offset(x: -50 + min(pull, 105) * 0.75, y: height - 23)
                    .animation(still ? nil : .snappy(duration: 0.2), value: ready).allowsHitTesting(false).accessibilityHidden(true)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: ready) { _, now in now }
            .gesture(EdgePan { state, moved, speed, y in
                switch state {
                case .began: height = y; pull = max(1, moved)
                case .changed: pull = max(1, moved)
                case .ended:
                    // A quick flick is enough as well. Going back to the edge takes it back.
                    let go = speed > -100 && (moved >= Self.enough || (speed > 700 && moved > 30))
                    withAnimation(still ? nil : .snappy(duration: 0.25)) { pull = 0 }
                    if go { act() }
                default: withAnimation(still ? nil : .snappy(duration: 0.25)) { pull = 0 }
                }
            })
    }
}

private struct EdgePan: UIGestureRecognizerRepresentable {
    let act: (UIGestureRecognizer.State, CGFloat, CGFloat, CGFloat) -> Void
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Lists and the official player wait. Away from the edge this one gives up at once, so they notice nothing.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = .left
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        act(recognizer.state, recognizer.translation(in: recognizer.view?.window).x, recognizer.velocity(in: recognizer.view?.window).x, recognizer.location(in: recognizer.view?.window).y)
    }
}
