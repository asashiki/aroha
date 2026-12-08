import Foundation

/// Lenient JSON tree for server payloads. Media servers are loose with types (ids as numbers or strings, booleans as
/// 0/1, numbers as strings), so mapping code reads through these accessors instead of strict `Decodable` DTOs.
public enum JSONValue: Sendable, Hashable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { self = .null }
    }

    /// Parses with `JSONSerialization` (much faster than a trial-and-error `Decodable` walk on big pages).
    public static func parse(_ data: Data) throws -> JSONValue {
        do { return JSONValue(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) }
        catch { throw MediaServerError.decoding(String(describing: error).prefix(200).description) }
    }

    init(any: Any) {
        switch any {
        case let s as String: self = .string(s)
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let a as [Any]: self = .array(a.map(JSONValue.init(any:)))
        case let o as [String: Any]: self = .object(o.mapValues(JSONValue.init(any:)))
        default: self = .null
        }
    }

    public subscript(key: String) -> JSONValue {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }
    public subscript(index: Int) -> JSONValue {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return .null
    }

    public var isNull: Bool { if case .null = self { return true }; return false }

    /// Strings, and numbers rendered without a trailing ".0".
    public var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }
    /// Non-empty string.
    public var text: String? { string.flatMap { $0.isEmpty ? nil : $0 } }
    public var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }
    public var int: Int? { double.flatMap { $0.isFinite ? Int($0) : nil } }
    public var int64: Int64? { double.flatMap { $0.isFinite ? Int64($0) : nil } }
    public var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return ["true", "1", "yes"].contains(s.lowercased())
        default: return nil
        }
    }
    public var array: [JSONValue] { if case .array(let a) = self { return a }; return [] }
    public var object: [String: JSONValue] { if case .object(let o) = self { return o }; return [:] }
    public var strings: [String] { array.compactMap(\.text) }
}

/// Date parsing for MediaBrowser ("2021-04-11T00:00:00.0000000Z", 7 fractional digits, sometimes no zone) and plain days.
enum ServerDates {
    private static let lock = NSLock()
    private static let full: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s, s.count >= 10 else { return nil }
        lock.lock(); defer { lock.unlock() }
        if s.count >= 19, var d = full.date(from: String(s.prefix(19))) {
            // Fraction and offset after the seconds.
            var rest = s.dropFirst(19)
            if rest.first == "." {
                let digits = rest.dropFirst().prefix { $0.isNumber }
                if let f = Double("0." + digits) { d += f }
                rest = rest.dropFirst(1 + digits.count)
            }
            if let sign = rest.first, sign == "+" || sign == "-" {
                let parts = rest.dropFirst().split(separator: ":")
                let h = Int(parts.first?.prefix(2) ?? "") ?? 0
                let m = parts.count > 1 ? Int(parts[1]) ?? 0 : Int(parts.first?.dropFirst(2) ?? "") ?? 0
                let off = TimeInterval(h * 3600 + m * 60)
                d += sign == "+" ? -off : off
            }
            return d
        }
        return day.date(from: String(s.prefix(10)))
    }

    static func iso(_ d: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return full.string(from: d) + ".000Z"
    }
}
