import Foundation
import Testing
@testable import SparkKit

/// Two clients on one script against a real server (free: no AI calls). Needs
/// SPARK_LIVE_COLLAB_URL, SPARK_LIVE_COLLAB_SCRIPT, and two members of that script's project:
/// SPARK_LIVE_COLLAB_EMAIL_A / _B with SPARK_LIVE_COLLAB_PASSWORD.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_COLLAB_URL"] != nil))
struct LiveScreenplayCollaborationTests {
    private func session(_ email: String) async throws -> ScreenplaySession {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_COLLAB_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: email, password: env["SPARK_LIVE_COLLAB_PASSWORD"]!)
        let s = ScreenplaySession(transport: WebSocketScreenplayTransport(api: api, scriptId: env["SPARK_LIVE_COLLAB_SCRIPT"]!))
        s.flushDelay = .milliseconds(10)
        await s.start()
        return s
    }

    /// Waits for `condition`, at most `seconds`, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    private func settle(_ condition: () -> Bool, seconds: Double = 10, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        if !condition() { Issue.record("settle: the condition did not hold within \(seconds) s", sourceLocation: sourceLocation) }
    }

    @Test func formattingAndCaretsReachTheOtherWriter() async throws {
        let env = ProcessInfo.processInfo.environment
        let a = try await session(env["SPARK_LIVE_COLLAB_EMAIL_A"]!)
        let b = try await session(env["SPARK_LIVE_COLLAB_EMAIL_B"]!)
        await settle { a.hasLoaded && b.hasLoaded }
        #expect(a.hasLoaded && b.hasLoaded)

        let line = "Live \(UUID().uuidString.prefix(6)) springer ut."
        let marked = ScreenplayBlock(type: .action, text: line, marks: [ScreenplayMark(.bold, from: 0, to: 4), ScreenplayMark(.underline, from: 5, to: 11)])
        a.edit(a.blocks + [marked])
        await settle { b.blocks.contains { $0.text == line } }
        #expect(b.blocks.first { $0.text == line }?.marks == marked.marks)

        // B makes it italic instead; A sees exactly that.
        var edited = b.blocks
        let i = try #require(edited.firstIndex { $0.text == line })
        edited[i].marks = [ScreenplayMark(.italic, from: 12, to: 20)]
        b.edit(edited)
        await settle { a.blocks.first { $0.text == line }?.marks == [ScreenplayMark(.italic, from: 12, to: 20)] }
        #expect(a.blocks.first { $0.text == line }?.marks == [ScreenplayMark(.italic, from: 12, to: 20)])

        // Presence: B sees A's selection on that line, and it follows a block inserted above.
        await settle { !b.collaborators.isEmpty && !a.collaborators.isEmpty }
        let ia = try #require(a.blocks.firstIndex { $0.text == line })
        a.updateSelection(ScreenplayPeerSelection(anchor: .init(block: ia, offset: 0), head: .init(block: ia, offset: 4)))
        await settle { b.collaborators.first?.selection?.head == .init(block: ia, offset: 4) }
        #expect(b.collaborators.first?.selection == ScreenplayPeerSelection(anchor: .init(block: ia, offset: 0), head: .init(block: ia, offset: 4)))
        b.edit([ScreenplayBlock(type: .action, text: "Ovanför.")] + b.blocks)
        await settle { b.collaborators.first?.selection?.head.block == ia + 1 }
        #expect(b.collaborators.first?.selection?.head == .init(block: ia + 1, offset: 4))

        await a.stop()
        await settle { b.collaborators.isEmpty }
        #expect(b.collaborators.isEmpty)
        await b.stop()
    }
}
