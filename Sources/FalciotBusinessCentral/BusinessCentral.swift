import Foundation

public enum BusinessCentral {
    /// The three URL families of an environment, which are not interchangeable: the standard API (one of its versions,
    /// `v2.0`), an extension's API (`publisher/group/version`) and the OData V4 web services.
    public enum Family: Hashable, Sendable {
        case standard(String)
        case custom(String)
        case webServices

        /// The path after the root: `api/v2.0`, `api/acme/books/v1.0`, `ODataV4`.
        public var path: String {
            switch self {
            case .standard(let v): return "api/" + v
            case .custom(let route): return "api/" + route
            case .webServices: return "ODataV4"
            }
        }
        public var isWebServices: Bool { self == .webServices }
    }

    /// The families the environment's routes give: the standard API's versions (routes without a `/`, `v2.0` when none is
    /// known), the extensions' routes, then the web services.
    public static func families(routes: [String]?) -> [Family] {
        let list = routes ?? []
        var versions = list.filter { !$0.contains("/") }
        if !versions.contains("v2.0") { versions.insert("v2.0", at: 0) }
        let custom = list.filter { $0.contains("/") }
        return versions.map { Family.standard($0) } + custom.map { Family.custom($0) } + [.webServices]
    }

    /// A company name as an OData string key inside a URL path: `'` doubled, then `%`, `/`, `?`, `#` and `\`
    /// percent-encoded (spaces and the rest are encoded by the sending path, as in any URL).
    public static func companyKey(_ name: String) -> String {
        var out = ""
        for ch in name.replacingOccurrences(of: "'", with: "''") {
            switch ch {
            case "%": out += "%25"
            case "/": out += "%2F"
            case "?": out += "%3F"
            case "#": out += "%23"
            case "\\": out += "%5C"
            default: out.append(ch)
            }
        }
        return out
    }

    /// A key value as OData writes it: GUIDs and numbers bare, text (anything else) in single quotes with `'` doubled.
    public static func formatKey(_ value: String, type: String) -> String {
        let t = value.trimmingCharacters(in: .whitespaces)
        if CSDL.isBareKeyType(type) { return t }
        return "'" + t.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// The key segment: `(value)` for one key, `(a=1,b='x')` for several.
    public static func keySegment(_ keys: [(name: String, type: String, value: String)]) -> String {
        if keys.count == 1 { return "(" + formatKey(keys[0].value, type: keys[0].type) + ")" }
        return "(" + keys.map { $0.name + "=" + formatKey($0.value, type: $0.type) }.joined(separator: ",") + ")"
    }
}
