import Foundation

/// One entry of a sibling's `GET /api/v1/operations` (the series' shared rules).
public struct SiblingOperation: Sendable, Hashable, Decodable {
    public struct Call: Sendable, Hashable, Decodable {
        public var method: String
        public var path: String
        public init(method: String, path: String) {
            self.method = method
            self.path = path
        }
    }

    /// `core`: the everyday operations, offered to the Copilot whenever the sibling is relevant;
    /// `advanced`: offered only when the model asks for them (`SiblingToolOffer`).
    public enum Tier: String, Sendable, Hashable {
        case core, advanced
    }

    public var name: String
    public var description: String
    /// A JSON Schema object, passed on to the model unchanged.
    public var params: JSONValue
    public var paid: Bool
    /// What the sibling's list states the operation costs, in US$, when it states a price in
    /// the family's shape (`{"amount", "currency": "USD", …}`; `AgentPrice`). A bare number has
    /// no currency and is NEVER read as a price, and a price in another currency is not one
    /// Flimmer can add up: both leave this nil, and the operation's price unknown.
    public var price: Double?
    /// The price as the sibling stated it (its unit, source and date), when it is one.
    public var statedPrice: AgentPrice?
    /// Whether the sibling knows the price in advance (`priceKnown`; the series' shared rules,
    /// "Okänt pris"). Nil from a sibling that does not say: then nothing is known.
    public var priceKnown: Bool?
    public var undoable: Bool
    public var startsJob: Bool
    /// Operations with an endpoint of their own; steps (run via `/steps`) have none.
    public var call: Call?
    /// Missing (a sibling from before tiers) or unknown counts as `core`, as the series' shared rules says.
    public var tier: Tier

    public init(name: String, description: String, params: JSONValue = .object(["type": "object", "properties": .object([:])]),
                paid: Bool = false, price: Double? = nil, priceKnown: Bool? = nil,
                undoable: Bool = true, startsJob: Bool = false, call: Call? = nil, tier: Tier = .core) {
        self.name = name
        self.description = description
        self.params = params
        self.paid = paid
        self.price = price
        self.statedPrice = price.map { AgentPrice(amount: $0) }
        self.priceKnown = priceKnown
        self.undoable = undoable
        self.startsJob = startsJob
        self.call = call
        self.tier = tier
    }

    enum CodingKeys: String, CodingKey { case name, description, params, paid, price, priceKnown, undoable, startsJob, call, tier }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        params = try c.decodeIfPresent(JSONValue.self, forKey: .params) ?? .object(["type": "object", "properties": .object([:])])
        paid = try c.decodeIfPresent(Bool.self, forKey: .paid) ?? false
        // Only `{"amount", "currency", …}` is a price. `price: null`, a bare number (no
        // currency), a string and an object without a currency are all "no price stated".
        statedPrice = AgentPrice(json: (try? c.decodeIfPresent(JSONValue.self, forKey: .price)) ?? nil)
        price = statedPrice?.usdAmount
        priceKnown = (try? c.decodeIfPresent(Bool.self, forKey: .priceKnown)) ?? nil
        undoable = try c.decodeIfPresent(Bool.self, forKey: .undoable) ?? false
        startsJob = try c.decodeIfPresent(Bool.self, forKey: .startsJob) ?? false
        call = try c.decodeIfPresent(Call.self, forKey: .call)
        tier = ((try? c.decodeIfPresent(String.self, forKey: .tier)) ?? nil) == Tier.advanced.rawValue ? .advanced : .core
    }

    /// A paid operation whose price is not known in advance: the sibling refuses it (422,
    /// reason `unknown_price`) unless the request also has `"allowUnknownPrice": true`, which
    /// Flimmer sends only after the user's yes for that sibling. Only `priceKnown: true` with a
    /// price in US$ (an amount AND its currency) counts as known; a sibling that says nothing,
    /// or a number without a currency, has not said the price.
    public var hasUnknownPrice: Bool { paid && !(priceKnown == true && (price ?? -1) >= 0) }

    /// Run via `POST /api/v1/documents/{id}/steps`.
    public var isStep: Bool { call == nil }

    /// `path`, `query` or `body` (the default) for a property, from its `x-in`.
    public func location(of property: String) -> String {
        params["properties"]?[property]?["x-in"]?.stringValue ?? "body"
    }

    /// The operation's body is not JSON (a picture, sound): it declares parameters, and every
    /// one of them other than `rationale` is sent in the path or the query. Then `rationale`
    /// goes in the query too.
    public var rationaleInQuery: Bool {
        guard case .object(let properties)? = params["properties"] else { return false }
        let others = properties.keys.filter { $0 != SiblingSchema.rationale }
        return !others.isEmpty && others.allSatisfy { location(of: $0) != "body" }
    }

    /// Acts on a document: a step, or an endpoint under `/documents/{id}`.
    public var needsDocument: Bool { isStep || (call?.path.contains("{id}") ?? false) }
}

/// Tool names for LLM providers, which allow only `^[a-zA-Z0-9_-]{1,64}$`.
public enum SiblingToolNames {
    /// `jammer` + `fade_in` → `jammer_fade_in`; `flimmer` + `canvas.addNote` → `flimmer_canvas_addNote`.
    /// Dots and every other character outside the pattern become `_`; at most 64 characters.
    public static func toolName(slug: String, operation: String) -> String {
        let raw = "\(slug)_\(operation)"
        let cleaned = String(raw.unicodeScalars.map { scalar -> Character in
            let ok = (scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))) || scalar == "_" || scalar == "-"
            return ok ? Character(scalar) : "_"
        })
        return String(cleaned.prefix(64))
    }

    public static func isValid(_ name: String) -> Bool { name.wholeMatch(of: /[a-zA-Z0-9_-]{1,64}/) != nil }

    /// `jammer_more_tools`: the tool that asks for a sibling's advanced operations.
    public static let moreTools = "more_tools"

    /// The sibling a `<slug>_more_tools` name belongs to, from the name alone (for replies in
    /// the history, whose request is gone); nil for every other tool.
    public static func moreToolsSibling(_ tool: String) -> Sibling? {
        Sibling.all.first { toolName(slug: $0.slug, operation: moreTools) == tool }
    }
}

/// A tool as the Copilot request carries it (`clientTools`).
public struct SiblingTool: Sendable, Hashable, Encodable {
    public var name: String
    public var description: String
    public var parameters: JSONValue
}

/// Tools for one Copilot request (`clientTools`), and the table back from tool to operation.
/// Only what the siblings list is offered; nothing is hard-coded. Besides the operations it may
/// hold a sibling's `<slug>_more_tools` tool (`SiblingToolOffer`), which Flimmer answers itself.
public struct SiblingToolSet: Sendable {
    public struct Entry: Sendable, Hashable {
        public var sibling: Sibling
        public var operation: SiblingOperation
    }

    public private(set) var tools: [SiblingTool] = []
    private var entries: [String: Entry] = [:]
    /// `<slug>_more_tools` → its sibling.
    private var moreTools: [String: Sibling] = [:]

    public init() {}

    public init(_ sibling: Sibling, _ operations: [SiblingOperation]) {
        add(sibling, operations)
    }

    public var isEmpty: Bool { tools.isEmpty }
    public var count: Int { tools.count }
    public var siblings: [Sibling] {
        var seen: [Sibling] = []
        for t in tools {
            if let s = entries[t.name]?.sibling ?? moreTools[t.name], !seen.contains(where: { $0.slug == s.slug }) { seen.append(s) }
        }
        return seen
    }

    private func freeName(_ base: String) -> String {
        var name = base
        // Two names that only differ in characters outside the pattern get a suffix.
        var n = 2
        while entries[name] != nil || moreTools[name] != nil {
            let suffix = "_\(n)"
            name = String(base.prefix(64 - suffix.count)) + suffix
            n += 1
        }
        return name
    }

    public mutating func add(_ sibling: Sibling, _ operations: [SiblingOperation]) {
        for op in operations {
            let name = freeName(SiblingToolNames.toolName(slug: sibling.slug, operation: op.name))
            entries[name] = Entry(sibling: sibling, operation: op)
            // The model gets the closed top level, not the per-type tables (`x-byType`): those
            // are for the check before the call (`SiblingSchema.validate`).
            tools.append(SiblingTool(name: name, description: op.description, parameters: SiblingSchema.forModel(op.params)))
        }
    }

    /// Adds `<slug>_more_tools`: the model calls it to get the sibling's advanced operations
    /// (`notOffered`, named in its description and its `operations` enum).
    public mutating func addMoreTools(_ sibling: Sibling, notOffered: [String]) {
        let name = freeName(SiblingToolNames.toolName(slug: sibling.slug, operation: SiblingToolNames.moreTools))
        moreTools[name] = sibling
        var listed = notOffered.joined(separator: ", ")
        if listed.count > 3000 { listed = String(listed.prefix(3000)) + " …" }
        let description = notOffered.isEmpty
            ? "Every operation of \(sibling.displayName) is already among your tools; you do not need to call this."
            : "\(sibling.displayName) has more operations than the tools you have now. Call this, alone in your reply, when the request needs one of them: Flimmer then sends the request again with them added as `\(sibling.slug)_…` tools, and you call them in the same turn. Not offered yet: \(listed). Pass `operations` to get only the ones you need."
        let parameters: JSONValue = .object([
            "type": "object",
            "properties": .object(["operations": .object([
                "type": "array",
                "items": notOffered.isEmpty ? .object(["type": "string"]) : .object(["type": "string", "enum": .array(notOffered.map(JSONValue.string))]),
                "description": "The operations to add; leave out for all of them.",
            ])]),
            "additionalProperties": false,
        ])
        tools.append(SiblingTool(name: name, description: description, parameters: parameters))
    }

    public func entry(forTool name: String) -> Entry? { entries[name] }

    /// The sibling whose `<slug>_more_tools` this is; nil for every other tool.
    public func moreToolsSibling(forTool name: String) -> Sibling? { moreTools[name] }

    /// The tool that stands for `operation` of `sibling`, when the set has it.
    public func toolName(of sibling: Sibling, operation: String) -> String? {
        tools.first { entries[$0.name].map { $0.sibling.slug == sibling.slug && $0.operation.name == operation } ?? false }?.name
    }

    /// The operation name a tool stands for (`jammer_echo` → `echo`).
    public func operationName(forTool name: String) -> String? { entries[name]?.operation.name }

    /// What Flimmer's server accepts as `clientTools` (`MAX_CLIENT_TOOLS` and
    /// `MAX_CLIENT_TOOLS_BYTES` in server/src/lib/client-tools.ts): more and the whole Copilot
    /// request is refused.
    public static let serverToolLimit = 64
    public static let serverByteLimit = 64 * 1024

    /// The tools as JSON, the way the request carries them.
    public var encodedSize: Int { (try? JSONEncoder().encode(tools).count) ?? 0 }
}

/// A `sibling_call` action from the Copilot: a tool and its arguments.
public struct SiblingCall: Sendable, Hashable {
    /// The tool call id, echoed with the result.
    public var id: String
    public var tool: String
    public var args: [String: JSONValue]

    public init(id: String, tool: String, args: [String: JSONValue] = [:]) {
        self.id = id
        self.tool = tool
        self.args = args
    }
}

/// What the app sends back as `toolResults[]`.
public struct SiblingToolResult: Sendable, Hashable, Encodable {
    public var id: String
    public var tool: String
    public var args: JSONValue
    public var result: JSONValue

    public init(id: String, tool: String, args: [String: JSONValue], result: JSONValue) {
        self.id = id
        self.tool = tool
        self.args = .object(args)
        self.result = result
    }

    public static func failure(_ call: SiblingCall, _ error: Error) -> SiblingToolResult {
        SiblingToolResult(id: call.id, tool: call.tool, args: call.args,
                          result: .object(["status": "failed", "error": .string(error.localizedDescription)]))
    }
}

/// How one turn's calls run against one sibling, in the order the model asked for them.
///
/// Consecutive steps (operations without `call`) form one group, sent as one `/steps` request:
/// one undo step in the sibling. An operation with an endpoint of its own (a job such as
/// `restore` or `transcribe`, or a read such as `analysis`) ends the group, and the steps after
/// it start a new one. `[gain, echo, transcribe, gain]` becomes `steps[gain, echo]`, then
/// `transcribe` (followed to the end), then `steps[gain]`: three undo steps in Jämmer.
public struct SiblingCallPlan: Sendable, Hashable {
    public struct Planned: Sendable, Hashable {
        public var call: SiblingCall
        public var operation: SiblingOperation
    }

    /// What runs as one request, in order.
    public enum Segment: Sendable, Hashable {
        /// Consecutive steps: one `/steps` request.
        case steps([Planned])
        /// An operation with its own endpoint.
        case call(Planned)

        public var planned: [Planned] {
            switch self {
            case .steps(let list): list
            case .call(let p): [p]
            }
        }

        /// Changes the document: one undo step in the sibling.
        public var changesAudio: Bool { planned.contains { $0.operation.undoable } }
    }

    public var sibling: Sibling
    public var segments: [Segment] = []

    public init(sibling: Sibling, segments: [Segment] = []) {
        self.sibling = sibling
        self.segments = segments
    }

    /// Every planned call, in the model's order.
    public var planned: [Planned] { segments.flatMap(\.planned) }
    public var steps: [Planned] { planned.filter(\.operation.isStep) }
    public var calls: [Planned] { planned.filter { !$0.operation.isStep } }

    public var needsDocument: Bool { planned.contains { $0.operation.needsDocument } }
    public var paidOperations: [String] { planned.filter(\.operation.paid).map(\.operation.name) }
    /// The paid operations of the plan whose price the sibling does not state.
    public var unknownPriceOperations: [String] { planned.filter(\.operation.hasUnknownPrice).map(\.operation.name) }
    /// The sum of the stated prices of the plan's paid operations (US$), or unknown when any has none.
    public var paidPrice: CostEstimate {
        guard unknownPriceOperations.isEmpty else { return .unknown }
        return .usd(planned.filter(\.operation.paid).reduce(0) { $0 + ($1.operation.price ?? 0) })
    }
    /// Changes the audio, so the result comes back as a new take.
    public var changesAudio: Bool { planned.contains { $0.operation.undoable } }
    /// How many undo steps the plan leaves in the sibling when everything runs.
    public var undoSteps: Int { segments.filter(\.changesAudio).count }

    /// Adds a call at the end: a step joins the group before it, unless a call came in between.
    public mutating func append(_ p: Planned) {
        if p.operation.isStep {
            if case .steps(var group)? = segments.last {
                group.append(p)
                segments[segments.count - 1] = .steps(group)
            } else {
                segments.append(.steps([p]))
            }
        } else {
            segments.append(.call(p))
        }
    }

    /// Plans per sibling, in the order the siblings first appear; unknown tools come back apart.
    /// Within a sibling, the segments keep the model's order.
    public static func make(_ calls: [SiblingCall], tools: SiblingToolSet) -> (plans: [SiblingCallPlan], unknown: [SiblingCall]) {
        var plans: [SiblingCallPlan] = []
        var unknown: [SiblingCall] = []
        for call in calls {
            guard let entry = tools.entry(forTool: call.tool) else { unknown.append(call); continue }
            let index = plans.firstIndex { $0.sibling == entry.sibling } ?? {
                plans.append(SiblingCallPlan(sibling: entry.sibling))
                return plans.count - 1
            }()
            plans[index].append(Planned(call: call, operation: entry.operation))
        }
        return (plans, unknown)
    }
}
