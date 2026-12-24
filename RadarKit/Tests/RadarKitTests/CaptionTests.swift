import Foundation
import Testing
@testable import RadarKit

struct CaptionTests {
    @Test func linesEndAtStopsAndKeepTheirNumbers() {
        var lines = CaptionLines()
        lines.take(Heard([Spoken("Hello", 0, 0.4), Spoken(" there.", 0.4, 0.9), Spoken(" How", 1, 1.2)], final: false))
        #expect(lines.lines.map(\.text) == ["Hello there.", "How"])
        #expect(lines.lines.allSatisfy { !$0.settled })
        lines.take(Heard([Spoken("Hello", 0, 0.4), Spoken(" there.", 0.4, 0.9)], final: true))
        lines.take(Heard([Spoken(" How", 1, 1.2), Spoken(" are you?", 1.2, 1.8)], final: false))
        #expect(lines.lines.map(\.id) == [0, 1])
        #expect(lines.lines.map(\.settled) == [true, false])
        #expect(lines.line(at: 1.1)?.text(until: 1.1) == "How")
        #expect(lines.line(at: 0.5)?.id == 0)
        #expect(lines.line(at: 9) == nil)
    }
    @Test func doubtfulWordsKeepTheirMoment() {
        #expect(CaptionLines.split(Spoken(" don't stop. 你好 ，ok", 0, 1)).map(\.text) == [" don't", " stop.", " ", "你", "好，", "ok"])
        let first = CaptionLines.spread([Spoken("压力", 10, 11)], after: [])
        #expect(first.map(\.start) == [10, 10.5])
        let next = CaptionLines.spread([Spoken("压力还想", 10, 13)], after: first)
        #expect(next.map(\.start) == [10, 10.5, 11, 12])
        // A changed guess gets new times from where it differs.
        #expect(CaptionLines.spread([Spoken("压抑还", 10, 12)], after: next).map(\.start) == [10, 10.5, 11.25])
    }
    @Test func longSpeechAndSilenceAreCut() {
        let long = (0..<60).map { Spoken("字", Double($0) * 0.2, Double($0) * 0.2 + 0.2) }
        #expect(CaptionLines.cut(long).map(\.count) == [43, 17])
        #expect(CaptionLines.cut([Spoken("一", 0, 0.2), Spoken("二", 3, 3.2)]).count == 2)
        #expect(CaptionLines.cut((0..<30).map { Spoken($0 == 24 ? "字，" : "字", Double($0) * 0.2, Double($0) * 0.2 + 0.2) }).map(\.count) == [25, 5])
    }
    @Test func languages() {
        #expect(SpokenLanguage("EN") == .english)
        #expect(SpokenLanguage("zh-hk") == .cantonese)
        #expect(SpokenLanguage("Chinese") == .mandarin)
        #expect(SpokenLanguage("Spanish") == nil)
    }
    @Test func playlistPieces() {
        let text = "#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:7\n#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00.000Z\n#EXTINF:2.000,live\none.ts\n#EXTINF:2.000,live\ntwo.ts\n#EXT-X-TWITCH-PREFETCH:https://b.example/three.ts\n"
        let found = PlaylistSound.pieces(text, at: URL(string: "https://a.example/x/list.m3u8")!)
        #expect(found.map(\.number) == [7, 8, 9])
        #expect(found.map { $0.date - found[0].date } == [0, 2, 4])
        #expect(found.last?.url.absoluteString == "https://b.example/three.ts")
    }
    @Test func playlistPiecesInFragments() {
        let text = "#EXTM3U\n#EXT-X-MAP:URI=\"head.mp4\"\n#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00.000Z\n#EXTINF:2.000,live\none.mp4\n#EXT-X-MAP:URI=\"https://b.example/other.mp4\"\n#EXTINF:2.000,live\ntwo.mp4\n"
        let found = PlaylistSound.pieces(text, at: URL(string: "https://a.example/x/list.m3u8")!)
        #expect(found.map { $0.map?.absoluteString } == ["https://a.example/x/head.mp4", "https://b.example/other.mp4"])
    }

    private static func box(_ kind: String, _ body: [UInt8]) -> [UInt8] { int(body.count + 8) + Array(kind.utf8) + body }
    private static func int(_ value: Int, _ count: Int = 4) -> [UInt8] { (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    private static func track(_ id: Int, _ handler: String, _ entry: [UInt8]) -> [UInt8] {
        let table = box("stbl", box("stsd", int(0) + int(1) + entry))
        return box("trak", box("tkhd", int(0) + int(0) + int(0) + int(id) + int(0)) + box("mdia", box("mdhd", int(0) + int(0) + int(0) + int(48000) + int(0)) + box("hdlr", int(0) + int(0) + Array(handler.utf8)) + box("minf", table)))
    }
    /// As Twitch sends it: the picture is the first track here and the sound the second.
    private static let head: [UInt8] = {
        let esds = box("esds", int(0) + [3, 0x80, 0x80, 0x80, 0x22, 0, 1, 0, 4, 0x80, 0x80, 0x80, 0x14, 0x40, 0x15] + [UInt8](repeating: 0, count: 11) + [5, 0x80, 0x80, 0x80, 2, 0x11, 0x90, 6, 0x80, 0x80, 0x80, 1, 2])
        return box("ftyp", int(0)) + box("moov", track(1, "vide", box("avc1", int(0))) + track(2, "soun", box("mp4a", [UInt8](repeating: 0, count: 28) + esds)) + box("mvex", box("trex", int(0) + int(2) + int(1) + int(1024) + int(0) + int(0))))
    }()
    private static func fragment(_ time: Int, _ sound: [[UInt8]]) -> [UInt8] {
        func moof(_ offset: Int) -> [UInt8] {
            let picture = box("traf", box("tfhd", int(0x20000) + int(1)) + box("trun", int(0x201) + int(1) + int(offset) + int(3)))
            let run = box("trun", int(0x201) + int(sound.count) + int(offset + 3) + sound.flatMap { int($0.count) })
            return box("moof", picture + box("traf", box("tfhd", int(0x20000) + int(2)) + box("tfdt", int(0x0100_0000) + int(time, 8)) + run))
        }
        return moof(moof(0).count + 8) + box("mdat", [9, 9, 9] + sound.flatMap { $0 })
    }

    @Test func soundInFragments() throws {
        let sound = try #require(FragmentSound(Self.head))
        let found = sound.packets(Self.box("emsg", [1, 2]) + Self.fragment(96000, [[1, 2], [3]]) + Self.fragment(98048, [[4, 5, 6]]))
        #expect(found.map(\.data) == [[1, 2], [3], [4, 5, 6]])
        #expect(found.allSatisfy { $0.setup == [0x11, 0x90] })
        #expect(found.map { ($0.time * 48000).rounded() } == [0, 1024, 2048])
    }
    @Test func brokenFragments() throws {
        #expect(FragmentSound([]) == nil)
        let sound = try #require(FragmentSound(Self.head)), whole = Self.fragment(96000, [[1, 2], [3]])
        for length in 0..<whole.count { _ = sound.packets(Array(whole.prefix(length))) }
        for length in 0..<Self.head.count { _ = FragmentSound(Array(Self.head.prefix(length))) }
        var value: UInt32 = 1
        for _ in 0..<4000 {
            var bytes = whole, head = Self.head
            for _ in 0..<3 { value = value &* 1_664_525 &+ 1_013_904_223; bytes[Int(value >> 8) % bytes.count] = UInt8(value >> 24); head[Int(value >> 8) % head.count] = UInt8(value >> 24) }
            _ = sound.packets(bytes)
            _ = FragmentSound(head)?.packets(bytes)
        }
    }

    @Test func brokenTransportStream() {
        #expect(TransportSound.packets([]).isEmpty)
        #expect(TransportSound.packets([UInt8](repeating: 0x47, count: 188 * 5)).isEmpty)
        for seed in 0..<200 {
            var bytes = [UInt8](), value = UInt32(seed &* 7919 &+ 1)
            for index in 0..<(188 * 6) { value = value &* 1_664_525 &+ 1_013_904_223; bytes.append(index % 188 == 0 ? 0x47 : index % 188 == 1 ? UInt8(value >> 24) & 0x40 : index % 188 == 2 ? UInt8(seed % 3) : UInt8(value >> 24)) }
            _ = TransportSound.packets(bytes)
        }
    }
}
