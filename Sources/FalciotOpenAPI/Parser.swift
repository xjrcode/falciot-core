import Foundation

public enum OpenAPIParser {
    public static func isDocument(_ j: JSONValue) -> Bool {
        guard case .object = j else { return false }
        if let v = j["openapi"]?.string, v.hasPrefix("3.") { return true }
        if let v = j["swagger"]?.string, v == "2.0" || v == "2" { return true }
        return false
    }

    /// A YAML text with a top-level `openapi:` or `swagger:` key.
    public static func looksLikeYAML(_ text: String) -> Bool {
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var l = Substring(line)
            if l.hasPrefix("\"") || l.hasPrefix("'") { l = l.dropFirst() }
            if l.hasPrefix("openapi") || l.hasPrefix("swagger") {
                let rest = l.dropFirst(7).drop { $0 == "\"" || $0 == "'" || $0 == " " }
                if rest.hasPrefix(":") { return true }
            }
        }
        return false
    }

    public static let methods = ["get", "put", "post", "delete", "options", "head", "patch", "trace", "query"]
    /// Examples generated for one body: nodes at most, and nesting at most.
    public static let exampleBudget = 5000
    public static let exampleDepth = 12

    // MARK: references

    public struct Doc {
        public init(root: JSONValue, swagger2: Bool) { self.root = root; self.swagger2 = swagger2 }
        let root: JSONValue
        public let swagger2: Bool
        public private(set) var missingRefs = Set<String>()

        /// The value a local reference points at; nil for a reference to another file or URL, or a missing place.
        mutating func target(_ ref: String) -> JSONValue? {
            guard ref.hasPrefix("#") else { return nil }
            var v = root
            let pointer = ref.dropFirst()
            if pointer.isEmpty { return root }
            guard pointer.hasPrefix("/") else { missingRefs.insert(ref); return nil }
            for raw in pointer.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
                let part = (String(raw).removingPercentEncoding ?? String(raw)).replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
                switch v {
                case .object: guard let next = v[part] else { missingRefs.insert(ref); return nil }; v = next
                case .array(let a): guard let i = Int(part), a.indices.contains(i) else { missingRefs.insert(ref); return nil }; v = a[i]
                default: missingRefs.insert(ref); return nil
                }
            }
            return v
        }

        /// Follows `$ref` (a chain of them, at most 32) to the object it names; a non-reference comes back as it is.
        public mutating func resolve(_ v: JSONValue?) -> JSONValue? {
            var cur = v, hops = 0
            while let c = cur, let ref = c["$ref"]?.string {
                hops += 1
                if hops > 32 { return nil }
                cur = target(ref)
            }
            return cur
        }
    }

    /// Every `$ref` that names another file or a URL (never fetched), counted over the whole document.
    public static func remoteRefs(_ v: JSONValue) -> Int {
        var n = 0, budget = 2_000_000
        func walk(_ v: JSONValue, _ depth: Int) {
            budget -= 1
            guard budget > 0, depth < maxJSONDepth else { return }
            switch v {
            case .object(let o):
                for kv in o {
                    if kv.key == "$ref", let s = kv.value.string, !s.hasPrefix("#") { n += 1 } else { walk(kv.value, depth + 1) }
                }
            case .array(let a): for x in a { walk(x, depth + 1) }
            default: break
            }
        }
        walk(v, 0)
        return n
    }

    // MARK: examples

    /// An example value for a schema: its own `example` / `examples` / `default` / `const` / first `enum` value, or one
    /// built from its type. Cycles (a schema reached again through `$ref` on the same branch) and nesting past
    /// `exampleDepth` give null; the whole example stops growing after `exampleBudget` nodes.
    public static func example(_ schemaIn: JSONValue?, _ doc: inout Doc, depth: Int = 0, stack: [String] = [], budget: inout Int) -> JSONValue {
        budget -= 1
        guard budget > 0, depth <= exampleDepth, var schema = schemaIn, case .object = schema else { return .null }
        var stack = stack
        if let ref = schema["$ref"]?.string {
            if stack.contains(ref) { return .null }
            stack.append(ref)
            guard let target = doc.resolve(schema) else { return .null }
            schema = target
        }
        if let e = schema["example"] { return e }
        if case .array(let list)? = schema["examples"], let first = list.first { return first }
        if let d = schema["default"] { return d }
        if let c = schema["const"] { return c }
        if case .array(let list)? = schema["enum"], let first = list.first { return first }
        if case .array(let parts)? = schema["allOf"] {
            var merged = JSONValue.object([])
            var other: JSONValue?
            for p in parts {
                let e = example(p, &doc, depth: depth + 1, stack: stack, budget: &budget)
                if case .object(let o) = e { for kv in o { merged[kv.key] = kv.value } } else if e != .null { other = e }
            }
            return merged.isEmptyObject ? (other ?? merged) : merged
        }
        for key in ["oneOf", "anyOf"] {
            if case .array(let parts)? = schema[key], let first = parts.first { return example(first, &doc, depth: depth + 1, stack: stack, budget: &budget) }
        }
        var type = schema["type"]?.string
        if case .array(let types)? = schema["type"] { type = types.compactMap(\.string).first { $0 != "null" } }
        if type == nil { type = schema["properties"] != nil ? "object" : (schema["items"] != nil ? "array" : nil) }
        switch type {
        case "object":
            var o = JSONValue.object([])
            for kv in (doc.resolve(schema["properties"]) ?? .object([])).objectPairs.prefix(200) {
                if kv.value["readOnly"]?.bool == true { continue }
                o[kv.key] = example(kv.value, &doc, depth: depth + 1, stack: stack, budget: &budget)
            }
            return o
        case "array":
            let item = example(schema["items"], &doc, depth: depth + 1, stack: stack, budget: &budget)
            return .array(item == .null ? [] : [item])
        case "integer": return .int(0)
        case "number": return .int(0)
        case "boolean": return .bool(true)
        case "string":
            switch schema["format"]?.string ?? "" {
            case "date": return .string("2024-01-01")
            case "date-time": return .string("2024-01-01T00:00:00Z")
            case "time": return .string("00:00:00Z")
            case "uuid": return .string("00000000-0000-0000-0000-000000000000")
            case "email": return .string("user@example.com")
            case "uri", "url": return .string("https://example.com")
            case "hostname": return .string("example.com")
            case "ipv4": return .string("192.0.2.1")
            case "ipv6": return .string("2001:db8::1")
            case "binary", "byte", "password": return .string("")
            default: return .string("string")
            }
        default: return .null
        }
    }

    // MARK: servers

    /// `documentURL`: where the document was downloaded from. A server written without a host (`/api`, or none at
    /// all) is then that address's, as the specification says; from a file there is nothing to resolve it against.
    public static func servers(_ root: JSONValue, swagger2: Bool, documentURL: URL? = nil) -> [(name: String, url: String)] {
        func trimmed(_ s: String) -> String { var t = s; while t.hasSuffix("/") { t.removeLast() }; return t }
        func absolute(_ s: String) -> String {
            guard let documentURL, !s.contains("://"), !s.contains("{{") else { return s }
            return URL(string: s.isEmpty ? "/" : s, relativeTo: documentURL)?.absoluteString ?? s
        }
        if swagger2 {
            let host = root["host"]?.string ?? "", base = root["basePath"]?.string ?? ""
            let schemes = root["schemes"]?.arrayValue.compactMap(\.string) ?? []
            if host.isEmpty { return [(base, trimmed(absolute(base)))] }
            let list = schemes.isEmpty ? ["https"] : schemes.sorted { $0 == "https" && $1 != "https" }
            return list.map { ($0.uppercased(), trimmed("\($0)://\(host)\(base)")) }
        }
        // A gateway can mount NestJS below /tenant while the document lists /api/... paths and no server: NestJS
        // serves its document at <app>/api/docs-json, so the app is at /tenant. Inferred only for that docs route,
        // with no declared server and some /api route (others, such as a health check outside the global prefix, are
        // below /tenant too), and never when a path already starts with the prefix.
        if (root["servers"]?.arrayValue ?? []).isEmpty, let documentURL,
           ["docs-json", "docs-yaml"].contains(documentURL.lastPathComponent) {
            let directory = documentURL.deletingLastPathComponent()
            let prefix = directory.deletingLastPathComponent()
            let routes = (root["paths"]?.objectPairs ?? []).map(\.key).filter { $0.hasPrefix("/") }
            if directory.lastPathComponent == "api", !prefix.path.isEmpty, prefix.path != "/",
               routes.contains(where: { $0 == "/api" || $0.hasPrefix("/api/") }),
               !routes.contains(where: { $0 == prefix.path || $0.hasPrefix(prefix.path + "/") }),
               var parts = URLComponents(url: prefix, resolvingAgainstBaseURL: true) {
                parts.query = nil
                parts.fragment = nil
                if let url = parts.url { return [(prefix.path, trimmed(url.absoluteString))] }
            }
        }
        let declared = (root["servers"]?.arrayValue ?? []).compactMap { s -> (String, String)? in
            guard var url = s["url"]?.string else { return nil }
            for kv in s["variables"]?.objectPairs ?? [] {
                url = url.replacingOccurrences(of: "{\(kv.key)}", with: kv.value["default"]?.string ?? "")
            }
            let d = s["description"]?.string ?? ""
            return (d.isEmpty ? url : d, trimmed(absolute(url)))
        }
        // No server, or an empty list (as NestJS writes it): the specification's default, "/", the address's root.
        if !declared.isEmpty { return declared }
        return documentURL == nil ? [] : [("/", trimmed(absolute("/")))]
    }

    /// Path-level parameters overridden by operation-level ones with the same name and place.
    public static func parameters(_ pathItem: JSONValue, _ op: JSONValue, _ doc: inout Doc) -> [JSONValue] {
        var out: [JSONValue] = []
        for list in [pathItem["parameters"], op["parameters"]] {
            for raw in list?.arrayValue ?? [] {
                guard let p = doc.resolve(raw), let n = p["name"]?.string, let place = p["in"]?.string else { continue }
                out.removeAll { $0["name"]?.string == n && $0["in"]?.string == place }
                out.append(p)
            }
        }
        return out
    }

}
