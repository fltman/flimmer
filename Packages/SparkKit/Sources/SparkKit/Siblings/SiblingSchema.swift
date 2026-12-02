import Foundation

/// The part of JSON Schema the siblings use for `params` (the series' shared rules): `type` (one or a
/// list), `required`, `enum`, `minimum`/`maximum` (and their `exclusive` forms),
/// `properties` with `additionalProperties` (false or a schema), `items`, and the family's own
/// `x-byType`. Keywords outside that subset (`description`, `x-in`, …) are ignored, so an
/// unknown keyword never blocks a call.
///
/// A SIBLING'S PARAMS ARE CLOSED (the series' shared rules, 2026-11-16): a sibling refuses a parameter
/// name it does not know, so the check before the call does too. At the TOP level a name that
/// is not in `properties` is an issue whether or not the schema says `additionalProperties:
/// false`; the issue carries the valid names, so the model can correct itself. Left open: a
/// schema that says `additionalProperties: true` (or gives a schema for the rest), and one
/// that has no `properties` at all. `rationale` is always accepted (a string): every operation
/// offered as a tool takes it. Below the top level only what the schema itself closes is
/// closed, and a nested `type: object` without content lets anything through.
///
/// NESTED SETTINGS PER TYPE: a property with `x-byType` (Glimmer's `params` of an adjustment,
/// a filter, a layer effect) has one closed schema per value of the step's `type`. The check
/// picks the schema by the `type` beside it and holds the nested names and limits to it.
public enum SiblingSchema {
    public static let rationale = "rationale"
    public static let byType = "x-byType"

    /// Every problem with `value`, in a stable order (properties sorted by name). Empty: valid.
    /// `closedTop`: the top level is closed as a sibling's params are (see above).
    public static func validate(_ value: JSONValue, against schema: JSONValue, at field: String = "", closedTop: Bool = true) -> [SiblingSchemaIssue] {
        guard case .object = schema else { return [] }   // `true` or no schema: anything goes

        if let type = schema["type"] {
            let types: [String] = switch type {
            case .string(let t): [t]
            case .array(let list): list.compactMap(\.stringValue)
            default: []
            }
            if !types.isEmpty, !types.contains(where: { matches(value, type: $0) }) {
                return [SiblingSchemaIssue(field: field, problem: .wrongType(expected: types, got: typeName(of: value)))]
            }
        }

        var issues: [SiblingSchemaIssue] = []
        if case .array(let allowed)? = schema["enum"], !allowed.contains(value) {
            issues.append(SiblingSchemaIssue(field: field, problem: .notAllowed(allowed, got: value)))
        }

        if case .number(let n) = value {
            if let min = schema["minimum"]?.doubleValue, n < min {
                issues.append(SiblingSchemaIssue(field: field, problem: .belowMinimum(min, exclusive: false, got: n)))
            }
            if let min = schema["exclusiveMinimum"]?.doubleValue, n <= min {
                issues.append(SiblingSchemaIssue(field: field, problem: .belowMinimum(min, exclusive: true, got: n)))
            }
            if let max = schema["maximum"]?.doubleValue, n > max {
                issues.append(SiblingSchemaIssue(field: field, problem: .aboveMaximum(max, exclusive: false, got: n)))
            }
            if let max = schema["exclusiveMaximum"]?.doubleValue, n >= max {
                issues.append(SiblingSchemaIssue(field: field, problem: .aboveMaximum(max, exclusive: true, got: n)))
            }
        }

        if case .object(let dict) = value {
            if case .array(let required)? = schema["required"] {
                for name in required.compactMap(\.stringValue) where dict[name] == nil {
                    issues.append(SiblingSchemaIssue(field: join(field, name), problem: .missing))
                }
            }
            let declared: [String: JSONValue]? = if case .object(let p)? = schema["properties"] { p } else { nil }
            let properties = declared ?? [:]
            let top = field.isEmpty && closedTop
            // Closed: the schema says so, or it is a sibling's top level with `properties` and
            // nothing that opens it.
            let closed = schema["additionalProperties"] == .bool(false) || (top && declared != nil && schema["additionalProperties"] == nil)
            for (key, item) in dict.sorted(by: { $0.key < $1.key }) {
                if let sub = properties[key] {
                    issues += validate(item, against: sub, at: join(field, key), closedTop: false)
                    // The settings of this type: the one closed schema for the `type` beside them.
                    if case .object(let table)? = sub[byType], let type = dict["type"]?.stringValue, let chosen = table[type] {
                        issues += validate(item, against: chosen, at: join(field, key), closedTop: false).filter { !issues.contains($0) }
                    }
                } else if top, key == rationale {
                    if case .string = item {} else {
                        issues.append(SiblingSchemaIssue(field: key, problem: .wrongType(expected: ["string"], got: typeName(of: item))))
                    }
                } else if closed {
                    issues.append(SiblingSchemaIssue(field: join(field, key), problem: .unknownProperty(valid: properties.keys.sorted())))
                } else if let extra = schema["additionalProperties"], case .object = extra {
                    issues += validate(item, against: extra, at: join(field, key), closedTop: false)
                }
            }
        }

        if case .array(let list) = value, let items = schema["items"] {
            for (i, item) in list.enumerated() { issues += validate(item, against: items, at: "\(field)[\(i)]", closedTop: false) }
        }
        return issues
    }

    static func matches(_ value: JSONValue, type: String) -> Bool {
        switch (type, value) {
        case ("string", .string), ("number", .number), ("boolean", .bool), ("array", .array), ("object", .object), ("null", .null): true
        case ("integer", .number(let n)): n.rounded() == n
        default: false
        }
    }

    static func typeName(of value: JSONValue) -> String {
        switch value {
        case .null: "null"
        case .bool: "boolean"
        case .number: "number"
        case .string: "string"
        case .array: "array"
        case .object: "object"
        }
    }

    static func join(_ field: String, _ key: String) -> String { field.isEmpty ? key : "\(field).\(key)" }

    /// A sibling's `params` as a model is sent them: without the per-type tables (`x-byType`),
    /// at any depth. They are for the check before the call, and would double the tool list;
    /// the nested settings' names are in the property's description.
    public static func forModel(_ schema: JSONValue) -> JSONValue {
        switch schema {
        case .object(let fields): .object(fields.filter { $0.key != byType }.mapValues(forModel))
        case .array(let list): .array(list.map(forModel))
        default: schema
        }
    }
}

/// One thing wrong with a call's arguments, with a line for the model (English) and one for
/// the user (in the app's language).
public struct SiblingSchemaIssue: Sendable, Hashable {
    public enum Problem: Sendable, Hashable {
        case missing
        case wrongType(expected: [String], got: String)
        case notAllowed([JSONValue], got: JSONValue)
        case belowMinimum(Double, exclusive: Bool, got: Double)
        case aboveMaximum(Double, exclusive: Bool, got: Double)
        /// A name the operation does not take; `valid` are the names it does.
        case unknownProperty(valid: [String])
    }

    /// `delay`, `tracks[0]`; empty for the arguments as a whole.
    public var field: String
    public var problem: Problem

    public init(field: String, problem: Problem) {
        self.field = field
        self.problem = problem
    }

    public var english: String {
        let f = field.isEmpty ? "the arguments" : "\"\(field)\""
        return switch problem {
        case .missing: "missing required property \(f)"
        case .wrongType(let expected, let got): "\(f) must be \(expected.joined(separator: " or ")), got \(got)"
        case .notAllowed(let allowed, let got): "\(f) must be one of \(Self.json(.array(allowed))), got \(Self.json(got))"
        case .belowMinimum(let min, let exclusive, let got): "\(f) must be \(exclusive ? ">" : "≥") \(Self.number(min)), got \(Self.number(got))"
        case .aboveMaximum(let max, let exclusive, let got): "\(f) must be \(exclusive ? "<" : "≤") \(Self.number(max)), got \(Self.number(got))"
        case .unknownProperty(let valid):
            "unknown property \(f)\(valid.isEmpty ? "; it takes none" : "; valid names: \(valid.joined(separator: ", "))")"
        }
    }

    /// The problem for the user, in the app's language (the model gets `english`).
    public var userText: String {
        let f = field.isEmpty ? L("siblingSchema.arguments") : L("siblingSchema.quoted", field)
        return switch problem {
        case .missing: L("siblingSchema.missing", f)
        case .wrongType(let expected, let got):
            L("siblingSchema.wrongType", f, Localization.list(expected.map(Self.shownType), type: .or), Self.shownType(got))
        case .notAllowed(let allowed, let got):
            L("siblingSchema.notAllowed", f, Self.shownValue(got), Localization.list(allowed.map(Self.shownValue), type: .or))
        case .belowMinimum(let min, let exclusive, let got):
            exclusive ? L("siblingSchema.below.exclusive", f, Self.shownNumber(got), Self.shownNumber(min))
                      : L("siblingSchema.below", f, Self.shownNumber(got), Self.shownNumber(min))
        case .aboveMaximum(let max, let exclusive, let got):
            exclusive ? L("siblingSchema.above.exclusive", f, Self.shownNumber(got), Self.shownNumber(max))
                      : L("siblingSchema.above", f, Self.shownNumber(got), Self.shownNumber(max))
        case .unknownProperty(let valid):
            valid.isEmpty ? L("siblingSchema.unknownProperty", f)
                          : L("siblingSchema.unknownProperty.valid", f, valid.joined(separator: ", "))
        }
    }

    /// Compact, on one line.
    static func json(_ v: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? "\(v)"
    }
    static func number(_ n: Double) -> String { SiblingClient.text(.number(n)) }
    /// The number as the user's region writes it (2,5 or 2.5), without grouping; a whole number as it is.
    static func shownNumber(_ n: Double) -> String {
        n.rounded() == n ? number(n) : n.formatted(.number.grouping(.never).precision(.significantDigits(1...15)).locale(Localization.locale))
    }
    static func shownValue(_ v: JSONValue) -> String {
        switch v {
        case .string(let s): L("siblingSchema.quoted", s)
        case .number(let n): shownNumber(n)
        default: json(v)
        }
    }
    static func shownType(_ t: String) -> String {
        switch t {
        case "string": L("siblingSchema.type.string")
        case "number": L("siblingSchema.type.number")
        case "integer": L("siblingSchema.type.integer")
        case "boolean": L("siblingSchema.type.boolean")
        case "array": L("siblingSchema.type.array")
        case "object": L("siblingSchema.type.object")
        case "null": L("siblingSchema.type.null")
        default: t
        }
    }
}

/// Why a turn was stopped before its first request: an unknown tool, or arguments that don't
/// fit the operation's `params`.
public struct SiblingTurnProblem: Sendable, Hashable {
    public var callId: String
    public var tool: String
    /// Nil for an unknown tool.
    public var issue: SiblingSchemaIssue?

    public var english: String {
        guard let issue else { return "\(tool): unknown tool, not among the tools offered in this request" }
        return "\(tool): \(issue.english)"
    }

    /// For the user, in the app's language.
    public var userText: String {
        guard let issue else { return L("siblingSchema.unknownTool", tool) }
        return "\(tool): \(issue.userText)"
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["tool": .string(tool), "error": .string(english)]
        if let issue, !issue.field.isEmpty { o["field"] = .string(issue.field) }
        return .object(o)
    }
}

extension SiblingCallPlan {
    /// Checks a whole turn before anything runs: every tool must be one the request offered
    /// (`tools`: what went along as `clientTools`, not every operation the sibling has) and its
    /// arguments must fit the operation's `params`. An `id` in the path that the
    /// round trip fills in (missing, empty or `selected-clip`) counts as given.
    public static func validate(_ calls: [SiblingCall], tools: SiblingToolSet) -> [SiblingTurnProblem] {
        var problems: [SiblingTurnProblem] = []
        for call in calls {
            guard let entry = tools.entry(forTool: call.tool) else {
                problems.append(SiblingTurnProblem(callId: call.id, tool: call.tool, issue: nil))
                continue
            }
            var args = call.args
            if entry.operation.call?.path.contains("{id}") == true,
               args["id"]?.stringValue.map({ $0.isEmpty || $0 == "selected-clip" }) ?? (args["id"] == nil) {
                args["id"] = "selected-clip"
            }
            for issue in SiblingSchema.validate(.object(args), against: entry.operation.params) {
                problems.append(SiblingTurnProblem(callId: call.id, tool: call.tool, issue: issue))
            }
        }
        return problems
    }
}
