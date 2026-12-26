import Foundation
import Network
import Observation
import RadarKit
import SwiftUI

enum DanmakuDensity: String, Codable, CaseIterable, Identifiable { case sparse = "稀疏", normal = "标准", dense = "密集"; var id: Self { self } }
enum DanmakuStyle: String, Codable, CaseIterable, Identifiable { case soft = "柔影", outline = "描边", shadow = "投影", plain = "无"; var id: Self { self } }
enum VideoScale: String, Codable, CaseIterable, Identifiable {
    case fit = "适应屏幕", fill = "填满屏幕", stretch = "拉伸", wide = "16:9", classic = "4:3", tall = "9:16"
    var id: Self { self }
}
enum QualityLimit: Int, Codable, CaseIterable, Identifiable {
    case smooth = 1, high = 3, fullHD = 4, source = 5
    var id: Self { self }
    var name: String { switch self { case .smooth: "流畅"; case .high: "高清"; case .fullHD: "超清"; case .source: "原画" } }
}
enum Latency: String, Codable, CaseIterable, Identifiable {
    case low = "低延迟", normal = "标准", steady = "更稳"
    var id: Self { self }
    var seconds: Double { switch self { case .low: 0.6; case .normal: 1.1; case .steady: 3.5 } }
    /// How far from live the system player plays, in seconds. Nil leaves it to the system.
    var distance: Double? { switch self { case .low: 3; case .normal: 4.5; case .steady: nil } }

    /// How our own player then stays close to live.
    func chase(cellular: Bool) -> Chase {
        let cushion = cellular ? 0.7 : 0
        return switch self {
        case .low: Chase(floor: 0.3, top: 1.08, captions: 1, cushion: cushion)
        case .normal: Chase(floor: 0.5, top: 1.05, captions: 2.5, cushion: cushion)
        case .steady: Chase(floor: 2.5, top: 1.03, captions: 2.5, cushion: cushion)
        }
    }
}

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system = "跟随系统", light = "浅色", dark = "深色"
    var id: Self { self }
    /// Nil leaves it to the phone.
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

struct DanmakuOptions: Codable, Equatable {
    var on = true
    var opacity = 0.85
    /// 1 is as fast as Bilibili Live.
    var speed = 1.2
    var size = 30.0
    /// The share of the picture's height that danmaku may use.
    var area = 0.5
    var density = DanmakuDensity.normal
    var font = DanmakuFont.bilibili
    var style = DanmakuStyle.outline
    var bold = true
    var white = false
    var highlights = true
    var gifts = false
    /// Comments wait for a picture that trails behind.
    var follows = true
    var words: [String] = []
    var patterns: [String] = []
    /// Viewers who are not shown, as "platform|name".
    var people: [String] = []
}

enum MosaicStyle: String, Codable { case main, even }

/// Which gifts the chat mentions.
enum GiftShow: String, Codable, CaseIterable, Identifiable {
    case all = "全部", worth = "1 元以上", off = "不显示"
    var id: Self { self }
    /// A gift whose worth nobody knows counts as one that has some.
    func shows(_ yuan: Double?) -> Bool { switch self { case .all: true; case .worth: (yuan ?? 1) >= 1; case .off: false } }
}

struct AppOptions: Codable, Equatable {
    var danmaku = DanmakuOptions()
    var captions = CaptionOptions()
    var talk = TalkOptions()
    var wifiQuality = QualityLimit.source
    var cellularQuality = QualityLimit.high
    var latency = Latency.normal
    var scale = VideoScale.fit
    var autoPiP = true
    var backgroundAudio = true
    /// The system's small window shows comments and captions. It then has no pause button.
    var wordsInWindow = true
    var sideChat = true
    /// How several rooms share the screen.
    var mosaic = MosaicStyle.main
    /// Paid words and gifts as cards on a picture that fills the screen.
    var cards = true
    /// How solid those are, so that the picture shows through.
    var cardOpacity = 0.6
    var gifts = GiftShow.worth
    var showReplays = true
    var appearance = Appearance.system
    /// Leaving a room keeps it playing in a corner of the app.
    var miniPlayer = true
    /// Keeps, on this device, how long what was watched.
    var recordsWatching = true
}

extension Notification.Name { static let networkChanged = Notification.Name("networkChanged") }

@Observable final class Preferences {
    static let shared = Preferences()
    var options: AppOptions { didSet { if options != oldValue { save() } } }
    private(set) var onCellular = false
    /// Whether there is a network at all. Until the system has said so there is thought to be one.
    private(set) var online = true { didSet { if online != oldValue { NotificationCenter.default.post(name: .networkChanged, object: nil) } } }
    @ObservationIgnored private let monitor = NWPathMonitor()
    private static let key = "options"

    init() {
        options = Self.load(UserDefaults.standard.data(forKey: Self.key))
        // The default used to be 18 and was stored along with everything else. Any other size was chosen by hand and stays.
        if !UserDefaults.standard.bool(forKey: "size30") {
            UserDefaults.standard.set(true, forKey: "size30")
            if options.danmaku.size == 18 { options.danmaku.size = 30; save() }
        }
        // The same for the font. One picked by hand stays.
        if !UserDefaults.standard.bool(forKey: "bilibiliFont") {
            UserDefaults.standard.set(true, forKey: "bilibiliFont")
            if options.danmaku.font == .standard { options.danmaku.font = .bilibili; save() }
        }
        if options.danmaku.font == .bilibili, !FontShelf.shared.available.contains(.bilibili) { options.danmaku.font = .standard }
        // Speeds used to be counted from a slower pace, so an old number no longer means what it did.
        if !UserDefaults.standard.bool(forKey: "bilibiliPace") {
            UserDefaults.standard.set(true, forKey: "bilibiliPace")
            if options.danmaku.speed != DanmakuOptions().speed { options.danmaku.speed = DanmakuOptions().speed; save() }
        }
        monitor.pathUpdateHandler = { path in
            let cellular = path.isExpensive, online = path.status != .unsatisfied
            Task { @MainActor in
                // First the kind of network: what plays again goes by its quality.
                Preferences.shared.onCellular = cellular
                Preferences.shared.online = online
            }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    var maxRank: Int { (onCellular ? options.cellularQuality : options.wifiQuality).rawValue }

    #if DEBUG
    /// For the rehearsal of an outage.
    func pretend(online: Bool) { self.online = online }
    #endif

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: Self.key) }

    /// Saved values are laid over the defaults, so options added later start at their default.
    static func load(_ data: Data?) -> AppOptions {
        let fresh = AppOptions()
        guard let data, let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as? [String: Any] else { return fresh }
        func lay(_ over: [String: Any], on base: [String: Any]) -> [String: Any] {
            base.merging(over) { old, new in
                if let old = old as? [String: Any], let new = new as? [String: Any] { return lay(new, on: old) }
                return new
            }
        }
        guard let joined = try? JSONSerialization.data(withJSONObject: lay(saved, on: base)) else { return fresh }
        return (try? JSONDecoder().decode(AppOptions.self, from: joined)) ?? fresh
    }
}
