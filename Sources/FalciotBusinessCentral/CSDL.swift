import Foundation

/// The catalog read from a family's `$metadata` (CSDL XML), read with Foundation's `XMLParser`: entity types
/// (properties, navigation properties, keys), enum types, actions and the entity container's entity sets and action
/// imports. Type names are kept qualified (`Namespace.Name`), a schema's alias resolved.
public struct CSDL: Equatable, Sendable {
    public init() {}

    public struct Property: Equatable, Sendable {
        public let name: String
        public let type: String
        public internal(set) var computed: Bool

        public init(name: String, type: String, computed: Bool = false) {
            self.name = name
            self.type = type
            self.computed = computed
        }
    }
    public struct Navigation: Equatable, Sendable {
        /// `ReferentialConstraint`: a property of the entity (`property`) holds the value of the target's
        /// `referencedProperty` (a foreign key).
        public struct Constraint: Equatable, Sendable {
            public let property: String
            public let referencedProperty: String
            public init(property: String, referencedProperty: String) { self.property = property; self.referencedProperty = referencedProperty }
        }
        public let name: String
        public let type: String
        public let containsTarget: Bool
        public internal(set) var constraints: [Constraint] = []
        /// A single entity (not `Collection(…)`).
        public var isSingle: Bool { !type.hasPrefix("Collection(") }
    }
    public struct EntityType: Equatable, Sendable {
        public internal(set) var name: String
        public internal(set) var namespace: String
        public internal(set) var key: [String] = []
        public internal(set) var properties: [Property] = []
        public internal(set) var navigation: [Navigation] = []
        public init(name: String, namespace: String, properties: [Property] = []) {
            self.name = name
            self.namespace = namespace
            self.properties = properties
        }

        public var qualifiedName: String { namespace + "." + name }
    }
    public struct Parameter: Equatable, Sendable {
        public let name: String
        public let type: String
    }
    public struct Action: Equatable, Sendable {
        public internal(set) var name: String
        public internal(set) var namespace: String
        public internal(set) var isBound: Bool
        public internal(set) var parameters: [Parameter] = []
        public internal(set) var returnType: String?
        public var qualifiedName: String { namespace + "." + name }
    }
    public struct EntitySet: Equatable, Sendable {
        public let name: String
        public let entityType: String
    }
    public struct ActionImport: Equatable, Sendable {
        public let name: String
        public let action: String
    }

    public internal(set) var entityTypes: [String: EntityType] = [:]
    public internal(set) var enumTypes: [String: [String]] = [:]
    public internal(set) var complexTypes: Set<String> = []
    public internal(set) var actions: [Action] = []
    public internal(set) var entitySets: [EntitySet] = []
    public internal(set) var actionImports: [ActionImport] = []

    /// Key types written bare in a URL.
    public static func isBareKeyType(_ type: String) -> Bool {
        ["Edm.Guid", "Edm.Int16", "Edm.Int32", "Edm.Int64", "Edm.Byte", "Edm.SByte", "Edm.Decimal", "Edm.Double", "Edm.Single"].contains(type)
    }

    /// `Collection(NS.X)` → `NS.X`.
    public static func elementType(_ t: String) -> String {
        guard t.hasPrefix("Collection("), t.hasSuffix(")") else { return t }
        return String(t.dropFirst("Collection(".count).dropLast())
    }

    public func entityType(_ name: String) -> EntityType? { entityTypes[CSDL.elementType(name)] }

    /// An addressable resource: an entity set, or (web services) one of the company's pages and queries.
    public struct Target: Hashable, Sendable {
        /// The URL segment.
        public internal(set) var name: String
        /// Its entity type, qualified.
        public internal(set) var type: String
        /// Under the company segment (every target but the APIs' own `companies`).
        public internal(set) var scoped: Bool
    }

    // Built once after alias resolution. Keep the first overload and preserve declaration order.
    private var byAction: [String: Int] = [:]
    private var bindings: [String: [Action]] = [:]
    private var apiTargets: [Target] = []
    private var webTargets: [Target] = []
    private var bySet: [String: Int] = [:]

    fileprivate mutating func indexCatalog() {
        for (i, action) in actions.enumerated() {
            if byAction[action.qualifiedName] == nil { byAction[action.qualifiedName] = i }
            if action.isBound, let arg = action.parameters.first {
                bindings[CSDL.elementType(arg.type), default: []].append(action)
            }
        }
        for (i, set) in entitySets.enumerated() where bySet[set.name] == nil { bySet[set.name] = i }
        apiTargets = makeTargets(webServices: false)
        webTargets = makeTargets(webServices: true)
    }

    public func entitySet(_ name: String) -> EntitySet? { bySet[name].map { entitySets[$0] } }

    /// The targets of a family: the APIs' entity sets (all under the company but `companies` itself); in the web
    /// services, the containment navigation properties of the `Company` entity set's type (the published pages and
    /// queries), or, without one, the entity sets but `Company`.
    public func targets(webServices: Bool) -> [Target] {
        webServices ? webTargets : apiTargets
    }

    private func makeTargets(webServices: Bool) -> [Target] {
        if webServices, let company = entitySets.first(where: { $0.name == "Company" }), let t = entityType(company.entityType) {
            return t.navigation.filter(\.containsTarget).map { Target(name: $0.name, type: CSDL.elementType($0.type), scoped: true) }
        }
        return entitySets.filter { !(webServices && $0.name == "Company") }
            .map { Target(name: $0.name, type: $0.entityType, scoped: webServices || $0.name != "companies") }
    }

    /// Actions bound to an entity type (or to a collection of it).
    public func boundActions(_ type: String) -> [Action] {
        bindings[type] ?? []
    }

    /// Whether the action is bound to a collection (called without a key).
    public static func bindsCollection(_ a: Action) -> Bool { a.parameters.first?.type.hasPrefix("Collection(") == true }

    public func action(_ qualified: String) -> Action? { byAction[qualified].map { actions[$0] } }

    /// The properties a body may carry: not computed nor read only, not a stream, and not a GUID key (the system id the
    /// server gives).
    public func writable(_ t: EntityType) -> [Property] {
        t.properties.filter { p in
            !p.computed && p.type != "Edm.Stream" && !(t.key.contains(p.name) && p.type == "Edm.Guid")
        }
    }

    // MARK: parsing

    public static func parse(_ data: Data) -> CSDL? {
        let reader = CSDLReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        guard parser.parse(), reader.sawSchema else { return nil }
        return reader.result()
    }
}

/// The `XMLParser` delegate behind `CSDL.parse`: one pass, element by element (prefixes dropped: `edmx:Edmx` → `Edmx`).
private final class CSDLReader: NSObject, XMLParserDelegate {
    var sawSchema = false
    private var namespace = ""
    private var aliases: [String: String] = [:]
    private var types: [CSDL.EntityType] = []
    private var enums: [(String, [String])] = []
    private var complex: [String] = []
    private var actions: [CSDL.Action] = []
    private var sets: [CSDL.EntitySet] = []
    private var imports: [CSDL.ActionImport] = []
    private var stack: [String] = []
    private var annotationTerm: String?
    private var text = ""

    private static func local(_ name: String) -> String {
        guard let colon = name.lastIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
                attributes a: [String: String] = [:]) {
        let el = Self.local(elementName)
        let parent = stack.last ?? ""
        stack.append(el)
        text = ""
        switch el {
        case "Schema":
            sawSchema = true
            namespace = a["Namespace"] ?? ""
            if let alias = a["Alias"], !alias.isEmpty { aliases[alias] = namespace }
        case "EntityType":
            types.append(CSDL.EntityType(name: a["Name"] ?? "", namespace: namespace))
        case "ComplexType":
            complex.append(namespace + "." + (a["Name"] ?? ""))
        case "EnumType":
            enums.append((namespace + "." + (a["Name"] ?? ""), []))
        case "Member" where parent == "EnumType":
            if !enums.isEmpty { enums[enums.count - 1].1.append(a["Name"] ?? "") }
        case "PropertyRef" where stack.dropLast().last == "Key":
            if !types.isEmpty { types[types.count - 1].key.append(a["Name"] ?? "") }
        case "Property" where parent == "EntityType":
            if !types.isEmpty { types[types.count - 1].properties.append(CSDL.Property(name: a["Name"] ?? "", type: a["Type"] ?? "Edm.String")) }
        case "NavigationProperty" where parent == "EntityType":
            let nav = CSDL.Navigation(name: a["Name"] ?? "", type: a["Type"] ?? "", containsTarget: a["ContainsTarget"]?.lowercased() == "true")
            if !types.isEmpty { types[types.count - 1].navigation.append(nav) }
        case "ReferentialConstraint" where parent == "NavigationProperty":
            if !types.isEmpty, !types[types.count - 1].navigation.isEmpty, let p = a["Property"], let r = a["ReferencedProperty"] {
                let t = types.count - 1, n = types[t].navigation.count - 1
                types[t].navigation[n].constraints.append(CSDL.Navigation.Constraint(property: p, referencedProperty: r))
            }
        case "Action":
            actions.append(CSDL.Action(name: a["Name"] ?? "", namespace: namespace, isBound: a["IsBound"]?.lowercased() == "true"))
        case "Parameter" where parent == "Action":
            if !actions.isEmpty { actions[actions.count - 1].parameters.append(CSDL.Parameter(name: a["Name"] ?? "", type: a["Type"] ?? "")) }
        case "ReturnType" where parent == "Action":
            if !actions.isEmpty { actions[actions.count - 1].returnType = a["Type"] }
        case "EntitySet" where parent == "EntityContainer":
            sets.append(CSDL.EntitySet(name: a["Name"] ?? "", entityType: a["EntityType"] ?? ""))
        case "ActionImport" where parent == "EntityContainer":
            imports.append(CSDL.ActionImport(name: a["Name"] ?? "", action: a["Action"] ?? ""))
        case "Annotation" where parent == "Property" && stack.dropLast(2).last == "EntityType":
            let term = a["Term"] ?? ""
            annotationTerm = term
            if readOnly(term: term, bool: a["Bool"], member: a["EnumMember"]) { markComputed() }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let el = Self.local(elementName)
        // `<Annotation Term="…Permissions"><EnumMember>…/Read</EnumMember></Annotation>`
        if el == "EnumMember", let term = annotationTerm, readOnly(term: term, bool: nil, member: text) { markComputed() }
        if el == "Annotation" { annotationTerm = nil }
        if !stack.isEmpty { stack.removeLast() }
        text = ""
    }

    /// `Core.Computed` (true, or with no value), or `Core.Permissions` that only reads.
    private func readOnly(term: String, bool: String?, member: String?) -> Bool {
        if term.hasSuffix("Computed") { return bool?.lowercased() != "false" }
        if term.hasSuffix("Permissions"), let m = member?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
            return m.hasSuffix("/Read") || m.hasSuffix("Permission'Read'") || m == "Read"
        }
        return false
    }

    private func markComputed() {
        guard !types.isEmpty, !types[types.count - 1].properties.isEmpty else { return }
        let t = types.count - 1
        types[t].properties[types[t].properties.count - 1].computed = true
    }

    /// `Alias.Name` → `Namespace.Name`, also inside `Collection(…)`.
    private func resolve(_ name: String) -> String {
        guard name.hasPrefix("Collection(") else { return resolveName(name) }
        let element = CSDL.elementType(name)
        if element != name { return "Collection(" + resolveName(element) + ")" }
        return resolveName(name)
    }

    private func resolveName(_ name: String) -> String {
        guard !aliases.isEmpty, let dot = name.lastIndex(of: ".") else { return name }
        let prefix = String(name[..<dot])
        guard let ns = aliases[prefix] else { return name }
        return ns + name[dot...]
    }

    // A collection holds one non-collection type. Never recurse on untrusted type expressions.
    private func validType(_ name: String) -> Bool {
        let element = CSDL.elementType(name)
        return !element.isEmpty && !element.utf8.contains(where: { $0 == 40 || $0 == 41 })
    }

    func result() -> CSDL? {
        var c = CSDL()
        for var t in types {
            guard !t.name.isEmpty, c.entityTypes[t.qualifiedName] == nil else { return nil }
            var fields = Set<String>()
            for p in t.properties {
                guard !p.name.isEmpty, fields.insert(p.name).inserted, validType(p.type) else { return nil }
            }
            for n in t.navigation {
                guard !n.name.isEmpty, fields.insert(n.name).inserted, validType(n.type) else { return nil }
            }
            t.properties = t.properties.map { CSDL.Property(name: $0.name, type: resolve($0.type), computed: $0.computed) }
            t.navigation = t.navigation.map {
                var n = CSDL.Navigation(name: $0.name, type: resolve($0.type), containsTarget: $0.containsTarget)
                n.constraints = $0.constraints
                return n
            }
            c.entityTypes[t.qualifiedName] = t
        }
        for (name, members) in enums { c.enumTypes[name] = members }
        c.complexTypes = Set(complex)
        for action in actions {
            guard !action.name.isEmpty, action.parameters.allSatisfy({ validType($0.type) }),
                  action.returnType.map(validType) ?? true else { return nil }
        }
        guard sets.allSatisfy({ !$0.name.isEmpty && validType($0.entityType) }) else { return nil }
        c.actions = actions.map { a in
            var out = a
            out.parameters = a.parameters.map { CSDL.Parameter(name: $0.name, type: resolve($0.type)) }
            out.returnType = a.returnType.map(resolve)
            return out
        }
        c.entitySets = sets.map { CSDL.EntitySet(name: $0.name, entityType: resolve($0.entityType)) }
        c.actionImports = imports.map { CSDL.ActionImport(name: $0.name, action: resolve($0.action)) }
        c.indexCatalog()
        return c
    }
}
