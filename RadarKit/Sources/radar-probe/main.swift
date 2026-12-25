import AVFoundation
import Foundation
import RadarKit

// radar-probe status <file with platform|id lines>
// radar-probe play <platform> <id> [seconds] [jpeg path]
// radar-probe chat <platform> <id> [seconds]
// radar-probe engine <platform> <id> [seconds]
// radar-probe address <platform> <id>: the addresses of its lines, to look at the bytes themselves
// radar-probe crowd <seconds> <platform|id|language code>...
let args = Array(CommandLine.arguments.dropFirst())
func say(_ text: String) { print(text); fflush(stdout) }
func page(_ url: URL) async -> String? { (try? await URLSession.shared.data(from: url)).map { String(decoding: $0.0, as: UTF8.self) } }

if ProcessInfo.processInfo.environment["RADAR_TRACE"] != nil { SocketChat.trace = { print("   ~", $0) } }

// RADAR_DOUYIN=made-up: opens Douyin's page as if signed in.
if let value = ProcessInfo.processInfo.environment["RADAR_DOUYIN"] { Accounts.use(Account(.douyin, cookies: ["sessionid": value]), for: .douyin) }

/// How many pictures a quality really gives in some seconds.
@MainActor func frames(_ platform: Platform, _ id: String, _ quality: Quality, _ early: Bool) async -> String {
    guard let play = try? await Platforms.service(platform).playback(id, prefer: quality.id, maxRank: 5), let source = play.sources.first else { return "\(quality.name) none" }
    let list = LiveList(headers: source.headers)
    let item = AVPlayerItem(asset: early ? list.asset(source.url, options: nil) : AVURLAsset(url: source.url)), output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
    item.add(output)
    let player = AVPlayer(playerItem: item)
    player.isMuted = true
    player.play()
    var count = 0
    for _ in 0..<900 {
        try? await Task.sleep(for: .milliseconds(20))
        let now = item.currentTime()
        if output.hasNewPixelBuffer(forItemTime: now), output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) != nil { count += 1 }
    }
    player.pause()
    withExtendedLifetime(list) {}
    let tags = early ? (await page(source.url) ?? "").split(separator: "\n").filter { $0.hasPrefix("#") && !$0.hasPrefix("#EXTINF") && !$0.hasPrefix("#EXT-X-PROGRAM") }.prefix(9).map { "\n     " + $0.prefix(110) }.joined() : ""
    return "\(quality.name) \(early ? "ours" : "plain") frames \(count) size \(item.presentationSize) status \(item.status.rawValue) \(item.error?.localizedDescription ?? "")" + tags
}

switch args.first {
case "suggest":
    // radar-probe suggest <Streamers.json>
    let list = try StreamerList.read(Data(contentsOf: URL(filePath: args[1])))
    var status = [String: RoomStatus]()
    for (platform, keys) in Dictionary(grouping: list.compactMap(\.key), by: \.platform) where platform != .douyin && platform != .youtube {
        for case (let id, .success(let room)) in await Platforms.service(platform).statuses(keys.map(\.id)) { status[Streamer(RoomKey(platform, id), name: "").id] = room }
    }
    let languages = Taste.languages(list, status)
    say("languages \(languages)")
    for interest in Taste.interests(list, status).prefix(12) {
        var found = [Platform: [RoomStatus]]()
        for place in interest.places {
            do { found[place.platform, default: []] += try await Platforms.service(place.platform).browse(place.area, languages: languages) } catch { say("  \(place.platform) \(place.area): \(error)") }
        }
        let picked = Taste.pick(interest, found, followed: list, hidden: [])
        say("\(interest.weight) \(interest.name) \(interest.places.map { "\($0.platform.rawValue)/\($0.area.id)" }) from \(interest.from.map(\.name).prefix(4)): \(picked.count) \(picked.prefix(6).map { "\($0.name)/\($0.key.platform.rawValue)" })")
    }
case "matches":
    // radar-probe matches: what each source has, what stands on two of them, and what nobody dates properly.
    let from = Date.now - 7 * 86400, to = Date.now + 30 * 86400
    async let first = Matches.list(from: from, to: to), second = DouyuMatches.list(from: from), third = Sports.list(from: .now - 3 * 86400, to: .now + 14 * 86400)
    let (one, two, three) = try await (first, second, third), all = Matches.merge(one, two)
    say("bilibili \(one.count) douyu \(two.count) together \(all.count) sports \(three.count)")
    for match in all where match.rooms.count > 1 { say("both: \(match.start) \(match.event) \(match.home?.name ?? match.title) \(match.away?.name ?? "")") }
    for match in two { say("douyu \(match.state) \(match.start) \(match.event) | \(match.home?.name ?? match.title) \(match.home?.score ?? 0):\(match.away?.score ?? 0) \(match.away?.name ?? "") game \(match.game ?? 0) casters \(match.casters.count)") }
    for (league, some) in Dictionary(grouping: three, by: \.event) { say("\(league) \(some.count) \(some.first!.start) - \(some.last!.start)") }
    say("untranslated \(Set(three.flatMap { [$0.home, $0.away] }.compactMap { $0 }.filter { $0.name.allSatisfy(\.isASCII) && !$0.name.isEmpty }.map(\.name)).sorted())")
case "status":
    let text = try String(contentsOfFile: args[1], encoding: .utf8)
    var groups = [Platform: [String]]()
    for line in text.split(whereSeparator: \.isNewline) {
        let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count > 1, let platform = Platform(rawValue: parts[0]) { groups[platform, default: []].append(parts[1]) }
    }
    // `reruns` behind it asks instead which rooms on Bilibili have a recording to show.
    if args.count > 2, args[2] == "reruns" { for (id, shows) in await Bilibili.shared.reruns(groups[.bilibili] ?? []) where !shows { say("nothing to show: \(id)") }; exit(0) }
    await withTaskGroup(of: (Platform, [String: Result<RoomStatus, any Error>], Double).self) { group in
        for (platform, ids) in groups {
            group.addTask { let began = Date(); return (platform, await Platforms.service(platform).statuses(ids), Date().timeIntervalSince(began)) }
        }
        for await (platform, found, took) in group {
            say("== \(platform.rawValue) \(String(format: "%.1fs", took))")
            for (id, result) in found.sorted(by: { $0.key < $1.key }) {
                switch result {
                case .success(let room): say("\(platform.rawValue)|\(id)|\(room.state.rawValue)|\(room.name)|\(room.heat.map(String.init) ?? "-")|\(room.avatar != nil ? "A" : "-")\(room.cover != nil ? "C" : "-")\(room.startedAt != nil ? "T" : "-")|\(room.category)|\(room.title.prefix(40))")
                case .failure(let error): say("\(platform.rawValue)|\(id)|ERROR|\(error.localizedDescription)")
                }
            }
        }
    }
case "play", "engine":
    guard args.count > 2, let platform = Platform(rawValue: args[1]) else { say("?"); exit(2) }
    let seconds = args.count > 3 ? Double(args[3]) ?? 8 : 8
    let play = try await Platforms.service(platform).playback(args[2], prefer: nil, maxRank: QualityRank.source)
    say("\(platform.rawValue) \(args[2]) now=\(play.current?.name ?? "-") qualities=\(play.qualities.map { "\($0.name)/\($0.rank)" }.joined(separator: ",")) lines=\(play.sources.map { "\($0.kind):\($0.line)" })")
    if args[0] == "engine" {
        let flv = play.sources.filter { $0.kind == .flv || $0.kind == .pieces }, index = args.count > 4 ? Int(args[4]) ?? 0 : 0
        guard flv.indices.contains(index) else { say("no flv"); exit(1) }
        var source = flv[index]
        // Through a relay that makes the network worse, given as "http://127.0.0.1:8123/".
        if let other = ProcessInfo.processInfo.environment["ADDRESS"].flatMap(URL.init) { source = StreamSource(kind: .pieces, url: other, line: source.line) }
        if let relay = ProcessInfo.processInfo.environment["RELAY"], let far = source.url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics), let url = URL(string: relay + far) {
            source = StreamSource(kind: source.kind, url: url, line: source.line)
        }
        let began = Date()
        let engine = FLVEngine()
        engine.onState = { say("  state \($0) at \(String(format: "%.1f", Date().timeIntervalSince(began)))") }
        engine.muted = true
        engine.onStats = { say(String(format: "  held %.2f behind %.2f rate %.2f spare %.2f fps %.0f ad %.0f", $0.buffer, $0.behind ?? -1, $0.rate, $0.spare, $0.fps, $0.ad ? 1.0 : 0.0)) }
        engine.open(source)
        for second in 0..<Int(seconds) {
            try await Task.sleep(for: .seconds(1))
            // LAG=14: stands still for 7 seconds then, and asks for live 8 seconds after that.
            #if DEBUG
            if let from = ProcessInfo.processInfo.environment["LAG"].flatMap(Int.init) { if second == from { engine.lag(7) }; if second == from + 15 { say("  to live"); engine.catchUp() } }
            #endif
            say("  " + engine.diagnosis() + " | " + (await engine.shown()))
        }
        engine.close()
    } else {
        for source in play.sources.prefix(3) {
            switch source.kind {
            case .flv:
                do {
                    let result = try await StreamCheck.flv(source, seconds: seconds)
                    say("  \(source.line): \(result.codec) \(result.size) \(result.audio) first \(String(format: "%.2fs", result.firstMedia)) media \(String(format: "%.1fs", result.span)) video \(result.videoPackets) decoded \(result.decoded) failed \(result.failed) audio \(result.audioPackets) \(result.received / 1024) KB")
                    if args.count > 4, let jpeg = result.jpeg { try jpeg.write(to: URL(fileURLWithPath: args[4])) }
                } catch { say("  \(source.line): FAIL \(error.localizedDescription)") }
            case .hls, .file, .pieces:
                let result = try? await URLSession.shared.data(from: source.url)
                say("  \(source.line): HLS \((result?.1 as? HTTPURLResponse)?.statusCode ?? 0) \(result?.0.count ?? 0) bytes")
            case .embed: say("  \(source.url)")
            }
        }
    }
case "address":
    guard args.count > 2, let platform = Platform(rawValue: args[1]) else { say("?"); exit(2) }
    for source in try await Platforms.service(platform).playback(args[2], prefer: nil, maxRank: 1).sources { say("\(platform.rawValue) \(args[2]) \(source.kind)\t\(source.url.absoluteString)\t\(source.headers["Referer"] ?? "")") }
case "lists":
    // radar-probe lists <platform> <id>: the variants, and how many pictures each quality really gives in some seconds, with and without our playlist reader.
    guard args.count > 2, let platform = Platform(rawValue: args[1]) else { say("?"); exit(2) }
    let whole = try await Platforms.service(platform).playback(args[2], prefer: nil, maxRank: QualityRank.source)
    if let master = whole.sources.last, let text = await page(master.url) {
        for line in text.split(separator: "\n") where line.hasPrefix("#EXT-X-STREAM-INF") { say("  " + line.prefix(260)) }
    }
    // With `urls` behind it only the addresses, for another player.
    if args.count > 3 {
        for quality in whole.qualities where quality.rank > 1 { if let one = try? await Platforms.service(platform).playback(args[2], prefer: quality.id, maxRank: 5).sources.first { say("URL \(quality.id)=\(one.url.absoluteString)") } }
        exit(0)
    }
    let tries = whole.qualities.filter { $0.rank > 1 }.prefix(3).flatMap { quality in [true, false].map { early in Task { @MainActor in await frames(platform, args[2], quality, early) } } }
    for one in tries { say(await one.value) }
case "words":
    // radar-probe words <platform> <id> [seconds] [language code]: what is said, and how long after it could be heard.
    guard args.count > 2, let platform = Platform(rawValue: args[1]), #available(macOS 26, *) else { say("?"); exit(2) }
    let seconds = args.count > 3 ? Double(args[3]) ?? 30 : 30
    let play = try await Platforms.service(platform).playback(args[2], prefer: nil, maxRank: QualityRank.source), source = play.sources[0]
    let language = args.count > 4 ? SpokenLanguage(args[4])! : [.twitch, .kick].contains(platform) ? .english : .mandarin
    let listener = SpeechListener(language), engine = FLVEngine()
    let results = try await listener.start { say("  fetching \(Int($0 * 100))%") }
    let (queue, give) = AsyncStream<[SoundPacket]>.makeStream()
    if source.kind == .flv {
        engine.muted = true
        engine.listen { give.yield([$0]) }
        engine.open(source, buffer: 1.1)
    } else if let sound = source.sound {
        say("  sound from \(sound.lastPathComponent.prefix(40))")
        Task { do { for try await some in PlaylistSound.packets(sound, headers: source.headers) { give.yield(some) } } catch { say("  sound ended: \(error.localizedDescription)") } }
    }
    let flv = source.kind == .flv
    let feeding = Task { var newest = 0.0, count = 0; for await some in queue { await listener.hear(some); count += some.count; if let last = some.last { newest = last.time } }; say("  packets \(count) newest \(newest)") }
    let reading = Task {
        var lines = CaptionLines(), told = 0, delays = [Double](), seen = 0.0
        do {
            for try await heard in results {
                lines.take(heard)
                let now = flv ? engine.position : Date.now.timeIntervalSince1970
                if ProcessInfo.processInfo.environment["RADAR_TRACE"] != nil { say("   ~ \(heard.final ? "FINAL" : "     ") now \(String(format: "%.1f", now)) \(heard.words.map { "\($0.text)@\(String(format: "%.1f", $0.end))" }.joined(separator: "|"))") }
                // Below zero: the word was known before it was played.
                for word in lines.lines.flatMap(\.words) where word.start > seen + 0.05 { delays.append(now - word.end); seen = word.start }
                for line in lines.lines where line.settled && line.id >= told { say("  \(line.id) [\(String(format: "%.1f", line.end - line.start))s] \(line.text)"); told = line.id + 1 }
            }
        } catch { say("  recogniser ended: \(error)") }
        let sorted = delays.sorted()
        if !sorted.isEmpty { say("  words \(sorted.count), shown after being \(flv ? "played" : "broadcast"): middle \(String(format: "%.2f", sorted[sorted.count / 2])) s, slow \(String(format: "%.2f", sorted[sorted.count * 9 / 10])) s; last line: \(lines.lines.last?.text ?? "-")") }
    }
    try await Task.sleep(for: .seconds(seconds))
    give.finish()
    await feeding.value
    engine.close()
    await listener.stop()
    try await Task.sleep(for: .seconds(1))
    reading.cancel()
    await reading.value
case "crowd":
    // radar-probe crowd <seconds> <platform|id|language code>...: listens to several rooms at once.
    guard args.count > 3, #available(macOS 26, *), let seconds = Double(args[1]) else { say("?"); exit(2) }
    let rooms = args.dropFirst(2).map { $0.split(separator: "|").map(String.init) }
    await withTaskGroup(of: Void.self) { group in
        for room in rooms {
            group.addTask {
                do {
                    let source = try await Platforms.service(Platform(rawValue: room[0])!).playback(room[1], prefer: nil, maxRank: QualityRank.source).sources[0]
                    let listener = SpeechListener(SpokenLanguage(room[2])!, crowded: true), began = Date.now
                    let results = try await listener.start { _ in }
                    say("  \(room[1]) ready after \(String(format: "%.1f", -began.timeIntervalSinceNow)) s")
                    let engine = await FLVEngine()
                    let feeding = Task {
                        if let sound = source.kind == .flv ? nil : source.sound { for try await some in PlaylistSound.packets(sound, headers: source.headers) { await listener.hear(some) } } else {
                            let (queue, give) = AsyncStream<SoundPacket>.makeStream()
                            await MainActor.run { engine.muted = true; engine.onStats = { if Int(-began.timeIntervalSinceNow) % 6 == 0 { say(String(format: "  \(room[1]) held %.1f behind %.1f rate %.2f", $0.buffer, $0.behind ?? -1, $0.rate)) } }; engine.listen { give.yield($0) }; engine.open(source, buffer: 1.1) }
                            for await one in queue { await listener.hear([one]) }
                        }
                    }
                    let ending = Task { try await Task.sleep(for: .seconds(seconds)); feeding.cancel(); engine.close(); await listener.stop() }
                    var lines = CaptionLines(), words = 0, last = 0.0, trail = Trail()
                    do { for try await heard in results {
                        lines.take(heard)
                        // As the app does: the picture waits a little for the words.
                        if !heard.final, let end = heard.words.last?.end, let late = trail.heard(end, at: engine.position) { engine.captions(late: late); say(String(format: "  \(room[1]) words come %.1f s late", late)) }
                        if heard.final { words += heard.words.count }; last = -began.timeIntervalSinceNow
                    } } catch { say("  \(room[1]) ended: \(error)") }
                    _ = try? await ending.value
                    say("  \(room[1]) words \(words), last heard at \(Int(last)) s: \(lines.lines.suffix(2).map(\.text).joined(separator: " / "))")
                } catch { say("  \(room[1]) failed: \(error)") }
            }
        }
    }
case "nals":
    // What the first packets are made of.
    guard args.count > 2, let platform = Platform(rawValue: args[1]) else { say("?"); exit(2) }
    let play = try await Platforms.service(platform).playback(args[2], prefer: nil, maxRank: QualityRank.source)
    var request = URLRequest(url: play.sources[0].url), demuxer = FLVDemuxer(), left = 24, chunk = Data()
    for (name, value) in play.sources[0].headers { request.setValue(value, forHTTPHeaderField: name) }
    let (bytes, _) = try await URLSession.shared.bytes(for: request)
    reading: for try await byte in bytes {
        chunk.append(byte)
        guard chunk.count >= 8192 else { continue }
        for packet in try demuxer.feed(chunk) {
            switch packet {
            case .videoSetup(let codec, let setup): say("setup \(codec.rawValue) \(setup.map { String(format: "%02x", $0) }.joined())")
            case .video(_, let dts, let pts, let key, let data):
                var at = 0, units = [String]()
                while at + 5 <= data.count {
                    let size = Int(data[at]) << 24 | Int(data[at + 1]) << 16 | Int(data[at + 2]) << 8 | Int(data[at + 3])
                    units.append("\(data[at + 4] & 31):\(size)")
                    at += 4 + size
                }
                say("\(key ? "KEY" : "   ") dts \(dts) pts \(pts) bytes \(data.count) end \(at) nal \(units.prefix(12).joined(separator: " "))")
                left -= 1
                if left == 0 { break reading }
            default: break
            }
        }
        chunk = Data()
    }
case "chat":
    guard args.count > 2, let platform = Platform(rawValue: args[1]) else { say("?"); exit(2) }
    let seconds = args.count > 3 ? Double(args[3]) ?? 10 : 10
    let reader = Task {
        var count = 0, emotes = 0, coloured = 0
        for await event in Platforms.service(platform).chat(args[2]) {
            switch event {
            case .message(let message):
                count += 1
                emotes += message.parts.filter { if case .emote = $0 { true } else { false } }.count
                if message.color != nil || message.userColor != nil { coloured += 1 }
                if let given = message.tribute { say("  * \(given.name) x\(given.count) \(given.price) yuan=\(given.yuan.map { String($0) } ?? "?") \(given.seconds)s picture=\(given.picture != nil) face=\(given.avatar != nil) combo=\(given.combo ?? "-"): \(message.text)") }
                if count <= 4 { say("  [\(message.badges.map(\.label).joined(separator: ", "))] \(message.user): \(message.text)") }
            case .connected: say("  connected")
            case .heat(let value): if count < 5 { say("  heat \(value)") }
            case .waiting(let wait, let reason): say("  retry in \(wait)s: \(reason)")
            case .unavailable(let why): say("  unavailable: \(why)")
            case .remove: break
            }
        }
        return (count, emotes, coloured)
    }
    try await Task.sleep(for: .seconds(seconds))
    reader.cancel()
    let (count, emotes, coloured) = await reader.value
    say("\(platform.rawValue) \(args[2]): \(count) messages, \(emotes) emotes, \(coloured) coloured in \(Int(seconds))s")
default: say("status | play | chat | engine")
}
