import Foundation

// MARK: - Generic value (keeps unknown fields and key order intact)

struct DynKey: CodingKey {
    public var stringValue: String
    public var intValue: Int?
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
}

public struct KeyVal: Equatable, Sendable {
    public init(key: String, value: JSONValue) { self.key = key; self.value = value }
    public var key: String
    public var value: JSONValue
}

public indirect enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([KeyVal])

    public init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: DynKey.self) {
            var out: [KeyVal] = []
            for k in c.allKeys {
                out.append(KeyVal(key: k.stringValue, value: try c.decode(JSONValue.self, forKey: k)))
            }
            self = .object(out)
            return
        }
        if var a = try? decoder.unkeyedContainer() {
            var out: [JSONValue] = []
            while !a.isAtEnd { out.append(try a.decode(JSONValue.self)) }
            self = .array(out)
            return
        }
        let s = try decoder.singleValueContainer()
        if s.decodeNil() { self = .null }
        else if let b = try? s.decode(Bool.self) { self = .bool(b) }
        else if let i = try? s.decode(Int.self) { self = .int(i) }
        else if let d = try? s.decode(Double.self) { self = .double(d) }
        else { self = .string(try s.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .null: var s = encoder.singleValueContainer(); try s.encodeNil()
        case .bool(let b): var s = encoder.singleValueContainer(); try s.encode(b)
        case .int(let i): var s = encoder.singleValueContainer(); try s.encode(i)
        case .double(let d):
            var s = encoder.singleValueContainer()
            if d.isFinite { try s.encode(d) } else { try s.encode(d.isNaN ? "nan" : (d > 0 ? "inf" : "-inf")) }
        case .string(let t): var s = encoder.singleValueContainer(); try s.encode(t)
        case .array(let a):
            var c = encoder.unkeyedContainer()
            for v in a { try c.encode(v) }
        case .object(let o):
            var c = encoder.container(keyedBy: DynKey.self)
            for kv in o { try c.encode(kv.value, forKey: DynKey(kv.key)) }
        }
    }

    public subscript(key: String) -> JSONValue? {
        get { if case .object(let o) = self { return o.first(where: { $0.key == key })?.value }; return nil }
        set {
            var o: [KeyVal]
            if case .object(let cur) = self { o = cur } else { o = [] }
            if let nv = newValue {
                if let i = o.firstIndex(where: { $0.key == key }) { o[i].value = nv } else { o.append(KeyVal(key: key, value: nv)) }
            } else {
                o.removeAll { $0.key == key }
            }
            self = .object(o)
        }
    }

    public var string: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var isEmptyObject: Bool { if case .object(let o) = self { return o.isEmpty }; return false }
    public var objectPairs: [KeyVal] { if case .object(let o) = self { return o }; return [] }
    public var arrayValue: [JSONValue] { if case .array(let a) = self { return a }; return [] }

}
