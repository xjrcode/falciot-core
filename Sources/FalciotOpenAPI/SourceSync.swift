/// Reconcile by source identity. A nil local ID remembers an operation the user removed or replaced.
public enum OpenAPISync {
    public struct Binding: Sendable, Equatable {
        public let key: String
        public let id: String?
        public init(_ key: String, _ id: String?) { self.key = key; self.id = id }
    }

    public struct Plan: Sendable {
        public var added: [Int] = []
        public var gone: [Binding] = []
        public var operations: [Binding] = []
    }

    public static func reconcile(local: [String: String], remembered: [Binding], fresh: [Binding]) -> Plan {
        let keys = Set(local.values)
        let before = Dictionary(remembered.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>(), plan = Plan()
        for (index, item) in fresh.enumerated() where seen.insert(item.key).inserted {
            if let old = before[item.key] {
                let id = old.id.flatMap { local[$0] == item.key ? $0 : nil }
                plan.operations.append(Binding(item.key, id))
            } else if keys.contains(item.key) {
                plan.operations.append(Binding(item.key, nil))
            } else {
                plan.added.append(index)
                plan.operations.append(item)
            }
        }
        for item in remembered where seen.insert(item.key).inserted {
            guard let id = item.id, local[id] == item.key else { continue }
            plan.gone.append(item)
            plan.operations.append(item)
        }
        return plan
    }
}
