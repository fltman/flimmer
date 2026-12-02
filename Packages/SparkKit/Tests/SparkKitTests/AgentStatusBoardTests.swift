import Foundation
import Network
import Testing
@testable import SparkKit

/// `GET /api/v1/status` never waits for a sibling, the link journal's files or the main thread
/// (point 3; `AgentStatusBoard`). Test round D measured 5–18 s for it in a guest with
/// a link to Jämmer while the Mac was loaded.
@Suite(.serialized) struct AgentStatusBoardTests {
    /// A sibling on this Mac that accepts the connection and never answers (a hung app).
    final class SilentSibling: @unchecked Sendable {
        let listener: NWListener
        let port: UInt16

        init() async throws {
            let taken = Taken()
            (listener, port) = try await TestPorts.listener { listener in
                listener.newConnectionHandler = { connection in
                    connection.start(queue: .global())
                    // Read the request and keep the connection open without a word.
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in }
                    taken.add(connection)
                }
            }
            self.taken = taken
        }

        /// The connections it took (kept open, cancelled by stop).
        final class Taken: @unchecked Sendable {
            private let lock = NSLock()
            private var connections: [NWConnection] = []
            func add(_ connection: NWConnection) { lock.withLock { connections.append(connection) } }
            func cancelAll() { lock.withLock { connections.forEach { $0.cancel() } } }
        }
        private let taken: Taken

        func stop() {
            listener.cancel()
            taken.cancelAll()
        }

        /// Jämmer as found on this listener only.
        var sibling: Sibling {
            Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [Int(port)])
        }
    }

    static func board(_ silent: SilentSibling, links: @escaping @Sendable () -> (entries: Int, broken: Int, live: Int) = { (2, 1, 0) }) -> AgentStatusBoard {
        let directory = SiblingDirectory(firstPortTimeout: 0.4, probeTimeout: 0.4, kind: .debug)
        let sibling = silent.sibling
        return AgentStatusBoard(siblings: [sibling], freshWait: .milliseconds(150), checkInterval: 60, checkTimeout: 0.4,
                                check: { s, timeout in await directory.quickCheck(s, timeout: timeout) }, readLinks: links)
    }

    /// Asks until the main actor's fresh status has come once (other suites may keep the main
    /// actor busy for a moment while the whole run goes on), so the board has a last status.
    /// Asks until the board has a fresh status, at most 10 s, and FAILS the test at the caller's
    /// line when it has none by then (a caller that ignores the answer is not left with a stale one).
    static func seed(_ board: AgentStatusBoard, _ value: [String: JSONValue], sourceLocation: SourceLocation = #_sourceLocation) async -> JSONValue {
        var answer: JSONValue = .null
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            answer = await board.answer { value }
            if answer["fresh"] == .bool(true) { return answer }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("seed: no fresh status within 10 s", sourceLocation: sourceLocation)
        return answer
    }

    /// Keeps the main thread busy (synchronously, as a blocked main thread is).
    @MainActor static func hold(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        func raise() { lock.withLock { raised = true } }
        var isRaised: Bool { lock.withLock { raised } }
    }

    /// Holds the main thread for `seconds` and returns once the hold has begun, waiting for it
    /// off the main actor (at most 10 s, then the test fails here). A fixed sleep before the
    /// measurement could measure before the hold had begun on a loaded Mac. 0.6 s is three times
    /// the 200 ms the status may take; a longer hold (the loaded guest's was 1.5 s) proves no more
    /// and holds every other @MainActor test of the suite as long (the main watchdog, 2026-11-26).
    static func holdMain(_ seconds: Double, sourceLocation: SourceLocation = #_sourceLocation) async -> Task<Void, Never> {
        let begun = Flag()
        let busy = Task { @MainActor in begun.raise(); Self.hold(seconds) }
        let deadline = ContinuousClock.now + .seconds(10)
        while !begun.isRaised, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        if !begun.isRaised { Issue.record("the main thread's hold did not begin within 10 s", sourceLocation: sourceLocation) }
        try? await Task.sleep(for: .milliseconds(20))
        return busy
    }

    static func ms(_ start: ContinuousClock.Instant) -> Double {
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test func aSiblingThatDoesNotAnswerNeverHoldsUpTheStatus() async throws {
        let silent = try await SilentSibling()
        defer { silent.stop() }
        let board = Self.board(silent)
        let start = ContinuousClock.now
        let first = await board.answer { ["app": .object(["name": "Flimmer"])] }
        #expect(Self.ms(start) < 200, "status took \(Self.ms(start)) ms")
        #expect(first["statusAt"]?.stringValue != nil)
        let answer = await Self.seed(board, ["app": .object(["name": "Flimmer"])])
        #expect(answer["fresh"] == .bool(true))
        #expect(answer["app"]?["name"]?.stringValue == "Flimmer")
        // Before the first check has ended (the first answer): not known, never a guess.
        #expect(first["siblings"]?["jammer"]?["reachable"] == .null)
        #expect(first["siblings"]?["jammer"]?["checkedAt"] == .null)

        // The check runs in the background with its short timeout, and once more with
        // SiblingDirectory.secondTryTimeout (the silent sibling took the connection), and is then
        // the last known value.
        for _ in 0..<300 where board.seen(silent.sibling) == nil { try await Task.sleep(for: .milliseconds(50)) }
        let seen = try #require(board.seen(silent.sibling))
        #expect(seen.reachable == false && seen.port == nil)
        let start2 = ContinuousClock.now
        let later = await board.answer { [:] }
        #expect(Self.ms(start2) < 200)
        #expect(later["siblings"]?["jammer"]?["reachable"] == .bool(false))
        #expect(later["siblings"]?["jammer"]?["checkedAt"]?.stringValue != nil)
        #expect(later["links"]?["entries"] == .number(2) && later["links"]?["broken"] == .number(1))
        #expect(later["links"]?["readAt"]?.stringValue != nil)
    }

    @Test func aBusyMainThreadGivesTheLastStatusAtOnce() async throws {
        let silent = try await SilentSibling()
        defer { silent.stop() }
        let board = Self.board(silent)
        #expect(await Self.seed(board, ["project": .object(["name": "Jämmer-prov"])])["fresh"] == .bool(true))
        // The main thread is busy (Self.holdMain).
        let busy = await Self.holdMain(0.6)
        let start = ContinuousClock.now
        let answer = await board.answer { ["project": .object(["name": "changed"])] }
        #expect(Self.ms(start) < 200, "status took \(Self.ms(start)) ms with the main thread busy")
        #expect(answer["fresh"] == .bool(false))
        #expect(answer["project"]?["name"]?.stringValue == "Jämmer-prov", "the last status, not an error")
        #expect(answer["statusAt"]?.stringValue != nil)
        await busy.value
        // The late fresh status is kept for the next request (the main actor ran the asked one
        // after the busy spell), even when this request's own fresh answer is late again.
        try await Task.sleep(for: .milliseconds(50))
        let next = await board.answer { ["project": .object(["name": "changed"])] }
        #expect(next["project"]?["name"]?.stringValue == "changed")
    }

    @Test func throughTheAgentAPIStatusAnswersUnder200MsWithTheSiblingSilentAndTheMainThreadBusy() async throws {
        let silent = try await SilentSibling()
        defer { silent.stop() }
        let board = Self.board(silent, links: {
            Thread.sleep(forTimeInterval: 1)   // a slow disk: the journal is read in the background only
            return (1, 0, 1)
        })
        let api = AgentAPI(port: 9002, perform: { _, _ in
            Issue.record("status.get must not go through perform (the main actor)")
            return .object([:])
        }, status: { await board.answer { ["app": .object(["name": "Flimmer"])] } })
        let request = AgentHTTPRequest(method: "GET", target: "/api/v1/status", path: "/api/v1/status", query: [:],
                                       headers: ["Host": "127.0.0.1:9002"], body: Data())
        _ = await Self.seed(board, ["app": .object(["name": "Flimmer"])])   // a first, fresh status
        let busy = await Self.holdMain(0.6)
        let start = ContinuousClock.now
        let response = await api.handle(request)
        #expect(Self.ms(start) < 200, "GET /api/v1/status took \(Self.ms(start)) ms")
        #expect(response.status == 200)
        let body = try JSONDecoder().decode(JSONValue.self, from: response.body)
        #expect(body["fresh"] == .bool(false) && body["app"]?["name"]?.stringValue == "Flimmer")
        #expect(body["jobs"] == .array([]) || body["jobs"] == nil)
        #expect(body["siblings"]?["jammer"] != nil && body["links"] != nil)
        await busy.value
    }

    @Test func checksAreNotRepeatedWithinTheInterval() async throws {
        let counter = Counter()
        let board = AgentStatusBoard(siblings: [.jammer], checkInterval: 60, check: { _, _ in counter.add(); return 9003 }, readLinks: { (0, 0, 0) })
        for _ in 0..<5 { _ = await board.answer { [:] } }
        try await Task.sleep(for: .milliseconds(100))
        #expect(counter.value == 1)
        let seen = try #require(board.seen(.jammer))
        #expect(seen == AgentStatusBoard.SiblingSeen(reachable: true, port: 9003, checkedAt: seen.checkedAt))
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }
}
