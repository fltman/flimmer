import Foundation
import MainWatchdog
import Testing

/// The tests' main watchdog (Tests/MainWatchdog/MainWatchdog.c), which is off unless
/// FLIMMER_MAIN_WATCHDOG=1. These check that it is off by default and, when it is on, that it
/// notices a main thread that does not answer for 400 ms.
@Suite struct MainWatchdogTests {
    static var on: Bool { ProcessInfo.processInfo.environment["FLIMMER_MAIN_WATCHDOG"] == "1" }

    @Test func itRunsOnlyWhenSwitchedOn() {
        #expect((flimmer_main_watchdog_enabled() == 1) == Self.on)
    }

    /// Holds the main thread for 400 ms (a synchronous function, as Thread.sleep may not be
    /// called from an async context) and waits, off the main actor, for the block to be logged.
    @Test(.enabled(if: Self.on)) func aMainThreadHeldFor400MsIsLoggedAsABlock() async {
        let before = flimmer_main_watchdog_blocks()
        await Self.holdMain(0.4)
        let deadline = ContinuousClock.now + .seconds(10)
        while flimmer_main_watchdog_blocks() == before, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(flimmer_main_watchdog_blocks() > before, "the watchdog did not log the 400 ms block within 10 s")
    }

    /// The watchdog's `sample` gets none of the tests' descriptors: a log locked
    /// as ScriptJournal locks it, and closed as a process that ends closes it (ScriptJournal's
    /// `die`: the descriptor, no LOCK_UN), can be locked from a separate open while a child
    /// started the watchdog's way still runs. A child that inherited the descriptor would hold
    /// the lock until it ended, as the four `sample`s of the after-measurement did.
    @Test(.temporaryFolders) func aChildStartedTheWatchdogsWayHoldsNoneOfTheTestsDescriptors() throws {
        let folder = TestTemp.folder("watchdog-spawn")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appendingPathComponent("journal.log").path
        let held = open(log, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        try #require(held >= 0)
        guard flock(held, LOCK_EX | LOCK_NB) == 0 else { close(held); Issue.record("the log's lock could not be taken"); return }
        let child = flimmer_main_watchdog_spawn_for_test("/bin/sleep", "600")
        close(held)
        try #require(child > 0, "the child was not started")
        defer {
            kill(child, SIGKILL)   // this test's own child, by its pid
            var status: Int32 = 0
            waitpid(child, &status, 0)
        }
        let again = open(log, O_RDONLY)
        try #require(again >= 0)
        defer { close(again) }
        #expect(flock(again, LOCK_EX | LOCK_NB) == 0, "the child holds the log's lock: it inherited the test's descriptor")
        #expect(kill(child, 0) == 0, "the child still runs while the lock is taken")
    }

    @MainActor static func holdMain(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
}
