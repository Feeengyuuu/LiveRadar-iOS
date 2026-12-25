import RadarKit
import SwiftUI

/// Every colour, corner, font and symbol in the app comes from here.
/// The look is a neutral placeholder until the real theme is designed.
nonisolated struct Theme: Sendable {
    var accent = Color.primary
    var onAccent = Color(uiColor: .systemBackground)
    var background = Color(uiColor: .systemGroupedBackground)
    var card = Color(uiColor: .secondarySystemGroupedBackground)
    var text = Color.primary
    var quiet = Color.secondary
    var live = Color.red
    /// The mark and the name. Fixed colours, because the system washes out the others in a bar.
    var ink = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.95, green: 0.953, blue: 0.96, alpha: 1) : UIColor(red: 0.063, green: 0.067, blue: 0.078, alpha: 1) })
    /// Behind the cards.
    var page = Color(uiColor: UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? 0.055 : 0.965, alpha: 1) })
    /// The dot in the mark.
    var mark = Color(red: 1, green: 0.165, blue: 0.208)
    var replay = Color.orange
    var star = Color.yellow
    var highlight = Color.orange
    /// The one colour of all charts. Names and logos tell things apart, not colours.
    var chart = Color.blue
    var stage = Color.black
    var onStage = Color.white
    var scrim = Color.black.opacity(0.55)

    var cardRadius: CGFloat = 14
    var controlRadius: CGFloat = 10
    var panelRadius: CGFloat = 22
    var gap: CGFloat = 12
    var edge: CGFloat = 16

    var title = Font.title2.weight(.bold)
    var heading = Font.headline
    var body = Font.subheadline
    var small = Font.caption
    var tiny = Font.caption2
    var number = Font.caption.monospacedDigit()

    func color(_ platform: Platform?) -> Color {
        switch platform {
        case .bilibili: Color(red: 0, green: 0.68, blue: 0.93)
        case .douyu: Color(red: 1, green: 0.47, blue: 0)
        case .huya: Color(red: 0.95, green: 0.66, blue: 0)
        case .douyin: Color(red: 1, green: 0.17, blue: 0.33)
        case .twitch: Color(red: 0.57, green: 0.27, blue: 1)
        case .kick: Color(red: 0.2, green: 0.7, blue: 0.05)
        case .youtube: Color(red: 0.9, green: 0, blue: 0)
        case .acfun: Color(red: 0.99, green: 0.3, blue: 0.36)
        case .kuaishou: Color(red: 1, green: 0.29, blue: 0.03)
        case .yy: Color(red: 0.98, green: 0.75, blue: 0)
        case .tiktok: Color(red: 0.99, green: 0.17, blue: 0.33)
        case .rumble: Color(red: 0.4, green: 0.68, blue: 0.2)
        case .cctv: Color(red: 0.05, green: 0.3, blue: 0.65)
        case .migu: Color(red: 0.93, green: 0.1, blue: 0.45)
        case .xiaohongshu: Color(red: 1, green: 0.14, blue: 0.26)
        case .qqsports: Color(red: 0.1, green: 0.45, blue: 0.95)
        case .espn: Color(red: 0.8, green: 0, blue: 0)
        case nil: Color.gray
        }
    }

    static let neutral = Theme()
}

nonisolated extension EnvironmentValues {
    @Entry var theme = Theme.neutral
}

/// Answers the finger at once and springs back. The system can interrupt it at any point.
struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    var scale = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(configuration.isPressed ? .snappy(duration: 0.12) : .spring(duration: 0.35, bounce: 0.25), value: configuration.isPressed)
    }
}

extension View {
    /// The spacing every text in the app shares. See `Spacing` for what goes between Chinese and Latin.
    func airy() -> some View { tracking(0.3).lineSpacing(3) }

    /// The backing of controls that float over video.
    @ViewBuilder func floatingControls() -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: .capsule) } else { background(.ultraThinMaterial, in: .capsule) }
    }

    /// The player grows out of the card that was touched. Without a card it fades in where the system can.
    @ViewBuilder func playerTransition(from id: String?, in space: Namespace.ID) -> some View {
        if let id { navigationTransition(.zoom(sourceID: id, in: space)) } else if #available(iOS 27, *) { navigationTransition(.crossFade) } else { self }
    }
}

nonisolated extension EnvironmentValues {
    @Entry var cards: Namespace.ID?
}

extension View {
    @ViewBuilder func card(_ id: String, in space: Namespace.ID?) -> some View {
        if let space { matchedTransitionSource(id: id, in: space) } else { self }
    }
}

extension GeometryProxy {
    /// Where a folding phone bends, while it is bent.
    var fold: CGRect? {
        if #available(iOS 27.1, *) { return reservedRegions(kind: .division).first { $0.isActive }?.frame }
        return nil
    }
}

extension CGRect {
    /// A bend from side to side: the phone stands half open on a table.
    var lies: Bool { width > height && midY > 120 }
    /// One from top to bottom: it is held like a book.
    var stands: Bool { height > width && midX > 200 }
}

enum Icon: String {
    case live = "play.tv"
    case follows = "person.2"
    case suggest = "wand.and.stars"
    case turn = "rectangle.2.swap"
    case site = "safari"
    case match = "trophy"
    case stats = "chart.bar.xaxis"
    case hide = "hand.thumbsdown"
    case settings = "gearshape"
    case add = "plus"
    case refresh = "arrow.clockwise"
    case search = "magnifyingglass"
    case clear = "xmark.circle.fill"
    case theme = "circle.lefthalf.filled"
    case mini = "rectangle.inset.bottomright.filled"
    case star = "star"
    case starFilled = "star.fill"
    case heat = "flame.fill"
    case clock = "clock"
    case back = "chevron.left"
    case play = "play.fill"
    case pause = "pause.fill"
    case danmakuOn = "captions.bubble.fill"
    case danmakuOff = "captions.bubble"
    case danmakuSettings = "slider.horizontal.3"
    case captionsOn = "character.bubble.fill"
    case captionsOff = "character.bubble"
    case sideChat = "sidebar.right"
    case choose = "chevron.up.chevron.down"
    case sleep = "timer"
    case quality = "sparkles.tv"
    case cellular = "cellularbars"
    case wifi = "wifi"
    case catching = "forward.fill"
    case buffer = "gauge.with.dots.needle.33percent"
    case scale = "aspectratio"
    case background = "speaker.wave.2"
    case account = "person.crop.circle"
    case replay = "play.square.stack"
    case version = "info.circle"
    case pip = "pip.enter"
    case fullscreen = "arrow.up.left.and.arrow.down.right"
    case shrink = "arrow.down.right.and.arrow.up.left"
    case trash = "trash"
    case share = "square.and.arrow.up"
    case download = "square.and.arrow.down"
    case warning = "exclamationmark.triangle"
    case offline = "moon.stars"
    case close = "xmark"
    case check = "checkmark"
    case down = "arrow.down"
    case write = "square.and.pencil"
    case together = "rectangle.split.2x2"
    case even = "square.grid.2x2"
    case sound = "speaker.wave.2.fill"
    case silent = "speaker.slash.fill"
    case more = "ellipsis"

    var image: Image { Image(systemName: rawValue) }
}

/// A platform's own app icon.
/// The middle of a platform's logo, without its tile. `flipped` is for standing on the ink colour,
/// `edged` for lying on a picture: a thin rim is drawn into the image. `night` is for a card that is dark at any time of day.
struct PlatformMark: View {
    @Environment(\.colorScheme) private var scheme
    let platform: Platform
    let height: CGFloat
    var flipped = false, edged = false, night = false
    /// How many times wider than high it may get.
    var widest = 1.9
    var body: some View {
        Image((edged ? "Edged-" : "Mark-") + platform.rawValue).resizable().scaledToFit().frame(maxWidth: height * widest).frame(height: height)
            .environment(\.colorScheme, night ? .dark : flipped ? (scheme == .dark ? .light : .dark) : scheme)
            .accessibilityHidden(true)
    }
}

struct PlatformLogo: View {
    let platform: Platform?
    let size: CGFloat
    init(_ platform: Platform?, size: CGFloat) { self.platform = platform; self.size = size }
    var body: some View {
        Group {
            if let platform, let logo = UIImage(named: "logo-\(platform.rawValue)") { Image(uiImage: logo).resizable() } else {
                Color.gray.overlay { Image(systemName: "questionmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white) }
            }
        }
        .frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.225))
        .overlay { RoundedRectangle(cornerRadius: size * 0.225).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

extension Int {
    /// 12345 becomes 1.2万.
    var brief: String {
        switch self {
        case 100_000_000...: (Double(self) / 1e8).formatted(.number.precision(.fractionLength(0...1))) + "亿"
        case 10_000...: (Double(self) / 1e4).formatted(.number.precision(.fractionLength(0...1))) + "万"
        default: String(self)
        }
    }
}

extension Date {
    /// How long ago, as 3:07 hours and minutes.
    var uptime: String {
        let minutes = max(0, Int(Date.now.timeIntervalSince(self)) / 60)
        return minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 小时 \(minutes % 60) 分"
    }
}

extension View {
    /// Ends the type of a large part here. SwiftUI reads a whole nested type in one go on the main thread, and an iPhone gives that thread
    /// only 1 MB of stack: a page made in one piece crashes there as soon as it opens.
    var sealed: AnyView { AnyView(self) }
}
