import Foundation
import Testing
@testable import SparkKit

/// The AI writer's Avbryt. The model moved from the app to
/// SparkKit (`ScriptChatModel`, as CopilotModel now) so that this can be shown: Avbryt in the
/// middle of a stream stops its request (the server then stops the model and keeps the turn as
/// interrupted: videoproducer test/script-chat-db.test.ts), and the history is read again
/// afterwards, from a task that is not cancelled, so the bubble shows what the server kept.
///
/// Against main the test did not compile: `ScriptChatModel` was the app's.
@MainActor
@Suite(.swedish) struct ScriptChatCancelTests {
    static let stream = "POST /api/projects/p1/script-chat/message/stream"
    static let history = "GET /api/projects/p1/script-chat/history"

    /// Waits for `what`, at most 10 s, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    func until(_ what: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while !what(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        if !what() { Issue.record("until: the condition did not hold within 10 s", sourceLocation: sourceLocation) }
    }

    @Test func avbrytStopsTheStreamAndTheHistoryIsReadAfterwards() async throws {
        let server = HeldStubProtocol.serve("fix2-writer-cancel") { request, _ in
            switch (request.httpMethod, request.url?.path() ?? "") {
            case ("POST", "/api/projects/p1/script-chat/message/stream"):
                // The first token at once; the rest of the answer only if the test lets it go (it never does).
                .init(200, "event: done\ndata: {\"toolCallCount\":0}\n\n", hold: "rest",
                      prefix: "event: token\ndata: {\"content\":\"Jag \"}\n\n", contentType: "text/event-stream")
            case ("GET", "/api/projects/p1/script-chat/history"):
                .init(200, #"{"data":[{"id":"m1","role":"user","content":"Skriv en öppningsscen","timestamp":"2026-11-26T10:00:00.000Z"},{"id":"m2","role":"assistant","content":"","interrupted":true,"timestamp":"2026-11-26T10:00:01.000Z"}]}"#)
            case ("GET", "/api/projects/p1/script-chat/structure"):
                .init(200, #"{"data":[]}"#)
            default:
                .init(404, #"{"error":"nope","code":"not_found"}"#)
            }
        }
        let model = ScriptChatModel(api: server.api, projectId: "p1")
        model.streamSession = HeldStubProtocol.session
        model.draft = "Skriv en öppningsscen"
        model.send()
        await until { model.streamingText == "Jag " }
        #expect(model.isStreaming && model.streamingText == "Jag ")
        #expect(model.draft.isEmpty, "the server has the message: the field is empty")

        model.cancel()
        await until { !model.isStreaming }
        #expect(!model.isStreaming)
        // The stream's request was stopped, not answered.
        await until { server.stopped.contains(Self.stream) }
        #expect(server.stopped.contains(Self.stream), "Avbryt stops the request: \(server.stopped)")
        // The history was read AFTER the cancel, from a task that is not cancelled.
        let calls = server.calls
        let sent = try #require(calls.firstIndex(of: Self.stream))
        #expect(calls[(sent + 1)...].contains(Self.history), "the history is read after Avbryt: \(calls)")
        #expect(model.messages.map(\.id) == ["m1", "m2"], "the bubbles are what the server kept")
        #expect(model.notice == L("scriptChat.canceled"))
        #expect(model.pendingUserText == nil && model.streamingText.isEmpty)
    }
}
