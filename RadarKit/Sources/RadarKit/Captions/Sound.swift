import AVFoundation
import Foundation

/// One packet of AAC, stamped with the moment it is played.
public struct SoundPacket: Sendable {
    public let setup: [UInt8], data: [UInt8]
    public let time: Double
}

/// Turns AAC packets into plain sound for speech recognition.
final class SoundDecoder {
    private let output: AVAudioFormat
    private var setup = [UInt8]()
    private var decoder: AVAudioConverter?, shaper: AVAudioConverter?

    init(output: AVAudioFormat) { self.output = output }

    func decode(_ packet: SoundPacket) -> AVAudioPCMBuffer? {
        if packet.setup != setup {
            setup = packet.setup
            decoder = nil
            guard let aac = AACSetup(setup), let description = Samples.audioFormat(aac, setup) else { return nil }
            let coded = AVAudioFormat(cmAudioFormatDescription: description)
            guard let plain = AVAudioFormat(standardFormatWithSampleRate: aac.rate, channels: AVAudioChannelCount(min(2, max(1, aac.channels)))) else { return nil }
            decoder = AVAudioConverter(from: coded, to: plain)
            decoder?.magicCookie = Data(Samples.esds(setup))
            shaper = AVAudioConverter(from: plain, to: output)
            shaper?.downmix = true
        }
        guard let decoder, let shaper, !packet.data.isEmpty else { return nil }
        let coded = AVAudioCompressedBuffer(format: decoder.inputFormat, packetCapacity: 1, maximumPacketSize: packet.data.count)
        packet.data.withUnsafeBytes { coded.data.copyMemory(from: $0.baseAddress!, byteCount: packet.data.count) }
        coded.byteLength = UInt32(packet.data.count)
        coded.packetCount = 1
        coded.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.data.count))
        guard let plain = AVAudioPCMBuffer(pcmFormat: decoder.outputFormat, frameCapacity: 4096), run(decoder, coded, plain), plain.frameLength > 0 else { return nil }
        let room = AVAudioFrameCount(Double(plain.frameLength) * output.sampleRate / plain.format.sampleRate) + 64
        guard let done = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: room), run(shaper, plain, done), done.frameLength > 0 else { return nil }
        return done
    }

    private func run(_ converter: AVAudioConverter, _ from: AVAudioBuffer, _ to: AVAudioPCMBuffer) -> Bool {
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let from = from
        var problem: NSError?
        let status = converter.convert(to: to, error: &problem) { _, answer in
            if given { answer.pointee = .noDataNow; return nil }
            given = true
            answer.pointee = .haveData
            return from
        }
        if status == .error { converter.reset() }
        return status != .error
    }
}

/// The sound inside an MPEG transport stream piece.
enum TransportSound {
    /// Packets with their time in seconds from the start of the piece.
    static func packets(_ bytes: [UInt8]) -> [SoundPacket] {
        var tables: Int?, audio: Int?, base: Double?, clock = 0.0, rest = [UInt8](), out = [SoundPacket](), at = 0
        while at + 188 <= bytes.count {
            guard bytes[at] == 0x47 else { at += 1; continue }
            let begins = bytes[at + 1] & 0x40 != 0, id = Int(bytes[at + 1] & 0x1F) << 8 | Int(bytes[at + 2])
            var from = at + 4
            if bytes[at + 3] & 0x20 != 0 { from += 1 + Int(bytes[from]) }
            let end = at + 188, carries = bytes[at + 3] & 0x10 != 0
            at = end
            guard carries, from < end else { continue }
            if id == 0 || id == tables {
                guard begins else { continue }
                from += 1 + Int(bytes[from])
                guard from + 12 < end else { continue }
                let last = min(end, from + 3 + (Int(bytes[from + 1] & 15) << 8 | Int(bytes[from + 2])) - 4)
                if id == 0 { tables = Int(bytes[from + 10] & 0x1F) << 8 | Int(bytes[from + 11]); continue }
                var item = from + 12 + (Int(bytes[from + 10] & 15) << 8 | Int(bytes[from + 11]))
                while item + 5 <= last {
                    if bytes[item] == 0x0F { audio = Int(bytes[item + 1] & 0x1F) << 8 | Int(bytes[item + 2]); break }
                    item += 5 + (Int(bytes[item + 3] & 15) << 8 | Int(bytes[item + 4]))
                }
            } else if id == audio {
                if begins {
                    guard from + 9 < end, bytes[from] == 0, bytes[from + 1] == 0, bytes[from + 2] == 1 else { continue }
                    if bytes[from + 7] & 0x80 != 0, from + 14 <= end {
                        let p = bytes[(from + 9)..<(from + 14)].map(UInt64.init)
                        let stamp = Double((p[0] >> 1 & 7) << 30 | p[1] << 22 | (p[2] >> 1) << 15 | p[3] << 7 | p[4] >> 1) / 90_000
                        if base == nil { base = stamp }
                        // The counter starts over every 26 hours.
                        if rest.isEmpty { clock = stamp - base! + (stamp < base! - 1000 ? 95443.7 : 0) }
                    }
                    from += 9 + Int(bytes[from + 8])
                }
                guard base != nil, from < end else { continue }
                rest += bytes[from..<end]
                take(&rest, &clock, &out)
            }
        }
        return out
    }

    private static func take(_ rest: inout [UInt8], _ clock: inout Double, _ out: inout [SoundPacket]) {
        var at = 0
        while at + 7 <= rest.count {
            guard rest[at] == 0xFF, rest[at + 1] & 0xF6 == 0xF0 else { at += 1; continue }
            let size = Int(rest[at + 3] & 3) << 11 | Int(rest[at + 4]) << 3 | Int(rest[at + 5]) >> 5, head = rest[at + 1] & 1 == 1 ? 7 : 9
            guard size > head else { at += 1; continue }
            guard at + size <= rest.count else { break }
            let kind = rest[at + 2] >> 6 + 1, rate = rest[at + 2] >> 2 & 15, channels = (rest[at + 2] & 1) << 2 | rest[at + 3] >> 6
            let setup = [kind << 3 | rate >> 1, (rate & 1) << 7 | channels << 3]
            out.append(SoundPacket(setup: setup, data: Array(rest[(at + head)..<(at + size)]), time: clock))
            clock += AACSetup(setup)?.duration ?? 0.02
            at += size
        }
        rest.removeFirst(at)
    }
}

/// The sound inside a fragmented MP4 piece. Its description stands in a file of its own, named by `#EXT-X-MAP`.
struct FragmentSound {
    private let track: Int, scale: Double, setup: [UInt8], duration: Int, size: Int

    /// `nil` without a track of plain AAC.
    init?(_ head: [UInt8]) {
        var duration = [Int: (Int, Int)](), found: (track: Int, scale: Double, setup: [UInt8])?
        for part in Self.boxes(head, "moov").flatMap({ Self.boxes(head, in: $0) }) {
            if part.kind == "mvex" {
                for each in Self.boxes(head, in: part.body) where each.kind == "trex" { duration[Self.int(head, each.body, 4) ?? 0] = (Self.int(head, each.body, 12) ?? 0, Self.int(head, each.body, 16) ?? 0) }
            }
            guard part.kind == "trak", found == nil, let about = Self.boxes(head, "tkhd", in: part.body).first, let media = Self.boxes(head, "mdia", in: part.body).first,
                  let clock = Self.boxes(head, "mdhd", in: media).first, let handler = Self.boxes(head, "hdlr", in: media).first, Self.int(head, handler, 8) == 0x736F_756E,
                  let id = Self.int(head, about, Self.int(head, about, 0, 1) == 1 ? 20 : 12), let scale = Self.int(head, clock, Self.int(head, clock, 0, 1) == 1 ? 20 : 12), scale > 0,
                  let table = Self.boxes(head, "minf", in: media).flatMap({ Self.boxes(head, "stbl", in: $0) }).flatMap({ Self.boxes(head, "stsd", in: $0) }).first,
                  let sample = Self.boxes(head, "mp4a", in: table.dropFirst(8)).first, let esds = Self.boxes(head, "esds", in: sample.dropFirst(28)).first,
                  let setup = Self.setup(Array(head[esds.dropFirst(4)])), AACSetup(setup) != nil else { continue }
            found = (id, Double(scale), setup)
        }
        guard let found else { return nil }
        (track, scale, setup) = found
        (self.duration, size) = duration[track] ?? (0, 0)
    }

    /// Packets with their time in seconds from the start of the piece.
    func packets(_ bytes: [UInt8]) -> [SoundPacket] {
        var out = [SoundPacket](), first: Int?
        for moof in Self.boxes(bytes, in: bytes.indices) where moof.kind == "moof" {
            for traf in Self.boxes(bytes, "traf", in: moof.body) {
                guard let about = Self.boxes(bytes, "tfhd", in: traf).first, let flags = Self.int(bytes, about, 1, 3), Self.int(bytes, about, 4) == track else { continue }
                var at = 8, base = moof.start, duration = duration, size = size
                if flags & 1 != 0 { base = Self.int(bytes, about, at, 8) ?? base; at += 8 }
                if flags & 2 != 0 { at += 4 }
                if flags & 8 != 0 { duration = Self.int(bytes, about, at) ?? duration; at += 4 }
                if flags & 16 != 0 { size = Self.int(bytes, about, at) ?? size }
                var clock = 0
                if let time = Self.boxes(bytes, "tfdt", in: traf).first { clock = Self.int(bytes, time, 4, Self.int(bytes, time, 0, 1) == 1 ? 8 : 4) ?? 0 }
                if first == nil { first = clock }
                var from = base
                for run in Self.boxes(bytes, "trun", in: traf) {
                    guard let flags = Self.int(bytes, run, 1, 3), let count = Self.int(bytes, run, 4) else { continue }
                    var at = 8
                    if flags & 1 != 0 { from = base &+ Int(Int32(truncatingIfNeeded: Self.int(bytes, run, at) ?? 0)); at += 4 }
                    if flags & 4 != 0 { at += 4 }
                    for _ in 0..<count {
                        var long = duration, wide = size
                        if flags & 0x100 != 0 { guard let own = Self.int(bytes, run, at) else { break }; long = own; at += 4 }
                        if flags & 0x200 != 0 { guard let own = Self.int(bytes, run, at) else { break }; wide = own; at += 4 }
                        at += (flags & 0x400 != 0 ? 4 : 0) + (flags & 0x800 != 0 ? 4 : 0)
                        guard from >= 0, wide > 0, wide <= bytes.count, from <= bytes.count - wide else { break }
                        out.append(SoundPacket(setup: setup, data: Array(bytes[from..<(from + wide)]), time: Double(clock &- first!) / scale))
                        from += wide
                        clock = clock &+ long
                    }
                }
            }
        }
        return out
    }

    private static func int(_ bytes: [UInt8], _ range: Range<Int>, _ at: Int, _ count: Int = 4) -> Int? {
        let from = range.lowerBound + at
        guard from + count <= range.upperBound else { return nil }
        return bytes[from..<(from + count)].reduce(0) { $0 << 8 | Int($1) }
    }

    private static func boxes(_ bytes: [UInt8], in range: Range<Int>) -> [(kind: String, start: Int, body: Range<Int>)] {
        var out = [(kind: String, start: Int, body: Range<Int>)](), at = range.lowerBound
        while at + 8 <= range.upperBound {
            var size = int(bytes, at..<range.upperBound, 0) ?? 0, head = 8
            if size == 1 { size = int(bytes, at..<range.upperBound, 8, 8) ?? 0; head = 16 } else if size == 0 { size = range.upperBound - at }
            guard size >= head, size <= range.upperBound - at else { break }
            out.append((String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self), at, (at + head)..<(at + size)))
            at += size
        }
        return out
    }
    private static func boxes(_ bytes: [UInt8], _ kind: String, in range: Range<Int>? = nil) -> [Range<Int>] { boxes(bytes, in: range ?? bytes.indices).filter { $0.kind == kind }.map(\.body) }

    /// The AAC setup inside the MPEG-4 descriptors.
    private static func setup(_ bytes: [UInt8]) -> [UInt8]? {
        var at = 0
        while at < bytes.count {
            let tag = bytes[at]
            var size = 0
            at += 1
            for _ in 0..<4 { guard at < bytes.count else { return nil }; size = size << 7 | Int(bytes[at] & 0x7F); at += 1; if bytes[at - 1] & 0x80 == 0 { break } }
            switch tag {
            case 3:
                guard at + 3 <= bytes.count else { return nil }
                let flags = bytes[at + 2]
                at += 3 + (flags & 0x80 != 0 ? 2 : 0) + (flags & 0x20 != 0 ? 2 : 0)
                if flags & 0x40 != 0 { guard at < bytes.count else { return nil }; at += 1 + Int(bytes[at]) }
            case 4: at += 13
            case 5: return size >= 2 && at + size <= bytes.count ? Array(bytes[at..<(at + size)]) : nil
            default: at += size
            }
        }
        return nil
    }
}

/// Listens to a playlist by itself, because the system player does not hand out the sound of one.
public enum PlaylistSound {
    struct Piece: Equatable {
        let number: Int, url: URL, date: Double, map: URL?
        /// Twitch puts these in the place of the stream.
        var ad = false
    }

    /// Packets are stamped with the wall clock of the broadcast, in seconds since 1970.
    public static func packets(_ url: URL, headers: [String: String]) -> AsyncThrowingStream<[SoundPacket], any Error> { packets(headers: headers) { url } }

    /// A gap in the network is waited out, as the picture does. Only a lasting refusal ends it.
    public static func packets(headers: [String: String], at address: @escaping @Sendable () async throws -> URL) -> AsyncThrowingStream<[SoundPacket], any Error> {
        AsyncThrowingStream { out in
            let work = Task {
                var last: Int?, refusals = 0, pause = 0.7, head: (url: URL, sound: FragmentSound)?
                do {
                    let url = try await address()
                    while !Task.isCancelled {
                        do {
                            let text = try await HTTP.text(url.absoluteString, headers: headers)
                            let all = pieces(text, at: url)
                            if let known = last, let newest = all.last, newest.number < known - 20 { last = nil }
                            for piece in last.map({ known in all.filter { $0.number > known } }) ?? Array(all.suffix(2)) {
                                if let map = piece.map, map != head?.url {
                                    guard let sound = FragmentSound([UInt8](try await load(map, headers))) else { throw LiveError.unsupported("这条线路的声音") }
                                    head = (map, sound)
                                }
                                let data: Data
                                do { data = try await load(piece.url, headers) } catch LiveError.http(404) { last = piece.number; continue }
                                let bytes = [UInt8](data), found = piece.map == nil ? TransportSound.packets(bytes) : head?.sound.packets(bytes) ?? []
                                out.yield(found.map { SoundPacket(setup: $0.setup, data: $0.data, time: piece.date + $0.time) })
                                last = piece.number
                            }
                            refusals = 0
                            pause = 0.7
                        } catch let error where !(error is CancellationError) {
                            switch error {
                            case LiveError.unsupported: throw error
                            case LiveError.notFound, LiveError.refused, LiveError.http(400..<500): refusals += 1
                            default: break
                            }
                            if refusals > 5 { throw error }
                            pause = min(5, pause * 1.6)
                        }
                        try await Task.sleep(for: .seconds(pause))
                    }
                    out.finish()
                } catch { out.finish(throwing: error is CancellationError ? nil : error) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    private static func load(_ url: URL, _ headers: [String: String]) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 12)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, answer) = try await URLSession.shared.data(for: request)
        if let code = (answer as? HTTPURLResponse)?.statusCode, code != 200 { throw LiveError.http(code) }
        return data
    }

    static func pieces(_ text: String, at url: URL) -> [Piece] {
        var number = 0, date: Double?, length = 2.0, map: URL?, out = [Piece](), ad = false
        // Only then does the title of a piece tell what it is.
        let mixed = text.contains(#"CLASS="twitch-stitched-ad""#)
        func add(_ address: String) {
            if let date, let whole = URL(string: address, relativeTo: url)?.absoluteURL { out.append(Piece(number: number, url: whole, date: date, map: map, ad: ad)) }
            date = date.map { $0 + length }
            number += 1
        }
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") { number = Int(line.dropFirst(22)) ?? 0 }
            else if line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") { date = isoDate(String(line.dropFirst(25)))?.timeIntervalSince1970 ?? date }
            else if line.hasPrefix("#EXT-X-MAP:") { map = line.firstMatch(#"URI="([^"]*)""#).flatMap { URL(string: $0, relativeTo: url)?.absoluteURL } }
            else if line.hasPrefix("#EXTINF:") { length = Double(line.dropFirst(8).prefix { $0 != "," }) ?? length; ad = mixed && !line.hasSuffix(",live") }
            else if let early = ["#EXT-X-TWITCH-PREFETCH:", "#EXT-X-PREFETCH:"].first(where: line.hasPrefix) { add(String(line.dropFirst(early.count))) }
            else if !line.hasPrefix("#") { add(line) }
        }
        return out
    }
}
