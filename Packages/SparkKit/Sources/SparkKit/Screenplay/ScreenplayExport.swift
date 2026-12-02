import Foundation

/// Writes a screenplay out of the app: Fountain and Final Draft XML, as the web client's
/// `lib/screenplay/fountain.ts` does. (PDF is drawn by the app; it needs fonts and layout.)
public enum ScreenplayExport {
    public enum Format: String, CaseIterable, Identifiable, Sendable {
        case fountain, fdx, pdf
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .fountain: "Fountain"
            case .fdx: "Final Draft (FDX)"
            case .pdf: "PDF"
            }
        }
        public var fileExtension: String { rawValue }
    }

    /// A file name that is safe on disk (`ExportFileName.safe`); an empty name is "Manus".
    public static func fileName(for scriptName: String, format: Format) -> String {
        ExportFileName.file(scriptName, ext: format.fileExtension, fallback: L("screenplay.fileName.default"))
    }

    // MARK: Fountain

    private static var headingPrefix: Regex<(Substring, Substring)> { /^(INT\.\/EXT\.|INT\/EXT|INT\.|EXT\.|EST\.|I\/E)[\s.]?/.ignoresCase() }

    /// Fountain text. Elements Fountain would not recognise from their text alone are forced
    /// (`.` heading, `>` transition, `@` character), so the file reads back as the same elements.
    public static func fountain(_ blocks: [ScreenplayBlock], title: String? = nil) -> String {
        var lines: [String] = []
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("Title: \(title.replacingOccurrences(of: "\n", with: " "))")
            lines.append("")
        }
        var previous: ScreenplayElement?
        func blank() { if let last = lines.last, !last.isEmpty { lines.append("") } }
        for block in blocks {
            let element = block.element
            // With bold/italic/underline as Fountain emphasis (markers survive upper-casing).
            let text = fountainText(block)
            let plain = block.text.trimmingCharacters(in: .whitespaces)
            switch element {
            case .sceneHeading:
                blank()
                let upper = text.uppercased()
                lines.append(upper.firstMatch(of: headingPrefix) != nil ? upper : ".\(upper)")
                lines.append("")
            case .action:
                blank()
                // A paragraph that would read as another element is kept as action by a leading "!".
                var parts = text.components(separatedBy: "\n").map { $0.isEmpty ? "  " : $0 }
                let first = parts[0]
                let cueLike = parts.count > 1 && first == first.uppercased() && first.contains { $0.isLetter }
                if looksSpecial(first) || cueLike || first.hasPrefix("!") { parts[0] = "!\(first)" }
                lines.append(contentsOf: parts)
            case .character:
                blank()
                let upper = text.uppercased()
                let plain = upper.contains { $0.isLetter } && upper.first?.isLetter == true
                lines.append(plain ? upper : "@\(upper)")
            case .dialogue:
                if previous == nil || previous == .action || previous == .sceneHeading || previous == .transition { blank() }
                // A blank line inside dialogue would end it; Fountain keeps it with two spaces.
                lines.append(contentsOf: text.components(separatedBy: "\n").map { $0.isEmpty ? "  " : $0 })
            case .parenthetical:
                lines.append(plain.hasPrefix("(") && plain.hasSuffix(")") ? text : "(\(text))")
            case .transition:
                blank()
                let upper = text.uppercased()
                lines.append(upper.hasSuffix("TO:") ? upper : "> \(upper)")
                lines.append("")
            }
            previous = element
        }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The block's text trimmed of surrounding spaces, with its marks as Fountain emphasis.
    static func fountainText(_ block: ScreenplayBlock) -> String {
        let ns = block.text as NSString
        var start = 0, end = ns.length
        while start < end, ns.character(at: start) == 0x20 || ns.character(at: start) == 0x09 { start += 1 }
        while end > start, ns.character(at: end - 1) == 0x20 || ns.character(at: end - 1) == 0x09 { end -= 1 }
        let trimmed = ns.substring(with: NSRange(location: start, length: end - start))
        let marks = block.marks.map { ScreenplayMark($0.kind, from: $0.from - start, to: $0.to - start) }
        return ScreenplayMarks.fountain(trimmed, marks: marks)
    }

    private static func looksSpecial(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return false }
        if t.firstMatch(of: headingPrefix) != nil { return true }
        if t.hasPrefix(".") && !t.hasPrefix("..") && t.count > 1 { return true }
        if t.hasPrefix(">") || t.hasPrefix("@") { return true }
        if t.hasSuffix("TO:"), t == t.uppercased() { return true }
        return false
    }

    // MARK: Final Draft

    private static func fdxType(_ element: ScreenplayElement) -> String {
        switch element {
        case .sceneHeading: "Scene Heading"
        case .action: "Action"
        case .character: "Character"
        case .dialogue: "Dialogue"
        case .parenthetical: "Parenthetical"
        case .transition: "Transition"
        }
    }

    public static func xmlEscaped(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            // Control characters other than tab/newline are not allowed in XML 1.0.
            case let c where c.value < 32 && c != "\n" && c != "\t": break
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Final Draft XML with one paragraph per block (same layout as the web export, which the
    /// server's FDX import and Final Draft both read).
    public static func fdx(_ blocks: [ScreenplayBlock], title: String) -> String {
        var paragraphs = ""
        for block in blocks {
            var text = block.text
            let element = block.element
            if element == .parenthetical {
                let t = text.trimmingCharacters(in: .whitespaces)
                text = t.hasPrefix("(") && t.hasSuffix(")") ? t : "(\(t))"
            } else if element == .sceneHeading || element == .character || element == .transition {
                text = text.uppercased()
            }
            paragraphs += "    <Paragraph Type=\"\(fdxType(element))\">\n\(fdxRuns(block, text: text))    </Paragraph>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <FinalDraft DocumentType="Script" Template="No" Version="5">
          <Content>
        \(paragraphs)  </Content>
          <TitlePage>
            <Content>
              <Paragraph Type="Title Page">
                <Text>\(xmlEscaped(title))</Text>
              </Paragraph>
            </Content>
          </TitlePage>
        </FinalDraft>

        """
    }

    /// `<Text>` runs for a paragraph; formatted stretches get Final Draft's `Style="Bold+Italic+Underline"`.
    /// `text` is the block text as written out (a parenthetical may have gained its brackets).
    static func fdxRuns(_ block: ScreenplayBlock, text: String) -> String {
        guard !block.marks.isEmpty else { return "      <Text>\(xmlEscaped(text))</Text>\n" }
        let ns = text as NSString
        // Marks follow the block text; a parenthetical is trimmed and may get a bracket in front.
        var shift = 0
        if block.element == .parenthetical {
            let leading = block.text.prefix { $0 == " " || $0 == "\t" }.utf16.count
            let trimmed = block.text.trimmingCharacters(in: .whitespaces)
            shift = (trimmed.hasPrefix("(") && trimmed.hasSuffix(")") ? 0 : 1) - leading
        }
        var styles = [Set<ScreenplayMark.Kind>](repeating: [], count: ns.length)
        for m in block.marks {
            let a = max(0, min(ns.length, m.from + shift)), b = max(a, min(ns.length, m.to + shift))
            for i in a..<b { styles[i].insert(m.kind) }
        }
        var out = "", start = 0
        while start < ns.length {
            var end = start
            while end < ns.length, styles[end] == styles[start] { end += 1 }
            let run = xmlEscaped(ns.substring(with: NSRange(location: start, length: end - start)))
            let names = styles[start].sorted().map { kind -> String in
                switch kind { case .bold: "Bold"; case .italic: "Italic"; case .underline: "Underline" }
            }
            out += names.isEmpty ? "      <Text>\(run)</Text>\n" : "      <Text Style=\"\(names.joined(separator: "+"))\">\(run)</Text>\n"
            start = end
        }
        return out
    }

    /// The text file for a format (`nil` for PDF, which the app draws).
    public static func data(_ blocks: [ScreenplayBlock], title: String, format: Format) -> Data? {
        switch format {
        case .fountain: Data(fountain(blocks, title: title).utf8)
        case .fdx: Data(fdx(blocks, title: title).utf8)
        case .pdf: nil
        }
    }
}
