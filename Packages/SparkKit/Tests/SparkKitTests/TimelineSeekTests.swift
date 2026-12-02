import Foundation
import Testing
@testable import SparkKit

/// `timeline.seek`, the playhead in the session, and AXPress on the timeline's blocks.
@MainActor
@Suite(.swedish) struct TimelineSeekTests {
    // 16
    @Test func seekIsAnOrdinaryOperation() async throws {
        let op = try #require(AgentOperations.all.first { $0.name == "timeline.seek" }, "not a Debug route")
        #expect(op.method == .POST && op.path == "/api/v1/timeline/seek" && op.requires == .openProject)
        #expect(!op.paid && !op.undoable && op.batchable)
        #expect(Set(op.params.map(\.name)) == ["seconds", "timecode", "frame", "reveal"])
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.components(separatedBy: "### Changes").last?.contains("timeline.seek") == true, "a line in Changes")
        // The timeline's own moves are reached through it.
        for id: CommandID in [.timelineToStart, .timelineToEnd, .timelinePreviousEdit, .timelineNextEdit] {
            #expect(CommandRegistry.spec(id).agent == .operation("timeline.seek"), "\(id)")
        }
        // The app answers it, and status.get says where the playhead is.
        let agent = try await AppSource.load("App/Sources/Agent/AgentController.swift")
        #expect(agent.contains("case \"timeline.seek\": return try await seekTimeline(params)"))
        #expect(agent.contains("\"timeline\": signedIn ? project?.session.map { .object($0.timeline.agentFields) }"))
        let seek = try #require(AppSource.body(of: "private func seekTimeline", in: agent))
        #expect(seek.contains("by: .agent") && !seek.contains("by: .user"), "an agent's seek is the agent's")
        #expect(!seek.contains("togglePlay") && !seek.contains("startPlayback"), "it never starts playback")
    }

    // 17
    @Test func theTransportClampsSnapsToAFrameAndNeverStartsPlaying() {
        let t = TimelineTransport(rate: .fps24)
        t.duration = 10
        #expect(t.seek(to: 12.34, by: .agent) == .moved(10))
        #expect(t.seek(to: -1, by: .agent) == .moved(0))
        #expect(t.seek(to: 1.02, by: .agent) == .moved(1.0), "the nearest whole frame at 24 fps")
        #expect(!t.isPlaying)
        #expect(t.seek(frame: 36, by: .agent) == .moved(1.5))
        #expect(t.seek(timecode: "00:00:02:12", by: .agent) == .moved(2.5))
        #expect(t.seek(timecode: "0:02:12", by: .agent) == .moved(2.5), "the window's M:SS:FF")
        #expect(t.seek(timecode: "00:00:02:24", by: .agent) == nil, "24 is not a frame at 24 fps")
        #expect(t.seek(timecode: "twelve", by: .agent) == nil)
        #expect(t.agentFields["timecode"] == .string("00:00:02:12") && t.agentFields["frame"] == .number(60))
        #expect(TimelineTransport.timecode(3725.5, rate: .fps24) == "01:02:05:12")
        var moves: [Double] = []
        t.onMove = { seconds, _ in moves.append(seconds) }
        t.seek(to: 4, by: .agent)
        #expect(moves == [4] && !t.isPlaying, "the shown timeline hears of it; nothing plays")
    }

    // 18
    @Test func anAgentDoesNotMoveThePlayheadWhileTheTimelinePlays() {
        let t = TimelineTransport(rate: .fps24)
        t.duration = 10
        t.isPlaying = true
        #expect(t.seek(to: 4, by: .agent) == .refused(.playing), "the series' shared rules: no 'go to' during a performance without the user's switch")
        #expect(t.playhead == 0 && t.isPlaying)
        #expect(t.seek(to: 4, by: .user) == .moved(4), "the user's click still moves it")
        #expect(UnavailableReason.playing.apiText.contains("playing") && UnavailableReason.playing.code == "playing")
    }

    // 19
    @Test @concurrent nonisolated func theTimelineBlocksPressLikeAClick() async throws {
        let ts = try AppSource.read("App/Sources/Timeline/TimelineScreen.swift")
        for (f, press) in [("private func sceneBlock", "pressScene("), ("private func shotBlock", "pressShot(")] {
            let body = try #require(AppSource.body(of: f, in: ts))
            #expect(body.contains(".accessibilityAction {") || body.contains(".accessibilityAction("), "\(f): AXPress does nothing")
            #expect(body.components(separatedBy: press).count - 1 >= 2, "\(f): the click and AXPress go the same way")
        }
        // The playhead is the session's, not the view's own state.
        #expect(!ts.contains("@State private var playhead") && ts.contains("private var transport: TimelineTransport { session.timeline }"))
    }
}
