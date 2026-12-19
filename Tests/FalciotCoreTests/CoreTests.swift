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

@Test func odataQueryAndLiterals() {
    var q = OData.Query(select: ["number", "displayName"], filter: "displayName eq 'A & B'",
                        orderBy: [OData.Order("number", descending: true)], top: 5)
    #expect(q.queryString == "$select=number,displayName&$filter=displayName%20eq%20'A%20%26%20B'&$orderby=number%20desc&$top=5")
    q = OData.Query()
    #expect(q.queryString.isEmpty)
    #expect(OData.literal("O'Brien", type: "Edm.String") == "'O''Brien'")
    #expect(OData.literal(nil, type: "Edm.String") == "null")
    #expect(OData.literal("12.5", type: "Edm.Decimal") == "12.5")
    #expect(OData.literal("12 or 1 eq 1", type: "Edm.Int32") == "'12 or 1 eq 1'")
    #expect(OData.literal("2024-05-01", type: "Edm.Date") == "2024-05-01")
    #expect(OData.literal("00000000-0000-0000-0000-000000000001", type: "Edm.Guid") == "00000000-0000-0000-0000-000000000001")
    #expect(OData.literal("x) or (1 eq 1", type: "Edm.Guid") == "'x) or (1 eq 1'")
    #expect(OData.literal("TRUE", type: "Edm.Boolean") == "true")
    #expect(OData.preferMaxPageSize(0).value == "odata.maxpagesize=1")
}

@Test func odataNextLink() throws {
    let first = try #require(URL(string: "https://api.example.test/v2.0/env/api/v2.0/customers"))
    let next = try OData.nextPage(link: "https://api.example.test/v2.0/env/api/v2.0/customers?$skiptoken=abc",
                                  replyURL: first, first: first, seen: [first], maxPages: 10)
    #expect(next?.absoluteString.hasSuffix("$skiptoken=abc") == true)
    #expect(try OData.nextPage(link: nil, replyURL: first, first: first, seen: [first], maxPages: 10) == nil)
    let relative = try OData.nextPage(link: "customers?page=2", replyURL: first, first: first, seen: [first], maxPages: 10)
    #expect(relative?.host == "api.example.test")
    #expect(throws: OData.PagingError.invalidLink) {
        try OData.nextPage(link: "https://elsewhere.test/x", replyURL: first, first: first, seen: [first], maxPages: 10)
    }
    #expect(throws: OData.PagingError.invalidLink) {
        try OData.nextPage(link: "https://user:pw@api.example.test/x", replyURL: first, first: first, seen: [first], maxPages: 10)
    }
    #expect(throws: OData.PagingError.repeatedLink) {
        try OData.nextPage(link: first.absoluteString, replyURL: first, first: first, seen: [first], maxPages: 10)
    }
    #expect(throws: OData.PagingError.tooManyPages) {
        try OData.nextPage(link: "customers?page=2", replyURL: first, first: first, seen: [first], maxPages: 1)
    }
    let body = Data(#"{"@odata.count":3,"value":[{"id":1},{"id":2}],"@odata.nextLink":"x?p=2"}"#.utf8)
    let page = try #require(OData.page(body))
    #expect(page.rows.count == 2 && page.nextLink == "x?p=2" && page.count == 3)
    #expect(OData.page(Data("[]".utf8)) == nil)
}

@Test func navigationConstraints() throws {
    let xml = """
    <Schema Namespace="Demo" Alias="D">
      <EntityType Name="order">
        <Key><PropertyRef Name="id"/></Key>
        <Property Name="id" Type="Edm.Guid"/>
        <Property Name="customerId" Type="Edm.Guid"/>
        <NavigationProperty Name="customer" Type="D.customer">
          <ReferentialConstraint Property="customerId" ReferencedProperty="id"/>
        </NavigationProperty>
        <NavigationProperty Name="lines" Type="Collection(D.line)" ContainsTarget="true"/>
      </EntityType>
    </Schema>
    """
    let catalog = try #require(CSDL.parse(Data(xml.utf8)))
    let order = try #require(catalog.entityType("Demo.order"))
    #expect(order.navigation.map(\.type) == ["Demo.customer", "Collection(Demo.line)"])
    #expect(order.navigation[0].constraints == [CSDL.Navigation.Constraint(property: "customerId", referencedProperty: "id")])
    #expect(order.navigation[0].isSingle && !order.navigation[1].isSingle)
    #expect(order.navigation[1].constraints.isEmpty)
}
