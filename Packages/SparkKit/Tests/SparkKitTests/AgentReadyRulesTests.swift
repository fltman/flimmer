import Foundation
import Testing
@testable import SparkKit

/// Block agentready, the rules R1–R7: an agent step answers when its
/// work has landed. The sources are read with AgentCoverageSourceTests' Swift tokenizer
/// (`SwiftSource`, functions and cases from SwiftSourceFunctions.swift), never a grep: a word in a
/// string or a comment is no code. Each rule tolerates the findings' false positives by a NAMED
/// entry (file, the function it is in, and why), never a whole file or folder; an entry that
/// matches nothing fails, so the list cannot go stale.
///
/// "The agent layer" is App/Sources/Agent and SparkKit's Agent folder: what `perform` reaches.
@Suite struct AgentReadyRulesTests {
    struct Allowed: Hashable {
        let file: String
        let function: String
        let why: String
    }

    static let agentFiles = AppSource.swiftFiles(under: "App/Sources/Agent") + AppSource.swiftFiles(under: "Packages/SparkKit/Sources/SparkKit/Agent")
    static let sources: [String: SwiftSource] = Dictionary(uniqueKeysWithValues: agentFiles.map { ($0, SwiftSource((try? AppSource.read($0)) ?? "")) })
    static let screen = "App/Sources/Projects/ProjectScreen.swift"
    static let browser = "App/Sources/Projects/ProjectBrowserView.swift"
    static let controller = "App/Sources/Agent/AgentController.swift"

    static func short(_ file: String) -> String { URL(fileURLWithPath: file).lastPathComponent }

    /// Checks `found` (file, function) against `allowed`: each one is allowed, and each entry is used.
    static func judge(_ rule: String, found: [(file: String, function: String, line: Int, what: String)], allowed: [Allowed],
                      sourceLocation: SourceLocation = #_sourceLocation) {
        var used: Set<Allowed> = []
        for hit in found {
            if let entry = allowed.first(where: { short($0.file) == short(hit.file) && $0.function == hit.function }) {
                used.insert(entry)
            } else {
                Issue.record("\(rule): \(hit.file):\(hit.line) in \(hit.function): \(hit.what)", sourceLocation: sourceLocation)
            }
        }
        for entry in allowed {
            #expect(!entry.why.isEmpty, "\(rule): \(entry.function) has no reason", sourceLocation: sourceLocation)
            #expect(used.contains(entry), "\(rule): the entry \(entry.file) › \(entry.function) matches nothing; take it out", sourceLocation: sourceLocation)
        }
    }

    // MARK: R1: no Task reached from perform without its .value awaited, unless the answer is a job

    static let r1Allowed: [Allowed] = [
        Allowed(file: "AgentController.swift", function: "start", why: "the agent server's own start and the uploads' clean-up every five minutes, at launch: no step runs them"),
        Allowed(file: "AgentTranscripts.swift", function: "register", why: "the transcript's ⌘Z step: it runs when the user undoes, long after the answer"),
        Allowed(file: "AgentHTTPServer.swift", function: "receive", why: "the HTTP server's handling of a connection: the request's own task, whose end IS the answer"),
        Allowed(file: "AgentHTTPServer.swift", function: "readWhole", why: "the HTTP server reads a request's body: before the step, not after it"),
        Allowed(file: "AgentHTTPServer.swift", function: "stream", why: "the HTTP server streams an upload's body to its file: before the step, not after it"),
        Allowed(file: "AgentJobs.swift", function: "observe", why: "the job registry reads its work again when Observation says it changed (the switch-over): no answer waits on it"),
        Allowed(file: "AgentStatusBoard.swift", function: "answer", why: "status.get's race of the main actor against 150 ms: the answer says which it got (`fresh`)"),
        Allowed(file: "AgentStatusBoard.swift", function: "startDueChecks", why: "status.get's background checks (siblings, link journal), read as `fresh`/`readAt`: deliberate"),
        Allowed(file: "AgentPackageJobs.swift", function: "follow", why: "an import's list read after the transfer: the job it belongs to is not done until it ends (`ImportedProjectListing`)"),
    ]

    /// A function whose answer is a job (`jobs.start`, `startPackageTransfer`, `startGeneration`).
    static func answersWithAJob(_ code: [String]) -> Bool {
        if code.contains("startPackageTransfer") || code.contains("startGeneration") { return true }
        return code.indices.dropLast(3).contains { code[$0] == "jobs" && code[$0 + 1] == "." && code[$0 + 2] == "start" && code[$0 + 3] == "(" }
    }

    static func r1Hits(_ sources: [String: SwiftSource]) -> [(file: String, function: String, line: Int, what: String)] {
        var hits: [(file: String, function: String, line: Int, what: String)] = []
        for (file, source) in sources.sorted(by: { $0.key < $1.key }) {
            let t = source.tokens
            for k in t.indices where t[k].isCode && t[k].text == "Task" {
                let next = k + 1 < t.count ? t[k + 1].text : ""
                let detached = next == "." && k + 2 < t.count && t[k + 2].text == "detached"
                guard next == "{" || next == "(" || detached, k == 0 || t[k - 1].text != "." else { continue }
                let f = source.enclosingFunction(of: k)
                let code = f.map { source.body($0).filter(\.isCode).map(\.text) } ?? []
                // `await Task { … }.value`: awaited where it is made.
                if k > 0, t[k - 1].text == "await" || (k > 1 && t[k - 2].text == "await"), let open = (k..<t.count).first(where: { t[$0].text == "{" }),
                   let close = source.matching(open), close + 2 < t.count, t[close + 1].text == ".", t[close + 2].text == "value" { continue }
                // `let x = Task { … }` and `await x.value` in the same function.
                if k > 2, t[k - 1].text == "=", t[k - 3].text == "let" || t[k - 3].text == "var" {
                    let name = t[k - 2].text
                    if code.indices.dropLast(2).contains(where: { code[$0] == name && code[$0 + 1] == "." && code[$0 + 2] == "value" }) { continue }
                }
                if answersWithAJob(code) { continue }
                hits.append((file, f?.name ?? "(top level)", t[k].line, "a Task the answer does not wait for"))
            }
        }
        return hits
    }

    @Test func r1NoTaskOutlivesTheAnswerUnlessTheAnswerIsAJob() {
        let hits = Self.r1Hits(Self.sources)
        #expect(hits.count >= Self.r1Allowed.count, "the Tasks are read (\(hits.count))")
        Self.judge("R1", found: hits, allowed: Self.r1Allowed)
    }

    // MARK: R2: no DispatchQueue.main.async, asyncAfter or RunLoop.perform in the agent layer

    static let r2Allowed: [Allowed] = [
        Allowed(file: "AgentHTTPServer.swift", function: "watch", why: "the HTTP server's deadline for a connection, on its own queue: it closes an idle connection, no step's work"),
    ]

    static func r2Hits(_ sources: [String: SwiftSource]) -> [(file: String, function: String, line: Int, what: String)] {
        var hits: [(file: String, function: String, line: Int, what: String)] = []
        for (file, source) in sources.sorted(by: { $0.key < $1.key }) {
            let t = source.tokens
            let code = t.indices.filter { t[$0].isCode }
            for (n, k) in code.enumerated() {
                let word = t[k].text
                let window = code[n..<min(n + 5, code.count)].map { t[$0].text }
                var what: String?
                if word == "asyncAfter" { what = "asyncAfter" }
                if window.starts(with: ["DispatchQueue", ".", "main", ".", "async"]) { what = "DispatchQueue.main.async" }
                if word == "RunLoop", window.contains("perform") { what = "RunLoop.perform" }
                if word == "perform", n > 1, t[code[n - 1]].text == ".", t[code[n - 2]].text == "current" || t[code[n - 2]].text == "main",
                   n > 3, t[code[n - 4]].text == "RunLoop" { what = "RunLoop.perform" }
                guard let what else { continue }
                hits.append((file, source.enclosingFunction(of: k)?.name ?? "(top level)", t[k].line, what))
            }
        }
        return hits
    }

    @Test func r2NoLaterTurnOfTheMainThreadInTheAgentLayer() {
        Self.judge("R2", found: Self.r2Hits(Self.sources), allowed: Self.r2Allowed)
    }

    // MARK: R3: a call to something that returns a Task awaits its .value

    /// Every function of the app and SparkKit declared `-> Task<…>`, with its argument labels, and
    /// for a `private` or `fileprivate` one the only file that can call it.
    static func taskReturning() throws -> [(name: String, labels: [String], onlyIn: String?)] {
        var found: [(name: String, labels: [String], onlyIn: String?)] = []
        for file in AppSource.swiftFiles(under: "App/Sources") + AppSource.swiftFiles(under: "Packages/SparkKit/Sources") {
            let source = SwiftSource(try AppSource.read(file))
            for f in source.functions {
                let head = source.tokens[f.funcIndex..<f.open].filter(\.isCode).map(\.text)
                guard let arrow = head.indices.dropLast(2).last(where: { head[$0] == "-" && head[$0 + 1] == ">" }), head[arrow + 2] == "Task" else { continue }
                let modifiers = source.tokens[max(0, f.funcIndex - 4)..<f.funcIndex].filter { $0.isCode && $0.line == f.line }.map(\.text)
                let hidden = modifiers.contains("private") || modifiers.contains("fileprivate")
                found.append((f.name, labels(inDeclaration: head), hidden ? file : nil))
            }
        }
        return found
    }

    /// The external labels of a declaration's parameters (`_` left out).
    static func labels(inDeclaration head: [String]) -> [String] {
        guard let open = head.firstIndex(of: "(") else { return [] }
        var labels: [String] = [], depth = 0, start = true
        for k in (open + 1)..<head.count {
            let w = head[k]
            if w == "(" || w == "[" { depth += 1 } else if w == ")" || w == "]" { if depth == 0 { break }; depth -= 1 }
            if depth == 0, w == "," { start = true; continue }
            if start, depth == 0, w != "_" { labels.append(w) }
            start = false
        }
        return labels
    }

    @Test func r3ACallThatReturnsATaskIsAwaited() throws {
        let returning = try Self.taskReturning()
        #expect(returning.count >= 3, "the functions that return a Task are read: \(returning.map(\.name))")
        var files = Self.sources
        files[Self.screen] = SwiftSource(try AppSource.read(Self.screen))
        var hits: [(file: String, function: String, line: Int, what: String)] = []
        for (file, source) in files.sorted(by: { $0.key < $1.key }) {
            let t = source.tokens
            for k in t.indices where t[k].isCode && k + 1 < t.count && t[k + 1].text == "(" && (k == 0 || t[k - 1].text != "func") {
                guard let target = returning.first(where: { $0.name == t[k].text && ($0.onlyIn == nil || $0.onlyIn == file) }) else { continue }
                // The call's labels: `name:` at its own depth.
                var labels: [String] = [], depth = 0, j = k + 2
                var close = j
                while j < t.count {
                    if t[j].text == "(" { depth += 1 } else if t[j].text == ")" { if depth == 0 { close = j; break }; depth -= 1 }
                    if depth == 0, j + 1 < t.count, t[j + 1].text == ":", t[j].isCode, SwiftSource.isIdentifier(t[j].text) { labels.append(t[j].text) }
                    j += 1
                }
                // The same labels as the declaration (`_` is no label): `cancel(id, api:)`, not `connection.cancel()`.
                guard labels == target.labels else { continue }
                let awaited = (max(0, k - 6)..<k).contains { t[$0].text == "await" } && close + 2 < t.count && t[close + 1].text == "." && t[close + 2].text == "value"
                if !awaited { hits.append((file, source.enclosingFunction(of: k)?.name ?? "(top level)", t[k].line, "\(t[k].text)(…) returns a Task whose .value is not awaited")) }
            }
        }
        Self.judge("R3", found: hits, allowed: [])
    }

    // MARK: R4: the commands an agent may run have no Task and no .async in the window's run

    @Test func r4TheAgentsCommandsStartNothingInTheWindowsRun() throws {
        let allowed = Set(CommandRegistry.all.filter { $0.agent == .command }.map(\.id))
        var checked: Set<CommandID> = []
        for file in [Self.screen, Self.browser] {
            let source = SwiftSource(try AppSource.read(file))
            let cases = try #require(source.switchCases(inFunction: "run", firstParameter: "command"), "\(file): run(_ command:)")
            for (labels, body) in cases {
                let commands = labels.compactMap(CommandID.init(rawValue:)).filter(allowed.contains)
                guard !commands.isEmpty else { continue }
                checked.formUnion(commands)
                let code = body.filter(\.isCode)
                for (n, token) in code.enumerated() {
                    let next = n + 1 < code.count ? code[n + 1].text : ""
                    if token.text == "Task", next == "{" || next == "(" || next == "." {
                        Issue.record("R4: \(file):\(token.line): \(commands.map(\.rawValue)) starts a Task in run; return its work (CommandWork) instead")
                    }
                    if token.text == "async" || token.text == "asyncAfter", n > 0, code[n - 1].text == "." {
                        Issue.record("R4: \(file):\(token.line): \(commands.map(\.rawValue)) runs later on the main queue; return its work instead")
                    }
                }
            }
        }
        #expect(checked.count >= 30, "the agent's commands are found in the two runs (\(checked.count))")
        #expect(checked.contains(.refreshComments) && checked.contains(.newShot))
    }

    // MARK: R5: a known starter is answered after its done-signal, or with a job

    struct Starter {
        let file: String
        let starter: [String]
        /// What the function the starter is in must also have (all of them).
        let signal: [[String]]
        let why: String
    }

    static let starters: [Starter] = [
        Starter(file: controller, starter: ["transfer", ".", "importPackage", "("], signal: [["startPackageTransfer"], ["listing", ":"]],
                why: "the import: a job, done only when the project list has the new project"),
        Starter(file: controller, starter: ["transfer", ".", "export", "("], signal: [["saveCanvasFirst", ":"], ["startPackageTransfer"]],
                why: "the export: a job, and the package is asked for after the canvas's save has landed"),
        Starter(file: "App/Sources/Projects/ProjectPackageViews.swift", starter: ["transfer", ".", "export", "("], signal: [["saveCanvasFirst", ":"]],
                why: "the menu's export: the package is asked for after the canvas's save has landed"),
        Starter(file: "App/Sources/Projects/ProjectPackageViews.swift", starter: ["transfer", ".", "importPackage", "("], signal: [["reloadProjects", "(", ")"]],
                why: "the window's import: its sheet says when it is done, and the list is read again before the project opens"),
        Starter(file: controller, starter: ["nav", ".", "selection", "="], signal: [["readySession", "(", ")"]],
                why: "projects.open: the window loads the project in its own task; the answer waits for its loads (`SessionReadiness`)"),
        Starter(file: controller, starter: ["AgentAssetOperations", ".", "perform", "("], signal: [["await", "session", ".", "refreshMissingMedia", "("]],
                why: "assets.delete/restore: the open project's missing-file marks follow before the answer"),
        Starter(file: controller, starter: ["bar", ".", "submit", "("], signal: [["startGeneration"]],
                why: "generate.queue: a job that follows the generation"),
        Starter(file: screen, starter: ["pins", ".", "load", "("], signal: [["return", "{", "await", "pins", ".", "load"]],
                why: "refreshComments: the work is returned to the caller, who awaits it (commands.run)"),
        Starter(file: screen, starter: ["session", ".", "newShotCommand", "("], signal: [["return", "{", "await", "session", ".", "newShotCommand"]],
                why: "newShot: the work is returned to the caller, who awaits it (commands.run)"),
    ]

    static func occurrences(of words: [String], in code: [String]) -> [Int] {
        guard !words.isEmpty, code.count >= words.count else { return [] }
        return (0...(code.count - words.count)).filter { Array(code[$0..<($0 + words.count)]) == words }
    }

    @Test func r5AKnownStarterIsAnsweredAfterItsSignalOrWithAJob() throws {
        for starter in Self.starters {
            let source = SwiftSource(try AppSource.read(starter.file))
            let codeIndices = source.tokens.indices.filter { source.tokens[$0].isCode }
            let code = codeIndices.map { source.tokens[$0].text }
            let found = Self.occurrences(of: starter.starter, in: code)
            #expect(!found.isEmpty, "R5: \(starter.file) has no \(starter.starter.joined()) any more; take the entry out (\(starter.why))")
            for n in found {
                let index = codeIndices[n]
                guard let f = source.enclosingFunction(of: index) else { Issue.record("R5: \(starter.starter.joined()) outside a function"); continue }
                let body = source.body(f).filter(\.isCode).map(\.text)
                for signal in starter.signal where Self.occurrences(of: signal, in: body).isEmpty {
                    Issue.record("R5: \(starter.file):\(source.tokens[index].line) \(f.name): \(starter.starter.joined()) without \(signal.joined(separator: " ")): \(starter.why)")
                }
            }
        }
        // A new way to start a package anywhere in the app must stand in the list.
        for file in AppSource.swiftFiles(under: "App/Sources") {
            let code = SwiftSource(try AppSource.read(file)).tokens.filter(\.isCode).map(\.text)
            for verb in ["export", "importPackage"] {
                for n in Self.occurrences(of: [".", verb, "(", "api", ":"], in: code) where n > 0 {
                    let listed = Self.starters.contains { $0.file == file && $0.starter.dropFirst().starts(with: [".", verb]) && $0.starter.first == code[n - 1] }
                    #expect(listed, "R5: \(file): \(code[n - 1]).\(verb)(api:) is a starter the list does not know")
                }
            }
        }
    }

    // MARK: R6: no hook whose only effect is += 1 on an observed counter

    static func r6Hits(_ sources: [String: SwiftSource]) -> [(file: String, function: String, line: Int, what: String)] {
        var hits: [(file: String, function: String, line: Int, what: String)] = []
        for (file, source) in sources.sorted(by: { $0.key < $1.key }) {
            let t = source.tokens
            for k in t.indices where t[k].isCode && t[k].text == "{" {
                guard let close = source.matching(k) else { continue }
                var inner = Array(t[(k + 1)..<close].filter(\.isCode).map(\.text))
                // A closure's own head (`[weak nav] state in`) is not its effect.
                if let inWord = inner.firstIndex(of: "in"), !inner[..<inWord].contains("{") { inner = Array(inner[(inWord + 1)...]) }
                guard inner.count >= 4, inner.suffix(3) == ["+", "=", "1"] || inner.suffix(2) == ["+=", "1"] else { continue }
                let path = inner.dropLast(3)
                // A member of another object (`nav?.projectListChanged`), every word a name, a dot or a `?`.
                guard path.contains("."), path.allSatisfy({ $0 == "." || $0 == "?" || $0 == "!" || SwiftSource.isIdentifier($0) }) else { continue }
                hits.append((file, source.enclosingFunction(of: k)?.name ?? "(top level)", t[k].line, "a hook whose only effect is \(path.joined()) += 1"))
            }
        }
        return hits
    }

    @Test func r6NoHookIsOnlyACounter() throws {
        // The agent layer, and the window's run that commands.run reaches.
        var inScope = Self.sources
        for file in [Self.screen, Self.browser] {
            let run = try #require(AppSource.body(of: "private func run(_ command: WorkflowCommand", in: try AppSource.read(file)), "\(file): run")
            inScope[file] = SwiftSource(run)
        }
        Self.judge("R6", found: Self.r6Hits(inScope), allowed: [])
        // The rule sees the pattern it is for (the import's counter before this block).
        let old = SwiftSource("transfer.onFinish = { [weak nav] state in\n if case .imported = state { nav?.projectListChanged += 1 }\n}")
        #expect(Self.r6Hits(["old.swift": old]).count == 1)
        #expect(Self.r6Hits(["local.swift": SwiftSource("for x in xs { count += 1 }")]).isEmpty, "a local count is no observed counter")
    }

    // MARK: R7: a wait for "ready" waits for every load of run(), not one property

    static let r7Allowed: [Allowed] = [
        Allowed(file: "AgentController.swift", function: "start", why: "the uploads' clean-up every five minutes: a timer of the server's own, no step waits on it"),
        Allowed(file: "AgentController.swift", function: "openProject",
                why: "the wait for the window to register its session: there is no session whose readiness could be waited for before it; then `readySession` waits for all of its loads"),
        Allowed(file: "AgentController.swift", function: "debugDropFiles", why: "DEBUG only, not in a release build: the drop test's wait for the upload it started"),
    ]

    @Test func r7EveryWaitForReadyWaitsForTheWholeSignal() throws {
        // (a) Every load of ProjectSession.run before its save loop goes through `readiness.track`,
        // and every `SessionReadiness.Load` is tracked exactly once.
        let session = SwiftSource(try AppSource.read("App/Sources/Projects/ProjectSession.swift"))
        let run = try #require(session.function("run"), "ProjectSession.run")
        let body = session.body(run)
        let code = body.filter(\.isCode).map(\.text)
        let loop = try #require(Self.occurrences(of: ["while", "!", "Task", ".", "isCancelled"], in: code).first, "the save loop")
        let before = Array(code[..<loop])
        var tracked: [String] = []
        for n in Self.occurrences(of: ["readiness", ".", "track", "(", "."], in: before) { tracked.append(before[n + 5]) }
        #expect(tracked.sorted() == SessionReadiness.Load.allCases.map(\.rawValue).sorted(), "tracked: \(tracked)")
        // Each `async let` is tracked, and each other await before the loop is a tracked load or their tuple.
        for n in Self.occurrences(of: ["async", "let"], in: before) {
            let rest = before[n...].prefix(while: { $0 != "readiness" && $0 != "async" || $0 == "async" })
            let equals = try #require(before[n...].firstIndex(of: "="))
            #expect(before[equals + 1] == "readiness", "async let \(before[n + 2]) is not tracked (\(rest.prefix(6).joined(separator: " ")))")
        }
        var depth = 0
        for (n, word) in before.enumerated() {
            if word == "{" { depth += 1 } else if word == "}" { depth -= 1 }
            guard depth == 0, word == "await", n + 1 < before.count else { continue }
            #expect(before[n + 1] == "readiness" || before[n + 1] == "(", "an await before the save loop that the readiness does not cover: \(before[n...].prefix(5).joined(separator: " "))")
        }
        // (b) The agent layer waits for the session's loads only through `readySession` (its
        // `readiness.wait`), never in a loop of its own on one property: every loop with a sleep is named.
        var loops: [(file: String, function: String, line: Int, what: String)] = []
        for (file, source) in Self.sources.sorted(by: { $0.key < $1.key }) {
            let t = source.tokens
            // `for` as a loop, not the argument label of `Task.sleep(for:)`.
            for k in t.indices where t[k].isCode && (t[k].text == "while" || t[k].text == "for") && (k + 1 >= t.count || t[k + 1].text != ":") {
                guard let open = (k..<t.count).first(where: { t[$0].isCode && t[$0].text == "{" }), let close = source.matching(open) else { continue }
                let inside = t[open..<close].filter(\.isCode).map(\.text)
                let head = t[k..<open].filter(\.isCode).map(\.text)
                if !Self.occurrences(of: ["Task", ".", "sleep"], in: inside + head).isEmpty {
                    loops.append((file, source.enclosingFunction(of: k)?.name ?? "(top level)", t[k].line, "a loop that sleeps until \(head.joined(separator: " "))"))
                }
            }
        }
        Self.judge("R7", found: loops, allowed: Self.r7Allowed)
        let controller = SwiftSource(try AppSource.read(Self.controller))
        let ready = try #require(controller.function("readySession"))
        #expect(!Self.occurrences(of: ["readiness", ".", "wait", "("], in: controller.body(ready).filter(\.isCode).map(\.text)).isEmpty)
        // No wait on one property of the store (the old `waitForStructure`) anywhere in the agent layer.
        for (file, source) in Self.sources {
            let words = source.tokens.filter(\.isCode).map(\.text)
            #expect(Self.occurrences(of: ["store", ".", "project", "==", "nil"], in: words).isEmpty, "\(file): waits for store.project alone")
        }
    }
}
