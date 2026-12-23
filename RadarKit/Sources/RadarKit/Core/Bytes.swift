import Compression
import Foundation

public enum ByteError: Error, Sendable { case short, malformed }

/// Bounds-checked reading. Network bytes are never trusted to be complete.
struct ByteReader {
    let bytes: [UInt8]
    private(set) var at: Int
    let end: Int

    init(_ bytes: [UInt8]) { self.bytes = bytes; at = 0; end = bytes.count }
    init(_ data: Data) { self.init([UInt8](data)) }

    var left: Int { end - at }

    mutating func u8() throws -> UInt8 {
        guard left >= 1 else { throw ByteError.short }
        defer { at += 1 }
        return bytes[at]
    }
    mutating func be(_ count: Int) throws -> UInt64 {
        guard count >= 0, left >= count else { throw ByteError.short }
        var value: UInt64 = 0
        for _ in 0..<count { value = value << 8 | UInt64(bytes[at]); at += 1 }
        return value
    }
    mutating func le(_ count: Int) throws -> UInt64 {
        guard count >= 0, left >= count else { throw ByteError.short }
        var value: UInt64 = 0
        for shift in 0..<count { value |= UInt64(bytes[at]) << UInt64(8 * shift); at += 1 }
        return value
    }
    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, left >= count else { throw ByteError.short }
        defer { at += count }
        return Array(bytes[at..<at + count])
    }
    mutating func skip(_ count: Int) throws {
        guard count >= 0, left >= count else { throw ByteError.short }
        at += count
    }
}

extension Array where Element == UInt8 {
    mutating func be(_ value: UInt64, _ count: Int) {
        for shift in stride(from: (count - 1) * 8, through: 0, by: -8) { append(UInt8(truncatingIfNeeded: value >> UInt64(shift))) }
    }
    mutating func le(_ value: UInt64, _ count: Int) {
        for shift in 0..<count { append(UInt8(truncatingIfNeeded: value >> UInt64(8 * shift))) }
    }
}

enum Unpack {
    /// A message that expands past this is broken or hostile.
    static let limit = 16 << 20

    static func zlib(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count > 6 else { throw ByteError.short }
        return try run(Array(data[2...]), COMPRESSION_ZLIB)
    }
    static func brotli(_ data: [UInt8]) throws -> [UInt8] { try run(data, COMPRESSION_BROTLI) }

    static func gzip(_ data: [UInt8]) throws -> [UInt8] {
        var reader = ByteReader(data)
        guard try reader.u8() == 0x1F, try reader.u8() == 0x8B, try reader.u8() == 8 else { throw ByteError.malformed }
        let flags = try reader.u8()
        try reader.skip(6)
        if flags & 4 != 0 { try reader.skip(Int(try reader.le(2))) }
        if flags & 8 != 0 { while try reader.u8() != 0 {} }
        if flags & 16 != 0 { while try reader.u8() != 0 {} }
        if flags & 2 != 0 { try reader.skip(2) }
        return try run(try reader.take(reader.left), COMPRESSION_ZLIB)
    }

    private static func run(_ input: [UInt8], _ algorithm: compression_algorithm) throws -> [UInt8] {
        guard !input.isEmpty else { throw ByteError.short }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else { throw ByteError.malformed }
        defer { compression_stream_destroy(stream) }
        var output = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        return try input.withUnsafeBufferPointer { source in
            stream.pointee.src_ptr = source.baseAddress!
            stream.pointee.src_size = source.count
            while true {
                let (status, wrote) = chunk.withUnsafeMutableBufferPointer { room in
                    stream.pointee.dst_ptr = room.baseAddress!
                    stream.pointee.dst_size = room.count
                    let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    return (status, room.count - stream.pointee.dst_size)
                }
                output.append(contentsOf: chunk[..<wrote])
                guard output.count <= limit else { throw ByteError.malformed }
                switch status {
                case COMPRESSION_STATUS_END: return output
                case COMPRESSION_STATUS_OK where wrote > 0: continue
                default: throw ByteError.malformed
                }
            }
        }
    }
}

/// The TARS encoding used by Huya: a head byte of tag and type, then the value.
indirect enum Tars: Equatable {
    case int(Int64), number(Double), text(String), bytes([UInt8]), list([Tars]), map([(Tars, Tars)]), record([Int: Tars])

    static func == (a: Tars, b: Tars) -> Bool {
        switch (a, b) {
        case (.int(let x), .int(let y)): x == y
        case (.number(let x), .number(let y)): x == y
        case (.text(let x), .text(let y)): x == y
        case (.bytes(let x), .bytes(let y)): x == y
        case (.list(let x), .list(let y)): x == y
        case (.record(let x), .record(let y)): x == y
        case (.map(let x), .map(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: false
        }
    }

    var int: Int { if case .int(let value) = self { Int(value) } else { 0 } }
    var text: String { if case .text(let value) = self { value } else { "" } }
    var bytes: [UInt8] { if case .bytes(let value) = self { value } else { [] } }
    subscript(_ tag: Int) -> Tars { if case .record(let all) = self { all[tag] ?? .int(0) } else { .int(0) } }

    static func read(_ bytes: [UInt8]) throws -> Tars {
        var reader = ByteReader(bytes)
        return try record(&reader, nested: false, depth: 0)
    }

    private static func record(_ reader: inout ByteReader, nested: Bool, depth: Int) throws -> Tars {
        guard depth < 24 else { throw ByteError.malformed }
        var fields = [Int: Tars]()
        while reader.left > 0 {
            let (tag, type) = try head(&reader)
            if type == 11 { return .record(fields) }
            fields[tag] = try value(&reader, type, depth)
        }
        guard !nested else { throw ByteError.short }
        return .record(fields)
    }

    private static func head(_ reader: inout ByteReader) throws -> (Int, UInt8) {
        let byte = try reader.u8()
        let tag = byte >> 4
        return (tag == 15 ? Int(try reader.u8()) : Int(tag), byte & 15)
    }

    private static func value(_ reader: inout ByteReader, _ type: UInt8, _ depth: Int) throws -> Tars {
        switch type {
        case 0: return .int(Int64(Int8(bitPattern: try reader.u8())))
        case 1: return .int(Int64(Int16(truncatingIfNeeded: try reader.be(2))))
        case 2: return .int(Int64(Int32(truncatingIfNeeded: try reader.be(4))))
        case 3: return .int(Int64(bitPattern: try reader.be(8)))
        case 4: return .number(Double(Float(bitPattern: UInt32(try reader.be(4)))))
        case 5: return .number(Double(bitPattern: try reader.be(8)))
        case 6: return .text(String(decoding: try reader.take(Int(try reader.u8())), as: UTF8.self))
        case 7: return .text(String(decoding: try reader.take(Int(try reader.be(4))), as: UTF8.self))
        case 8:
            var pairs = [(Tars, Tars)]()
            for _ in 0..<(try count(&reader)) {
                let key = try value(&reader, try head(&reader).1, depth + 1)
                pairs.append((key, try value(&reader, try head(&reader).1, depth + 1)))
            }
            return .map(pairs)
        case 9:
            var items = [Tars]()
            for _ in 0..<(try count(&reader)) { items.append(try value(&reader, try head(&reader).1, depth + 1)) }
            return .list(items)
        case 10: return try record(&reader, nested: true, depth: depth + 1)
        case 12: return .int(0)
        case 13:
            _ = try head(&reader)
            return .bytes(try reader.take(try count(&reader)))
        default: throw ByteError.malformed
        }
    }

    private static func count(_ reader: inout ByteReader) throws -> Int {
        let size = try value(&reader, try head(&reader).1, 0).int
        guard size >= 0, size <= reader.left else { throw ByteError.malformed }
        return size
    }

    static func write(_ fields: [(Int, Tars)]) -> [UInt8] {
        var out = [UInt8]()
        for (tag, value) in fields { value.write(tag, &out) }
        return out
    }

    private func write(_ tag: Int, _ out: inout [UInt8]) {
        func head(_ type: UInt8) {
            if tag < 15 { out.append(UInt8(tag) << 4 | type) } else { out += [0xF0 | type, UInt8(tag)] }
        }
        switch self {
        case .int(0): head(12)
        case .int(let value):
            switch value {
            case -128...127: head(0); out.be(UInt64(bitPattern: value), 1)
            case -32_768...32_767: head(1); out.be(UInt64(bitPattern: value), 2)
            case -2_147_483_648...2_147_483_647: head(2); out.be(UInt64(bitPattern: value), 4)
            default: head(3); out.be(UInt64(bitPattern: value), 8)
            }
        case .number(let value): head(5); out.be(value.bitPattern, 8)
        case .text(let value):
            let raw = Array(value.utf8)
            if raw.count < 256 { head(6); out.append(UInt8(raw.count)) } else { head(7); out.be(UInt64(raw.count), 4) }
            out += raw
        case .bytes(let value):
            head(13); out.append(0)
            Tars.int(Int64(value.count)).write(0, &out)
            out += value
        case .list(let items):
            head(9); Tars.int(Int64(items.count)).write(0, &out)
            for item in items { item.write(0, &out) }
        case .map(let pairs):
            head(8); Tars.int(Int64(pairs.count)).write(0, &out)
            for (key, value) in pairs { key.write(0, &out); value.write(1, &out) }
        case .record(let fields):
            head(10)
            for tag in fields.keys.sorted() { fields[tag]!.write(tag, &out) }
            out.append(11)
        }
    }
}
