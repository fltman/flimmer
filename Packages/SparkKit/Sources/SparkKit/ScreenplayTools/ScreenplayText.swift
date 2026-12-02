import Foundation

/// Plain-text conversions for the screenplay tools: blocks → Fountain-like text (what the
/// LLM endpoints read), text → blocks (imports and AI rewrites), and blocks → TipTap JSON
/// (what branches store, matching the server's Hocuspocus schema).
public enum ScreenplayText {
    /// Fountain-style plain text: scene headings and cues upper-cased, a blank line between
    /// paragraphs, dialogue/parentheticals directly under their cue.
    public static func plainText(from blocks: [ScreenplayBlock]) -> String {
        var out = ""
        for (i, block) in blocks.enumerated() {
            let element = block.element
            var text = block.text
            switch element {
            case .sceneHeading, .character, .transition: text = text.uppercased()
            case .parenthetical:
                let t = text.trimmingCharacters(in: .whitespaces)
                text = t.hasPrefix("(") ? t : "(\(t))"
            default: break
            }
            if i > 0 {
                let tight = element == .dialogue || element == .parenthetical
                out += tight ? "\n" : "\n\n"
            }
            out += text
        }
        return out
    }

    /// Parses Fountain (or plain screenplay-formatted text) into blocks. Recognises scene
    /// headings (`INT.`/`EXT.`/`I/E`/`INT/EXT`, or a forced `.HEADING`), transitions
    /// (`… TO:`, `>`), upper-case character cues followed by dialogue and parentheticals.
    /// Everything else is action. Title-page keys and `[[notes]]`/boneyard are dropped.
    public static func blocks(fromFountain text: String) -> [ScreenplayBlock] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let paragraphs = stripNoise(normalized)
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var blocks: [ScreenplayBlock] = []
        for (index, paragraph) in paragraphs.enumerated() {
            let lines = paragraph.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = lines.first else { continue }
            if index == 0, isTitlePage(lines) { continue }
            if lines.count == 1, let heading = sceneHeading(first) {
                blocks.append(ScreenplayBlock(type: .sceneHeading, text: heading))
            } else if lines.count == 1, let transition = transition(first) {
                blocks.append(ScreenplayBlock(type: .transition, text: transition))
            } else if lines.count >= 2, let cue = characterCue(first) {
                blocks.append(ScreenplayBlock(type: .character, text: cue))
                var dialogue: [String] = []
                func flush() {
                    if !dialogue.isEmpty { blocks.append(ScreenplayBlock(type: .dialogue, text: dialogue.joined(separator: "\n"))) }
                    dialogue = []
                }
                for line in lines.dropFirst() where !line.isEmpty {
                    if line.hasPrefix("("), line.hasSuffix(")") {
                        flush()
                        blocks.append(ScreenplayBlock(type: .parenthetical, text: line))
                    } else {
                        dialogue.append(line)
                    }
                }
                flush()
            } else {
                let action = first.hasPrefix("!") ? [String(first.dropFirst())] + lines.dropFirst() : lines
                blocks.append(ScreenplayBlock(type: .action, text: action.joined(separator: "\n")))
            }
        }
        // Fountain emphasis (`**bold**`, `*italic*`, `_underline_`) becomes marks.
        return blocks.map { block in
            let (text, marks) = ScreenplayMarks.parsingFountain(block.text)
            guard text != block.text || !marks.isEmpty else { return block }
            return ScreenplayBlock(type: block.element, text: text, attrs: block.attrs, marks: marks)
        }
    }

    private static func stripNoise(_ text: String) -> String {
        var t = text
        // Boneyard /* … */ and notes [[ … ]].
        while let start = t.range(of: "/*"), let end = t.range(of: "*/", range: start.upperBound..<t.endIndex) {
            t.removeSubrange(start.lowerBound..<end.upperBound)
        }
        while let start = t.range(of: "[["), let end = t.range(of: "]]", range: start.upperBound..<t.endIndex) {
            t.removeSubrange(start.lowerBound..<end.upperBound)
        }
        // Section (#) and synopsis (=) lines are outline-only.
        return t.components(separatedBy: "\n")
            .filter { line in
                let s = line.trimmingCharacters(in: .whitespaces)
                return !(s.hasPrefix("#") || (s.hasPrefix("=") && !s.hasPrefix("===")))
            }
            .joined(separator: "\n")
    }

    private static let titleKeys = ["title:", "credit:", "author:", "authors:", "source:", "draft date:", "contact:", "copyright:", "notes:"]

    private static func isTitlePage(_ lines: [String]) -> Bool {
        guard let first = lines.first?.lowercased() else { return false }
        return titleKeys.contains { first.hasPrefix($0) }
    }

    private static let headingPrefixes = ["INT./EXT.", "INT/EXT.", "INT/EXT ", "I/E.", "I/E ", "INT.", "EXT.", "EST.", "INT ", "EXT "]

    static func sceneHeading(_ line: String) -> String? {
        if line.hasPrefix("."), !line.hasPrefix("..") { return String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
        let upper = line.uppercased()
        guard headingPrefixes.contains(where: { upper.hasPrefix($0) }) else { return nil }
        return line
    }

    static func transition(_ line: String) -> String? {
        if line.hasPrefix(">"), !line.hasSuffix("<") { return String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard line == line.uppercased(), line.hasSuffix("TO:") || line == "FADE OUT." || line == "FADE IN:" else { return nil }
        return line
    }

    static func characterCue(_ line: String) -> String? {
        if line.hasPrefix("@") { return String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
        // Name part before an extension like (V.O.) or (CONT'D) must be upper-case with a letter.
        let name = line.split(separator: "(", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? line
        guard !name.isEmpty, name == name.uppercased(), name.contains(where: \.isLetter),
              !name.hasSuffix(":"), name.count <= 40, sceneHeading(line) == nil else { return nil }
        return line.hasSuffix("^") ? String(line.dropLast()).trimmingCharacters(in: .whitespaces) : line
    }

    /// Fenced code blocks in an LLM reply (```screenplay … ``` and plain ``` … ```).
    public static func fencedBlocks(in message: String) -> [String] {
        var result: [String] = []
        var current: [String]?
        for line in message.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let body = current {
                    result.append(body.joined(separator: "\n").trimmingCharacters(in: .newlines))
                    current = nil
                } else {
                    current = []
                }
            } else if current != nil {
                current?.append(line)
            }
        }
        if let body = current, !body.isEmpty { result.append(body.joined(separator: "\n").trimmingCharacters(in: .newlines)) }
        return result.filter { !$0.isEmpty }
    }
}

// MARK: - Scenes inside a block list

/// A scene of the live script: its heading and the block range up to the next heading.
public struct ScreenplaySceneRange: Sendable, Identifiable, Hashable {
    /// Ordinal (0 = text before the first heading, if any).
    public var id: Int
    public var heading: String
    public var range: Range<Int>

    public static func scenes(in blocks: [ScreenplayBlock]) -> [ScreenplaySceneRange] {
        var result: [ScreenplaySceneRange] = []
        var start = 0
        var heading: String?
        func close(at end: Int) {
            guard end > start else { return }
            result.append(ScreenplaySceneRange(id: result.count, heading: heading ?? L("screenplay.scene.opening"), range: start..<end))
        }
        for (i, block) in blocks.enumerated() where block.element == .sceneHeading {
            close(at: i)
            start = i
            heading = block.text
        }
        close(at: blocks.count)
        return result
    }

    static func normalize(_ heading: String) -> String {
        heading.uppercased().replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-–—"))
    }
}

/// Where AI-rewritten text goes in the live script. Applied locally, then pushed through
/// `ScreenplaySession.replaceAll(with:)` by the app.
public enum ScreenplayReplacement: Sendable, Hashable {
    /// Scenes in the new text replace scenes with the same heading; unmatched ones are appended.
    case matchingScenes
    case scene(Int)
    case wholeScript
    case append

    public func apply(_ newBlocks: [ScreenplayBlock], to blocks: [ScreenplayBlock]) -> [ScreenplayBlock] {
        switch self {
        case .wholeScript:
            return newBlocks
        case .append:
            return blocks + newBlocks
        case .scene(let id):
            guard let scene = ScreenplaySceneRange.scenes(in: blocks).first(where: { $0.id == id }) else { return blocks + newBlocks }
            var result = blocks
            result.replaceSubrange(scene.range, with: newBlocks)
            return result
        case .matchingScenes:
            var result = blocks
            var appended: [ScreenplayBlock] = []
            // Replace from the end so earlier ranges stay valid.
            var replacements: [(Range<Int>, [ScreenplayBlock])] = []
            for incoming in ScreenplaySceneRange.scenes(in: newBlocks) {
                let part = Array(newBlocks[incoming.range])
                let key = ScreenplaySceneRange.normalize(incoming.heading)
                if part.first?.element == .sceneHeading,
                   let target = ScreenplaySceneRange.scenes(in: blocks).first(where: {
                       ScreenplaySceneRange.normalize($0.heading) == key && blocks[$0.range.lowerBound].element == .sceneHeading
                   }),
                   !replacements.contains(where: { $0.0 == target.range }) {
                    replacements.append((target.range, part))
                } else {
                    appended += part
                }
            }
            for (range, part) in replacements.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
                result.replaceSubrange(range, with: part)
            }
            return result + appended
        }
    }

    /// True when `.matchingScenes` would find at least one existing scene to replace.
    public static func hasMatchingScenes(_ newBlocks: [ScreenplayBlock], in blocks: [ScreenplayBlock]) -> Bool {
        let existing = Set(ScreenplaySceneRange.scenes(in: blocks).filter { blocks[$0.range.lowerBound].element == .sceneHeading }
            .map { ScreenplaySceneRange.normalize($0.heading) })
        return ScreenplaySceneRange.scenes(in: newBlocks).contains {
            newBlocks[$0.range.lowerBound].element == .sceneHeading && existing.contains(ScreenplaySceneRange.normalize($0.heading))
        }
    }
}

// MARK: - TipTap JSON

public extension ScreenplayJSON {
    /// TipTap document for blocks (inverse of `blocks(from:)`): line breaks become `hardBreak`
    /// nodes and empty paragraphs get no `content`, as ProseMirror requires.
    static func document(from blocks: [ScreenplayBlock]) -> JSONValue {
        let nodes: [JSONValue] = blocks.map { block in
            var node: [String: JSONValue] = ["type": .string(block.type)]
            if !block.attrs.isEmpty { node["attrs"] = .object(block.attrs) }
            var inline: [JSONValue] = []
            let lines = block.text.components(separatedBy: "\n")
            var offset = 0
            for (i, line) in lines.enumerated() {
                if i > 0 { inline.append(.object(["type": "hardBreak"])); offset += 1 }
                inline += textNodes(line, at: offset, marks: block.marks)
                offset += (line as NSString).length
            }
            if !inline.isEmpty { node["content"] = .array(inline) }
            return .object(node)
        }
        return .object(["type": "doc", "content": .array(nodes)])
    }

    /// TipTap text nodes for one line starting at `offset` in the block, split where the
    /// formatting changes (`marks: [{type: "bold"}]`, as the web editor stores them).
    private static func textNodes(_ line: String, at offset: Int, marks: [ScreenplayMark]) -> [JSONValue] {
        let ns = line as NSString
        guard ns.length > 0 else { return [] }
        guard !marks.isEmpty else { return [.object(["type": "text", "text": .string(line)])] }
        var cuts = Set([0, ns.length])
        for m in marks {
            for p in [m.from - offset, m.to - offset] where p > 0 && p < ns.length { cuts.insert(p) }
        }
        let points = cuts.sorted()
        var nodes: [JSONValue] = []
        for (a, b) in zip(points, points.dropFirst()) {
            var node: [String: JSONValue] = ["type": "text", "text": .string(ns.substring(with: NSRange(location: a, length: b - a)))]
            let kinds = marks.filter { $0.from - offset <= a && $0.to - offset >= b }.map(\.kind)
            let sorted = Array(Set(kinds)).sorted()
            if !sorted.isEmpty { node["marks"] = .array(sorted.map { .object(["type": .string($0.rawValue)]) }) }
            nodes.append(.object(node))
        }
        return nodes
    }

    /// The `content` text column as the server derives it (one line per non-empty block).
    static func textContent(of blocks: [ScreenplayBlock]) -> String {
        blocks.map { $0.text.replacingOccurrences(of: "\n", with: "") }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
