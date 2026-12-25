import CoreText
import RadarKit
import UIKit

/// Flying comments, as fast as on Bilibili Live. Longer ones are faster, so one only starts where it cannot catch up with the one before it.
final class DanmakuCanvas: UIView {
    var options = DanmakuOptions() {
        didSet {
            guard options != oldValue else { return }
            isHidden = !options.on
            layer.opacity = Float(options.opacity)
            // Every other change but the speed starts with the next comment; those on screen fly on.
            if !options.on { clear() } else if options.speed != oldValue.speed { hurry(options.speed / oldValue.speed) }
        }
    }
    /// Space at the top that belongs to the controls while they are visible.
    var topInset: CGFloat = 0
    private(set) var shown = 0
    /// In the system's small window, which is seen while the app is not.
    var away = false

    private typealias Drawing = (image: UIImage, moving: [(Emote, CGRect)])
    private struct Waiting { let message: ChatMessage; let since: Double; var drawing: Drawing? }
    private struct Lane {
        /// When the last comment has come in as a whole, and when it is gone.
        var freeAt = 0.0, goneAt = 0.0
    }
    private final class Flight {
        let sprite: CALayer
        let message: ChatMessage
        let lane: Int
        var speed: CGFloat
        /// Counts the animations, so that the end of a replaced one is not taken for the end of the flight.
        var turn = 0
        /// Where it set out and when. Unlike what the screen says, this still holds once the view is gone.
        var from: CGFloat = 0, since = 0.0
        func place(_ now: Double) -> CGFloat { since > 0 ? from - speed * (now - since) : sprite.position.x }
        init(_ sprite: CALayer, _ message: ChatMessage, _ lane: Int, _ speed: CGFloat) { (self.sprite, self.message, self.lane, self.speed) = (sprite, message, lane, speed) }
    }
    private var flights: [ObjectIdentifier: Flight] = [:]
    /// The one that was touched and stands still.
    private var held: (flight: Flight, ring: CALayer)?
    private var waiting: [Waiting] = []
    private var lanes: [Lane] = []
    private var ticker: Timer?
    private var size = CGSize.zero
    private var now: Double { CACurrentMediaTime() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        accessibilityElementsHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ticker?.invalidate()
        ticker = nil
        guard window != nil else { return leave() }
        resume()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Comments already flying finish their way, so opening the chat or turning the phone does not empty the picture.
        size = bounds.size
        if window != nil, size.width > 0, let before { self.before = nil; take(before) }
    }

    /// The one that showed this room until now. What flies there flies on here.
    var before: DanmakuCanvas? { didSet { if before === self { before = nil }; before?.before = nil; if before != nil { setNeedsLayout() } } }

    /// Off the screen. Which of the two pages goes first is not known, so the comments wait here to be fetched.
    private func leave() {
        letGo()
        for flight in flights.values { flight.turn += 1; flight.sprite.removeFromSuperlayer() }
        waiting = []
    }

    /// Back on the screen, for instance from behind a page that covered everything.
    private func resume() {
        for flight in flights.values where flight.sprite.superlayer == nil {
            let x = flight.place(now)
            guard x > -flight.sprite.bounds.width / 2 else { flights[ObjectIdentifier(flight.sprite)] = nil; shown -= 1; continue }
            layer.addSublayer(flight.sprite)
            move(flight, from: x)
        }
    }

    private func take(_ other: DanmakuCanvas) {
        guard options.on, other.options.on else { return other.clear() }
        other.letGo()
        let coming = other.flights.values.map { ($0, $0.place(now)) }.filter { $0.1 > -$0.0.sprite.bounds.width / 2 }
        other.flights = [:]
        waiting = other.waiting + waiting
        other.clear()
        let height = ceil(options.size * 1.45), first: CGFloat = 4
        for (flight, x) in coming {
            let sprite = flight.sprite, half = sprite.bounds.width / 2, top = sprite.frame.minY - first, bottom = sprite.frame.maxY - first
            let next = Flight(sprite, flight.message, max(0, Int(sprite.position.y / height)), flight.speed)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.addSublayer(sprite)
            CATransaction.commit()
            flights[ObjectIdentifier(sprite)] = next
            move(next, from: x)
            shown += 1
            // The lines may be of another height here. Whichever it touches stay free of others until it is out of the way.
            for lane in max(0, Int(top / height))...max(0, Int((bottom - 1) / height)) {
                while lanes.count <= lane { lanes.append(Lane()) }
                lanes[lane].freeAt = max(lanes[lane].freeAt, now + max(0, x + half + gap - size.width) / flight.speed)
                lanes[lane].goneAt = max(lanes[lane].goneAt, now + max(0, x + half) / flight.speed)
            }
        }
    }

    func clear() {
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        waiting = []
        lanes = []
        flights = [:]
        held = nil
        shown = 0
    }

    func push(_ message: ChatMessage) {
        guard options.on, window != nil, size.width > 0, away || UIApplication.shared.applicationState != .background else { return }
        switch message.kind {
        case .chat: break
        case .highlight: guard options.highlights else { return }
        case .gift: guard options.gifts else { return }
        case .notice: return
        }
        guard !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Everyone's comment flies on its own, also when many say the same.
        for case .emote(_, let url) in message.parts where ImageStore.shared.emote(url) == nil {
            Task { _ = await ImageStore.shared.loadEmote(url) }
        }
        waiting.append(Waiting(message: message, since: now))
    }

    private var gap: CGFloat { switch options.density { case .sparse: 90; case .normal: 36; case .dense: 14 } }

    private func tick() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "flights") { print("flying", String(format: "%.1f", now), UInt(bitPattern: ObjectIdentifier(self).hashValue) % 9973, shown, "wide", Int(size.width)) }
        #endif
        guard options.on, size.width > 0, away || UIApplication.shared.applicationState == .active else { return }
        guard !waiting.isEmpty else { return }
        // Lines keep their place when the controls appear; the covered ones are just skipped.
        let height = ceil(options.size * 1.45), first: CGFloat = 4
        let hidden = max(0, Int(ceil((topInset - first) / height)))
        let wanted = max(1, Int(size.height * options.area / height))
        let count = max(1, min(hidden + wanted, Int((size.height - first) / height)))
        if lanes.count != count { lanes = (0..<count).map { lanes.indices.contains($0) ? lanes[$0] : Lane() } }

        var left: [Waiting] = []
        for item in waiting {
            let age = now - item.since
            // Pictures get a moment to arrive before their names are used.
            let missing = item.message.parts.contains { if case .emote(_, let url) = $0 { ImageStore.shared.emote(url) == nil } else { false } }
            if missing, age < 1.2 { left.append(item); continue }
            let free = lanes.indices.filter { $0 >= min(hidden, count - 1) && lanes[$0].freeAt <= now }
            var item = item
            if !free.isEmpty, item.drawing == nil { item.drawing = DanmakuPainter.draw(item.message, options: options, scale: traitCollection.displayScale) }
            // By the time its front reaches the far side, the one before has to be gone.
            guard let drawing = item.drawing, let lane = free.first(where: { lanes[$0].goneAt <= now + size.width / speed(drawing.image.size.width) }) else {
                // A crowded screen drops the oldest instead of falling behind.
                if age < 3 { left.append(item) }
                continue
            }
            fly(item.message, drawing, lane, y: first + height * CGFloat(lane), height: height)
        }
        waiting = left.suffix(120)
    }

    private func speed(_ width: CGFloat) -> CGFloat { Pace.speed(width: size.width, comment: width) * options.speed }

    /// The speed was changed: what is flying changes with it, and so does the time at which each line is free.
    private func hurry(_ factor: Double) {
        guard factor > 0, factor.isFinite else { return }
        for flight in flights.values {
            let at = flight.place(now)
            flight.speed *= factor
            if held?.flight !== flight { move(flight, from: at) }
        }
        for lane in lanes.indices {
            lanes[lane].freeAt = now + max(0, lanes[lane].freeAt - now) / factor
            lanes[lane].goneAt = now + max(0, lanes[lane].goneAt - now) / factor
        }
    }

    private func move(_ flight: Flight, from: CGFloat) {
        let sprite = flight.sprite, move = CABasicAnimation(keyPath: "position.x")
        flight.turn += 1
        (flight.from, flight.since) = (from, now)
        move.fromValue = from
        move.toValue = sprite.position.x
        move.duration = max(0.01, (from - sprite.position.x) / flight.speed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, turn = flight.turn] in
            guard let self, flight.turn == turn, flights.removeValue(forKey: ObjectIdentifier(sprite)) != nil else { return }
            sprite.removeFromSuperlayer()
            shown -= 1
        }
        sprite.add(move, forKey: "fly")
        CATransaction.commit()
    }

    /// Stops the comment at this place of the window, puts a ring round it and says where it is.
    func hold(at place: CGPoint) -> (ChatMessage, CGRect)? {
        guard options.on, let window else { return nil }
        let point = convert(place, from: window)
        func frame(_ flight: Flight) -> CGRect { (flight.sprite.presentation() ?? flight.sprite).frame }
        // Fingers are thick and comments fly on while they come down.
        let near = flights.values.filter { frame($0).insetBy(dx: -12, dy: -3).contains(point) }
        guard let flight = near.min(by: { abs(frame($0).midY - point.y) < abs(frame($1).midY - point.y) }) else { return nil }
        letGo()
        let here = frame(flight), sprite = flight.sprite, ring = CALayer()
        ring.frame = sprite.bounds.insetBy(dx: -10, dy: 0)
        ring.cornerRadius = 12
        ring.cornerCurve = .continuous
        ring.borderWidth = 2
        ring.borderColor = UIColor(rgb: 0x5CC3F2).cgColor
        ring.backgroundColor = UIColor(rgb: 0x5CC3F2).withAlphaComponent(0.12).cgColor
        flight.turn += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.position.x = here.midX
        flight.since = 0
        sprite.removeAnimation(forKey: "fly")
        sprite.zPosition = 1
        sprite.addSublayer(ring)
        CATransaction.commit()
        held = (flight, ring)
        // Nothing new starts in its line meanwhile.
        if lanes.indices.contains(flight.lane) { lanes[flight.lane].freeAt = .infinity }
        return (flight.message, convert(here, to: window))
    }

    /// The comment that was held flies on from where it is.
    func letGo() {
        guard let (flight, ring) = held else { return }
        held = nil
        ring.removeFromSuperlayer()
        let sprite = flight.sprite, from = sprite.position.x, width = sprite.bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.position.x = -width / 2
        sprite.zPosition = 0
        CATransaction.commit()
        move(flight, from: from)
        if lanes.indices.contains(flight.lane) {
            lanes[flight.lane] = Lane(freeAt: now + max(0, from + width / 2 + gap - size.width) / flight.speed, goneAt: now + max(0, from + width / 2) / flight.speed)
        }
    }

    private func fly(_ message: ChatMessage, _ drawing: Drawing, _ lane: Int, y: CGFloat, height: CGFloat) {
        let (image, moving) = drawing
        let width = image.size.width, sprite = CALayer()
        sprite.contents = image.cgImage
        sprite.contentsScale = image.scale
        sprite.bounds = CGRect(origin: .zero, size: image.size)
        sprite.position = CGPoint(x: -width / 2, y: y + height / 2)
        for (emote, place) in moving {
            let picture = CALayer()
            picture.frame = place
            picture.contentsGravity = .resizeAspect
            picture.contents = emote.still.cgImage
            picture.add(emote.animation(), forKey: "frames")
            sprite.addSublayer(picture)
        }
        let speed = speed(width), flight = Flight(sprite, message, lane, speed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(sprite)
        CATransaction.commit()
        flights[ObjectIdentifier(sprite)] = flight
        move(flight, from: size.width + width / 2)
        shown += 1
        lanes[lane] = Lane(freeAt: now + (width + gap) / speed, goneAt: now + (size.width + width) / speed)
    }
}

/// Draws one comment as a picture: evenly spaced type in a real weight, with a thin soft edge that holds on any background.
enum DanmakuPainter {
    private enum Piece { case words(CTLine, edge: CTLine, CGFloat, UIColor), picture(Emote, CGSize) }

    static func draw(_ message: ChatMessage, options: DanmakuOptions, scale: CGFloat) -> (UIImage, moving: [(Emote, CGRect)]) {
        let (font, thicken) = FontShelf.shared.font(options), size = CGFloat(options.size)
        var color = UIColor.white
        if !options.white, let value = message.color { color = UIColor(rgb: value).readableOnVideo }
        var pieces: [Piece] = [], width: CGFloat = 0
        func add(_ text: String, _ ink: UIColor) {
            guard !text.isEmpty else { return }
            func line(_ ink: UIColor) -> CTLine {
                let out = NSMutableAttributedString(string: text, attributes: [
                    .font: font, .foregroundColor: ink,
                    // Without this, shared characters may come out in their Japanese shapes.
                    NSAttributedString.Key(kCTLanguageAttributeName as String): "zh-Hans"])
                // Fixed room after every character, in place of the font's own pairs, which pull letters into each other's edges.
                // Bilibili leaves SimHei as it is, and so it looks right.
                var place = 0
                if options.font != .bilibili { for (character, room) in zip(text, Spacing.after(text)) {
                    let long = character.utf16.count
                    out.addAttribute(.kern, value: size * room, range: NSRange(location: place, length: long))
                    place += long
                } }
                return CTLineCreateWithAttributedString(out)
            }
            let fill = line(ink), long = CGFloat(CTLineGetTypographicBounds(fill, nil, nil, nil))
            pieces.append(.words(fill, edge: line(.black), long, ink))
            width += long
        }
        if message.kind == .highlight, let price = message.tribute?.price { add("\(price) ", .systemYellow) }
        for part in message.parts(original: false) {
            switch part {
            case .text(let words): add(words.replacingOccurrences(of: "\n", with: " "), color)
            case .emote(let name, let url):
                guard let image = ImageStore.shared.emote(url) else { add(name, color); continue }
                let tall = size * 1.2, box = CGSize(width: min(tall * 3, image.still.size.width / max(1, image.still.size.height) * tall), height: tall)
                pieces.append(.picture(image, box))
                width += box.width + size * 0.2
            }
        }

        let pad = ceil(size * 0.14), rise = ceil(max(font.ascender, size)), drop = ceil(max(-font.descender, size * 0.25))
        let whole = CGSize(width: min(2400, ceil(width)) + pad * 2, height: rise + drop + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scale, 3)
        format.opaque = false
        var moving = [(Emote, CGRect)]()
        let still = UIAccessibility.isReduceMotionEnabled
        let drawn = UIGraphicsImageRenderer(size: whole, format: format).image { renderer in
            let page = renderer.cgContext, base = pad + rise
            func each(_ words: (CTLine, CTLine, UIColor) -> Void, _ picture: ((Emote, CGRect) -> Void)? = nil) {
                var x = pad
                for piece in pieces {
                    switch piece {
                    case .words(let fill, let edge, let long, let ink):
                        // Text is drawn from the bottom up.
                        page.saveGState()
                        page.translateBy(x: x, y: base)
                        page.scaleBy(x: 1, y: -1)
                        page.textMatrix = .identity
                        page.textPosition = .zero
                        words(fill, edge, ink)
                        page.restoreGState()
                        x += long
                    case .picture(let image, let box):
                        picture?(image, CGRect(x: x + size * 0.1, y: base - font.capHeight / 2 - box.height / 2, width: box.width, height: box.height))
                        x += box.width + size * 0.2
                    }
                }
            }
            func layer(_ alpha: CGFloat, _ act: () -> Void) {
                page.saveGState()
                page.setAlpha(alpha)
                page.beginTransparencyLayer(auxiliaryInfo: nil)
                act()
                page.endTransparencyLayer()
                page.restoreGState()
            }
            switch options.style {
            case .outline:
                layer(0.62) {
                    page.setShadow(offset: .zero, blur: size * 0.05 * format.scale, color: UIColor.black.withAlphaComponent(0.5).cgColor)
                    page.setLineJoin(.round)
                    page.setLineCap(.round)
                    page.setLineWidth(max(1.6, size * 0.085) + size * thicken / 100)
                    page.setStrokeColor(UIColor.black.cgColor)
                    page.setTextDrawingMode(.stroke)
                    each { _, edge, _ in CTLineDraw(edge, page) }
                }
            case .soft:
                layer(0.9) {
                    page.setShadow(offset: .zero, blur: size * 0.12 * format.scale, color: UIColor.black.cgColor)
                    each { _, edge, _ in CTLineDraw(edge, page) }
                }
            case .shadow:
                layer(0.8) { page.translateBy(x: size * 0.045, y: size * 0.045); each { _, edge, _ in CTLineDraw(edge, page) } }
            default: break
            }
            each({ fill, _, ink in
                if thicken > 0 {
                    page.setTextDrawingMode(.fillStroke)
                    page.setLineJoin(.round)
                    page.setLineWidth(size * thicken / 100)
                    page.setStrokeColor(ink.cgColor)
                }
                CTLineDraw(fill, page)
            }, { image, box in if image.moves, !still { moving.append((image, box)) } else { image.still.draw(in: box) } })
        }
        return (drawn, moving)
    }
}

extension UIColor {
    nonisolated convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    /// Very dark colours disappear over video, so they are lightened and keep their hue.
    var readableOnVideo: UIColor {
        var hue: CGFloat = 0, full: CGFloat = 0, light: CGFloat = 0
        getHue(&hue, saturation: &full, brightness: &light, alpha: nil)
        return light < 0.7 ? UIColor(hue: hue, saturation: min(full, 0.6), brightness: 0.95, alpha: 1) : self
    }
}
