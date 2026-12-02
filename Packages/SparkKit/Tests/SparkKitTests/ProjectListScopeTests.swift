import Foundation
import Testing
@testable import SparkKit

/// `APIClient.projects(in:)` keeps its own filter on `workspaceId` as a fallback:
/// a server that says `server.workspaceScopedProjects: true` in `GET /api/auth/me` lists the
/// workspace's own projects and the list is taken as it is; an older server, which answers with
/// every workspace's projects and does not say it, is filtered in the app, as it was before fe330ed.
@Suite struct ProjectListScopeTests {
    private let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#
    /// Projects of two workspaces, as an older server answers for any workspace.
    private let projects = #"{"data":["# + [("p1", "w1"), ("p2", "w2"), ("p3", "w1")].map { id, ws in
        #"{"id":"\#(id)","workspaceId":"\#(ws)","name":"Film \#(id)","createdById":"u1","createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-02T00:00:00.000Z","myRole":"owner"}"#
    }.joined(separator: ",") + "]}"

    /// A client against a stub server whose `/api/auth/me` answers `me` (status, body), and that
    /// records how often it was asked.
    private func client(host: String, me: (Int, String)) -> (APIClient, MeCounter) {
        let counter = MeCounter()
        let projects = self.projects
        StubProtocol.setHandler({ r in
            switch r.url?.path() {
            case "/api/auth/me": counter.add(); return me
            case "/api/workspaces/w1/projects": return (200, projects)
            default: return (404, #"{"error":"Not found"}"#)
            }
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return (api, counter)
    }

    @Test func aServerThatSaysItScopesTheListIsTakenAsItIs() async throws {
        let (api, counter) = client(host: "scope-new", me: (200, #"{"data":\#(user),"server":{"workspaceScopedProjects":true}}"#))
        // The stub answers with every workspace's projects: taken as they are, nothing filtered.
        #expect(try await api.projects(in: "w1").map { $0.id } == ["p1", "p2", "p3"])
        #expect(try await api.projects(in: "w1").map { $0.id } == ["p1", "p2", "p3"])
        #expect(counter.value == 1) // asked once per client
    }

    @Test func anOlderServerIsFilteredInTheApp() async throws {
        for (host, me) in [("scope-old", (200, #"{"data":\#(user),"server":{"takeGroups":true}}"#)),
                           ("scope-none", (200, #"{"data":\#(user)}"#)),
                           ("scope-false", (200, #"{"data":\#(user),"server":{"workspaceScopedProjects":"yes"}}"#))] {
            let (api, _) = client(host: host, me: me)
            #expect(try await api.projects(in: "w1").map { $0.id } == ["p1", "p3"], "\(host)")
        }
    }

    @Test func anUnreadableAnswerFiltersAndIsAskedAgain() async throws {
        let (api, counter) = client(host: "scope-down", me: (503, #"{"error":"down"}"#))
        #expect(try await api.projects(in: "w1").map { $0.id } == ["p1", "p3"])
        #expect(try await api.projects(in: "w1").map { $0.id } == ["p1", "p3"])
        #expect(counter.value >= 2) // a failed answer is not remembered
    }

    @Test func theFieldIsReadFromServerInfo() throws {
        let info = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"workspaceScopedProjects":true}"#.utf8))
        #expect(info.workspaceScopedProjects == true)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: Data("{}".utf8)).workspaceScopedProjects == nil)
    }
}

private final class MeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
