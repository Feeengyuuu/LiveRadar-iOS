import RadarKit
import SwiftUI
import UIKit

/// Draws chat badges as small pictures, so that they stand in a line of text like a word.
enum BadgePainter {
    /// Every badge is this high, whatever it shows.
    static let height: CGFloat = 18
    private static let drawn = NSCache<NSString, UIImage>()

    /// `picture` is the badge's own drawing or sign once it has arrived.
    static func image(_ badge: ChatBadge, on platform: Platform, picture: UIImage?, scale: CGFloat) -> UIImage {
        let key = "\(platform.rawValue) \(badge.hashValue) \(picture != nil) \(scale)" as NSString
        if let ready = drawn.object(forKey: key) { return ready }
        let made: UIImage
        switch badge.kind {
        case .fan: made = medal(badge, on: platform, sign: picture, scale: scale)
        case _ where picture != nil: made = months(badge, on: platform).map { pictured(picture!, months: $0, on: platform, scale: scale) } ?? canvas(CGSize(width: fitted(picture!), height: height), scale) { picture!.draw(in: $0) }
        default: made = tile(badge, on: platform, scale: scale)
        }
        drawn.setObject(made, forKey: key)
        return made
    }

    private static func fitted(_ picture: UIImage) -> CGFloat { min(height * 3, picture.size.width / max(1, picture.size.height) * height) }

    private static func canvas(_ size: CGSize, _ scale: CGFloat, _ draw: (CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(CGRect(origin: .zero, size: size)) }
    }

    private static func words(_ text: String, _ size: CGFloat, _ color: UIColor, heavy: Bool = true) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: heavy ? .bold : .semibold), .foregroundColor: color])
    }
    private static func centred(_ text: NSAttributedString, in box: CGRect) {
        let size = text.size()
        text.draw(at: CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2))
    }

    // MARK: medals

    private struct Metal { var from: UIColor, to: UIColor, edge: UIColor?, chip: UIColor, number: UIColor, radius: CGFloat }

    private static func metal(_ badge: ChatBadge, _ platform: Platform) -> Metal {
        let level = badge.level ?? 0
        switch platform {
        case .bilibili:
            // The site's own steps for medals that come without their colours.
            let steps: [(UInt32, UInt32)] = [(0x5C968E, 0x5C968E), (0x5D7B9E, 0x5D7B9E), (0x8D7CA6, 0x8D7CA6), (0xBE6686, 0xBE6686), (0xC79D24, 0xC79D24), (0x1A544B, 0x529D92),
                                             (0x06154C, 0x6888F1), (0x2D0855, 0x9D9BFF), (0x7A0423, 0xE986BB), (0xFF610B, 0xFFD084)]
            let step = steps[min(steps.count - 1, max(0, (level - 1) / 4))]
            var from = badge.from ?? step.0, to = badge.to ?? step.1
            // One that has gone out is grey; darker than the site's, so that its name can be read.
            if from == 0xC0C0C0 { from = 0x8E8E96; to = 0x8E8E96 }
            return Metal(from: UIColor(rgb: from), to: UIColor(rgb: to), edge: UIColor(rgb: badge.edge == 0xC0C0C0 ? 0x8E8E96 : badge.edge ?? from), chip: .white, number: UIColor(rgb: from), radius: 3)
        case .douyu:
            let steps: [(UInt32, UInt32)] = [(0x6FA8DC, 0x4A86C8), (0x35B5A2, 0x1F9483), (0x5B8DEF, 0x3A62D8), (0x9A6BE8, 0x7540CF), (0xF0609E, 0xD5337A), (0xFF8A1F, 0xF0560A), (0xE8362C, 0xA80F1C)]
            let step = steps[min(steps.count - 1, max(0, (level - 1) / 5))]
            return Metal(from: UIColor(rgb: step.0), to: UIColor(rgb: step.1), edge: badge.edge.map { UIColor(rgb: $0) }, chip: UIColor(white: 0, alpha: 0.26), number: .white, radius: 9)
        case .huya:
            let steps: [(UInt32, UInt32)] = [(0x7FB2E5, 0x5C93CF), (0x4FB894, 0x2F9874), (0xF2A33A, 0xDB7D12), (0xF0764A, 0xD64A22), (0xD44FA0, 0xA82C7C), (0x8B4FE0, 0x5E2BB8)]
            let step = steps[min(steps.count - 1, max(0, (level - 1) / 6))]
            return Metal(from: UIColor(rgb: step.0), to: UIColor(rgb: step.1), edge: nil, chip: UIColor(rgb: 0xFFE27A), number: UIColor(rgb: 0x5A3300), radius: 5)
        default:
            let hot = level >= 15 ? (0xFE2C55 as UInt32, 0xB3123A as UInt32) : level >= 8 ? (0xF5519B, 0xD12A78) : (0x8B7CF6, 0x6450DC)
            return Metal(from: UIColor(rgb: hot.0), to: UIColor(rgb: hot.1), edge: nil, chip: UIColor(white: 1, alpha: 0.24), number: .white, radius: 9)
        }
    }

    /// Name and level on one plate: a stamped plate on Bilibili, a capsule with a dark end on Douyu, a gold tag on Huya.
    private static func medal(_ badge: ChatBadge, on platform: Platform, sign: UIImage?, scale: CGFloat) -> UIImage {
        let metal = metal(badge, platform), name = words(badge.name, 10.5, .white), level = badge.level.map { words("\($0)", 10.5, metal.number) }
        let left: CGFloat = sign == nil ? 0 : 13, plate: CGFloat = 16, inner = ceil(name.size().width) + (sign == nil ? 10 : 13), end = level.map { max(17, ceil($0.size().width) + 8) } ?? 0
        let stone = badge.edge != nil && platform == .douyu ? 11.0 : 0
        return canvas(CGSize(width: left + inner + stone + end + 1, height: height), scale) { box in
            let body = CGRect(x: left + 0.5, y: (height - plate) / 2, width: box.width - left - 1, height: plate), shape = UIBezierPath(roundedRect: body, cornerRadius: min(metal.radius, plate / 2))
            guard let page = UIGraphicsGetCurrentContext() else { return }
            page.saveGState()
            shape.addClip()
            if let fill = CGGradient(colorsSpace: nil, colors: [metal.from.cgColor, metal.to.cgColor] as CFArray, locations: nil) {
                page.drawLinearGradient(fill, start: CGPoint(x: body.minX, y: 0), end: CGPoint(x: body.maxX - end, y: 0), options: [.drawsAfterEndLocation])
            }
            let tail = CGRect(x: body.maxX - end, y: body.minY, width: end, height: plate)
            if level != nil { metal.chip.setFill(); page.fill(tail) }
            page.restoreGState()
            centred(name, in: CGRect(x: body.minX + (sign == nil ? 0 : 5), y: body.minY, width: inner - (sign == nil ? 0 : 3), height: plate))
            if stone > 0 { symbol("diamond.fill", 8, UIColor(rgb: 0xBDF3FF), in: CGRect(x: tail.minX - stone - 2, y: body.minY, width: stone, height: plate)) }
            if let level { centred(level, in: tail) }
            if let edge = metal.edge {
                let line = UIBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), cornerRadius: min(metal.radius, plate / 2))
                line.lineWidth = 1
                edge.setStroke()
                line.stroke()
            }
            // A guard's anchor sits over the left end.
            sign?.draw(in: CGRect(x: 0, y: 0, width: height, height: height))
        }
    }

    // MARK: pictures and signs

    /// How long someone has been a subscriber, where the picture alone does not say it.
    private static func months(_ badge: ChatBadge, on platform: Platform) -> Int? { badge.kind == .subscriber && platform.rawValue != "" ? badge.level.flatMap { $0 > 1 ? $0 : nil } : nil }

    private static func pictured(_ picture: UIImage, months: Int, on platform: Platform, scale: CGFloat) -> UIImage {
        let (back, ink) = sheet(platform), number = words("\(months)", 10, ink), wide = fitted(picture), whole = wide + ceil(number.size().width) + 9
        return canvas(CGSize(width: whole, height: height), scale) { box in
            back.setFill()
            UIBezierPath(roundedRect: box, cornerRadius: platform == .kick ? 2 : 5).fill()
            picture.draw(in: CGRect(x: 1.5, y: 1.5, width: wide - 3, height: height - 3))
            centred(number, in: CGRect(x: wide, y: 0, width: whole - wide - 3, height: height))
        }
    }
    private static func sheet(_ platform: Platform) -> (UIColor, UIColor) { platform == .kick ? (UIColor(rgb: 0x14210F), UIColor(rgb: 0x53FC18)) : (UIColor(rgb: 0x6A3BD0), .white) }

    private static func look(_ kind: ChatBadge.Kind, _ platform: Platform) -> (sign: String, back: UInt32, ink: UInt32) {
        switch kind {
        case .owner: ("video.fill", platform == .kick ? 0xFF1CD2 : 0xE91916, 0xFFFFFF)
        case .moderator: ("shield.lefthalf.filled", platform == .kick ? 0x00C7FF : platform == .twitch ? 0x00AD03 : 0xFF8A00, 0xFFFFFF)
        case .vip: ("diamond.fill", platform == .kick ? 0xFFC900 : 0xE005B9, platform == .kick ? 0x2B2100 : 0xFFFFFF)
        case .noble: ("crown.fill", 0x2B2233, 0xFFD76A)
        case .subscriber: ("star.fill", platform == .kick ? 0x53FC18 : 0x9146FF, platform == .kick ? 0x0B1A05 : 0xFFFFFF)
        case .founder: ("seal.fill", 0xFF8A3D, 0xFFFFFF)
        case .gifter: ("gift.fill", 0xE8366D, 0xFFFFFF)
        case .verified: ("checkmark", platform == .kick ? 0x1EFF00 : 0x9146FF, platform == .kick ? 0x0B1A05 : 0xFFFFFF)
        case .staff: ("wrench.adjustable.fill", 0x222831, 0xFFFFFF)
        case .fan, .picture: ("circle.fill", 0x8E8E96, 0xFFFFFF)
        }
    }

    private static func tile(_ badge: ChatBadge, on platform: Platform, scale: CGFloat) -> UIImage {
        let look = look(badge.kind, platform), ink = UIColor(rgb: look.ink), chinese = platform == .bilibili || platform == .douyu || platform == .huya
        // Chinese platforms write 房管 out; the others know their signs.
        let text = badge.kind == .noble ? nil : chinese ? words(badge.name, 10.5, ink) : badge.level.flatMap { $0 > 1 ? words("\($0)", 10, ink) : nil }
        let wide = height + (text.map { ceil($0.size().width) + 4 } ?? 0)
        return canvas(CGSize(width: wide, height: height), scale) { box in
            UIColor(rgb: look.back).setFill()
            UIBezierPath(roundedRect: box.insetBy(dx: 0, dy: 1), cornerRadius: platform == .kick ? 2 : 4.5).fill()
            symbol(look.sign, 10, ink, in: CGRect(x: 0, y: 0, width: height, height: height))
            if let text { centred(text, in: CGRect(x: height - 3, y: 0, width: wide - height, height: height)) }
        }
    }

    private static func symbol(_ name: String, _ size: CGFloat, _ color: UIColor, in box: CGRect) {
        guard let sign = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .bold))?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        sign.draw(at: CGPoint(x: box.midX - sign.size.width / 2, y: box.midY - sign.size.height / 2))
    }
}
