import AVFoundation
import Foundation

public struct EngineStats: Sendable, Equatable {
    public var width = 0, height = 0
    public var codec = ""
    public var fps = 0.0
    /// Bits per second over the last few seconds.
    public var bitrate = 0.0
    /// Seconds waiting to be shown.
    public var buffer = 0.0
    public var received = 0
    /// Seconds behind the moment the platform received the picture, where the stream says so.
    public var behind: Double?
    /// Seconds that could be skipped to be as close to live as the line allows.
    public var spare = 0.0
    /// How fast it plays. Above 1 it is catching up.
    public var rate = 1.0
    /// The platform has an advertisement in place of the stream.
    public var ad = false
    /// Pictures are arriving but cannot be shown, and the engine is trying to put that right.
    public var repairing = false
    public init() {}
}

public enum EngineState: Sendable, Equatable {
    case idle, loading, playing, stalled
    case ended(String)
}

/// Plays a continuous FLV stream, or the pieces of a playlist while they are being made, with the system's hardware decoders.
///
/// Compressed samples go straight to the system renderers, which also makes
/// picture in picture available. All work happens on one private queue.
public final class FLVEngine: NSObject, @unchecked Sendable {
    public let layer = AVSampleBufferDisplayLayer()
    /// Called on the main queue.
    public var onState: (@MainActor (EngineState) -> Void)?
    public var onStats: (@MainActor (EngineStats) -> Void)?

    private let queue = DispatchQueue(label: "radar.flv", qos: .userInitiated)
    private let clock = AVSampleBufferRenderSynchronizer()
    private let sound = AVSampleBufferAudioRenderer()
    private let picture: AVSampleBufferVideoRenderer
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 7 * 24 * 3600
        config.urlCache = nil
        config.networkServiceType = .avStreaming
        let lane = OperationQueue()
        lane.underlyingQueue = queue
        lane.maxConcurrentOperationCount = 1
        return URLSession(configuration: config, delegate: self, delegateQueue: lane)
    }()

    // Everything below belongs to `queue`.
    private var task: URLSessionDataTask?, feed: Task<Void, Never>?
    /// Rises with every stream, so that what belongs to an older one can be told apart.
    private var turn = 0
    private var pieces = TransportDemuxer()
    /// When the pictures from a point of the clock on were taken, and how far the platform's clock is ahead.
    private var dates = [(time: Double, date: Double)](), skew = 0.0
    /// The same for the piece that is arriving, and whether the platform's own stamps are there to go by.
    private var opened: Double?, dated: Double?, exact = false
    private var demuxer = FLVDemuxer()
    private var timeline = Timeline()
    private var ticker: DispatchSourceTimer?
    private var state = EngineState.idle
    private var videoFormat: CMVideoFormatDescription?, audioFormat: CMAudioFormatDescription?
    private var videoSetup = [UInt8](), audioSetup = [UInt8]()
    private var aac: AACSetup?
    private var unitLength = 4, sets = [[UInt8]]()
    /// How many pictures had been shown, and how many of them broken, when last asked.
    private var seen: (all: Int, broken: Int)?
    private var repairs = 0 { didSet { stats.repairing = repairs > 0 } }
    private var needsKey = true, running = false
    private var firstVideo: Double?, videoEnd = 0.0, audioEnd = 0.0, audioNext: Double?
    private var queued = [(time: Double, sample: CMSampleBuffer)]()
    /// The pictures from the last whole one before the clock on, and whether the renderer gets new ones as they come.
    private var frames = [(time: Double, key: Bool, sample: CMSampleBuffer)](), sending = false
    private var first = 1.2, chase = Chase(floor: 0.5, top: 1.05, captions: 2)
    /// What to collect before going on. A line that ran dry gets more.
    private var target: Double { first + chase.cushion + grain }
    /// What comes at once has to last until the next lot.
    private var grain = 0.0
    private var lastData = 0.0, rate: Float = 0
    /// Where the clock was when it last went on, and when that was.
    private var moved = (to: 0.0, at: 0.0)
    /// Until then the rest of what a hold-up kept back may still arrive.
    private var settling = 0.0
    private var stats = EngineStats(), windowStart = 0.0, windowBytes = 0, windowFrames = 0
    private var ear: (@Sendable (SoundPacket) -> Void)?
    private var origin = 0.0, burst = 0.0, lastReady = 0.0

    @MainActor public override init() {
        picture = layer.sampleBufferRenderer
        super.init()
        layer.videoGravity = .resizeAspect
        sound.audioTimePitchAlgorithm = .timeDomain
        // The engine decides when enough has arrived. Left on, a skip can hold the clock for seconds.
        clock.delaysRateChangeUntilHasSufficientMediaData = false
        clock.addRenderer(sound)
        clock.addRenderer(picture)
    }

    deinit {
        ticker?.cancel()
        session.invalidateAndCancel()
    }

    /// Starts, or replaces, the stream. The last picture stays until the new one is ready.
    /// `buffer` is how many seconds to collect before showing anything, `chase` how it then stays close to live.
    public func open(_ source: StreamSource, buffer: Double = 1.2, chase: Chase = Chase(floor: 0.5, top: 1.05, captions: 2)) {
        queue.async { [self] in
            reset()
            first = max(0.4, buffer)
            self.chase = chase
            // The clock moves only forward, so each stream starts after the last one.
            burst = 0
            lastReady = 0
            origin = max(origin, clock.currentTime().seconds.finite) + 1
            var request = URLRequest(url: source.url, cachePolicy: .reloadIgnoringLocalCacheData)
            for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
            lastData = now
            windowStart = now
            if source.kind == .pieces { follow(source) } else {
                task = session.dataTask(with: request)
                task?.resume()
            }
            set(.loading)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.2, repeating: 0.2)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            ticker = timer
        }
    }

    public func stop() {
        queue.async { [self] in
            reset()
            set(.idle)
        }
    }

    /// Also removes the last picture.
    public func close() {
        queue.async { [self] in
            reset()
            picture.flush(removingDisplayedImage: true)
            set(.idle)
        }
    }

    /// The last call. The connection keeps its engine alive until it is told to end.
    public func finish() {
        queue.async { [self] in
            reset()
            picture.flush(removingDisplayedImage: true)
            session.invalidateAndCancel()
        }
    }

    /// Hands out the sound as it arrives, ahead of being played, stamped on the clock that `position` reads.
    public func listen(_ ear: (@Sendable (SoundPacket) -> Void)?) { queue.async { self.ear = ear } }
    public var position: Double { clock.currentTime().seconds.finite }

    /// How late the captions come, so that they can be given time. Nil when there are none.
    public func captions(late: Double?) { queue.async { self.chase.captions(late: late) } }
    /// Goes to live at once, without starting over.
    public func catchUp() {
        queue.async { [self] in
            guard running, let far = chase.now(now) else { return }
            jump(to: clock.currentTime().seconds.finite + far)
        }
    }

    public var volume: Float {
        get { sound.volume }
        set { sound.volume = newValue }
    }
    public var muted: Bool {
        get { sound.isMuted }
        set { sound.isMuted = newValue }
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func reset() {
        cut()
        turn += 1
        pieces = TransportDemuxer()
        dates = []
        opened = nil
        dated = nil
        exact = false
        skew = 0
        grain = 0
        ticker?.cancel()
        ticker = nil
        demuxer = FLVDemuxer()
        timeline = Timeline()
        videoFormat = nil
        audioFormat = nil
        videoSetup = []
        audioSetup = []
        aac = nil
        needsKey = true
        sets = []
        seen = nil
        repairs = 0
        firstVideo = nil
        videoEnd = 0
        audioEnd = 0
        audioNext = nil
        queued = []
        frames = []
        sending = false
        stats = EngineStats()
        windowBytes = 0
        windowFrames = 0
        hold()
        sound.flush()
        picture.flush()
    }

    private func set(_ next: EngineState) {
        guard next != state else { return }
        state = next
        DispatchQueue.main.async { [weak self] in self?.onState?(next) }
    }

    private func hold() {
        running = false
        rate = 0
        clock.setRate(0, time: clock.currentTime())
    }

    private func cut() {
        task?.cancel()
        task = nil
        feed?.cancel()
        feed = nil
    }

    private func follow(_ source: StreamSource) {
        let mine = turn
        feed = Task { [weak self] in
            do {
                for try await event in PieceFeed.events(source) {
                    guard let self else { return }
                    queue.async { if self.turn == mine { self.take(event) } }
                }
                self?.over(mine, "直播流结束了")
            } catch { self?.over(mine, error.localizedDescription) }
        }
    }

    private func over(_ mine: Int, _ why: String) { queue.async { if self.turn == mine { self.finish(why) } } }

    private func take(_ event: PieceFeed.Event) {
        switch event {
        case .clock(let ahead): skew = ahead
        case .grain(let seconds): grain = seconds
        case .ad(let on): stats.ad = on
        case .begin(let date):
            opened = nil
            dated = exact ? nil : date
        case .bytes(let data):
            arrived(data)
            let known = pieces.received != nil
            do { for packet in try pieces.feed(data) { take(packet) } } catch { finish(error.localizedDescription) }
            if !known, let date = pieces.received {
                exact = true
                dated = date
                stampPiece()
            }
        case .end: for packet in pieces.finish() { take(packet) }
        }
    }

    private func stampPiece() {
        guard let opened, let dated else { return }
        if dates.last?.time == opened { dates.removeLast() }
        dates.append((opened, dated))
        if dates.count > 30 { dates.removeFirst(10) }
    }

    private func arrived(_ data: Data) {
        lastData = now
        windowBytes += data.count
        stats.received += data.count
    }

    // MARK: packets

    private func take(_ packet: FLVPacket) {
        switch packet {
        case .videoSetup(let codec, let bytes):
            guard bytes != videoSetup, let found = Samples.sets(codec, bytes) else { return }
            videoSetup = bytes
            unitLength = found.length
            guard use(found.sets, codec) else { return }
            needsKey = true
        case .audioSetup(let bytes):
            guard bytes != audioSetup, let setup = AACSetup(bytes) else { return }
            audioSetup = bytes
            aac = setup
            audioFormat = Samples.audioFormat(setup, bytes)
            audioNext = nil
        case .video(let codec, let dts, let pts, let key, let data):
            if key {
                let renewed = Samples.renewed(sets, by: data, codec, length: unitLength)
                if renewed != sets { use(renewed, codec) }
            }
            guard let videoFormat else { return }
            if needsKey { guard key else { return }; needsKey = false }
            let time = origin + Double(timeline.place(dts)) / 1000, shown = time + Double(pts - dts) / 1000
            let data = Samples.slices(data, codec, length: unitLength)
            guard !data.isEmpty, let sample = Samples.video(data, videoFormat, dts: stamp(time), pts: stamp(shown), key: key) else { return }
            if firstVideo == nil { firstVideo = shown }
            if opened == nil { opened = shown; stampPiece() }
            frames.append((shown, key, sample))
            if sending { picture.enqueue(sample) }
            videoEnd = max(videoEnd, shown)
            windowFrames += 1
        case .audio(let dts, let data):
            guard let audioFormat, let aac else { return }
            // Sound from before the first picture is only useful when there is no picture at all.
            guard firstVideo != nil || videoFormat == nil else { return }
            var time = origin + Double(timeline.place(dts)) / 1000
            // Stamps are rounded to milliseconds. Following the packets themselves avoids clicks.
            if let audioNext, abs(time - audioNext) < 0.06 { time = audioNext }
            audioNext = time + aac.duration
            guard let sample = Samples.audio(data, audioFormat, pts: CMTime(seconds: time, preferredTimescale: CMTimeScale(aac.rate))) else { return }
            sound.enqueue(sample)
            ear?(SoundPacket(setup: audioSetup, data: data, time: time))
            queued.append((time, sample))
            audioEnd = max(audioEnd, time + aac.duration)
        }
    }

    @discardableResult private func use(_ next: [[UInt8]], _ codec: VideoCodec) -> Bool {
        guard let format = Samples.format(codec, next, length: unitLength) else { return false }
        sets = next
        videoFormat = format
        let size = CMVideoFormatDescriptionGetDimensions(format)
        stats.width = Int(size.width)
        stats.height = Int(size.height)
        stats.codec = codec.rawValue
        return true
    }

    private func stamp(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 90_000) }

    /// The point up to which both sound and picture have arrived.
    private var ready: Double {
        if audioEnd == 0 { return videoEnd }
        // A locked phone takes the video decoder away. Until the next whole picture the sound goes on alone.
        if needsKey, audioEnd > 0 { return audioEnd }
        if videoEnd == 0 { return audioEnd }
        // A stream that stops sending one of them keeps playing the other.
        return abs(audioEnd - videoEnd) > 4 ? max(audioEnd, videoEnd) : min(audioEnd, videoEnd)
    }

    // MARK: timing

    #if DEBUG
    private var lagging = 0.0
    /// For checks: the picture stands still while the stream goes on arriving, so that it is really late afterwards.
    public func lag(_ seconds: Double) { queue.async { self.lagging = self.now + seconds; self.speed(0) } }
    #endif

    private func tick() {
        #if DEBUG
        if now < lagging { return }
        #endif
        recover()
        let current = clock.currentTime().seconds.finite
        if let first = queued.first, first.time < current - 1 { queued.removeAll { $0.time < current } }
        if running, let whole = Samples.whole(frames.map { ($0.time, $0.key) }, before: current), whole > 0 { frames.removeFirst(whole) }
        if running {
            if current > moved.to + 0.01 || current < moved.to { moved = (current, now) } else if now - moved.at > 0.7 {
                // It is meant to run and does not.
                moved.at = now
                jump(to: current)
            }
            let left = ready - current
            stats.buffer = max(0, left)
            if left < 0.04 {
                hold()
                chase.dry(now)
                burst = 0
                lastReady = ready
                set(.stalled)
            } else if now < settling, left > target + 1 {
                jump(to: ready - target)
            } else {
                switch chase.step(now, held: left) {
                case .play(let rate): speed(Float(rate))
                case .skip(let far): jump(to: current + far)
                }
            }
            if let known = dates.last(where: { $0.time <= current }) ?? dates.first { stats.behind = max(0, Date().timeIntervalSince1970 + skew - known.date - (current - known.time)) }
            stats.spare = max(0, chase.spare)
            stats.rate = Double(rate)
        } else if state == .loading || state == .stalled { begin(current) }
        // Once nothing is left to show, a new connection is there sooner than a dead one comes back.
        let patience = state == .stalled ? max(7, grain * 2 + 1) : 10
        if now - lastData > patience { finish("超过 \(Int(patience)) 秒没有收到画面") }
        report()
    }

    private func begin(_ current: Double) {
        let start = firstVideo ?? (videoFormat == nil && audioEnd > 0 ? origin : nil)
        guard let start, ready > 0 else { return }
        let again = state == .stalled, from = again ? current : start, grown = ready - lastReady
        lastReady = ready
        guard ready - from >= target else { return }
        // Servers open with a burst of history, and after a hold-up what was missed comes all at once. Wait for its end, briefly, to start close to live.
        if burst == 0 { burst = now }
        if grown > (again ? 0.3 : 0.45), now - burst < 1.2 { return }
        let time = max(from, ready - target)
        settling = again ? now + 2 : 0
        if again, time > current + 0.05 {
            jump(to: time)
            return set(.playing)
        }
        if !sending || time > current + 0.05 { show(from: time) }
        self.start(at: time)
        set(.playing)
    }

    private func start(at time: Double) {
        running = true
        rate = 1
        moved = (time, now)
        clock.setRate(1, time: stamp(time))
    }

    /// The sound renderer plays its queue in order, so skipping ahead means queueing it again.
    /// The clock has to stand still for that: a running one stops when the sound is taken away, and for seconds.
    private func jump(to time: Double) {
        clock.setRate(0, time: clock.currentTime())
        sound.flush()
        queued.removeAll { $0.time < time }
        for item in queued { sound.enqueue(item.sample) }
        if time > clock.currentTime().seconds.finite + 0.05 { show(from: time) }
        start(at: time)
    }

    /// The pictures before this moment are needed to make the later ones, but nobody should see them: the renderer would rush through them.
    private func show(from time: Double) {
        if sending { picture.flush() }
        sending = true
        if let whole = Samples.whole(frames.map { ($0.time, $0.key) }, before: time) { frames.removeFirst(whole) }
        for frame in frames { picture.enqueue(frame.time < time - 0.001 ? Samples.unseen(frame.sample) : frame.sample) }
    }

    private func speed(_ next: Float) {
        guard rate != next else { return }
        rate = next
        clock.rate = next
    }

    /// The system drops its decoder when the app is suspended or interrupted.
    private func recover() {
        if picture.status == .failed || picture.requiresFlushToResumeDecoding {
            picture.flush()
            needsKey = true
        }
        if sound.status == .failed {
            sound.flush()
            audioNext = nil
        }
    }

    private func report() {
        let span = now - windowStart
        guard span >= 1 else { return }
        stats.bitrate = Double(windowBytes) * 8 / span
        stats.fps = Double(windowFrames) / span
        windowStart = now
        windowBytes = 0
        windowFrames = 0
        if running, stats.width > 0 { check() }
        let copy = stats
        DispatchQueue.main.async { [weak self] in self?.onStats?(copy) }
    }

    /// A renderer that refuses every frame reports no error, so the screen would just stay black.
    /// The sound goes on while the picture starts over at the next whole one. Only when that does not help, twice, is the line given up.
    private func check() {
        let current = turn
        Task { [weak self] in
            guard let self, let numbers = await picture.videoPerformanceMetrics else { return }
            let all = numbers.totalNumberOfFrames, broken = numbers.numberOfCorruptedFrames
            queue.async { [self] in
                guard current == turn else { return }
                // The first count may still hold pictures of the line before.
                guard let seen, all >= seen.all else {
                    self.seen = (all, broken)
                    return
                }
                guard all - seen.all >= 60 else { return }
                let bad = broken - seen.broken >= all - seen.all
                self.seen = (all, broken)
                guard bad else { repairs = 0; return }
                repairs += 1
                if repairs > 2 { return finish("这条线路的画面无法解码") }
                picture.flush()
                needsKey = true
            }
        }
    }

    private func finish(_ reason: String) {
        guard task != nil || feed != nil else { return }
        cut()
        ticker?.cancel()
        ticker = nil
        hold()
        set(.ended(reason))
    }

    /// For checks: what the renderers report.
    public func diagnosis() -> String {
        queue.sync {
            "clock \(String(format: "%.2f", clock.currentTime().seconds)) rate \(clock.rate) video \(picture.status.rawValue) \(picture.error?.localizedDescription ?? "ok") audio \(sound.status.rawValue) \(sound.error?.localizedDescription ?? "ok") buffer \(String(format: "%.2f", stats.buffer))"
        }
    }
}

extension FLVEngine {
    /// For checks: what really reached the screen, not what was sent.
    public func shown() async -> String {
        let numbers = await picture.videoPerformanceMetrics
        let size = picture.displayedPixelBuffer().map { "\(CVPixelBufferGetWidth($0))x\(CVPixelBufferGetHeight($0))" } ?? "no picture"
        guard let numbers else { return size }
        return "\(size) frames \(numbers.totalNumberOfFrames) dropped \(numbers.numberOfDroppedFrames) corrupted \(numbers.numberOfCorruptedFrames)"
    }
}

extension FLVEngine: URLSessionDataDelegate {
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        guard let code = (response as? HTTPURLResponse)?.statusCode, code != 200 else { return .allow }
        queue.async { [self] in if dataTask === task { finish("直播服务器返回 \(code)") } }
        return .cancel
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        arrived(data)
        do { for packet in try demuxer.feed(data) { take(packet) } } catch { finish(error.localizedDescription) }
    }

    public func urlSession(_ session: URLSession, task finished: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard finished === task else { return }
        finish(error?.localizedDescription ?? "直播流结束了")
    }
}

private extension Double {
    var finite: Double { isFinite ? self : 0 }
}
