import Foundation

/// What both apps need to read an OData V4 service page by page: the query options of a read, the literals of a
/// `$filter`, and the rules for following `@odata.nextLink`.
///
/// Business Central (like Microsoft's other OData services) pages on the server: a reply holds up to a page of
/// `value` and, while more remain, an `@odata.nextLink` to the next page. Paging by hand with `$skip` and `$top` is
/// discouraged (each page reads again what it skips, and rows inserted meanwhile shift the pages), so a client asks
/// for the page size it wants (`Prefer: odata.maxpagesize=n`) and follows the links it is given.
public enum OData {
    /// The header that asks the server for pages of `size` rows.
    public static func preferMaxPageSize(_ size: Int) -> (name: String, value: String) {
        ("Prefer", "odata.maxpagesize=\(max(1, size))")
    }

    /// One `$orderby` item.
    public struct Order: Equatable, Sendable {
        public var name: String
        public var descending: Bool
        public init(_ name: String, descending: Bool = false) { self.name = name; self.descending = descending }
    }

    /// The query options of a read. Empty or nil options are left out.
    public struct Query: Equatable, Sendable {
        public var select: [String]
        public var filter: String?
        public var orderBy: [Order]
        public var expand: [String]
        public var top: Int?
        public var count: Bool

        public init(select: [String] = [], filter: String? = nil, orderBy: [Order] = [], expand: [String] = [],
                    top: Int? = nil, count: Bool = false) {
            self.select = select; self.filter = filter; self.orderBy = orderBy; self.expand = expand
            self.top = top; self.count = count
        }

        /// The options as a query string (without the `?`), each value percent-encoded for a URL's query.
        public var queryString: String {
            var parts: [String] = []
            func add(_ name: String, _ value: String) { parts.append(name + "=" + OData.encodeQueryValue(value)) }
            if !select.isEmpty { add("$select", select.joined(separator: ",")) }
            if let f = filter?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty { add("$filter", f) }
            if !orderBy.isEmpty { add("$orderby", orderBy.map { $0.name + ($0.descending ? " desc" : " asc") }.joined(separator: ",")) }
            if !expand.isEmpty { add("$expand", expand.joined(separator: ",")) }
            if let top { add("$top", String(max(0, top))) }
            if count { add("$count", "true") }
            return parts.joined(separator: "&")
        }
    }

    /// A value percent-encoded for a URL's query: everything but unreserved characters and the few OData keeps
    /// readable (`$`, `,`, `(`, `)`, `'`, `:` and `/`). A space is `%20`, never `+`.
    public static func encodeQueryValue(_ s: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~$,()':/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// A literal in a `$filter` for a property of `type` (an Edm type name): text in single quotes with `'` doubled;
    /// GUIDs, numbers, dates and times bare when they look like one; booleans `true`/`false`; `nil` is `null`.
    public static func literal(_ value: String?, type: String) -> String {
        guard let value else { return "null" }
        let t = CSDL.elementType(type)
        let v = value.trimmingCharacters(in: .whitespaces)
        switch t {
        case "Edm.Boolean":
            switch v.lowercased() {
            case "true", "1": return "true"
            case "false", "0": return "false"
            default: return quoted(value)
            }
        case "Edm.Guid":
            let hex = v.filter { $0 != "-" }
            return hex.count == 32 && hex.allSatisfy(\.isHexDigit) && v.count == 36 ? v : quoted(value)
        case "Edm.Int16", "Edm.Int32", "Edm.Int64", "Edm.Byte", "Edm.SByte", "Edm.Decimal", "Edm.Double", "Edm.Single":
            return Double(v) != nil && !v.contains(where: { $0.isLetter && $0 != "e" && $0 != "E" }) ? v : quoted(value)
        case "Edm.Date", "Edm.DateTimeOffset", "Edm.TimeOfDay":
            // A value that is not one of these (letters, quotes, spaces) goes in quotes: the server refuses it as a
            // mismatch instead of reading it as more of the expression.
            return !v.isEmpty && v.allSatisfy({ $0.isNumber || "-+.:TZ".contains($0) }) ? v : quoted(value)
        default:
            return quoted(value)
        }
    }

    /// Text in single quotes with `'` doubled.
    public static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }

    /// Where a request goes: scheme, host and port. A next link must keep it, or the credentials of the first request
    /// would go to another server.
    public struct Origin: Equatable, Sendable {
        public let scheme: String, host: String, port: Int
        public init?(_ url: URL?) {
            guard let u = url, let s = u.scheme?.lowercased(), let h = u.host?.lowercased() else { return nil }
            scheme = s; host = h; port = u.port ?? (s == "https" ? 443 : s == "http" ? 80 : -1)
        }
    }

    public enum PagingError: Error, Equatable, Sendable {
        /// Not a URL, another server, with a user or password, or a fragment.
        case invalidLink
        /// A page already read: following it would never end.
        case repeatedLink
        /// More pages than the client accepts.
        case tooManyPages
    }

    /// The next page's URL from a reply's `@odata.nextLink` (resolved against the URL that reply came from), or
    /// nil when there is none. Throws when the link may not be followed: a malformed link, another origin than the
    /// first request's, credentials or a fragment in it, a page already read, or `maxPages` pages read already.
    public static func nextPage(link: String?, replyURL: URL, first: URL, seen: Set<URL>, maxPages: Int) throws -> URL? {
        guard let link, !link.isEmpty else { return nil }
        guard seen.count < maxPages else { throw PagingError.tooManyPages }
        guard let next = URL(string: link, relativeTo: replyURL)?.absoluteURL,
              next.user == nil, next.password == nil, next.fragment == nil,
              let origin = Origin(first), Origin(next) == origin else { throw PagingError.invalidLink }
        guard !seen.contains(next) else { throw PagingError.repeatedLink }
        return next
    }

    /// One page of a collection reply: its rows (each a JSON object as `JSONSerialization` reads it), the next link
    /// and the `@odata.count`, if any.
    public struct Page {
        public let rows: [[String: Any]]
        public let nextLink: String?
        public let count: Int?
    }

    /// Reads a collection reply (`{"value": [...], "@odata.nextLink": "...", "@odata.count": n}`). Nil when the body
    /// is not one.
    public static func page(_ body: Data) -> Page? {
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              obj["error"] == nil, let rows = obj["value"] as? [[String: Any]] else { return nil }
        var count: Int?
        if let raw = obj["@odata.count"] {
            if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                count = Int(exactly: number)
            } else if let text = raw as? String {
                // IEEE754Compatible servers may send an Int64 as a string.
                count = Int(text)
            }
            guard let count, count >= 0 else { return nil }
        }
        let next = obj["@odata.nextLink"]
        guard next == nil || next is String || next is NSNull else { return nil }
        return Page(rows: rows, nextLink: next as? String, count: count)
    }
}

