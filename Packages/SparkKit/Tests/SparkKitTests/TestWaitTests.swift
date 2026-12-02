import Foundation
import Testing

/// The tests' wait for an event (TestWait.swift), and the rule that no test assumes another
/// task's state after a `Task.yield()` (flake2, 2026-11-26).
@Suite struct TestWaitTests {
    /// Measured from the first poll, not from the test's start: a test
    /// that starts in the run's first wave can wait seconds for its first turn.
    @Test func untilReturnsAsSoonAsTheConditionHolds() async {
        var polls = 0
        var first: ContinuousClock.Instant?
        #expect(await TestWait.until { if first == nil { first = .now }; polls += 1; return polls >= 3 })
        #expect(polls == 3 && first.map { ContinuousClock.now - $0 < .seconds(5) } == true)
    }

    /// A condition that never holds is an issue at the caller's line, never a quiet return.
    @Test func untilRecordsAnIssueWhenTheConditionNeverHolds() async {
        await withKnownIssue("the condition never holds") {
            #expect(await TestWait.until(0.05) { false } == false)
        }
    }

    /// A `Task.yield()` gives no other task time to run on a loaded Mac, and N of them can pass in
    /// microseconds: wait for the event (`TestWait.until`, a gate) instead. The yields left:
    /// - RadioPlayResumeTests: a stand-in for the sheet's task, which runs until it is cancelled;
    /// - QuitCleanupTests (2): a second run is given the chance to do what it must not (stop the
    ///   helper again, stop it during the save). The check after them can only pass when it should
    ///   fail, never fail when it should pass, and there is no event for "it did nothing".
    @Test func noTestAssumesAnotherTasksStateAfterAYield() async throws {
        let allowed = ["RadioPlayResumeTests.swift": 1, "QuitCleanupTests.swift": 2]
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var found: [String: [Int]] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where url.pathExtension == "swift" && url.lastPathComponent != "TestWaitTests.swift" {
            for (index, line) in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                if code.contains("Task.yield()") { found[url.lastPathComponent, default: []].append(index + 1) }
            }
        }
        for (file, lines) in found.sorted(by: { $0.key < $1.key }) where lines.count > (allowed[file] ?? 0) {
            Issue.record("\(file):\(lines.map(String.init).joined(separator: ",")): Task.yield() as a wait; use TestWait.until or a gate")
        }
        for (file, count) in allowed {
            #expect(found[file]?.count == count, "\(file): \(found[file]?.count ?? 0) yields, the rule allows \(count): lower it")
        }
    }
}
