import Testing
@testable import RadarKit

@Suite struct ChaseTests {
    /// A line that delivers pieces of a certain length, played as the chase says.
    private struct Line {
        var chase: Chase, piece: Double, held: Double
        var time = 0.0, behind = 0.0, rates = [Double](), skips = [Double](), dry = 0, out = false, owed = 0.0
        init(_ chase: Chase, piece: Double, held: Double) { self.chase = chase; self.piece = piece; self.held = held }

        /// `open` says whether the line delivers at that time. What it owes comes in one go afterwards.
        mutating func run(_ seconds: Double, open: (Double) -> Bool = { _ in true }) {
            let end = time + seconds, step = 0.2
            while time < end {
                time += step
                owed += step
                if open(time), owed >= piece - 0.001 { held += owed; owed = 0 }
                if out {
                    if held < chase.keep { continue }
                    out = false
                }
                switch chase.step(time, held: held) {
                case .play(let rate): rates.append(rate); held -= rate * step
                case .skip(let far): skips.append(far); held -= far + step
                }
                if held <= 0 { held = 0; dry += 1; out = true; chase.dry(time) }
            }
        }
        /// The lowest and highest that is in hand over some seconds.
        mutating func range(_ seconds: Double) -> ClosedRange<Double> {
            var low = held, high = held
            for _ in 0..<Int(seconds / 0.2) { run(0.2); low = min(low, held); high = max(high, held) }
            return low...high
        }
    }
    private let usual = Chase(floor: 0.5, top: 1.05, captions: 2)

    @Test func usesUpWhatIsSpareAndStops() {
        for piece in [0.2, 2, 4] {
            var line = Line(usual, piece: piece, held: piece + 1.6)
            line.run(200)
            let range = line.range(20)
            #expect(line.dry == 0 && line.skips.isEmpty, "pieces of \(piece)")
            #expect(range.lowerBound > 0.2 && range.lowerBound < 1.1, "pieces of \(piece) leave \(range)")
            #expect(line.rates.max()! <= 1.0501 && line.rates.suffix(50).allSatisfy { abs($0 - 1) < 0.021 })
        }
    }
    @Test func speedChangesInSmallSteps() {
        var line = Line(usual, piece: 0.2, held: 5)
        line.chase = Chase(floor: 0.5, top: 1.08, captions: 2)
        line.run(0.4)
        line.run(120)
        #expect(zip(line.rates, line.rates.dropFirst()).allSatisfy { abs($0 - $1) < 0.0201 })
    }
    @Test func skipsEarlyOrWhenFarBehindOnly() {
        var fresh = Line(usual, piece: 2, held: 9)
        fresh.run(12)
        #expect(fresh.skips.count == 1 && fresh.dry == 0)
        // Once settled, a few seconds are caught up unheard.
        var settled = Line(usual, piece: 2, held: 2.6)
        settled.run(30)
        settled.held += 5
        settled.run(100)
        #expect(settled.skips.isEmpty && settled.held < 6)
        settled.held += 14
        settled.run(1)
        #expect(settled.skips.count == 1 && settled.dry == 0)
    }
    @Test func aWaveringLineGetsRoomAndEarnsItBack() {
        // Silent for 1.6 seconds out of every ten.
        var line = Line(usual, piece: 0.2, held: 1.2)
        line.run(300) { $0.truncatingRemainder(dividingBy: 10) > 1.6 }
        let early = line.dry
        line.run(300) { $0.truncatingRemainder(dividingBy: 10) > 1.6 }
        #expect(early <= 3 && line.dry == early, "dry \(early), then \(line.dry)")
        line.run(900)
        #expect(line.held < 1.6, "still holds \(line.held)")
    }
    @Test func oneHoldUpAddsNoDelayButSeveralDo() {
        var line = Line(usual, piece: 0.2, held: 1)
        line.run(30)
        let before = line.chase.keep
        line.run(4) { _ in false }
        #expect(line.dry == 1 && line.chase.keep == before)
        // What was missed came in one go and is left out, not played late.
        line.run(12)
        #expect(line.held < 2.2, "still holds \(line.held)")
        line.run(4) { _ in false }
        #expect(line.dry == 2 && line.chase.keep > before + 0.5)
        line.run(300)
        #expect(line.chase.keep == before)
    }
    @Test func captionsGetTimeWithinLimits() {
        var line = Line(usual, piece: 0.2, held: 1)
        line.run(30)
        let before = line.held
        line.chase.captions(late: 1)
        line.run(60)
        #expect(abs(line.held - before - 1) < 0.5 && line.dry == 0 && line.rates.min()! >= 0.96)
        line.chase.captions(late: 9)
        #expect(line.chase.keep <= 2.5001)
        line.chase.captions(late: nil)
        line.run(90)
        #expect(line.held < 1.2)
    }
    @Test func goesToLiveWhenAsked() {
        var line = Line(usual, piece: 0.2, held: 1)
        #expect(line.chase.now(0) == nil)
        line.run(20)
        line.held += 4
        line.run(16)
        let far = line.chase.now(line.time)
        #expect(far.map { $0 > 2 && $0 < 4.5 } == true)
        #expect(line.chase.now(line.time) == nil)
    }

    @Test func trailOfTheWords() {
        var trail = Trail(), answers = [Double]()
        for index in 0..<16 { if let late = trail.heard(Double(index), at: Double(index) + 1) { answers.append(late) } }
        #expect(answers.count == 2 && abs(answers[0] - 0.7) < 0.001)
        #expect(trail.heard(15, at: 40) == nil)
    }

    @Test func commentsWaitForThePicture() {
        #expect(CommentQueue.hold(behind: nil) == 0 && CommentQueue.hold(behind: 1.5) == 0 && CommentQueue.hold(behind: 6) == 4 && CommentQueue.hold(behind: 90) == 30)
        var queue = CommentQueue()
        queue.add(ChatMessage(id: "a", user: "u", parts: [.text("a")]), at: 0)
        queue.add(ChatMessage(id: "b", user: "u", parts: [.text("b")]), at: 1)
        #expect(queue.due(3.9, hold: 4).isEmpty)
        #expect(queue.due(4, hold: 4).map(\.id) == ["a"])
        queue.remove { $0.id == "b" }
        #expect(queue.isEmpty)
        // The picture skipped ahead: what belongs to the part left out is dropped, paid words are not.
        queue.add(ChatMessage(id: "c", user: "u", parts: [.text("c")]), at: 10)
        queue.add(ChatMessage(id: "d", kind: .highlight, user: "u", parts: [.text("d")]), at: 10)
        queue.add(ChatMessage(id: "e", user: "u", parts: [.text("e")]), at: 14)
        #expect(queue.due(16, hold: 1).map(\.id) == ["d", "e"])
    }
}
