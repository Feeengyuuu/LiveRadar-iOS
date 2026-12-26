import Foundation
import Testing
@testable import RadarKit

@Suite struct TransportTests {
    /// Packs content into transport packets, the last one filled up.
    private func packets(_ id: Int, _ content: [UInt8]) -> [UInt8] {
        var out = [UInt8](), at = 0
        while at < content.count {
            let size = min(184, content.count - at), gap = 184 - size
            out += [0x47, UInt8((at == 0 ? 0x40 : 0) | id >> 8), UInt8(id & 255), gap > 0 ? 0x30 : 0x10]
            if gap > 0 { out += [UInt8(gap - 1)] + (gap > 1 ? [0] + [UInt8](repeating: 0xFF, count: gap - 2) : []) }
            out += content[at..<(at + size)]
            at += size
        }
        return out
    }
    private func stamp(_ mark: UInt8, _ ticks: Int) -> [UInt8] {
        [mark << 4 | UInt8(ticks >> 30 & 7) << 1 | 1, UInt8(ticks >> 22 & 255), UInt8(ticks >> 15 & 127) << 1 | 1, UInt8(ticks >> 7 & 255), UInt8(ticks & 127) << 1 | 1]
    }
    private func pes(_ stream: UInt8, pts: Int, dts: Int? = nil, _ body: [UInt8]) -> [UInt8] {
        let times = dts.map { stamp(3, pts) + stamp(1, $0) } ?? stamp(2, pts)
        return [0, 0, 1, stream, 0, 0, 0x80, dts == nil ? 0x80 : 0xC0, UInt8(times.count)] + times + body
    }
    private func adts(_ body: [UInt8]) -> [UInt8] {
        let size = body.count + 7
        return [0xFF, 0xF1, 0x4C, 0x80 | UInt8(size >> 11), UInt8(size >> 3 & 255), UInt8(size & 7) << 5 | 0x1F, 0xFC] + body
    }
    private func tables(_ video: UInt8) -> [UInt8] {
        packets(0, [0, 0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xF0, 0x00] + [0, 0, 0, 0])
            + packets(0x1000, [0, 2, 0xB0, 28, 0, 1, 0xC1, 0, 0, 0xE1, 0, 0xF0, 0, video, 0xE1, 0, 0xF0, 0, 0x0F, 0xE1, 1, 0xF0, 0, 0x15, 0xE1, 2, 0xF0, 0, 0, 0, 0, 0])
    }
    private let sps: [UInt8] = [0x67, 0x64, 0, 0x28, 9, 9], pps: [UInt8] = [0x68, 7, 7], start: [UInt8] = [0, 0, 0, 1]

    /// Some encoders put the last bytes of a picture behind the stamps of the next.
    @Test func aPictureMayEndInTheNextPacket() throws {
        let slices = (0..<6).map { index -> [UInt8] in
            var out = start + [9, 0xF0]
            if index == 0 { out += start + sps + start + pps }
            out += start + [index == 0 ? 0x65 : 0x41] + [UInt8](repeating: UInt8(index + 10), count: 300)
            return out + [0, 0, 1, 0x41] + [UInt8](repeating: UInt8(index + 20), count: 400)
        }
        for late in [1, 2, 3, 5, 109, 390, 500] {
            var bytes = tables(0x1B), left = [UInt8]()
            for (index, slice) in slices.enumerated() {
                let last = index == slices.count - 1
                bytes += packets(0x100, pes(0xE0, pts: 90_000 + index * 1500, left + (last ? slice : slice.dropLast(late))))
                left = Array(slice.suffix(late))
            }
            var demuxer = TransportDemuxer(), found = [(Int, [UInt8])]()
            for packet in try demuxer.feed(Data(bytes)) + demuxer.finish() { if case .video(_, _, let pts, _, let data) = packet { found.append((pts, data)) } }
            #expect(found.map(\.0) == [1000, 1017, 1033, 1050, 1067, 1083], "late by \(late)")
            for (index, picture) in found.enumerated() { #expect(picture.1.count == 710 && picture.1[5] == UInt8(index + 10) && picture.1.last == UInt8(index + 20), "late by \(late)") }
        }
    }

    private func piece(_ first: Int) -> [UInt8] {
        let key = [0x65] + [UInt8](repeating: 5, count: 700), next = [0x41] + [UInt8](repeating: 6, count: 40)
        let sound = adts([1, 2, 3]) + adts([4, 5, 6, 7])
        return tables(0x1B)
            + packets(0x100, pes(0xE0, pts: first + 3000, dts: first, start + [9, 0xF0] + start + sps + start + pps + [0, 0, 1] + key))
            // One frame of sound is split between two of these.
            + packets(0x101, pes(0xC0, pts: first, Array(sound.dropLast(2))))
            + packets(0x100, pes(0xE0, pts: first + 1500, start + next))
            + packets(0x102, pes(0xBD, pts: first, [UInt8](repeating: 1, count: 300) + Array(#"{"cmd":"ld_lat_data","broadc_r":0,"ingest_r":1798206226035,"ingest_s":0}"#.utf8)))
            + packets(0x101, pes(0xC0, pts: first + 3840, sound.suffix(2) + adts([8])))
    }

    @Test func picturesAndSound() throws {
        let bytes = piece(90_000)
        for size in [1, 100, 188, 5000] {
            var demuxer = TransportDemuxer(), out = [FLVPacket]()
            for at in stride(from: 0, to: bytes.count, by: size) { out += try demuxer.feed(Data(bytes[at..<min(bytes.count, at + size)])) }
            #expect(demuxer.received == 1_798_206_226.035)
            out += demuxer.finish()
            #expect(demuxer.received == nil)
            var pictures = [(Int, Int, Bool, Int)](), sounds = [(Int, [UInt8])](), setups = 0
            for packet in out {
                switch packet {
                case .videoSetup(_, let setup): setups += 1; #expect(Samples.sets(.h264, setup)?.sets == [sps, pps])
                case .audioSetup(let setup): setups += 1; #expect(setup == [0x11, 0x90])
                case .video(_, let dts, let pts, let key, let data): pictures.append((dts, pts, key, data.count)); #expect(data[4] == (key ? 0x65 : 0x41))
                case .audio(let dts, let data): sounds.append((dts, data))
                }
            }
            #expect(setups == 2 && pictures.map(\.0) == [1000, 1017] && pictures.map(\.1) == [1033, 1017] && pictures.map(\.2) == [true, false] && pictures.map(\.3) == [705, 45], "by \(size)")
            #expect(sounds.map(\.0) == [1000, 1021, 1043] && sounds.map(\.1) == [[1, 2, 3], [4, 5, 6, 7], [8]], "by \(size)")
        }
    }
    @Test func theCounterMayStartOver() throws {
        var demuxer = TransportDemuxer(), times = [Int]()
        for first in [1 << 33 - 9000, 81_000] {
            for packet in try demuxer.feed(Data(piece(first))) + demuxer.finish() { if case .video(_, let dts, _, true, _) = packet { times.append(dts) } }
        }
        #expect(times.count == 2 && times[1] - times[0] == 1000)
    }
    @Test func otherPicturesAreRefused() {
        var demuxer = TransportDemuxer()
        #expect(throws: LiveError.self) { try demuxer.feed(Data(tables(0x24))) }
    }
    @Test func brokenBytesDoNoHarm() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var demuxer = TransportDemuxer(), bytes = piece(90_000)
            for _ in 0..<40 { bytes[Int.random(in: 0..<bytes.count, using: &random)] = .random(in: 0...255, using: &random) }
            bytes.removeFirst(Int.random(in: 0..<400, using: &random))
            _ = try? demuxer.feed(Data(bytes))
            _ = demuxer.finish()
        }
    }

    @Test func adsAreToldApart() {
        let text = """
        #EXTM3U
        #EXT-X-MEDIA-SEQUENCE:7
        #EXT-X-DATERANGE:ID="stitched-ad-1",CLASS="twitch-stitched-ad",START-DATE="2026-12-25T14:12:29.000Z",DURATION=30.235,X-TV-TWITCH-AD-ROLL-TYPE="PREROLL",X-DURATION=9
        #EXT-X-PROGRAM-DATE-TIME:2026-12-25T14:12:27.000Z
        #EXTINF:2.000,live
        https://a.example/7.ts
        #EXT-X-DISCONTINUITY
        #EXT-X-PROGRAM-DATE-TIME:2026-12-25T14:12:29.000Z
        #EXTINF:2.000,Amazon|2474283100495.0
        https://a.example/8.ts
        """
        let pieces = PlaylistSound.pieces(text, at: URL(string: "https://a.example/x.m3u8")!)
        #expect(pieces.map(\.ad) == [false, true])
        // Other titles mean nothing where no advertisement is announced.
        #expect(PlaylistSound.pieces(text.replacingOccurrences(of: "twitch-stitched-ad", with: "timestamp"), at: URL(string: "https://a.example/x.m3u8")!).allSatisfy { !$0.ad })
    }
    @Test func answersSayWhenTheyWereGiven() {
        #expect(PieceFeed.seconds("Fri, 25 Dec 2026 13:42:55 GMT") == 1_798_206_175 && PieceFeed.seconds("soon") == nil)
    }
    @Test func piecesInOrder() {
        func list(_ numbers: ClosedRange<Int>) -> [PlaylistSound.Piece] { numbers.map { .init(number: $0, url: URL(string: "https://a.example/\($0).ts")!, date: Double($0) * 2, map: nil) } }
        #expect(PieceFeed.pick([], early: 0, after: nil) == nil)
        // The newest whole one, not the two that are still being made.
        #expect(PieceFeed.pick(list(10...20), early: 2, after: nil)?.number == 18)
        #expect(PieceFeed.pick(list(10...20), early: 2, after: 18)?.number == 19)
        #expect(PieceFeed.pick(list(10...20), early: 2, after: 20) == nil)
        #expect(PieceFeed.pick(list(10...20), early: 2, after: 11)?.number == 18)
        // One or two behind is made up for, more is left out.
        #expect(PieceFeed.pick(list(10...20), early: 2, after: 15)?.number == 16)
        #expect(PieceFeed.pick(list(10...20), early: 2, after: 14)?.number == 18)
        #expect(PieceFeed.pick(list(1...5), early: 2, after: 900)?.number == 3)
        #expect(PieceFeed.pick(list(4...4), early: 2, after: nil)?.number == 4)
    }
}
