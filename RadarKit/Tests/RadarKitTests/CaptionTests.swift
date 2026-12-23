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
