import Foundation
import Testing
@testable import SparkKit

@Suite struct CollaborationTests {
    @Test func buildsThreadsNewestFirstRepliesOldestFirst() throws {
        let json = ##"""
        [{"id":"r2","targetType":"shot","targetId":"s","userId":"u","content":"svar 2","parentId":"a","resolved":false,"createdAt":"2026-11-13T10:03:00.000Z","user":{"name":"B"}},
         {"id":"a","targetType":"shot","targetId":"s","userId":"u","content":"första","parentId":null,"resolved":false,"createdAt":"2026-11-13T10:00:00.000Z","user":{"name":"A","email":"a@x"}},
         {"id":"b","targetType":"shot","targetId":"s","userId":"u","content":"andra","parentId":null,"resolved":true,"createdAt":"2026-11-13T10:05:00.000Z","user":null},
         {"id":"r1","targetType":"shot","targetId":"s","userId":"u","content":"svar 1","parentId":"a","resolved":false,"createdAt":"2026-11-13T10:01:00.000Z","user":{"name":"C"}}]
        """##
        let comments = try APIClient.decoder.decode([CommentEntry].self, from: Data(json.utf8))
        let threads = CommentThread.build(comments)
        #expect(threads.map(\.id) == ["b", "a"])
        #expect(threads[1].replies.map(\.id) == ["r1", "r2"])
        #expect(threads[0].root.resolved && threads[0].root.user == nil)
    }

    @Test func decodesPresenceEvent() {
        let json = ##"{"type":"presence:update","payload":{"users":[{"userId":"u1","userName":"Sara","userAvatar":null,"workspaceId":"w","status":"online","currentPage":"project:p","currentPageLabel":"Live demo","lastSeen":"2026-11-13T10:00:00.000Z","connectedAt":"2026-11-13T09:00:00.000Z"}]}}"##
        guard case .presence(let users)? = EventSocket.decode(Data(json.utf8)) else { Issue.record("not decoded"); return }
        #expect(users.map(\.userName) == ["Sara"] && users[0].currentPageLabel == "Live demo")
    }
}
