import Foundation
import Testing
@testable import SparkKit

/// Callbacks that may arrive off the main thread reach the main actor without trapping (block
/// filmfix, after Drömmer's crash: a CoreAudio listener closure in a @MainActor class was
/// main-actor isolated, CoreAudio called it on a utility queue, and Swift 6's runtime check
/// trapped in `_dispatch_assert_queue_fail`). `MainActor.assumeIsolated` in such a callback
/// traps the same way. The two found in Flimmer, a sibling step's undo notifications (observed
/// with `queue: nil`) and the updater's key-value observing, go through `MainActorHop.run`.
@MainActor @Suite struct OffMainCallbackTests {
    @MainActor final class Log { var lines: [String] = [] }

    /// Posts `name` from a thread of the global queue and returns once it has been posted.
    private func postOffMain(_ name: Notification.Name, object: AnyObject) async {
        nonisolated(unsafe) let object = object
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                #expect(!Thread.isMainThread)
                NotificationCenter.default.post(name: name, object: object)
                done.resume()
            }
        }
    }

    @Test func theHopRunsAtOnceOnTheMainThreadAndOnTheMainActorFromAnother() async {
        let log = Log()
        MainActorHop.run { log.lines.append("main") }
        #expect(log.lines == ["main"], "on the main thread: at once, in order")
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                MainActorHop.run {
                    MainActor.preconditionIsolated()
                    log.lines.append("utility")
                }
                done.resume()
            }
        }
        await TestWait.until { log.lines == ["main", "utility"] }
    }

    /// A sibling's step hears that its undo history moved on from whatever thread the undo
    /// manager posts on: no trap, and the step is no longer the latest.
    @Test func aSiblingStepHearsItsUndoManagerFromAnotherThread() async throws {
        let plan = SiblingPlanUndoTests()
        let server = FakePlanServer(clips: plan.f.clips, tracks: plan.f.tracks)
        let undo = UndoManager()
        let step = try await plan.carryOut(server, sibling: "Jämmer", undo: undo)
        #expect(step.isLatest)
        await postOffMain(.NSUndoManagerDidOpenUndoGroup, object: undo)
        await TestWait.until { !step.isLatest }
        // On the main thread it is told at once, as before.
        let undoAgain = UndoManager()
        let again = try await plan.carryOut(FakePlanServer(clips: plan.f.clips, tracks: plan.f.tracks), sibling: "Jämmer", undo: undoAgain)
        #expect(again.isLatest)
        NotificationCenter.default.post(name: .NSUndoManagerDidCloseUndoGroup, object: undoAgain)
        #expect(!again.isLatest)
    }
}

/// The rule, read from the sources: a closure given to `addObserver(forName:…queue: nil…)` or to
/// key-value observing (`.observe(\…)`) runs on whatever thread posts or changes, so it never
/// calls `MainActor.assumeIsolated` bare: through `MainActorHop.run`, a `Task { @MainActor … }`,
/// `DispatchQueue.main.async`, or on a line that checks `Thread.isMainThread` first.
@Suite struct OffMainCallbackRuleTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The callbacks in `source` that may run off the main thread and call `assumeIsolated` bare: their lines.
    static func offenders(in source: String) -> [Int] {
        let text = Array(source)
        var found: [Int] = []
        let starts = ["addObserver(forName:", ".observe(\\"].flatMap { needle in
            source.ranges(of: needle).map { source.distance(from: source.startIndex, to: $0.lowerBound) }
        }
        for start in starts {
            // The call's arguments run to the closure's opening brace.
            guard let open = text[start...].firstIndex(of: "{") else { continue }
            let call = String(text[start..<open])
            if call.hasPrefix("addObserver"), !call.contains("queue: nil") { continue }
            var depth = 0, end = open
            for i in open..<text.count {
                if text[i] == "{" { depth += 1 } else if text[i] == "}" { depth -= 1; if depth == 0 { end = i; break } }
            }
            let firstLine = text[..<open].filter { $0 == "\n" }.count + 1
            for (n, line) in String(text[open...end]).components(separatedBy: "\n").enumerated()
            where line.contains("MainActor.assumeIsolated") && !line.contains("Thread.isMainThread") && !line.contains("DispatchQueue.main.async") {
                found.append(firstLine + n)
            }
        }
        return found
    }

    @Test func noCallbackThatMayRunOffTheMainThreadAssumesTheMainActor() throws {
        var files: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources/SparkKit"] {
            let base = Self.root.appendingPathComponent(folder)
            guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walk where url.pathExtension == "swift" { files.append(url.path) }
        }
        #expect(files.count > 300, "the sources were found (\(files.count))")
        for file in files {
            let source = try String(contentsOfFile: file, encoding: .utf8)
            #expect(Self.offenders(in: source).isEmpty, "\(file): MainActor.assumeIsolated in a callback that may run off the main thread, lines \(Self.offenders(in: source)); use MainActorHop.run")
        }
        // The two that did, now through the hop.
        for file in ["Packages/SparkKit/Sources/SparkKit/Siblings/SiblingPlanStep.swift", "App/Sources/Settings/AppUpdater.swift"] {
            let source = (try? String(contentsOf: Self.root.appendingPathComponent(file), encoding: .utf8)) ?? ""
            #expect(source.contains("MainActorHop.run"), "\(file) reaches the main actor through MainActorHop.run")
        }
    }

    /// The rule catches the pattern and leaves the safe forms alone.
    @Test func theRuleCatchesABareAssumeInACallback() {
        let bare = """
        center.addObserver(forName: name, object: undoManager, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLatest = false }
        }
        """
        #expect(Self.offenders(in: bare) == [2])
        #expect(Self.offenders(in: "x = item.observe(\\.status) { _, _ in\n    MainActor.assumeIsolated { go() }\n}") == [2])
        #expect(Self.offenders(in: bare.replacingOccurrences(of: "queue: nil", with: "queue: .main")).isEmpty, "on the main queue it may")
        #expect(Self.offenders(in: bare.replacingOccurrences(of: "MainActor.assumeIsolated", with: "MainActorHop.run")).isEmpty)
        #expect(Self.offenders(in: bare.replacingOccurrences(of: "MainActor.assumeIsolated {", with: "if Thread.isMainThread { MainActor.assumeIsolated {")).isEmpty)
    }
}
