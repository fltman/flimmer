import Foundation

/// Every running sibling's operations, core and advanced, as their `GET /api/v1/operations`
/// lists them (minus what Flimmer's round trip does itself). What a Copilot request offers is
/// chosen from it by `SiblingToolOffer`.
public struct SiblingCatalog: Sendable {
    public struct Item: Sendable {
        public var sibling: Sibling
        public var operations: [SiblingOperation]
    }

    public private(set) var items: [Item] = []

    public init() {}

    public mutating func add(_ sibling: Sibling, _ operations: [SiblingOperation]) {
        items.removeAll { $0.sibling.slug == sibling.slug }
        items.append(Item(sibling: sibling, operations: operations))
    }

    public var siblings: [Sibling] { items.map(\.sibling) }
    public var isEmpty: Bool { items.isEmpty }

    public func operations(of slug: String) -> [SiblingOperation] { items.first { $0.sibling.slug == slug }?.operations ?? [] }
    public func core(of slug: String) -> [SiblingOperation] { operations(of: slug).filter { $0.tier == .core } }
    public func advanced(of slug: String) -> [SiblingOperation] { operations(of: slug).filter { $0.tier == .advanced } }

    /// Every operation of every running sibling, without `more_tools`: the table for labels and
    /// for the debug round trips, which run without a Copilot request.
    public var everything: SiblingToolSet {
        var set = SiblingToolSet()
        for item in items { set.add(item.sibling, item.operations) }
        return set
    }

    /// Looks for the siblings (on 127.0.0.1 only) and loads their operations, except those
    /// Flimmer's round trip does itself (`operationsFlimmerRunsItself`).
    public static func load(from siblings: [Sibling] = Sibling.others, directory: SiblingDirectory = .shared) async -> (catalog: SiblingCatalog, notRunning: [Sibling]) {
        var catalog = SiblingCatalog()
        var missing: [Sibling] = []
        for sibling in siblings {
            do {
                let client = try await directory.client(for: sibling)
                let own = sibling.operationsFlimmerRunsItself
                catalog.add(sibling, try await client.operations().filter { !own.contains($0.name) })
            } catch {
                missing.append(sibling)
            }
        }
        return (catalog, missing)
    }
}

/// What a Copilot request is about, for choosing the siblings whose tools go along.
public struct SiblingToolContext: Sendable, Hashable {
    /// What the user typed.
    public var message: String
    /// An audio clip is selected on the timeline: Jämmer's material.
    public var audioClipSelected: Bool
    /// An image is selected on the canvas: Glimmer's material.
    public var imageSelected: Bool
    /// The tools of the conversation's earlier `sibling_call`s (`jammer_gain`, …).
    public var earlierTools: [String]

    public init(message: String, audioClipSelected: Bool = false, imageSelected: Bool = false, earlierTools: [String] = []) {
        self.message = message
        self.audioClipSelected = audioClipSelected
        self.imageSelected = imageSelected
        self.earlierTools = earlierTools
    }

    /// The tools of every `sibling_call` in `history`.
    public static func earlierTools(in history: [CopilotMessage]) -> [String] {
        history.flatMap(\.actions).compactMap { if case .siblingCall(_, let tool, _) = $0 { tool } else { nil } }
    }
}

/// Why a Copilot request was not sent: even the core tools of the siblings it concerns do not
/// fit what Flimmer's server takes in one request. Nothing is dropped silently.
public enum SiblingOfferError: Error, LocalizedError, Equatable, Sendable {
    case tooManyTools(count: Int, limit: Int, siblings: [String])
    case tooLarge(bytes: Int, limit: Int, siblings: [String])

    public var errorDescription: String? {
        switch self {
        case .tooManyTools(let count, let limit, let siblings):
            L("error.siblingTools.tooMany", SiblingToolOffer.joined(siblings), "\(count)", "\(limit)")
        case .tooLarge(let bytes, let limit, let siblings):
            L("error.siblingTools.tooLarge", SiblingToolOffer.joined(siblings), "\(bytes / 1024)", "\(limit / 1024)")
        }
    }
}

/// Which sibling tools one Copilot request offers (the series' shared rules, `tier`).
///
/// - Only the siblings the request concerns take part: one the user names ("Jämmer", "Jammer",
///   "Glimmers", …), the one that owns the selected material (an audio clip → Jämmer; an image,
///   or a request for a cover → Glimmer), and those already called earlier in the conversation.
/// - From each of them the `core` operations go along, plus `<slug>_more_tools` when it has
///   `advanced` ones. The model calls that tool to ask for them; Flimmer answers it itself
///   (`answerMoreTools`) and sends the turn again with them added (`advanced`).
/// - The server's limits always hold. If even the core tools do not fit, the request is refused
///   (`SiblingOfferError`) instead of tools being left out.
public struct SiblingToolOffer: Sendable, Hashable {
    /// The siblings the request concerns, in the catalog's order (slugs).
    public var siblings: [String]
    /// Advanced operations the model asked for, by sibling slug.
    public var advanced: [String: [String]]

    public init(siblings: [String] = [], advanced: [String: [String]] = [:]) {
        self.siblings = siblings
        self.advanced = advanced
    }

    /// The offer for a new user message: the relevant siblings' core tools.
    public init(for context: SiblingToolContext, in catalog: SiblingCatalog) {
        self.init(siblings: Self.relevant(to: context, in: catalog).map(\.slug))
    }

    // MARK: Which siblings

    /// The running siblings the request concerns, in the catalog's order.
    public static func relevant(to context: SiblingToolContext, in catalog: SiblingCatalog) -> [Sibling] {
        let text = fold(context.message)
        let earlier = Set(context.earlierTools.compactMap { $0.split(separator: "_").first.map(String.init) })
        return catalog.siblings.filter { sibling in
            if mentions(text, sibling) || earlier.contains(sibling.slug) { return true }
            switch sibling.slug {
            case Sibling.jammer.slug: return context.audioClipSelected
            case Sibling.glimmer.slug: return context.imageSelected || asksForCover(text)
            default: return false
            }
        }
    }

    /// Lower case without diacritics: "Jämmers" → "jammers".
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The name at the start of a word, in any form: Jämmer, Jammer, Jämmers, jämmern; Glimmer, Glimmers.
    static func mentions(_ folded: String, _ sibling: Sibling) -> Bool {
        let stems = Set([fold(sibling.displayName), fold(sibling.appName), sibling.slug])
        return stems.contains { startsAWord(folded, $0) }
    }

    /// "Gör ett omslag", "omslagsbild", "skivomslaget", "a cover for this episode", "cover art", "podcastbild".
    static func asksForCover(_ folded: String) -> Bool {
        folded.contains("omslag") || startsAWord(folded, "cover") || folded.contains("podcastbild") || folded.contains("poddbild")
            || folded.contains("album art") || folded.contains("podcast image") || folded.contains("podcast art")
    }

    private static func startsAWord(_ folded: String, _ stem: String) -> Bool {
        var search = folded.startIndex..<folded.endIndex
        while let r = folded.range(of: stem, range: search) {
            if r.lowerBound == folded.startIndex || !folded[folded.index(before: r.lowerBound)].isLetter { return true }
            search = r.upperBound..<folded.endIndex
        }
        return false
    }

    // MARK: The tools

    /// The tools this offer stands for: per relevant sibling its core operations, the advanced
    /// ones asked for, and `<slug>_more_tools` when it has advanced operations at all (kept even
    /// when all of them are added, since the answer to it must name an offered tool). Throws
    /// when the server would refuse the request.
    public func tools(from catalog: SiblingCatalog, maxTools: Int = SiblingToolSet.serverToolLimit,
                      maxBytes: Int = SiblingToolSet.serverByteLimit) throws(SiblingOfferError) -> SiblingToolSet {
        var set = SiblingToolSet()
        for item in catalog.items where siblings.contains(item.sibling.slug) {
            let asked = Set(advanced[item.sibling.slug] ?? [])
            set.add(item.sibling, item.operations.filter { $0.tier == .core || asked.contains($0.name) })
            let advancedNames = item.operations.filter { $0.tier == .advanced }.map(\.name)
            if !advancedNames.isEmpty { set.addMoreTools(item.sibling, notOffered: advancedNames.filter { !asked.contains($0) }) }
        }
        let names = set.siblings.map(\.displayName)
        if set.count > maxTools { throw .tooManyTools(count: set.count, limit: maxTools, siblings: names) }
        let bytes = set.encodedSize
        if bytes > maxBytes { throw .tooLarge(bytes: bytes, limit: maxBytes, siblings: names) }
        return set
    }

    // MARK: More tools

    /// Flimmer's answer to a reply that calls `<slug>_more_tools`: a result for every call of the
    /// reply, and the offer and tools to send the turn again with.
    public struct MoreTools: Sendable {
        /// One per call, in the reply's order: `done` with the tools added, `failed` when they
        /// would not fit, `skipped` for the reply's other calls (asked again with the new tools).
        public var results: [SiblingToolResult]
        public var offer: SiblingToolOffer
        public var tools: SiblingToolSet
        /// The tools added, in order.
        public var added: [String]
        /// Advanced operations requested earlier that made room for them (least recently used first).
        public var evicted: [SiblingAdvancedTools.Key]
        /// The siblings asked for more tools ("Jämmer").
        public var siblings: [Sibling]
    }

    /// Answers the reply's `<slug>_more_tools` calls (nil when it has none). Each adds the
    /// sibling's advanced operations (all, or those in `operations`). When they don't fit the
    /// server's limits, advanced operations requested earlier in the conversation make room,
    /// least recently used first; when even that is not enough, the result says how many fit, so
    /// the model can ask for fewer. `memory` records the request as a use and drops what was
    /// evicted.
    public func answerMoreTools(_ calls: [SiblingCall], offered: SiblingToolSet, catalog: SiblingCatalog,
                                memory: inout SiblingAdvancedTools,
                                maxTools: Int = SiblingToolSet.serverToolLimit,
                                maxBytes: Int = SiblingToolSet.serverByteLimit) -> MoreTools? {
        guard calls.contains(where: { offered.moreToolsSibling(forTool: $0.tool) != nil }) else { return nil }
        var offer = self
        var tools = offered
        var results: [SiblingToolResult] = []
        var added: [String] = []
        var evicted: [SiblingAdvancedTools.Key] = []
        var asked: [Sibling] = []
        for call in calls {
            guard let sibling = offered.moreToolsSibling(forTool: call.tool) else {
                results.append(SiblingToolResult(id: call.id, tool: call.tool, args: call.args, result: .object([
                    "status": "skipped",
                    "reason": "not run: this reply first asked for more tools. Call it again now, together with the new tools, if the request still needs it.",
                ])))
                continue
            }
            if !asked.contains(where: { $0.slug == sibling.slug }) { asked.append(sibling) }
            let slug = sibling.slug
            let all = catalog.advanced(of: slug).map(\.name)
            let wanted = Self.requested(call, all: all)
            let unknown = Self.unknown(call, all: all)
            let already = Set(offer.advanced[slug] ?? [])
            let new = wanted.filter { !already.contains($0) }
            var result: [String: JSONValue] = [:]
            if new.isEmpty {
                for name in wanted { memory.use(slug, name) }
                result = ["status": "done", "added": .array([]),
                          "note": .string(wanted.isEmpty ? "No such advanced operations in \(sibling.displayName)." : "Those tools are already offered: call them.")]
            } else {
                var candidate = offer
                candidate.advanced[slug] = all.filter { already.contains($0) || new.contains($0) }
                // What may make room: advanced operations asked for earlier, oldest use first.
                let protected = Set(wanted.map { SiblingAdvancedTools.Key(slug: slug, operation: $0) })
                var evictable = memory.leastRecentlyUsedFirst.filter { candidate.contains($0) && !protected.contains($0) }
                var removed: [SiblingAdvancedTools.Key] = []
                var fitted: SiblingToolSet?
                var lastError: SiblingOfferError?
                while fitted == nil {
                    do throws(SiblingOfferError) {
                        fitted = try candidate.tools(from: catalog, maxTools: maxTools, maxBytes: maxBytes)
                    } catch {
                        lastError = error
                        guard !evictable.isEmpty else { break }
                        let key = evictable.removeFirst()
                        candidate.remove(key)
                        removed.append(key)
                    }
                }
                if let set = fitted {
                    let names = new.compactMap { set.toolName(of: sibling, operation: $0) }
                    offer = candidate
                    tools = set
                    added += names
                    evicted += removed
                    for key in removed { memory.remove(key) }
                    for name in wanted { memory.use(slug, name) }
                    result = ["status": "done", "added": .array(names.map(JSONValue.string)),
                              "note": "These tools are now offered. Call the ones the user's request needs, in this turn."]
                    if !removed.isEmpty {
                        result["removed"] = .array(removed.map { .string(SiblingToolNames.toolName(slug: $0.slug, operation: $0.operation)) })
                    }
                } else {
                    let room = max(0, maxTools - tools.count + offer.advancedCount(excluding: protected))
                    let message = switch lastError {
                    case .tooLarge?: "\(new.count) more tools are too large for one request."
                    default: "\(new.count) more tools do not fit: at most \(room) more fit in one request."
                    }
                    result = ["status": "failed",
                              "error": .string("\(message) Call \(call.tool) again with `operations` naming only the ones the request needs."),
                              "notOffered": .array(new.map(JSONValue.string))]
                }
            }
            if !unknown.isEmpty { result["unknown"] = .array(unknown.map(JSONValue.string)) }
            results.append(SiblingToolResult(id: call.id, tool: call.tool, args: call.args, result: .object(result)))
        }
        return MoreTools(results: results, offer: offer, tools: tools, added: added, evicted: evicted, siblings: asked)
    }

    /// The advanced operations a more-tools call asks for: those in `operations`, else all.
    static func requested(_ call: SiblingCall, all: [String]) -> [String] {
        guard case .array(let list)? = call.args["operations"], !list.isEmpty else { return all }
        let names = list.compactMap(\.stringValue)
        return all.filter(names.contains)
    }

    static func unknown(_ call: SiblingCall, all: [String]) -> [String] {
        guard case .array(let list)? = call.args["operations"] else { return [] }
        return list.compactMap(\.stringValue).filter { !all.contains($0) }
    }

    func contains(_ key: SiblingAdvancedTools.Key) -> Bool { advanced[key.slug]?.contains(key.operation) ?? false }

    mutating func remove(_ key: SiblingAdvancedTools.Key) {
        advanced[key.slug]?.removeAll { $0 == key.operation }
        if advanced[key.slug]?.isEmpty == true { advanced[key.slug] = nil }
    }

    /// Advanced operations offered, leaving out `keys`.
    func advancedCount(excluding keys: Set<SiblingAdvancedTools.Key>) -> Int {
        advanced.reduce(0) { sum, item in sum + item.value.filter { !keys.contains(.init(slug: item.key, operation: $0)) }.count }
    }

    /// "Jämmer och Glimmer".
    static func joined(_ names: [String]) -> String {
        names.isEmpty ? L("siblings.all") : Localization.list(names)
    }
}

/// The advanced operations the model asked for in this conversation (`<slug>_more_tools`), in
/// the order they were last used: least recently used first. Asking for one counts as a use, and
/// so does a `sibling_call` to it while it is offered.
public struct SiblingAdvancedTools: Sendable, Hashable {
    public struct Key: Sendable, Hashable {
        public var slug: String
        public var operation: String
        public init(slug: String, operation: String) {
            self.slug = slug
            self.operation = operation
        }
    }

    public private(set) var leastRecentlyUsedFirst: [Key] = []

    public init() {}

    public var isEmpty: Bool { leastRecentlyUsedFirst.isEmpty }

    public func operations(of slug: String) -> [String] { leastRecentlyUsedFirst.filter { $0.slug == slug }.map(\.operation) }

    public mutating func use(_ slug: String, _ operation: String) {
        let key = Key(slug: slug, operation: operation)
        leastRecentlyUsedFirst.removeAll { $0 == key }
        leastRecentlyUsedFirst.append(key)
    }

    public mutating func remove(_ key: Key) { leastRecentlyUsedFirst.removeAll { $0 == key } }

    /// A reply's calls: each to an advanced operation that was offered is a use.
    public mutating func noteCalls(_ calls: [SiblingCall], offered: SiblingToolSet) {
        for call in calls {
            guard let entry = offered.entry(forTool: call.tool), entry.operation.tier == .advanced else { continue }
            use(entry.sibling.slug, entry.operation.name)
        }
    }

    /// The set as a conversation's history gives it (after a relaunch): its more-tools calls are
    /// requests and its calls to advanced operations uses, in order. What doesn't fit any longer
    /// is evicted when the next request is offered.
    public static func derive(from history: [CopilotMessage], catalog: SiblingCatalog) -> SiblingAdvancedTools {
        var memory = SiblingAdvancedTools()
        let everything = catalog.everything
        for action in history.flatMap(\.actions) {
            guard case .siblingCall(let id, let tool, let args) = action else { continue }
            if let sibling = SiblingToolNames.moreToolsSibling(tool), catalog.siblings.contains(where: { $0.slug == sibling.slug }) {
                let all = catalog.advanced(of: sibling.slug).map(\.name)
                for name in SiblingToolOffer.requested(SiblingCall(id: id, tool: tool, args: args), all: all) { memory.use(sibling.slug, name) }
            } else if let entry = everything.entry(forTool: tool), entry.operation.tier == .advanced {
                memory.use(entry.sibling.slug, entry.operation.name)
            }
        }
        return memory
    }
}

/// The Copilot conversation's sibling tools: the advanced operations asked for stay offered for
/// the rest of the conversation (while they fit beside the relevant siblings' core tools, least
/// recently used out first), so a follow-up ("gör det igen") needs no new `more_tools` round.
/// Cleared with the conversation; after a relaunch it is derived from the history.
public struct SiblingConversationTools: Sendable {
    public private(set) var memory = SiblingAdvancedTools()
    /// The latest request's offer and tools.
    public private(set) var offer = SiblingToolOffer()
    public private(set) var offered = SiblingToolSet()
    /// False until the memory came from this session's requests or the history.
    private var loaded = false

    public init() {}

    /// The offer for a new user message: the relevant siblings' core tools and the advanced ones
    /// asked for earlier in the conversation. When they don't all fit, the least recently used
    /// advanced ones go (and leave the memory); when even the core tools don't fit, it throws.
    @discardableResult
    public mutating func offer(for context: SiblingToolContext, history: [CopilotMessage], catalog: SiblingCatalog,
                               maxTools: Int = SiblingToolSet.serverToolLimit,
                               maxBytes: Int = SiblingToolSet.serverByteLimit) throws(SiblingOfferError) -> SiblingToolSet {
        if !loaded {
            memory = SiblingAdvancedTools.derive(from: history, catalog: catalog)
            loaded = true
        }
        var next = SiblingToolOffer(for: context, in: catalog)
        for slug in next.siblings {
            let remembered = Set(memory.operations(of: slug))
            let names = catalog.advanced(of: slug).map(\.name).filter(remembered.contains)
            if !names.isEmpty { next.advanced[slug] = names }
        }
        var evictable = memory.leastRecentlyUsedFirst.filter { next.contains($0) }
        var kept = memory
        while true {
            do throws(SiblingOfferError) {
                let set = try next.tools(from: catalog, maxTools: maxTools, maxBytes: maxBytes)
                offer = next
                offered = set
                memory = kept
                return set
            } catch {
                guard !evictable.isEmpty else {
                    // Even the core tools don't fit: refused, and nothing is forgotten.
                    throw error
                }
                let key = evictable.removeFirst()
                next.remove(key)
                kept.remove(key)
            }
        }
    }

    /// Answers a reply's `<slug>_more_tools` calls (nil when it has none); the offer keeps what
    /// was added for the rest of the conversation.
    public mutating func answerMoreTools(_ calls: [SiblingCall], catalog: SiblingCatalog,
                                         maxTools: Int = SiblingToolSet.serverToolLimit,
                                         maxBytes: Int = SiblingToolSet.serverByteLimit) -> SiblingToolOffer.MoreTools? {
        loaded = true
        guard let answer = offer.answerMoreTools(calls, offered: offered, catalog: catalog, memory: &memory,
                                                 maxTools: maxTools, maxBytes: maxBytes) else { return nil }
        offer = answer.offer
        offered = answer.tools
        return answer
    }

    /// A reply's sibling calls: those to offered advanced operations count as uses.
    public mutating func noteCalls(_ calls: [SiblingCall]) { memory.noteCalls(calls, offered: offered) }

    /// A new conversation ("Rensa historik"): nothing advanced is offered any more.
    public mutating func reset() {
        memory = SiblingAdvancedTools()
        offer = SiblingToolOffer()
        offered = SiblingToolSet()
        loaded = true
    }
}
