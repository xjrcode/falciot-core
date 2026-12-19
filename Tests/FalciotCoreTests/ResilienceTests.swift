import FalciotBusinessCentral
import FalciotDates
import Foundation
import Testing

@Test @MainActor func resilience() throws {
    func check(_ ok: Bool, _ label: String) {
        print((ok ? "OK   " : "FAIL ") + label)
        #expect(ok, "\(label)")
    }
    let dates = ["2023-02-29", "2024-04-31", "0000-01-01", "2026-01-01T24:00",
                 "2026-01-01T12:60", "2026-01-01T12:00:00.Z", "2026-01-01T12:00+02:", "2026-01-01T12:00-03:60"]
    for date in dates { check(DateHint.parse(date) == nil, "invalid date \(date)") }
    let fragments = [
        "<EntityType/>", "<EntityType Name='A'/><EntityType Name='A'/>",
        "<EntityType Name='A'><Property Type='Edm.String'/></EntityType>",
        "<EntityType Name='A'><NavigationProperty Name='x' Type='Collection()'/></EntityType>",
        "<EntityContainer Name='C'><EntitySet Name='s'/></EntityContainer>",
        "<Action Name='a'><Parameter Name='p' Type='Collection(Collection(D.Item))'/></Action>",
        "<EntityType Name='A'><Property Name='x' Type='Edm.String'/><Property Name='x' Type='Edm.Int32'/></EntityType>",
        "<EntityType Name='A'>"
    ]
    for (i, body) in fragments.enumerated() {
        let xml = "<Schema Namespace='D'>" + body + "</Schema>"
        check(CSDL.parse(Data(xml.utf8)) == nil, "invalid metadata \(i + 1)")
    }
    let pages = [
        #"{}"#, #"{"value":{}}"#, #"{"value":[{},null]}"#, #"{"value":[42]}"#,
        #"{"value":[],"@odata.count":-1}"#, #"{"value":[],"@odata.count":true}"#,
        #"{"value":[],"@odata.count":1.25}"#, #"{"value":[],"@odata.count":9223372036854775808}"#,
        #"{"value":[],"@odata.nextLink":42}"#, #"{"value":[],"error":{"message":"failed"}}"#
    ]
    for (i, body) in pages.enumerated() {
        check(OData.page(Data(body.utf8)) == nil, "invalid page \(i + 1)")
    }
    let url = try #require(URL(string: "https://example.test/items"))
    for link in ["https://other.test/items", "/items", "?page=2#fragment", "https://user@example.test/"] {
        do {
            _ = try OData.nextPage(link: link, replyURL: url, first: url, seen: [url], maxPages: 10)
            check(false, "invalid next link \(link)")
        } catch is OData.PagingError { check(true, "invalid next link \(link)") }
    }
}

@Test func catalogLookup() throws {
    let bad = "<Schema Namespace='D'><EntityType Name='A'><Property Name='x' Type='Collection(D.X'/></EntityType></Schema>"
    #expect(CSDL.parse(Data(bad.utf8)) == nil)
    let xml = """
    <Schema Namespace="D" Alias="X">
      <EntityType Name="T"/>
      <EntityContainer Name="C"><EntitySet Name="items" EntityType="X.T"/></EntityContainer>
      <Action Name="run" IsBound="true"><Parameter Name="item" Type="X.T"/></Action>
      <Action Name="run" IsBound="true"><Parameter Name="items" Type="Collection(X.T)"/></Action>
    </Schema>
    """
    let c = try #require(CSDL.parse(Data(xml.utf8)))
    #expect(c.entitySet("items")?.entityType == "D.T")
    #expect(c.action("D.run")?.parameters.first?.name == "item")
    #expect(c.boundActions("D.T").map(CSDL.bindsCollection) == [false, true])
    #expect(c.targets(webServices: false).map(\.name) == ["items"])
    #expect(OData.page(Data(#"{"value":[{}],"@odata.count":"42"}"#.utf8))?.count == 42)
}

@Test @MainActor func changedRegion() throws {
    let a = try #require(TimeZone(identifier: "Europe/Madrid"))
    let b = try #require(TimeZone(identifier: "America/New_York"))
    let first = DateHint.lines(0, zone: a, locale: Locale(identifier: "ca_ES"))
    let other = DateHint.lines(0, zone: b, locale: Locale(identifier: "en_US"))
    #expect(first.local != other.local)
    #expect(first.local == DateHint.lines(0, zone: a, locale: Locale(identifier: "ca_ES")).local)
}
