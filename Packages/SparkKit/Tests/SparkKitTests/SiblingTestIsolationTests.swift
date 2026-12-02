import Foundation
import Testing
@testable import SparkKit

/// Every test talks to its own fake sibling, with limits a loaded suite cannot reach, and never
/// to a real Glimmer or Jämmer on this Mac (2026-11-26: SiblingTurnRejectionTests failed once on
/// the app's 1 s probe against a fake). Read from the test sources:
///   - a `SiblingDirectory(…)` states its timeouts; the others use `SiblingDirectory.forTests()`
///     (reading the app's defaults, `SiblingDirectory().firstPortTimeout`, is allowed);
///   - nothing uses the app's shared directory or status board, nor anything that falls back on
///     them (`SiblingCatalog.load` without `from:` and `directory:`, `SiblingRoundTrip` without
///     `directory:`, an `AgentStatusBoard` without its own `check:`);
///   - no directory is asked for the family's own siblings (`.jammer`, `.glimmer`, `.flimmer`,
///     `.others`), whose ports are the real apps', and no client is made on a real sibling port.
/// `FakeSibling.start` refuses a real sibling's port itself.
@Suite struct SiblingTestIsolationTests {
    static let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    struct Source { let name: String; let lines: [String] }

    /// The test sources but this file, without comment lines.
    static func sources() throws -> [Source] {
        let own = URL(fileURLWithPath: #filePath).lastPathComponent
        let files = try FileManager.default.contentsOfDirectory(at: testsDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != own }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.map { url in
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            return Source(name: url.lastPathComponent, lines: lines.map { line in
                line.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : line
            })
        }
    }

    /// Each call of `name(` in `text`: its arguments (to the matching parenthesis, over lines)
    /// and what follows it.
    static func calls(of name: String, in text: String) -> [(args: String, after: Substring, line: Int)] {
        var found: [(String, Substring, Int)] = []
        var search = text.startIndex
        while let r = text.range(of: name + "(", range: search..<text.endIndex) {
            search = r.upperBound
            if r.lowerBound > text.startIndex, let c = text[text.index(before: r.lowerBound)].unicodeScalars.first,
               CharacterSet.alphanumerics.contains(c) || c == "_" { continue }   // part of a longer name
            var depth = 1, i = r.upperBound
            while i < text.endIndex, depth > 0 {
                if text[i] == "(" { depth += 1 } else if text[i] == ")" { depth -= 1 }
                i = text.index(after: i)
            }
            let args = String(text[r.upperBound..<text.index(before: i)])
            let line = text[..<r.lowerBound].filter { $0 == "\n" }.count + 1
            found.append((args, text[i...].prefix(40), line))
        }
        return found
    }

    @Test func everyDirectoryInTheTestsStatesItsTimeouts() throws {
        var bad: [String] = []
        for source in try Self.sources() {
            for call in Self.calls(of: "SiblingDirectory", in: source.lines.joined(separator: "\n")) {
                let readsDefaults = call.args.isEmpty && (call.after.hasPrefix(".firstPortTimeout") || call.after.hasPrefix(".probeTimeout"))
                if readsDefaults { continue }
                if !(call.args.contains("firstPortTimeout:") && call.args.contains("probeTimeout:")) {
                    bad.append("\(source.name):\(call.line) SiblingDirectory(\(call.args))")
                }
            }
        }
        #expect(bad.isEmpty, "a test makes a directory with the app's 1 s probe; use SiblingDirectory.forTests(): \(bad)")
    }

    @Test func noTestReachesTheRealSiblings() throws {
        let shared = ["SiblingDirectory.shared", "AgentStatusBoard.shared", "SiblingToolOffer.load(", "directory: .shared"]
        let family = #/(port\(of:|client\(for:|discover\(|quickCheck\(|cachedPort\(of:)\s*(Sibling)?\.(jammer|glimmer|flimmer|others|me|all)\b/#
        let familyValue = #/\.(jammer|glimmer|flimmer|others|me|all)\b/#
        let literalPort = #/port:\s*(\d+)/#
        let real = Sibling.realPorts
        var bad: [String] = []
        for source in try Self.sources() {
            for (i, line) in source.lines.enumerated() {
                for token in shared where line.contains(token) { bad.append("\(source.name):\(i + 1) \(token)") }
                if line.contains(family) { bad.append("\(source.name):\(i + 1) probes a family sibling: \(line.trimmingCharacters(in: .whitespaces))") }
            }
            let text = source.lines.joined(separator: "\n")
            for call in Self.calls(of: "SiblingCatalog.load", in: text)
            where !(call.args.contains("from:") && call.args.contains("directory:")) || call.args.contains(familyValue) {
                bad.append("\(source.name):\(call.line) SiblingCatalog.load without its own siblings and directory")
            }
            for call in Self.calls(of: "SiblingRoundTrip", in: text) where !call.args.contains("directory:") {
                bad.append("\(source.name):\(call.line) SiblingRoundTrip without its own directory")
            }
            for call in Self.calls(of: "AgentStatusBoard", in: text) where !call.args.contains("check:") {
                bad.append("\(source.name):\(call.line) AgentStatusBoard without its own check")
            }
            for call in Self.calls(of: "SiblingClient", in: text) {
                for match in call.args.matches(of: literalPort) where real.contains(Int(match.1) ?? -1) {
                    bad.append("\(source.name):\(call.line) SiblingClient on the real sibling port \(match.1)")
                }
            }
        }
        #expect(bad.isEmpty, "\(bad)")
    }

    /// The rules above see what they are meant to see.
    @Test func theRulesCatchWhatTheyAreFor() {
        let text = """
        let a = SiblingDirectory()
        let b = SiblingDirectory(kind: .debug)
        let c = SiblingDirectory(firstPortTimeout: 1, probeTimeout: 0.3)
        let d = SiblingDirectory().firstPortTimeout
        let e = SiblingDirectory.forTests()
        let f = MySiblingDirectory()
        """
        let calls = Self.calls(of: "SiblingDirectory", in: text)
        #expect(calls.map(\.args) == ["", "kind: .debug", "firstPortTimeout: 1, probeTimeout: 0.3", ""])
        #expect(calls.map(\.line) == [1, 2, 3, 4])
        #expect(calls[3].after.hasPrefix(".firstPortTimeout"))
        #expect(Self.calls(of: "SiblingRoundTrip", in: "SiblingRoundTrip(editing: t, projectId: \"p1\") { _ in }").first?.args == "editing: t, projectId: \"p1\"")
    }
}
