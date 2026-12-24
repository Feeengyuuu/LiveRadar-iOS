import SwiftUI
import UIKit

/// How far a page has been moved to the side. Only what moves reads it, so the page itself is not made again for every step of the finger.
@Observable final class SideShift {
    var x: CGFloat = 0
    @ObservationIgnored fileprivate var coming: Task<Void, Never>?
}

extension View {
    /// Moves along with the finger.
    func slides(_ slide: SideShift) -> some View { modifier(Slides(slide: slide)) }
    /// A swipe to the left goes on to the next one, one to the right goes back. Where there is none the page only gives a little, and the card under the finger still does not open.
    func turns(_ slide: SideShift, back: Bool, on: Bool, turn: @escaping (Int) -> Void) -> some View { modifier(SideTurn(slide: slide, back: back, on: on, turn: turn)) }
}

private struct Slides: ViewModifier {
    let slide: SideShift
    func body(content: Content) -> some View { content.offset(x: slide.x).opacity(1 - min(0.75, abs(slide.x) / 200)) }
}

private struct SideTurn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let slide: SideShift, back: Bool, on: Bool
    let turn: (Int) -> Void

    func body(content: Content) -> some View {
        content.gesture(SidePan { moved in
            slide.coming?.cancel()
            if !still { slide.x = moved * ((moved > 0 ? back : on) ? 0.45 : 0.12) }
        } ended: { moved, speed in
            let goal = moved + speed * 0.2, step = moved < 0 ? 1 : -1
            // A quick flick is enough. Going back to where it began takes it back.
            guard abs(moved) > 24, goal * moved > 0, abs(goal) > 110, step > 0 ? on : back else { return withAnimation(.snappy(duration: 0.25)) { slide.x = 0 } }
            // The new page starts on the other side. Its cards are simply there, instead of each finding its own way.
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { turn(step); slide.x = still ? 0 : CGFloat(step) * 130 }
            guard !still else { return }
            slide.coming = Task {
                // Once it has been drawn over there.
                try? await Task.sleep(for: .milliseconds(20))
                if !Task.isCancelled { withAnimation(.snappy(duration: 0.28)) { slide.x = 0 } }
            }
        })
    }
}

private struct SidePan: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var lists: [UIScrollView] = []
        /// Text fields and rows that scroll sideways keep the swipe for themselves.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            lists = []
            var view = touch.view
            while let now = view {
                if now is UITextField { return false }
                if let list = now as? UIScrollView {
                    if list.contentSize.width > list.bounds.width + 1 { return false }
                    lists.append(list)
                }
                if now === recognizer.view { break }
                view = now.superview
            }
            return true
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view?.window)
            return abs(speed.x) > abs(speed.y) * 1.5
        }
        /// Once the page moves to the side, it does not scroll.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { lists.contains { $0.panGestureRecognizer === other } }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let moved = recognizer.translation(in: recognizer.view?.window).x
        switch recognizer.state {
        case .began, .changed: changed(moved)
        case .ended: ended(moved, recognizer.velocity(in: recognizer.view?.window).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
