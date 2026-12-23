import Foundation

public enum VideoCodec: String, Sendable { case h264 = "H.264", hevc = "H.265" }

public enum FLVPacket: Sendable, Equatable {
    /// avcC or hvcC.
    case videoSetup(VideoCodec, [UInt8])
    /// AudioSpecificConfig.
    case audioSetup([UInt8])
    case video(codec: VideoCodec, dts: Int, pts: Int, key: Bool, data: [UInt8])
    case audio(dts: Int, data: [UInt8])
}

/// Turns FLV bytes, in pieces of any size, into packets.
public struct FLVDemuxer: Sendable {
    private var buffer = [UInt8]()
    private var at = 0
    private var started = false
    private var codec = VideoCodec.h264
    /// No sane tag is larger than this.
    private static let largest = 12 << 20

    public init() {}

    public mutating func feed(_ data: Data) throws -> [FLVPacket] {
        buffer.append(contentsOf: data)
        var packets = [FLVPacket]()
        if !started {
            guard buffer.count >= 13 else { return [] }
            guard buffer[0] == 0x46, buffer[1] == 0x4C, buffer[2] == 0x56 else { throw LiveError.unreadable("不是 FLV 数据") }
            let head = int(5, 4)
            guard (9...1024).contains(head) else { throw LiveError.unreadable("FLV 文件头") }
            guard buffer.count >= head + 4 else { return [] }
            at = head + 4
            started = true
        }
        while buffer.count - at >= 11 {
            let size = int(at + 1, 3)
            guard size <= Self.largest else { throw LiveError.unreadable("FLV 数据块") }
            guard buffer.count - at >= 11 + size + 4 else { break }
            let time = int(at + 4, 3) | Int(buffer[at + 7]) << 24
            let start = at + 11
            switch buffer[at] & 0x1F {
            case 8: if let packet = audio(start, size, time) { packets.append(packet) }
            case 9: if let packet = video(start, size, time) { packets.append(packet) }
            default: break
            }
            at = start + size + 4
        }
        if at > 1 << 19 || at == buffer.count {
            buffer.removeFirst(at)
            at = 0
        }
        return packets
    }

    private func int(_ index: Int, _ count: Int) -> Int {
        buffer[index..<index + count].reduce(0) { $0 << 8 | Int($1) }
    }

    private func audio(_ start: Int, _ size: Int, _ time: Int) -> FLVPacket? {
        // AAC only. Other formats are not used by these platforms.
        guard size > 2, buffer[start] >> 4 == 10 else { return nil }
        let data = Array(buffer[start + 2..<start + size])
        return buffer[start + 1] == 0 ? .audioSetup(data) : .audio(dts: time, data: data)
    }

    private mutating func video(_ start: Int, _ size: Int, _ time: Int) -> FLVPacket? {
        guard size > 5 else { return nil }
        let first = buffer[start], key = (first >> 4) & 7 == 1
        var body = start + 5, offset = 0, setup = false
        if first & 0x80 != 0 {
            // Enhanced RTMP: a packet type, then four letters naming the codec.
            let four = String(decoding: buffer[start + 1..<start + 5], as: UTF8.self)
            switch four {
            case "hvc1": codec = .hevc
            case "avc1": codec = .h264
            default: return nil
            }
            switch first & 15 {
            case 0: setup = true
            case 1:
                guard size > 8 else { return nil }
                offset = signed(start + 5)
                body = start + 8
            case 3: break
            default: return nil
            }
        } else {
            switch first & 15 {
            case 7: codec = .h264
            case 12: codec = .hevc
            default: return nil
            }
            switch buffer[start + 1] {
            case 0: setup = true
            case 1: offset = signed(start + 2)
            default: return nil
            }
        }
        guard body < start + size else { return nil }
        let data = Array(buffer[body..<start + size])
        return setup ? .videoSetup(codec, data) : .video(codec: codec, dts: time, pts: time + offset, key: key, data: data)
    }

    private func signed(_ index: Int) -> Int {
        let value = int(index, 3)
        return value & 0x80_0000 != 0 ? value - 0x100_0000 : value
    }
}

/// The parts of an AAC setup that playback needs.
public struct AACSetup: Sendable, Equatable {
    public let rate: Double
    public let channels: Int
    /// Explicit HE-AAC: the decoder doubles the core rate.
    public let highEfficiency: Bool
    /// Seconds in one packet.
    public var duration: Double { highEfficiency ? 2048 / rate : 1024 / rate }

    private static let rates: [Double] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    public init?(_ bytes: [UInt8]) {
        var position = 0
        func read(_ count: Int) -> Int? {
            guard position + count <= bytes.count * 8 else { return nil }
            var value = 0
            for _ in 0..<count {
                value = value << 1 | Int(bytes[position / 8] >> UInt8(7 - position % 8) & 1)
                position += 1
            }
            return value
        }
        func readRate() -> Double? {
            guard let index = read(4) else { return nil }
            if index == 15 { return read(24).map(Double.init) }
            return Self.rates.indices.contains(index) ? Self.rates[index] : nil
        }
        guard let type = read(5), let core = readRate(), let channels = read(4), core > 0 else { return nil }
        highEfficiency = type == 5 || type == 29
        rate = highEfficiency ? readRate() ?? core * 2 : core
        // Channel configuration 7 means eight channels.
        self.channels = type == 29 ? 2 : channels == 7 ? 8 : max(1, channels)
    }
}
