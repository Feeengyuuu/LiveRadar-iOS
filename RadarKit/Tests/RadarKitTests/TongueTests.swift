import Testing
@testable import RadarKit

@Suite struct TongueTests {
    @Test func languages() {
        #expect(Tongue.of("How is everyone doing tonight", expected: "en") == "en")
        #expect(Tongue.of("主播加油", expected: "en") == "zh-Hans")
        #expect(Tongue.of("今日も配信ありがとう", expected: "en") == "ja")
        #expect(Tongue.of("오늘도 화이팅", expected: "en") == "ko")
        #expect(Tongue.of("Привет всем, как у вас дела", expected: "en") == "ru")
        #expect(Tongue.of("hola a todos, buenas noches desde México", expected: "en") == "es")
    }

    @Test func cheersAreLeftAlone() {
        for cheer in ["KEKW", "peepoPhoto", "lol", "W", "666", "?", "", "LUL LUL LUL"] { #expect(Tongue.of(cheer, expected: "en") == nil, "\(cheer)") }
    }

    @Test func onlyWords() {
        let message = ChatMessage(user: "a", parts: [.text("@someone look at this "), .emote(name: "Kappa", url: .init(string: "https://a.example/k.png")!), .text(" https://a.example/x wow")])
        #expect(Tongue.words(message) == "look at this wow")
    }

    @Test func translatedParts() {
        let picture = ChatPart.emote(name: "Kappa", url: .init(string: "https://a.example/k.png")!)
        var message = ChatMessage(user: "a", parts: [.text("hello there"), picture])
        #expect(message.parts(original: false) == message.parts)
        message.translation = "你好"
        #expect(message.parts(original: false) == [.text("你好"), picture])
        #expect(message.parts(original: true) == message.parts + [.text("\n你好")])
        #expect(message.text == "hello thereKappa")
    }
}
