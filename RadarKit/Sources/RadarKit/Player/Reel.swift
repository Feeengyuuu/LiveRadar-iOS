import AVFoundation
import Foundation

/// A recording whose picture and sound lie in files of their own, each with a short index of its pieces.
///
/// The whole file of a long recording begins with a table of every picture, which is many megabytes and has to be there before anything is shown.
public struct Reel: Sendable, Hashable {
    public struct Track: Sendable, Hashable {
        public let url: URL, codecs: String, bandwidth: Int
        /// Where the decoder's settings and the index lie in the file, both ends included.
        let head: ClosedRange<Int>, index: ClosedRange<Int>
        public init?(url: URL?, codecs: String, bandwidth: Int, head: String, index: String) {
            guard let url, let head = Self.range(head), let index = Self.range(index), index.count < 4 << 20 else { return nil }
            (self.url, self.codecs, self.bandwidth, self.head, self.index) = (url, codecs, bandwidth, head, index)
        }
        static func range(_ text: String) -> ClosedRange<Int>? {
            let ends = text.split(separator: "-").compactMap { Int($0) }
            return ends.count == 2 && ends[0] <= ends[1] ? ends[0]...ends[1] : nil
        }
    }
    public let picture: Track, sound: Track?, width: Int, height: Int
    public init(picture: Track, sound: Track?, width: Int, height: Int) {
        (self.picture, self.sound, self.width, self.height) = (picture, sound, width, height)
    }

    struct Piece: Equatable { let start: Int, size: Int, seconds: Double }

    /// The pieces that an index names. `after` is the place in the file where the index ends.
    static func pieces(_ data: [UInt8], after end: Int) -> [Piece]? {
        func number(_ at: Int, _ size: Int) -> Int? {
            guard at >= 0, at + size <= data.count else { return nil }
            return Int(exactly: data[at..<at + size].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        }
        guard data.count > 32, Array(data[4..<8]) == Array("sidx".utf8), let scale = number(16, 4), scale > 0 else { return nil }
        let long = data[8] > 0, offsets = long ? 28 : 24, rest = long ? 36 : 28
        guard let gap = number(offsets, long ? 8 : 4), gap < 1 << 40, let count = number(rest + 2, 2), count > 0 else { return nil }
        var out = [Piece](), place = end + 1 + gap
        for index in 0..<count {
            let at = rest + 4 + index * 12
            // One that points to a further index has its highest bit set.
            guard at + 12 <= data.count, let size = number(at, 4), size > 0, size < 1 << 31, let length = number(at + 4, 4) else { return nil }
            out.append(Piece(start: place, size: size, seconds: Double(length) / Double(scale)))
            place += size
        }
        return out
    }

    static func playlist(_ track: Track, _ pieces: [Piece]) -> String {
        let longest = Int((pieces.map(\.seconds).max() ?? 1).rounded(.up))
        var out = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(max(1, longest))", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-INDEPENDENT-SEGMENTS",
                   "#EXT-X-MAP:URI=\"\(track.url.absoluteString)\",BYTERANGE=\"\(track.head.count)@\(track.head.lowerBound)\""]
        for piece in pieces { out += ["#EXTINF:\(String(format: "%.5f", piece.seconds)),", "#EXT-X-BYTERANGE:\(piece.size)@\(piece.start)", track.url.absoluteString] }
        return (out + ["#EXT-X-ENDLIST", ""]).joined(separator: "\n")
    }

    var master: String {
        var out = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-INDEPENDENT-SEGMENTS"]
        if sound != nil { out.append("#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"sound\",NAME=\"sound\",DEFAULT=YES,AUTOSELECT=YES,URI=\"\(ReelList.scheme)://reel/sound.m3u8\"") }
        let codecs = [picture.codecs, sound?.codecs].compactMap(\.self).joined(separator: ",")
        out.append("#EXT-X-STREAM-INF:BANDWIDTH=\(max(1, picture.bandwidth + (sound?.bandwidth ?? 0))),CODECS=\"\(codecs)\",RESOLUTION=\(width)x\(height)\(sound == nil ? "" : ",AUDIO=\"sound\"")")
        return (out + ["\(ReelList.scheme)://reel/picture.m3u8", ""]).joined(separator: "\n")
    }
}

/// Tells the system player about a `Reel` as if it were an ordinary playlist. The pieces themselves it gets from the platform.
public final class ReelList: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "liveradar-reel"
    private let reel: Reel, headers: [String: String]
    private let queue = DispatchQueue(label: "LiveRadar.reel")

    public init(_ reel: Reel, headers: [String: String]) { (self.reel, self.headers) = (reel, headers) }

    /// Keep this object for as long as the asset is used.
    public func asset() -> AVURLAsset {
        let asset = AVURLAsset(url: URL(string: "\(Self.scheme)://reel/master.m3u8")!, options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers])
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func text(_ name: String) async throws -> String {
        if name == "master.m3u8" { return reel.master }
        guard let track = name == "sound.m3u8" ? reel.sound : reel.picture else { throw LiveError.unreadable("录像") }
        var request = try HTTP.request(track.url.absoluteString, headers: headers)
        request.setValue("bytes=\(track.index.lowerBound)-\(track.index.upperBound)", forHTTPHeaderField: "Range")
        let (data, answer) = try await HTTP.send(request)
        guard answer.statusCode == 206, let pieces = Reel.pieces([UInt8](data), after: track.index.upperBound) else { throw LiveError.unreadable("录像目录") }
        return Reel.playlist(track, pieces)
    }

    public func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let asked = request.request.url, asked.scheme == Self.scheme else { return false }
        nonisolated(unsafe) let request = request
        Task {
            do {
                let data = Data(try await text(asked.lastPathComponent).utf8)
                queue.async {
                    guard !request.isCancelled else { return }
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
}
