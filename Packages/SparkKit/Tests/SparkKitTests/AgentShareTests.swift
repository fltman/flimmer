import Foundation
import Testing
@testable import SparkKit

/// `share.list` and `share.revoke` of the agent API. A link is its token, so the one thing
/// these hold down hardest: NO answer, and no error, ever has a token or a link in it, in any
/// field. The whole serialised answer is searched, not a list of fields.
@MainActor
struct AgentShareTests {
    /// Two links of the user's own, one of somebody else's; the first two share their first 8 characters.
    nonisolated static let tokens = [
        "6ce110e9-aaaa-4bbb-8ccc-111111111111", "6ce110e9-dddd-4eee-8fff-222222222222", "0878dac6-1234-4abc-8def-333333333333",
    ]
    nonisolated static func linksJSON(_ tokens: [String]) -> String {
        let rows = tokens.enumerated().map { index, token in
            #"{"token":"\#(token)","url":"/shared/\#(token)","createdAt":"2026-11-1\#(index + 4)T19:17:02.000Z","expiresAt":\#(index == 0 ? "\"2026-11-23T19:17:02.000Z\"" : "null"),"expired":false,"hasPassword":\#(index == 0),"createdById":"u\#(index)","createdByName":"\#(index == 2 ? "Bo" : "Anna")","mine":\#(index != 2)}"#
        }
        return #"{"data":[\#(rows.joined(separator: ","))]}"#
    }

    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var live: [String]
        private var revoked: [String] = []
        var status = 200
        init(_ tokens: [String] = AgentShareTests.tokens) { live = tokens }
        var revokedTokens: [String] { lock.withLock { revoked } }
        func handle(_ request: URLRequest) -> (Int, String) {
            let path = request.url?.path ?? "", method = request.httpMethod ?? ""
            if method == "GET", path == "/api/projects/p1/share-links" {
                return status == 200 ? (200, AgentShareTests.linksJSON(lock.withLock { live })) : (status, #"{"error":"refused"}"#)
            }
            if method == "DELETE", path.hasPrefix("/api/share/") {
                let token = String(path.dropFirst("/api/share/".count))
                return lock.withLock {
                    guard live.contains(token) else { return (404, #"{"error":"Share link not found"}"#) }
                    live.removeAll { $0 == token }
                    revoked.append(token)
                    return (200, #"{"data":{"token":"\#(token)","revoked":true}}"#)
                }
            }
            return (404, #"{"error":"Not found"}"#)
        }
    }

    private func client(_ host: String, _ server: Server) -> APIClient {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    /// The whole answer as text, as it goes out.
    private func text(_ value: JSONValue) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    /// No token, no part of one beyond an id, and nothing that looks like a link.
    private func expectNoToken(_ text: String, ids: [String] = [], _ comment: String = "") {
        for token in Self.tokens {
            #expect(!text.contains(token), "the token is in the answer \(comment)")
            // Nothing of the token after its first 16 characters (the longest an id can be) …
            #expect(!text.contains(String(token.dropFirst(AgentShareOperations.longestID))), "the end of a token is in the answer \(comment)")
            // … and of the part between 8 and 16 only what an id of this answer shows.
            let tail = String(token.dropFirst(9).prefix(4))
            if !ids.contains(where: { $0.contains(tail) }) { #expect(!text.contains(tail), "more of a token than its id \(comment)") }
        }
        #expect(!text.contains("/shared/") && !text.contains("\"url\"") && !text.contains("\"token\"") && !text.contains("\"link\""), "\(comment)")
    }

    private func error(_ run: () async throws -> JSONValue) async -> AgentAPIError? {
        do { _ = try await run(); return nil } catch { return error as? AgentAPIError }
    }

    @Test func theListNamesEachLinkByAnIdAndNeverHasTheTokenOrTheLink() async throws {
        let server = Server()
        let api = client("agent-share-list", server)
        let answer = try await AgentShareOperations.list(projectId: "p1", role: .owner, api: api)
        guard case .array(let links)? = answer["links"] else { Issue.record("no links"); return }
        #expect(answer["canSeeAll"] == .bool(true))
        // Newest first; the two that share 8 characters get ids one character past where they differ.
        let ids = links.compactMap { $0["id"]?.stringValue }
        #expect(ids == ["0878dac6", "6ce110e9-d", "6ce110e9-a"])
        #expect(Set(ids).count == 3)
        for link in links {
            guard case .object(let fields) = link else { Issue.record("not an object"); continue }
            // Exactly these, and nothing a flag could add: the operation takes no parameter at all.
            #expect(Set(fields.keys) == ["id", "createdAt", "expiresAt", "expired", "hasPassword", "createdByName", "mine", "revocable"])
        }
        #expect(links[0]["mine"] == .bool(false) && links[0]["revocable"] == .bool(true) && links[0]["createdByName"]?.stringValue == "Bo")
        #expect(links[2]["hasPassword"] == .bool(true) && links[2]["expiresAt"]?.stringValue == "2026-11-23T19:17:02Z" && links[1]["expiresAt"] == .null)
        expectNoToken(try text(answer), ids: ids, "(share.list, owner)")

        // An editor: only their own (the server's list), each revocable; somebody else's would not be.
        let editors = try await AgentShareOperations.list(projectId: "p1", role: .editor, api: client("agent-share-editor", Server(Array(Self.tokens.prefix(1)))))
        #expect(editors["canSeeAll"] == .bool(false))
        expectNoToken(try text(editors), ids: ["6ce110e9"], "(share.list, editor)")
        let notMine = AgentShareOperations.listed([ProjectShareLink(token: Self.tokens[2], url: "/shared/x", createdAt: Date(), mine: false)], isOwner: false)
        #expect(notMine.map(\.revocable) == [false])
        // A token too short to hide behind an id is not listed at all.
        #expect(AgentShareOperations.listed([ProjectShareLink(token: "short", url: "/shared/short", createdAt: Date())], isOwner: true).isEmpty)
    }

    @Test func theOperationsAreAdvancedClosedAndTheRevokeIsNotUndoableNotBatchableAndTakesOneLink() throws {
        let list = try #require(AgentOperations.named("share.list")), revoke = try #require(AgentOperations.named("share.revoke"))
        #expect(list.tier == .advanced && revoke.tier == .advanced)
        #expect(list.method == .GET && list.params.isEmpty && !list.paid)
        #expect(revoke.method == .DELETE && revoke.path == "/api/v1/share/links/{id}")
        #expect(!revoke.undoable && !revoke.batchable && !revoke.paid && revoke.requires == .openProject)
        #expect(revoke.params.map(\.name) == ["id", "confirm"] && revoke.params.allSatisfy(\.required))
        #expect(revoke.summary.contains("CANNOT BE UNDONE") && revoke.summary.contains("Ask the user first"))
        #expect(list.summary.contains("NEVER has the link itself or its token"))
        // Closed schemas with `rationale` and nothing else: no flag that could ask for the links.
        for op in [list, revoke] {
            guard case .object(let schema) = op.paramsSchema, case .object(let properties)? = schema["properties"] else { Issue.record("schema"); continue }
            #expect(schema["additionalProperties"] == .bool(false))
            #expect(Set(properties.keys) == Set(op.params.map(\.name) + [AgentParam.rationale]))
        }
        // There is no way to make a link, and no "all".
        #expect(AgentOperations.all.filter { $0.name.hasPrefix("share.") }.map(\.name) == ["share.list", "share.revoke"])
        #expect(AgentOperations.named("share.create") == nil)
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("**Ask the user before `share.revoke`, every time.**"))
        #expect(guide.contains("There is no `share.create`"))
    }

    @Test func revokingNeedsTheSameIdAgainTakesExactlyThatLinkAndNeverAnswersWithAToken() async throws {
        let server = Server()
        let api = client("agent-share-revoke", server)
        func revoke(_ id: String, _ confirm: String?, role: ProjectRole? = .owner) async -> Result<JSONValue, AgentAPIError> {
            do { return .success(try await AgentShareOperations.revoke(id: id, confirm: confirm, projectId: "p1", role: role, api: api)) }
            catch { return .failure((error as? AgentAPIError) ?? AgentAPIError(.internal, "\(error)")) }
        }
        // Without `confirm`, with another id, with "all": 400, and nothing is revoked.
        for confirm in [nil, "", "0878dac7", "all", "true"] as [String?] {
            guard case .failure(let refused) = await revoke("0878dac6", confirm) else { Issue.record("confirm \(confirm ?? "nil") revoked"); continue }
            #expect(refused.code == .badRequest && refused.message.contains("cannot be undone") && refused.message.contains("\"confirm\": \"0878dac6\""))
            expectNoToken(refused.message, ids: ["0878dac6"])
        }
        #expect(server.revokedTokens.isEmpty)
        // An id that names no link, "all", a prefix that two links share, and a whole token: 404.
        for id in ["ffffffff", "all", "6ce110e9", Self.tokens[2]] {
            guard case .failure(let missing) = await revoke(id, id) else { Issue.record("\(id) revoked something"); continue }
            #expect(missing.code == .notFound, "\(id): \(missing.code)")
            expectNoToken(missing.message, ids: ["6ce110e9", "0878dac6"], "(404 for \(id.prefix(8)))")
        }
        #expect(server.revokedTokens.isEmpty)

        guard case .success(let answer) = await revoke("0878dac6", "0878dac6") else { Issue.record("not revoked"); return }
        #expect(server.revokedTokens == [Self.tokens[2]], "exactly the one link")
        #expect(answer["revoked"]?["id"]?.stringValue == "0878dac6" && answer["revoked"]?["createdByName"]?.stringValue == "Bo")
        guard case .object(let fields)? = answer["revoked"] else { Issue.record("no revoked"); return }
        #expect(Set(fields.keys) == ["id", "createdAt", "createdByName", "hasPassword"])
        expectNoToken(try text(answer), ids: ["0878dac6"], "(share.revoke)")
        // Again: it is gone.
        guard case .failure(let gone) = await revoke("0878dac6", "0878dac6") else { Issue.record("revoked twice"); return }
        #expect(gone.code == .notFound)
        // One of the two that share a prefix, by its longer id: only that one goes.
        guard case .success = await revoke("6ce110e9-d", "6ce110e9-d") else { Issue.record("the longer id"); return }
        #expect(server.revokedTokens == [Self.tokens[2], Self.tokens[1]])
    }

    @Test func aViewerAnEditorsForeignLinkAnOlderServerAndARefusingServerAreSaidWithoutAToken() async throws {
        let server = Server()
        let api = client("agent-share-refusals", server)
        // A viewer is refused before the server is asked.
        let viewer = await error { try await AgentShareOperations.list(projectId: "p1", role: .viewer, api: api) }
        #expect(viewer?.code == .notAvailable && viewer?.message.contains("may only view") == true)
        let viewerRevoke = await error { try await AgentShareOperations.revoke(id: "0878dac6", confirm: "0878dac6", projectId: "p1", role: .viewer, api: api) }
        #expect(viewerRevoke?.code == .notAvailable)
        // An editor and somebody else's link (were the server ever to list one to them).
        let foreign = await error { try await AgentShareOperations.revoke(id: "0878dac6", confirm: "0878dac6", projectId: "p1", role: .editor, api: api) }
        #expect(foreign?.code == .notAvailable && foreign?.message.contains("Nothing was revoked") == true)
        #expect(server.revokedTokens.isEmpty)
        // A server that cannot list links (404), one that refuses (403), one that fails (500).
        server.status = 404
        let old = await error { try await AgentShareOperations.list(projectId: "p1", role: .owner, api: api) }
        #expect(old?.code == .notAvailable && old?.message.contains("older than this version") == true)
        server.status = 403
        #expect(await error { try await AgentShareOperations.list(projectId: "p1", role: .owner, api: api) }?.code == .notAvailable)
        server.status = 500
        #expect(await error { try await AgentShareOperations.list(projectId: "p1", role: .owner, api: api) }?.code == .internal)
        // Whatever a server or the transport says, a token in it does not reach the caller.
        let leaked = AgentShareOperations.agentError(APIError.server(status: 500, message: "could not delete \(Self.tokens[0])"), tokens: Self.tokens)
        expectNoToken(leaked.message)
        #expect(AgentShareOperations.safeID(Self.tokens[0]).count == AgentShareOperations.longestID)
        #expect(AgentShareOperations.safeID("<script>all") == "ca")
    }

    @Test(.swedish) func throughTheAPIItIsRefusedInABatchNeedsTheHeaderAndIsShownToTheUserWhoeverAsked() async throws {
        let shown = Shown()
        let api = AgentAPI(port: 9002, perform: { op, params in
            .object(["revoked": .object(["id": params["id"] ?? .null, "createdByName": "Bo"])])
        }, requested: { op, _, result, sibling in
            await shown.add("\(op.name) by \(SiblingRequestText.name(sibling)): \(SiblingRequestText.describe(op.name, result: result))")
        })
        func request(_ method: String, _ target: String, headers: [String: String] = [:], body: String? = nil) -> AgentHTTPRequest {
            var all = headers
            all["Host"] = "127.0.0.1:9002"
            let parts = target.split(separator: "?", maxSplits: 1).map(String.init)
            return AgentHTTPRequest(method: method, target: target, path: parts[0],
                                    query: AgentHTTPParser.parseQuery(parts.count > 1 ? parts[1] : nil) ?? [:], headers: all, body: Data((body ?? "").utf8))
        }
        let agent = ["X-Flimmer-Agent": "1"]
        // Without the agent header: 403, like every change.
        #expect(await api.handle(request("DELETE", "/api/v1/share/links/0878dac6", body: #"{"confirm":"0878dac6"}"#)).status == 403)
        // Without `confirm`: 400 (a required parameter), and an unknown field or flag is refused by name.
        #expect(await api.handle(request("DELETE", "/api/v1/share/links/0878dac6", headers: agent)).status == 400)
        #expect(await api.handle(request("DELETE", "/api/v1/share/links/0878dac6", headers: agent, body: #"{"confirm":"0878dac6","all":true}"#)).status == 400)
        #expect(await api.handle(request("GET", "/api/v1/share/links?includeLinks=true")).status == 400)
        #expect(await api.handle(request("GET", "/api/v1/share/links?rationale=checking")).status == 200)
        // In a batch: refused before anything runs.
        let batch = await api.handle(request("POST", "/api/v1/batch", headers: agent, body: #"{"steps":[{"op":"share.revoke","params":{"id":"0878dac6","confirm":"0878dac6"}}]}"#))
        #expect(batch.status == 400)
        #expect(await shown.all.isEmpty)
        // A plain agent: shown as "an agent". A sibling: by its name. `rationale` is accepted.
        #expect(await api.handle(request("DELETE", "/api/v1/share/links/0878dac6", headers: agent, body: #"{"confirm":"0878dac6","rationale":"the review is over"}"#)).status == 200)
        var sibling = agent
        sibling["X-Sibling"] = "jammer"
        #expect(await api.handle(request("DELETE", "/api/v1/share/links/0878dac6", headers: sibling, body: #"{"confirm":"0878dac6"}"#)).status == 200)
        #expect(await shown.all == [
            "share.revoke by \(L("siblingRequest.anAgent")): En delningslänk skapad av Bo återkallades. Det går inte att ångra.",
            "share.revoke by Jämmer: En delningslänk skapad av Bo återkallades. Det går inte att ångra.",
        ])
        // A read is never shown, and another change by a plain agent is not either (as before).
        _ = await api.handle(request("GET", "/api/v1/share/links"))
        _ = await api.handle(request("DELETE", "/api/v1/assets/a1", headers: agent))
        #expect(await shown.all.count == 2)
        #expect(SiblingRequestText.describe("share.revoke") == "En delningslänk återkallades. Det går inte att ångra.")
        #expect(SiblingRequestText.requestedBy(AgentOperation.unnamedCaller) == L("siblingRequest.requestedBy", L("siblingRequest.anAgent")))
    }

    actor Shown {
        var all: [String] = []
        func add(_ line: String) { all.append(line) }
    }
}
