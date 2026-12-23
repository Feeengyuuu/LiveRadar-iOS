import CoreText
import UIKit

enum DanmakuFont: String, Codable, CaseIterable, Identifiable {
    // The stored names stay as they were, or saved settings could not be read.
    case bilibili = "哔哩哔哩", standard = "斗鱼黑体", system = "苹方", imported = "导入的字体"
    var id: Self { self }
    var name: String { switch self { case .bilibili: "哔哩哔哩黑体"; case .standard: "清晰黑体"; case .system: "苹方细体"; case .imported: rawValue } }
}

/// Finds the danmaku font. Real weights are used throughout: thickened thin ones clot at this size.
final class FontShelf {
    static let shared = FontShelf()
    private(set) var importedName: String?
    /// SimHei, which Bilibili's own page asks for. It may not be passed on, so copies for others come without it.
    private let simHei = RoomStore.fresh ? nil : Bundle.main.url(forResource: "simhei", withExtension: "ttf").flatMap { register($0) }
    var available: [DanmakuFont] { DanmakuFont.allCases.filter { $0 == .bilibili ? simHei != nil : $0 != .imported || importedName != nil } }
    private var folder: URL { .applicationSupportDirectory.appending(path: "Font") }

    init() {
        if let file = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { importedName = Self.register(file) }
    }

    /// The font, and how much to thicken it in percent of its size.
    func font(_ options: DanmakuOptions) -> (UIFont, Double) {
        if options.font == .imported, let importedName, let font = UIFont(name: importedName, size: options.size) { return (font, options.bold ? 2 : 0) }
        // It has one weight. This much is what a browser adds to make it bold.
        if options.font == .bilibili, let simHei, let font = UIFont(name: simHei, size: options.size) { return (font, options.bold ? 3.3 : 0) }
        let thin = options.font == .system
        return (.systemFont(ofSize: options.size, weight: options.bold ? (thin ? .medium : .semibold) : (thin ? .light : .medium)), 0)
    }

    func use(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        guard data.count < 60 << 20 else { throw CocoaError(.fileReadTooLarge) }
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: "danmaku.\(file.pathExtension)")
        try data.write(to: copy)
        guard let name = Self.register(copy) else {
            try? FileManager.default.removeItem(at: folder)
            importedName = nil
            throw CocoaError(.fileReadCorruptFile)
        }
        importedName = name
        return UIFont(name: name, size: 12)?.familyName ?? name
    }

    nonisolated private static func register(_ file: URL) -> String? {
        CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        guard let first = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        return CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String
    }
}
