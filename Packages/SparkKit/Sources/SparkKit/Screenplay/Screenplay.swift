import Foundation

/// Screenplay element types, matching the web client's TipTap nodes.
public enum ScreenplayElement: String, Codable, Sendable, CaseIterable, Identifiable {
    case sceneHeading, action, character, dialogue, parenthetical, transition

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sceneHeading: L("screenplay.element.sceneHeading")
        case .action: L("screenplay.element.action")
        case .character: L("screenplay.element.character")
        case .dialogue: L("screenplay.element.dialogue")
        case .parenthetical: L("screenplay.element.parenthetical")
        case .transition: L("screenplay.element.transition")
        }
    }

    /// Element that follows on Return (screenwriting convention, as in the web editor).
    public var next: ScreenplayElement {
        switch self {
        case .sceneHeading: .action
        case .action: .action
        case .character: .dialogue
        case .parenthetical: .dialogue
        case .dialogue: .action
        case .transition: .sceneHeading
        }
    }

    /// Element Tab cycles to.
    public var tabNext: ScreenplayElement {
        switch self {
        case .action: .character
        case .character: .action
        case .dialogue: .parenthetical
        case .parenthetical: .dialogue
        case .sceneHeading: .action
        case .transition: .action
        }
    }
}

/// One screenplay block (paragraph).
public struct ScreenplayBlock: Codable, Sendable, Hashable {
    public var type: String
    public var attrs: [String: JSONValue]
    public var text: String
    /// Bold, italic and underline in `text`, normalized (see `ScreenplayMarks.normalized`).
    public var marks: [ScreenplayMark]

    public init(type: ScreenplayElement, text: String, attrs: [String: JSONValue] = [:], marks: [ScreenplayMark] = []) {
        self.type = type.rawValue
        self.text = text
        self.attrs = attrs
        self.marks = marks.isEmpty ? [] : ScreenplayMarks.normalized(marks, length: (text as NSString).length)
    }

    private enum CodingKeys: String, CodingKey { case type, attrs, text, marks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        attrs = try c.decodeIfPresent([String: JSONValue].self, forKey: .attrs) ?? [:]
        // Marks of a kind this app does not know are dropped (and kept on the server).
        let raw = (try? c.decodeIfPresent([FailableMark].self, forKey: .marks)) ?? nil
        marks = ScreenplayMarks.normalized((raw ?? []).compactMap(\.mark), length: (text as NSString).length)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encode(attrs, forKey: .attrs)
        try c.encode(text, forKey: .text)
        if !marks.isEmpty { try c.encode(marks, forKey: .marks) }
    }

    private struct FailableMark: Decodable {
        let mark: ScreenplayMark?
        init(from decoder: Decoder) throws { mark = try? ScreenplayMark(from: decoder) }
    }

    /// Unknown node types (from newer web clients) are shown as action.
    public var element: ScreenplayElement { ScreenplayElement(rawValue: type) ?? .action }

    /// The attributes to send for a block as it is in the editor now, given the block it was
    /// when it came from the server (`loaded`, `nil` for a new paragraph).
    ///
    /// An untouched block keeps its attributes exactly, so opening a script and typing in one
    /// paragraph never produces edits to the others. A changed scene heading gets `intExt`,
    /// `location` and `timeOfDay` read from its text (the web only sets them on import and
    /// reads them when syncing scenes); a part that is gone is sent as `null`, which the
    /// bridge removes. A cue that carried `characterName` gets it updated. Other attributes
    /// follow the paragraph as long as it keeps its element.
    public static func attrs(for element: ScreenplayElement, text: String, loaded: ScreenplayBlock?) -> [String: JSONValue] {
        guard let loaded, loaded.element == element else {
            return element == .sceneHeading ? headingAttrs(text, previous: [:]) : [:]
        }
        if loaded.text == text { return loaded.attrs }
        switch element {
        case .sceneHeading:
            return headingAttrs(text, previous: loaded.attrs)
        case .character:
            var attrs = loaded.attrs
            if let old = attrs["characterName"], !old.isNull {
                attrs["characterName"] = .string(ScreenplayAutocomplete.cueName(text))
            }
            return attrs
        default:
            return loaded.attrs
        }
    }

    private static func headingAttrs(_ text: String, previous: [String: JSONValue]) -> [String: JSONValue] {
        var attrs = previous
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = ScreenplayHeadingParts(trimmed)
        for (key, value) in [("intExt", parts.intExt), ("location", parts.location), ("timeOfDay", parts.timeOfDay)] {
            if let value {
                attrs[key] = .string(value)
            } else if let old = previous[key], !old.isNull {
                attrs[key] = .null
            } else {
                attrs[key] = nil
            }
        }
        return attrs
    }
}

/// An edit the bridge understands. Indices refer to the block list as it is when the op is
/// applied (ops in a batch are applied in order).
public enum ScreenplayOp: Equatable, Sendable {
    case set(index: Int, old: String, block: ScreenplayBlock)
    case insert(index: Int, block: ScreenplayBlock)
    case delete(index: Int, old: String)
}

extension ScreenplayOp: Encodable {
    private enum CodingKeys: String, CodingKey { case op, index, old, type, text, attrs, marks }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .set(let index, let old, let block):
            try c.encode("set", forKey: .op)
            try c.encode(index, forKey: .index)
            try c.encode(old, forKey: .old)
            try c.encode(block.type, forKey: .type)
            try c.encode(block.text, forKey: .text)
            if !block.attrs.isEmpty { try c.encode(block.attrs, forKey: .attrs) }
            // Always sent, also empty: the block's complete formatting (an older bridge ignores it).
            try c.encode(block.marks, forKey: .marks)
        case .insert(let index, let block):
            try c.encode("insert", forKey: .op)
            try c.encode(index, forKey: .index)
            try c.encode(block.type, forKey: .type)
            try c.encode(block.text, forKey: .text)
            if !block.attrs.isEmpty { try c.encode(block.attrs, forKey: .attrs) }
            if !block.marks.isEmpty { try c.encode(block.marks, forKey: .marks) }
        case .delete(let index, let old):
            try c.encode("delete", forKey: .op)
            try c.encode(index, forKey: .index)
            try c.encode(old, forKey: .old)
        }
    }
}

public enum ScreenplayDiff {
    /// Ops that turn `old` into `new`. Blocks are matched by common prefix and suffix; in the
    /// differing middle each new block is paired with the old block it most resembles, so an
    /// edit lands in the paragraph it was made in (the bridge applies a `set` as a minimal
    /// text splice, which is what keeps the web's bold/italic and comment marks in place).
    /// Typing inside one block yields a single `set`; splitting a block with Return yields a
    /// `set` plus an `insert`; removing one paragraph and editing the next yields a `delete`
    /// and a `set` of the edited one, never a rewrite of the wrong paragraph.
    public static func ops(from old: [ScreenplayBlock], to new: [ScreenplayBlock]) -> [ScreenplayOp] {
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }

        let oldMid = Array(old[prefix..<(old.count - suffix)])
        let newMid = Array(new[prefix..<(new.count - suffix)])
        var ops: [ScreenplayOp] = []
        // Index in the list as it is while the ops are applied in order.
        var position = prefix
        for step in alignment(oldMid, newMid) {
            switch step {
            case .pair(let i, let j):
                if oldMid[i] != newMid[j] { ops.append(.set(index: position, old: oldMid[i].text, block: newMid[j])) }
                position += 1
            case .delete(let i):
                // A delete shifts the rest up, so the position stays.
                ops.append(.delete(index: position, old: oldMid[i].text))
            case .insert(let j):
                ops.append(.insert(index: position, block: newMid[j]))
                position += 1
            }
        }
        return ops
    }

    private enum Step { case pair(Int, Int), delete(Int), insert(Int) }

    /// Above this many cells the middle is paired in order instead (a whole-script replace).
    private static let alignmentLimit = 60_000

    /// How alike two blocks are: shared characters at the start and end of the text. Any pair
    /// scores at least 1, so an emptied or retyped paragraph is still changed in place.
    private static func similarity(_ a: [UInt16], _ b: [UInt16]) -> Int {
        let limit = min(a.count, b.count)
        var p = 0
        while p < limit, a[p] == b[p] { p += 1 }
        var s = 0
        while s < limit - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        return 1 + 2 * (p + s)
    }

    private static func alignment(_ old: [ScreenplayBlock], _ new: [ScreenplayBlock]) -> [Step] {
        let m = old.count, n = new.count
        if m == 0 { return (0..<n).map { .insert($0) } }
        if n == 0 { return (0..<m).map { .delete($0) } }
        if m == n, m == 1 { return [.pair(0, 0)] }
        guard m * n <= alignmentLimit else {
            let paired = min(m, n)
            return (0..<paired).map { .pair($0, $0) } + (paired..<m).map { .delete($0) } + (paired..<n).map { .insert($0) }
        }
        let a = old.map { Array($0.text.utf16) }, b = new.map { Array($0.text.utf16) }
        // best[i][j]: best total similarity aligning old[i...] with new[j...].
        var best = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: m + 1)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                best[i][j] = max(similarity(a[i], b[j]) + best[i + 1][j + 1], best[i + 1][j], best[i][j + 1])
            }
        }
        var steps: [Step] = []
        var i = 0, j = 0
        while i < m, j < n {
            // Ties prefer pairing, then deleting, so sets come before the surplus.
            if best[i][j] == similarity(a[i], b[j]) + best[i + 1][j + 1] {
                steps.append(.pair(i, j)); i += 1; j += 1
            } else if best[i][j] == best[i + 1][j] {
                steps.append(.delete(i)); i += 1
            } else {
                steps.append(.insert(j)); j += 1
            }
        }
        while i < m { steps.append(.delete(i)); i += 1 }
        while j < n { steps.append(.insert(j)); j += 1 }
        return steps
    }

    /// Applies ops locally (used by tests and to verify the diff round-trips).
    public static func apply(_ ops: [ScreenplayOp], to blocks: [ScreenplayBlock]) -> [ScreenplayBlock] {
        var result = blocks
        for op in ops {
            switch op {
            case .set(let i, _, let block): result[i] = block
            case .insert(let i, let block): result.insert(block, at: i)
            case .delete(let i, _): result.remove(at: i)
            }
        }
        return result
    }
}

/// A screenplay document row (`scripts` table).
public struct Script: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    /// Only in the summary list (`?fields=summary`).
    public var format: String? = nil
    public var storyId: String? = nil
    /// Stored size of the text in bytes.
    public var contentSize: Int? = nil
    public var screenplayJsonSize: Int? = nil
    /// True when the screenplay's story is in the project's trash (the screenplay stays). Nil
    /// from a server older than 2026-11-16, which does not say: nothing is shown then.
    public var storyInTrash: Bool? = nil
    /// The trashed story's name (only with `storyInTrash`).
    public var storyName: String? = nil
}

/// The screenplay list's mark for a screenplay whose story is in the trash, and the way back.
public enum ScreenplayStoryMark {
    public static var restoreTitle: String { L("screenplay.storyMark.restore") }
    public static var trashTitle: String { L("screenplay.storyMark.trash") }

    /// The line under the screenplay's name, or nil when there is nothing to say (the story is
    /// not in the trash, or the server does not tell).
    public static func text(for script: Script) -> String? {
        guard script.storyInTrash == true else { return nil }
        guard let name = script.storyName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return L("screenplay.storyMark.inTrash") }
        return L("screenplay.storyMark.inTrash.named", name)
    }

    /// What VoiceOver says for the row: the screenplay, where its story is, and what can be done.
    public static func accessibilityLabel(for script: Script) -> String? {
        text(for: script).map { L("screenplay.storyMark.spoken", script.name, $0) }
    }
}

public extension APIClient {
    /// The script list without the text (`?fields=summary`); the editor loads the content
    /// through its live session. Use `scriptDocuments` when the content is needed.
    func scripts(projectId: String) async throws -> [Script] {
        try await get("/api/projects/\(projectId)/scripts", query: ["fields": "summary"])
    }

    func createScript(projectId: String, name: String) async throws -> Script {
        struct Body: Encodable { let name: String }
        return try await post("/api/projects/\(projectId)/scripts", Body(name: name))
    }
}
