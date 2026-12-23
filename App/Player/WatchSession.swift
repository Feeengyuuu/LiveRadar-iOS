import AVFoundation
import MediaPlayer
import Observation
import RadarKit
import UIKit
import WebKit

/// One open room: its stream, its chat and everything the player screen shows.
@Observable final class WatchSession: Identifiable {
    enum Phase: Equatable {
        case loading, playing, stalled, paused
        case retrying(Int)
        case offline
        case failed(String)
    }
    enum Surface { case none, layer(CALayer), embed(URL) }

    let streamer: Streamer
    let key: RoomKey
    private(set) var phase = Phase.loading {
        didSet { if phase != oldValue { log("\(phase)"); WatchKeeper.shared.follow(self, playing: phase == .playing && !closed) } }
    }
    private(set) var surface = Surface.none
    private(set) var qualities: [Quality] = []
    private(set) var quality: Quality?
    private(set) var sources: [StreamSource] = []
    private(set) var line = 0
    private(set) var stats = EngineStats()
    private(set) var heat: Int?
    private(set) var messages: [ChatMessage] = []
    private(set) var pinned: [ChatMessage] = []
    /// What is typed but not sent, kept while the chat is out of sight.
    var draft = ""
    /// Someone is reading further up: nothing may be taken away above, or the text would jump.
    @ObservationIgnored var reading = false { didSet { if oldValue, !reading { messages += held; held = []; trim() } } }
    @ObservationIgnored private var held: [ChatMessage] = []
    private(set) var chatNote: String? = "正在连接聊天"
    private(set) var inPiP = false
    /// The picture is in the system's window along with comments and captions, so no view here may take it.
    private(set) var lent = false
    /// Someone can read the captions, in the full player or in the corner. Listening for nobody would only cost power.
    @ObservationIgnored var watched = false { didSet { if watched != oldValue { watched ? follow() : captions.stop() } } }
    var failed: Bool { if case .failed = phase { true } else { false } }
    /// The page of YouTube's player, kept so that it goes on when it changes places.
    @ObservationIgnored var page: WKWebView?
    @ObservationIgnored var pageURL: URL?
    private(set) var canPiP = false
    private(set) var sleepAt: Date?
    /// Rises with every picture change, so that views can follow without comparing layers.
    private(set) var surfaceID = 0

    /// The danmaku canvas listens here.
    @ObservationIgnored var onDanmaku: ((ChatMessage) -> Void)?
    let captions = Captions()
    @ObservationIgnored let pip = PictureInPicture()
    /// The small window was closed, rather than expanded.
    @ObservationIgnored var onPiPEnd: (() -> Void)?
    @ObservationIgnored private var flv: FLVEngine?
    @ObservationIgnored private var hls: HLSEngine?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var chatTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var fresh: [ChatMessage] = []
    @ObservationIgnored private var flush: Task<Void, Never>?
    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var steadyTask: Task<Void, Never>?
    @ObservationIgnored private var chosen: String?
    @ObservationIgnored private var notes: [any NSObjectProtocol] = []
    @ObservationIgnored private var closed = false
    private static let keep = 300
    /// `-mute YES` keeps automated checks quiet. Normal use always has sound.
    static var silent: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "mute")
        #else
        false
        #endif
    }

    init?(_ streamer: Streamer) {
        guard let key = streamer.key else { return nil }
        self.streamer = streamer
        self.key = key
        heat = RoomStore.shared.status[streamer.id]?.heat
        pip.onActive = { [weak self] in self?.pipChanged($0) }
        pip.onHold = { [weak self] in self?.lend($0) }
        pip.onPossible = { [weak self] in self?.canPiP = $0 }
        pip.isPaused = { [weak self] in self?.phase == .paused }
        pip.onPlay = { [weak self] in $0 ? self?.resume() : self?.pause() }
    }

    var room: RoomStatus? { RoomStore.shared.status[streamer.id] ?? info }
    /// Asked for only when the room is not one of the followed ones.
    private var info: RoomStatus?
    var name: String { room?.name.isEmpty == false ? room!.name : streamer.name }
    var avatar: URL? { room?.avatar ?? streamer.avatar }
    /// What following this room saves.
    var entry: Streamer { Streamer(key, name: name, avatar: avatar) }

    private func lookUp() {
        guard RoomStore.shared.status[streamer.id] == nil else { return }
        Task { [weak self, key] in
            guard case .success(let found) = await Platforms.service(key.platform).statuses([key.id])[key.id] else { return }
            self?.info = found
            if self?.heat == nil { self?.heat = found.heat }
        }
    }

    // MARK: life

    func start() {
        guard work == nil, !closed else { return }
        observe()
        load()
        openChat()
        lookUp()
        #if DEBUG
        // `-sample "one|two"` lets chosen comments fly, to look at the type.
        if let sample = UserDefaults.standard.string(forKey: "sample")?.split(separator: "|").map(String.init) {
            Task { [weak self] in
                for round in 0..<40 {
                    for (index, words) in sample.enumerated() { let parts = await ChatPart.sample(words, on: self?.key.platform ?? .douyu); self?.take(.message(ChatMessage(id: "sample\(round)-\(index)", user: "测试User\(index)", parts: parts, color: index % 2 == 1 ? 0xFFD94D : nil))) }
                    try? await Task.sleep(for: .seconds(6))
                }
            }
        }
        #endif
    }

    func close() {
        guard !closed else { return }
        closed = true
        WatchKeeper.shared.follow(self, playing: false)
        work?.cancel()
        chatTask?.cancel()
        sleepTask?.cancel()
        steadyTask?.cancel()
        flush?.cancel()
        captions.stop()
        flv?.finish()
        flv = nil
        hls?.stop()
        page?.loadHTMLString("", baseURL: nil)
        page?.removeFromSuperview()
        page = nil
        if pip.active { pip.toggle() } else { pip.detach() }
        notes.forEach(NotificationCenter.default.removeObserver)
        notes = []
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func observe() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (Notification) -> Void) {
            notes.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                nonisolated(unsafe) let note = note
                MainActor.assumeIsolated { act(note) }
            })
        }
        on(AVAudioSession.interruptionNotification) { [weak self] note in
            guard let self else { return }
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            // The system may have paused just before saying why.
            if !ended { interrupted = phase != .paused || -systemPausedAt.timeIntervalSinceNow < 2 } else if interrupted { interrupted = false; reload() }
        }
        on(AVAudioSession.routeChangeNotification) { [weak self] note in
            // Unplugged headphones: stop rather than play aloud.
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
        }
        on(UIApplication.didEnterBackgroundNotification) { [weak self] _ in self?.background(true) }
        on(UIApplication.willEnterForegroundNotification) { [weak self] _ in self?.background(false) }
        let remote = MPRemoteCommandCenter.shared()
        remote.playCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        remote.pauseCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
    }

    private func background(_ away: Bool) {
        // Nobody reads them there, and listening costs power.
        if away { if !lent { captions.stop() } } else if phase != .paused { follow() }
        guard !pip.active else { return }
        if away {
            guard phase != .paused else { return }
            if Preferences.shared.options.backgroundAudio { hls?.detach(true) } else { pause(); pausedByBackground = true }
        } else {
            hls?.detach(false)
            hls?.catchUp()
            if pausedByBackground { pausedByBackground = false; resume() }
        }
    }
    @ObservationIgnored private var pausedByBackground = false

    // MARK: playback

    func reload() {
        attempts = 0
        load()
    }

    func pause() {
        interrupted = false
        work?.cancel()
        steadyTask?.cancel()
        phase = .paused
        // Live has nothing to come back to, so pausing also stops the download.
        flv?.stop()
        hls?.player.pause()
        captions.stop()
        pip.refresh()
        nowPlaying()
    }

    func resume() {
        guard phase == .paused else { return }
        reload()
        pip.refresh()
    }

    func choose(_ quality: Quality) {
        chosen = quality.id
        reload()
    }

    func chooseLine(_ index: Int) {
        guard sources.indices.contains(index) else { return }
        attempts = 0
        phase = .loading
        play(index)
    }

    /// Calls and other apps take the sound away, so it is asked for again each time.
    private func claimSound() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// The small window and the system can pause the HLS player without asking.
    private func systemPaused(_ paused: Bool) {
        guard !closed else { return }
        if paused, phase == .playing || phase == .stalled {
            systemPausedAt = .now
            phase = .paused
            nowPlaying()
        } else if !paused, phase == .paused {
            phase = .playing
            nowPlaying()
        }
    }
    @ObservationIgnored private var systemPausedAt = Date.distantPast
    @ObservationIgnored private var interrupted = false

    private func load() {
        guard !closed else { return }
        claimSound()
        work?.cancel()
        steadyTask?.cancel()
        if attempts == 0 { phase = .loading }
        work = Task {
            do {
                let ready = try await Platforms.service(key.platform).playback(key.id, prefer: chosen, maxRank: Preferences.shared.maxRank)
                try Task.checkCancellation()
                qualities = ready.qualities
                quality = ready.current
                sources = ready.sources
                guard !sources.isEmpty else { throw LiveError.offline }
                // Later attempts begin on another line.
                play(attempts % sources.count)
            } catch LiveError.offline {
                if !Task.isCancelled { over() }
            } catch LiveError.notFound {
                if !Task.isCancelled { phase = .failed("找不到这个直播间") }
            } catch {
                if !Task.isCancelled { retry(error.localizedDescription) }
            }
        }
    }

    private func over() {
        flv?.close()
        hls?.stop()
        captions.stop()
        phase = .offline
        nowPlaying()
    }

    private func play(_ index: Int) {
        guard !closed else { return }
        line = index
        let source = sources[index]
        switch source.kind {
        case .flv:
            hls?.stop()
            let engine = flv ?? FLVEngine()
            if flv == nil {
                engine.muted = Self.silent
                engine.onState = { [weak self] in self?.engineChanged($0) }
                engine.onStats = { [weak self] in self?.measured($0) }
                flv = engine
            }
            show(.layer(engine.layer))
            engine.open(source, buffer: latency.seconds)
        case .hls, .file:
            flv?.close()
            let engine = hls ?? HLSEngine()
            if hls == nil {
                engine.player.isMuted = Self.silent
                engine.onState = { [weak self] in self?.engineChanged($0) }
                engine.onStats = { [weak self] in self?.measured($0) }
                engine.onPaused = { [weak self] in self?.systemPaused($0) }
                hls = engine
            }
            show(.layer(engine.layer))
            engine.open(source, distance: latency.distance)
        case .embed:
            show(.embed(source.url))
            phase = .playing
        }
        follow()
    }

    // MARK: captions

    /// What the platform says is spoken, or what is usual there.
    var guessedLanguage: SpokenLanguage {
        room?.language.flatMap { SpokenLanguage($0) } ?? (!key.platform.isChinese ? .english : .mandarin)
    }

    /// Starts, changes or ends the captions as the settings and the current line ask for.
    func follow() {
        let options = Preferences.shared.options.captions
        guard !closed, watched, phase != .paused, phase != .offline, sources.indices.contains(line) else { return }
        let source = sources[line], language = options.languages[streamer.id] ?? guessedLanguage
        switch source.kind {
        case .flv:
            guard let flv else { return }
            captions.follow(.init(id: "flv", packets: { _ in
                AsyncThrowingStream(bufferingPolicy: .bufferingNewest(400)) { out in
                    flv.listen { out.yield([$0]) }
                    out.onTermination = { _ in flv.listen(nil) }
                }
            }, position: { flv.position }), language, options)
        case .hls, .file:
            let rank = Preferences.shared.maxRank
            guard let sound = source.sound else { return captions.stop(options.on ? "这条线路取不到声音，不能生成字幕" : nil) }
            captions.follow(.init(id: sound.absoluteString, packets: { [key, chosen, line] again in
                // An address that no longer answers is asked for anew.
                PlaylistSound.packets(headers: source.headers) {
                    guard again else { return sound }
                    let now = try await Platforms.service(key.platform).playback(key.id, prefer: chosen, maxRank: rank).sources
                    return (now.indices.contains(line) ? now[line].sound : nil) ?? now.lazy.compactMap(\.sound).first ?? sound
                }
            },
                                  position: { [weak self] in self?.hls?.player.currentItem?.currentDate()?.timeIntervalSince1970 }), language, options)
        case .embed: captions.stop(options.on ? "官方播放器取不到声音，不能生成字幕" : nil)
        }
    }

    private var latency: Latency {
        #if DEBUG
        // `-latency 0`, 1 or 2 compares them.
        if let text = UserDefaults.standard.string(forKey: "latency"), let index = Int(text), Latency.allCases.indices.contains(index) { return Latency.allCases[index] }
        #endif
        return Preferences.shared.options.latency
    }

    private func show(_ next: Surface) {
        switch (surface, next) {
        case (.layer(let old), .layer(let new)) where old === new: return
        case (.embed(let old), .embed(let new)) where old == new: return
        default: break
        }
        surface = next
        surfaceID += 1
        if case .layer(let layer) = next { pip.attach(layer, automatic: Preferences.shared.options.autoPiP, words: Preferences.shared.options.wordsInWindow ? WordsWindow(self) : nil) } else { pip.detach() }
    }

    private func engineChanged(_ state: EngineState) {
        guard !closed, phase != .paused else { return }
        switch state {
        case .idle: break
        case .loading: if attempts == 0 { phase = .loading }
        case .playing:
            phase = .playing
            nowPlaying()
            steadyTask?.cancel()
            steadyTask = Task {
                // Sound alone does not make a line good.
                repeat { try? await Task.sleep(for: .seconds(20)) } while stats.repairing && !Task.isCancelled
                if !Task.isCancelled { attempts = 0 }
            }
        case .stalled: phase = .stalled
        case .ended(let why): retry(why)
        }
    }

    private func measured(_ next: EngineStats) {
        stats = next
        pip.words?.shape(CGSize(width: next.width, height: next.height))
        Task { log("\(next.codec) \(await flv?.shown() ?? "") \(next.width)x\(next.height) fps \(Int(next.fps)) buffer \(String(format: "%.1f", next.buffer))\(next.behind.map { String(format: " behind %.1f", $0) } ?? "") chat \(messages.count)") }
    }

    private func retry(_ why: String) {
        log("ended: \(why)")
        steadyTask?.cancel()
        attempts += 1
        guard attempts <= 8 else {
            phase = .failed(why)
            return
        }
        phase = .retrying(attempts)
        work?.cancel()
        let wait = attempts == 1 ? 0.2 : min(8, Double(attempts))
        work = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { load() }
        }
    }

    // MARK: chat

    func openChat() {
        chatTask?.cancel()
        let stream = Platforms.service(key.platform).chat(key.id)
        chatTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { return }
                self.take(event)
            }
        }
    }

    private func take(_ event: ChatEvent) {
        switch event {
        case .connected: log("chat connected")
        case .waiting(let seconds, let reason): log("chat waiting \(seconds) \(reason)")
        case .unavailable(let why): log("chat unavailable \(why)")
        default: break
        }
        switch event {
        case .connected: chatNote = nil
        case .heat(let value): heat = value
        // A short gap closes by itself and is not worth a word.
        case .waiting(let seconds, let reason): if seconds > 2 { chatNote = "\(reason)，\(seconds) 秒后重连" }
        case .unavailable(let why): chatNote = why
        case .remove(let id):
            fresh.removeAll { $0.id == id }
            messages.removeAll { $0.id == id }
            held.removeAll { $0.id == id }
            pinned.removeAll { $0.id == id }
        case .message(let message):
            chatNote = nil
            fresh.append(message)
            if case .highlight(_, let seconds) = message.kind { pin(message, seconds) }
            if !Blocklist.shared.blocks(message) { if lent { pip.words?.push(message) } else { onDanmaku?(message) } }
            scheduleFlush()
        }
    }

    private func pin(_ message: ChatMessage, _ seconds: Int) {
        pinned.append(message)
        if pinned.count > 6 { pinned.removeFirst() }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(min(600, max(15, seconds))))
            self?.pinned.removeAll { $0.id == message.id }
        }
    }

    /// Busy rooms send far faster than a list should be rebuilt.
    private func scheduleFlush() {
        guard flush == nil else { return }
        flush = Task {
            try? await Task.sleep(for: .milliseconds(250))
            flush = nil
            guard !Task.isCancelled else { return }
            var known = Set((messages.suffix(80) + held.suffix(80)).map(\.id))
            let new = fresh.filter { !Blocklist.shared.blocks($0) && known.insert($0.id).inserted }
            fresh = []
            if reading, messages.count > 1500 { held = (held + new).suffix(Self.keep) } else { messages += new }
            trim()
        }
    }

    private func trim() { if !reading, messages.count > Self.keep + 60 { messages.removeFirst(messages.count - Self.keep) } }

    // MARK: extras

    func sleep(after minutes: Int?) {
        sleepTask?.cancel()
        sleepAt = minutes.map { .now.addingTimeInterval(Double($0) * 60) }
        guard let minutes else { return }
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            guard !Task.isCancelled else { return }
            sleepAt = nil
            pause()
        }
    }

    private func lend(_ on: Bool) {
        lent = on
        // The app may be in the background already, where the captions were stopped.
        if on, phase != .paused { follow() }
    }

    private func pipChanged(_ on: Bool) {
        // One that failed to open was never there, and its end means nothing.
        let was = inPiP
        inPiP = on
        log("small window \(on)")
        if !on, was, !pip.returning { onPiPEnd?() }
        if closed, !on { pip.detach() }
    }

    private func log(_ text: String) {
        #if DEBUG
        print("[\(Date.now.formatted(date: .omitted, time: .standard))] \(key.platform.rawValue) \(text)")
        #endif
    }

    private func nowPlaying() {
        var info: [String: Any] = [MPMediaItemPropertyTitle: room?.title ?? name, MPMediaItemPropertyArtist: name,
                                   MPNowPlayingInfoPropertyIsLiveStream: true, MPNowPlayingInfoPropertyPlaybackRate: phase == .playing ? 1.0 : 0.0]
        if case .offline = phase { info = [:] }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info.isEmpty ? nil : info
        guard let avatar, !info.isEmpty else { return }
        Task {
            guard let image = await ImageStore.shared.load(avatar, pixels: 512), !closed else { return }
            let art = Artwork.make(image)
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = art
        }
    }
}

/// The system asks for artwork on its own queue.
private enum Artwork {
    nonisolated static func make(_ image: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: image.size) { _ in image } }
}

/// Blocked words and patterns, compiled once per change.
final class Blocklist {
    static let shared = Blocklist()
    private var options = DanmakuOptions()
    private var words: [String] = []
    private var patterns: [NSRegularExpression] = []

    func blocks(_ message: ChatMessage) -> Bool {
        let now = Preferences.shared.options.danmaku
        if now.words != options.words || now.patterns != options.patterns {
            words = now.words.map { $0.lowercased() }
            patterns = now.patterns.compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
        }
        options = now
        guard !words.isEmpty || !patterns.isEmpty else { return false }
        let text = message.text
        // Very long messages are cut so that a slow pattern cannot hold up the app.
        let short = String(text.prefix(300)), low = short.lowercased()
        return words.contains { low.contains($0) } || patterns.contains { $0.firstMatch(in: short, range: NSRange(short.startIndex..., in: short)) != nil }
    }
}
