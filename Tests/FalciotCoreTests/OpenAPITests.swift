import Foundation
import FalciotOpenAPI
import Testing

private func catalog(_ text: String) throws -> [OpenAPIEndpoint] {
    try OpenAPIParser.catalog(Data(text.utf8), url: URL(string: "https://example.test/docs/api.yaml")!)
}

@Test func discoverOpenAPI() throws {
    let source = """
    openapi: 3.1.0
    servers: [{url: /v1}]
    paths:
      /orders/{id}/lines:
        parameters:
          - {name: id, in: path, required: true, schema: {type: string}}
        get:
          parameters:
            - {name: id, in: path, required: true, schema: {type: integer}}
            - {name: limit, in: query}
            - {name: offset, in: query}
          responses:
            '200':
              content:
                application/json:
                  schema:
                    properties:
                      items:
                        type: array
                        items: {$ref: '#/components/schemas/Line'}
        delete: {}
    components:
      schemas:
        Line:
          allOf:
            - properties:
                quantity: {type: number}
                secret: {type: string, writeOnly: true}
              required: [quantity]
    """
    let endpoints = try catalog(source)
    #expect(endpoints.count == 1)
    let item = try #require(endpoints.first)
    #expect(item.server == "https://example.test/v1")
    #expect(item.parameters.count == 3)
    #expect(item.parameters.first?.type == "integer")
    #expect(item.columns.map(\.name) == ["quantity"])
    #expect(item.columns.first?.required == true)
    #expect(item.envelope == "items")
    #expect(item.paging == .offset)
    for (a, b) in [("number", "string"), ("integer", "string"), ("limit", "take"), ("quantity", "total")] {
        let changed = try catalog(source.replacingOccurrences(of: a, with: b))
        #expect(OpenAPISync.changes(from: endpoints, to: changed).modified.count == 1)
    }
}

@Test func swaggerCatalog() throws {
    let source = ##"{"swagger":"2.0","host":"example.test","basePath":"/v2","paths":{"/customers":{"get":{"responses":{"200":{"schema":{"type":"array","items":{"$ref":"#/definitions/Customer"}}}}}},"/orders":{"post":{}}},"definitions":{"Customer":{"properties":{"id":{"type":"integer"}}}}}"##
    let rows = try catalog(source)
    #expect(rows.first?.columns.first?.type == "integer")
    #expect(rows.first?.server == "https://example.test/v2")
    #expect(OpenAPISync.changes(from: [], to: rows).added.count == 1)
    #expect(OpenAPISync.changes(from: rows, to: []).removed == rows)
    #expect(throws: DocumentError.self) { try catalog("openapi: 3.0.0") }
    #expect(throws: DocumentError.self) { try catalog(source.replacingOccurrences(of: "#/definitions/Customer", with: "#/missing")) }
}

@Test func reconcileOperations() {
    let plan = OpenAPISync.reconcile(local: ["a": "changed", "b": "gone", "c": "manual"],
                                    remembered: [.init("old", "a"), .init("gone", "b"), .init("deleted", nil)],
                                    fresh: [.init("old", "1"), .init("manual", "2"), .init("deleted", "3"), .init("new", "4")])
    #expect(plan.added == [3])
    #expect(plan.gone == [.init("gone", "b")])
    #expect(plan.operations.map(\.id) == [nil, nil, nil, "4", "b"])
}

@Test func nestGateway() throws {
    let source = URL(string: "https://example.test/tenant/api/docs-json")!
    func server(_ paths: String, _ servers: String, at url: URL = source) throws -> String? {
        let data = Data(#"{"openapi":"3.0.0","servers":\#(servers),"paths":{"\#(paths)":{"get":{}}}}"#.utf8)
        return try OpenAPIParser.catalog(data, url: url).first?.server
    }
    #expect(try server("/api/v1/items", "[]") == "https://example.test/tenant")
    #expect(try server("/api/v1/items", #"[{"url":"/custom"}]"#) == "https://example.test/custom")
    #expect(try server("/tenant/api/v1/items", "[]") == "https://example.test")
    #expect(try server("/api/v1/items", "[]", at: URL(string: "https://example.test/api/docs-json")!) == "https://example.test")
    // A route outside NestJS's global prefix (a health check) does not stop the inference.
    let mixed = Data(#"{"openapi":"3.0.0","servers":[],"paths":{"/health":{"get":{}},"/api/v1/items":{"get":{}}}}"#.utf8)
    #expect(try OpenAPIParser.catalog(mixed, url: source).first?.server == "https://example.test/tenant")
    // An empty server list from a file: nothing to resolve against.
    #expect(OpenAPIParser.servers(.object([KeyVal(key: "servers", value: .array([]))]), swagger2: false).isEmpty)
}
