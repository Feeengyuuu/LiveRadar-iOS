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
        /// The phone has no network.
        case waiting
        case offline
        case failed(String)
    }
    enum Surface { case none, layer(CALayer), embed(URL) }

    let streamer: Streamer
    let key: RoomKey
    private(set) var phase = Phase.loading {
        didSet { if phase != oldValue { log("\(phase)"); WatchKeeper.shared.follow(self, playing: phase == .playing && !closed && chief) } }
    }
    private(set) var surface = Surface.none
    private(set) var qualities: [Quality] = []
    private(set) var quality: Quality?
    private(set) var sources: [StreamSource] = []
    private(set) var line = 0
    private(set) var stats = EngineStats()
    private(set) var heat: Int?
    private(set) var messages: [ChatMessage] = []
    /// What was paid for and is still up, the newest last.
    private(set) var pinned: [Pinned] = []
    /// Gifts of the last few seconds.
    private(set) var tray: [ChatMessage] = []
    @ObservationIgnored private var runs: [String: (message: ChatMessage, at: Date, listed: Bool)] = [:]
    @ObservationIgnored private var updates: [String: ChatMessage] = [:]
    @ObservationIgnored private var seen: [String: Date] = [:]
    @ObservationIgnored private var trayAt: [String: Date] = [:]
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
    var watched = false { didSet { if watched != oldValue { watched ? follow() : captions.stop() } } }
    var failed: Bool { if case .failed = phase { true } else { false } }
    /// It goes on looking by itself, so that nobody has to ask again.
    var expects: Bool { phase == .offline || (failed && phase != .failed(Self.unknown)) }
    private static let unknown = "找不到这个直播间"
    /// The page of YouTube's player, kept so that it goes on when it changes places.
    @ObservationIgnored var page: WKWebView?
    @ObservationIgnored var pageURL: URL?
    private(set) var canPiP = false
    /// Of several rooms on the screen this is the one that was picked: its chat is shown, and it is the one that counts as watched.
    var chief = true {
        didSet {
            guard chief != oldValue, !closed, work != nil else { return }
            WatchKeeper.shared.follow(self, playing: phase == .playing && chief)
            nowPlaying()
        }
    }
    /// Any number of them can be heard.
    var loud = true { didSet { if loud != oldValue { mute(); if joined, !closed { Stage.shared.attend() } } } }
    /// Of several rooms any can do without captions.
    var captioned = true { didSet { if captioned != oldValue { Stage.shared.attend() } } }
    /// One of several. It then has no small window of the system, and leaves the sound to the others when it is closed.
    private(set) var joined = false
    /// The best quality while there are several.
    @ObservationIgnored private var cap: QualityLimit?
    private var maxRank: Int {
        #if DEBUG
        // `-rank 3` tries one quality, whatever is set.
        let asked = UserDefaults.standard.integer(forKey: "rank")
        if asked > 0 { return asked }
        #endif
        return min(Preferences.shared.maxRank, cap?.rawValue ?? .max)
    }
    @ObservationIgnored private var commands: [(MPRemoteCommand, Any)] = []
    /// Rises with every picture change, so that views can follow without comparing layers.
    private(set) var surfaceID = 0

    /// Where the comments fly now. The next page takes them over from it.
    @ObservationIgnored var canvas: DanmakuCanvas?
    /// The danmaku canvas listens here.
    @ObservationIgnored var onDanmaku: ((ChatMessage) -> Void)?
    /// Stops the flying comment at a place of the window, and lets it go again.
    @ObservationIgnored var holdDanmaku: ((CGPoint) -> (ChatMessage, CGRect)?)?
    @ObservationIgnored var letDanmakuGo: (() -> Void)?
    @ObservationIgnored private(set) lazy var desk = { let desk = ChatDesk(); desk.session = self; return desk }()
    let captions = Captions()
    let interpreter = Interpreter()
    @ObservationIgnored let pip = PictureInPicture()
    /// The small window was closed, rather than expanded.
    @ObservationIgnored var onPiPEnd: (() -> Void)?
    @ObservationIgnored private var flv: FLVEngine?
    @ObservationIgnored private var hls: HLSEngine?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var chatTask: Task<Void, Never>?
    @ObservationIgnored private var fresh: [ChatMessage] = []
    @ObservationIgnored private var flush: Task<Void, Never>?
    @ObservationIgnored private var attempts = 0
    /// How often it has looked whether the room is back.
    @ObservationIgnored private var looks = 0
    @ObservationIgnored private var steadyTask: Task<Void, Never>?
    /// When it last asked for another address because of an advertisement.
    @ObservationIgnored private var dodged: Date?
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
        captions.onLate = { [weak self] late in
            #if DEBUG
            if let late { self?.log("captions late \(String(format: "%.1f", late))") }
            #endif
            self?.flv?.captions(late: late)
        }
        pip.isPaused = { [weak self] in self?.phase == .paused }
        pip.onPlay = { [weak self] in $0 ? self?.resume() : self?.pause() }
    }

    /// A recording is on, not a broadcast.
    private(set) var recorded = false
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
        rehearse()
        // `-tributes YES` plays made-up gifts and paid words of this platform.
        if UserDefaults.standard.bool(forKey: "tributes") {
            Task { [weak self, key] in
                try? await Task.sleep(for: .seconds(4))
                for round in 0..<20 {
                    for message in TributeSamples.play(key.platform, round) { self?.take(.message(message)); try? await Task.sleep(for: .milliseconds(700)) }
                    try? await Task.sleep(for: .seconds(9))
                }
            }
        }
        // `-sample "one|two"` lets chosen comments fly, to look at the type.
        if let sample = UserDefaults.standard.string(forKey: "sample")?.split(separator: "|").map(String.init) {
            Task { [weak self] in
                for round in 0..<40 {
                    for (index, line) in sample.enumerated() { let who = line.split(separator: "=").map(String.init), words = who.last ?? line; let parts = await ChatPart.sample(words, on: self?.key.platform ?? .douyu); self?.take(.message(ChatMessage(id: "sample\(round)-\(index)", user: who.count > 1 ? who[0] : "测试User\(index)", parts: parts, color: index % 2 == 1 ? 0xFFD94D : nil))) }
                    try? await Task.sleep(for: .seconds(6))
                }
            }
        }
        #endif
    }

    func close() {
        guard !closed else { return }
        closed = true
        interpreter.stop()
        WatchKeeper.shared.follow(self, playing: false)
        work?.cancel()
        chatTask?.cancel()
        steadyTask?.cancel()
        flush?.cancel()
        releasing?.cancel()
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
        for (command, target) in commands { command.removeTarget(target) }
        commands = []
        guard !joined else { return }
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
        on(.networkChanged) { [weak self] _ in self?.networkChanged() }
        on(UIApplication.didEnterBackgroundNotification) { [weak self] _ in self?.background(true) }
        on(UIApplication.willEnterForegroundNotification) { [weak self] _ in self?.background(false) }
        let remote = MPRemoteCommandCenter.shared()
        commands = [(remote.playCommand, remote.playCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.resume() }; return .success }),
                    (remote.pauseCommand, remote.pauseCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.pause() }; return .success })]
    }

    private func background(_ away: Bool) {
        // Nobody reads them there, and listening costs power.
        if away { if !lent { captions.stop() } } else if phase != .paused { follow() }
        guard !pip.active else { return }
        if away {
            guard phase != .paused else { return }
            if Preferences.shared.options.backgroundAudio, loud { hls?.detach(true) } else { pause(); pausedByBackground = true }
        } else {
            hls?.detach(false)
            hls?.catchUp()
            if pausedByBackground { pausedByBackground = false; resume() }
        }
    }
    @ObservationIgnored private var pausedByBackground = false

    // MARK: several at once

    func join(_ cap: QualityLimit) {
        joined = true
        self.cap = cap
        pip.detach()
    }

    /// The others are gone.
    func part() {
        guard joined else { return }
        joined = false
        cap = nil
        chief = true
        loud = true
        captioned = true
        if case .layer(let layer) = surface { attach(layer) }
    }

    /// Back to the quality that is wanted for one room alone.
    func sharpen() {
        guard !joined, chosen == nil, phase == .playing, let quality, let best = QualityRank.pick(qualities, prefer: nil, maxRank: maxRank), best.rank > quality.rank else { return }
        reload()
    }

    private func attach(_ layer: CALayer) {
        pip.attach(layer, automatic: Preferences.shared.options.autoPiP, words: Preferences.shared.options.wordsInWindow ? WordsWindow(self) : nil)
    }

    private func mute() {
        flv?.muted = Self.silent || !loud
        hls?.player.isMuted = Self.silent || !loud
    }

    // MARK: playback

    func reload() {
        attempts = 0
        looks = 0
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

    /// Skips what is still spare, at the viewer's wish.
    func catchUp() { if phase == .playing { flv?.catchUp() } }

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
                let ready = try await ask()
                try Task.checkCancellation()
                begin(ready)
            } catch LiveError.offline {
                if !Task.isCancelled { over() }
            } catch LiveError.notFound {
                if !Task.isCancelled { phase = .failed(Self.unknown) }
            } catch {
                if !Task.isCancelled { retry(error.localizedDescription) }
            }
        }
    }

    private func ask() async throws -> Playback {
        #if DEBUG
        if let cut { throw cut }
        #endif
        let ready = try await Platforms.service(key.platform).playback(key.id, prefer: chosen, maxRank: maxRank)
        guard !ready.sources.isEmpty else { throw LiveError.offline }
        return ready
    }

    private func begin(_ ready: Playback) {
        qualities = ready.qualities
        quality = ready.current
        sources = ready.sources
        recorded = sources.first?.kind == .file
        // Later attempts begin on another line.
        play(attempts % sources.count)
    }

    private func over() {
        flv?.close()
        hls?.stop()
        captions.stop()
        phase = .offline
        nowPlaying()
        lookOut()
    }

    // MARK: coming back

    /// Nothing plays and no attempt is under way: looks now and then, ever more rarely, and goes on by itself once the room is back.
    /// What is on the screen stays until then.
    private func lookOut() {
        work?.cancel()
        work = Task {
            while !Task.isCancelled {
                looks += 1
                try? await Task.sleep(for: .seconds(min(60, 10 * looks)))
                if Task.isCancelled { return }
                if phase == .offline, await !onAir() { continue }
                do {
                    let ready = try await ask()
                    if Task.isCancelled { return }
                    log("back")
                    if phase == .offline { attempts = 0; phase = .loading }
                    claimSound()
                    return begin(ready)
                } catch LiveError.offline {
                    // The connection is there again, but the streamer has left meanwhile.
                    if !Task.isCancelled, phase != .offline { return over() }
                } catch {}
            }
        }
    }

    /// Asking this is lighter than asking for the stream.
    private func onAir() async -> Bool {
        #if DEBUG
        if cut != nil { return false }
        #endif
        guard case .success(let found) = await Platforms.service(key.platform).statuses([key.id])[key.id] else { return false }
        if info != nil { info = found }
        // Whoever watched a recording gets the next one. After a broadcast nobody asked for old videos.
        return found.state == .live || found.state == .replay && recorded
    }

    private func networkChanged() {
        guard !closed else { return }
        let online = Preferences.shared.online
        log(online ? "network back" : "network gone")
        switch phase {
        case .playing, .paused, .offline: break
        case .loading, .stalled, .retrying, .waiting, .failed: if online { reload() } else if !failed { phase = .waiting }
        }
    }

    #if DEBUG
    @ObservationIgnored private var cut: (any Error)?
    /// `-rehearse "outage|8|25"` takes the network away from the 8th to the 25th second, `offair` the streamer, and `fault` only the platform's answers. `late` holds the picture up for that long, and `ad` pretends that an advertisement begins.
    private func rehearse() {
        guard let part = UserDefaults.standard.string(forKey: "rehearse")?.split(separator: "|").map(String.init), part.count == 3, let from = Double(part[1]), let to = Double(part[2]) else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(from))
            guard let self, !closed else { return }
            if part[0] == "ad" { var next = stats; next.ad = true; measured(next); return }
            if part[0] == "late" { flv?.lag(to - from); return }
            cut = part[0] == "offair" ? LiveError.offline : URLError(.notConnectedToInternet)
            if part[0] == "outage" { Preferences.shared.pretend(online: false) }
            flv?.close()
            hls?.stop()
            retry("测试中断")
            try? await Task.sleep(for: .seconds(to - from))
            cut = nil
            if part[0] == "outage" { Preferences.shared.pretend(online: true) }
        }
    }
    #endif

    private func play(_ index: Int) {
        guard !closed else { return }
        line = index
        let source = sources[index]
        switch source.kind {
        case .flv, .pieces:
            hls?.stop()
            let engine = flv ?? FLVEngine()
            if flv == nil {
                engine.muted = Self.silent || !loud
                engine.onState = { [weak self] in self?.engineChanged($0) }
                engine.onStats = { [weak self] in self?.measured($0) }
                flv = engine
            }
            show(.layer(engine.layer))
            engine.open(source, buffer: latency.seconds, chase: latency.chase(cellular: Preferences.shared.onCellular))
        case .hls, .file:
            flv?.close()
            let engine = hls ?? HLSEngine()
            if hls == nil {
                engine.player.isMuted = Self.silent || !loud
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
        case .flv, .pieces:
            guard let flv else { return }
            captions.follow(.init(id: "flv", packets: { _ in
                AsyncThrowingStream(bufferingPolicy: .bufferingNewest(400)) { out in
                    flv.listen { out.yield([$0]) }
                    out.onTermination = { _ in flv.listen(nil) }
                }
            }, position: { flv.position }), language, options, crowded: joined)
        case .hls, .file:
            let rank = maxRank
            guard let sound = source.sound else { return captions.stop(options.on ? "这条线路取不到声音，不能生成字幕" : nil) }
            captions.follow(.init(id: sound.absoluteString, packets: { [key, chosen, line] again in
                // An address that no longer answers is asked for anew.
                PlaylistSound.packets(headers: source.headers) {
                    guard again else { return sound }
                    let now = try await Platforms.service(key.platform).playback(key.id, prefer: chosen, maxRank: rank).sources
                    return (now.indices.contains(line) ? now[line].sound : nil) ?? now.lazy.compactMap(\.sound).first ?? sound
                }
            },
                                  position: { [weak self] in self?.hls?.player.currentItem?.currentDate()?.timeIntervalSince1970 }), language, options, crowded: joined)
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
        if case .layer(let layer) = next, !joined { attach(layer) } else { pip.detach() }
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
                if !Task.isCancelled { attempts = 0; looks = 0 }
            }
        case .stalled: phase = Preferences.shared.online ? .stalled : .waiting
        case .ended(let why): retry(why)
        }
    }

    private func measured(_ next: EngineStats) {
        let ad = next.ad && !stats.ad
        stats = next
        // A new address usually leads straight back to the stream. If not, the advertisement is simply shown.
        if ad, phase == .playing, dodged.map({ -$0.timeIntervalSinceNow > 120 }) ?? true { dodged = .now; log("ad"); load() }
        pip.words?.shape(CGSize(width: next.width, height: next.height))
        Task { log("\(next.codec) \(await flv?.shown() ?? "") \(next.width)x\(next.height) fps \(Int(next.fps)) buffer \(String(format: "%.1f", next.buffer))\(next.behind.map { String(format: " behind %.1f", $0) } ?? "") chat \(messages.count)") }
    }

    private func retry(_ why: String) {
        log("ended: \(why)")
        steadyTask?.cancel()
        // Without a network attempts are not worth counting. It goes on when the system reports one.
        guard Preferences.shared.online else {
            phase = .waiting
            return lookOut()
        }
        attempts += 1
        guard attempts <= 8 else {
            phase = .failed(why)
            return lookOut()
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
        #if DEBUG
        // `-alone YES` leaves the real viewers out, for pictures that are shown to others.
        if UserDefaults.standard.bool(forKey: "alone") { return }
        #endif
        let stream = Platforms.service(key.platform).chat(key.id)
        chatTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { return }
                self.take(event)
            }
        }
    }

    /// Takes away what a viewer has said, once they are blocked.
    func forget(_ user: String) {
        ahead.remove { $0.user == user }
        fresh.removeAll { $0.user == user }
        messages.removeAll { $0.user == user }
        held.removeAll { $0.user == user }
        pinned.removeAll { $0.message.user == user }
        tray.removeAll { $0.user == user }
    }

    /// Comments wait as long as the picture trails behind those who write them. One's own are seen at once.
    private func fly(_ message: ChatMessage) {
        let hold = Preferences.shared.options.danmaku.follows ? CommentQueue.hold(behind: stats.behind) : 0
        let own = AccountStore.shared.accounts[key.platform]?.name
        guard hold > 0 || !ahead.isEmpty, own?.lowercased() != message.user.lowercased() else { return send(message) }
        ahead.add(message, at: message.at.timeIntervalSinceReferenceDate)
        guard releasing == nil else { return }
        releasing = Task { [weak self] in
            while let self, !Task.isCancelled, !ahead.isEmpty {
                // Asked for anew each time, because the picture is catching up.
                let hold = Preferences.shared.options.danmaku.follows ? CommentQueue.hold(behind: stats.behind) : 0
                for message in ahead.due(Date.now.timeIntervalSinceReferenceDate, hold: hold) where !Blocklist.shared.blocks(message, on: key.platform) { send(message) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            self?.releasing = nil
        }
    }
    @ObservationIgnored private var ahead = CommentQueue()
    @ObservationIgnored private var releasing: Task<Void, Never>?

    private func send(_ message: ChatMessage) { if lent { pip.words?.push(message) } else { onDanmaku?(message) } }

    /// Sends the comment off in the viewer's language. When that takes too long it flies as it was written, and only the chat gets the translation.
    private func interpreted(_ message: ChatMessage) -> Bool {
        let options = Preferences.shared.options
        var wanted = options.talk.target.code
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "talk") { wanted = "zh-Hans" }
        #endif
        guard let target = wanted else { interpreter.stop(); return false }
        guard message.kind == .chat || message.kind == .highlight else { return false }
        var waits = true, flown = false
        let spoken = (options.captions.languages[streamer.id] ?? guessedLanguage).written
        let hopeful = interpreter.translate(message, into: target, expected: spoken) { [weak self] text in
            guard let self, !closed else { return }
            var next = message
            next.translation = text
            updates[message.id] = next
            if let index = pinned.firstIndex(where: { $0.id == message.id }) { pinned[index].message = next }
            scheduleFlush()
            if waits { waits = false; flown = true; fly(next) }
        }
        guard hopeful else { return false }
        if !flown {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                if waits { waits = false; self?.fly(message) }
            }
        }
        return true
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
            ahead.remove { $0.id == id }
            fresh.removeAll { $0.id == id }
            messages.removeAll { $0.id == id }
            held.removeAll { $0.id == id }
            pinned.removeAll { $0.id == id }
        case .message(let message):
            chatNote = nil
            guard !Blocklist.shared.blocks(message, on: key.platform), isNew(message) else { return }
            if !interpreted(message) { fly(message) }
            if message.kind == .gift, message.tribute != nil { give(message) } else {
                fresh.append(message)
                if (message.tribute?.seconds ?? 0) > 0 { pin(message) }
            }
            scheduleFlush()
        }
    }

    /// Paid words are sent again after every new connection, and a purchase may be announced in several ways.
    private func isNew(_ message: ChatMessage) -> Bool {
        guard message.tribute != nil, message.kind != .gift else { return true }
        let last = seen.updateValue(.now, forKey: message.id)
        return last.map { message.kind == .notice && $0.timeIntervalSinceNow < -120 } ?? true
    }

    /// Gifts given in one go are one line that counts up.
    private func give(_ message: ChatMessage) {
        guard let given = message.tribute else { return }
        let key = given.combo ?? message.id, last = runs[key].flatMap { $0.at.timeIntervalSinceNow > -12 ? $0 : nil }
        var now = message
        if let last, let before = last.message.tribute {
            let sum = before.joined(by: given)
            now = ChatMessage(id: last.message.id, kind: .gift, user: message.user, parts: [.text("送出 \(sum.count) 个\(sum.name)")], userColor: message.userColor, badges: message.badges, tribute: sum)
        }
        let worth = now.tribute?.yuan, shown = Preferences.shared.options.gifts.shows(worth)
        if runs.count > 300 { runs = runs.filter { $0.value.at.timeIntervalSinceNow > -12 } }
        runs[key] = (now, .now, shown || last?.listed == true)
        guard shown else { return }
        if last?.listed == true { updates[now.id] = now } else { fresh.append(now) }
        show(now)
        // A rocket stays up like paid words do.
        if (worth ?? 0) >= 500 { now.tribute?.seconds = 60; pin(now) }
    }

    private func show(_ message: ChatMessage) {
        if let index = tray.firstIndex(where: { $0.id == message.id }) { tray[index] = message } else {
            tray.append(message)
            if tray.count > 2 { trayAt[tray.removeFirst().id] = nil }
        }
        trayAt[message.id] = .now
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, let last = trayAt[message.id], last.timeIntervalSinceNow < -4.9 else { return }
            trayAt[message.id] = nil
            tray.removeAll { $0.id == message.id }
        }
    }

    private func pin(_ message: ChatMessage) {
        let item = Pinned(message), rest = item.until.timeIntervalSinceNow
        guard rest > 1 else { return }
        if let index = pinned.firstIndex(where: { $0.id == item.id }) { pinned[index] = item } else {
            // Those that were up before come at once, and in their own order.
            pinned.insert(item, at: pinned.lastIndex { $0.from <= item.from }.map { $0 + 1 } ?? 0)
        }
        if pinned.count > 12 { pinned.removeFirst() }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(rest))
            self?.pinned.removeAll { $0.id == item.id && $0.until <= .now + 0.5 }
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
            let new = fresh.map { updates[$0.id] ?? $0 }.filter { !Blocklist.shared.blocks($0, on: key.platform) && known.insert($0.id).inserted }
            fresh = []
            if !updates.isEmpty {
                let updates = updates
                self.updates = [:]
                for index in messages.indices { if let next = updates[messages[index].id] { messages[index] = next } }
                for index in held.indices { if let next = updates[held[index].id] { held[index] = next } }
            }
            if reading, messages.count > 1500 { held = (held + new).suffix(Self.keep) } else { messages += new }
            trim()
        }
    }

    private func trim() { if !reading, messages.count > Self.keep + 60 { messages.removeFirst(messages.count - Self.keep) } }

    // MARK: extras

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
        if closed || joined, !on { pip.detach() }
    }

    private func log(_ text: String) {
        #if DEBUG
        print("[\(Date.now.formatted(date: .omitted, time: .standard))] \(key.platform.rawValue) \(text)")
        #endif
    }

    private func nowPlaying() {
        guard chief else { return }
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

    func blocks(_ message: ChatMessage, on platform: Platform) -> Bool {
        let now = Preferences.shared.options.danmaku
        if !now.people.isEmpty, now.people.contains(ChatDesk.name(message.user, platform)) { return true }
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
