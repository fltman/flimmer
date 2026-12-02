import Foundation
import Testing
@testable import SparkKit

/// Cancelling a running generation: the prompt bar's strip, the canvas node's menu and the agent
/// API's `jobs.cancel` all go through `GenerationCoordinator.cancel`, which sends the server's
/// `DELETE /api/jobs/:id` (videoproducer `routes/jobs.ts`, `lib/generation-cancel.ts`).
@MainActor
@Suite struct GenerationCancelTests {
    /// A stub server: `POST /api/ai/generate` starts `g1`; `DELETE /api/jobs/g1` answers `cancel`.
    final class Calls: @unchecked Sendable {
        let lock = NSLock()
        var list: [String] = []
        func add(_ s: String) { lock.withLock { list.append(s) } }
        var all: [String] { lock.withLock { list } }
    }

    func make(host: String, cancel: (Int, String)) -> (GenerationCoordinator, Calls) {
        let calls = Calls()
        StubProtocol.setHandler({ request in
            calls.add("\(request.httpMethod ?? "") \(request.url!.path)")
            switch (request.httpMethod, request.url!.path) {
            case ("POST", "/api/ai/generate"): return (200, #"{"data":{"generationId":"g1","status":"processing","estimatedCost":0}}"#)
            case ("DELETE", "/api/jobs/g1"): return cancel
            default: return (404, #"{"error":"nope","code":"not_found"}"#)
            }
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let coordinator = GenerationCoordinator(api: api, canvas: CanvasModel(), events: nil)
        coordinator.serverCancelsJobs = { true }
        return (coordinator, calls)
    }

    static let canceled = (200, #"{"data":{"id":"g1","kind":"image","status":"canceled","providerSent":true,"providerCancel":"none","mayHaveBeenCharged":true}}"#)
    static let removed = (200, #"{"data":{"id":"g1","kind":"video","status":"canceled","providerSent":true,"providerCancel":"removed","mayHaveBeenCharged":false}}"#)

    func image() -> ImageGenerationRequest {
        ImageGenerationRequest(prompt: "a made-up harbour", model: "fake-model", width: 1024, height: 1024, workspaceId: "w")
    }

    @Test func aRunningGenerationIsCancelledAtTheServerAndSaysItMayHaveBeenCharged() async throws {
        let (coordinator, calls) = make(host: "cancel-running", cancel: Self.canceled)
        let id = await coordinator.generateImage(image(), anchor: .zero)
        let job = try #require(coordinator.jobs.first)
        #expect(coordinator.canCancel(job))
        #expect(await coordinator.cancel(id) == .canceled(mayHaveBeenCharged: true))
        #expect(coordinator.jobs.first?.status == .canceled(mayHaveBeenCharged: true))
        #expect(calls.all.contains("DELETE /api/jobs/g1"))
        #expect(coordinator.activeCount == 0, "a cancelled job holds no slot")
        // A completion that arrives after the cancel is not placed.
        coordinator.handle(.generationCompleted(.init(generationId: "g1", images: [.init(url: "/uploads/generated/late.png", width: 1, height: 1, seed: nil)])))
        #expect(coordinator.jobs.first?.status == .canceled(mayHaveBeenCharged: true))
        coordinator.dismissFinished()
        #expect(coordinator.jobs.isEmpty)
    }

    @Test func removedFromTheServicesQueueIsNotCharged() async {
        let (coordinator, _) = make(host: "cancel-removed", cancel: Self.removed)
        let id = await coordinator.generateImage(image(), anchor: .zero)
        #expect(await coordinator.cancel(id) == .canceled(mayHaveBeenCharged: false))
    }

    @Test func aFinishedJobStaysAsItIs() async {
        let (coordinator, _) = make(host: "cancel-finished", cancel: (409, #"{"error":"The job has already finished (completed); nothing was cancelled.","code":"job_finished","status":"completed"}"#))
        let id = await coordinator.generateImage(image(), anchor: .zero)
        #expect(await coordinator.cancel(id) == .finished)
        if case .processing = coordinator.jobs.first?.status {} else { Issue.record("still running until its completion arrives") }
        #expect(coordinator.jobs.first?.cancelProblem == nil)
    }

    @Test func aServerThatCannotCancelIsSaidAndNothingIsSent() async {
        let (coordinator, calls) = make(host: "cancel-old", cancel: Self.canceled)
        coordinator.serverCancelsJobs = { false }
        let id = await coordinator.generateImage(image(), anchor: .zero)
        #expect(await coordinator.cancel(id) == .unsupported)
        #expect(coordinator.jobs.first?.cancelProblem == L("generation.cancel.unsupported"))
        #expect(!calls.all.contains("DELETE /api/jobs/g1"))
    }

    @Test func aQueuedOneIsRemovedAndNeverSent() async {
        let (coordinator, calls) = make(host: "cancel-queued", cancel: Self.canceled)
        coordinator.pauseQueue()
        let id = await coordinator.generateImage(image(), anchor: .zero)
        #expect(await coordinator.cancel(id) == .canceled(mayHaveBeenCharged: false))
        #expect(coordinator.jobs.isEmpty)
        #expect(calls.all.isEmpty)
    }

    @Test func anotherClientsCancelArrivesAsAnEvent() async throws {
        let (coordinator, _) = make(host: "cancel-event", cancel: Self.canceled)
        _ = await coordinator.generateImage(image(), anchor: .zero)
        let frame = Data(#"{"type":"generation:canceled","payload":{"generationId":"g1","generationType":"image","mayHaveBeenCharged":false,"providerCancel":"removed"}}"#.utf8)
        let event = try? #require(EventSocket.decode(frame))
        guard case .jobCanceled("g1", false)? = event else { Issue.record("generation:canceled"); return }
        coordinator.handle(try #require(event))
        #expect(coordinator.jobs.first?.status == .canceled(mayHaveBeenCharged: false))
        guard case .jobCanceled("up-1", nil)? = EventSocket.decode(Data(#"{"type":"upscale:canceled","payload":{"jobId":"up-1"}}"#.utf8)) else {
            Issue.record("upscale:canceled"); return
        }
    }

    @Test func theAgentAPICancelsASentGenerationTheSameWay() async throws {
        let (coordinator, calls) = make(host: "cancel-agent", cancel: Self.canceled)
        let jobs = AgentJobRegistry()
        let sent = jobs.startGeneration(await coordinator.generateImage(image(), anchor: .zero), in: coordinator)
        #expect(sent.status == .running)
        let canceled = try await jobs.cancelWaiting(sent.id)
        #expect(canceled.status == .cancelled)
        #expect(canceled.result?["mayHaveBeenCharged"] == .bool(true))
        #expect(canceled.json["status"] == "canceled")
        #expect(calls.all.contains("DELETE /api/jobs/g1"))
        do { _ = try await jobs.cancelWaiting(sent.id); Issue.record("cancelled twice") } catch {
            #expect(error.code == .notAvailable)
        }
    }

    @Test func theAgentAPISaysWhenTheServerCannot() async throws {
        let (coordinator, _) = make(host: "cancel-agent-old", cancel: Self.canceled)
        coordinator.serverCancelsJobs = { false }
        let jobs = AgentJobRegistry()
        let sent = jobs.startGeneration(await coordinator.generateImage(image(), anchor: .zero), in: coordinator)
        do { _ = try await jobs.cancelWaiting(sent.id); Issue.record("cancelled") } catch {
            #expect(error.code == .notAvailable && error.extra["job"]?["status"] == "running")
        }
    }

    @Test func theServerSaysWhetherItCancels() throws {
        let said = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"jobCancel":true}"#.utf8))
        #expect(said.jobCancel == true)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: Data("{}".utf8)).jobCancel == nil)
        #expect(ServerErrorCode(rawValue: "job_finished") == .jobFinished)
    }
}
