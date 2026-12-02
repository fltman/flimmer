import Foundation
import Testing

/// Selectable text never carries an accessibility label, value or hint of its own.
///
/// In a sibling app, `.textSelection(.enabled)` and `.accessibilityLabel` on the same view sent
/// SwiftUI into endless recursion as soon as an assistive technology read the text: a crash for
/// every VoiceOver user. The name belongs on a group around the text (`SelectableTextGroup` in
/// the app). This reads the sources, since the app target has no unit tests of its own.
@Suite struct SelectableTextLabelTests {
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let named = [".accessibilityLabel", ".accessibilityValue", ".accessibilityHint"]

    /// Every modifier chain that makes text selectable and also names it, as "file:line".
    static func offenders(in source: String, file: String) -> [String] {
        let lines = source.components(separatedBy: "\n")
        var found: [String] = []
        for (index, line) in lines.enumerated() where line.contains(".textSelection(.enabled)") {
            // The chain: the lines around it that start with a modifier, and the line it hangs on.
            var first = index
            while first > 0, lines[first].trimmingCharacters(in: .whitespaces).hasPrefix(".") { first -= 1 }
            var last = index
            while last + 1 < lines.count, lines[last + 1].trimmingCharacters(in: .whitespaces).hasPrefix(".") { last += 1 }
            let chain = lines[first...last].joined(separator: "\n")
            if named.contains(where: chain.contains) { found.append("\(file):\(index + 1)") }
        }
        return found
    }

    static func swiftFiles(under folder: String) -> [URL] { SourceCorpus.urls(under: folder) }

    @Test func noSelectableTextHasANameOfItsOwn() throws {
        var files = 0, uses = 0, found: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for url in Self.swiftFiles(under: folder) {
                let source = try SourceCorpus.text(at: url)
                files += 1
                uses += source.components(separatedBy: ".textSelection(.enabled)").count - 1
                found += Self.offenders(in: source, file: url.lastPathComponent)
            }
        }
        #expect(files > 100 && uses > 20, "the sources were read (\(files) files, \(uses) uses of selectable text)")
        #expect(found.isEmpty, "selectable text with a label, value or hint of its own: \(found)")
    }

    /// The check catches the forms that were in the app before the fix, and leaves the fix alone.
    @Test func theCheckCatchesTheOldForms() {
        let old = """
                    Text(text)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(nil)
                        .accessibilityLabel("Text till din agent")
                        .accessibilityValue(text)
        """
        let oneLine = """
                    Text(names).font(.caption.monospaced())
                        .lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                        .accessibilityLabel("Saknade filer")
        """
        let fixed = """
                    SelectableTextGroup(label: "Text till din agent", value: text) {
                        Text(text)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(nil)
                    }
        """
        #expect(Self.offenders(in: old, file: "old.swift") == ["old.swift:3"])
        #expect(Self.offenders(in: oneLine, file: "one.swift") == ["one.swift:2"])
        #expect(Self.offenders(in: fixed, file: "fixed.swift").isEmpty)
    }
}
