import Foundation

/// Inline formatting in a screenplay block: bold, italic or underline over a UTF-16 range of
/// the block's text (a line break counts as one character). The bridge stores it as the web
/// editor's TipTap marks, so both clients and the stored JSON agree.
public struct ScreenplayMark: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable, Comparable {
        case bold, italic, underline

        /// Fountain's emphasis marker (`**bold**`, `*italic*`, `_underline_`).
        public var fountainMarker: String {
            switch self {
            case .bold: "**"
            case .italic: "*"
            case .underline: "_"
            }
        }

        public static func < (a: Kind, b: Kind) -> Bool {
            allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
        }
    }

    public var kind: Kind
    public var from: Int
    public var to: Int

    public init(_ kind: Kind, from: Int, to: Int) {
        self.kind = kind
        self.from = from
        self.to = to
    }

    public var range: NSRange { NSRange(location: from, length: to - from) }

    private enum CodingKeys: String, CodingKey { case kind = "type", from, to }
}

public enum ScreenplayMarks {
    /// Sorted, clipped to `length`, empty ranges dropped, overlapping or touching ranges of the
    /// same kind merged. Equal formatting always gives equal lists (blocks compare by value).
    public static func normalized(_ marks: [ScreenplayMark], length: Int) -> [ScreenplayMark] {
        var out: [ScreenplayMark] = []
        for kind in ScreenplayMark.Kind.allCases {
            let ranges = marks.filter { $0.kind == kind }
                .map { (max(0, min(length, $0.from)), max(0, min(length, $0.to))) }
                .filter { $0.1 > $0.0 }
                .sorted { $0.0 < $1.0 }
            var merged: [(Int, Int)] = []
            for r in ranges {
                if let last = merged.last, r.0 <= last.1 { merged[merged.count - 1].1 = max(last.1, r.1) } else { merged.append(r) }
            }
            out += merged.map { ScreenplayMark(kind, from: $0.0, to: $0.1) }
        }
        return out.sorted { ($0.from, $0.to, $0.kind) < ($1.from, $1.to, $1.kind) }
    }

    /// True when every character of `range` has `kind` (an empty range: the character before it).
    public static func covers(_ marks: [ScreenplayMark], kind: ScreenplayMark.Kind, range: NSRange) -> Bool {
        let spans = marks.filter { $0.kind == kind }
        if range.length == 0 {
            return spans.contains { $0.from < range.location && range.location <= $0.to }
        }
        var position = range.location
        for span in spans.sorted(by: { $0.from < $1.from }) where span.to > position {
            if span.from > position { return false }
            position = span.to
            if position >= NSMaxRange(range) { return true }
        }
        return false
    }

    /// Adds `kind` over `range`, or removes it when the whole range already has it (as ⌘B does).
    public static func toggling(_ kind: ScreenplayMark.Kind, in range: NSRange, of marks: [ScreenplayMark], length: Int) -> [ScreenplayMark] {
        guard range.length > 0 else { return marks }
        if covers(marks, kind: kind, range: range) {
            return removing(kind, in: range, from: marks, length: length)
        }
        return normalized(marks + [ScreenplayMark(kind, from: range.location, to: NSMaxRange(range))], length: length)
    }

    public static func removing(_ kind: ScreenplayMark.Kind, in range: NSRange, from marks: [ScreenplayMark], length: Int) -> [ScreenplayMark] {
        var out: [ScreenplayMark] = []
        for m in marks {
            guard m.kind == kind, m.to > range.location, m.from < NSMaxRange(range) else { out.append(m); continue }
            if m.from < range.location { out.append(ScreenplayMark(kind, from: m.from, to: range.location)) }
            if m.to > NSMaxRange(range) { out.append(ScreenplayMark(kind, from: NSMaxRange(range), to: m.to)) }
        }
        return normalized(out, length: length)
    }

    /// The marks of the UTF-16 range `from..<to`, relative to `from` (for a slice of the text).
    public static func slice(_ marks: [ScreenplayMark], from: Int, to: Int) -> [ScreenplayMark] {
        marks.compactMap { m in
            let a = max(m.from, from), b = min(m.to, to)
            return b > a ? ScreenplayMark(m.kind, from: a - from, to: b - from) : nil
        }
    }

    /// Marks moved `by` characters (for text placed after other text).
    public static func shifted(_ marks: [ScreenplayMark], by delta: Int) -> [ScreenplayMark] {
        marks.map { ScreenplayMark($0.kind, from: $0.from + delta, to: $0.to + delta) }
    }

    // MARK: Fountain

    /// The block text with Fountain emphasis: `**bold**`, `*italic*`, `_underline_`, and literal
    /// `*` and `_` escaped with a backslash. Markers hug the text (spaces at the edge of a run
    /// stay outside) and never cross a line break, so Fountain readers see the same emphasis.
    public static func fountain(_ text: String, marks: [ScreenplayMark]) -> String {
        let chars = Array(text.utf16)
        let isSpace: (UInt16) -> Bool = { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0xA0 }
        // Each run split at line breaks and trimmed of white space.
        var styles = [Set<ScreenplayMark.Kind>](repeating: [], count: chars.count)
        for m in normalized(marks, length: chars.count) {
            var start = m.from
            while start < m.to {
                var end = start
                while end < m.to, chars[end] != 0x0A { end += 1 }
                var a = start, b = end
                while a < b, isSpace(chars[a]) { a += 1 }
                while b > a, isSpace(chars[b - 1]) { b -= 1 }
                for i in a..<b { styles[i].insert(m.kind) }
                start = end + 1
            }
        }
        var out = ""
        var stack: [ScreenplayMark.Kind] = []
        func transition(to next: Set<ScreenplayMark.Kind>, opening: Bool = true) {
            // Close down to the first open style that ends here, then open what starts.
            if let firstEnding = stack.firstIndex(where: { !next.contains($0) }) {
                while stack.count > firstEnding { out += stack.removeLast().fountainMarker }
            }
            // An opening marker must touch text, so before a space it waits for the next word.
            guard opening else { return }
            for kind in ScreenplayMark.Kind.allCases.sorted(by: { order($0) < order($1) }) where next.contains(kind) && !stack.contains(kind) {
                stack.append(kind)
                out += kind.fountainMarker
            }
        }
        var utf16Index = 0
        for scalar in text.unicodeScalars {
            let width = scalar.utf16.count
            let space = scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\u{A0}"
            transition(to: utf16Index < styles.count ? styles[utf16Index] : [], opening: !space)
            if scalar == "*" || scalar == "_" { out += "\\" }
            out.unicodeScalars.append(scalar)
            utf16Index += width
        }
        transition(to: [])
        return out
    }

    /// Outermost first: underline, then bold, then italic (`_**…**_`, `***both***`).
    private static func order(_ kind: ScreenplayMark.Kind) -> Int {
        switch kind {
        case .underline: 0
        case .bold: 1
        case .italic: 2
        }
    }

    /// Reads Fountain emphasis back: the text without markers and the marks they made. A marker
    /// only counts when it hugs text (`*` before a letter opens, after one closes) and has a
    /// partner on the same line; `\*` and `\_` are literal characters.
    public static func parsingFountain(_ source: String) -> (text: String, marks: [ScreenplayMark]) {
        guard source.contains("*") || source.contains("_") || source.contains("\\") else { return (source, []) }
        enum Token { case text(String), marker(Set<ScreenplayMark.Kind>, String) }
        var tokens: [Token] = []
        let chars = Array(source)
        var i = 0
        var literal = ""
        func flush() { if !literal.isEmpty { tokens.append(.text(literal)); literal = "" } }
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count, chars[i + 1] == "*" || chars[i + 1] == "_" {
                literal.append(chars[i + 1]); i += 2; continue
            }
            if c == "*" {
                var n = 0
                while i + n < chars.count, chars[i + n] == "*", n < 3 { n += 1 }
                flush()
                let kinds: Set<ScreenplayMark.Kind> = n == 3 ? [.bold, .italic] : n == 2 ? [.bold] : [.italic]
                tokens.append(.marker(kinds, String(repeating: "*", count: n)))
                i += n; continue
            }
            if c == "_" {
                flush(); tokens.append(.marker([.underline], "_")); i += 1; continue
            }
            literal.append(c); i += 1
        }
        flush()

        func neighbour(_ index: Int, before: Bool) -> Character? {
            var j = before ? index - 1 : index + 1
            while j >= 0, j < tokens.count {
                if case .text(let s) = tokens[j] { return before ? s.last : s.first }
                j += before ? -1 : 1
            }
            return nil
        }
        func hugs(_ c: Character?) -> Bool { c.map { !$0.isWhitespace } ?? false }
        /// A later marker on the same line that can close `kind`.
        func hasCloser(after index: Int, kind: ScreenplayMark.Kind) -> Bool {
            var j = index + 1
            while j < tokens.count {
                switch tokens[j] {
                case .text(let s): if s.contains("\n") { return false }
                case .marker(let kinds, _): if kinds.contains(kind), hugs(neighbour(j, before: true)) { return true }
                }
                j += 1
            }
            return false
        }

        var text = ""
        var length = 0
        var open: [ScreenplayMark.Kind: Int] = [:]
        var marks: [ScreenplayMark] = []
        for (index, token) in tokens.enumerated() {
            switch token {
            case .text(let s):
                if s.contains("\n") {
                    // Emphasis does not cross a line break: close what is still open as literal text.
                    open.removeAll()
                }
                text += s
                length += s.utf16.count
            case .marker(let kinds, let raw):
                var used: Set<ScreenplayMark.Kind> = []
                for kind in kinds.sorted() {
                    if let start = open[kind] {
                        if hugs(neighbour(index, before: true)) {
                            marks.append(ScreenplayMark(kind, from: start, to: length))
                            open[kind] = nil
                            used.insert(kind)
                        }
                    } else if hugs(neighbour(index, before: false)), hasCloser(after: index, kind: kind) {
                        open[kind] = length
                        used.insert(kind)
                    }
                }
                if used.count < kinds.count {
                    // What did not open or close stays as typed (`2 * 3`, a lone `_`).
                    let literalText = used.isEmpty ? raw : kinds.subtracting(used).sorted().map(\.fountainMarker).joined()
                    text += literalText
                    length += literalText.utf16.count
                }
            }
        }
        return (text, normalized(marks, length: length))
    }
}
