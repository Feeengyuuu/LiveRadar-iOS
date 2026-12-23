import Foundation
import Testing
@testable import RadarKit

@Suite struct DouyinTests {
    private func field(_ number: Int, _ value: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        for part in [UInt64(number << 3 | 2), UInt64(value.count)] {
            var rest = part
            while rest > 127 { out.append(UInt8(rest & 127) | 128); rest >>= 7 }
            out.append(UInt8(rest))
        }
        return out + value
    }
    private func text(_ number: Int, _ value: String) -> [UInt8] { field(number, Array(value.utf8)) }

    @Test func readsChatAndSkipsTheRest() throws {
        let chat = field(2, text(3, "观众")) + text(3, "主播好 666")
        let first = text(1, "WebcastChatMessage") + field(2, chat) + [0x18, 0x96, 0x01]
        let other = text(1, "WebcastLikeMessage") + field(2, [])
        let found = try DouyinChat.read(text(7, "msg") + field(8, field(1, first) + field(1, other)))
        #expect(found.count == 1 && found[0].user == "观众" && found[0].text == "主播好 666" && found[0].id == "douyin-150")
        #expect(try DouyinChat.read(text(7, "hb")).isEmpty)
    }
    @Test func emotesAndStickers() throws {
        let book = EmoteBook.readDouyin(try JSON(text: #"{"emoji_list":[{"display_name":"[比心]","emoji_url":{"url_list":["https://a.example/1.webp"]}}]}"#))
        func packet(_ kind: String, _ body: [UInt8]) -> [UInt8] { text(7, "msg") + field(8, field(1, text(1, kind) + field(2, body))) }
        let words = try DouyinChat.read(packet("WebcastChatMessage", field(2, text(3, "观众")) + text(3, "好看[比心][没有]")), book)[0]
        #expect(words.parts == [.text("好看"), .emote(name: "[比心]", url: URL(string: "https://a.example/1.webp")!), .text("[没有]")])
        let sticker = try DouyinChat.read(packet("WebcastEmojiChatMessage", field(2, text(3, "观众")) + field(4, field(4, field(8, field(1, text(1, "https://a.example/s.gif"))))) + text(5, "[贴纸]")), book)[0]
        #expect(sticker.parts == [.emote(name: "[贴纸]", url: URL(string: "https://a.example/s.gif")!)])
    }
    @Test func brokenPacketsAreRefused() {
        #expect(throws: (any Error).self) { try DouyinChat.read([0x3A, 0x7F, 0x01]) }
        #expect(throws: (any Error).self) { try DouyinChat.read([0xFF]) }
    }
}
