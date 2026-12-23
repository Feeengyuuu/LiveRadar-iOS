import CoreGraphics
import Testing
@testable import RadarKit

@Suite struct MosaicTests {
    private let rooms = [CGSize(width: 402, height: 460), CGSize(width: 874, height: 402), CGSize(width: 1376, height: 1000), CGSize(width: 1032, height: 800), CGSize(width: 520, height: 402)]

    @Test func nothingOverlapsOrSticksOut() {
        for size in rooms {
            for count in 1...Mosaic.most {
                for main in [nil] + (0..<count).map(Optional.some) {
                    let places = Mosaic.places(count, main: main, in: size)
                    #expect(places.count == count)
                    for (index, one) in places.enumerated() {
                        #expect(one.minX > -0.5 && one.minY > -0.5 && one.maxX < size.width + 0.5 && one.maxY < size.height + 0.5, "\(size) \(count) \(String(describing: main)) \(one)")
                        #expect(abs(one.width / one.height - 16 / 9) < 0.01)
                        for other in places[(index + 1)...] { let both = one.intersection(other); #expect(both.isNull || both.width < 0.5 || both.height < 0.5) }
                    }
                }
            }
        }
    }

    @Test func nothingCrossesTheBend() {
        for halves in [[CGRect(x: 0, y: 40, width: 669, height: 420), CGRect(x: 0, y: 550, width: 669, height: 360)], [CGRect(x: 0, y: 0, width: 460, height: 669), CGRect(x: 490, y: 0, width: 460, height: 669)]] {
            for count in 1...Mosaic.most {
                for main in [nil] + (0..<count).map(Optional.some) {
                    let places = Mosaic.places(count, main: main, on: halves)
                    #expect(places.count == count)
                    for (index, one) in places.enumerated() {
                        #expect(halves.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(one) }, "\(count) \(String(describing: main)) \(one)")
                        for other in places[(index + 1)...] { let both = one.intersection(other); #expect(both.isNull || both.width < 0.5 || both.height < 0.5) }
                    }
                    if let main { #expect(halves[0].insetBy(dx: -0.5, dy: -0.5).contains(places[main])) }
                }
            }
        }
    }

    @Test func themainOneIsTheLargest() {
        for size in rooms {
            let places = Mosaic.places(4, main: 2, in: size)
            #expect([0, 1, 3].allSatisfy { places[$0].width < places[2].width * 0.75 }, "\(size)")
        }
    }

    @Test func evenOnesUseTheRoom() {
        // One above the other on a phone held upright, side by side when it lies.
        let upright = Mosaic.places(2, main: nil, in: rooms[0]), lying = Mosaic.places(2, main: nil, in: rooms[1])
        #expect(upright[0].width == 402 && upright[1].minY > upright[0].maxY - 0.5)
        #expect(lying[0].minY == lying[1].minY && lying[1].minX > lying[0].maxX - 0.5)
        #expect(Mosaic.places(0, main: nil, in: rooms[0]).isEmpty)
    }
}
