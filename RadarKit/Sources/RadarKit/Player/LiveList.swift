import AVFoundation
import Foundation

/// Rewrites live playlists so that the system player stays close to live.
///
/// Twitch and Kick cut pieces of about two seconds but announce up to six. The system player keeps three announced lengths
/// away from live, which makes eighteen seconds of six. They also offer the next pieces early, under names that it does not know.
public final class LiveList: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "liveradar-list"
    private let headers: [String: String]
    private let queue = DispatchQueue(label: "LiveRadar.list")
    /// What each playlist was told so far. The player drops the stream when a length changes afterwards.
    private var told = [String: Told]()
    struct Told: Equatable { var longest = 0; var guesses = [Int: Double]() }

    public init(headers: [String: String]) { self.headers = headers }

    /// The player asks this object for playlists, and the network for everything else.
    public func asset(_ url: URL, options: [String: Any]?) -> AVURLAsset {
        let asset = AVURLAsset(url: Self.swap(url, to: Self.scheme) ?? url, options: options)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    static func swap(_ url: URL, to scheme: String) -> URL? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        parts?.scheme = scheme
        return parts?.url
    }

    public func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let asked = request.request.url, asked.scheme == Self.scheme, let real = Self.swap(asked, to: "https") else { return false }
        nonisolated(unsafe) let request = request
        Task {
            do {
                let text = try await HTTP.text(real.absoluteString, headers: headers)
                guard text.hasPrefix("#EXTM3U") else { throw LiveError.unreadable("播放列表") }
                queue.async { [self] in
                    guard !request.isCancelled else { return }
                    var memory = told[real.path] ?? Told()
                    let data = Data(Self.rewrite(text, at: real, &memory).utf8)
                    told[real.path] = memory
                    request.contentInformationRequest?.contentType = "public.m3u-playlist"
                    request.contentInformationRequest?.contentLength = Int64(data.count)
                    request.contentInformationRequest?.isByteRangeAccessSupported = false
                    request.dataRequest?.respond(with: data)
                    request.finishLoading()
                }
            } catch { queue.async { if !request.isCancelled { request.finishLoading(with: error) } } }
        }
        return true
    }

    static func rewrite(_ text: String, at url: URL, _ told: inout Told) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let master = lines.contains { $0.hasPrefix("#EXT-X-STREAM-INF:") }
        let lengths = lines.compactMap { $0.hasPrefix("#EXTINF:") ? Double($0.dropFirst(8).prefix { $0 != "," }) : nil }
        told.longest = max(told.longest, Int((lengths.max() ?? 2).rounded(.up)))
        // The length of an early piece is a guess, which only holds where all pieces are alike.
        let even = (lengths.max() ?? 0) - (lengths.min() ?? 0) < 0.12
        var number = lines.first { $0.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") }.flatMap { Int($0.dropFirst(22)) } ?? 0
        told.guesses = told.guesses.filter { $0.key >= number }
        func full(_ address: String) -> URL? { URL(string: address, relativeTo: url)?.absoluteURL }
        var out = [String]()
        for line in lines {
            if line.hasPrefix("#EXT-X-TARGETDURATION:") { out.append("#EXT-X-TARGETDURATION:\(told.longest)"); continue }
            if let early = ["#EXT-X-TWITCH-PREFETCH:", "#EXT-X-PREFETCH:"].first(where: line.hasPrefix) {
                guard even || told.guesses[number] != nil, let next = full(String(line.dropFirst(early.count))) else { continue }
                let guess = told.guesses[number] ?? lengths.last ?? 2
                told.guesses[number] = guess
                out += ["#EXTINF:\(String(format: "%.3f", guess)),live", next.absoluteString]
                number += 1
                continue
            }
            if line.hasPrefix("#EXTINF:"), let guess = told.guesses[number] { out.append("#EXTINF:\(String(format: "%.3f", guess)),live"); continue }
            if line.hasPrefix("#") {
                if let inside = line.firstMatch(#"URI="([^"]*)""#), let whole = full(inside) {
                    let playlist = master && line.hasPrefix("#EXT-X-MEDIA:")
                    out.append(line.replacingOccurrences(of: "URI=\"\(inside)\"", with: "URI=\"\((playlist ? swap(whole, to: scheme) ?? whole : whole).absoluteString)\""))
                } else { out.append(line) }
                continue
            }
            number += 1
            guard let whole = full(line) else { continue }
            out.append((master ? swap(whole, to: scheme) ?? whole : whole).absoluteString)
        }
        return out.joined(separator: "\n") + "\n"
    }
}
