import Foundation
import Testing
@testable import SparkKit

/// A sibling that took the connection and did not answer in time is asked once more, with 3 s,
/// before Flimmer says "Jämmer kör inte" (2026-11-26: a Jämmer that builds or transcribes can
/// answer its status later than the first port's 1 s). A refused connection, and a port that
/// answered as another app or another build, are not asked again.
///
/// The directories here state the app's own limits (1 s for the first port, 300 ms for the
/// range): what is tested is what the app does. The margins are ones no load can close where it
/// matters: a fake's answer cannot come before its own delay has passed.
@Suite struct SiblingSecondTryTests {
    static func app() -> SiblingDirectory { SiblingDirectory(firstPortTimeout: 1, probeTimeout: 0.3) }

    static func jammer(on port: Int) -> Sibling {
        Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [port])
    }

    /// The status comes after 1.5 s: the first try (1 s) times out, the second (3 s) gets it.
    @Test func aSlowStatusIsFoundOnTheSecondTry() async throws {
        #expect(SiblingDirectory.secondTryTimeout == 3)
        let slow = try await FakeSibling.start(appName: "Jammer", delay: .milliseconds(1500))
        defer { slow.stop() }
        let sibling = Self.jammer(on: slow.port)

        let directory = Self.app()
        let client = try await directory.client(for: sibling)
        #expect(client.port == slow.port)
        #expect(await directory.probed == [slow.port, slow.port], "the first try timed out, the second found it")
        #expect(await slow.log.requests.filter { $0.path == "/api/v1/status" }.count == 2)

        // The status board's short check does the same.
        let checking = Self.app()
        #expect(await checking.quickCheck(sibling, timeout: 0.5) == slow.port)
        #expect(await checking.probed == [slow.port, slow.port])
        #expect(await checking.cachedPort(of: sibling) == slow.port)
    }

    /// Nobody listens: "Jämmer kör inte" at once, after one try. "At once" is measured against
    /// time limits of 20 s, so that a loaded Mac (the full suite took 0.7–1.0 s for it,
    /// 2026-11-26) cannot pass for waiting out the limit, nor the other way round.
    @Test(.swedish) func aPortNobodyListensOnIsNotRunningAtOnce() async throws {
        let closed = try await closedPort()
        let sibling = Self.jammer(on: closed)
        let directory = SiblingDirectory(firstPortTimeout: 20, probeTimeout: 20)
        // The old limit stays until there is an event to measure from: nothing of the test's
        // own happens before the call, and a longer limit is never the fix.
        let start = ContinuousClock.now
        await #expect(throws: SiblingError.notRunning(sibling)) { try await directory.client(for: sibling) }
        #expect(ContinuousClock.now - start < .seconds(5), "took \(ContinuousClock.now - start)")
        #expect(await directory.probed == [closed], "a single try")
        #expect(SiblingError.notRunning(sibling).errorDescription == "Jämmer kör inte.")

        let started = ContinuousClock.now
        #expect(await directory.quickCheck(sibling, timeout: 20) == nil)
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(await directory.probed == [closed, closed], "one more try only, for the check")
    }

    /// The right app of another build, and another app, answered: neither is asked again.
    @Test func aPortThatAnsweredAsAnotherBuildOrAppIsNotAskedAgain() async throws {
        let release = try await FakeSibling.start(appName: "Jammer", bundleID: "com.brattoo.jammer")
        let glimmer = try await FakeSibling.start(appName: "Glimmer", bundleID: "com.brattoo.glimmer.debug")
        defer { release.stop(); glimmer.stop() }

        let debug = SiblingDirectory(firstPortTimeout: 1, probeTimeout: 0.3, kind: .debug)
        let both = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer",
                           ports: [release.port, glimmer.port])
        #expect(await debug.discover(both) == nil)
        #expect(await debug.probed == [release.port, glimmer.port], "each asked once")
        #expect(await debug.quickCheck(Self.jammer(on: release.port), timeout: 0.5) == nil)
        #expect(await debug.probed == [release.port, glimmer.port, release.port])
        let releaseAsked = await release.log.requests.count, glimmerAsked = await glimmer.log.requests.count
        #expect(releaseAsked == 2 && glimmerAsked == 1)
    }
}

/// Why `SiblingDirectory.forTests()` exists (SiblingTurnRejectionTests failed once with
/// `.notRunning(Jämmer)` after 2.04 s, 2026-11-26): a fake sibling held up past the app's limits
/// is "not running" to a directory with them, and found by one with the tests' 20 s. Here it is
/// held 4.5 s, past both of the app's tries (1 s, then 3 s), so the outcome does not depend on
/// load. The test fails if `forTests()` goes back to the app's limits.
@Suite struct SiblingProbeTimeoutTests {
    @Test func aFakeHeldPastTheAppsLimitsIsFoundOnlyWithTheTestsLimits() async throws {
        #expect(SiblingDirectory.forTests().firstPortTimeout == 20 && SiblingDirectory.forTests().probeTimeout == 20)
        let held = try await FakeSibling.start(appName: "Jammer", delay: .milliseconds(4500))
        defer { held.stop() }
        let closed = try await closedPort()
        let first = SiblingSecondTryTests.jammer(on: held.port)
        let inRange = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer",
                              ports: [closed, held.port])

        let app = SiblingSecondTryTests.app()
        let tests = SiblingDirectory.forTests(), testsRange = SiblingDirectory.forTests()
        async let appFound = app.port(of: first)
        async let testsFound = tests.port(of: first)
        async let testsRangeFound = testsRange.port(of: inRange)

        #expect(await appFound == nil, "held past 1 s and the second try's 3 s: not running")
        #expect(await app.probed == [held.port, held.port])
        #expect(await testsFound == held.port, "the first port's limit in forTests()")
        #expect(await testsRangeFound == held.port, "a range port's limit in forTests()")
    }
}
