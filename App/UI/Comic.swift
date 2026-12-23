import RadarKit
import SwiftUI

/// The look of the favourites, drawn like a comic: black panels with pictures of the platform's world, thick edges and hard shadows.
enum Comic {
    static let purple = Color(red: 0.5, green: 0.27, blue: 0.9), blue = Color(red: 0, green: 0.55, blue: 0.8), yellow = Color(red: 1, green: 0.78, blue: 0.15)
    /// The platform's own drawings. Huya has none.
    static func doodle(_ platform: Platform?) -> String { "doodle-\((platform == .huya ? .douyu : platform ?? .twitch).rawValue)" }
    /// Brighter than the light pages use, for edges on black.
    static func color(_ platform: Platform?) -> Color { platform == .kick ? Color(red: 0.33, green: 0.99, blue: 0.09) : Theme.neutral.color(platform) }
}

extension View {
    /// A black panel with the platform's own scribbles, a thick edge and a hard shadow of the same colour.
    func comic(_ color: Color, doodle: Platform?, width: CGFloat = 3) -> some View {
        background {
            Color.black.overlay(alignment: .bottomTrailing) {
                Image(Comic.doodle(doodle)).resizable(resizingMode: .tile).foregroundStyle(color == .white ? .white : Comic.color(doodle))
                    // Clear where there is nothing to read, quieter under the words.
                    .mask { LinearGradient(stops: [.init(color: .white.opacity(0.4), location: 0), .init(color: .white.opacity(0.5), location: 0.45), .init(color: .white.opacity(0.95), location: 0.8)], startPoint: .leading, endPoint: .trailing) }
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(color, lineWidth: width) }
        .background { RoundedRectangle(cornerRadius: 12).fill(color.mix(with: .black, by: 0.35)).offset(x: 5, y: 5) }
        .padding(.trailing, 5).padding(.bottom, 5)
        .contentShape(.rect(cornerRadius: 12)).contentShape(.contextMenuPreview, .rect(cornerRadius: 12))
    }
}

struct ComicHeading: View {
    let name: String, icon: String, count: Int, color: Color
    init(_ name: String, _ icon: String, _ count: Int, _ color: Color) { self.name = name; self.icon = icon; self.count = count; self.color = color }
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .black)).foregroundStyle(.white).frame(width: 30, height: 30).background(.black, in: .circle)
                .background { Circle().fill(color).offset(x: 2.5, y: 2.5) }
            Text(name).font(.system(size: 22, weight: .black))
            Text("\(count)").font(.system(size: 20, weight: .heavy)).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}
