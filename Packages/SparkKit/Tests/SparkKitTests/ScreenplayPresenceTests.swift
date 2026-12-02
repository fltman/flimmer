import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite struct ScreenplayPresenceTests {
    func make() async -> (ScreenplaySession, FakeScreenplayServer) {
        let server = FakeScreenplayServer([ScreenplayBlock(type: .action, text: "Hon springer ut.")])
        let session = ScreenplaySession(transport: server)
        session.flushDelay = .milliseconds(1)
        session.presenceInterval = .milliseconds(20)
        await session.start()
        await settle { session.hasLoaded }
        return (session, server)
    }

    /// Waits for `condition`, at most `ms`, and FAILS the test (at the caller's line) when it does
    /// not hold by then: a wait never returns quietly, so a real fault can never look like a pass.
    /// The limit is 10 s: it returns as soon as the condition holds, so it costs nothing when all
    /// is well, and under the full suite the main actor that every @MainActor suite shares can be
    /// busy for longer than 400 ms (a reconnect's resent caret came after that and failed the
    /// test, fix3's check run 2 and the container rule's run 2 on 2026-11-26).
    func settle(_ condition: () -> Bool, ms: Int = 10_000, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .milliseconds(ms)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if condition() { return }
        Issue.record("settle: the condition did not hold within \(ms) ms", sourceLocation: sourceLocation)
    }

    /// A deliberate short wait, for a check that nothing more comes.
    func pause(ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    /// Keeps the calling thread busy, here the main actor's (a synchronous function, as
    /// Thread.sleep may not be called from an async context).
    static func busy(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func presenceFrames(_ server: FakeScreenplayServer) -> [[String: Any]] {
        server.received.filter { $0["type"] as? String == "presence" }
    }

    private func caret(_ block: Int, _ offset: Int) -> ScreenplayPeerSelection {
        let p = ScreenplayTextPosition(block: block, offset: offset)
        return ScreenplayPeerSelection(anchor: p, head: p)
    }

    @Test func caretMovesAreThrottledAndTheLastOneIsSent() async {
        let (session, server) = await make()
        for offset in 0..<10 { session.updateSelection(caret(0, offset)) }
        await settle { (self.presenceFrames(server).last?["selection"] as? [String: Any]).flatMap { $0["head"] as? [String: Int] }?["offset"] == 9 }
        let frames = presenceFrames(server)
        #expect(frames.count <= 3, "throttled, not one frame per move")
        #expect(((frames.last?["selection"] as? [String: Any])?["head"] as? [String: Int]) == ["block": 0, "offset": 9])
        // The same caret again sends nothing; leaving the text sends null.
        let count = frames.count
        session.updateSelection(caret(0, 9))
        await pause(ms: 60)
        #expect(presenceFrames(server).count == count)
        session.updateSelection(nil)
        await settle { self.presenceFrames(server).count == count + 1 }
        #expect(presenceFrames(server).last?["selection"] is NSNull)
    }

    @Test func collaboratorsComeFromTheBridgeAndGoOnDisconnect() async {
        let (session, server) = await make()
        server.push(#"{"type":"presence","users":[{"id":"c1","userId":"u2","name":"Bo Ek","avatarUrl":null,"role":"editor","selection":{"anchor":{"block":0,"offset":4},"head":{"block":0,"offset":12}}},{"id":"c2","userId":"u2","name":"Bo Ek","avatarUrl":null,"role":"editor","selection":null}]}"#)
        await settle { session.collaborators.count == 2 }
        #expect(session.collaborators.first?.selection == ScreenplayPeerSelection(anchor: .init(block: 0, offset: 4), head: .init(block: 0, offset: 12)))
        #expect(ScreenplayCollaborator.people(session.collaborators).count == 1)
        #expect(session.collaborators.first?.initials == "BE")
        server.dropConnection()
        await settle { session.collaborators.isEmpty }
        #expect(session.collaborators.isEmpty)
    }

    @Test func caretIsSentAgainAfterAReconnect() async {
        let (session, server) = await make()
        session.updateSelection(caret(0, 3))
        await settle { self.presenceFrames(server).count == 1 }
        server.dropConnection()
        await settle { self.presenceFrames(server).count == 2 }
        #expect(presenceFrames(server).count == 2)
    }

    /// The mechanism behind the flake, made certain: the main actor is busy for 600 ms right when
    /// the connection drops (as under the full suite), and the caret sent again after the
    /// reconnect still counts. With the old 400 ms wait it was missed.
    @Test func theCaretIsSentAgainAfterAReconnectEvenWhenTheMainActorIsBusy() async {
        let (session, server) = await make()
        session.updateSelection(caret(0, 3))
        await settle { self.presenceFrames(server).count == 1 }
        Task { @MainActor in Self.busy(0.6) }
        server.dropConnection()
        await settle { self.presenceFrames(server).count == 2 }
        #expect(presenceFrames(server).count == 2)
    }

    @Test func colourIsStablePerUser() {
        let a = ScreenplayCollaborator(id: "1", userId: "6b2c7dae-6c1f-4af7-bbde-e007d0ed2680", name: "A")
        let b = ScreenplayCollaborator(id: "2", userId: "6b2c7dae-6c1f-4af7-bbde-e007d0ed2680", name: "A")
        #expect(a.colorIndex(count: 8) == b.colorIndex(count: 8))
        #expect((0..<8).contains(a.colorIndex(count: 8)))
        #expect(ScreenplayCollaborator(id: "x", userId: "u", name: "anna@spark.test").initials == "AS")
    }
}
