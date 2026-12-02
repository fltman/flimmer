import Foundation
import Testing
@testable import SparkKit

/// Time limits answer at whichever comes first, the job or the limit, and never wait for the job
/// after the limit: `firstOf`, the agent's
/// `SessionReadiness.wait` (readySession's 20 s) and the quit's canvas save (`QuitCleanup`).
/// Every job here is held at a gate that ignores cancellation, as a save on its way does: a limit
/// built on a task group would wait for it, and the answer would never come at the limit.
@Suite struct FirstOfTests {
    /// A gate a job waits at until the test opens it. It ignores cancellation (no time anywhere).
    final class JobGate: @unchecked Sendable {
        private let lock = NSLock()
        private var opened = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var arrived = 0
        /// How many have come to the gate.
        var arrivals: Int { lock.withLock { arrived } }
        func wait() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let through = lock.withLock { () -> Bool in
                    arrived += 1
                    if !opened { waiting.append(continuation) }
                    return opened
                }
                if through { continuation.resume() }
            }
        }
        func open() {
            let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                opened = true
                defer { waiting = [] }
                return waiting
            }
            for continuation in all { continuation.resume() }
        }
    }

    final class Recorder<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [T] = []
        func add(_ value: T) { lock.withLock { values.append(value) } }
        var all: [T] { lock.withLock { values } }
    }

    // MARK: firstOf

    @Test func theJobsAnswerWhenItComesFirst() async {
        let late = Recorder<Int>()
        #expect(await firstOf(limit: .seconds(30), late: { late.add($0) }) { 7 } == 7)
        #expect(late.all.isEmpty, "an answer in time is not late")
    }

    /// The job is held past the limit: the answer is nil when the limit passes, while the job is
    /// still held; released, the job ends by itself, uncancelled, and its own answer is seen
    /// (`late`), once. A second resume of the continuation would crash the test process.
    @Test func aJobHeldPastTheLimitGivesNilAtTheLimitAndItsEndIsStillSeen() async {
        let job = JobGate(), limit = JobGate()
        let answers = Recorder<Int?>(), late = Recorder<Int>(), ended = Recorder<Bool>()
        let call = Task {
            answers.add(await firstOf(limit: .seconds(3600), sleep: { _ in await limit.wait() }, late: { late.add($0) }) {
                await job.wait()
                ended.add(Task.isCancelled)
                return 1
            })
        }
        await TestWait.until { job.arrivals == 1 && limit.arrivals == 1 }
        limit.open()
        // A task group would still be waiting for the job here: the limit would be no limit.
        await TestWait.until(5) { !answers.all.isEmpty }
        #expect(answers.all == [nil])
        #expect(ended.all.isEmpty, "the answer came while the job was still held")

        job.open()
        await call.value
        await TestWait.until { late.all == [1] }
        #expect(ended.all == [false], "the job was not cancelled at the limit, only no longer waited for")
        #expect(answers.all == [nil], "one answer")
    }

    /// On the real clock: nil once the limit's time has passed, with the job still held.
    @Test func onTheClockTheLimitIsItsSeconds() async {
        let job = JobGate()
        let answers = Recorder<Int?>(), took = Recorder<Duration>()
        let call = Task {
            let start = ContinuousClock.now
            answers.add(await firstOf(limit: .milliseconds(50)) { await job.wait(); return 1 })
            took.add(ContinuousClock.now - start)
        }
        await TestWait.until(5) { !answers.all.isEmpty }
        #expect(answers.all == [nil])
        #expect(took.all.allSatisfy { $0 >= .milliseconds(50) })
        #expect(job.arrivals == 1)
        job.open()
        await call.value
    }

    /// When the caller wants it, the job is cancelled at the limit (and still not waited for).
    @Test func theJobIsCancelledAtTheLimitWhenAsked() async {
        let job = JobGate(), limit = JobGate()
        let late = Recorder<Int>(), ended = Recorder<Bool>()
        let answers = Recorder<Int?>()
        let call = Task {
            answers.add(await firstOf(limit: .seconds(3600), cancelsJobAtLimit: true, sleep: { _ in await limit.wait() }, late: { late.add($0) }) {
                await job.wait()
                ended.add(Task.isCancelled)
                return 1
            })
        }
        await TestWait.until { job.arrivals == 1 && limit.arrivals == 1 }
        limit.open()
        await TestWait.until(5) { !answers.all.isEmpty }
        #expect(answers.all == [nil])
        job.open()
        await call.value
        await TestWait.until { late.all == [1] }
        #expect(ended.all == [true])
    }

    // MARK: readySession (SessionReadiness.wait)

    /// The agent's readySession: a load held past the limit gives 409 `not_ready` at the limit,
    /// with the load by name, while it is still held. Released, the load is done, a waiter with
    /// a longer limit is resumed once, and the session is ready.
    @MainActor @Test func aLoadHeldPastTheLimitGivesNotReadyAtTheLimitAndItsEndIsStillSeen() async {
        let readiness = SessionReadiness([.structure])
        let gate = JobGate()
        let loading = Task { @MainActor in await readiness.track(.structure) { await gate.wait() } }
        // The old limit stays until there is an event to measure from: a longer limit is never
        // the fix.
        await TestWait.until { gate.arrivals == 1 }
        let patient = Recorder<String>()
        let longer = Task { @MainActor in
            do { try await readiness.wait(limit: .seconds(3600)); patient.add("ready") } catch { patient.add((error as? AgentAPIError)?.reason ?? "\(error)") }
        }

        let start = ContinuousClock.now
        do {
            try await readiness.wait(limit: .milliseconds(100))
            Issue.record("ready while the load was held")
        } catch {
            #expect(error.reason == "not_ready")
            #expect(error.extra["notReady"] == .array([.string("structure")]))
        }
        #expect(ContinuousClock.now - start >= .milliseconds(100))
        #expect(!readiness.isReady && patient.all.isEmpty)

        gate.open()
        await loading.value
        await longer.value
        #expect(readiness.isReady)
        #expect(patient.all == ["ready"], "the waiter with the longer limit was resumed once, when the load was done")
        do { try await readiness.wait(limit: .zero) } catch { Issue.record("not ready after the load: \(error.message)") }
    }

    // MARK: A job path: the quit's canvas save

    /// The quit's canvas save held past its limit: the quit goes on to the helper at the limit,
    /// the step stays pending, and the save, released, ends by itself, never cancelled.
    @MainActor @Test func aCanvasSaveHeldPastItsLimitLetsTheQuitGoOnAndEndsByItself() async {
        let gate = JobGate()
        let ended = Recorder<Bool>()
        let calls = Recorder<String>()
        let cleanup = QuitCleanup(.init(
            markUploads: {}, saveWindowState: {}, flush: {}, removeTemporaryFiles: {},
            saveCanvases: {
                await gate.wait()
                ended.add(Task.isCancelled)
                return true
            },
            stopLocalHelper: { calls.add("stopLocalHelper") },
            dropHelperSecret: { calls.add("dropHelperSecret") }), saveCanvasesWithin: 0.1)
        let quitting = Task { @MainActor in await cleanup.run() }
        // The 5 s run from the save's start, the test's own event, not from the test's start: a
        // main-actor test of the run's first wave can wait seconds for its first turn (block
        // stall fix, item 4).
        await TestWait.until(60) { gate.arrivals == 1 }
        await TestWait.until(5) { calls.all.count == 2 }
        #expect(gate.arrivals == 1 && ended.all.isEmpty, "the quit went on while the save was held")
        #expect(calls.all == ["stopLocalHelper", "dropHelperSecret"])
        #expect(cleanup.pending == [.saveCanvases])
        gate.open()
        await quitting.value
        await TestWait.until { ended.all == [false] }
        #expect(cleanup.pending == [.saveCanvases], "a save that came back after the limit does not mark the step done")
    }

    // MARK: The rule

    /// No time limit is built on a task group: each task group in the app's and SparkKit's
    /// sources is a fan-out (every child does work, none sleeps), the five known ones. A new one
    /// that races a job against a sleep is to use `firstOf` instead.
    @Test func noTimeLimitIsATaskGroup() throws {
        var groups: [String] = []
        for root in ["Packages/SparkKit/Sources", "App/Sources"] {
            for (path, text) in try SourceCorpus.sources(under: root) {
                let url = URL(fileURLWithPath: path)
                let lines = text.components(separatedBy: "\n")
                for (index, line) in lines.enumerated() {
                    let code = line.components(separatedBy: "//").first ?? ""
                    guard code.contains("TaskGroup(of:") else { continue }
                    groups.append(url.lastPathComponent)
                    let body = lines[index..<min(lines.count, index + 12)].joined(separator: "\n")
                    #expect(!body.contains("sleep("), "\(url.lastPathComponent):\(index + 1): a task group that sleeps; a limit is firstOf")
                }
            }
        }
        #expect(groups.sorted() == ["AnimaticPlayback.swift", "AnimaticPlayback.swift", "CommentPins.swift",
                                    "ProjectStore.swift", "ScriptAnimaticRun.swift"],
                "the fan-outs; a new task group is checked here: \(groups.sorted())")
    }
}
