import Foundation
import Testing

/// No test reads the source on the main actor. The
/// source-reading tests in @MainActor suites held the main actor for 2.0 and 3.3 s
/// at the start of the full SparkKit run, while some 600 main-actor tests waited behind them and
/// one with a 5 s limit failed. They were moved off the main actor once before (0d103c0) and came
/// back with new tests in @MainActor suites; nothing kept them off. This does.
///
/// A source-reading test that would run on the main actor (in a @MainActor suite or its
/// extension, or `@MainActor` itself) must be `@Test @concurrent nonisolated … async`: a plain
/// `nonisolated` test in a @MainActor suite still ran on the main thread (0d103c0's watchdog
/// runs). A helper on the main actor that reads the source is held to the same. "Reads the source"
/// is read in the test files' tokens (`SwiftSource`), not by a grep, through the helpers they call
/// (`MainActorSourceReads`): a declaration that both names the repository (`#filePath`, or a
/// declaration that does, such as `SourceCorpus.repo` or `HitTargetTests.root`) and reads files
/// (`contentsOf`, `enumerator`, `contentsOfDirectory`, or a helper that does), or that calls one
/// that reads the source and runs where it is called (not `@concurrent`, not a nonisolated
/// `async` function, which leave the caller's actor: `AppSource.load` is the way for a test that
/// stays on the main actor). SourceCorpus says the same at run time.
@Suite struct SourceReadsOffMainTests {
    @Test func noTestReadsTheSourceOnTheMainActor() throws {
        let folder = "Packages/SparkKit/Tests/SparkKitTests"
        let files = SourceCorpus.files(under: folder)
        #expect(files.count > 200, "the tests were found (\(files.count) files)")
        let scan = MainActorSourceReads(try files.map { ($0.replacingOccurrences(of: folder + "/", with: ""), try SourceCorpus.text($0)) })
        // The scan sees the source-reading tests, those named in the report among them.
        #expect(scan.readingTests.count > 100, "source-reading tests found: \(scan.readingTests.count)")
        for known in ["ProjectAccessTests.everyPlaceThatReadsA404Or403IsListedOrGoesThroughProjectAccess",
                      "AudienceRuleTests.nothingAnAgentRunsPlaysRecordsOrLeavesTheWindow",
                      "HitTargetTests.noIconOnlyBorderlessButtonIsLeftAtTheSymbolsSize"] {
            #expect(scan.readingTests.contains(known), "\(known) is seen as a source-reading test")
        }
        #expect(scan.offenders.isEmpty, "reads the source on the main actor; make it `@Test @concurrent nonisolated … async` (or the helper nonisolated): \(scan.offenders)")
    }

    /// The scan catches a source read on the main actor in each of its forms, and leaves alone
    /// the forms that run off it.
    @Test func theCheckCatchesAReadOnTheMainActor() {
        let suite = #"""
        import Testing
        @MainActor
        @Suite struct MainSuite {
            static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            nonisolated static func source(_ name: String) throws -> String {
                try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            }
            static func viaHelper() throws -> String { try source("A.swift") }
            static func pure(_ text: String) -> Bool { text.contains("x") }

            @Test func readsDirectly() throws {
                _ = try String(contentsOf: Self.root.appendingPathComponent("B.swift"), encoding: .utf8)
            }
            @Test func readsThroughTheCorpus() throws { _ = try SourceCorpus.text("App/Sources/C.swift") }
            @Test func readsThroughAHelper() throws { _ = try Self.viaHelper() }
            @Test nonisolated func plainNonisolatedStillOnMain() throws { _ = try Self.source("D.swift") }
            @Test(.tags(.x))
            func attributesOnTheirOwnLine() throws { _ = try OtherSuite.helperRead() }
            @Test func readsATempFileOnly() throws {
                let written = TestTemp.folder("t").appendingPathComponent("t")
                _ = try String(contentsOf: written, encoding: .utf8)
                #expect(Self.pure("x"))
            }
            @Test @concurrent nonisolated func offTheMainActor() async throws { _ = try Self.source("E.swift") }
            @Test func callsAConcurrentHelper() async throws { _ = try await Self.offMain() }
            @concurrent nonisolated static func offMain() async throws -> String { try source("F.swift") }
        }
        extension MainSuite {
            @Test func inAnExtension() throws { _ = AppSource.swiftFiles(under: "App/Sources") }
        }
        """#
        let other = #"""
        @Suite struct OtherSuite {
            static func helperRead() throws -> String { try AppSource.read("G.swift") }
            @Test func offMainByItsSuite() throws { _ = try Self.helperRead() }
            @MainActor @Test func mainByItself() throws { _ = try Self.helperRead() }
            @MainActor static func mainHelper() throws -> String { try AppSource.read("H.swift") }
        }
        @MainActor @Test func aFreeTestOnMain() throws { _ = try SourceCorpus.text("I.swift") }
        """#
        let corpus = #"""
        enum SourceCorpus {
            static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            static func text(_ relative: String) throws -> String {
                try String(contentsOf: repo.appendingPathComponent(relative), encoding: .utf8)
            }
        }
        enum AppSource {
            static func read(_ path: String) throws -> String { try SourceCorpus.text(path) }
            static func swiftFiles(under dir: String) -> [String] {
                FileManager.default.enumerator(at: SourceCorpus.repo.appendingPathComponent(dir), includingPropertiesForKeys: nil)?.allObjects.map { "\($0)" } ?? []
            }
        }
        """#
        let scan = MainActorSourceReads([("Main.swift", suite), ("Other.swift", other), ("Corpus.swift", corpus)])
        #expect(scan.offenders == [
            "Main.swift:8 MainSuite.viaHelper", "Main.swift:11 MainSuite.readsDirectly", "Main.swift:14 MainSuite.readsThroughTheCorpus",
            "Main.swift:15 MainSuite.readsThroughAHelper", "Main.swift:16 MainSuite.plainNonisolatedStillOnMain",
            "Main.swift:18 MainSuite.attributesOnTheirOwnLine", "Main.swift:29 MainSuite.inAnExtension",
            "Other.swift:4 OtherSuite.mainByItself", "Other.swift:5 OtherSuite.mainHelper",
            "Other.swift:7 aFreeTestOnMain",
        ], "\(scan.offenders)")
        #expect(scan.readingTests.contains("MainSuite.offTheMainActor") && scan.readingTests.contains("OtherSuite.offMainByItsSuite"))
        #expect(!scan.readingTests.contains("MainSuite.readsATempFileOnly") && !scan.readingTests.contains("MainSuite.callsAConcurrentHelper"))
    }
}

/// The declarations of Swift test files that read the source, and those of them that run on the
/// main actor (`offenders`, "file:line Type.name"). Read from `SwiftSource`'s code tokens.
struct MainActorSourceReads {
    struct Declaration {
        let file: String
        let line: Int
        let name: String
        let owner: String?
        let isTest: Bool
        /// Runs on the main actor: as a test, or where a helper is called from.
        let onMain: Bool
        /// A call leaves the caller's actor: `@concurrent`, or a nonisolated `async` function.
        let hopsOff: Bool
        let body: [SwiftSource.Token]
        let locals: Set<String>
        var label: String { owner.map { "\($0).\(name)" } ?? name }
    }

    static let modifiers: Set<String> = [
        "private", "fileprivate", "internal", "public", "open", "static", "class", "final", "override",
        "nonisolated", "mutating", "nonmutating", "lazy", "dynamic", "required", "convenience", "isolated",
        "consuming", "borrowing", "indirect", "weak", "unowned",
    ]
    static let readWords: Set<String> = ["contentsOf", "contentsOfFile", "enumerator", "contentsOfDirectory", "subpathsOfDirectory", "subpaths"]
    static let statementStarts: Set<String> = [
        "@", "func", "let", "var", "static", "private", "fileprivate", "internal", "public", "nonisolated", "init",
        "struct", "enum", "class", "actor", "extension", "protocol", "typealias", "subscript", "deinit", "case",
        "lazy", "final", "override", "#if", "#else", "#elseif", "#endif", "}",
    ]

    private(set) var declarations: [Declaration] = []
    private(set) var reads: [Bool] = []

    /// "file:line Type.name" of every declaration that reads the source on the main actor.
    var offenders: [String] {
        declarations.indices.filter { reads[$0] && declarations[$0].onMain }
            .map { "\(declarations[$0].file):\(declarations[$0].line) \(declarations[$0].label)" }
    }

    /// "Type.name" of every test that reads the source, wherever it runs.
    var readingTests: Set<String> {
        Set(declarations.indices.filter { reads[$0] && declarations[$0].isTest }.map { declarations[$0].label })
    }

    private struct TypeScope { let name: String; let open: Int; let close: Int; let main: Bool }

    init(_ files: [(name: String, text: String)]) {
        let parsed = files.map { (name: $0.name, tokens: SwiftSource($0.text).tokens.filter(\.isCode)) }
        // The types declared @MainActor, in any file (an extension's members follow its type).
        var mainTypes: Set<String> = []
        for file in parsed {
            let t = file.tokens
            for k in t.indices where ["struct", "class", "enum", "actor"].contains(t[k].text) && Self.isTypeKeyword(t, k) {
                if Self.attributes(before: k, in: t).contains("@MainActor") { mainTypes.insert(t[k + 1].text) }
            }
        }
        for file in parsed { declarations += Self.declarations(in: file.tokens, file: file.name, mainTypes: mainTypes) }
        resolve()
    }

    // MARK: Declarations

    static func isTypeKeyword(_ t: [SwiftSource.Token], _ k: Int) -> Bool {
        guard k + 1 < t.count, SwiftSource.isIdentifier(t[k + 1].text), k == 0 || t[k - 1].text != "." else { return false }
        // `class func`, `class var`: a modifier.
        return !(t[k].text == "class" && ["func", "var", "let", "static", "final", "override"].contains(t[k + 1].text))
    }

    /// The attributes (as "@Name") and modifiers right before the keyword at `k`.
    static func attributes(before k: Int, in t: [SwiftSource.Token]) -> Set<String> {
        var found: Set<String> = []
        var j = k - 1
        while j >= 0 {
            let text = t[j].text
            if text == ")" {
                var depth = 0, m = j
                while m >= 0 {
                    if t[m].text == ")" { depth += 1 }
                    if t[m].text == "(" { depth -= 1; if depth == 0 { break } }
                    m -= 1
                }
                guard m >= 1 else { break }
                let name = t[m - 1].text
                if m >= 2, t[m - 2].text == "@" { found.insert("@" + name); j = m - 3; continue }
                if modifiers.contains(name) { found.insert(name); j = m - 2; continue }
                break
            }
            guard SwiftSource.isIdentifier(text) else { break }
            if j >= 1, t[j - 1].text == "@" { found.insert("@" + text); j -= 2; continue }
            if modifiers.contains(text) { found.insert(text); j -= 1; continue }
            break
        }
        return found
    }

    static func matching(_ open: Int, in t: [SwiftSource.Token]) -> Int? {
        var depth = 0
        for k in open..<t.count {
            if t[k].text == "{" { depth += 1 }
            if t[k].text == "}" { depth -= 1; if depth == 0 { return k } }
        }
        return nil
    }

    /// The names bound in a body: `let`/`var`/`for` names and closure parameters.
    static func locals(in body: ArraySlice<SwiftSource.Token>) -> Set<String> {
        var names: Set<String> = []
        let b = Array(body)
        for (k, x) in b.enumerated() {
            if ["let", "var"].contains(x.text), k + 1 < b.count, SwiftSource.isIdentifier(b[k + 1].text) { names.insert(b[k + 1].text) }
            if x.text == "in" {
                // `{ a, b in` or `{ (a, b) in`: the names back to the brace.
                var m = k - 1
                var bound: [String] = []
                while m >= 0, [",", "(", ")", "_"].contains(b[m].text) || (SwiftSource.isIdentifier(b[m].text) && b[m].text != "in") {
                    if SwiftSource.isIdentifier(b[m].text) { bound.append(b[m].text) }
                    m -= 1
                }
                if m >= 0, b[m].text == "{" || b[m].text == "for" { names.formUnion(bound) }
            }
        }
        return names
    }

    static func declarations(in t: [SwiftSource.Token], file: String, mainTypes: Set<String>) -> [Declaration] {
        var types: [TypeScope] = []
        for k in t.indices where ["struct", "class", "enum", "actor", "extension", "protocol"].contains(t[k].text) && isTypeKeyword(t, k) {
            var j = k + 2
            while j < t.count, t[j].text != "{", t[j].text != "}" { j += 1 }
            guard j < t.count, t[j].text == "{", let close = matching(j, in: t) else { continue }
            let attrs = attributes(before: k, in: t)
            let name = t[k + 1].text
            let main = attrs.contains("@MainActor") || (t[k].text == "extension" && mainTypes.contains(name))
            types.append(TypeScope(name: name, open: j, close: close, main: main))
        }
        func scope(of k: Int) -> TypeScope? {
            types.filter { $0.open < k && k < $0.close }.min { ($0.close - $0.open) < ($1.close - $1.open) }
        }
        var bodies: [(open: Int, close: Int)] = []
        func inBody(_ k: Int) -> Bool { bodies.contains { $0.open < k && k < $0.close } }
        var found: [Declaration] = []

        func isolation(_ attrs: Set<String>, isTest: Bool, isAsync: Bool, in type: TypeScope?) -> (onMain: Bool, hopsOff: Bool) {
            let typeMain = type?.main ?? false
            if attrs.contains("@concurrent") { return (false, true) }
            if attrs.contains("@MainActor") { return (true, false) }
            if attrs.contains("nonisolated") {
                // A nonisolated test in a @MainActor suite still runs on the main thread (0d103c0).
                return (isTest && typeMain, isAsync && !(isTest && typeMain))
            }
            return (typeMain, isAsync && !typeMain)
        }

        // Functions (a function inside another one's body is part of that body).
        for k in t.indices where t[k].text == "func" && (k == 0 || t[k - 1].text != ".") && k + 1 < t.count {
            guard !inBody(k) else { continue }
            var j = k + 2, parens = 0, locals: Set<String> = []
            var open: Int?
            var sawParameters = false
            while j < t.count {
                let x = t[j].text
                if x == "(" { parens += 1 }
                if x == ")" { parens -= 1; if parens == 0 { sawParameters = true } }
                if parens == 1, j + 1 < t.count, t[j + 1].text == ":", SwiftSource.isIdentifier(x) { locals.insert(x) }
                if parens == 0, sawParameters {
                    if x == "{" { open = j; break }
                    if ["}", "func", "let", "var", "case", "@", "=", "static"].contains(x) { break }
                }
                j += 1
            }
            guard let open, let close = matching(open, in: t) else { continue }
            let attrs = attributes(before: k, in: t)
            let isAsync = t[k..<open].contains { $0.text == "async" }
            let isTest = attrs.contains("@Test")
            let type = scope(of: k)
            let (onMain, hopsOff) = isolation(attrs, isTest: isTest, isAsync: isAsync, in: type)
            let body = t[(open + 1)..<close]
            found.append(Declaration(file: file, line: t[k].line, name: t[k + 1].text, owner: type?.name, isTest: isTest,
                                     onMain: onMain, hopsOff: hopsOff, body: Array(body), locals: locals.union(Self.locals(in: body))))
            bodies.append((open, close))
        }
        // Stored and computed properties of a type or of the file.
        for k in t.indices where ["let", "var"].contains(t[k].text) && k + 1 < t.count && SwiftSource.isIdentifier(t[k + 1].text) {
            if k > 0, ["case", "(", ",", "if", "guard", "while", "for", "."].contains(t[k - 1].text) { continue }
            guard !inBody(k) else { continue }
            var j = k + 2, depth = 0
            while j < t.count {
                let x = t[j].text
                if ["(", "[", "{"].contains(x) { depth += 1 }
                if [")", "]", "}"].contains(x) { depth -= 1; if depth < 0 { break } }
                if depth == 0, x == ";" || (t[j].line > t[j - 1].line && statementStarts.contains(x)) { break }
                j += 1
            }
            let attrs = attributes(before: k, in: t)
            let type = scope(of: k)
            let (onMain, _) = isolation(attrs, isTest: false, isAsync: false, in: type)
            let body = t[(k + 2)..<max(k + 2, j)]
            found.append(Declaration(file: file, line: t[k].line, name: t[k + 1].text, owner: type?.name, isTest: false,
                                     onMain: onMain, hopsOff: false, body: Array(body), locals: Self.locals(in: body)))
            bodies.append((k, j))
        }
        return found
    }

    // MARK: Who reads

    /// The declarations each one names: `Type.name`, `Self.name` in its own type, or a bare name
    /// of its own type (or of the file's top level) that it does not bind itself.
    private func references() -> [[Int]] {
        var byName: [String: [Int]] = [:]
        for (i, d) in declarations.enumerated() { byName[d.name, default: []].append(i) }
        return declarations.enumerated().map { index, d in
            var refs: Set<Int> = []
            let b = d.body
            for (k, x) in b.enumerated() {
                guard let candidates = byName[x.text] else { continue }
                let qualified = k >= 1 && b[k - 1].text == "."
                let label = k + 1 < b.count && b[k + 1].text == ":" && k >= 1 && ["(", ","].contains(b[k - 1].text)
                for c in candidates where c != index {
                    let e = declarations[c]
                    if qualified {
                        guard k >= 2 else { continue }
                        let q = b[k - 2].text
                        if q == e.owner || ((q == "Self" || q == "self") && d.owner == e.owner) { refs.insert(c) }
                    } else if !label, !d.locals.contains(x.text), e.owner == nil || e.owner == d.owner {
                        refs.insert(c)
                    }
                }
            }
            return refs.sorted()
        }
    }

    private mutating func resolve() {
        let refs = references()
        let n = declarations.count
        var root = declarations.map { $0.body.contains { $0.text == "#filePath" } }
        var reader = declarations.map { $0.body.contains { Self.readWords.contains($0.text) } }
        var changed = true
        while changed {
            changed = false
            for i in 0..<n {
                if !root[i], refs[i].contains(where: { root[$0] && !declarations[$0].hopsOff }) { root[i] = true; changed = true }
                if !reader[i], refs[i].contains(where: { reader[$0] && !declarations[$0].hopsOff }) { reader[i] = true; changed = true }
            }
        }
        reads = (0..<n).map { root[$0] && reader[$0] }
        changed = true
        while changed {
            changed = false
            for i in 0..<n where !reads[i] {
                if refs[i].contains(where: { reads[$0] && !declarations[$0].hopsOff }) { reads[i] = true; changed = true }
            }
        }
    }
}
