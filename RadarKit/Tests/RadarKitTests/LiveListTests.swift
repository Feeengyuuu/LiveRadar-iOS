import Foundation
import Testing
@testable import RadarKit

@Suite struct LiveListTests {
    private let place = URL(string: "https://a.example/live/list.m3u8?x=1")!

    @Test func earlyPiecesBecomeOrdinaryOnes() {
        let list = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:7\n#EXTINF:2.000,live\none.ts\n#EXTINF:1.950,live\nhttps://b.example/two.ts\n#EXT-X-TWITCH-PREFETCH:https://b.example/three.ts\n#EXT-X-PREFETCH:four.ts\n"
        var told = LiveList.Told()
        let done = LiveList.rewrite(list, at: place, &told)
        #expect(told.longest == 2)
        #expect(done == "#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:7\n#EXTINF:2.000,live\nhttps://a.example/live/one.ts\n#EXTINF:1.950,live\nhttps://b.example/two.ts\n#EXTINF:1.950,live\nhttps://b.example/three.ts\n#EXTINF:1.950,live\nhttps://a.example/live/four.ts\n")
        // Once told, a length stays, even when the finished piece turns out longer. An uneven list makes no new guesses.
        let later = LiveList.rewrite("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:8\n#EXTINF:1.950,live\ntwo.ts\n#EXTINF:2.533,live\nthree.ts\n#EXT-X-PREFETCH:four.ts\n#EXT-X-PREFETCH:five.ts\n", at: place, &told)
        #expect(later == "#EXTM3U\n#EXT-X-TARGETDURATION:3\n#EXT-X-MEDIA-SEQUENCE:8\n#EXTINF:1.950,live\nhttps://a.example/live/two.ts\n#EXTINF:1.950,live\nhttps://a.example/live/three.ts\n#EXTINF:1.950,live\nhttps://a.example/live/four.ts\n")
    }
    @Test func variantsAreReadThroughTheSameDoor() {
        var told = LiveList.Told()
        let done = LiveList.rewrite("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhttps://b.example/v.m3u8?t=a%2Bb\n", at: place, &told)
        #expect(done.hasSuffix("liveradar-list://b.example/v.m3u8?t=a%2Bb\n"))
    }
}
