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
    /// Pictures are arriving but cannot be shown, and the engine is trying to put that right.
    public var repairing = false
    public init() {}
}

public enum EngineState: Sendable, Equatable {
    case idle, loading, playing, stalled
    case ended(String)
}

/// Plays a continuous FLV stream with the system's hardware decoders.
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
    private var task: URLSessionDataTask?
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
    private var target = 1.2, baseTarget = 1.2
    private var lastData = 0.0, rate: Float = 0, steadySince = 0.0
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
    /// `buffer` is how many seconds to collect before showing anything.
    public func open(_ source: StreamSource, buffer: Double = 1.2) {
        queue.async { [self] in
            reset()
            baseTarget = max(0.4, buffer)
            target = baseTarget
            // The clock moves only forward, so each stream starts after the last one.
            burst = 0
            lastReady = 0
            origin = max(origin, clock.currentTime().seconds.finite) + 1
            var request = URLRequest(url: source.url, cachePolicy: .reloadIgnoringLocalCacheData)
            for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
            lastData = now
            windowStart = now
            task = session.dataTask(with: request)
            task?.resume()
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
        task?.cancel()
        task = nil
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
            picture.enqueue(sample)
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

    private func tick() {
        recover()
        let current = clock.currentTime().seconds.finite
        if let first = queued.first, first.time < current - 1 { queued.removeAll { $0.time < current } }
        if running {
            let left = ready - current
            stats.buffer = max(0, left)
            if left < 0.04 {
                hold()
                target = min(5, target + 0.8)
                steadySince = now
                set(.stalled)
            } else if left > target + 12 {
                // Far behind, as after the app was suspended: go back to live.
                jump(to: ready - target)
            } else if left > target + 2.5 { speed(1.1) } else if left > target + 0.7 { speed(1.05) } else if left < target + 0.2 { speed(1) }
            // The extra room taken after a hold-up is given back once the line has been good for a while.
            if target > baseTarget, now - steadySince > 40 { target = max(baseTarget, target - 0.3); steadySince = now }
        } else if state == .loading || state == .stalled { begin(current) }
        if now - lastData > 10 { finish("超过 10 秒没有收到画面") }
        report()
    }

    private func begin(_ current: Double) {
        let first = firstVideo ?? (videoFormat == nil && audioEnd > 0 ? origin : nil)
        guard let first, ready > 0 else { return }
        let from = state == .stalled ? current : first
        guard ready - from >= target else { return }
        // Servers open with a burst of history. Wait for its end, briefly, to start close to live.
        if state == .loading {
            if burst == 0 { burst = now }
            let growing = ready - lastReady > 0.45
            lastReady = ready
            if growing, now - burst < 1.2 { return }
        }
        start(at: max(from, ready - target))
        set(.playing)
    }

    private func start(at time: Double) {
        running = true
        rate = 1
        clock.setRate(1, time: stamp(time))
    }

    /// The sound renderer plays its queue in order, so skipping ahead means queueing it again.
    private func jump(to time: Double) {
        sound.flush()
        queued.removeAll { $0.time < time }
        for item in queued { sound.enqueue(item.sample) }
        start(at: time)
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
        let current = task
        Task { [weak self] in
            guard let self, let numbers = await picture.videoPerformanceMetrics else { return }
            let all = numbers.totalNumberOfFrames, broken = numbers.numberOfCorruptedFrames
            queue.async { [self] in
                guard current === task else { return }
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
        guard task != nil else { return }
        task?.cancel()
        task = nil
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
        lastData = now
        windowBytes += data.count
        stats.received += data.count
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
