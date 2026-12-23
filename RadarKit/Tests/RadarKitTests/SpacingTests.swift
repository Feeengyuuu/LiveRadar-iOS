import Testing
@testable import RadarKit

@Suite struct SpacingTests {
    @Test func chineseAndLatinAreKeptApart() {
        #expect("PUBG全新版本，GG! 猛龙VS奇才".spaced == "PUBG\u{2009}全新版本，GG! 猛龙\u{2009}VS\u{2009}奇才")
        #expect("第3局".spaced == "第\u{2009}3\u{2009}局")
        // A space that is already there is enough, and one language alone is left as it is.
        #expect("看 xQc 直播".spaced == "看 xQc 直播" && "look at the wrench".spaced == "look at the wrench" && "加油～".spaced == "加油～")
        #expect("".spaced.isEmpty)
    }
    @Test func roomAfterEachCharacter() {
        let room = Spacing.after("龙VS奇")
        #expect(room.count == 4 && room[0] == Spacing.wide + Spacing.gap && room[1] == Spacing.narrow && room[2] == Spacing.narrow + Spacing.gap && room[3] == Spacing.wide)
        #expect(Spacing.after("👍🏻好").count == 2)
    }
}
