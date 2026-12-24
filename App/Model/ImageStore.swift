import ImageIO
import SwiftUI
import UIKit

/// Downloads pictures once, at the size they are shown.
final class ImageStore {
    static let shared = ImageStore()
    private let memory = NSCache<NSString, UIImage>()
    private var loading: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 300 << 20, directory: .cachesDirectory.appending(path: "Pictures"))
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 15
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    private let emotes = NSCache<NSString, Emote>()
    private var coming: [String: Task<Emote?, Never>] = [:]
    /// Kept apart from the pictures, because one of these can hold dozens of frames.
    nonisolated static let emotePixels = 96
    /// Gifts are shown larger than what stands in a line of text.
    nonisolated static let giftPixels = 168

    init() {
        memory.totalCostLimit = 80 << 20
        emotes.totalCostLimit = 90 << 20
    }

    func emote(_ url: URL, pixels: Int = emotePixels) -> Emote? { emotes.object(forKey: name(url, pixels, false) as NSString) }

    func loadEmote(_ url: URL, pixels: Int = emotePixels) async -> Emote? {
        let name = name(url, pixels, false)
        if let ready = emote(url, pixels: pixels) { return ready }
        if let task = coming[name] { return await task.value }
        let task = Task { [session] () -> Emote? in
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 12 << 20 else { return nil }
            return await Self.unpack(data, pixels)
        }
        coming[name] = task
        let ready = await task.value
        coming[name] = nil
        if let ready { emotes.setObject(ready, forKey: name as NSString, cost: ready.cost) }
        return ready
    }

    @concurrent nonisolated private static func unpack(_ data: Data, _ pixels: Int) async -> Emote? { Emote(data, pixels: pixels) }

    private func name(_ url: URL, _ pixels: Int, _ bare: Bool) -> String { "\(bare ? "bare " : "")\(pixels) \(url.absoluteString)" }

    func cached(_ url: URL, pixels: Int, bare: Bool = false) -> UIImage? { memory.object(forKey: name(url, pixels, bare) as NSString) }

    func load(_ url: URL, pixels: Int, bare: Bool = false) async -> UIImage? {
        let name = name(url, pixels, bare)
        if let ready = memory.object(forKey: name as NSString) { return ready }
        if let task = loading[name] { return await task.value }
        let task = Task { [session] () -> UIImage? in
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 20 << 20 else { return nil }
            return await Self.decode(data, pixels, bare)
        }
        loading[name] = task
        let image = await task.value
        loading[name] = nil
        if let image { memory.setObject(image, forKey: name as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4)) }
        return image
    }

    @concurrent nonisolated private static func decode(_ data: Data, _ pixels: Int, _ bare: Bool) async -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: bare ? lifted($0) : $0) }
    }

    /// Takes a crest off the plain square it was saved on. One that is transparent already, or lies on a picture, stays as it is.
    nonisolated static func lifted(_ image: CGImage) -> CGImage {
        let wide = image.width, high = image.height
        guard wide > 8, high > 8, let page = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        page.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
        guard let bytes = page.data?.bindMemory(to: UInt8.self, capacity: wide * high * 4) else { return image }
        func far(_ at: Int, _ other: Int) -> Int { (0..<3).map { abs(Int(bytes[at * 4 + $0]) - Int(bytes[other * 4 + $0])) }.max()! }
        let corners = [0, wide - 1, (high - 1) * wide, high * wide - 1]
        guard corners.allSatisfy({ bytes[$0 * 4 + 3] > 250 && far($0, 0) < 14 }) else { return image }
        let back = (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
        func off(_ at: Int) -> Int { max(abs(Int(bytes[at * 4]) - back.0), abs(Int(bytes[at * 4 + 1]) - back.1), abs(Int(bytes[at * 4 + 2]) - back.2)) }
        var seen = [Bool](repeating: false, count: wide * high), todo = corners, gone = 0
        while let at = todo.popLast() {
            guard !seen[at] else { continue }
            seen[at] = true
            let far = off(at)
            guard far < 60 else { continue }
            // Between the ground and the drawing the colour fades, and so does what is left of it.
            let left = far < 22 ? 0 : (far - 22) * 255 / 38
            for part in 0..<4 { bytes[at * 4 + part] = UInt8(Int(bytes[at * 4 + part]) * left / 255) }
            if far >= 22 { continue }
            gone += 1
            let x = at % wide, y = at / wide
            if x > 0 { todo.append(at - 1) }
            if x < wide - 1 { todo.append(at + 1) }
            if y > 0 { todo.append(at - wide) }
            if y < high - 1 { todo.append(at + wide) }
        }
        // Nearly nothing left means that the ground was the drawing.
        guard gone < wide * high * 97 / 100 else { return image }
        return page.makeImage() ?? image
    }
}

struct RemoteImage: View {
    let url: URL?
    let pixels: Int
    /// A drawing with nothing behind it, whole and as it is.
    var bare = false
    @State private var image: UIImage?
    @State private var shown: URL?

    var body: some View {
        // A plain colour sets the size, so a picture never stretches its container.
        Color.gray.opacity(bare ? 0 : 0.18)
            .overlay { if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: bare ? .fit : .fill) } }
            .clipShape(Rectangle().inset(by: bare ? -3 : 0))
            .task(id: url) {
                guard let url else { image = nil; return }
                if let ready = ImageStore.shared.cached(url, pixels: pixels, bare: bare) { image = ready; shown = url; return }
                // The old picture stays until the new one is here.
                if let next = await ImageStore.shared.load(url, pixels: pixels, bare: bare), !Task.isCancelled { image = next; shown = url } else if shown?.path() != url.path() { image = nil }
            }
    }
}
