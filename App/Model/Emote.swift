import ImageIO
import SwiftUI
import UIKit

/// A chat picture with all of its frames.
nonisolated final class Emote: Sendable {
    let frames: [UIImage]
    /// When each frame ends, in seconds.
    let ends: [Double]
    var still: UIImage { frames[0] }
    var moves: Bool { frames.count > 1 }
    var length: Double { ends.last ?? 0 }
    var cost: Int { frames.count * Int(still.size.width * still.size.height * still.scale * still.scale) * 4 }

    init?(_ data: Data, pixels: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let count = CGImageSourceGetCount(source), most = 90, step = max(1, Int((Double(count) / Double(most)).rounded(.up)))
        // The limit is for the height; wide banners keep as many lines as the others.
        let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], wide = (first?[kCGImagePropertyPixelWidth] as? Double ?? 1) / max(1, first?[kCGImagePropertyPixelHeight] as? Double ?? 1)
        let longest = Int(Double(count > 40 ? min(pixels, max(80, pixels * 2 / 3)) : pixels) * min(5, max(1, wide)))
        var frames = [UIImage](), ends = [Double](), clock = 0.0
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longest, kCGImageSourceShouldCacheImmediately: true]
        for index in 0..<count {
            clock += Self.delay(source, index)
            // Very long ones lose every other frame, not their speed.
            if index % step == 0, let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
                frames.append(UIImage(cgImage: image))
                ends.append(clock)
            } else if !ends.isEmpty { ends[ends.count - 1] = clock }
        }
        guard !frames.isEmpty else { return nil }
        self.frames = frames
        self.ends = ends
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let all = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        for (kind, exact, plain) in [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
                                     (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
                                     (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime)] {
            guard let some = all?[kind] as? [CFString: Any] else { continue }
            let time = (some[exact] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? some[plain] as? Double ?? 0
            // Browsers treat next to nothing as a tenth of a second, and the pictures are made for that.
            return time < 0.011 ? 0.1 : time
        }
        return 0.1
    }

    func frame(at time: Double) -> UIImage {
        guard moves, length > 0 else { return still }
        let place = time.truncatingRemainder(dividingBy: length)
        return frames[ends.firstIndex { place < $0 } ?? 0]
    }

    /// The same, played by the system for a layer.
    func animation() -> CAKeyframeAnimation {
        let play = CAKeyframeAnimation(keyPath: "contents")
        play.values = frames.compactMap(\.cgImage)
        play.keyTimes = [0] + ends.map { NSNumber(value: $0 / length) }
        play.calculationMode = .discrete
        play.duration = length
        play.repeatCount = .infinity
        play.isRemovedOnCompletion = false
        return play
    }
}

/// Marks where in a text a moving picture stands.
nonisolated struct EmoteMark: TextAttribute { let url: URL }

/// Draws a text as usual, with every marked picture at the frame that is due.
nonisolated struct EmoteRenderer: TextRenderer {
    let emotes: [URL: Emote]
    let time: Double
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                if let mark = run[EmoteMark.self], let emote = emotes[mark.url] {
                    context.draw(Image(uiImage: emote.frame(at: time)), in: run.typographicBounds.rect)
                } else { context.draw(run) }
            }
        }
    }
}
