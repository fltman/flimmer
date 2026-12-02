import Foundation
import Testing
@testable import SparkKit

/// Nothing in the app blocks a thread waiting for other work.
///
/// A thread that waits for work that needs a thread (a semaphore a task signals, a group a
/// queue leaves, a process's exit) can hang the window when it is the main thread, and starve
/// Swift's cooperative pool when it is one of its threads. The one real case was the local
/// helper's exit report, which held a thread for up to 2 s (`drained.wait(timeout:)`, now
/// `notify` and a time limit, whichever comes first: `ReportOnce`). What is left is a short
/// `queue.sync` used as a lock on a queue that never waits for anything itself: the counts are
/// listed here with the reason, and may only shrink.
@Suite struct NoBlockingWaitsTests {
    static let blockingScanRepo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The source of every Swift file of the app and SparkKit, comments and strings left out.
    static func blockingScanFiles() throws -> [(name: String, code: String)] {
        var all: [(String, String)] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            let files = FileManager.default.enumerator(at: blockingScanRepo.appendingPathComponent(folder), includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL } ?? []
            for file in files where file.pathExtension == "swift" {
                all.append((file.lastPathComponent, code(try String(contentsOf: file, encoding: .utf8))))
            }
        }
        return all
    }

    /// The text without `//` comments and without the contents of one-line string literals.
    static func code(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var out = "", inString = false, previous: Character = " "
            var chars = Array(line)[...]
            while let c = chars.first {
                chars = chars.dropFirst()
                if !inString, c == "/", chars.first == "/" { break }
                if c == "\"", previous != "\\" { inString.toggle(); out.append(c) } else if !inString { out.append(c) }
                previous = c
            }
            return out
        }.joined(separator: "\n")
    }

    /// What blocks the calling thread until other work is done.
    static let banned: [(pattern: String, what: String)] = [
        (#"DispatchSemaphore"#, "a semaphore"),
        (#"\b\w+\.wait\((timeout:[^)]*)?\)"#, "a group's or a semaphore's wait (an `await`'s is not one)"),
        (#"\.waitUntilExit\(\)"#, "waiting for a process to end"),
        (#"\bThread\.sleep\("#, "a sleeping thread"),
        (#"\busleep\("#, "a sleeping thread"),
        (#"DispatchQueue\.main\.sync"#, "waiting for the main thread"),
        (#"\bCFRunLoopRun\("#, "a run loop run by hand"),
    ]

    /// The matches of `pattern` in `code`, leaving out the ones an `await` earlier on the same
    /// line goes with (an async function's wait, which gives its thread back:
    /// `try await project.session?.readiness.wait()`).
    static func hits(of pattern: String, in code: String) throws -> [String] {
        let regex = try Regex(pattern)
        return code.matches(of: regex).compactMap { match in
            let line = code[..<match.range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
            return line.contains("await ") ? nil : String(code[match.range])
        }
    }

    @Test func nothingWaitsForOtherWork() throws {
        let files = try Self.blockingScanFiles()
        #expect(files.count > 400)
        for (name, code) in files {
            for rule in Self.banned {
                for hit in try Self.hits(of: rule.pattern, in: code) {
                    Issue.record("\(name): \(rule.what): \(hit)")
                }
            }
        }
    }

    /// `queue.sync` where a queue is a lock (its work is short and never waits itself), per file.
    static let syncAsALock: [String: (count: Int, why: String)] = [
        "CanvasJournal.swift": (3, "the journal's own file writes, in order on a queue that only writes files (crash safety: the write is on disk before the next step)"),
        "AgentHTTPServer.swift": (3, "the listener's port and connection count, read under the server's queue"),
        "PhotoshopLink.swift": (6, "the file watcher's flags, set and read under its queue"),
        "PlaybackOutputKeeper.swift": (1, "settle(), for the tests only"),
    ]

    @Test func aSyncIsALockAndTheirNumberOnlyShrinks() throws {
        var counted: [String: Int] = [:]
        for (name, code) in try Self.blockingScanFiles() {
            let n = code.matches(of: #/\.sync\s*(\{|\()/#).count
            if n > 0 { counted[name, default: 0] += n }
        }
        for (name, n) in counted {
            let allowed = Self.syncAsALock[name]?.count ?? 0
            #expect(n <= allowed, "\(name): \(n) .sync, \(allowed) allowed; a thread that waits for a queue can hang the window")
        }
        for (name, entry) in Self.syncAsALock {
            #expect(counted[name, default: 0] == entry.count, "\(name): the list says \(entry.count), the file has \(counted[name, default: 0]); lower the number")
        }
    }

    /// The helper's exit is reported by the drained pipe or its time limit, never by a wait.
    @Test func theHelpersExitIsReportedWithoutAWait() throws {
        let server = Self.code(try String(contentsOf: Self.blockingScanRepo.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Local/LocalServer.swift"), encoding: .utf8))
        #expect(!server.contains("drained.wait("))
        #expect(server.contains("drained.notify(queue: .global(qos: .utility)) { report.fire() }"))
        #expect(server.contains("DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { report.fire() }"))
        // Once, whichever comes first.
        let count = Counter()
        let once = ReportOnce { count.add() }
        once.fire(); once.fire()
        #expect(count.value == 1)
        // Fired from many threads at once, still once.
        let race = Counter()
        let racing = ReportOnce { race.add() }
        DispatchQueue.concurrentPerform(iterations: 64) { _ in racing.fire() }
        #expect(race.value == 1)
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }

    /// The rule catches what it is for, and not an `await`'s wait.
    @Test func theRuleSeesAWait() throws {
        let wait = Self.banned[1].pattern
        #expect(try !Self.hits(of: wait, in: "_ = drained.wait(timeout: .now() + 2)").isEmpty)
        #expect(try Self.hits(of: wait, in: "group.wait()") == ["group.wait()"])
        #expect(try Self.hits(of: wait, in: "let failure = await write.done.wait()").isEmpty)
        #expect(try Self.hits(of: wait, in: "try await session.readiness.wait()").isEmpty)
        #expect(try Self.hits(of: wait, in: "if project.session != nil { try await project.session?.readiness.wait() }").isEmpty)
        #expect(try !Self.hits(of: wait, in: "await other()\ngroup.wait()").isEmpty, "an await on another line is not this one's")
        #expect(try Self.hits(of: wait, in: Self.code(#"let s = "x.wait()" // y.wait()"#)).isEmpty, "strings and comments are not code")
    }
}
