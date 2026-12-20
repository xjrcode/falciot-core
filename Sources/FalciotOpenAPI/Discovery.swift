import Foundation

extension OpenAPIParser {
    public struct Operation: Sendable {
        public let path: String
        public let method: String
        public let value: JSONValue
        public let parameters: [JSONValue]
        public let servers: JSONValue?
        public var key: String { method + " " + path }
    }

    /// Keep source order, including for Vola's tag folders and generated examples.
    public static func operations(_ doc: inout Doc, limit: Int) -> [Operation] {
        var result: [Operation] = []
        for path in doc.root["paths"]?.objectPairs ?? [] {
            guard let item = doc.resolve(path.value) else { continue }
            for field in item.objectPairs where methods.contains(field.key.lowercased()) {
                guard result.count < limit else { return result }
                guard case .object = field.value else { continue }
                result.append(Operation(path: path.key, method: field.key.uppercased(), value: field.value,
                                        parameters: parameters(item, field.value, &doc),
                                        servers: field.value["servers"] ?? item["servers"]))
            }
        }
        return result
    }

    public static func securitySchemes(_ root: JSONValue) -> JSONValue? {
        root["swagger"] != nil ? root["securityDefinitions"] : root["components"]?["securitySchemes"]
    }
}
