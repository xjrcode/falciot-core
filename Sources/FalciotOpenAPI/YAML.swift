import Foundation
import Yams

public enum DocumentError: Error, Sendable {
    case tooDeep, tooLarge, invalid
}

extension OpenAPIParser {
    public static let maxJSONDepth = 256
    /// Columns of indentation and indicators in front of a YAML line, and nesting of YAML flow collections.
    public static let maxYAMLPrefix = 512
    public static let maxYAMLFlowDepth = 128
    /// Nodes visited when a YAML document is turned into a value: aliases are not expanded beyond this.
    public static let maxYAMLNodes = 2_000_000
    /// Throws when a YAML text could nest deeper than the composer should recurse: a block level needs at least one
    /// more column of indentation or one more `- ` / `? ` indicator, and flow collections are counted directly.
    public static func checkYAMLDepth(_ text: String) throws {
        var flow = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var prefix = 0
            for ch in line.utf8 {
                if ch == UInt8(ascii: " ") || ch == UInt8(ascii: "\t") || ch == UInt8(ascii: "-") || ch == UInt8(ascii: "?") { prefix += 1 } else { break }
            }
            if prefix > maxYAMLPrefix { throw DocumentError.tooDeep }
            var quote: UInt8? = nil
            for ch in line.utf8 {
                if let q = quote { if ch == q { quote = nil }; continue }
                switch ch {
                case UInt8(ascii: "\""), UInt8(ascii: "'"): quote = ch
                case UInt8(ascii: "#"): break
                case UInt8(ascii: "["), UInt8(ascii: "{"):
                    flow += 1
                    if flow > maxYAMLFlowDepth { throw DocumentError.tooDeep }
                case UInt8(ascii: "]"), UInt8(ascii: "}"): flow = max(0, flow - 1)
                default: continue
                }
            }
        }
    }

    /// A YAML document as a JSON value. Aliases (`*a`) are followed, but the walk stops after `maxYAMLNodes` nodes,
    /// so an alias bomb cannot grow without end; merge keys (`<<`) are applied.
    public static func yamlValue(_ text: String) throws -> JSONValue {
        try checkYAMLDepth(text)
        guard let node = try Yams.compose(yaml: text) else { return .null }
        var budget = maxYAMLNodes
        func convert(_ n: Node, _ depth: Int) throws -> JSONValue {
            budget -= 1
            if budget < 0 { throw DocumentError.tooLarge }
            if depth > maxJSONDepth { throw DocumentError.tooDeep }
            switch n {
            case .scalar(let s):
                switch n.tag.rawValue {
                case Tag.Name.null.rawValue: return .null
                case Tag.Name.bool.rawValue: return n.bool.map { .bool($0) } ?? .string(s.string)
                case Tag.Name.int.rawValue: return n.int.map { .int($0) } ?? .string(s.string)
                case Tag.Name.float.rawValue: return n.float.map { .double($0) } ?? .string(s.string)
                default: return .string(s.string)
                }
            case .sequence(let seq):
                return .array(try seq.map { try convert($0, depth + 1) })
            case .mapping(let m):
                var out = JSONValue.object([])
                for (k, v) in m {
                    if k.tag.rawValue == Tag.Name.merge.rawValue {
                        // `<<: *base` or `<<: [*a, *b]`: keys of the merged maps that are not set here.
                        let sources: [Node] = { if case .sequence(let s) = v { return Array(s) }; return [v] }()
                        for src in sources {
                            for kv in try convert(src, depth + 1).objectPairs where out[kv.key] == nil { out[kv.key] = kv.value }
                        }
                        continue
                    }
                    let key = try k.string ?? convert(k, depth + 1).string ?? ""
                    out[key] = try convert(v, depth + 1)
                }
                return out
            case .alias:
                return .null
            }
        }
        return try convert(node, 0)
    }
}
