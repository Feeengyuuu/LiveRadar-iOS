import RadarKit
import SwiftUI

/// How much room a card has: two side by side on a folded phone, three on an open one. Type made very large gets a row to itself there.
nonisolated enum CardRoom: Sendable {
    case tight, middle, wide, single
    var across: Int { switch self { case .single: 1; case .tight: 2; case .middle, .wide: 3 } }
    var gap: CGFloat { self == .tight ? 9 : 11 }
}

nonisolated extension EnvironmentValues {
    @Entry var cardRoom = CardRoom.wide
}

extension View {
    /// Measures the page, so that the cards on it know their room.
    func measuresCards() -> some View { modifier(CardMeasure()) }
}

private struct CardMeasure: ViewModifier {
    @Environment(\.dynamicTypeSize) private var type
    @State private var width: CGFloat = 0
    func body(content: Content) -> some View {
        content.environment(\.cardRoom, type.isAccessibilitySize && width < 600 ? .single : width < 600 ? .tight : width < 900 ? .middle : .wide)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Cards of one size in straight rows. One layout for all counts, so cards glide into place when someone starts or stops.
struct Rows: Layout {
    var room = CardRoom.wide

    private func frames(_ width: CGFloat, _ views: Subviews) -> (list: [CGRect], height: CGFloat) {
        let across = room.across, gap = room.gap, wide = max(0, (width - gap * CGFloat(across - 1)) / CGFloat(across))
        var list = [CGRect](), y: CGFloat = 0
        for start in stride(from: 0, to: views.count, by: across) {
            let row = start..<min(start + across, views.count)
            let tall = row.map { views[$0].sizeThatFits(ProposedViewSize(width: wide, height: nil)).height }.max() ?? 0
            for place in row { list.append(CGRect(x: CGFloat(place - start) * (wide + gap), y: y, width: wide, height: tall)) }
            y += tall + gap
        }
        return (list, max(0, y - gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        return CGSize(width: width, height: frames(width, subviews).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews).list) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }
}

/// The same columns for the small cards, of which there are too many to lay out at once.
struct SmallGrid: View {
    @Environment(\.cardRoom) private var room
    let list: [Streamer]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: room.gap, alignment: .top), count: room.across), spacing: room.gap) {
            ForEach(list) { @Sendable in SmallCard($0) }
        }
    }
}
