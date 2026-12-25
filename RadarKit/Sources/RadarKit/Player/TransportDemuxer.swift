import Foundation

/// Turns the bytes of an MPEG transport stream, in pieces of any size, into the packets that FLVEngine plays.
struct TransportDemuxer {
    private var buffer = [UInt8](), at = 0
    private var tables: Int?, video: Int?, audio: Int?, notes: Int?
    private var note = [UInt8]()
    /// When the platform received the first picture of this piece, in seconds since 1970. Twitch and Kick write it beside the picture.
    private(set) var received: Double?
    private var picture = [UInt8](), pictureTime: (dts: Int, pts: Int)?
    /// The next picture's stamps, which may come before the last bytes of this one, and from where on its beginning is looked for.
    private var coming: (time: (dts: Int, pts: Int), mark: Int, from: Int)?
    /// Whether every picture starts with a mark of its own.
    private var marked = false
    private var sound = [UInt8](), soundTime: Double?
    private var sets: (sps: [UInt8], pps: [UInt8]) = ([], []), told = [UInt8](), setup = [UInt8]()
    /// The last stamp, because the counter starts over every 26 hours.
    private var near: Int?

    mutating func feed(_ data: Data) throws -> [FLVPacket] {
        var out = [FLVPacket]()
        buffer.append(contentsOf: data)
        while buffer.count - at >= 188 {
            guard buffer[at] == 0x47 else { at += 1; continue }
            try take(at, &out)
            at += 188
        }
        if at > 1 << 16 || at == buffer.count { buffer.removeFirst(at); at = 0 }
        return out
    }

    /// The piece is over, so its last picture is whole.
    mutating func finish() -> [FLVPacket] {
        var out = [FLVPacket]()
        settle(&out)
        close(&out)
        coming = nil
        marked = false
        received = nil
        note = []
        buffer = []
        at = 0
        sound = []
        soundTime = nil
        return out
    }

    private mutating func take(_ start: Int, _ out: inout [FLVPacket]) throws {
        let begins = buffer[start + 1] & 0x40 != 0, id = Int(buffer[start + 1] & 0x1F) << 8 | Int(buffer[start + 2]), end = start + 188
        var from = start + 4
        if buffer[start + 3] & 0x20 != 0 { from += 1 + Int(buffer[from]) }
        guard buffer[start + 3] & 0x10 != 0, from < end else { return }
        if id == 0 || id == tables {
            guard begins else { return }
            from += 1 + Int(buffer[from])
            guard from + 12 < end else { return }
            if id == 0 { tables = Int(buffer[from + 10] & 0x1F) << 8 | Int(buffer[from + 11]); return }
            let last = min(end, from + 3 + (Int(buffer[from + 1] & 15) << 8 | Int(buffer[from + 2])) - 4)
            var item = from + 12 + (Int(buffer[from + 10] & 15) << 8 | Int(buffer[from + 11]))
            (video, audio, notes) = (nil, nil, nil)
            while item + 5 <= last {
                let stream = Int(buffer[item + 1] & 0x1F) << 8 | Int(buffer[item + 2])
                switch buffer[item] {
                case 0x1B: video = video ?? stream
                case 0x0F: audio = audio ?? stream
                case 0x15: notes = stream
                case 0x24: throw LiveError.unsupported("这条线路的画面")
                default: break
                }
                item += 5 + (Int(buffer[item + 3] & 15) << 8 | Int(buffer[item + 4]))
            }
        } else if id == video {
            if begins {
                guard let head = header(from, end) else { return }
                settle(&out)
                let mark = max(0, picture.count - 3)
                if let pts = head.pts { coming = ((head.dts ?? pts, pts), mark, mark) }
                from = head.body
            }
            guard from < end, pictureTime != nil || coming != nil else { return }
            picture += buffer[from..<end]
            part(&out)
        } else if id == notes {
            if begins { note = [] }
            guard received == nil, note.count < 4096 else { return }
            note += buffer[from..<end]
            received = String(decoding: note, as: UTF8.self).firstMatch(#""ingest_r":\s*([0-9]{13})[^0-9]"#).flatMap(Double.init).map { $0 / 1000 }
        } else if id == audio {
            if begins {
                guard let head = header(from, end) else { return }
                if sound.isEmpty || soundTime == nil, let time = head.pts { soundTime = Double(time) }
                from = head.body
            }
            if soundTime != nil, from < end { sound += buffer[from..<end]; listen(&out) }
        }
    }

    /// The stamps of a packet, in milliseconds, and where its content begins.
    private mutating func header(_ from: Int, _ end: Int) -> (pts: Int?, dts: Int?, body: Int)? {
        guard from + 9 <= end, buffer[from] == 0, buffer[from + 1] == 0, buffer[from + 2] == 1 else { return nil }
        let marks = buffer[from + 7], body = from + 9 + Int(buffer[from + 8])
        let pts = marks & 0x80 != 0 && from + 14 <= end ? stamp(from + 9) : nil
        return (pts, marks & 0x40 != 0 && from + 19 <= end ? stamp(from + 14) : nil, body)
    }

    private mutating func stamp(_ from: Int) -> Int {
        let p = buffer[from..<(from + 5)].map(Int.init)
        var ticks = (p[0] >> 1 & 7) << 30 | p[1] << 22 | (p[2] >> 1) << 15 | p[3] << 7 | p[4] >> 1
        if let near { ticks += Int((Double(near - ticks) / Double(1 << 33)).rounded()) << 33 }
        near = ticks
        return Int((Double(ticks) / 90).rounded())
    }

    /// The mark did not come, so not every picture has one. Then any beginning will do.
    private mutating func settle(_ out: inout [FLVPacket]) {
        guard let last = coming else { return }
        marked = false
        coming?.from = last.mark
        part(&out)
    }

    /// Looks for where the next picture begins. What comes before still belongs to the last one.
    private mutating func part(_ out: inout [FLVPacket]) {
        guard let next = coming else { return }
        var at = next.from
        while at + 3 < picture.count {
            if picture[at] == 0, picture[at + 1] == 0, picture[at + 2] == 1, !marked || picture[at + 3] & 31 == 9 {
                let rest = Array(picture[at...])
                picture.removeLast(rest.count)
                close(&out)
                picture = rest
                pictureTime = next.time
                coming = nil
                if rest[3] & 31 == 9 { marked = true }
                return
            }
            at += 1
        }
        coming?.from = at
    }

    /// Hands on the picture collected so far, with lengths in place of the start codes.
    private mutating func close(_ out: inout [FLVPacket]) {
        defer { picture.removeAll(keepingCapacity: true); pictureTime = nil }
        guard let time = pictureTime, picture.count > 4 else { return }
        var units = [Range<Int>](), start: Int?, zeros = 0
        picture.withUnsafeBufferPointer { bytes in
            for index in bytes.indices {
                let byte = bytes[index]
                if byte == 1, zeros >= 2 {
                    if let start { units.append(start..<(index - zeros)) }
                    start = index + 1
                }
                zeros = byte == 0 ? zeros + 1 : 0
            }
            if let start { units.append(start..<(bytes.count - zeros)) }
        }
        var data = [UInt8](), key = false
        data.reserveCapacity(picture.count + 16)
        for unit in units where !unit.isEmpty {
            switch picture[unit.lowerBound] & 31 {
            case 7: sets.sps = Array(picture[unit])
            case 8: sets.pps = Array(picture[unit])
            case let kind:
                if kind == 5 { key = true }
                guard (1...5).contains(kind) else { continue }
                data += [UInt8(unit.count >> 24 & 255), UInt8(unit.count >> 16 & 255), UInt8(unit.count >> 8 & 255), UInt8(unit.count & 255)]
                data += picture[unit]
            }
        }
        if sets.sps.count > 3, !sets.pps.isEmpty {
            let now = [1, sets.sps[1], sets.sps[2], sets.sps[3], 0xFF, 0xE1, UInt8(sets.sps.count >> 8), UInt8(sets.sps.count & 255)] + sets.sps
                + [1, UInt8(sets.pps.count >> 8), UInt8(sets.pps.count & 255)] + sets.pps
            if now != told { told = now; out.append(.videoSetup(.h264, now)) }
        }
        if !data.isEmpty { out.append(.video(codec: .h264, dts: time.dts, pts: time.pts, key: key, data: data)) }
    }

    private mutating func listen(_ out: inout [FLVPacket]) {
        var at = 0
        while at + 7 <= sound.count {
            guard sound[at] == 0xFF, sound[at + 1] & 0xF6 == 0xF0 else { at += 1; continue }
            let size = Int(sound[at + 3] & 3) << 11 | Int(sound[at + 4]) << 3 | Int(sound[at + 5]) >> 5, head = sound[at + 1] & 1 == 1 ? 7 : 9
            guard size > head else { at += 1; continue }
            guard at + size <= sound.count else { break }
            let kind = sound[at + 2] >> 6 + 1, rate = sound[at + 2] >> 2 & 15, channels = (sound[at + 2] & 1) << 2 | sound[at + 3] >> 6
            let now = [kind << 3 | rate >> 1, (rate & 1) << 7 | channels << 3]
            if now != setup { setup = now; out.append(.audioSetup(now)) }
            out.append(.audio(dts: Int((soundTime ?? 0).rounded()), data: Array(sound[(at + head)..<(at + size)])))
            soundTime = (soundTime ?? 0) + (AACSetup(now)?.duration ?? 0.02) * 1000
            at += size
        }
        sound.removeFirst(at)
    }
}
