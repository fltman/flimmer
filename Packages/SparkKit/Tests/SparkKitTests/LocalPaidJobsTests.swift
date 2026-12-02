import Foundation
import Testing
@testable import SparkKit

/// Quitting asks while the helper has paid work in flight.
/// The helper says every change of its count (`FLIMMER {"event":"paid-jobs","running":N}`,
/// videoproducer `local/app.ts`); `LocalServer.paidJobsRunning` follows it and is 0 again when the
/// helper starts again or ends. The quit question is the usual one (`QuitPolicy`), with what the
/// jobs are when `/local/status` says. A stand-in helper that is a real process (`/bin/sh`, as in
/// LocalModeTests' process tests) prints the events; nothing is paid for.
@Suite(.serialized, .temporaryFolders) struct LocalPaidJobsTests {
    /// Prints `paid-jobs` 2 at its first start in this folder (not at a restart), and 0 when the
    /// test makes the file `zero`; runs until it is told to stop.
    private func helper(_ root: URL) -> LocalHelperLocation {
        let script = #"""
        if [ ! -f "$DATA_DIR/../once" ]; then touch "$DATA_DIR/../once"; printf 'FLIMMER {"event":"paid-jobs","running":2}\n'; fi
        trap 'exit 0' TERM
        while :; do
          if [ -f "$DATA_DIR/../zero" ]; then rm -f "$DATA_DIR/../zero"; printf 'FLIMMER {"event":"paid-jobs","running":0}\n'; fi
          sleep 0.02
        done
        """#
        return LocalHelperLocation(node: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], workingDirectory: root)
    }

    /// Healthy while the real process is alive; says what the paid jobs are when asked.
    private final class AliveProbe: LocalHelperProbe, @unchecked Sendable {
        let pid: @Sendable () async -> Int32?
        let kinds: LocalPaidJobs?
        init(pid: @escaping @Sendable () async -> Int32?, kinds: LocalPaidJobs? = nil) { self.pid = pid; self.kinds = kinds }
        func health(_ endpoint: LocalServerEndpoint) async -> LocalHealth? {
            guard let pid = await pid(), kill(pid, 0) == 0 else { return nil }
            return .ready
        }
        func shutdown(_ endpoint: LocalServerEndpoint) async -> Bool { false }
        func restore(_ endpoint: LocalServerEndpoint, name: String?) async throws -> String { "" }
        func reset(_ endpoint: LocalServerEndpoint) async throws {}
        func paidJobs(_ endpoint: LocalServerEndpoint, timeout: TimeInterval) async -> LocalPaidJobs? { kinds }
    }

    private actor ServerBox {
        var server: LocalServer?
        func set(_ server: LocalServer) { self.server = server }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func add(_ value: Int) { lock.withLock { values.append(value) } }
        var all: [Int] { lock.withLock { values } }
    }

    private func make(_ root: URL, kinds: LocalPaidJobs? = nil) async throws -> LocalServer {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let box = ServerBox()
        var timing = LocalServer.Timing()
        timing.pollInterval = 0.02
        timing.healthTimeout = 5
        timing.shutdownGrace = 0.3
        timing.terminateGrace = 3
        timing.restartDelay = { _ in 0.01 }
        let server = LocalServer(configuration: .init(location: helper(root), paths: LocalServerPaths(root: root), timing: timing),
                                 launcher: ProcessHelperLauncher(), probe: AliveProbe(pid: { await box.server?.helperPID }, kinds: kinds))
        await box.set(server)
        return server
    }

    /// Waits for `condition`, at most `timeout` seconds, and FAILS the test at the caller's line
    /// when it does not hold by then (it returns as soon as it holds).
    private func eventually(_ what: String, timeout: Double = 10, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if await condition() { return }
        Issue.record("timed out waiting for \(what) (\(timeout) s)", sourceLocation: sourceLocation)
    }

    private func isRunning(_ state: LocalServerState) -> Bool { if case .running = state { true } else { false } }

    @Test func theCountFollowsTheHelpersPaidJobsEvent() async throws {
        let root = TestTemp.folder("paid-jobs")
        let server = try await make(root)
        let seen = Seen()
        let follow = Task { for await n in await server.paidJobs() { seen.add(n) } }
        defer { follow.cancel() }
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        await eventually("the helper's 2") { await server.paidJobsRunning == 2 }
        try Data().write(to: root.appendingPathComponent("zero"))
        await eventually("the helper's 0") { await server.paidJobsRunning == 0 }
        await eventually("the stream to have both") { seen.all.contains(2) && seen.all.last == 0 }
        #expect(seen.all.first == 0, "the stream begins with the number now")
        await server.stop()
    }

    @Test func aHelperThatStartsAgainOrStopsHasNoPaidJobs() async throws {
        let root = TestTemp.folder("paid-jobs-restart")
        let server = try await make(root)
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        await eventually("the helper's 2") { await server.paidJobsRunning == 2 }
        let first = try #require(await server.helperPID)
        kill(first, SIGKILL)   // as `kill -9` from Terminal: the jobs went with it
        await eventually("a new helper process") {
            let pid = await server.helperPID, state = await server.state
            return pid != nil && pid != first && isRunning(state)
        }
        #expect(await server.paidJobsRunning == 0, "a restart has none (the new helper says nothing until it has some)")

        // And a stop: the count goes with the helper.
        try FileManager.default.removeItem(at: root.appendingPathComponent("once"))
        await server.stop()
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        await eventually("the new helper's 2") { await server.paidJobsRunning == 2 }
        await server.stop()
        #expect(await server.paidJobsRunning == 0)
    }

    @Test func theKindsAreAskedOnlyWhileThereArePaidJobs() async throws {
        let root = TestTemp.folder("paid-jobs-kinds")
        let kinds = LocalPaidJobs(running: 2, kinds: ["radio-play": 1, "image": 1])
        let server = try await make(root, kinds: kinds)
        #expect(await server.paidJobKinds() == nil, "no helper: nothing to ask")
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        await eventually("the helper's 2") { await server.paidJobsRunning == 2 }
        #expect(await server.paidJobKinds(timeout: LocalPaidJobsHold.kindsWithin) == kinds)
        try Data().write(to: root.appendingPathComponent("zero"))
        await eventually("the helper's 0") { await server.paidJobsRunning == 0 }
        #expect(await server.paidJobKinds() == nil, "none in flight: not asked")
        await server.stop()
        #expect(LocalPaidJobsHold.kindsWithin == 1)
        // `/local/status`'s part, as the helper writes it.
        struct Status: Decodable { var paidJobs: LocalPaidJobs? }
        let status = try JSONDecoder().decode(Status.self, from: Data(#"{"mode":"local","paidJobs":{"running":2,"kinds":{"radio-play":1,"image":1}},"requestsInFlight":0}"#.utf8))
        #expect(status.paidJobs == kinds)
    }
}

/// The question (`LocalPaidJobsHold`, `QuitPolicy`), and the app's side by its source.
@Suite(.swedish) struct LocalPaidJobsQuestionTests {
    @Test func thePaidJobsHoldGivesTheUsualQuestionWithTheLineAndNoneGivesNoHold() throws {
        #expect(LocalPaidJobsHold.hold(running: 0) == nil, "0: no hold")
        let two = try #require(LocalPaidJobsHold.hold(running: 2, kinds: LocalPaidJobs(running: 2, kinds: ["radio-play": 1, "image": 1])))
        #expect(two.id == "localHelper.paidJobs")
        #expect(two.summary == "2 betalda jobb pågår på den här Macen: 1 hörspel och 1 bild. Avslutar du nu avbryts de, och det som redan är betalt kan gå förlorat.")
        // The usual question: Avbryt the default and Esc (QuitController), the line, and what quitting does.
        #expect(QuitPolicy.decide(holds: [two], openSheets: 1) == .ask([two]))
        #expect(QuitPolicy.message([two]) == two.summary + "\nDet går förlorat om du avslutar nu.")
        // /local/status did not answer in time: only the number.
        #expect(LocalPaidJobsHold.hold(running: 1)?.summary == "1 betalt jobb pågår på den här Macen. Avslutar du nu avbryts det, och det som redan är betalt kan gå förlorat.")
        #expect(LocalPaidJobsHold.summary(running: 3, kinds: LocalPaidJobs(running: 3, kinds: ["text": 2, "made-up-kind": 1]), for: .quit)
                == "3 betalda jobb pågår på den här Macen: 2 körningar med textmodellen och 1 annat jobb. Avslutar du nu avbryts de, och det som redan är betalt kan gå förlorat.")
        // A switch of mode stops the helper too: the same jobs, in its words.
        #expect(LocalPaidJobsHold.summary(running: 2, kinds: nil, for: .switchMode)
                == "2 betalda jobb pågår på den här Macen. Byter du arbetssätt nu avbryts de, och det som redan är betalt kan gå förlorat.")
        #expect(LocalPaidJobsHold.switchAnyway == "Byt ändå")
        // Every kind the helper counts has its own words, in both languages.
        for kind in LocalPaidJobsHold.kindOrder {
            let sv = LocalPaidJobsHold.kindText(kind, 2)
            let en = Localization.$override.withValue(.english) { LocalPaidJobsHold.kindText(kind, 2) }
            #expect(sv.hasPrefix("2 ") && en.hasPrefix("2 ") && sv != LocalPaidJobsHold.kindText("other", 2), "\(kind)")
            #expect(!sv.contains("localPaidJobs") && !en.contains("localPaidJobs"), "\(kind)")
        }
    }

    /// The termination waiting for the helper gets longer than the
    /// helper's own stop at its slowest, so a helper that uses its time is not a last resort.
    @Test func aTerminationWaitsLongerThanTheHelpersSlowestStop() {
        let timing = LocalServer.Timing()
        #expect(timing.longestStop == timing.shutdownGrace + timing.terminateGrace + timing.killGrace)
        #expect(QuitProgress.finishWithin > timing.longestStop, "it was 12 s, the shutdown request's grace alone")
        #expect(QuitProgress.cleanupWithin > timing.longestStop)
        // The canvas saves come before the helper's stop and have a limit of their
        // own: both are counted in.
        #expect(QuitProgress.finishWithin > timing.longestStop + QuitCleanup.saveCanvasesWithin)
        #expect(QuitProgress.cleanupWithin > timing.longestStop + QuitCleanup.saveCanvasesWithin)
        var progress = QuitProgress()
        progress.confirm()
        progress.reachDelegate()
        #expect(progress.step(elapsed: timing.longestStop) == .wait, "a helper that uses all its time is not taken for a stuck quit")
        #expect(progress.step(elapsed: timing.longestStop + QuitCleanup.saveCanvasesWithin) == .wait,
                "nor a quit whose canvas saves and helper both use all their time")
    }

    /// The app's side (the app target has no unit tests): the session holds the quit while the helper
    /// has paid jobs (not a view: they belong to no window), the switch of mode asks the same before
    /// it stops the helper, and signing out never stops it (it is offered only with a server).
    @Test @concurrent nonisolated func theSessionHoldsQuitAndTheSwitchOfModeAsksTheSame() async throws {
        let session = try HitTargetTests.source("Session/AppSession.swift")
        #expect(session.contains("for await running in await server.paidJobs()"))
        #expect(session.contains("if let hold = LocalPaidJobsHold.hold(running: running) { QuitController.hold(hold) } else { QuitController.release(LocalPaidJobsHold.id) }"))
        #expect(session.contains("server.paidJobKinds(timeout: LocalPaidJobsHold.kindsWithin)"))
        let switchMode = String(session[try #require(session.range(of: "func switchMode(to new: AppMode) async {")).lowerBound...])
        let asks = try #require(switchMode.range(of: "QuitController.confirmStoppingHelper(")).lowerBound
        let stops = try #require(switchMode.range(of: "await localServer?.stop()")).lowerBound
        #expect(asks < stops, "asked before the helper is stopped")
        #expect(switchMode.contains("if mode == .local, QuitController.isHeld(LocalPaidJobsHold.id),"))
        // Every stop of the helper in the session: the switch of mode (asked above) and the quit (`QuitController`).
        #expect(session.components(separatedBy: "localServer?.stop()").count - 1 == 2)
        let shutdown = String(session[try #require(session.range(of: "func shutdownLocal() async {")).lowerBound...].prefix(200))
        #expect(shutdown.contains("await localServer?.stop()"))
        let signOut = String(session[try #require(session.range(of: "func signOut() async {")).lowerBound...].prefix(400))
        #expect(!signOut.contains("localServer"), "signing out does not stop the helper")
        let quit = try HitTargetTests.source("Support/QuitController.swift")
        #expect(quit.contains("static func confirmStoppingHelper(_ message: String) -> Bool {"))
        #expect(quit.contains("QuitPolicy.decide(holds: holds.values.sorted { $0.id < $1.id }, openSheets: sheets.count)"), "the hold is in the quit's own list")
    }
}
