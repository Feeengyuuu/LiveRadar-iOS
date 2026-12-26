import Foundation

/// Follows a live playlist and hands on its pieces while they are still being made.
///
/// Twitch and Kick, which runs on Amazon's version of the same service, name the next two pieces before they exist. Whoever asks for one gets
/// its bytes as they come from the streamer. The one after it is asked for in advance, so that nothing is lost between two of them.
enum PieceFeed {
    enum Event: Sendable {
        /// A piece begins, whose first picture was taken at this moment, in seconds since 1970. Some streams are seconds off, and tell better beside the picture.
        case begin(Double)
        case bytes(Data)
        case end
        /// How far the platform's clock is ahead of this device's.
        case clock(Double)
        /// How many seconds come at once: a whole piece where the next ones are not named early, otherwise none to speak of.
        case grain(Double)
        /// The platform starts, or ends, an advertisement in place of the stream.
        case ad(Bool)
    }
    private struct Open { let piece: PlaylistSound.Piece, bytes: AsyncThrowingStream<Data, any Error> }

    static func events(_ source: StreamSource) -> AsyncThrowingStream<Event, any Error> {
        AsyncThrowingStream { out in
            let work = Task {
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 12
                config.urlCache = nil
                config.networkServiceType = .avStreaming
                let session = URLSession(configuration: config)
                defer { session.invalidateAndCancel() }
                let shelf = Shelf()
                // The list is read beside the pieces, because a piece takes as long to arrive as it plays.
                let reading = Task {
                    var refusals = 0, pause = 1.0, skew: Double?, ads = false, grain = 0.0
                    while !Task.isCancelled {
                        do {
                            let (data, answer) = try await HTTP.send(HTTP.request(source.url.absoluteString, headers: source.headers))
                            let here = Date().timeIntervalSince1970, text = String(decoding: data, as: UTF8.self)
                            guard text.hasPrefix("#EXTM3U"), !text.contains("#EXT-X-STREAM-INF") else { throw LiveError.unsupported("这种播放列表") }
                            // What the platform says is always a little old, never early, so the largest difference is the nearest.
                            let told = [text.firstMatch(#"X-SERVER-TIME="([0-9.]+)""#).flatMap(Double.init), answer.value(forHTTPHeaderField: "Date").flatMap(seconds)]
                            if let ahead = told.compactMap({ $0 }).max().map({ $0 - here }), ahead > skew ?? -.infinity { skew = ahead; out.yield(.clock(ahead)) }
                            let pieces = PlaylistSound.pieces(text, at: source.url)
                            if pieces.contains(where: { $0.map != nil }) || pieces.isEmpty { throw LiveError.unsupported("这种播放列表") }
                            let ad = pieces.last?.ad == true
                            if ad != ads { ads = ad; out.yield(.ad(ad)) }
                            let early = text.components(separatedBy: "PREFETCH:").count - 1
                            let size = early > 0 ? 0 : min(6, zip(pieces.suffix(4), pieces.suffix(3)).map { $1.date - $0.date }.max() ?? 2)
                            if size != grain { grain = size; out.yield(.grain(size)) }
                            await shelf.put(pieces, early: early, over: text.contains("#EXT-X-ENDLIST"))
                            (refusals, pause) = (0, 1)
                        } catch {
                            if Task.isCancelled { return }
                            switch error {
                            case LiveError.unsupported: return await shelf.fail(error)
                            case LiveError.notFound, LiveError.refused, LiveError.http(400..<500): refusals += 1
                            default: break
                            }
                            if refusals > 5 { return await shelf.fail(error) }
                            pause = min(4, pause * 1.5)
                        }
                        try? await Task.sleep(for: .seconds(pause))
                    }
                }
                defer { reading.cancel() }
                do {
                    var last: Int?, ahead: Open?
                    while !Task.isCancelled {
                        let now: Open
                        if let ready = ahead { now = ready; ahead = nil } else {
                            guard let piece = try await shelf.next(after: last) else { break }
                            now = Open(piece: piece, bytes: download(piece.url, source.headers, session))
                        }
                        last = now.piece.number
                        // Asked for right away: the platform answers when there is something to send.
                        let following = Task { () -> Open? in
                            guard let piece = try await shelf.next(after: now.piece.number), !Task.isCancelled else { return nil }
                            return Open(piece: piece, bytes: download(piece.url, source.headers, session))
                        }
                        out.yield(.begin(now.piece.date))
                        do { for try await some in now.bytes { out.yield(.bytes(some)) } } catch {
                            // One that is lost is left out. The engine gives up when nothing comes for long.
                            if Task.isCancelled { following.cancel(); break }
                            try? await Task.sleep(for: .milliseconds(300))
                        }
                        out.yield(.end)
                        guard let next = try await withTaskCancellationHandler(operation: { try await following.value }, onCancel: { following.cancel() }) else { break }
                        ahead = next
                    }
                    out.finish()
                } catch { out.finish(throwing: error is CancellationError ? nil : error) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    /// The pieces known so far.
    private actor Shelf {
        private var pieces = [PlaylistSound.Piece](), early = 0, over = false, problem: (any Error)?

        func put(_ pieces: [PlaylistSound.Piece], early: Int, over: Bool) { (self.pieces, self.early, self.over) = (pieces, early, over) }
        func fail(_ error: any Error) { problem = error }

        /// Waits until there is one. Nil once the stream is over.
        func next(after last: Int?) async throws -> PlaylistSound.Piece? {
            while true {
                try Task.checkCancellation()
                if let problem { throw problem }
                if let found = PieceFeed.pick(pieces, early: early, after: last) { return found }
                if over { return nil }
                try await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    /// The time an answer was given, in whole seconds since 1970.
    static func seconds(_ stamp: String) -> Double? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: stamp)?.timeIntervalSince1970
    }

    /// Starts with the newest whole piece, and with it again after falling far behind.
    static func pick(_ pieces: [PlaylistSound.Piece], early: Int, after last: Int?) -> PlaylistSound.Piece? {
        guard let newest = pieces.last else { return nil }
        let whole = pieces.dropLast(min(early, pieces.count - 1)).last ?? newest
        // The platform started counting anew.
        guard let last, newest.number > last - 20 else { return whole }
        guard let next = pieces.first(where: { $0.number > last }) else { return nil }
        // Fetching what was missed would only hold up what is live. Longer pieces are further apart to begin with.
        let length = pieces.dropLast().last.map { newest.date - $0.date } ?? 2
        return whole.date - next.date > min(10, max(4, length * 2.5)) ? whole : next
    }

    private static func download(_ url: URL, _ headers: [String: String], _ session: URLSession) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { out in
            var request = URLRequest(url: url)
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let task = session.dataTask(with: request)
            task.delegate = Tap(out)
            out.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    private final class Tap: NSObject, URLSessionDataDelegate {
        private let out: AsyncThrowingStream<Data, any Error>.Continuation
        init(_ out: AsyncThrowingStream<Data, any Error>.Continuation) { self.out = out }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code != 200 { out.finish(throwing: LiveError.http(code)) }
            completionHandler(code == 200 ? .allow : .cancel)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { out.yield(data) }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) { out.finish(throwing: error) }
    }
}
