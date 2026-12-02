import AVFoundation
import Foundation
import Testing
@testable import SparkKit

// MARK: - A fake helper

/// Stands in for the helper process and its endpoints: each launch follows the next entry of
/// `script`, and the test crashes it, lets it ignore signals, and reads what it was launched with.
final class FakeHelper: LocalHelperLauncher, LocalHelperProbe, @unchecked Sendable {
    /// The helper's exits, on a serial queue of its own: a serial queue
    /// gets a thread even when every core is busy, where `DispatchQueue.global()` got none for 4 s
    /// at the start of the full run, and a test that waits for the exit ran out of time.
    static let exits = DispatchQueue(label: "FakeHelper.exits")
    enum Behaviour: Sendable {
        /// Answers `/health` after `afterProbes` unanswered probes.
        case healthy(afterProbes: Int = 0)
        case recovery(LocalRecoveryInfo)
        /// Exits at once with this code, printing `lines` first.
        case exits(Int32, lines: [String] = [])
        /// Runs but never answers `/health`.
        case silent
        case launchFails
    }

    struct Live {
        var pid: Int32
        var behaviour: Behaviour
        var probes = 0
        var onExit: @Sendable (LocalHelperExit) -> Void
        var onLine: @Sendable (String) -> Void = { _ in }
    }

    private let lock = NSLock()
    private var script: [Behaviour]
    private var live: Live?
    private var nextPID: Int32 = 1000
    private(set) var launches: [LocalHelperLaunch] = []
    private(set) var signals: [Int32] = []
    private(set) var shutdownRequests = 0
    private(set) var restoreRequests: [String?] = []
    private(set) var resetRequests = 0
    /// Every `/health` probe, over all launches.
    private(set) var probes = 0
    var obeysShutdown = true
    var obeysTerminate = true
    /// The keys the helper was handed (`PUT /local/keys`), in order; what it says is still in its
    /// database (`GET /local/keys/stored`); and what it was told to empty.
    private(set) var handed: [LocalKeyHandover] = []
    var stored = LocalStoredKeys()
    private(set) var cleared: [[String]] = []
    /// Everything the helper was asked about keys, in order.
    private(set) var keyCalls: [String] = []
    /// False: a helper from before the hand-over (it answers 404).
    var takesKeys = true

    func handKeys(_ endpoint: LocalServerEndpoint, _ keys: LocalKeyHandover) async -> LocalHeldKeys? {
        lock.withLock {
            guard takesKeys, live != nil else { return nil }
            keyCalls.append("hand")
            handed.append(keys)
            return LocalHeldKeys(providerKeys: keys.providers.mapValues { $0 != nil }, customModels: keys.customModels.filter { $0.value != nil }.keys.sorted())
        }
    }

    func storedKeys(_ endpoint: LocalServerEndpoint) async -> LocalStoredKeys? {
        lock.withLock {
            guard takesKeys, live != nil else { return nil }
            keyCalls.append("stored")
            return stored
        }
    }

    func clearStoredKeys(_ endpoint: LocalServerEndpoint, ids: [String]) async -> [String] {
        lock.withLock {
            guard takesKeys, live != nil else { return [] }
            keyCalls.append("clear")
            cleared.append(ids)
            let emptied = ids.filter { stored.customModels[$0] != nil }
            for id in emptied { stored.customModels[id] = nil }
            return emptied
        }
    }

    init(_ script: [Behaviour]) { self.script = script }

    var launchCount: Int { lock.withLock { launches.count } }
    var livePID: Int32? { lock.withLock { live?.pid } }
    func recorded<T>(_ read: (FakeHelper) -> T) -> T { lock.withLock { read(self) } }

    private struct Handle: LocalHelperProcess {
        let pid: Int32
        let helper: FakeHelper
        func signal(_ signal: Int32) { helper.received(signal, pid: pid) }
    }

    func launch(_ launch: LocalHelperLaunch, onLine: @escaping @Sendable (String) -> Void,
                onExit: @escaping @Sendable (LocalHelperExit) -> Void) throws -> any LocalHelperProcess {
        let (pid, behaviour) = lock.withLock { () -> (Int32, Behaviour) in
            launches.append(launch)
            nextPID += 1
            let behaviour = script.isEmpty ? Behaviour.healthy() : script.removeFirst()
            return (nextPID, behaviour)
        }
        if case .launchFails = behaviour { throw CocoaError(.fileNoSuchFile) }
        lock.withLock { live = Live(pid: pid, behaviour: behaviour, onExit: onExit, onLine: onLine) }
        if case .exits(let code, let lines) = behaviour {
            lines.forEach(onLine)
            Self.exits.asyncAfter(deadline: .now() + 0.01) { self.exit(pid: pid, LocalHelperExit(code: code, signaled: false)) }
        }
        return Handle(pid: pid, helper: self)
    }

    private func exit(pid: Int32, _ exit: LocalHelperExit) {
        let handler = lock.withLock { () -> (@Sendable (LocalHelperExit) -> Void)? in
            guard let current = live, current.pid == pid else { return nil }
            live = nil
            return current.onExit
        }
        handler?(exit)
    }

    /// `kill -9` from outside.
    func crash() {
        guard let pid = livePID else { return }
        exit(pid: pid, LocalHelperExit(code: SIGKILL, signaled: true))
    }

    private func received(_ signal: Int32, pid: Int32) {
        lock.withLock { signals.append(signal) }
        if signal == SIGKILL { exit(pid: pid, LocalHelperExit(code: SIGKILL, signaled: true)) }
        if signal == SIGTERM, obeysTerminate { exit(pid: pid, LocalHelperExit(code: 0, signaled: false)) }
    }

    func health(_ endpoint: LocalServerEndpoint) async -> LocalHealth? {
        lock.withLock {
            probes += 1
            guard var current = live else { return nil }
            current.probes += 1
            live = current
            switch current.behaviour {
            case .healthy(let after): return current.probes > after ? .ready : nil
            case .recovery(let info): return .recovery(info)
            default: return nil
            }
        }
    }

    func shutdown(_ endpoint: LocalServerEndpoint) async -> Bool {
        let pid = lock.withLock { () -> Int32? in shutdownRequests += 1; return live?.pid }
        guard let pid else { return false }
        if obeysShutdown { Self.exits.asyncAfter(deadline: .now() + 0.02) { self.exit(pid: pid, LocalHelperExit(code: 0, signaled: false)) } }
        return true
    }

    func restore(_ endpoint: LocalServerEndpoint, name: String?) async throws -> String {
        let pid = lock.withLock { () -> Int32? in restoreRequests.append(name); return live?.pid }
        if let pid { Self.exits.asyncAfter(deadline: .now() + 0.02) { self.exit(pid: pid, LocalHelperExit(code: LocalHelperExit.restart, signaled: false)) } }
        return name ?? "flimmer-20261115T101500000Z.tar.gz"
    }

    func reset(_ endpoint: LocalServerEndpoint) async throws {
        let pid = lock.withLock { () -> Int32? in resetRequests += 1; return live?.pid }
        if let pid { Self.exits.asyncAfter(deadline: .now() + 0.02) { self.exit(pid: pid, LocalHelperExit(code: LocalHelperExit.restart, signaled: false)) } }
    }
}

/// A data folder for a local server. The suites here run with `.temporaryFolders`, which
/// removes it when the test ends: `makeServer` makes one for every test that does not bring
/// its own, and those were never removed (some twenty folders a run were left behind).
private func temporaryRoot() -> URL {
    TestTemp.folder("local")
}

/// The health limit as an event: it passes when the test says so, never by
/// itself. On the clock, the 2 s these tests had ran out while a loaded test process stood still
/// for about 4 s, and the controller killed a helper that was about to answer, or one that was
/// exiting with `locked` or `configuration` by itself (LocalServerLifecycleTests, 9 issues).
private final class HealthLimit: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [Double] = []
    private var passedUpTo = 0
    /// The limits asked for, one per launch, in order.
    var limits: [Double] { lock.withLock { made } }
    /// `LocalServer.Timing.healthDeadline`: one deadline per launch.
    func deadline(_ seconds: Double) -> @Sendable () -> Bool {
        let index = lock.withLock { made.append(seconds); return made.count - 1 }
        return { [self] in lock.withLock { index < passedUpTo } }
    }
    /// The limit of every launch so far has passed (not those of later launches).
    func pass() { lock.withLock { passedUpTo = made.count } }
    /// For a test that is not about the limit: it never passes.
    static let never: @Sendable (Double) -> @Sendable () -> Bool = { _ in { false } }
}

private func fastTiming() -> LocalServer.Timing {
    var timing = LocalServer.Timing()
    timing.pollInterval = 0.005
    timing.healthTimeout = 2
    timing.healthDeadline = HealthLimit.never
    timing.shutdownGrace = 0.3
    timing.terminateGrace = 0.3
    timing.maxRestarts = 4
    timing.restartDelay = { _ in 0.01 }
    return timing
}

private let fakeLocation = LocalHelperLocation(node: URL(fileURLWithPath: "/fake/node"), arguments: ["dist/local/main.js"],
                                               workingDirectory: URL(fileURLWithPath: "/fake/server"))

private func makeServer(_ helper: FakeHelper, root: URL = temporaryRoot(), timing: LocalServer.Timing = fastTiming(),
                        keys: @escaping @Sendable () -> [String: String] = { [:] },
                        providerKeys: @escaping @Sendable () -> [String: String?] = { [:] },
                        customModelKeys: LocalCustomModelKeys? = nil) -> LocalServer {
    LocalServer(configuration: .init(location: fakeLocation, paths: LocalServerPaths(root: root), ownerName: "Testare",
                                     language: "sv", keys: keys, providerKeys: providerKeys,
                                     customModelKeys: customModelKeys ?? LocalCustomModelKeys(store: LocalAIKeysTests.MemorySecrets(), durable: true), timing: timing),
                launcher: helper, probe: helper, secret: String(repeating: "s", count: 64))
}

/// Waits until `condition` holds (the controller works on its own actor).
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

// MARK: - Lifecycle

@Suite(.temporaryFolders) struct LocalServerLifecycleTests {
    @Test func launchesWithTheDataFolderAFreeLoopbackPortAndTheSecret() async throws {
        let helper = FakeHelper([.healthy()])
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let server = makeServer(helper, root: root)
        await server.start()
        let state = await server.waitUntilSettled()
        guard case .running(let endpoint) = state else { Issue.record("not running: \(state)"); return }

        let launch = try #require(helper.recorded { $0.launches.first })
        let env = launch.environment
        #expect(launch.location == fakeLocation)
        #expect(env["FLIMMER_MODE"] == "local")
        #expect(env["DATA_DIR"] == root.appendingPathComponent("Local").path)
        #expect(env["BACKUP_DIR"] == root.appendingPathComponent("Backups").path)
        #expect(env["FLIMMER_LOCAL_SECRET"] == String(repeating: "s", count: 64))
        #expect(env["PORT"] == String(endpoint.port))
        #expect(endpoint.port > 1024)
        #expect(env["FLIMMER_LOCAL_NAME"] == "Testare")
        #expect(env["FLIMMER_LANG"] == "sv")
        #expect(env["AUTO_ANALYZE_UPLOADS"] == "false")
        #expect(env["FLIMMER_RECOVERY"] == nil)
        // Nothing is inherited from this process.
        #expect(env["USER"] == nil && env["SHELL"] == nil)
        #expect(endpoint.baseURL.absoluteString == "http://127.0.0.1:\(endpoint.port)")
        #expect(endpoint.headers == ["X-Flimmer-Secret": String(repeating: "s", count: 64)])
        #expect(!"\(endpoint)".contains("ssss"), "the description never shows the secret")
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Local").path, isDirectory: &isDirectory) && isDirectory.boolValue)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Backups").path))
        await server.stop()
    }

    @Test func waitsForHealthBeforeItIsRunning() async {
        let helper = FakeHelper([.healthy(afterProbes: 12)])
        let server = makeServer(helper)
        var seen: [LocalServerState] = []
        await server.start()
        for await state in await server.states() {
            seen.append(state)
            if isRunning(state) { break }
        }
        #expect(seen.first == .starting(attempt: 1))
        #expect(seen.count == 2, "starting, then running: \(seen)")
        #expect(helper.recorded { $0.launches.count } == 1)
        await server.stop()
    }

    /// On the real clock (the default `clockDeadline`): a limit of 0.1 s that a stall can only
    /// make later, never earlier.
    @Test func aHelperThatNeverAnswersIsKilledAndCountedAsACrash() async {
        let helper = FakeHelper([.silent, .healthy()])
        var timing = fastTiming()
        timing.healthTimeout = 0.1
        timing.healthDeadline = LocalServer.Timing.clockDeadline
        let server = makeServer(helper, timing: timing)
        await server.start()
        await eventually("the second launch to be running") { isRunning(await server.state) }
        #expect(helper.recorded { $0.signals } == [SIGKILL])
        #expect(helper.launchCount == 2)
        await server.stop()
    }

    /// The helper is killed when its health limit has passed, and not before, however long the
    /// poller has been at it: the limit is the deadline's to decide, not the time since the launch.
    /// 0.05 s is long past while the test looks, and nothing happens until it
    /// passes the limit itself.
    @Test func aHelperIsKilledWhenItsHealthLimitHasPassedAndNotBefore() async {
        let helper = FakeHelper([.silent, .healthy()])
        let limit = HealthLimit()
        var timing = fastTiming()
        timing.healthTimeout = 0.05
        timing.healthDeadline = limit.deadline
        let server = makeServer(helper, timing: timing)
        let start = ContinuousClock.now
        await server.start()
        // Ten times the limit, probed many times (or killed, which is the fault).
        await TestWait.until {
            (ContinuousClock.now - start > .milliseconds(500) && helper.recorded { $0.probes } >= 10) || !helper.recorded { $0.signals }.isEmpty
        }
        #expect(helper.recorded { $0.signals }.isEmpty, "killed before its limit had passed")
        #expect(helper.launchCount == 1)
        #expect(await server.state == .starting(attempt: 1))
        #expect(limit.limits == [0.05], "one deadline for the launch, made with healthTimeout")

        limit.pass()
        await eventually("the second launch to be running") { isRunning(await server.state) }
        #expect(helper.recorded { $0.signals } == [SIGKILL])
        #expect(helper.launchCount == 2)
        #expect(limit.limits == [0.05, 0.05], "the second launch has a limit of its own")
        await server.stop()
    }

    @Test func aCrashedHelperIsStartedAgainOnTheSamePortWithTheSameSecret() async throws {
        let helper = FakeHelper([.healthy(), .healthy()])
        let server = makeServer(helper)
        await server.start()
        let first = try #require((await server.waitUntilSettled()).endpoint)
        let firstPID = try #require(await server.helperPID)

        helper.crash() // kill -9
        await eventually("the restart") { let state = await server.state; return helper.launchCount == 2 && isRunning(state) }
        let second = try #require(await server.state.endpoint)
        #expect(second == first, "the app's client and media URLs survive the restart")
        #expect(await server.helperPID != firstPID)
        let ports = helper.recorded { $0.launches.map { $0.environment["PORT"] } }
        #expect(ports[0] == ports[1])
        await server.stop()
    }

    @Test func restartsBackOffAndGiveUpAfterTheLimit() async {
        let helper = FakeHelper(Array(repeating: .exits(1, lines: ["boom"]), count: 10))
        let delays = LocalAPIClientTests.Recorder()
        var timing = fastTiming()
        timing.restartDelay = { attempt in delays.add(String(attempt)); return 0.005 }
        let server = makeServer(helper, timing: timing)
        await server.start()
        let state = await server.waitUntilSettled()
        guard case .failed(.crashed(let detail)) = state else { Issue.record("expected crashed, got \(state)"); return }
        #expect(detail.contains("boom"))
        #expect(helper.launchCount == 5, "the first launch and four restarts")
        #expect(delays.all == ["1", "2", "3", "4"])
        // Never healthy: from the third failure on the helper is told to start in recovery mode.
        let recovery = helper.recorded { $0.launches.map { $0.environment["FLIMMER_RECOVERY"] } }
        #expect(recovery == [nil, nil, nil, "1", "1"])
        // "Försök igen" starts over.
        await server.start()
        #expect(await server.state == .starting(attempt: 1))
        await server.stop()
    }

    @Test func theDefaultRestartDelayGrows() {
        let delay = LocalServer.Timing().restartDelay
        #expect(delay(1) < delay(2))
        #expect(delay(2) < delay(3))
        #expect(delay(20) <= 10)
    }

    @Test func aRestartRequestIsObeyedAtOnceAndNotCountedAsACrash() async {
        let helper = FakeHelper([.exits(LocalHelperExit.restart), .exits(LocalHelperExit.restart), .healthy()])
        var timing = fastTiming()
        timing.maxRestarts = 0
        let server = makeServer(helper, timing: timing)
        await server.start()
        await eventually("running after two restarts") { isRunning(await server.state) }
        #expect(helper.launchCount == 3)
        await server.stop()
    }

    @Test func stopAsksTheHelperToShutDownAndDoesNotRestartIt() async {
        let helper = FakeHelper([.healthy()])
        // The fake obeys the shutdown request at once; the grace is generous so that a loaded
        // machine running the whole suite in parallel does not make the controller fall back to
        // SIGTERM. It costs nothing
        // when the helper exits, which it does.
        var timing = fastTiming()
        timing.shutdownGrace = 10
        let server = makeServer(helper, timing: timing)
        await server.start()
        await server.waitUntilSettled()
        await server.stop()
        #expect(await server.state == .stopped)
        #expect(helper.recorded { $0.shutdownRequests } == 1)
        #expect(helper.recorded { $0.signals }.isEmpty, "a graceful shutdown needs no signal")
        #expect(helper.livePID == nil)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(helper.launchCount == 1, "a helper that was asked to stop is not started again")
        #expect(await server.helperPID == nil)
    }

    @Test func aHelperThatIgnoresShutdownGetsSIGTERMThenSIGKILL() async {
        let helper = FakeHelper([.healthy()])
        helper.obeysShutdown = false
        helper.obeysTerminate = false
        let server = makeServer(helper)
        await server.start()
        await server.waitUntilSettled()
        let started = Date()
        await server.stop()
        #expect(helper.recorded { $0.signals } == [SIGTERM, SIGKILL])
        #expect(await server.state == .stopped)
        #expect(Date().timeIntervalSince(started) >= 0.55, "it waited for the shutdown and for SIGTERM first")
    }

    @Test func stoppingWhileStartingTerminatesTheHelper() async {
        let helper = FakeHelper([.silent])
        let server = makeServer(helper)
        await server.start()
        #expect(await server.state == .starting(attempt: 1))
        await server.stop()
        #expect(helper.recorded { $0.signals } == [SIGTERM])
        #expect(helper.recorded { $0.shutdownRequests } == 0, "no endpoint to ask yet")
        #expect(await server.state == .stopped)
    }

    @Test func startIsIdempotentOneHelperPerController() async {
        let helper = FakeHelper([.healthy(afterProbes: 5)])
        let server = makeServer(helper)
        await server.start()
        await server.start()
        await server.waitUntilSettled()
        await server.start()
        #expect(helper.launchCount == 1)
        await server.stop()
    }

    @Test func aSecondFlimmerOnTheSameFolderIsRefusedByTheLockAndNotRetried() async {
        let line = #"FLIMMER {"event":"fatal","code":"locked","message":"Another Flimmer helper (pid 4242) is already using this data folder (/x).","pid":4242}"#
        let helper = FakeHelper([.exits(LocalHelperExit.locked, lines: [line])])
        let server = makeServer(helper)
        await server.start()
        let state = await server.waitUntilSettled()
        #expect(state == .failed(.locked(pid: 4242)))
        try? await Task.sleep(for: .milliseconds(60))
        #expect(helper.launchCount == 1, "a locked folder is not retried in a loop")
        #expect(LocalServerFailure.locked(pid: 4242).message == L("localServer.failure.locked"))
    }

    @Test func aConfigurationErrorIsReportedWithItsMessage() async {
        let line = #"FLIMMER {"event":"fatal","code":"config","message":"DATA_DIR must be an absolute path"}"#
        let helper = FakeHelper([.exits(LocalHelperExit.configuration, lines: ["ordinary log line", line])])
        let server = makeServer(helper)
        await server.start()
        #expect(await server.waitUntilSettled() == .failed(.configuration("DATA_DIR must be an absolute path")))
        #expect(helper.launchCount == 1)
    }

    @Test func withoutAHelperInTheBuildTheStateSaysSo() async {
        let server = LocalServer(configuration: .init(location: nil, paths: LocalServerPaths(root: temporaryRoot())),
                                 launcher: FakeHelper([]), probe: FakeHelper([]))
        await server.start()
        #expect(await server.state == .failed(.helperMissing))
    }

    @Test func aLaunchThatThrowsIsAFailureNotACrashLoop() async {
        let helper = FakeHelper([.launchFails])
        let server = makeServer(helper)
        await server.start()
        guard case .failed(.launch) = await server.state else { Issue.record("expected a launch failure"); return }
        #expect(helper.launchCount == 1)
    }

    @Test func secretsAreRandomAndLongEnough() {
        let a = LocalServer.makeSecret(), b = LocalServer.makeSecret()
        #expect(a.count == 64 && b.count == 64)
        #expect(a != b)
        #expect(a.allSatisfy { $0.isHexDigit })
    }

    @Test func aFreePortIsAFreeLoopbackPort() throws {
        let port = try #require(LocalPort.free())
        #expect(port > 1024 && port < 65536)
    }
}

// MARK: - Recovery

@Suite(.temporaryFolders) struct LocalRecoveryTests {
    private let info = LocalRecoveryInfo(reason: .openFailed, message: "Aborted()", backups: [
        LocalBackup(name: "flimmer-20261115T101500000Z.tar.gz", createdAt: Date(timeIntervalSince1970: 1_794_737_700), size: 5_000_000),
        LocalBackup(name: "flimmer-20261114T080000000Z.tar.gz", createdAt: Date(timeIntervalSince1970: 1_794_643_200), size: 4_900_000),
    ])

    @Test func aDatabaseThatDoesNotOpenIsReportedAndRestoredFromTheLatestBackup() async throws {
        let helper = FakeHelper([.recovery(info), .healthy()])
        let server = makeServer(helper)
        await server.start()
        let state = await server.waitUntilSettled()
        guard case .recovery(let endpoint, let reported) = state else { Issue.record("expected recovery, got \(state)"); return }
        #expect(reported == info)
        #expect(reported.latestBackup?.name == "flimmer-20261115T101500000Z.tar.gz")
        #expect(reported.explanation == L("recovery.reason.openFailed"))

        let restored = try await server.restore()
        #expect(restored == "flimmer-20261115T101500000Z.tar.gz")
        #expect(helper.recorded { $0.restoreRequests } == [nil], "no name: the helper takes the newest that opens")
        // The helper exits with "restart"; the controller starts it again on the same port.
        await eventually("running after the restore") { isRunning(await server.state) }
        #expect(await server.state.endpoint == endpoint)
        #expect(helper.launchCount == 2)
        await server.stop()
    }

    @Test func aNamedBackupCanBeRestoredAndStartingOverResets() async throws {
        let helper = FakeHelper([.recovery(info), .recovery(info), .healthy()])
        let server = makeServer(helper)
        await server.start()
        await server.waitUntilSettled()
        try await server.restore(name: "flimmer-20261114T080000000Z.tar.gz")
        #expect(helper.recorded { $0.restoreRequests } == ["flimmer-20261114T080000000Z.tar.gz"])
        await eventually("recovery again") { let state = await server.state; return helper.launchCount == 2 && state.endpoint != nil }
        try await server.reset()
        #expect(helper.recorded { $0.resetRequests } == 1)
        await eventually("running after starting over") { isRunning(await server.state) }
        await server.stop()
    }

    @Test func restoreIsRefusedWhenNothingNeedsRecovery() async {
        let helper = FakeHelper([.healthy()])
        let server = makeServer(helper)
        await server.start()
        await server.waitUntilSettled()
        await #expect(throws: APIError.self) { try await server.restore() }
        #expect(helper.recorded { $0.restoreRequests }.isEmpty)
        await server.stop()
    }

    @Test func theHelpersHealthAnswerIsParsed() throws {
        let ok = #"{"status":"ok","name":"flimmer-server","version":"1.0.0","mode":"local","timestamp":"2026-11-15T16:21:23.794Z"}"#
        #expect(HTTPHelperProbe.parseHealth(Data(ok.utf8)) == .ready)
        // A Flimmer *server* on that port is not our helper.
        #expect(HTTPHelperProbe.parseHealth(Data(ok.replacingOccurrences(of: #""mode":"local""#, with: #""mode":"server""#).utf8)) == nil)
        #expect(HTTPHelperProbe.parseHealth(Data(#"{"status":"ok","timestamp":"x"}"#.utf8)) == nil)
        #expect(HTTPHelperProbe.parseHealth(Data("<html>".utf8)) == nil)

        let recovery = #"""
        {"status":"recovery","name":"flimmer-server","version":"1.0.0","mode":"local","timestamp":"2026-11-15T16:21:23.794Z",
         "recovery":{"reason":"missing","message":"The database folder is missing or empty, but there are backups.",
          "dataDir":"/c/Local","backupDir":"/c/Backups","backups":[
            {"name":"flimmer-20261114T080000000Z.tar.gz","createdAt":"2026-11-14T08:00:00.000Z","size":4900000},
            {"name":"flimmer-20261115T101500123Z.tar.gz","createdAt":"2026-11-15T10:15:00.123Z","size":5000000}]}}
        """#
        guard case .recovery(let parsed)? = HTTPHelperProbe.parseHealth(Data(recovery.utf8)) else { Issue.record("not parsed"); return }
        #expect(parsed.reason == .missing)
        #expect(parsed.backups.map(\.name) == ["flimmer-20261115T101500123Z.tar.gz", "flimmer-20261114T080000000Z.tar.gz"], "newest first")
        #expect(parsed.latestBackup?.size == 5_000_000)
        #expect(parsed.explanation == L("recovery.reason.missing"))
        let unknown = #"{"status":"recovery","mode":"local","recovery":{"reason":"something_new","message":"x","backups":[]}}"#
        guard case .recovery(let other)? = HTTPHelperProbe.parseHealth(Data(unknown.utf8)) else { Issue.record("not parsed"); return }
        #expect(other.reason == .unknown && other.latestBackup == nil)
    }

    /// A damaged data page let the helper answer ready. It now reads every
    /// table at its start and answers recovery with reason "damaged", the table and the SQLSTATE.
    @Test(.swedish) func aDamagedTableIsItsOwnReason() throws {
        let recovery = #"""
        {"status":"recovery","mode":"local","recovery":{"reason":"damaged","relation":"public.shots","sqlstate":"XX001",
         "message":"The database is damaged: the table public.shots cannot be read (XX001: invalid page in block 43 of relation \"base/5/17628\"). Restore it from a backup.",
         "backups":[{"name":"flimmer-20261114T080000000Z.tar.gz","createdAt":"2026-11-14T08:00:00.000Z","size":4900000,"intact":true,"damage":null}]}}
        """#
        guard case .recovery(let parsed)? = HTTPHelperProbe.parseHealth(Data(recovery.utf8)) else { Issue.record("not parsed"); return }
        #expect(parsed.reason == .damaged)
        #expect(parsed.explanation == "En del av Flimmers databas på den här Macen är skadad och går inte att läsa. Det kan hända efter ett strömavbrott.")
        #expect(parsed.latestBackup?.name == "flimmer-20261114T080000000Z.tar.gz")
    }

    @Test(.english) func aDamagedTableIsSaidInEnglish() {
        let info = LocalRecoveryInfo(reason: .damaged, message: "", backups: [])
        #expect(info.explanation == "Part of Flimmer’s database on this Mac is damaged and cannot be read. That can happen after a power failure.")
    }

    /// The newest backup cut short was offered by its date. Now the helper
    /// marks it, and the app offers the newest intact one, and says that one is damaged.
    @Test(.swedish) func aDamagedBackupIsNotOffered() throws {
        let recovery = #"""
        {"status":"recovery","mode":"local","recovery":{"reason":"open_failed","message":"x","backups":[
          {"name":"flimmer-20261115T101500000Z.tar.gz","createdAt":"2026-11-15T10:15:00.000Z","size":2500000,"intact":false,"damage":"length"},
          {"name":"flimmer-20261114T080000000Z.tar.gz","createdAt":"2026-11-14T08:00:00.000Z","size":4900000,"intact":true,"damage":null}]}}
        """#
        guard case .recovery(let parsed)? = HTTPHelperProbe.parseHealth(Data(recovery.utf8)) else { Issue.record("not parsed"); return }
        #expect(parsed.backups.count == 2, "both listed")
        #expect(parsed.backups[0].damage == "length" && !parsed.backups[0].isOffered)
        #expect(parsed.latestBackup?.name == "flimmer-20261114T080000000Z.tar.gz", "the newest intact one")
        #expect(parsed.damagedNote == "1 kopia är skadad och erbjuds inte för återställning.")
        // Every one damaged: nothing to offer (the view then shows "no backup" and starting over).
        let none = LocalRecoveryInfo(reason: .openFailed, message: "", backups: parsed.backups.map { var b = $0; b.intact = false; return b })
        #expect(none.latestBackup == nil && none.damagedNote == "2 kopior är skadade och erbjuds inte för återställning.")
        // A helper that does not check: every backup offered, nothing said.
        #expect(info.latestBackup?.name == "flimmer-20261115T101500000Z.tar.gz" && info.damagedNote == nil)
    }
}

// MARK: - A real process

@Suite(.temporaryFolders) struct LocalServerProcessTests {
    /// A stand-in helper that is a real process: writes its environment's variable *names* to a
    /// file, prints an event line, and runs until it is told to stop.
    private func shellHelper(_ root: URL) -> LocalHelperLocation {
        let script = #"echo "started $$"; env | cut -d= -f1 | sort > "$DATA_DIR/../names.txt"; trap 'exit 0' TERM; while :; do sleep 0.05; done"#
        return LocalHelperLocation(node: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], workingDirectory: root)
    }

    /// Healthy while the real process is alive.
    private final class AliveProbe: LocalHelperProbe, @unchecked Sendable {
        let pid: @Sendable () async -> Int32?
        init(pid: @escaping @Sendable () async -> Int32?) { self.pid = pid }
        func health(_ endpoint: LocalServerEndpoint) async -> LocalHealth? {
            guard let pid = await pid(), kill(pid, 0) == 0 else { return nil }
            return .ready
        }
        func shutdown(_ endpoint: LocalServerEndpoint) async -> Bool { false }
        func restore(_ endpoint: LocalServerEndpoint, name: String?) async throws -> String { "" }
        func reset(_ endpoint: LocalServerEndpoint) async throws {}
    }

    private func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    @Test func aRealHelperProcessIsLaunchedRestartedAfterKill9AndTerminatedAtStop() async throws {
        let root = temporaryRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ServerBox()
        var timing = fastTiming()
        timing.pollInterval = 0.02
        timing.terminateGrace = 3
        let server = LocalServer(configuration: .init(location: shellHelper(root), paths: LocalServerPaths(root: root), timing: timing),
                                 launcher: ProcessHelperLauncher(), probe: AliveProbe(pid: { await box.server?.helperPID }))
        await box.set(server)
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        let first = try #require(await server.helperPID)
        #expect(alive(first))
        await eventually("the helper to have run") { FileManager.default.fileExists(atPath: root.appendingPathComponent("names.txt").path) }

        kill(first, SIGKILL) // as `kill -9` from Terminal
        await eventually("a new helper process") {
            let pid = await server.helperPID, state = await server.state
            return pid != nil && pid != first && isRunning(state)
        }
        let second = try #require(await server.helperPID)
        #expect(!alive(first) && alive(second))

        await server.stop()
        #expect(await server.state == .stopped)
        await eventually("the process to be gone") { !alive(second) }
        // The helper got exactly the environment the controller built, not this process's own.
        let names = try String(contentsOf: root.appendingPathComponent("names.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(names.contains("FLIMMER_LOCAL_SECRET") && names.contains("DATA_DIR") && names.contains("PORT"))
        #expect(!names.contains("USER") && !names.contains("SHELL") && !names.contains("SPARK_LIVE_URL"))
    }

    private actor ServerBox {
        var server: LocalServer?
        func set(_ server: LocalServer) { self.server = server }
    }

    @Test func helperOutputIsSplitIntoLines() async throws {
        let lines = LinesBox()
        let exited = AsyncStream.makeStream(of: LocalHelperExit.self)
        let location = LocalHelperLocation(node: URL(fileURLWithPath: "/bin/sh"),
                                           arguments: ["-c", #"printf 'one\ntwo\n'; printf 'FLIMMER {"event":"listening"}\nlast-without-newline'; exit 7"#],
                                           workingDirectory: TestTemp.root)
        _ = try ProcessHelperLauncher().launch(LocalHelperLaunch(location: location, environment: ["PATH": "/usr/bin:/bin"]),
                                               onLine: { lines.add($0) }, onExit: { exited.continuation.yield($0) })
        var code: LocalHelperExit?
        for await exit in exited.stream { code = exit; break }
        #expect(code == LocalHelperExit(code: 7, signaled: false))
        await eventually("all output") { lines.all.count == 4 }
        #expect(lines.all == ["one", "two", #"FLIMMER {"event":"listening"}"#, "last-without-newline"])
    }

    private final class LinesBox: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }
}

// MARK: - Keys

@Suite(.temporaryFolders) struct LocalAIKeysTests {
    final class MemorySecrets: LocalSecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]
        func get(_ account: String) -> String? { lock.withLock { values[account] } }
        func set(_ value: String, for account: String) throws { lock.withLock { values[account] = value } }
        func remove(_ account: String) { lock.withLock { values[account] = nil } }
        var accounts: [String] { lock.withLock { Array(values.keys) } }
    }

    /// Not a real key: nothing in the tests can reach a provider.
    private let fakeKey = "sk-or-native-e2e-not-a-real-key-0123456789abcdef"

    /// One obviously fake key per provider. No test hands any of them to anything but a fake
    /// helper or `/bin/sh`.
    private static let fakeKeys: [LocalAIKeys.Provider: String] = [
        .openRouter: "sk-or-native-e2e-not-a-real-key-0123456789abcdef",
        .fal: "native-e2e-not-a-real-fal-key-0123456789:fa1e",
        .openAI: "sk-native-e2e-not-a-real-openai-key-0123456789a1",
        .elevenLabs: "sk_native-e2e-not-a-real-elevenlabs-key-012345c3",
        .anthropic: "native-e2e-not-a-real-anthropic-key-0123456789",
        .xai: "native-e2e-not-a-real-xai-key-0123456789",
        .google: "native-e2e-not-a-real-google-key-0123456789",
        .berget: "native-e2e-not-a-real-berget-key-0123456789",
        .grunden: "native-e2e-not-a-real-grunden-key-0123456789",
        .hedra: "native-e2e-not-a-real-hedra-key-0123456789",
    ]

    @Test func thereIsAFakeKeyForEveryProvider() {
        #expect(Set(Self.fakeKeys.keys) == Set(LocalAIKeys.Provider.allCases))
        #expect(Set(Self.fakeKeys.values).count == LocalAIKeys.Provider.allCases.count)
    }

    @Test func everyProviderHasItsOwnKeychainItemAndVariables() throws {
        let store = MemorySecrets()
        let keys = LocalAIKeys(store: store)
        #expect(keys.stored().isEmpty)
        try keys.set(Dictionary(uniqueKeysWithValues: Self.fakeKeys.map { ($0.key, Optional($0.value)) }))
        #expect(Set(store.accounts) == ["local-ai-key.openRouter", "local-ai-key.fal", "local-ai-key.openAI", "local-ai-key.elevenLabs",
                                        "local-ai-key.anthropic", "local-ai-key.xai", "local-ai-key.google", "local-ai-key.berget", "local-ai-key.grunden",
                                        "local-ai-key.hedra"],
                "one item per provider")
        #expect(keys.stored() == Set(LocalAIKeys.Provider.allCases))
        let env = keys.environment()
        #expect(Set(env.keys) == Set(LocalAIKeys.clearedVariables), "no variable the server does not know")
        #expect(env["OPENROUTER_API_KEY"] == Self.fakeKeys[.openRouter])
        #expect(env["FAL_KEY"] == Self.fakeKeys[.fal] && env["FAL_API_KEY"] == Self.fakeKeys[.fal], "the server reads fal's key under both names")
        #expect(env["OPENAI_API_KEY"] == Self.fakeKeys[.openAI])
        // Replicate was removed: its variable is cleared, never set (a key stored for it before stays in the Keychain, unread).
        #expect(env["REPLICATE_API_TOKEN"] == "")
        #expect(env["ELEVENLABS_API_KEY"] == Self.fakeKeys[.elevenLabs])
        // The text services' keys (the common text interface, 2026-11-17), each under the names the server reads.
        #expect(env["ANTHROPIC_API_KEY"] == Self.fakeKeys[.anthropic] && env["XAI_API_KEY"] == Self.fakeKeys[.xai])
        #expect(env["GOOGLE_AI_API_KEY"] == Self.fakeKeys[.google] && env["GOOGLE_API_KEY"] == Self.fakeKeys[.google])
        #expect(env["BERGET_API_KEY"] == Self.fakeKeys[.berget] && env["GRUNDEN_API_KEY"] == Self.fakeKeys[.grunden])
        #expect(env["HEDRA_API_KEY"] == Self.fakeKeys[.hedra])
        for provider in LocalAIKeys.Provider.allCases {
            #expect(provider.environmentNames.allSatisfy(LocalAIKeys.clearedVariables.contains), "\(provider) is cleared when it has no key")
            #expect(!provider.usage.isEmpty && !provider.title.isEmpty)
            #expect(LocalAIKeys.Provider(provider.apiProvider) == provider)
        }
        #expect(LocalAIKeys.Provider(.googleAI) == .google, "Google's key is the Gemini API's, for text")

        // Removing one leaves the others; a batch can store and remove at once.
        try keys.set([.fal: nil, .openAI: "  "])
        #expect(keys.stored() == [.openRouter, .elevenLabs, .anthropic, .xai, .google, .berget, .grunden, .hedra])
        #expect(keys.environment()["FAL_KEY"] == "" && keys.environment()["FAL_API_KEY"] == "")
    }

    @Test func aStoredKeyIsNeverShownOnlyThatItIsThereAndHowItEnds() {
        for (provider, key) in Self.fakeKeys {
            let masked = LocalAIKeys.masked(key, for: provider)
            #expect(masked.hasSuffix("…\(key.suffix(4))"))
            // Nothing of the key but its last four characters and the provider's public prefix.
            let middle = key.dropFirst(provider == .fal ? 0 : 3).dropLast(4)
            #expect(!masked.contains(String(middle.prefix(8))), "\(provider): the key's own characters are not shown")
            #expect(masked.count <= 6 + 1 + 4)
            let said = LocalAIKeys.storedDescription(key)
            #expect(said == L("localKeys.stored.endingIn", String(key.suffix(4))))
            #expect(!said.contains(String(key.prefix(8))))
        }
        #expect(LocalAIKeys.masked("native-e2e-fal-not-a-key:0000", for: .fal) == "…0000", "fal's keys have no public prefix")
        #expect(LocalAIKeys.masked("not-sk-or-but-long-enough-1234", for: .openRouter) == "…1234", "a key without the prefix shows no start")
        #expect(LocalAIKeys.storedDescription(nil) == L("localKeys.stored.none"))
        #expect(LocalAIKeys.storedDescription("short") == L("localKeys.stored"))
    }

    /// A key that is added, changed or removed is handed to the RUNNING helper: nothing is
    /// restarted, and the helper is asked only when what it holds differs from what is stored.
    @Test func aChangedKeyIsHandedToTheRunningHelperWithoutARestart() async throws {
        let keys = LocalAIKeys(store: MemorySecrets())
        try keys.set(Self.fakeKeys[.openRouter], for: .openRouter)
        let helper = FakeHelper([.healthy(), .healthy()])
        let server = makeServer(helper, keys: { keys.environment() }, providerKeys: { keys.handover() })
        await server.start()
        await server.waitUntilSettled()
        #expect(helper.launchCount == 1)
        // When it answered, it was handed the keys as they are stored: every provider by the
        // server's name for it, nil where there is none.
        #expect(helper.recorded { $0.handed.count } == 1)
        let first = helper.recorded { $0.handed[0] }
        #expect(Set(first.providers.keys) == ["openrouter", "fal", "openai", "elevenlabs", "anthropic", "xai", "google_ai", "berget", "grunden", "hedra"])
        #expect(first.providers["openrouter"] == .some(Self.fakeKeys[.openRouter]) && first.providers["fal"] == .some(nil))

        // Nothing changed: the helper is not asked again, however often the settings ask.
        #expect(await server.handKeys())
        #expect(await server.handKeys())
        #expect(helper.recorded { $0.handed.count } == 1)

        // Three keys saved together, and the settings asking three times: ONE hand-over, no restart.
        try keys.set([.fal: Self.fakeKeys[.fal], .openAI: Self.fakeKeys[.openAI], .elevenLabs: Self.fakeKeys[.elevenLabs]])
        async let a = server.handKeys(), b = server.handKeys(), c = server.handKeys()
        #expect(await [a, b, c] == [true, true, true])
        #expect(helper.recorded { $0.handed.count } == 2, "one hand-over for the three keys")
        let second = helper.recorded { $0.handed[1] }
        #expect(second.providers["fal"] == .some(Self.fakeKeys[.fal]) && second.providers["openai"] == .some(Self.fakeKeys[.openAI])
                && second.providers["elevenlabs"] == .some(Self.fakeKeys[.elevenLabs]))
        #expect(second.providers["openrouter"] == .some(Self.fakeKeys[.openRouter]), "the key that did not change is still there")
        #expect(helper.launchCount == 1, "nothing was restarted")
        #expect(isRunning(await server.state))

        // A removed key is a change too: the helper is told to forget it.
        try keys.set(nil, for: .fal)
        #expect(await server.handKeys())
        #expect(helper.recorded { $0.handed.count } == 3)
        #expect(helper.recorded { $0.handed[2].providers["fal"] } == .some(nil))
        #expect(helper.launchCount == 1)

        // Not running: nothing to hand over; the next launch reads the keys from the Keychain.
        await server.stop()
        try keys.set(Self.fakeKeys[.fal], for: .fal)
        #expect(await server.handKeys() == false)
        await server.start()
        await server.waitUntilSettled()
        #expect(helper.recorded { $0.launches[1].environment["FAL_KEY"] } == Self.fakeKeys[.fal])
        #expect(helper.recorded { $0.handed.last?.providers["fal"] } == .some(Self.fakeKeys[.fal]))
        await server.stop()
    }

    /// A helper from before the hand-over (it does not know the endpoints) still starts, with
    /// the keys of its launch; `handKeys` says it did not take them.
    @Test func aHelperThatDoesNotTakeKeysStillRuns() async throws {
        let keys = LocalAIKeys(store: MemorySecrets())
        try keys.set(Self.fakeKeys[.fal], for: .fal)
        let helper = FakeHelper([.healthy()])
        helper.takesKeys = false
        let server = makeServer(helper, keys: { keys.environment() }, providerKeys: { keys.handover() })
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        #expect(helper.recorded { $0.launches[0].environment["FAL_KEY"] } == Self.fakeKeys[.fal])
        try keys.set(Self.fakeKeys[.openAI], for: .openAI)
        #expect(await server.handKeys() == false)
        #expect(helper.launchCount == 1)
        await server.stop()
    }

    /// Block keyreload: a key added while a project is open reaches the helper without a
    /// restart, and the open projects must then read the helper's model lists again. The signal
    /// they follow (`KeyChangeSignal`) is raised once for a hand-over the helper took, and never
    /// for the same keys again, for one it did not take, or with no helper running.
    @MainActor @Test func aKeyTheHelperTookRaisesTheChangeSignalOnceAndNothingElseDoes() async throws {
        let keys = LocalAIKeys(store: MemorySecrets())
        let helper = FakeHelper([.healthy()])
        let server = makeServer(helper, keys: { keys.environment() }, providerKeys: { keys.handover() })
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        let signal = KeyChangeSignal()
        var changes = signal.changes().makeAsyncIterator()

        // Nothing changed since the launch: nothing is sent and nothing is raised.
        #expect(await signal.handOver(to: server) == .unchanged)
        #expect(signal.count == 0)

        // A key added, and the settings asking three times together: one hand-over, raised once.
        try keys.set(Self.fakeKeys[.fal], for: .fal)
        async let a = signal.handOver(to: server), b = signal.handOver(to: server), c = signal.handOver(to: server)
        let outcomes = await [a, b, c]
        #expect(outcomes.filter { $0 == .handed }.count == 1 && outcomes.filter { $0 == .unchanged }.count == 2, "\(outcomes)")
        #expect(signal.count == 1)
        let first = await changes.next()
        #expect(first == KeyChangeSignal.Change(number: 1, workspaceId: nil))
        #expect(first?.concerns(workspaceId: "any workspace") == true, "in local mode every open project follows it")

        // The same key saved again: nothing.
        try keys.set(Self.fakeKeys[.fal], for: .fal)
        #expect(await signal.handOver(to: server) == .unchanged)
        #expect(signal.count == 1)

        // A hand-over the helper does not take: nothing is raised (it keeps the keys it had).
        helper.takesKeys = false
        try keys.set(Self.fakeKeys[.openAI], for: .openAI)
        #expect(await signal.handOver(to: server) == .refused)
        #expect(signal.count == 1)
        #expect(helper.recorded { $0.handed.count } == 2, "the launch's and the one change")
        // Taken at the next try: raised then, once.
        helper.takesKeys = true
        #expect(await signal.handOver(to: server) == .handed)
        #expect(signal.count == 2)
        #expect(await changes.next()?.number == 2)

        // No helper running: nothing (its next start reads the keys from the Keychain).
        await server.stop()
        try keys.set(nil, for: .fal)
        #expect(await signal.handOver(to: server) == .notRunning)
        #expect(signal.count == 2)

        // Against a server: a workspace's keys changed, and only its projects follow it.
        signal.workspaceKeysChanged("w1")
        let workspace = await changes.next()
        #expect(workspace?.number == 3 && workspace?.concerns(workspaceId: "w1") == true && workspace?.concerns(workspaceId: "w2") == false)
    }

    // MARK: A custom model's key: in the Keychain, never in the local database

    static let modelA = "0a000000-0000-4000-8000-00000000000a", modelB = "0b000000-0000-4000-8000-00000000000b"
    static let modelKeyA = "native-e2e-not-a-real-custom-model-key-aaaa", modelKeyB = "native-e2e-not-a-real-custom-model-key-bbbb"

    @Test func aCustomModelsKeyHasItsOwnKeychainItem() throws {
        let store = MemorySecrets()
        let models = LocalCustomModelKeys(store: store, durable: true)
        #expect(models.key(for: Self.modelA) == nil)
        try models.set("  \(Self.modelKeyA)\n", for: Self.modelA)
        #expect(models.key(for: Self.modelA) == Self.modelKeyA)
        #expect(store.get("custom-model.\(Self.modelA)") == Self.modelKeyA, "one item per model, named after its id")
        #expect(models.key(for: Self.modelA.uppercased()) == Self.modelKeyA, "the id's case does not matter")
        #expect(models.handover(for: [Self.modelA, Self.modelB]) == [Self.modelA: Self.modelKeyA], "only the models that have a key")
        try models.set(" ", for: Self.modelA)
        #expect(store.get("custom-model.\(Self.modelA)") == nil, "a blank key removes the item")
        try models.set(Self.modelKeyB, for: Self.modelB)
        models.remove(Self.modelB)
        #expect(models.key(for: Self.modelB) == nil)
    }

    /// THE SCRUB: a key an older version left in the local database goes into the Keychain,
    /// and ONLY THEN is it emptied from the database; the helper is handed every model's key.
    @Test func aKeyLeftInTheLocalDatabaseIsMovedToTheKeychainAndOnlyThenEmptied() async throws {
        let store = MemorySecrets()
        let models = LocalCustomModelKeys(store: store, durable: true)
        try models.set(Self.modelKeyB, for: Self.modelB)   // B's key is already in the Keychain
        let helper = FakeHelper([.healthy(), .healthy()])
        helper.stored = LocalStoredKeys(customModels: [Self.modelA: Self.modelKeyA], modelIds: [Self.modelA, Self.modelB])
        let server = makeServer(helper, customModelKeys: models)
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        #expect(models.key(for: Self.modelA) == Self.modelKeyA, "moved into the Keychain")
        #expect(helper.recorded { $0.cleared } == [[Self.modelA]], "and only that one was emptied from the database")
        #expect(helper.recorded { $0.stored.customModels }.isEmpty)
        // In that order: read, (Keychain), empty, hand over.
        #expect(helper.recorded { $0.keyCalls } == ["stored", "clear", "hand"])
        #expect(helper.recorded { $0.handed.last?.customModels } == [Self.modelA: Self.modelKeyA, Self.modelB: Self.modelKeyB])

        // The next start: nothing is left in the database, nothing is emptied, both keys are handed over.
        await server.stop()
        await server.start()
        await server.waitUntilSettled()
        #expect(helper.recorded { $0.cleared.count } == 1)
        #expect(helper.recorded { $0.handed.last?.customModels } == [Self.modelA: Self.modelKeyA, Self.modelB: Self.modelKeyB])

        // A model added while the helper runs: its key is in the Keychain, and the helper is handed it.
        let added = "0c000000-0000-4000-8000-00000000000c"
        helper.stored.modelIds.append(added)
        try models.set("native-e2e-not-a-real-custom-model-key-cccc", for: added)
        #expect(await server.handKeys())
        #expect(helper.recorded { $0.handed.last?.customModels[added] } == .some("native-e2e-not-a-real-custom-model-key-cccc"))
        #expect(helper.launchCount == 2, "no restart for it")
        await server.stop()
    }

    /// A key that could NOT be put safely in the Keychain stays in the database: a run that
    /// keeps its secrets in memory (`-ai.noKeychain`), and a Keychain that refuses.
    @Test func aKeyThatIsNotSafelyInTheKeychainIsNotEmptiedFromTheDatabase() async throws {
        final class Refusing: LocalSecretStore, @unchecked Sendable {
            func get(_ account: String) -> String? { nil }
            func set(_ value: String, for account: String) throws { throw CocoaError(.fileWriteNoPermission) }
            func remove(_ account: String) {}
        }
        for models in [LocalCustomModelKeys(store: MemorySecrets(), durable: false), LocalCustomModelKeys(store: Refusing(), durable: true)] {
            #expect(models.adopt([Self.modelA: Self.modelKeyA]).isEmpty)
            let helper = FakeHelper([.healthy()])
            helper.stored = LocalStoredKeys(customModels: [Self.modelA: Self.modelKeyA], modelIds: [Self.modelA])
            let server = makeServer(helper, customModelKeys: models)
            await server.start()
            #expect(isRunning(await server.waitUntilSettled()))
            #expect(helper.recorded { $0.cleared }.isEmpty, "nothing was emptied")
            #expect(helper.recorded { $0.stored.customModels } == [Self.modelA: Self.modelKeyA], "the key is still where it was")
            await server.stop()
        }
        // Blank values are never adopted, and a model that already has a key keeps it.
        let store = MemorySecrets()
        let models = LocalCustomModelKeys(store: store, durable: true)
        try models.set(Self.modelKeyB, for: Self.modelB)
        #expect(models.adopt([Self.modelA: "  ", Self.modelB: "an-older-value-from-the-database"]) == [Self.modelB])
        #expect(models.key(for: Self.modelB) == Self.modelKeyB, "the Keychain's key is the newer one")
    }

    /// The helper's settings encryption key: made once, 32 bytes, kept in the Keychain, and
    /// handed over under the server's variable name.
    @Test func theLocalEncryptionKeyIsMadeOnceAndKept() throws {
        let store = MemorySecrets()
        let key = LocalEncryptionKey(store: store)
        let first = try #require(key.loadOrCreate())
        #expect(Data(base64Encoded: first)?.count == 32)
        #expect(store.get("settings-encryption-key") == first)
        #expect(key.loadOrCreate() == first, "the same key at every launch")
        #expect(key.environment() == ["SETTINGS_ENCRYPTION_KEY": first])
        #expect(LocalEncryptionKey(store: MemorySecrets()).loadOrCreate() != first, "another Keychain makes its own")
        // A stored value that is not a key is replaced; a Keychain that keeps nothing gives none.
        try store.set("not-a-key", for: "settings-encryption-key")
        let replaced = try #require(key.loadOrCreate())
        #expect(replaced != "not-a-key" && Data(base64Encoded: replaced)?.count == 32)
        #expect(LocalEncryptionKey(store: NoSecrets()).environment().isEmpty)
    }

    /// A hand-over's fingerprint tells two sets of keys apart and is not a key; its body is
    /// what the helper reads, with null for a key to forget.
    @Test func aHandoverHasAFingerprintThatIsNotAKeyAndABodyWithNulls() throws {
        let one = LocalKeyHandover(providers: ["fal": Self.fakeKeys[.fal], "openai": nil], customModels: [Self.modelA: Self.modelKeyA])
        var other = one
        other.customModels[Self.modelA] = Self.modelKeyB
        #expect(one.fingerprint != other.fingerprint && one.fingerprint == LocalKeyHandover(providers: one.providers, customModels: one.customModels).fingerprint)
        #expect(one.fingerprint.count == 64 && !one.fingerprint.contains(Self.fakeKeys[.fal]!))
        #expect(LocalKeyHandover(providers: ["fal": nil]).fingerprint != LocalKeyHandover(providers: [:]).fingerprint)
        let body = try #require(try JSONSerialization.jsonObject(with: one.body()) as? [String: [String: Any]])
        #expect(body["providers"]?["fal"] as? String == Self.fakeKeys[.fal])
        #expect(body["providers"]?["openai"] is NSNull)
        #expect(body["customModels"]?[Self.modelA] as? String == Self.modelKeyA)
        #expect(Set(body.keys) == ["providers", "customModels"])
    }

    @Test func theFingerprintOfTheKeysIsNotAKey() {
        let keys = LocalAIKeys(store: MemorySecrets())
        let empty = LocalAIKeys.fingerprint(keys.environment())
        try? keys.set(Self.fakeKeys[.fal], for: .fal)
        let withFal = LocalAIKeys.fingerprint(keys.environment())
        #expect(empty != withFal)
        #expect(withFal.count == 64 && !withFal.contains(Self.fakeKeys[.fal]!))
        #expect(LocalAIKeys.fingerprint(keys.environment().merging(["PATH": "/x", "DATA_DIR": "/y"]) { a, _ in a }) == withFal, "only the key variables count")
    }

    @Test func theKeyIsStoredInTheSecretStoreAndRemovedWhenBlank() throws {
        let store = MemorySecrets()
        let keys = LocalAIKeys(store: store)
        #expect(keys.key(for: .openRouter) == nil && !keys.hasKey(for: .openRouter))
        try keys.set("  \(fakeKey)\n", for: .openRouter)
        #expect(keys.key(for: .openRouter) == fakeKey, "stored trimmed")
        #expect(store.accounts == ["local-ai-key.openRouter"])
        try keys.set("   ", for: .openRouter)
        #expect(keys.key(for: .openRouter) == nil)
        #expect(store.accounts.isEmpty)
    }

    @Test func theEnvironmentCarriesTheKeyAndClearsEveryOtherProviderVariable() throws {
        let keys = LocalAIKeys(store: MemorySecrets())
        var env = keys.environment()
        #expect(env["OPENROUTER_API_KEY"] == "")
        #expect(Set(env.keys) == Set(LocalAIKeys.clearedVariables))
        #expect(env.filter { !$0.value.isEmpty }.isEmpty, "no key: every provider variable is empty, so nothing leaks in")
        try keys.set(fakeKey, for: .openRouter)
        env = keys.environment()
        #expect(env["OPENROUTER_API_KEY"] == fakeKey)
        #expect(env.filter { !$0.value.isEmpty }.count == 1)
        #expect(LocalAIKeys.Provider.openRouter.environmentNames == ["OPENROUTER_API_KEY"])
    }

    @Test func aKeyIsShownMasked() {
        #expect(LocalAIKeys.masked(fakeKey) == "sk-or-…cdef")
        #expect(!LocalAIKeys.masked("short").contains("short"))
    }

    @Test func theMediaToolsReachTheHelperAsPathsAndNothingTheUserSetDoes() async throws {
        // With tools: both paths. A key store that (wrongly) held the variables does not win.
        let tools = LocalMediaTools(ffmpeg: URL(fileURLWithPath: "/Applications/Flimmer.app/Contents/Helpers/ffmpeg"),
                                    ffprobe: URL(fileURLWithPath: "/Applications/Flimmer.app/Contents/Helpers/ffprobe"))
        let helper = FakeHelper([.healthy()])
        let server = LocalServer(configuration: .init(location: fakeLocation, mediaTools: tools, paths: LocalServerPaths(root: temporaryRoot()),
                                                      keys: { ["FFMPEG_PATH": "/usr/local/bin/ffmpeg"] }, timing: fastTiming()),
                                 launcher: helper, probe: helper, secret: String(repeating: "s", count: 64))
        await server.start()
        await server.waitUntilSettled()
        #expect(helper.recorded { $0.launches[0].environment["FFMPEG_PATH"] } == "/Applications/Flimmer.app/Contents/Helpers/ffmpeg")
        #expect(helper.recorded { $0.launches[0].environment["FFPROBE_PATH"] } == "/Applications/Flimmer.app/Contents/Helpers/ffprobe")
        await server.stop()

        // Without tools: neither variable, so the helper answers needs_ffmpeg.
        let bare = FakeHelper([.healthy()])
        let without = LocalServer(configuration: .init(location: fakeLocation, paths: LocalServerPaths(root: temporaryRoot()),
                                                       keys: { ["FFMPEG_PATH": "/usr/local/bin/ffmpeg", "FFPROBE_PATH": "/usr/local/bin/ffprobe"] }, timing: fastTiming()),
                                  launcher: bare, probe: bare, secret: String(repeating: "s", count: 64))
        await without.start()
        await without.waitUntilSettled()
        #expect(bare.recorded { $0.launches[0].environment["FFMPEG_PATH"] } == nil)
        #expect(bare.recorded { $0.launches[0].environment["FFPROBE_PATH"] } == nil)
        await without.stop()
    }

    @Test func theMediaToolsAreFoundInTheBundleBothOrNeither() throws {
        let suite = "media-tools-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bundle = URL(fileURLWithPath: "/Applications/Flimmer.app")
        func locate(_ existing: Set<String>, env: [String: String] = [:]) -> LocalMediaTools? {
            LocalMediaToolsLocator.locate(bundleURL: bundle, environment: env, defaults: defaults) { existing.contains($0) }
        }
        let ffmpeg = "/Applications/Flimmer.app/Contents/Helpers/ffmpeg", ffprobe = "/Applications/Flimmer.app/Contents/Helpers/ffprobe"
        #expect(locate([]) == nil)
        #expect(locate([ffmpeg]) == nil, "ffmpeg without ffprobe")
        #expect(locate([ffprobe]) == nil)
        let both = try #require(locate([ffmpeg, ffprobe]))
        #expect(both.environment == ["FFMPEG_PATH": ffmpeg, "FFPROBE_PATH": ffprobe])
        // Development override (debug builds): both variables, or the launch arguments.
        let dev = locate([ffmpeg, ffprobe, "/opt/ff/ffmpeg", "/opt/ff/ffprobe"], env: ["FLIMMER_FFMPEG": "/opt/ff/ffmpeg", "FLIMMER_FFPROBE": "/opt/ff/ffprobe"])
        #expect(dev?.ffmpeg.path == "/opt/ff/ffmpeg" && dev?.ffprobe.path == "/opt/ff/ffprobe")
        #expect(locate([ffmpeg, ffprobe], env: ["FLIMMER_FFMPEG": "/opt/ff/ffmpeg"])?.ffmpeg.path == ffmpeg, "one variable alone is not an override")
        defaults.set("/opt/ff/ffmpeg", forKey: "localFfmpegPath")
        defaults.set("/opt/ff/ffprobe", forKey: "localFfprobePath")
        #expect(locate(["/opt/ff/ffmpeg", "/opt/ff/ffprobe"])?.ffprobe.path == "/opt/ff/ffprobe", "launch arguments work too")
    }

    @Test func theKeyReachesTheHelperInItsEnvironmentAtEveryLaunch() async throws {
        let store = MemorySecrets()
        let keys = LocalAIKeys(store: store)
        try keys.set(fakeKey, for: .openRouter)
        let helper = FakeHelper([.healthy(), .healthy()])
        let server = makeServer(helper, keys: { keys.environment() })
        await server.start()
        await server.waitUntilSettled()
        #expect(helper.recorded { $0.launches[0].environment["OPENROUTER_API_KEY"] } == fakeKey)
        #expect(helper.recorded { $0.launches[0].environment["FAL_KEY"] } == "")

        // A changed key reaches the helper with the restart the settings view asks for.
        try keys.set("sk-or-native-e2e-second-fake-key-000000000000", for: .openRouter)
        await server.restart()
        await server.waitUntilSettled()
        #expect(helper.recorded { $0.launches[1].environment["OPENROUTER_API_KEY"] } == "sk-or-native-e2e-second-fake-key-000000000000")
        await server.stop()
    }

    @Test func keysCannotOverrideWhatTheControllerSets() async {
        let helper = FakeHelper([.healthy()])
        let server = makeServer(helper, keys: { ["FLIMMER_MODE": "server", "DATA_DIR": "/elsewhere", "PATH": "/evil", "OPENROUTER_API_KEY": "k"] })
        await server.start()
        await server.waitUntilSettled()
        let env = helper.recorded { $0.launches[0].environment }
        #expect(env["FLIMMER_MODE"] == "local")
        #expect(env["DATA_DIR"]?.hasSuffix("/Local") == true)
        #expect(env["PATH"] == "/usr/bin:/bin")
        #expect(env["OPENROUTER_API_KEY"] == "k")
        await server.stop()
    }

    /// The key is handed over in memory. Nothing the app writes may contain it: not the data
    /// folder, not the backups folder, not the settings.
    @Test func theKeyNeverAppearsInAnyFile() async throws {
        let root = temporaryRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "flimmer-local-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        ModeSelection.store(.local, in: defaults)

        // Every provider has a key, saved the way the settings pane saves them.
        let keys = LocalAIKeys(store: MemorySecrets())
        try keys.set(Dictionary(uniqueKeysWithValues: Self.fakeKeys.map { ($0.key, Optional($0.value)) }))
        // A real child process that proves it received every key (it writes only their lengths,
        // one per variable, the key-length file last: the probe waits for that one).
        let variables = LocalAIKeys.Provider.allCases.flatMap(\.environmentNames)
        let lengths = variables.map { "\($0)=${#\($0)}" }.joined(separator: " ")
        let script = "printf '%s' \"\(lengths)\" > \"$DATA_DIR/key-lengths.txt\"; "
            + #"printf '%s' "${#OPENROUTER_API_KEY}" > "$DATA_DIR/key-length.txt"; echo "log line"; trap 'exit 0' TERM; while :; do sleep 0.05; done"#
        let location = LocalHelperLocation(node: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], workingDirectory: root)
        var timing = fastTiming()
        timing.terminateGrace = 3
        let secret = LocalServer.makeSecret()
        let server = LocalServer(configuration: .init(location: location, paths: LocalServerPaths(root: root), keys: { keys.environment() }, timing: timing),
                                 launcher: ProcessHelperLauncher(), probe: KeyFileProbe(file: root.appendingPathComponent("Local/key-length.txt")),
                                 secret: secret)
        await server.start()
        #expect(isRunning(await server.waitUntilSettled()))
        let length = try String(contentsOf: root.appendingPathComponent("Local/key-length.txt"), encoding: .utf8)
        #expect(length == String(fakeKey.count), "the helper did get the key")
        let received = try String(contentsOf: root.appendingPathComponent("Local/key-lengths.txt"), encoding: .utf8)
        let expected = LocalAIKeys.Provider.allCases.flatMap { provider in
            provider.environmentNames.map { "\($0)=\(Self.fakeKeys[provider]!.count)" }
        }.joined(separator: " ")
        #expect(received == expected, "the helper got every provider's key, under every name the server reads")
        // A key saved while the helper runs is handed to it in a request's body, in memory only
        // (this stand-in helper is a shell and takes no request: the key is then in the Keychain
        // for its next launch, and still in no file).
        try keys.set("sk_native-e2e-second-fake-elevenlabs-key-0000d4", for: .elevenLabs)
        #expect(await server.handKeys() == false)
        #expect(isRunning(await server.state))
        await server.stop()
        defaults.synchronize()

        var scanned = 0
        var places = [root]
        if let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first {
            places.append(library.appendingPathComponent("Preferences/\(suite).plist"))
        }
        for place in places {
            var files: [URL] = []
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: place.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let enumerator = FileManager.default.enumerator(at: place, includingPropertiesForKeys: [.isRegularFileKey])
                while let file = enumerator?.nextObject() as? URL {
                    if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(file) }
                }
            } else { files = [place] }
            for file in files {
                let data = try Data(contentsOf: file)
                scanned += 1
                for (provider, key) in Self.fakeKeys {
                    #expect(data.range(of: Data(key.utf8)) == nil, "the \(provider.title) key is in \(file.path)")
                }
                #expect(data.range(of: Data("sk_native-e2e-second-fake-elevenlabs-key-0000d4".utf8)) == nil, "the key saved later is in \(file.path)")
                #expect(data.range(of: Data(secret.utf8)) == nil, "the one-time secret is in \(file.path)")
                #expect(data.range(of: Data(LocalAIKeys.fingerprint(keys.environment()).utf8)) == nil, "not even the keys' fingerprint is in \(file.path)")
            }
        }
        #expect(scanned >= 2, "there were files to scan")
    }

    private struct KeyFileProbe: LocalHelperProbe {
        let file: URL
        func health(_ endpoint: LocalServerEndpoint) async -> LocalHealth? { FileManager.default.fileExists(atPath: file.path) ? .ready : nil }
        func shutdown(_ endpoint: LocalServerEndpoint) async -> Bool { false }
        func restore(_ endpoint: LocalServerEndpoint, name: String?) async throws -> String { "" }
        func reset(_ endpoint: LocalServerEndpoint) async throws {}
    }
}

// MARK: - Mode

@Suite(.temporaryFolders) struct AppModeTests {
    @Test func aNewInstallIsAskedAndAnExistingServerUserKeepsServerMode() {
        #expect(ModeSelection.resolve(stored: nil, storedServerURL: nil) == .ask)
        #expect(ModeSelection.resolve(stored: nil, storedServerURL: "  ") == .ask)
        #expect(ModeSelection.resolve(stored: nil, storedServerURL: "http://localhost:3001") == .use(.server),
                "someone who already has a server address is not moved to an empty local library")
        #expect(ModeSelection.resolve(stored: "local", storedServerURL: "http://localhost:3001") == .use(.local), "a stored choice wins")
        #expect(ModeSelection.resolve(stored: "server", storedServerURL: nil) == .use(.server))
        #expect(ModeSelection.resolve(stored: "something-else", storedServerURL: nil) == .ask)
    }

    @Test func theChoiceIsStoredAndReadBack() throws {
        let suite = "flimmer-mode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(ModeSelection.resolve(defaults) == .ask)
        defaults.set("https://flimmer.example", forKey: ModeSelection.serverURLKey)
        #expect(ModeSelection.resolve(defaults) == .use(.server))
        ModeSelection.store(.local, in: defaults)
        #expect(ModeSelection.resolve(defaults) == .use(.local))
        #expect(defaults.string(forKey: "appMode") == "local")
        #expect(defaults.string(forKey: ModeSelection.serverURLKey) == "https://flimmer.example", "the server address is kept for switching back")
        ModeSelection.store(.server, in: defaults)
        #expect(ModeSelection.resolve(defaults) == .use(.server))
    }

    @Test func theDefaultAnswerAndTheTitles() {
        #expect(AppMode.allCases.first == .local, "the default choice comes first")
        #expect(AppMode.local.title == L("appMode.local.title"))
        #expect(AppMode.server.title == L("appMode.server.title"))
        #expect(CollaborationFeature.localHint == L("collaboration.localHint"))
        for feature in CollaborationFeature.allCases {
            #expect(!feature.isAvailable(in: .local) && feature.isAvailable(in: .server))
        }
    }

    @Test func theAgentStatusModeField() {
        #expect(AppMode.statusField(.local) == .string("local"))
        #expect(AppMode.statusField(.server) == .string("server"))
        #expect(AppMode.statusField(nil) == .null, "before the first-start choice")
        // The documented operation names the field and its two values.
        let status = AgentOperations.all.first { $0.id == "status.get" }
        #expect(status?.summary.contains("`mode`: `local`") == true)
        #expect(status?.example.response.contains(#""mode":"server""#) == true)
    }

    @Test func theHelperIsFoundInTheBundleOrThroughTheDevelopmentOverride() throws {
        let suite = "flimmer-locator-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bundle = URL(fileURLWithPath: "/Applications/Flimmer.app")
        func locate(_ existing: Set<String>, env: [String: String] = [:]) -> LocalHelperLocation? {
            LocalHelperLocator.locate(bundleURL: bundle, environment: env, defaults: defaults) { existing.contains($0) }
        }
        #expect(locate([]) == nil)
        #expect(locate(["/Applications/Flimmer.app/Contents/Helpers/node"]) == nil, "node without a payload")
        let bundled = locate(["/Applications/Flimmer.app/Contents/Helpers/node",
                              "/Applications/Flimmer.app/Contents/Resources/server/dist/local/main.js"])
        #expect(bundled == LocalHelperLocation(node: URL(fileURLWithPath: "/Applications/Flimmer.app/Contents/Helpers/node"),
                                               arguments: ["dist/local/main.js"],
                                               workingDirectory: URL(fileURLWithPath: "/Applications/Flimmer.app/Contents/Resources/server")))
        // A checkout without a build runs the TypeScript entry through tsx.
        let dev = locate(["/opt/node/bin/node", "/src/videoproducer/server/src/local/main.ts"],
                         env: ["FLIMMER_NODE": "/opt/node/bin/node", "FLIMMER_SERVER_DIR": "/src/videoproducer/server"])
        #expect(dev?.arguments == ["--import", "tsx", "src/local/main.ts"])
        #expect(dev?.workingDirectory.path == "/src/videoproducer/server")
        // The override wins over the bundle, and a built payload wins over the sources.
        let both = locate(["/Applications/Flimmer.app/Contents/Helpers/node", "/Applications/Flimmer.app/Contents/Resources/server/dist/local/main.js",
                           "/opt/node/bin/node", "/payload/dist/local/main.js", "/payload/src/local/main.ts"],
                          env: ["FLIMMER_NODE": "/opt/node/bin/node", "FLIMMER_SERVER_DIR": "/payload"])
        #expect(both?.node.path == "/opt/node/bin/node" && both?.arguments == ["dist/local/main.js"])
        defaults.set("/opt/node/bin/node", forKey: "localNodePath")
        defaults.set("/payload", forKey: "localServerDir")
        #expect(locate(["/opt/node/bin/node", "/payload/dist/local/main.js"])?.workingDirectory.path == "/payload", "launch arguments work too")
    }

    @Test func thePathsAreInsideOneFolder() {
        let paths = LocalServerPaths(root: URL(fileURLWithPath: "/c/Library/Application Support/Flimmer"))
        #expect(paths.dataDirectory.path == "/c/Library/Application Support/Flimmer/Local")
        #expect(paths.backupDirectory.path == "/c/Library/Application Support/Flimmer/Backups")
        #expect(LocalServerPaths.standard().dataDirectory.path.hasSuffix("/Application Support/Flimmer/Local"))
    }
}

// MARK: - The API client in local mode

@Suite(.serialized, .temporaryFolders) struct LocalAPIClientTests {
    private func host(_ name: String) -> String { "local-\(name)-\(UUID().uuidString.prefix(6)).test" }

    @Test func everyRequestCarriesTheSecretAndTheSessionComesWithoutAnAccount() async throws {
        let seen = Recorder()
        let host = host("session")
        StubProtocol.setHandler({ request in
            seen.add("\(request.httpMethod ?? "") \(request.url?.path ?? "") secret=\(request.value(forHTTPHeaderField: "X-Flimmer-Secret") ?? "-") auth=\(request.value(forHTTPHeaderField: "Authorization") ?? "-")")
            if request.url?.path == "/local/session" {
                return (200, #"{"user":{"id":"u1","email":"local@flimmer.local","name":"Anna"},"tokens":{"accessToken":"a1","refreshToken":"r1"}}"#)
            }
            return (200, #"{"data":[]}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: StubProtocol.session,
                            extraHeaders: ["X-Flimmer-Secret": "the-secret"])
        #expect(api.isLocal)
        #expect(await api.isAuthenticated == false)
        let user = try await api.localSession()
        #expect(user.name == "Anna")
        #expect(await api.accessToken == "a1")
        let _: [JSONValue] = try await api.get("/api/workspaces")
        #expect(seen.all == ["POST /local/session secret=the-secret auth=-", "GET /api/workspaces secret=the-secret auth=Bearer a1"])

        var request = URLRequest(url: URL(string: "ws://\(host)/ws/events")!)
        api.prepare(&request)
        #expect(request.value(forHTTPHeaderField: "X-Flimmer-Secret") == "the-secret", "WebSocket handshakes carry it too")
    }

    @Test func aServerClientSendsNoExtraHeaders() async throws {
        let seen = Recorder()
        let host = host("server")
        StubProtocol.setHandler({ request in
            seen.add(request.value(forHTTPHeaderField: "X-Flimmer-Secret") ?? "-")
            return (200, #"{"data":[]}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: StubProtocol.session)
        #expect(!api.isLocal)
        await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))
        let _: [JSONValue] = try await api.get("/api/workspaces")
        #expect(seen.all == ["-"])
    }

    @Test(.swedish) func aFeatureThatNeedsFfmpegIsRefusedWithTheAppsOwnSwedishText() async throws {
        let host = host("ffmpeg")
        StubProtocol.setHandler({ _ in
            (501, #"{"error":"Rendering needs ffmpeg, and this copy of Flimmer was started without it (FFMPEG_PATH and FFPROBE_PATH are not set).","code":"needs_ffmpeg"}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: StubProtocol.session,
                            extraHeaders: ["X-Flimmer-Secret": "s"])
        await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))
        do {
            let _: JSONValue = try await api.post("/api/projects/p/render", JSONValue.object([:]))
            Issue.record("expected an error")
        } catch let error as APIError {
            guard case .server(let status, let message, let answer) = error else { Issue.record("\(error)"); return }
            #expect(status == 501)
            // What the user is shown is the app's text for the code; `message` keeps the server's words.
            let shown = error.localizedDescription
            #expect(shown == LocalModeText.needsFfmpeg)
            #expect(shown.contains("ffmpeg") && shown.contains("utvecklingsbygge") && !shown.contains("nästa steg"))
            #expect(message.hasPrefix("Rendering needs ffmpeg") && answer == ServerAnswer(code: "needs_ffmpeg", isLocal: true))
        }
        // Another refusal: the app's text for its code, and the server's own words in `message`.
        StubProtocol.setHandler({ _ in (403, #"{"error":"Insufficient permissions","code":"forbidden"}"#) }, host: host)
        do { let _: JSONValue = try await api.get("/api/x"); Issue.record("expected an error") } catch let error as APIError {
            guard case .server(_, let message, _) = error else { Issue.record("\(error)"); return }
            #expect(message == "Insufficient permissions")
            #expect(error.localizedDescription == L("serverError.forbidden"))
        }
        // A server older than the codes: its own message is what is shown.
        StubProtocol.setHandler({ _ in (403, #"{"error":"Insufficient permissions"}"#) }, host: host)
        do { let _: JSONValue = try await api.get("/api/x"); Issue.record("expected an error") } catch let error as APIError {
            #expect(error.localizedDescription == "Insufficient permissions")
        }
    }

    @Test func theLocalStatusIsDecoded() async throws {
        let host = host("status")
        StubProtocol.setHandler({ _ in
            (200, #"""
            {"mode":"local","dataDir":"/c/Local","backupDir":"/c/Backups","lastBackupAt":"2026-11-15T10:15:00.123Z","backupError":null,
             "unsavedChanges":true,"backups":[{"name":"flimmer-20261115T101500123Z.tar.gz","createdAt":"2026-11-15T10:15:00.123Z","size":5307767}],
             "ffmpeg":{"available":false,"reason":"needs_ffmpeg"}}
            """#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: StubProtocol.session,
                            extraHeaders: ["X-Flimmer-Secret": "s"])
        await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))
        let status = try await api.localStatus()
        #expect(status.backupDir == "/c/Backups")
        #expect(status.unsavedChanges)
        #expect(status.backups.first?.size == 5_307_767)
        #expect(status.lastBackupAt != nil)
        #expect(status.ffmpeg.available == false)
    }

    @Test func theMediaCookiesAreSessionCookiesForTheHelpersPortAndMediaPathsOnly() throws {
        let endpoint = LocalServerEndpoint(port: 51234, secret: "abc123")
        let cookies = endpoint.mediaCookies
        #expect(cookies.map(\.path).sorted() == ["/api/assets", "/uploads"])
        for cookie in cookies {
            #expect(cookie.name == "flimmer_secret" && cookie.value == "abc123")
            #expect(cookie.domain == "127.0.0.1")
            #expect(cookie.portList == [51234], "not for another program on this Mac")
            #expect(cookie.isSessionOnly, "never written to the cookie file")
        }
    }

    @Test func installingTheCookiesReplacesAnEarlierHelpersAndRemovingLeavesOthersAlone() throws {
        let storage = try #require(URLSessionConfiguration.ephemeral.httpCookieStorage) // in memory only
        storage.setCookie(try #require(HTTPCookie(properties: [.name: "other", .value: "x", .domain: "127.0.0.1", .path: "/"])))
        LocalServerEndpoint(port: 51234, secret: "first-secret").installMediaCookies(in: storage)
        LocalServerEndpoint(port: 51299, secret: "second-secret").installMediaCookies(in: storage)
        let secrets = (storage.cookies ?? []).filter { $0.name == "flimmer_secret" }
        #expect(secrets.count == 2 && secrets.allSatisfy { $0.value == "second-secret" && $0.portList == [51299] })
        LocalServerEndpoint.removeMediaCookies(from: storage)
        #expect((storage.cookies ?? []).map(\.name) == ["other"])
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }
}

// MARK: - Audio without ffmpeg

@Suite(.temporaryFolders) struct LocalAudioConversionTests {
    /// Two seconds of a tone as AIFF (what a server would hand to ffmpeg).
    private func writeTone(_ url: URL, seconds: Double = 2, rate: Double = 22_050, channels: AVAudioChannelCount = 2) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsBigEndianKey: true, AVLinearPCMIsFloatKey: false,
        ])
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            let samples = buffer.floatChannelData![channel]
            for i in 0..<Int(frames) { samples[i] = Float(sin(Double(i) / rate * 2 * .pi * 440) * 0.5) }
        }
        try file.write(from: buffer)
        file.close()
    }

    @Test func otherAudioBecomesA16BitWAVOfTheSameLength() throws {
        let folder = temporaryRoot()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Repliken (tagning 2).aiff")
        try writeTone(source)
        #expect(!LocalAudioConversion.isWAV(source))

        let wav = try LocalAudioConversion.wavCopy(of: source)
        defer { try? FileManager.default.removeItem(at: wav.deletingLastPathComponent()) }
        #expect(wav.lastPathComponent == "Repliken (tagning 2).wav", "the name the user sees is kept")
        #expect(wav.deletingLastPathComponent() != folder, "the original folder is not written to")
        let data = try Data(contentsOf: wav)
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: data[8..<12], as: UTF8.self) == "WAVE")
        let converted = try AVAudioFile(forReading: wav)
        #expect(converted.fileFormat.sampleRate == 22_050)
        #expect(converted.fileFormat.channelCount == 2)
        #expect(converted.fileFormat.streamDescription.pointee.mBitsPerChannel == 16)
        #expect(converted.length == 44_100, "exactly two seconds: the helper reads the length from the header")
        // What the server's own header reading would compute (bytes / byte rate).
        let byteRate = data.subdata(in: 28..<32).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(byteRate == 22_050 * 2 * 2)
        #expect(String(decoding: data[36..<40], as: UTF8.self) == "data", "the plain 44-byte header, no filler chunks")
        #expect(Double(data.count - 44) / Double(byteRate) == 2.0, "the length a server computes from the header")
    }

    @Test(.swedish) func wavIsRecognisedAndUnreadableFilesAreNamed() throws {
        #expect(LocalAudioConversion.isWAV(URL(fileURLWithPath: "/x/Ljud.WAV")))
        #expect(LocalAudioConversion.isWAV(URL(fileURLWithPath: "/x/a.wave")))
        #expect(!LocalAudioConversion.isWAV(URL(fileURLWithPath: "/x/a.mp3")))
        let folder = temporaryRoot()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let broken = folder.appendingPathComponent("trasig.mp3")
        try Data("not audio".utf8).write(to: broken)
        #expect(throws: LocalAudioConversion.Failure.unreadable("trasig.mp3")) { try LocalAudioConversion.wavCopy(of: broken) }
        #expect(LocalAudioConversion.Failure.unreadable("trasig.mp3").errorDescription == "trasig.mp3 kunde inte läsas som ljud på den här Macen.")
    }

    @Test func inLocalModeWithoutFfmpegAnUploadIsConvertedFirstWithFfmpegAndOnAServerItIsNot() async throws {
        let folder = temporaryRoot()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("musik.aiff")
        try writeTone(source, seconds: 0.5)
        let track = #"{"data":{"id":"t1","projectId":"p","filename":"t1.wav","originalName":"musik.wav","url":"/uploads/audio/t1.wav","duration":0.5,"waveform":[],"startTime":0,"endTime":0.5,"timelineOffset":0,"volume":1,"clipRelativeOffset":0,"fadeIn":0,"fadeOut":0,"createdAt":"2026-11-15T10:00:00.000Z"}}"#
        @Sendable func status(ffmpeg: Bool) -> String {
            #"{"mode":"local","dataDir":"/c/Local","backupDir":"/c/Backups","lastBackupAt":null,"backupError":null,"unsavedChanges":false,"backups":[],"ffmpeg":{"available":\#(ffmpeg)}}"#
        }

        // (local helper, the helper has ffmpeg) → the file that is uploaded.
        for (local, ffmpeg, expected) in [(true, false, #"filename="musik.wav""#), (true, true, #"filename="musik.aiff""#), (false, false, #"filename="musik.aiff""#)] {
            let host = "local-audio-\(local)-\(ffmpeg)-\(UUID().uuidString.prefix(6)).test"
            let bodies = LocalAPIClientTests.Recorder()
            let asked = LocalAPIClientTests.Recorder()
            AudioStubProtocol.setHandler({ request in
                if request.url?.path == "/local/status" { asked.add("status"); return .json(200, status(ffmpeg: ffmpeg)) }
                let data = FakeShotServer.bodyData(request) ?? Data()
                bodies.add(String(decoding: data.prefix(600), as: UTF8.self))
                return .json(200, track)
            }, host: host)
            let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: AudioStubProtocol.session,
                                extraHeaders: local ? ["X-Flimmer-Secret": "s"] : [:])
            await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))
            _ = try await api.uploadAudio(source, projectId: "p", sceneId: nil)
            let body = try #require(bodies.all.first)
            let converted = local && !ffmpeg
            #expect(body.contains(expected), "local=\(local) ffmpeg=\(ffmpeg)")
            #expect(body.contains(converted ? "Content-Type: audio/wav" : "Content-Type: audio/aiff"))
            #expect(body.contains("RIFF") == converted)
            #expect(asked.all.count == (local ? 1 : 0), "only a local helper is asked whether it has ffmpeg")
        }
    }

    @Test func oggIsUploadedAsItIsWhenTheHelperHasFfmpegAndRefusedByNameWhenItHasNot() async throws {
        let folder = temporaryRoot()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Not real Ogg: AVFoundation cannot read Ogg at all, which is the point.
        let source = folder.appendingPathComponent("atmosfär.ogg")
        try Data("OggS-not-readable-by-AVFoundation".utf8).write(to: source)
        let track = #"{"data":{"id":"t1","projectId":"p","filename":"t1.wav","originalName":"atmosfär.ogg","url":"/uploads/audio/t1.wav","duration":0.5,"waveform":[],"startTime":0,"endTime":0.5,"timelineOffset":0,"volume":1,"clipRelativeOffset":0,"fadeIn":0,"fadeOut":0,"createdAt":"2026-11-15T10:00:00.000Z"}}"#
        for ffmpeg in [true, false] {
            let host = "local-ogg-\(ffmpeg)-\(UUID().uuidString.prefix(6)).test"
            let bodies = LocalAPIClientTests.Recorder()
            AudioStubProtocol.setHandler({ request in
                if request.url?.path == "/local/status" {
                    return .json(200, #"{"mode":"local","dataDir":"/c","backupDir":"/b","lastBackupAt":null,"backupError":null,"unsavedChanges":false,"backups":[],"ffmpeg":{"available":\#(ffmpeg)}}"#)
                }
                bodies.add(String(decoding: (FakeShotServer.bodyData(request) ?? Data()).prefix(600), as: UTF8.self))
                return .json(200, track)
            }, host: host)
            let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: InMemoryTokenStore(), session: AudioStubProtocol.session,
                                extraHeaders: ["X-Flimmer-Secret": "s"])
            await api.adopt(AuthTokens(accessToken: "a", refreshToken: "r"))
            if ffmpeg {
                _ = try await api.uploadAudio(source, projectId: "p", sceneId: nil)
                let body = try #require(bodies.all.first)
                #expect(body.contains("Content-Type: audio/ogg") && body.contains("OggS"))
            } else {
                await #expect(throws: LocalAudioConversion.Failure.unreadable("atmosfär.ogg")) { _ = try await api.uploadAudio(source, projectId: "p", sceneId: nil) }
                #expect(bodies.all.isEmpty, "nothing is uploaded")
            }
        }
    }
}
