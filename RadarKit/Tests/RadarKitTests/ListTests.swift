import Foundation
import Testing
@testable import RadarKit

@Suite struct SliceTests {
    @Test func keepsOnlyThePicture() {
        let sei: [UInt8] = [0, 0, 0, 2, 6, 9], slice: [UInt8] = [0, 0, 0, 3, 0x65, 1, 2]
        #expect(Samples.slices(sei + slice, .h264, length: 4) == slice)
        #expect(Samples.slices([0, 2, 6, 9, 0, 1, 1], .h264, length: 2) == [0, 1, 1])
        // H.265 keeps its type in other bits: 39 is extra information, 19 a key picture.
        #expect(Samples.slices([0, 0, 0, 2, 39 << 1, 1, 0, 0, 0, 2, 19 << 1, 1], .hevc, length: 4) == [0, 0, 0, 2, 19 << 1, 1])
        // Broken lengths are passed on untouched.
        #expect(Samples.slices([0, 0, 0, 9, 6, 1], .h264, length: 4) == [0, 0, 0, 9, 6, 1])
    }
}

@Suite struct ListTests {
    @Test func readsAndKeepsUnknownPlatforms() throws {
        let text = #"{"schemaVersion":1,"name":"n","future":1,"sections":[{"id":"a","name":"⭐ 星标"}],"entries":[{"platform":"kick","roomId":"q","name":"Q","sections":["a"]},{"platform":"soop","roomId":7,"name":"S"},{"platform":"kick","roomId":"Q","name":"again"},{"platform":"douyu","name":"no room"}]}"#
        let list = try StreamerList.read(Data(text.utf8))
        #expect(list.count == 2)
        #expect(list[0].favourite && list[0].key == RoomKey(.kick, "q"))
        #expect(list[1].roomId == "7" && list[1].key == nil && !list[1].favourite)
        #expect(try StreamerList.read(StreamerList.write(list)) == list)
        #expect(throws: LiveError.self) { try StreamerList.read(Data("[]".utf8)) }
        #expect(throws: LiveError.self) { try StreamerList.read(Data(#"{"schemaVersion":2,"entries":[]}"#.utf8)) }
    }

    @Test(arguments: [
        ("https://live.bilibili.com/545318?spm=1", "bilibili", "545318"), ("看直播 https://live.bilibili.com/h5/6655 快来", "bilibili", "6655"),
        ("https://www.douyu.com/topic/abc?rid=6979222", "douyu", "6979222"), ("www.douyu.com/9999", "douyu", "9999"),
        ("https://m.huya.com/kaerlol", "huya", "kaerlol"), ("https://live.douyin.com/200525029536", "douyin", "200525029536"),
        ("https://www.twitch.tv/xQc", "twitch", "xqc"), ("https://kick.com/Quin3614", "kick", "quin3614"),
        ("https://www.youtube.com/@KaiCenat/live", "youtube", "@KaiCenat"), ("https://youtube.com/channel/UCoEmptob-eEGKk18c2VplJg", "youtube", "UCoEmptob-eEGKk18c2VplJg"),
    ]) func links(_ text: String, _ platform: String, _ id: String) {
        #expect(RoomLink.parse(text) == Platform(rawValue: platform).map { RoomKey($0, id) })
    }

    @Test(arguments: ["hello", "https://example.com/1", "https://www.twitch.tv/directory", "https://live.bilibili.com/"]) func notRooms(_ text: String) {
        #expect(RoomLink.parse(text) == nil)
    }
}
