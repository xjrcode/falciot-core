import FalciotBusinessCentral
import FalciotDates
import Foundation
import Testing

@Test @MainActor func datesAndTimestamps() throws {
    let epoch = try #require(DateHint.parse("1970-01-01T02:00:00+02:00"))
    #expect(epoch == DateHint.Moment(ms: 0, zoned: true))
    let day = try #require(DateHint.parse("2024-02-29"))
    #expect(day.dayOnly && !day.zoned)
    #expect(DateHint.parse("2023-02-29") == nil)
    let lines = DateHint.lines(-1)
    #expect(lines.seconds == "-1")
    #expect(lines.milliseconds == "-1")
    #expect(DateHint.seconds(.min) == -9223372036854776)
}

@Test func apiCatalog() throws {
    let xml = """
    <Schema Namespace="Demo" Alias="D">
      <EntityType Name="customer">
        <Key><PropertyRef Name="id"/></Key>
        <Property Name="id" Type="Edm.Guid"/>
        <Property Name="name" Type="Edm.String"/>
      </EntityType>
      <EntityContainer Name="API">
        <EntitySet Name="companies" EntityType="D.company"/>
        <EntitySet Name="customers" EntityType="D.customer"/>
      </EntityContainer>
    </Schema>
    """
    let catalog = try #require(CSDL.parse(Data(xml.utf8)))
    let tables = catalog.targets(webServices: false)
    #expect(tables.map(\.name) == ["companies", "customers"])
    #expect(tables.map(\.scoped) == [false, true])
    let customer = try #require(catalog.entityType("Demo.customer"))
    #expect(tables.last?.type == customer.qualifiedName)
    #expect(customer.key == ["id"])
    #expect(catalog.writable(customer).map(\.name) == ["name"])
    #expect(CSDL.parse(Data("<html/>".utf8)) == nil)
}

@Test func webServiceCatalog() throws {
    let xml = """
    <Schema Namespace="Demo">
      <EntityType Name="company">
        <NavigationProperty Name="Orders" Type="Collection(Demo.order)" ContainsTarget="true"/>
        <NavigationProperty Name="address" Type="Demo.address"/>
      </EntityType>
      <EntityContainer Name="Web">
        <EntitySet Name="Company" EntityType="Demo.company"/>
      </EntityContainer>
    </Schema>
    """
    let catalog = try #require(CSDL.parse(Data(xml.utf8)))
    let tables = catalog.targets(webServices: true)
    #expect(tables.map(\.name) == ["Orders"])
    #expect(tables.first?.type == "Demo.order")
    #expect(tables.first?.scoped == true)
}

@Test func routesAndKeys() {
    let families = BusinessCentral.families(routes: ["acme/books/v1.0"])
    #expect(families.map(\.path) == ["api/v2.0", "api/acme/books/v1.0", "ODataV4"])
    #expect(BusinessCentral.companyKey("O'Neil/West") == "O''Neil%2FWest")
    let key = BusinessCentral.keySegment([("name", "Edm.String", "O'Neil"), ("line", "Edm.Int32", "10")])
    #expect(key == "(name='O''Neil',line=10)")
}
