import CoreGraphics

/// Where several pictures go that are watched at once. All of them are 16:9.
public enum Mosaic {
    public static let most = 4
    private static let shape: CGFloat = 16 / 9

    /// From the top down and centred sideways. With a `main` one, that is large and the others line up beside or below it, whichever leaves it larger.
    public static func places(_ count: Int, main: Int?, in size: CGSize, gap: CGFloat = 4) -> [CGRect] {
        guard count > 0, size.width > 0, size.height > 0 else { return [] }
        guard let main, count > 1, (0..<count).contains(main) else { return even(count, size, gap) }
        let others = CGFloat(count - 1)
        // Below: a row of small ones.
        let low = min((size.width - gap * (others - 1)) / others, size.width / 3), lowHeight = low / shape
        let above = fit(CGSize(width: size.width, height: size.height - lowHeight - gap))
        // Beside: a column of them.
        let sideHeight = min((size.height - gap * (others - 1)) / others, size.height / 3), beside = sideHeight * shape
        let left = fit(CGSize(width: size.width - beside - gap, height: size.height))
        var places: [CGRect] = [], next: CGFloat = 0
        if above.width >= left.width {
            let row = low * others + gap * (others - 1)
            for index in 0..<count {
                if index == main { places.append(CGRect(x: (size.width - above.width) / 2, y: 0, width: above.width, height: above.height)); continue }
                places.append(CGRect(x: (size.width - row) / 2 + next, y: above.height + gap, width: low, height: lowHeight))
                next += low + gap
            }
        } else {
            let column = sideHeight * others + gap * (others - 1), height = max(left.height, column), start = (size.width - left.width - gap - beside) / 2
            for index in 0..<count {
                if index == main { places.append(CGRect(x: start, y: (height - left.height) / 2, width: left.width, height: left.height)); continue }
                places.append(CGRect(x: start + left.width + gap, y: (height - column) / 2 + next, width: beside, height: sideHeight))
                next += sideHeight + gap
            }
        }
        return places
    }

    /// On the two halves of a bent screen, so that no picture crosses the bend. A `main` one has the first half to itself.
    public static func places(_ count: Int, main: Int?, on halves: [CGRect], gap: CGFloat = 4) -> [CGRect] {
        guard let first = halves.first else { return [] }
        func put(_ list: [CGRect], in half: CGRect) -> [CGRect] {
            let used = list.map(\.maxY).max() ?? 0
            return list.map { $0.offsetBy(dx: half.minX, dy: half.minY + max(0, half.height - used) / 2) }
        }
        guard halves.count > 1, count > 1 else { return put(places(count, main: main, in: first.size, gap: gap), in: first) }
        let second = halves[1]
        guard let main, (0..<count).contains(main) else {
            let here = (count + 1) / 2
            return put(places(here, main: nil, in: first.size, gap: gap), in: first) + put(places(count - here, main: nil, in: second.size, gap: gap), in: second)
        }
        var all = put(places(count - 1, main: nil, in: second.size, gap: gap), in: second)
        all.insert(contentsOf: put(places(1, main: nil, in: first.size, gap: gap), in: first), at: main)
        return all
    }

    private static func even(_ count: Int, _ size: CGSize, _ gap: CGFloat) -> [CGRect] {
        var best = CGSize.zero, columns = 1
        for wide in 1...count {
            let rows = CGFloat((count + wide - 1) / wide), across = CGFloat(wide)
            let one = fit(CGSize(width: (size.width - gap * (across - 1)) / across, height: (size.height - gap * (rows - 1)) / rows))
            if one.width > best.width + 0.5 { best = one; columns = wide }
        }
        return (0..<count).map { index in
            let row = index / columns, here = CGFloat(min(columns, count - row * columns)), line = best.width * here + gap * (here - 1)
            return CGRect(x: (size.width - line) / 2 + CGFloat(index % columns) * (best.width + gap), y: CGFloat(row) * (best.height + gap), width: best.width, height: best.height)
        }
    }

    private static func fit(_ room: CGSize) -> CGSize {
        let width = max(0, min(room.width, room.height * shape))
        return CGSize(width: width, height: width / shape)
    }
}
