import Foundation

/// How fast comments fly on Bilibili Live's own web player, as its comment engine works it out.
public enum Pace {
    /// From this width of the picture on: the longest and the shortest time a comment is in sight, in seconds.
    private static let steps: [(from: Double, slow: Double, quick: Double)] = [
        (558, 13, 7), (888, 14, 8), (1082, 14, 9), (1246, 15, 10), (1452, 16, 11), (1744, 18, 13), (2314, 20, 14), (2560, 22, 16),
    ]

    /// From its first letter coming in to its last one leaving. A small picture has one time for all.
    public static func seconds(width: Double, comment: Double) -> Double {
        guard width >= steps[0].from, comment > 0, let step = steps.last(where: { $0.from < width }) ?? steps.first else { return 4.5 }
        let more = width > steps.last!.from ? floor((width - steps.last!.from) / 500) : 0, range = step.slow - step.quick
        let middle = log(range / 0.1 - 1) / 0.2 + 0.2
        return step.quick + more + range / (1 + exp(-0.2 * (comment / width - middle)))
    }

    /// Points per second. Longer comments are faster, since all of them are in sight for about as long.
    public static func speed(width: Double, comment: Double) -> Double { (width + comment) / seconds(width: width, comment: comment) }
}
