import Testing
@testable import RadarKit

@Suite struct PaceTests {
    /// The expected times were worked out from the player's formula by hand.
    @Test func asOnBilibiliLive() {
        #expect(Pace.seconds(width: 402, comment: 150) == 4.5 && Pace.seconds(width: 557, comment: 900) == 4.5)
        #expect(abs(Pace.seconds(width: 874, comment: 200) - 7.1) < 0.02)
        #expect(abs(Pace.seconds(width: 1024, comment: 200) - 8.1) < 0.02)
        #expect(abs(Pace.speed(width: 402, comment: 150) - 122.67) < 0.1)
        // A width right on a step still belongs to the one before it, and beyond the last it goes on in steps of 500.
        #expect(abs(Pace.seconds(width: 888, comment: 200) - 7.1) < 0.02 && abs(Pace.seconds(width: 3100, comment: 200) - 17.1) < 0.02)
        #expect(Pace.speed(width: 402, comment: 400) > Pace.speed(width: 402, comment: 100))
    }
}
