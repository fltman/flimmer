import Foundation
import Testing
@testable import SparkKit

/// The last edits of a script reach the server when the Manus
/// view goes away. The view's `.task` is cancelled then; `ScreenplaySession.runUntilCancelled`
/// (the view's real order, moved to SparkKit so that this runs it) sends the last edits and
/// closes the connection from a task of its own.
///
/// The transport here sends as the real WebSocket does: a send from a cancelled task never leaves
/// (URLSessionWebSocketTask's `send` ends with the task that asked), and it notes the order of
/// what it was asked to do, so the edits must come BEFORE the connection is closed.
@MainActor
@Suite struct ScreenplayLastFlushTests {
    /// FakeScreenplayServer behind a transport that behaves like the WebSocket.
    final class LikeTheWebSocket: ScreenplayTransport, @unchecked Sendable {
        let server: FakeScreenplayServer
        private let lock = NSLock()
        private var steps: [String] = []
        init(_ server: FakeScreenplayServer) { self.server = server }

        var incoming: AsyncStream<Data?> { server.incoming }
        var log: [String] { lock.withLock { steps } }
        func start() async { await server.start() }
        func stop() async {
            lock.withLock { steps.append("close") }
            await server.stop()
        }
        func send(_ data: Data) async {
            let kind = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["type"] as? String ?? "?"
            guard !Task.isCancelled else {
                lock.withLock { steps.append("\(kind) dropped: sent from a cancelled task") }
                return
            }
            lock.withLock { steps.append(kind) }
            await server.send(data)
        }
    }

    @MainActor final class Order { var viewStepsBeforeClose = false }

    /// Waits for `condition`, at most 10 s, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    func settle(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if condition() { return }
        Issue.record("settle: the condition did not hold within 10 s", sourceLocation: sourceLocation)
    }

    @Test func theLastEditsReachTheServerBeforeTheConnectionCloses() async throws {
        let server = FakeScreenplayServer([ScreenplayBlock(type: .action, text: "Anna")])
        let transport = LikeTheWebSocket(server)
        let session = ScreenplaySession(transport: transport)
        // Typing waits a minute before it is sent: only the last flush can send it.
        session.flushDelay = .seconds(60)
        let order = Order()
        let view = Task { await session.runUntilCancelled { order.viewStepsBeforeClose = !transport.log.contains("close") } }
        await settle { session.hasLoaded }
        #expect(session.hasLoaded)

        session.edit([ScreenplayBlock(type: .action, text: "Anna går ut"), ScreenplayBlock(type: .character, text: "BO")])
        #expect(server.doc.count == 1, "nothing sent yet")

        // The view goes away: its task is cancelled.
        view.cancel()
        await view.value
        await settle { server.doc.count == 2 }
        #expect(server.doc == [ScreenplayBlock(type: .action, text: "Anna går ut"), ScreenplayBlock(type: .character, text: "BO")],
                "the last edits reached the server: \(transport.log)")
        let log = transport.log
        let opsAt = try #require(log.firstIndex(of: "ops"), "the edits before the close: \(log)")
        let closeAt = try #require(log.firstIndex(of: "close"), "the edits before the close: \(log)")
        #expect(log.contains("ops") && opsAt < closeAt, "the edits before the close: \(log)")
        #expect(!log.contains { $0.contains("dropped") }, "nothing was sent from the cancelled task: \(log)")
        #expect(order.viewStepsBeforeClose, "the view's own last steps (the Edit menu) run before the close")
    }
}
