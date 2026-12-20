import Foundation

/// A serializable projection. Never persist the source document, authorization values or examples.
public struct OpenAPIEndpoint: Codable, Equatable, Sendable {
    public struct Field: Codable, Equatable, Sendable {
        public let name: String
        public let type: String
        public let required: Bool
        public let location: String
        public var id: String { location + ":" + name }
    }

    public enum Paging: String, Codable, Sendable {
        case offset, page, cursor, link, none
    }

    public let path: String
    public let server: String
    public let tag: String?
    public let operationID: String?
    public let parameters: [Field]
    public let columns: [Field]
    public let envelope: String?
    public let paging: Paging
    public var key: String { "GET " + path }
}

extension OpenAPIParser {
    public static let catalogLimit = 16 * 1024 * 1024

    /// Niu needs complete snapshots. Never treat a truncated or unreadable document as a deletion.
    public static func catalog(_ data: Data, url: URL) throws -> [OpenAPIEndpoint] {
        guard data.count <= catalogLimit else { throw DocumentError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw DocumentError.invalid }
        let root: JSONValue
        if text.drop(while: \.isWhitespace).first == "{" {
            root = try JSONDecoder().decode(JSONValue.self, from: data)
        } else {
            root = try yamlValue(text)
        }
        guard isDocument(root), case .object(let paths)? = root["paths"] else { throw DocumentError.invalid }
        var doc = Doc(root: root, swagger2: root["swagger"] != nil)
        for path in paths where path.key.hasPrefix("/") {
            guard case .object(let fields)? = doc.resolve(path.value) else { throw DocumentError.invalid }
            for field in fields where field.key.lowercased() == "get" {
                guard case .object = field.value else { throw DocumentError.invalid }
            }
        }
        let list = operations(&doc, limit: 5001)
        guard list.count <= 5000 else { throw DocumentError.tooLarge }
        let base = servers(root, swagger2: doc.swagger2, documentURL: url).first?.url ?? "/"
        var seen = Set<String>(), result = [OpenAPIEndpoint]()
        for op in list where op.method == "GET" && op.path.hasPrefix("/") {
            guard seen.insert(op.key).inserted else { throw DocumentError.invalid }
            let own = op.servers.flatMap {
                servers(.object([KeyVal(key: "servers", value: $0)]), swagger2: false, documentURL: url).first?.url
            }
            let server = own ?? base
            guard let target = URL(string: server, relativeTo: url)?.absoluteURL, target.user == nil,
                  target.password == nil, target.query == nil, target.fragment == nil else { throw DocumentError.invalid }
            if let endpoint = try doc.endpoint(op, server: server) { result.append(endpoint) }
        }
        guard doc.missingRefs.isEmpty else { throw DocumentError.invalid }
        return result
    }
}

private extension JSONValue {
    var fieldType: String {
        let type = self["type"]?.string ?? self["type"]?.arrayValue.compactMap(\.string).first { $0 != "null" }
        return self["format"]?.string ?? type ?? (self["items"] == nil ? "object" : "array")
    }
}

private extension OpenAPIParser.Doc {
    typealias Endpoint = OpenAPIEndpoint

    mutating func properties(_ schema: JSONValue, budget: inout Int, depth: Int = 0) throws -> [Endpoint.Field] {
        guard depth < 32, budget > 0 else { throw DocumentError.tooLarge }
        budget -= 1
        var fields = [Endpoint.Field]()
        for part in schema["allOf"]?.arrayValue ?? [] {
            if let child = resolve(part) { fields += try properties(child, budget: &budget, depth: depth + 1) }
        }
        let required = Set(schema["required"]?.arrayValue.compactMap(\.string) ?? [])
        for pair in schema["properties"]?.objectPairs ?? [] {
            guard let field = resolve(pair.value), field["writeOnly"]?.bool != true else { continue }
            budget -= 1
            guard budget >= 0 else { throw DocumentError.tooLarge }
            let nullable = field["nullable"]?.bool == true || field["type"]?.arrayValue.contains(.string("null")) == true
            fields.append(.init(name: pair.key, type: field.fieldType, required: required.contains(pair.key) && !nullable, location: "response"))
        }
        return fields
    }

    mutating func endpoint(_ op: OpenAPIParser.Operation, server: String) throws -> Endpoint? {
        var parameters = [Endpoint.Field]()
        for p in op.parameters {
            guard let location = p["in"]?.string, let name = p["name"]?.string else { continue }
            let schema = resolve(p["schema"]) ?? p
            parameters.append(.init(name: name, type: schema.fieldType, required: location == "path" || p["required"]?.bool == true, location: location))
        }
        for part in op.path.split(separator: "{").dropFirst() {
            guard let end = part.firstIndex(of: "}") else { throw DocumentError.invalid }
            let name = String(part[..<end])
            if !parameters.contains(where: { $0.location == "path" && $0.name == name }) {
                parameters.append(.init(name: name, type: "string", required: true, location: "path"))
            }
        }
        let responses = op.value["responses"]?.objectPairs ?? []
        let success = responses.filter { $0.key.hasPrefix("2") && $0.key != "204" }.sorted { $0.key < $1.key }
        let response = resolve(success.first?.value ?? op.value["responses"]?["default"])
        let media = response?["content"]
        let json = media?["application/json"] ?? media?.objectPairs.first { $0.key.contains("+json") || $0.key == "*/*" }?.value
        if media != nil && json == nil { return nil }
        var schema = resolve(json?["schema"] ?? response?["schema"]) ?? .object([])
        if schema.fieldType == "binary" { return nil }
        let outer = schema["properties"]
        var envelope: String?
        for key in ["items", "value", "data", "results"] {
            if let candidate = resolve(outer?[key]), candidate.fieldType == "array" {
                envelope = key
                schema = candidate
                break
            }
        }
        if let item = resolve(schema["items"]) { schema = item }
        var budget = 10000
        let fields = try properties(schema, budget: &budget)
        let columns = Dictionary(fields.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last }).values.sorted { $0.name < $1.name }
        let query = Set(parameters.filter { $0.location == "query" }.map(\.name))
        let paging: Endpoint.Paging
        if query.contains("cursor") { paging = .cursor }
        else if query.contains("offset") && query.contains("limit") { paging = .offset }
        else if query.contains("page") && query.contains("pageSize") { paging = .page }
        else if outer?["next"] != nil || outer?["@odata.nextLink"] != nil { paging = .link }
        else { paging = .none }
        return Endpoint(path: op.path, server: server, tag: op.value["tags"]?.arrayValue.first?.string,
                        operationID: op.value["operationId"]?.string, parameters: parameters.sorted { $0.id < $1.id },
                        columns: columns, envelope: envelope, paging: paging)
    }
}

extension OpenAPISync {
    public struct Changes: Sendable {
        public let added: [OpenAPIEndpoint]
        public let removed: [OpenAPIEndpoint]
        public let modified: [OpenAPIEndpoint]
    }

    public static func changes(from old: [OpenAPIEndpoint], to new: [OpenAPIEndpoint]) -> Changes {
        let previous = Dictionary(old.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let plan = reconcile(local: previous.mapValues(\.key),
                             remembered: old.map { Binding($0.key, $0.key) },
                             fresh: new.map { Binding($0.key, $0.key) })
        return Changes(added: plan.added.map { new[$0] },
                       removed: plan.gone.compactMap { previous[$0.key] },
                       modified: new.filter { item in previous[item.key].map { $0 != item } ?? false })
    }
}
