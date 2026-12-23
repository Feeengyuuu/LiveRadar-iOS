import Foundation

/// Tolerant JSON reading. Platforms mix numbers and strings freely, so every
/// accessor accepts either and nothing traps on a changed shape.
public struct JSON: @unchecked Sendable {
    public let raw: Any?
    public init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }
    public init(data: Data) throws {
        self.init(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }
    public init(text: String) throws { try self.init(data: Data(text.utf8)) }

    public subscript(_ key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }
    public subscript(_ index: Int) -> JSON {
        guard let list = raw as? [Any], list.indices.contains(index) else { return JSON(nil) }
        return JSON(list[index])
    }
    public var exists: Bool { raw != nil }
    public var list: [JSON] { (raw as? [Any])?.map(JSON.init) ?? [] }
    public var object: [String: JSON] { (raw as? [String: Any])?.mapValues(JSON.init) ?? [:] }
    public var string: String {
        if let text = raw as? String { return text }
        return (raw as? NSNumber)?.stringValue ?? ""
    }
    public var int: Int? {
        if let number = raw as? NSNumber { return number.intValue }
        guard let text = raw as? String else { return nil }
        return Int(text) ?? Double(text).flatMap { $0.isFinite && abs($0) < 1e15 ? Int($0) : nil }
    }
    public var double: Double? { (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init) }
    public var bool: Bool { (raw as? NSNumber)?.boolValue ?? (raw as? String == "true") }
    /// Images only over https; a scheme-less address gets one.
    public var url: URL? {
        var text = string.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("//") { text = "https:" + text }
        if text.hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        guard text.hasPrefix("https://") else { return nil }
        return URL(string: text)
    }
}
