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

    private let emotes = NSCache<NSURL, Emote>()
    private var coming: [URL: Task<Emote?, Never>] = [:]
    /// Kept apart from the pictures, because one of these can hold dozens of frames.
    nonisolated static let emotePixels = 96

    init() {
        memory.totalCostLimit = 80 << 20
        emotes.totalCostLimit = 90 << 20
    }

    func emote(_ url: URL) -> Emote? { emotes.object(forKey: url as NSURL) }

    func loadEmote(_ url: URL) async -> Emote? {
        if let ready = emote(url) { return ready }
        if let task = coming[url] { return await task.value }
        let task = Task { [session] () -> Emote? in
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 12 << 20 else { return nil }
            return await Self.unpack(data)
        }
        coming[url] = task
        let ready = await task.value
        coming[url] = nil
        if let ready { emotes.setObject(ready, forKey: url as NSURL, cost: ready.cost) }
        return ready
    }

    @concurrent nonisolated private static func unpack(_ data: Data) async -> Emote? { Emote(data, pixels: emotePixels) }

    private func name(_ url: URL, _ pixels: Int) -> String { "\(pixels) \(url.absoluteString)" }

    func cached(_ url: URL, pixels: Int) -> UIImage? { memory.object(forKey: name(url, pixels) as NSString) }

    func load(_ url: URL, pixels: Int) async -> UIImage? {
        let name = name(url, pixels)
        if let ready = memory.object(forKey: name as NSString) { return ready }
        if let task = loading[name] { return await task.value }
        let task = Task { [session] () -> UIImage? in
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 20 << 20 else { return nil }
            return await Self.decode(data, pixels)
        }
        loading[name] = task
        let image = await task.value
        loading[name] = nil
        if let image { memory.setObject(image, forKey: name as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4)) }
        return image
    }

    @concurrent nonisolated private static func decode(_ data: Data, _ pixels: Int) async -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

struct RemoteImage: View {
    let url: URL?
    let pixels: Int
    @State private var image: UIImage?
    @State private var shown: URL?

    var body: some View {
        // A plain colour sets the size, so a picture never stretches its container.
        Color.gray.opacity(0.18)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: url) {
                guard let url else { image = nil; return }
                if let ready = ImageStore.shared.cached(url, pixels: pixels) { image = ready; shown = url; return }
                // The old picture stays until the new one is here.
                if let next = await ImageStore.shared.load(url, pixels: pixels), !Task.isCancelled { image = next; shown = url } else if shown?.path() != url.path() { image = nil }
            }
    }
}
