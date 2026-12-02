import Foundation

/// A caret position in a block list: block index and UTF-16 offset in the block's text
/// (the units `NSTextView` uses; in-block line breaks count as one, like `\u{2028}`).
public struct ScreenplayTextPosition: Codable, Sendable, Hashable, Comparable {
    public var block: Int
    public var offset: Int

    public init(block: Int, offset: Int) {
        self.block = block
        self.offset = offset
    }

    public static func < (a: Self, b: Self) -> Bool { (a.block, a.offset) < (b.block, b.offset) }
}

/// A selection (or a caret when `start == end`) in a block list.
public struct ScreenplaySelection: Codable, Sendable, Hashable {
    public var start: ScreenplayTextPosition
    public var end: ScreenplayTextPosition

    public init(start: ScreenplayTextPosition, end: ScreenplayTextPosition) {
        self.start = min(start, end)
        self.end = max(start, end)
    }

    public init(caret: ScreenplayTextPosition) { self.init(start: caret, end: caret) }

    public var isEmpty: Bool { start == end }
}

/// Splicing blocks into a script at a selection, as typing or pasting would. Pure, so the
/// editor can apply the result as one undoable text change.
public enum ScreenplayInsertion {
    public struct Result: Sendable, Hashable {
        /// The whole document after the change.
        public var blocks: [ScreenplayBlock]
        /// Blocks of the old document that were replaced …
        public var replaced: Range<Int>
        /// … by these blocks of the new one (everything else is unchanged).
        public var replacement: Range<Int>
        /// Where the caret goes: right after the inserted text.
        public var caret: ScreenplayTextPosition
    }

    /// Replaces the selection with `inserted`.
    ///
    /// - One block of the same element as the paragraph (or into an empty paragraph) is
    ///   inserted inline, like pasting a line.
    /// - Otherwise the paragraph is split at the selection: the text before keeps its
    ///   paragraph, the blocks follow as their own paragraphs, then the text after (keeping
    ///   its element). Empty halves are dropped, so inserting at a paragraph edge adds no
    ///   blank paragraphs.
    /// - No blocks deletes the selection (joining the first and last paragraph).
    public static func insert(_ inserted: [ScreenplayBlock], into doc: [ScreenplayBlock], at selection: ScreenplaySelection) -> Result {
        let doc = doc.isEmpty ? [ScreenplayBlock(type: .action, text: "")] : doc
        let start = clamp(selection.start, in: doc), end = clamp(selection.end, in: doc)
        let first = doc[start.block], last = doc[end.block]
        let before = prefix(first.text, start.offset), after = suffix(last.text, from: end.offset)
        let replaced = start.block..<(end.block + 1)
        // Bold/italic/underline of the parts that stay.
        let beforeMarks = ScreenplayMarks.slice(first.marks, from: 0, to: start.offset)
        let afterMarks = ScreenplayMarks.slice(last.marks, from: end.offset, to: last.text.utf16.count)
        func block(_ base: ScreenplayBlock, text: String, marks: [ScreenplayMark]) -> ScreenplayBlock {
            var b = base
            b.text = text
            b.marks = ScreenplayMarks.normalized(marks, length: text.utf16.count)
            return b
        }

        var region: [ScreenplayBlock]
        let caret: ScreenplayTextPosition
        if inserted.isEmpty {
            let joined = block(first, text: before + after,
                               marks: beforeMarks + ScreenplayMarks.shifted(afterMarks, by: before.utf16.count))
            region = [joined]
            caret = ScreenplayTextPosition(block: start.block, offset: before.utf16.count)
        } else if inserted.count == 1,
                  first.element == inserted[0].element || (before.isEmpty && after.isEmpty) {
            let base = before.isEmpty && after.isEmpty ? inserted[0] : first
            let middle = before.utf16.count + inserted[0].text.utf16.count
            let joined = block(base, text: before + inserted[0].text + after,
                               marks: beforeMarks + ScreenplayMarks.shifted(inserted[0].marks, by: before.utf16.count)
                                   + ScreenplayMarks.shifted(afterMarks, by: middle))
            region = [joined]
            caret = ScreenplayTextPosition(block: start.block, offset: (before + inserted[0].text).utf16.count)
        } else {
            region = []
            if !before.isEmpty {
                region.append(block(first, text: before, marks: beforeMarks))
            }
            region += inserted
            let lastInserted = start.block + region.count - 1
            if !after.isEmpty {
                var tail = block(last, text: after, marks: afterMarks)
                // Heading attributes (int/ext, location) belong to the heading's start.
                if tail.element == .sceneHeading, !before.isEmpty || start.block != end.block { tail.attrs = [:] }
                region.append(tail)
            }
            caret = ScreenplayTextPosition(block: lastInserted, offset: region[lastInserted - start.block].text.utf16.count)
        }

        var blocks = doc
        blocks.replaceSubrange(replaced, with: region)
        return Result(blocks: blocks, replaced: replaced, replacement: start.block..<(start.block + region.count), caret: caret)
    }

    /// The selected text as blocks (partial first/last paragraphs trimmed, empty ones
    /// dropped), e.g. for stashing the selection.
    public static func selectedBlocks(in doc: [ScreenplayBlock], selection: ScreenplaySelection) -> [ScreenplayBlock] {
        guard !doc.isEmpty, !selection.isEmpty else { return [] }
        let start = clamp(selection.start, in: doc), end = clamp(selection.end, in: doc)
        var out: [ScreenplayBlock] = []
        for i in start.block...end.block {
            var block = doc[i]
            let from = i == start.block ? start.offset : 0
            let to = i == end.block ? end.offset : block.text.utf16.count
            block.marks = ScreenplayMarks.normalized(ScreenplayMarks.slice(block.marks, from: from, to: to), length: max(0, to - from))
            block.text = slice(block.text, from, to)
            if !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(block) }
        }
        return out
    }

    /// The heading of the scene containing `position` ("" before the first heading).
    public static func sceneHeading(in doc: [ScreenplayBlock], at position: ScreenplayTextPosition) -> String {
        guard !doc.isEmpty else { return "" }
        let i = min(max(position.block, 0), doc.count - 1)
        return doc[...i].last { $0.element == .sceneHeading }?.text ?? ""
    }

    // MARK: UTF-16 helpers

    private static func clamp(_ p: ScreenplayTextPosition, in doc: [ScreenplayBlock]) -> ScreenplayTextPosition {
        let block = min(max(p.block, 0), doc.count - 1)
        return ScreenplayTextPosition(block: block, offset: min(max(p.offset, 0), doc[block].text.utf16.count))
    }

    private static func slice(_ s: String, _ from: Int, _ to: Int) -> String {
        let u = s.utf16
        let a = u.index(u.startIndex, offsetBy: from), b = u.index(u.startIndex, offsetBy: max(from, to))
        return String(u[a..<b]) ?? String(decoding: Array(u[a..<b]), as: UTF16.self)
    }

    private static func prefix(_ s: String, _ n: Int) -> String { slice(s, 0, n) }
    private static func suffix(_ s: String, from n: Int) -> String { slice(s, n, s.utf16.count) }
}
