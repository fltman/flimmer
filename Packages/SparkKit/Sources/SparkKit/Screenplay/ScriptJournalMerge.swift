import Foundation

// THE THREE-WAY MERGE OF A SCRIPT JOURNAL.
//
// `base` is what the server last confirmed, `mine` what this Mac wants (the journal's text),
// `theirs` the server's snapshot now. Each side's changes are read in base coordinates, from the
// same pairing `ScreenplayDiff` sends with: every base block is kept, changed or deleted, and new
// blocks are inserted in the gaps between base blocks. A change on one side is taken; the same
// change on both is taken once; a base block changed both ways to different text, deleted on one
// side and changed on the other, or two different insertions in one gap, is a CONFLICT region:
// the result has the server's side there (with everything that did not collide), and `mine`
// stays whole in the journal until the user chooses. Nothing in `mine` is ever dropped by the
// merge: a stale base only gives more conflicts.

/// One place where this Mac's text and the server's collide.
public struct ScriptJournalConflict: Sendable, Equatable, Codable {
    /// Where the server's side of it starts in the merged result, and how many blocks it has there.
    public var index: Int
    public var theirsCount: Int
    /// The text on each side (whole blocks).
    public var mine: [ScreenplayBlock]
    public var theirs: [ScreenplayBlock]
    /// The nearest scene heading above it in the result (empty: none).
    public var heading: String

    public init(index: Int, theirsCount: Int, mine: [ScreenplayBlock], theirs: [ScreenplayBlock], heading: String) {
        self.index = index
        self.theirsCount = theirsCount
        self.mine = mine
        self.theirs = theirs
        self.heading = heading
    }
}

public enum ScriptJournalMerge {
    public enum Outcome: Sendable, Equatable {
        /// `theirs == mine`: nothing to send (a batch whose ack was lost), the journal can go.
        case same
        /// `theirs == base`: send `mine` as it is.
        case fastForward(mine: [ScreenplayBlock])
        /// Both changed, in different places: send `result`.
        case merged(result: [ScreenplayBlock])
        /// Collisions: `result` has the server's side of each, and every change that did not collide.
        case conflict(result: [ScreenplayBlock], conflicts: [ScriptJournalConflict])
        /// The server's document was replaced while this Mac's text waited: nothing is merged.
        case replaced
    }

    /// `replaced`: the snapshot said so (`snapshot.replaced`, block S). Without it the rule of
    /// thumb decides (`looksReplaced`).
    public static func merge(base: [ScreenplayBlock], mine: [ScreenplayBlock], theirs: [ScreenplayBlock],
                             replaced: Bool = false) -> Outcome {
        if theirs == mine { return .same }
        if theirs == base { return .fastForward(mine: mine) }
        if mine == base { return .same }   // nothing of ours waits: the server's text is all there is
        if replaced || looksReplaced(base: base, theirs: theirs) { return .replaced }
        let m = edits(from: base, to: mine), t = edits(from: base, to: theirs)
        var result: [ScreenplayBlock] = []
        var conflicts: [ScriptJournalConflict] = []
        func heading() -> String {
            result.last(where: { $0.element == .sceneHeading })?.text ?? ""
        }
        func conflict(mine: [ScreenplayBlock], theirs: [ScreenplayBlock]) {
            conflicts.append(ScriptJournalConflict(index: result.count, theirsCount: theirs.count, mine: mine, theirs: theirs, heading: heading()))
            result.append(contentsOf: theirs)
        }
        for gap in 0...base.count {
            let mi = m.inserts[gap] ?? [], ti = t.inserts[gap] ?? []
            if mi.isEmpty || mi == ti { result.append(contentsOf: ti) }
            else if ti.isEmpty { result.append(contentsOf: mi) }
            else { conflict(mine: mi, theirs: ti) }
            guard gap < base.count else { break }
            switch (m.fates[gap], t.fates[gap]) {
            case (.kept, .kept): result.append(base[gap])
            case (.kept, .changed(let b)), (.changed(let b), .kept): result.append(b)
            case (.changed(let a), .changed(let b)):
                if a == b { result.append(a) } else { conflict(mine: [a], theirs: [b]) }
            case (.deleted, .kept), (.kept, .deleted), (.deleted, .deleted): break
            case (.deleted, .changed(let b)): conflict(mine: [], theirs: [b])
            case (.changed(let a), .deleted): conflict(mine: [a], theirs: [])
            }
        }
        if conflicts.isEmpty { return result == theirs ? .same : .merged(result: result) }
        return .conflict(result: result, conflicts: conflicts)
    }

    /// The rule of thumb when the server does not say (plan 6.3): the base has at least 4 blocks,
    /// and fewer than half of its non-empty blocks are in `theirs` unchanged.
    public static func looksReplaced(base: [ScreenplayBlock], theirs: [ScreenplayBlock]) -> Bool {
        guard base.count >= 4 else { return false }
        let nonEmpty = base.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !nonEmpty.isEmpty else { return false }
        var left = Dictionary(theirs.map { ($0, 1) }, uniquingKeysWith: +)
        var kept = 0
        for block in nonEmpty {
            if let n = left[block], n > 0 { kept += 1; left[block] = n - 1 }
        }
        return kept * 2 < nonEmpty.count
    }

    /// Puts `mine` back for one conflict of a merged result (Behåll min): the server's side at
    /// `conflict.index` is replaced, when it is still there; else it is found by its text; else
    /// `mine` goes in where it was. Nothing of `mine` is left out.
    public static func keepMine(_ conflict: ScriptJournalConflict, in blocks: [ScreenplayBlock]) -> [ScreenplayBlock] {
        var out = blocks
        let n = conflict.theirsCount
        func matches(at i: Int) -> Bool { i >= 0 && i + n <= out.count && Array(out[i..<(i + n)]) == conflict.theirs }
        var at: Int? = matches(at: conflict.index) ? conflict.index : nil
        if at == nil, n > 0 { at = (0...max(0, out.count - n)).first(where: matches) }
        if let at {
            out.replaceSubrange(at..<(at + n), with: conflict.mine)
        } else {
            out.insert(contentsOf: conflict.mine, at: min(conflict.index, out.count))
        }
        return out
    }

    // MARK: Edits in base coordinates

    enum Fate: Equatable { case kept, changed(ScreenplayBlock), deleted }

    struct Edits {
        /// One per base block.
        var fates: [Fate]
        /// Blocks inserted before base block `gap` (`base.count`: at the end).
        var inserts: [Int: [ScreenplayBlock]]
    }

    /// The changes `ScreenplayDiff.ops(from: base, to: new)` makes, per base block.
    static func edits(from base: [ScreenplayBlock], to new: [ScreenplayBlock]) -> Edits {
        var fates = [Fate](repeating: .kept, count: base.count)
        var inserts: [Int: [ScreenplayBlock]] = [:]
        // Ops are applied in order on a list that starts as `base`: follow where each base block is.
        var origin: [Int?] = base.indices.map { $0 }
        for op in ScreenplayDiff.ops(from: base, to: new) {
            switch op {
            case .set(let i, _, let block):
                // A `set` is always of a paired base block (the diff never sets a block it inserted).
                if let o = origin[i] { fates[o] = .changed(block) }
            case .delete(let i, _):
                if let o = origin[i] { fates[o] = .deleted }
                origin.remove(at: i)
            case .insert(let i, let block):
                // The gap: before the next base block at or after `i` in the list as it is now.
                let gap = origin[i...].compactMap { $0 }.first ?? base.count
                inserts[gap, default: []].append(block)
                origin.insert(nil, at: i)
            }
        }
        return Edits(fates: fates, inserts: inserts)
    }
}
