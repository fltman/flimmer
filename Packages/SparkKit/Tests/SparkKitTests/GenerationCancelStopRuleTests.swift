import Foundation
import Testing
@testable import SparkKit

/// Every stop of a paid job reaches the server,
/// from a task that is not cancelled, and a test shows the DELETE arrive:
///
///  - a workflow (the canvas's quick actions, several paid pictures) is stopped at the server
///    (`DELETE /api/jobs/wf-…`); against main `canCancel` was false and `cancel` said `.unsupported`;
///  - an upscale started from a canvas node is stopped at the server, also when the task that
///    presses Stop is itself cancelled;
///  - a stop while the request is still on its way (no id yet) is kept and sent as soon as the
///    server answers with the id; against main `.notYet` kept nothing and no DELETE came;
///  - a 3D world being built is stopped at the server (`World3DBuild`, moved from the app to
///    SparkKit so that this can be shown).
@MainActor
extension GenerationCancelTests {
    nonisolated static let wfCanceled = (200, #"{"data":{"id":"wf-1","kind":"workflow","status":"canceled","providerSent":true,"providerCancel":"none","mayHaveBeenCharged":true}}"#)
    nonisolated static let upCanceled = (200, #"{"data":{"id":"up-1","kind":"upscale","status":"canceled","providerSent":true,"providerCancel":"removed","mayHaveBeenCharged":false}}"#)

    func stubServer(host: String) -> (APIClient, Calls) {
        let calls = Calls()
        StubProtocol.setHandler({ request in
            calls.add("\(request.httpMethod ?? "") \(request.url!.path)")
            switch (request.httpMethod, request.url!.path) {
            case ("POST", "/api/workflows/execute"):
                return (200, #"{"data":{"workflowId":"wf-1","type":"scene_coverage","groupLabel":"Täckning","totalSteps":6,"status":"processing"}}"#)
            case ("DELETE", "/api/jobs/wf-1"): return Self.wfCanceled
            case ("POST", "/api/ai/upscale"): return (200, #"{"data":{"jobId":"up-1"}}"#)
            case ("DELETE", "/api/jobs/up-1"): return Self.upCanceled
            case ("POST", "/api/world3d/generate"): return (200, #"{"data":{"jobId":"w3d-1"}}"#)
            case ("GET", "/api/world3d/status/w3d-1"):
                let canceled = calls.all.contains("DELETE /api/jobs/w3d-1")
                return (200, #"{"data":{"jobId":"w3d-1","status":"\#(canceled ? "canceled" : "processing")","progress":10}}"#)
            case ("DELETE", "/api/jobs/w3d-1"): return (200, #"{"data":{"id":"w3d-1","kind":"world3d","status":"canceled","providerSent":false,"providerCancel":"none","mayHaveBeenCharged":false}}"#)
            default: return (404, #"{"error":"nope","code":"not_found"}"#)
            }
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return (api, calls)
    }

    static var source: CanvasNode { CanvasNode(id: "n1", type: .image, x: 0, y: 0, width: 300, height: 200, data: ["url": "/uploads/a.png"]) }

    static func workflow() -> WorkflowRequest {
        WorkflowRequest(type: .sceneCoverage, sourcePrompt: "a made-up harbour", sourceImageUrl: nil, sourceNodeId: "n1",
                        model: "fake-model", workspaceId: "w", projectId: "p")
    }

    /// What a callback was told (a box the main actor's callbacks write to).
    @MainActor final class Told { var failures: [String] = [] }

    @Test func aRunningWorkflowIsCancelledAtTheServer() async throws {
        let (api, calls) = stubServer(host: "fix2-cancel-workflow")
        let coordinator = GenerationCoordinator(api: api, canvas: CanvasModel(), events: nil)
        coordinator.serverCancelsJobs = { true }
        coordinator.serverCancelsWorkflows = { true }
        await coordinator.runWorkflow(Self.workflow(), source: Self.source)
        let job = try #require(coordinator.jobs.first)
        #expect(job.kind == .workflow && job.generationId == "wf-1")
        #expect(coordinator.canCancel(job), "a workflow has a stop")
        #expect(await coordinator.cancel(job.id) == .canceled(mayHaveBeenCharged: true))
        #expect(calls.all.contains("DELETE /api/jobs/wf-1"))
        #expect(coordinator.jobs.first?.status == .canceled(mayHaveBeenCharged: true))
        // What the server sent before the stop took effect is not placed.
        coordinator.handle(.generationCompleted(.init(generationId: "wf-1", images: [.init(url: "/uploads/generated/late.png", width: 1, height: 1, seed: nil)])))
        #expect(coordinator.jobs.first?.status == .canceled(mayHaveBeenCharged: true))
    }

    @Test func aWorkflowOnAServerThatCannotStopItSaysSoAndSendsNothing() async throws {
        let (api, calls) = stubServer(host: "fix2-cancel-workflow-old")
        let coordinator = GenerationCoordinator(api: api, canvas: CanvasModel(), events: nil)
        coordinator.serverCancelsJobs = { true }
        coordinator.serverCancelsWorkflows = { false }
        await coordinator.runWorkflow(Self.workflow(), source: Self.source)
        let id = try #require(coordinator.jobs.first?.id)
        #expect(await coordinator.cancel(id) == .unsupported)
        #expect(coordinator.jobs.first?.cancelProblem == L("generation.cancel.unsupported"))
        #expect(!calls.all.contains("DELETE /api/jobs/wf-1"))
        if case .processing = coordinator.jobs.first?.status {} else { Issue.record("it runs on at the server") }
    }

    @Test func anUpscaleIsCancelledAtTheServerAlsoFromACancelledTask() async throws {
        let (api, calls) = stubServer(host: "fix2-cancel-upscale")
        let coordinator = GenerationCoordinator(api: api, canvas: CanvasModel(), events: nil)
        coordinator.serverCancelsJobs = { true }
        await coordinator.upscale(Self.source, scale: 2, imageURL: "http://fix2-cancel-upscale/uploads/a.png", workspaceId: "w", projectId: "p")
        let job = try #require(coordinator.runningUpscale(of: "n1"))
        #expect(job.generationId == "up-1" && coordinator.canCancel(job))
        // Stop is pressed in a task that is cancelled (a closed panel, an agent's request that
        // ended): the DELETE must still reach the server.
        let jobId = job.id
        let stopping = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(Task.isCancelled)
            return await coordinator.cancel(jobId)
        }
        #expect(await stopping.value == .canceled(mayHaveBeenCharged: false))
        #expect(calls.all.contains("DELETE /api/jobs/up-1"), "the stop reached the server: \(calls.all)")
        #expect(coordinator.runningUpscale(of: "n1") == nil)
    }

    @Test func aStopWhileTheRequestIsOnItsWayIsSentWhenTheIdComes() async throws {
        let server = HeldStubProtocol.serve("fix2-cancel-notyet") { request, _ in
            switch (request.httpMethod, request.url?.path() ?? "") {
            case ("POST", "/api/ai/generate"): .init(200, #"{"data":{"generationId":"g1","status":"processing","estimatedCost":0}}"#, hold: "started")
            case ("DELETE", "/api/jobs/g1"): .init(200, #"{"data":{"id":"g1","kind":"image","status":"canceled","providerSent":false,"providerCancel":"none","mayHaveBeenCharged":false}}"#)
            default: .init(404, #"{"error":"nope","code":"not_found"}"#)
            }
        }
        let coordinator = GenerationCoordinator(api: server.api, canvas: CanvasModel(), events: nil)
        coordinator.serverCancelsJobs = { true }
        let request = image()
        let sending = Task { await coordinator.generateImage(request, anchor: .zero) }
        for _ in 0..<400 where !server.calls.contains("POST /api/ai/generate") { try? await Task.sleep(for: .milliseconds(5)) }
        let job = try #require(coordinator.jobs.first)
        #expect(job.status == .submitting && job.generationId == nil)
        #expect(coordinator.canCancel(job), "a job on its way has a stop")
        #expect(await coordinator.cancel(job.id) == .notYet)
        #expect(coordinator.jobs.first?.status.isCanceled == true, "stopped here at once")
        #expect(!server.calls.contains("DELETE /api/jobs/g1"), "no id yet: nothing to send")

        // The server answers with the id: the stop is sent now.
        server.release("started")
        _ = await sending.value
        for _ in 0..<400 where !server.calls.contains("DELETE /api/jobs/g1") { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(server.calls.contains("DELETE /api/jobs/g1"), "the kept stop reached the server: \(server.calls)")
        #expect(coordinator.jobs.first?.status == .canceled(mayHaveBeenCharged: false), "what the server said of the cost")
        #expect(coordinator.activeCount == 0)
    }

    @Test func theAgentAPIsStopOfAJobOnItsWayIsKept() async throws {
        let server = HeldStubProtocol.serve("fix2-cancel-notyet-agent") { request, _ in
            switch (request.httpMethod, request.url?.path() ?? "") {
            case ("POST", "/api/ai/generate"): .init(200, #"{"data":{"generationId":"g1","status":"processing","estimatedCost":0}}"#, hold: "started")
            case ("DELETE", "/api/jobs/g1"): .init(200, #"{"data":{"id":"g1","kind":"image","status":"canceled","providerSent":true,"providerCancel":"none","mayHaveBeenCharged":true}}"#)
            default: .init(404, #"{"error":"nope","code":"not_found"}"#)
            }
        }
        let coordinator = GenerationCoordinator(api: server.api, canvas: CanvasModel(), events: nil)
        coordinator.serverCancelsJobs = { true }
        let jobs = AgentJobRegistry()
        let request = image()
        let sending = Task { await coordinator.generateImage(request, anchor: .zero) }
        for _ in 0..<400 where !server.calls.contains("POST /api/ai/generate") { try? await Task.sleep(for: .milliseconds(5)) }
        let sent = jobs.startGeneration(try #require(coordinator.jobs.first?.id), in: coordinator)
        let canceled = try await jobs.cancelWaiting(sent.id)
        #expect(canceled.status == .cancelled)
        server.release("started")
        _ = await sending.value
        for _ in 0..<400 where !server.calls.contains("DELETE /api/jobs/g1") { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(server.calls.contains("DELETE /api/jobs/g1"))
    }

    @Test func aWorldBeingBuiltIsCancelledAtTheServerAlsoFromACancelledTask() async throws {
        let (api, calls) = stubServer(host: "fix2-cancel-world")
        let build = World3DBuild()
        let told = Told()
        let building = build.start(api: api, imageURL: "http://fix2-cancel-world/uploads/a.png", workspaceId: "w", projectId: "p", nodeId: "n1",
                                   opened: { _ in Issue.record("a cancelled world is never opened") },
                                   failed: { told.failures.append($0.localizedDescription) })
        for _ in 0..<400 where build.job == nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(build.job?.id == "w3d-1" && build.job?.nodeId == "n1")
        let stopping = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(Task.isCancelled)
            return await build.cancel(api: api)
        }
        #expect(await stopping.value == nil)
        #expect(calls.all.contains("DELETE /api/jobs/w3d-1"), "the stop reached the server: \(calls.all)")
        await building.value
        #expect(build.job == nil && build.progress == nil)
        #expect(told.failures.isEmpty, "a cancel says nothing")
    }
}
