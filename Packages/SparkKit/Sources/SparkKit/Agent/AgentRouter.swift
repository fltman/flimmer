import Foundation

/// Finds the registered operation for a method and path.
public enum AgentRouter {
    public enum Match: Sendable, Equatable {
        case operation(AgentOperation, pathParams: [String: String])
        /// The path exists, but not with this method.
        case wrongMethod(allowed: [String])
        case notFound
    }

    /// `/api/v1/canvas/nodes/abc/` → `["api", "v1", "canvas", "nodes", "abc"]`.
    public static func segments(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    public static func match(method: String, path: String, in operations: [AgentOperation] = AgentOperations.offered()) -> Match {
        let parts = segments(path)
        var allowed: [String] = []
        for op in operations {
            guard let params = bind(op.pathSegments, to: parts) else { continue }
            if op.method.rawValue == method { return .operation(op, pathParams: params) }
            allowed.append(op.method.rawValue)
        }
        return allowed.isEmpty ? .notFound : .wrongMethod(allowed: allowed)
    }

    /// Path parameters when `parts` fits `template`; literal segments win over parameters
    /// only by registry order, so templates must not overlap (a unit test checks that).
    static func bind(_ template: [String], to parts: [String]) -> [String: String]? {
        guard template.count == parts.count else { return nil }
        var params: [String: String] = [:]
        for (t, p) in zip(template, parts) {
            if t.hasPrefix("{"), t.hasSuffix("}") {
                guard !p.isEmpty else { return nil }
                params[String(t.dropFirst().dropLast())] = p
            } else if t != p {
                return nil
            }
        }
        return params
    }

    /// Fills a template's `{param}` segments (percent-encoding the values).
    public static func path(_ template: String, _ values: [String: String]) -> String {
        "/" + segments(template).map { segment in
            guard segment.hasPrefix("{"), segment.hasSuffix("}"),
                  let value = values[String(segment.dropFirst().dropLast())] else { return segment }
            return value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? value
        }.joined(separator: "/")
    }
}
