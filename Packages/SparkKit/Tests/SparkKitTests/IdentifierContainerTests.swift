import Foundation
import Testing

// AN IDENTIFIER ON A CONTAINER MUST NOT REPLACE ITS CHILDREN'S.
//
// `.accessibilityIdentifier` on a plain stack (or a scroll view, a list…) is handed to every
// child and replaces theirs: seen on screen twice (the export question had no
// `exportPreflight.cancel`, the lightbox no `lightbox.close`). The cure is one line before it:
// `.accessibilityElement(children: .contain)`, which makes the container an element of its own.
//
// The app has no unit-test target, so this reads its sources. It is a rule about how the code
// is written, checked by the lines' indentation (the house style: a modifier chain starts at
// the indentation of the view it belongs to, or one step in), and catches the obvious form:
//   1. an identifier on ANY view whose own lines contain another identifier (a child's), and
//   2. an identifier on a stack, scroll view, list, form, grid or ContentUnavailableView,
// without `.accessibilityElement(` in the same chain. Controls whose children live
// elsewhere (a Menu's items) or are their own label (Button, Picker) are left out of rule 1.
// What it cannot see: a child identifier set in another function or view (rule 2 covers the
// usual containers for that), and a custom view used as a container.
enum IdentifierContainerRule {
    struct Finding: Equatable, CustomStringConvertible {
        let line: Int
        let identifier: String
        let reason: String
        var description: String { "line \(line): \(identifier): \(reason)" }
    }

    static let containers: Set<String> = [
        "VStack", "HStack", "ZStack", "ScrollView", "List", "Form", "LazyVStack", "LazyHStack", "LazyVGrid",
        "LazyHGrid", "Grid", "ContentUnavailableView", "NavigationStack", "GroupBox",
    ]
    /// Controls that keep their children somewhere else or as their own label.
    static let controls: Set<String> = ["Menu", "Button", "Picker", "Toggle", "Link"]

    static func findings(in source: String) -> [Finding] {
        let lines = source.components(separatedBy: "\n")
        func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
        func trimmed(_ line: String) -> String { line.trimmingCharacters(in: .whitespaces) }
        var found: [Finding] = []
        for (index, line) in lines.enumerated() {
            let text = trimmed(line)
            guard text.hasPrefix(".accessibilityIdentifier(") else { continue }
            let level = indent(line)
            // The view the chain belongs to: the nearest line above that is less indented, or as
            // indented and neither a modifier, a closing brace nor a comment.
            var start: Int?
            var at = index - 1
            while at >= 0 {
                let other = trimmed(lines[at])
                if !other.isEmpty {
                    let otherLevel = indent(lines[at])
                    if otherLevel < level { start = at; break }
                    if otherLevel == level, let first = other.first, !".})".contains(first), !other.hasPrefix("//") { start = at; break }
                }
                at -= 1
            }
            guard let start else { continue }
            // The rest of the chain after the identifier counts too.
            var end = index + 1
            while end < lines.count, indent(lines[end]) >= level, trimmed(lines[end]).hasPrefix(".") { end += 1 }
            let chain = (start..<end).filter { indent(lines[$0]) == level || $0 == start }.map { trimmed(lines[$0]) }
            if chain.contains(where: { $0.contains(".accessibilityElement(") }) { continue }
            var head = trimmed(lines[start])
            for prefix in ["return ", "else { ", "? ", ": "] where head.hasPrefix(prefix) { head.removeFirst(prefix.count) }
            let kind = String(head.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            let identifier = String(text.dropFirst(".accessibilityIdentifier(".count).prefix { $0 != ")" })
            let children = lines[start..<index].contains { $0.contains(".accessibilityIdentifier(") }
            if children, !controls.contains(kind) {
                found.append(Finding(line: index + 1, identifier: identifier, reason: "a child has an identifier of its own"))
            } else if containers.contains(kind) {
                found.append(Finding(line: index + 1, identifier: identifier, reason: "on a \(kind)"))
            }
        }
        return found
    }
}

@Suite struct IdentifierContainerTests {
    @Test func aPlainStackWithAnIdentifiedChildIsFound() {
        let source = """
                VStack {
                    Button("Avbryt") { }
                        .accessibilityIdentifier("sheet.cancel")
                }
                .padding(20)
                .accessibilityIdentifier("sheet")
        """
        #expect(IdentifierContainerRule.findings(in: source).map(\.identifier) == ["\"sheet\""])
    }

    @Test func aContainerOfItsOwnIsRight() {
        let source = """
                VStack {
                    Button("Avbryt") { }
                        .accessibilityIdentifier("sheet.cancel")
                }
                .padding(20)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sheet")
        """
        #expect(IdentifierContainerRule.findings(in: source).isEmpty)
    }

    @Test func aStackWhoseChildrenAreNamedElsewhereIsFoundToo() {
        // The lightbox: its buttons are in another function, so only the kind of view tells.
        let source = """
                ZStack {
                    topBar(node)
                }
                .background(Color.black)
                .accessibilityIdentifier("lightbox")
        """
        #expect(IdentifierContainerRule.findings(in: source) == [.init(line: 5, identifier: "\"lightbox\"", reason: "on a ZStack")])
    }

    @Test func controlsAndLeavesAreLeftAlone() {
        let source = """
                Button("Stäng", systemImage: "xmark") { close() }
                    .help("Stäng")
                    .accessibilityIdentifier("lightbox.close")
                Menu {
                    Button("PDF") { }
                        .accessibilityIdentifier("export.pdf")
                } label: {
                    Label("Arkiv", systemImage: "doc")
                }
                .accessibilityIdentifier("fileMenu")
                Text(message)
                    .accessibilityIdentifier("message")
        """
        #expect(IdentifierContainerRule.findings(in: source).isEmpty)
    }

    /// Every Swift file of the app. A finding here is cured by `.accessibilityElement(children:
    /// .contain)` on the line before the identifier (or `.combine` when the container is one
    /// thing to read and holds no control).
    @Test func noContainerInTheAppReplacesItsChildrensIdentifiers() throws {
        var checked = 0
        var found: [String] = []
        for file in SourceCorpus.urls(under: "App/Sources") {
            let text = try SourceCorpus.text(at: file)
            checked += 1
            found += IdentifierContainerRule.findings(in: text).map { "\(file.lastPathComponent) \($0)" }
        }
        // The package can be built without the app beside it; then there is nothing to read.
        guard checked > 0 else { return }
        #expect(checked > 100, "the app's sources were not all found")
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }
}
