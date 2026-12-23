import Foundation

/// Just enough of protobuf to read a message: every field by its number.
struct Proto {
    private(set) var numbers = [Int: UInt64]()
    private(set) var pieces = [Int: [[UInt8]]]()

    init(_ bytes: [UInt8]) throws {
        var reader = ByteReader(bytes)
        while reader.left > 0 {
            let head = try Self.varint(&reader), field = Int(truncatingIfNeeded: head >> 3)
            guard field > 0 else { throw ByteError.malformed }
            switch head & 7 {
            case 0: numbers[field] = try Self.varint(&reader)
            case 1: numbers[field] = try reader.le(8)
            case 2:
                guard let size = Int(exactly: try Self.varint(&reader)) else { throw ByteError.malformed }
                pieces[field, default: []].append(try reader.take(size))
            case 5: numbers[field] = try reader.le(4)
            default: throw ByteError.malformed
            }
        }
    }

    func bytes(_ field: Int) -> [UInt8] { pieces[field]?.last ?? [] }
    func text(_ field: Int) -> String { String(decoding: bytes(field), as: UTF8.self) }

    private static func varint(_ reader: inout ByteReader) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 70, by: 7) {
            let byte = try reader.u8()
            value |= UInt64(byte & 127) << shift
            if byte & 128 == 0 { return value }
        }
        throw ByteError.malformed
    }
}
