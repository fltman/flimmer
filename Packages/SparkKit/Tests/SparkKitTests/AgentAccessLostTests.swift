import Foundation
import Testing
@testable import SparkKit

/// Block 403→404, the agent's side (plan 4, A3): a 404 that may be the access is decided by the
/// open project's `ProjectAccess` (one probe) and answered 404 `not_found` with a `reason`; a thing
/// gone from a project still reached keeps its 404; the window closed is 409 `noProject` with
/// `closed`; the agent API's check order holds, and a batch stops with `step_failed` and the inner reason.
@MainActor
@Suite(.swedish) struct AgentAccessLostTests {
    typealias ProbeGate = ProjectAccessTests.ProbeGate

    static var thingGone: AgentAPIError {
        AgentAPIError(.notFound, "No such shot in the open project.")
            .carrying(APIError.server(status: 404, message: "Shot not found", answer: ServerAnswer(code: "not_found", what: "shot")))
    }

    @Test func aShotUpdateWhose404IsTheProjectsIsNoAccessOrGone() async throws {
        let gate = ProbeGate()
        gate.held = false
        gate.next = ProjectAccessTests.notFound
        let access = ProjectAccess { try await gate.probe() }
        let answered = await AgentProjectAccess.refine(Self.thingGone, access: access, projectId: "p1")
        let error = try #require(answered as? AgentAPIError)
        #expect(error.code == .notFound && error.status == 404 && error.reason == "no_access_or_gone")
        #expect(error.json["error"]?["projectId"]?.stringValue == "p1")
        #expect(gate.asked == 1)
        // Asked again: no probe (it is lost), the same reason.
        let again = try #require(await AgentProjectAccess.refine(Self.thingGone, access: access, projectId: "p1") as? AgentAPIError)
        #expect(again.reason == "no_access_or_gone" && gate.asked == 1)
    }

    @Test func afterTheEventItIsAccessRemovedAndAThingGoneStaysAsBefore() async throws {
        let gate = ProbeGate()
        gate.held = false
        gate.next = nil   // 200: the project is there
        let access = ProjectAccess { try await gate.probe() }
        let kept = try #require(await AgentProjectAccess.refine(Self.thingGone, access: access, projectId: "p1") as? AgentAPIError)
        #expect(kept == Self.thingGone && kept.reason == nil, "a thing gone from a project still reached: 404 as before, no reason")
        // A refusal that is not a 404 is never probed.
        let readOnly = AgentAPIError(.notAvailable, "The user can only view this project.")
        #expect(try #require(await AgentProjectAccess.refine(readOnly, access: access, projectId: "p1") as? AgentAPIError) == readOnly)
        #expect(gate.asked == 1)

        await access.report(.accessRemovedEvent(byName: "Anna"))
        let removed = try #require(await AgentProjectAccess.refine(readOnly, access: access, projectId: "p1") as? AgentAPIError)
        #expect(removed.reason == "access_removed" && removed.code == .notFound)
        #expect(AgentProjectAccess.lost(.trashed(byName: ""), projectId: "p1").reason == "project_trashed")
    }

    static var loss: ProjectAccessLoss {
        ProjectAccessLoss(projectId: "p1", projectName: "Filmen", reason: .removed(byName: "Anna"),
                          unsaved: UnsavedWork(canvasChanged: 2, canvasRemoved: 1, uploads: 1, canvasKeptOnThisMac: true, screenplay: "Manus"),
                          keptOnThisMac: true, rescue: CanvasJournalOrphan(owner: CanvasJournalTests.anna, projectName: "Filmen", entries: []),
                          screenplay: UnsentScreenplay(scriptName: "Manus", blocks: [ScreenplayBlock(type: .action, text: "x")]))
    }

    @Test func afterTheCloseNoProjectHasClosedAndStatusTheSame() throws {
        let error = AgentProjectAccess.noProject(closed: Self.loss)
        #expect(error.code == .notAvailable && error.status == 409)
        let json = error.json["error"]
        #expect(json?["requirement"]?.stringValue == "openProject")
        let closed = try #require(json?["closed"])
        #expect(closed["projectId"]?.stringValue == "p1" && closed["name"]?.stringValue == "Filmen" && closed["reason"]?.stringValue == "access_removed")
        #expect(closed["unsaved"]?["canvasChanged"]?.doubleValue == 2 && closed["unsaved"]?["canvasRemoved"]?.doubleValue == 1)
        #expect(closed["unsaved"]?["uploads"]?.doubleValue == 1 && closed["unsaved"]?["screenplay"] == .bool(true))
        #expect(closed["keptOnThisMac"] == .bool(true) && closed["exportOffered"] == .bool(true))
        #expect(closed == Self.loss.agentJSON, "status.get's closedProject is the same object")
        #expect(AgentProjectAccess.noProject(closed: nil) == AgentAPIError.noProject, "without a closed project: as before")
        let lost = AgentProjectAccess.lost(.unknown, projectId: "p1", closed: Self.loss)
        #expect(lost.json["error"]?["closed"] == Self.loss.agentJSON)
    }

    // MARK: the agent API's check order holds, and a batch stops with the reason

    @Test func theSchemaAndTheRequirementComeBeforeTheReasonAndABatchStopsWithIt() async throws {
        let app = AgentCheckOrderTests.FakeApp()
        let lost = AgentProjectAccess.lost(.removed(byName: ""), projectId: "p1")
        let api = AgentAPI(port: 9002, perform: { op, params in
            if let refusal = await app.preflight(op, params) { throw refusal }
            if case .openProject = op.requires { throw lost }
            return .object(["ok": true])
        }, preflight: { op, params in await app.preflight(op, params) })
        let op = try #require(AgentOperations.all.first { $0.name == "shots.update" })
        // The schema first.
        let wrong = op.params.first { $0.location == .body && $0.name != "allowPaid" && $0.name != "id" }
        if let wrong {
            let response = await api.handle(AgentCheckOrderTests.request(op, allowPaid: false, extra: [wrong.name: AgentCheckOrderTests.wrong(wrong.kind)]))
            #expect(response.status == 400, "\(AgentCheckOrderTests.error(response))")
        }
        // No project open: the requirement.
        await app.set(signedIn: true, projectOpen: false)
        let missing = await api.handle(AgentCheckOrderTests.request(op, allowPaid: false))
        #expect(missing.status == 409 && AgentCheckOrderTests.error(missing).requirement == "openProject")
        // Open, and lost: the operation's own refusal, last.
        await app.set(signedIn: true, projectOpen: true)
        let answered = await api.handle(AgentCheckOrderTests.request(op, allowPaid: false))
        #expect(answered.status == 404 && AgentCheckOrderTests.error(answered).reason == "access_removed")
        // A batch: the step fails with the inner reason, and the steps after it do not run.
        let body = #"{"steps":[{"op":"shots.update","params":{"id":"s1","name":"x"}},{"op":"status.get","params":{}}]}"#
        let batch = AgentHTTPRequest(method: "POST", target: "/api/v1/batch", path: "/api/v1/batch", query: [:],
                                     headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1", "Content-Type": "application/json"], body: Data(body.utf8))
        let response = await api.handle(batch)
        let json = try JSONDecoder().decode(JSONValue.self, from: response.body)
        #expect(response.status == 422 && json["error"]?["code"]?.stringValue == "step_failed", "\(json)")
        #expect(json["failed"]?["error"]?["reason"]?.stringValue == "access_removed" && json["failed"]?["status"]?.doubleValue == 404)
        #expect(json["completed"] == .array([]))
        #expect(await app.providerCalls.isEmpty)
    }

}
