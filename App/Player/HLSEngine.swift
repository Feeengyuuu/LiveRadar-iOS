import AVFoundation
import RadarKit

/// Plays HLS with the system player and reports in the same terms as FLVEngine.
final class HLSEngine {
    let player = AVPlayer()
    let layer = AVPlayerLayer()
    var onState: ((EngineState) -> Void)?
    var onStats: ((EngineStats) -> Void)?
    var onPaused: ((Bool) -> Void)?
    private var watches: [NSKeyValueObservation] = []
    private var notes: [any NSObjectProtocol] = []
    private var ticker: Task<Void, Never>?
    private var waitingSince: Date?
    private var list: LiveList?
    private var distance: Double?
    private var recorded = false
    private var began = false, held = 0, late = 0, best = Double.infinity

    init() {
        layer.player = player
        player.allowsExternalPlayback = true
        // The picture may be in a small window of our own, and the system would pause it there.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        // Otherwise it pauses at the end, which looks like a pause by the person.
        player.actionAtItemEnd = .none
        watches.append(player.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor in self?.update() } })
    }

    /// `distance` is how many seconds from live to play, for streams that allow it.
    func open(_ source: StreamSource, distance: Double?) {
        clear()
        onState?(.loading)
        let options: [String: Any]? = source.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": source.headers]
        let near = source.early ? distance : nil
        self.distance = near
        began = false
        held = 0
        late = 0
        best = .infinity
        list = near == nil ? nil : LiveList(headers: source.headers)
        let item = AVPlayerItem(asset: list?.asset(source.url, options: options) ?? AVURLAsset(url: source.url, options: options))
        if let near { item.configuredTimeOffsetFromLive = CMTime(seconds: near, preferredTimescale: 600) }
        item.automaticallyPreservesTimeOffsetFromLive = near == nil
        item.audioTimePitchAlgorithm = .timeDomain
        watches.append(item.observe(\.status) { [weak self] item, _ in
            let failed = item.status == .failed ? item.error?.localizedDescription ?? "播放失败" : nil
            Task { @MainActor in if let failed { self?.end(failed) } else { self?.update() } }
        })
        notes.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.end("直播流结束了") }
        })
        notes.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.end("直播流中断") }
        })
        recorded = source.kind == .file
        if recorded, source.start > 0 { item.seek(to: CMTime(seconds: source.start, preferredTimescale: 600), toleranceBefore: .positiveInfinity, toleranceAfter: .zero, completionHandler: nil) }
        player.replaceCurrentItem(with: item)
        player.play()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.report()
            }
        }
    }

    func stop() {
        clear()
        onState?(.idle)
    }

    private func clear() {
        ticker?.cancel()
        ticker = nil
        waitingSince = nil
        if watches.count > 1 { watches.removeLast(watches.count - 1) }
        notes.forEach(NotificationCenter.default.removeObserver)
        notes = []
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func end(_ why: String) {
        guard player.currentItem != nil else { return }
        clear()
        onState?(.ended(why))
    }

    private func update() {
        guard let item = player.currentItem, item.status != .failed else { return }
        switch player.timeControlStatus {
        case .playing:
            waitingSince = nil
            began = true
            onPaused?(false)
            onState?(.playing)
        case .waitingToPlayAtSpecifiedRate:
            if waitingSince == nil {
                waitingSince = .now
                // It ran dry: keep a little more in hand from now on.
                if began { held += 1 }
            }
            onState?(item.status == .readyToPlay ? .stalled : .loading)
        case .paused: if item.status == .readyToPlay { onPaused?(true) }
        default: break
        }
    }

    private func report() {
        guard let item = player.currentItem else { return }
        if let waitingSince, -waitingSince.timeIntervalSinceNow > 15 { return end("超过 15 秒没有收到画面") }
        var stats = EngineStats()
        stats.width = Int(item.presentationSize.width)
        stats.height = Int(item.presentationSize.height)
        stats.bitrate = item.accessLog()?.events.last?.indicatedBitrate ?? 0
        if let range = item.loadedTimeRanges.last?.timeRangeValue { stats.buffer = max(0, range.end.seconds - item.currentTime().seconds) }
        if let shown = item.currentDate() { stats.behind = max(0, -shown.timeIntervalSinceNow) }
        #if DEBUG
        if let end = item.seekableTimeRanges.last?.timeRangeValue.end { stats.codec = String(format: "left %.1f rate %.2f held %d", end.seconds - item.currentTime().seconds, player.rate, held) }
        #endif
        stats.fps = Double(item.tracks.first { $0.assetTrack?.mediaType == .video }?.currentVideoFrameRate ?? 0)
        onStats?(stats)
        #if DEBUG
        if held > 0, let event = item.errorLog()?.events.last { print("hls held \(held) error \(event.errorStatusCode) \(event.errorComment ?? "")") }
        #endif
        follow(item, stats.behind)
    }

    /// The system player does not make up for lost time by itself. It is sped up a little, out of earshot, or moved when it is far off.
    private func follow(_ item: AVPlayerItem, _ behind: Double?) {
        guard distance != nil, player.timeControlStatus == .playing, let behind else { return }
        best = min(best, behind)
        // Every hold-up leaves a little more in hand.
        let wanted = min(best + Double(held) * 1.5, best + 6)
        late = behind > wanted + 1.2 ? late + 1 : 0
        if late > 3, behind > wanted + 6 {
            late = 0
            player.seek(to: item.currentTime() + CMTime(seconds: behind - wanted, preferredTimescale: 600))
        } else {
            let rate: Float = late > 3 ? 1.06 : behind < wanted + 0.3 ? 1 : player.rate
            if player.rate != rate { player.rate = rate }
        }
    }

    /// The system stops a video player in the background unless its layer lets go of it.
    func detach(_ detached: Bool) { layer.player = detached ? nil : player }

    /// Goes back to live after the stream fell behind.
    func catchUp() {
        guard !recorded, let end = player.currentItem?.seekableTimeRanges.last?.timeRangeValue.end, end.isNumeric,
              end.seconds - player.currentTime().seconds > (distance.map { $0 + 6 } ?? 25) else { return }
        player.seek(to: end - CMTime(seconds: distance ?? 0, preferredTimescale: 600))
        player.play()
    }
}
