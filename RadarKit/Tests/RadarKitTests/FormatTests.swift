import CoreMedia
import Foundation
import Testing
@testable import RadarKit

private func tag(_ type: UInt8, _ time: Int, _ body: [UInt8]) -> [UInt8] {
    var out = [type]
    out.be(UInt64(body.count), 3)
    out.be(UInt64(time & 0xFF_FFFF), 3)
    out.append(UInt8(time >> 24 & 0xFF))
    out += [0, 0, 0] + body
    out.be(UInt64(body.count + 11), 4)
    return out
}
private let head: [UInt8] = [0x46, 0x4C, 0x56, 1, 5, 0, 0, 0, 9, 0, 0, 0, 0]

@Suite struct FLVTests {
    private var sample: [UInt8] {
        head + tag(18, 0, [2, 0, 0]) + tag(9, 0, [0x17, 0, 0, 0, 0, 1, 2, 3]) + tag(8, 0, [0xAF, 0, 0x11, 0x90])
            + tag(9, 40, [0x17, 1, 0, 0, 80, 9, 9]) + tag(8, 43, [0xAF, 1, 7, 7]) + tag(9, 0x0100_0000, [0x27, 1, 0xFF, 0xFF, 0xD8, 5])
    }
    private var expected: [FLVPacket] {
        [.videoSetup(.h264, [1, 2, 3]), .audioSetup([0x11, 0x90]), .video(codec: .h264, dts: 40, pts: 120, key: true, data: [9, 9]),
         .audio(dts: 43, data: [7, 7]), .video(codec: .h264, dts: 0x0100_0000, pts: 0x0100_0000 - 40, key: false, data: [5])]
    }

    @Test func wholeStream() throws {
        var demuxer = FLVDemuxer()
        #expect(try demuxer.feed(Data(sample)) == expected)
    }

    @Test(arguments: [1, 2, 7, 13, 64]) func anySplit(_ size: Int) throws {
        var demuxer = FLVDemuxer(), found = [FLVPacket]()
        for start in stride(from: 0, to: sample.count, by: size) { found += try demuxer.feed(Data(sample[start..<min(start + size, sample.count)])) }
        #expect(found == expected)
    }

    @Test func hevcBothForms() throws {
        var demuxer = FLVDemuxer()
        let four = Array("hvc1".utf8)
        let bytes = head + tag(9, 0, [0x1C, 0, 0, 0, 0, 4]) + tag(9, 10, [0x90] + four + [8]) + tag(9, 20, [0x91] + four + [0, 0, 10, 6]) + tag(9, 30, [0xA3] + four + [7])
        #expect(try demuxer.feed(Data(bytes)) == [
            .videoSetup(.hevc, [4]), .videoSetup(.hevc, [8]), .video(codec: .hevc, dts: 20, pts: 30, key: true, data: [6]), .video(codec: .hevc, dts: 30, pts: 30, key: false, data: [7])])
    }

    @Test func refusesOtherData() {
        var demuxer = FLVDemuxer()
        #expect(throws: LiveError.self) { try demuxer.feed(Data("<html>not a stream</html>".utf8)) }
    }

    @Test func shortTagsAreSkipped() throws {
        var demuxer = FLVDemuxer()
        #expect(try demuxer.feed(Data(head + tag(9, 0, []) + tag(8, 0, [0xAF]) + tag(9, 0, [0x17, 1, 0, 0, 0]))) == [])
    }

    @Test func timelineJoinsJumps() {
        var line = Timeline()
        #expect(line.place(5_000_000) == 0)
        #expect(line.place(5_000_040) == 40)
        #expect(line.place(5_000_030) == 30)
        #expect(line.place(12) == 60)
        #expect(line.place(52) == 100)
        #expect(line.place(900_000) == 120)
    }

    @Test func aacSetups() throws {
        #expect(AACSetup([0x11, 0x90]) == AACSetup([0x11, 0x90, 0x56, 0xE5, 0x00]))
        let plain = try #require(AACSetup([0x11, 0x90]))
        #expect(plain.rate == 48000 && plain.channels == 2 && !plain.highEfficiency)
        let high = try #require(AACSetup([0x2B, 0x11, 0x88, 0x00]))
        #expect(high.highEfficiency && high.rate == 48000 && high.duration == 2048.0 / 48000)
        #expect(AACSetup([]) == nil)
    }
}

@Suite struct ByteTests {
    @Test func tarsRoundTrip() throws {
        let fields: [(Int, Tars)] = [(0, .int(0)), (1, .int(-5)), (2, .int(300)), (3, .int(70_000)), (4, .int(5_000_000_000)), (5, .text("你好")),
                                     (6, .bytes([1, 2, 3])), (7, .list([.int(1), .text("a")])), (8, .record([0: .int(9)])), (20, .text(String(repeating: "x", count: 300)))]
        let read = try Tars.read(Tars.write(fields))
        for (tag, value) in fields { #expect(read[tag] == value) }
    }

    @Test func brokenBytesThrow() {
        #expect(throws: (any Error).self) { try Tars.read([0x06, 200, 1]) }
        #expect(throws: (any Error).self) { try Tars.read([0x0A, 0x0A, 0x0A]) }
        #expect(throws: (any Error).self) { try Unpack.zlib([0x78, 0x9C, 1, 2, 3, 4, 5, 6]) }
        #expect(throws: (any Error).self) { try Unpack.gzip([0x1F, 0x8B]) }
    }

    @Test func zlib() throws {
        let packed = [UInt8](Data(base64Encoded: "eJzLSM3JyVcozy/KSQEAGgsEXQ==")!)
        #expect(String(decoding: try Unpack.zlib(packed), as: UTF8.self) == "hello world")
    }

    @Test func balancedObject() {
        #expect(#"x = {"a":"}\"{","b":{"c":1}}; more"#.jsonObject(after: "x =") == #"{"a":"}\"{","b":{"c":1}}"#)
        #expect("x = {".jsonObject(after: "x =") == nil)
    }
}

@Suite struct ChatFormatTests {
    private let smile = URL(string: "https://example.com/smile")!

    @Test func bilibili() throws {
        let body = #"{"cmd":"DANMU_MSG","info":[[0,1,25,16711680,0,0,0,0,0,0,0,0,0,{},{},{"extra":"{\"emots\":{\"[笑]\":{\"url\":\"http://example.com/smile\"}}}"}],"哈[笑][无]",[1,"小明"],[12,"粉丝"]]}"#
        let decoded = try Bilibili.read(Bilibili.packet(5, Array(body.utf8)) + Bilibili.packet(8, []))
        #expect(decoded.events.count == 2)
        guard case .message(let message) = decoded.events[0] else { Issue.record("no message"); return }
        #expect(message.user == "小明" && message.color == 0xFF0000 && message.badges.map(\.label) == ["粉丝 12"])
        #expect(message.parts == [.text("哈"), .emote(name: "[笑]", url: smile), .text("[无]")])
        #expect(throws: (any Error).self) { try Bilibili.read([0, 0, 0, 8, 0, 16, 0, 0, 0, 0, 0, 5, 0, 0, 0, 1]) }
    }

    /// The published example for this signing scheme.
    @Test func bilibiliSignature() {
        let key = BilibiliVisitor.mix("7cd084941338484aae1ad9425b84077c4932caff0ff746eab6f01bf08b70ac45")
        #expect(key == "ea1db124af3c7062474693fa704f4ff8")
        #expect(BilibiliVisitor.sign(["foo": "114", "bar": "514", "zab": "1919810"], key: key ?? "", at: 1702204169)
            == "bar=514&foo=114&wts=1702204169&zab=1919810&w_rid=8f6f2b5b3d485fe1886cec6a0be8c5d4")
    }

    @Test func douyu() async throws {
        // A recording that follows another brings its own decoder settings with its first picture.
        func bytes(_ hex: String) -> [UInt8] { stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! } }
        let opening = Samples.sets(.h264, bytes("01640028ffe1001b67640028acd9c05005ba6a02020280000003008000001e078c18cf01000568e9b9f2c0fdf8f800"))!
        let other = Samples.sets(.h264, bytes("01640028ffe1001c67640028acd9c05005bb016a020202800000030080000019078c18cf01000568e9b972c0fdf8f800"))!
        #expect(opening.sets.count == 2 && other.sets.count == 2 && opening.length == 4)
        func unit(_ body: [UInt8]) -> [UInt8] { [0, 0, 0, UInt8(body.count)] + body }
        let picture = unit([6, 1, 2]) + other.sets.flatMap(unit) + unit([0x65, 9, 9])
        #expect(Samples.renewed(opening.sets, by: picture, .h264, length: 4) == other.sets)
        #expect(Samples.format(.h264, other.sets, length: 4) != nil)
        #expect(Samples.renewed(opening.sets, by: unit([0x65, 9, 9]), .h264, length: 4) == opening.sets)
        #expect(Samples.renewed(opening.sets, by: [0, 0, 9, 9, 7], .h264, length: 4) == opening.sets)
        // What came before the place where a room is joined is decoded and not shown, and the one that is kept for a skip stays as it was.
        let sample = Samples.video(unit([0x65, 9, 9]), Samples.format(.h264, opening.sets, length: 4)!, dts: .zero, pts: .zero, key: false)!, unseen = Samples.unseen(sample)
        func hidden(_ one: CMSampleBuffer) -> Bool { ((CMSampleBufferGetSampleAttachmentsArray(one, createIfNecessary: true) as? [NSDictionary])?.first?[kCMSampleAttachmentKey_DoNotDisplay as NSString] as? Bool) ?? false }
        #expect(hidden(unseen) && !hidden(sample) && unseen.presentationTimeStamp == sample.presentationTimeStamp)
        let run0 = [(time: 1.0, key: true), (1.5, false), (2.0, true), (2.5, false)]
        #expect(Samples.whole(run0, before: 1.9) == 0 && Samples.whole(run0, before: 2) == 2 && Samples.whole(run0, before: 9) == 2 && Samples.whole(run0, before: 0.5) == nil)
        // A room that shows its own videos is joined in the middle, except in the last seconds.
        let file = try JSON(data: Data(#"{"quality":64,"durl":[{"length":100000,"url":"https://a.example/v.mp4","backup_url":["https://b.example/v.mp4"]}]}"#.utf8))
        let parts = try JSON(data: Data(#"{"timelength":100000,"dash":{"video":[{"id":32,"codecs":"hev1.1","width":852,"height":480,"baseUrl":"https://a.example/h","SegmentBase":{"Initialization":"0-9","indexRange":"10-99"}},{"id":32,"codecs":"avc1.64001F","width":852,"height":480,"bandwidth":5,"baseUrl":"https://a.example/p","backupUrl":["https://b.example/p"],"SegmentBase":{"Initialization":"0-9","indexRange":"10-99"}}],"audio":[{"codecs":"mp4a.40.2","bandwidth":2,"baseUrl":"https://a.example/s","SegmentBase":{"Initialization":"0-9","indexRange":"10-99"}}]}}"#.utf8))
        func run(_ file: JSON, _ parts: JSON, at start: Double, prefer: String? = nil, weight: Int?) async throws -> Playback {
            try await Bilibili.recording(.init(file: file, pieces: parts, start: start), prefer: prefer, maxRank: QualityRank.source) { _ in weight }
        }
        // A short one is played as the sharper file, with the pieces to fall back on.
        let short = try await run(file, parts, at: 40, weight: 9000)
        #expect(short.sources.map { $0.reel == nil } == [true, true, false] && short.sources[0].start == 40 && short.current?.name == "720P")
        #expect(try await run(file, parts, at: 98, weight: 9000).sources[0].start == 0)
        // A long one begins at once in pieces, and the file can still be picked. A file that is gone is not offered.
        let long = try await run(file, parts, at: 40, weight: 9_000_000)
        #expect(long.current?.name == "480P" && long.sources.allSatisfy { $0.reel != nil } && long.qualities.map(\.id) == ["64", "32"])
        #expect(try await run(file, parts, at: 40, prefer: "64", weight: 9_000_000).sources[0].reel == nil)
        #expect(try await run(file, parts, at: 40, weight: nil).qualities.map(\.id) == ["32"])
        await #expect(throws: LiveError.offline) { try await run(file, JSON(nil), at: 40, weight: nil) }
        #expect(Bilibili.left(.init(file: file, pieces: JSON(nil), start: 98)) == 2 && Bilibili.left(.init(file: JSON(nil), pieces: parts, start: 40)) == 60 && Bilibili.left(.init(file: JSON(nil), pieces: JSON(nil), start: 40)) == nil)
        #expect(Bilibili.table([0, 0, 0, 32] + Array("ftypisom".utf8) + [0, 1, 0, 0] + Array("moov".utf8)) == 65536 && Bilibili.table([1, 2]) == 0)
        // The index of a recording in pieces.
        let index: [UInt8] = [0, 0, 0, 56] + Array("sidx".utf8) + [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 3, 232, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2]
            + [0, 0, 1, 0, 0, 0, 19, 136, 0x90, 0, 0, 0, 0, 0, 2, 0, 0, 0, 9, 196, 0x90, 0, 0, 0]
        #expect(Reel.pieces(index, after: 99) == [.init(start: 100, size: 256, seconds: 5), .init(start: 356, size: 512, seconds: 2.5)])
        for cut in 0..<index.count { #expect(Reel.pieces(Array(index.prefix(cut)), after: 99) == nil) }
        let reel = try #require(long.sources[0].reel)
        #expect(Reel.playlist(reel.picture, Reel.pieces(index, after: 99)!).contains("#EXT-X-BYTERANGE:512@356\nhttps://a.example/p\n#EXT-X-ENDLIST") && reel.master.contains("AUDIO=\"sound\""))
        // Emotes: general ones, a moving one, and Huya's names without an end.
        let douyu = EmoteBook.bundled["douyu"]!, huya = EmoteBook.bundled["huya"]!
        #expect(douyu.count > 300 && huya.count > 500)
        guard case .message(let said) = try Douyu.read(Douyu.packet("type@=chatmsg/nn@=a/txt@=来[emot:dy138]了[不是表情]/cid@=1/")).events[0] else { Issue.record("no message"); return }
        #expect(said.parts == [.text("来"), .emote(name: "[emot:dy138]", url: douyu["[emot:dy138]"]!), .text("了[不是表情]")])
        #expect(EmoteText.huya("好/{dxhh/{66[大笑]/{", book: huya) == [.text("好"), .emote(name: "/{dx", url: huya["/{dx"]!), .text("hh"), .emote(name: "/{66", url: huya["/{66"]!), .emote(name: "[大笑]", url: huya["[大笑]"]!), .text("/{")])
        let decoded = try Douyu.read(Douyu.packet("type@=chatmsg/nn@=a@Sb@A/txt@=好@S坏/col@=2/bl@=8/bnn@=粉/cid@=9/"))
        guard case .message(let message) = decoded.events.first else { Issue.record("no message"); return }
        #expect(message.user == "a/b@" && message.text == "好/坏" && message.color == 0x1E87F0 && message.badges.map(\.label) == ["粉 8"] && message.id == "9")
    }

    @Test func twitch() {
        let line = "@badge-info=subscriber/19;badges=;color=#1E90FF;display-name=Moo;emotes=25:2-6;id=abc :moo!moo@moo.tmi.twitch.tv PRIVMSG #x :😀 Kappa PepeLaugh ok\r\n"
        let decoded = Twitch.read(line + "PING :tmi.twitch.tv\r\n", book: ["PepeLaugh": smile])
        guard case .message(let message) = decoded.events.first else { Issue.record("no message"); return }
        #expect(message.user == "Moo" && message.badges.isEmpty && message.userColor == 0x1E90FF)
        #expect(message.text == "😀 Kappa PepeLaugh ok")
        #expect(message.parts.count == 5 && message.parts[3] == .emote(name: "PepeLaugh", url: smile))
        #expect(decoded.replies.count == 1)
    }

    @Test func kick() {
        #expect(EmoteText.kick("hi [emote:37:LUL] ") == [.text("hi "), .emote(name: "LUL", url: URL(string: "https://files.kick.com/emotes/37/fullsize")!), .text(" ")])
        #expect(EmoteText.kick("[emote:x:LUL]") == [.text("[emote:x:LUL]")])
    }

    @Test func hlsMaster() throws {
        let text = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=VIDEO,GROUP-ID="chunked",NAME="1080p60 (source)"
        #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1920x1080,VIDEO="chunked",FRAME-RATE=60.000
        https://a.example/source.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720,VIDEO="720p60",FRAME-RATE=60.000
        low/720.m3u8
        """
        let best = try HLSMaster.playback(text, master: "https://a.example/x/master.m3u8", prefer: nil, maxRank: QualityRank.source)
        #expect(best.current?.name == "原画 1080p60" && best.qualities.count == 3 && best.sources.map(\.kind) == [.pieces, .hls, .hls, .hls] && best.sources.map(\.early) == [false, true, false, false])
        let less = try HLSMaster.playback(text, master: "https://a.example/x/master.m3u8", prefer: nil, maxRank: QualityRank.hd)
        #expect(less.current?.name == "720p60" && less.sources[0].url.absoluteString == "https://a.example/x/low/720.m3u8")
    }

    @Test func counts() {
        #expect(Douyin.count("1.2万") == 12000 && Douyin.count("88") == 88 && Douyin.count("") == nil)
    }

    @Test func huyaTurn() { #expect(Huya.turn(0x1_2345_6789) == 0x1_4567_8923) }
}
