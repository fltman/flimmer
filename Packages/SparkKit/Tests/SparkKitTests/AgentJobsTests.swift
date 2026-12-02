import Foundation
import Testing
@testable import SparkKit

// Long-running jobs of the local agent API: the registry, 202 answers, jobs.get / jobs.cancel,
// status.jobs, batches, and a generation followed as a job. Nothing paid is ever called with
// "allowPaid": true; job-starting POSTs are exercised with a fake, free operation, and the
// generation runs against `StubProtocol` with a fake model.

private func request(_ method: String, _ path: String, body: String? = nil) -> AgentHTTPRequest {
    var headers = ["Host": "127.0.0.1:9002"]
    if AgentSecurity.mutatingMethods.contains(method) { headers[AgentSecurity.agentHeader] = "1" }
    return AgentHTTPRequest(method: method, target: path, path: path, headers: headers, body: Data((body ?? "").utf8))
}

private func json(_ response: AgentHTTPResponse) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: response.body)
}

/// A free operation that starts a job, for testing the 202 path without a paid call.
private let fakeRender = AgentOperation(
    "test.render", .POST, "/api/v1/test/render", summary: "Fake long job.",
    example: .init(path: "/api/v1/test/render", response: #"{"job":{}}"#), startsJob: true)

@MainActor
private final class JobClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { now += seconds }
}

@MainActor
private final class JobIDs {
    var n = 0
    func next() -> String { n += 1; return "job-\(n)" }
}

private func jobItems(_ value: JSONValue?) -> [JSONValue] {
    if case .array(let items)? = value { return items }
    return []
}

@MainActor
private func registry(_ clock: JobClock = JobClock()) -> AgentJobRegistry {
    let counter = JobIDs()
    return AgentJobRegistry(now: { clock.now }, makeID: { counter.next() })
}

@MainActor @Observable
private final class JobWork { var state = AgentJobUpdate(.queued) }

/// The API with the real registry and a fake app: `test.render` starts a cancellable job,
/// `status.get` answers a minimal status.
@MainActor
private func api(_ jobs: AgentJobRegistry, cancellable: Bool = true) -> AgentAPI {
    let perform: AgentAPI.Perform = { op, _ in
        if op.name == "test.render" {
            let job: AgentJob = await MainActor.run { () -> AgentJob in
                guard cancellable else { return jobs.start(kind: "render") }
                return jobs.start(kind: "render") { AgentJobRegistry.CancelOutcome.cancelled }
            }
            return job.response
        }
        if op.name == "status.get" { return .object(["app": .object(["name": "Flimmer"])]) }
        return .object(["ok": true])
    }
    return AgentAPI(port: 9002, operations: AgentOperations.all + [fakeRender], jobs: jobs, perform: perform)
}

@MainActor
@Suite struct AgentJobRegistryTests {
    @Test func queuedRunningDone() throws {
        let jobs = registry()
        let job = jobs.start(kind: "image")
        #expect(job.status == .queued && job.progress == 0 && job.id == "job-1")
        #expect(jobs.update(job.id, AgentJobUpdate(.running, progress: 0.3))?.status == .running)
        #expect(jobs.job(job.id)?.progress == 0.3)
        jobs.update(job.id, AgentJobUpdate(.running, progress: 7))       // clamped
        #expect(jobs.job(job.id)?.progress == 1)
        jobs.update(job.id, AgentJobUpdate(.done, result: ["nodeIds": .array(["n1"])]))
        let done = try #require(jobs.job(job.id))
        #expect(done.status == .done && done.progress == 1 && done.result == ["nodeIds": .array(["n1"])] && done.error == nil)
        #expect(done.finishedAt != nil)
        #expect(done.json == .object(["id": "job-1", "kind": "image", "status": "done", "progress": 1,
                                      "result": .object(["nodeIds": .array(["n1"])])]))
        // Finished is final.
        jobs.update(job.id, AgentJobUpdate(.running, progress: 0.1))
        #expect(jobs.job(job.id)?.status == .done)
    }

    /// A sibling plan's job, done, then undone and redone by the user (or a redo that could not
    /// be done): what became of it is in the result for an agent reading the job; the status
    /// stays as it was.
    @Test func whatHappenedAfterADoneJobIsNotedInItsResult() throws {
        let jobs = registry()
        let job = jobs.start(kind: "siblingPlan")
        jobs.update(job.id, AgentJobUpdate(.done, result: ["created": .array([])]))
        jobs.note(job.id, "history", .object(["state": "redoFailed", "reason": "file_not_kept", "message": "nothing was put back"]))
        let noted = try #require(jobs.job(job.id))
        #expect(noted.status == .done)
        #expect(noted.result?["created"] == .array([]))
        #expect(noted.result?["history"]?["reason"]?.stringValue == "file_not_kept")
        #expect(jobs.note("job-unknown", "history", .null) == nil)
    }

    @Test func queuedCancelled() throws {
        let jobs = registry()
        var cancelled = 0
        let job = jobs.start(kind: "image") { cancelled += 1; return .cancelled }
        let result = try jobs.cancel(job.id)
        #expect(result.status == .cancelled && cancelled == 1)
        #expect(jobs.job(job.id)?.status == .cancelled)
        #expect(jobs.active.isEmpty)
        // A finished job cannot be cancelled again: 409 with its final state.
        #expect {
            try jobs.cancel(job.id)
        } throws: { error in
            guard let error = error as? AgentAPIError else { return false }
            return error.code == .notAvailable && error.extra["job"]?["status"] == "canceled"
        }
        #expect(cancelled == 1)
    }

    @Test func runningFailedWithError() throws {
        let jobs = registry()
        let job = jobs.start(kind: "video")
        jobs.update(job.id, AgentJobUpdate(.running))
        jobs.update(job.id, .failed(.internal, "The provider said no"))
        let failed = try #require(jobs.job(job.id))
        #expect(failed.status == .failed && failed.error == .init(.internal, "The provider said no"))
        #expect(failed.json["error"] == .object(["code": "internal", "message": "The provider said no"]))
        #expect(failed.json["result"] == nil)
    }

    @Test func cancelErrors() {
        let jobs = registry()
        #expect(throws: AgentAPIError.self) { try jobs.cancel("job-404") }
        do { _ = try jobs.cancel("job-404") } catch { #expect(error.code == .notFound) }
        let plain = jobs.start(kind: "render")                          // no way to stop it
        do { _ = try jobs.cancel(plain.id); Issue.record("cancelled") } catch {
            #expect(error.code == .notAvailable && error.extra["job"]?["status"] == "queued")
        }
        let sent = jobs.start(kind: "image") { .notSupported("Already sent.") }
        do { _ = try jobs.cancel(sent.id); Issue.record("cancelled") } catch {
            #expect(error.code == .notAvailable && error.message == "Already sent.")
        }
        #expect(jobs.job(sent.id)?.status == .queued, "a refused cancel changes nothing")
    }

    @Test func finishedJobsExpire() {
        let clock = JobClock()
        let jobs = registry(clock)
        let old = jobs.start(kind: "image")
        let running = jobs.start(kind: "image")
        jobs.update(running.id, AgentJobUpdate(.running))
        jobs.update(old.id, AgentJobUpdate(.done))
        clock.advance(29 * 60)
        #expect(jobs.job(old.id) != nil)
        clock.advance(2 * 60)
        #expect(jobs.job(old.id) == nil, "finished jobs are kept 30 minutes")
        #expect(jobs.job(running.id)?.status == .running, "active jobs are never dropped")

        // At most the 50 most recent finished jobs.
        let ids = (0..<55).map { _ in jobs.start(kind: "render").id }
        for id in ids { jobs.update(id, AgentJobUpdate(.done)) }
        #expect(jobs.all.filter(\.status.isFinished).count == 50)
        #expect(jobs.job(ids[0]) == nil && jobs.job(ids[4]) == nil && jobs.job(ids[5]) != nil && jobs.job(ids[54]) != nil)
        #expect(jobs.active.map(\.id) == [running.id])
    }

    @Test func followsObservedWork() async {
        let work = JobWork()
        let jobs = registry()
        let job = jobs.start(kind: "render")
        jobs.follow(job.id) { _ in work.state }
        work.state = AgentJobUpdate(.running, progress: 0.5)
        await TestWait.until { jobs.all.first?.status == .running }
        #expect(jobs.all.first?.status == .running && jobs.all.first?.progress == 0.5)
        work.state = AgentJobUpdate(.done, result: ["ok": true])
        #expect(jobs.job(job.id)?.status == .done, "reads refresh even before the observation fires")
        #expect(jobs.job(job.id)?.result == ["ok": true])
    }
}

@MainActor
@Suite struct AgentJobAPITests {
    @Test func jobStartingPostAnswers202() async throws {
        let jobs = registry()
        let r = await api(jobs).handle(request("POST", "/api/v1/test/render"))
        #expect(r.status == 202)
        #expect(String(decoding: r.serialized().prefix(24), as: UTF8.self).hasPrefix("HTTP/1.1 202 Accepted"))
        let job = try json(r)["job"]
        #expect(job?["id"] == "job-1" && job?["status"] == "queued" && job?["progress"] == 0 && job?["kind"] == "render")
        // Quick operations still answer 200.
        #expect(await api(jobs).handle(request("POST", "/api/v1/canvas/notes", body: #"{"text":"x"}"#)).status == 200)
    }

    @Test func getAnswersTheJobAndUnknownIdsAre404() async throws {
        let jobs = registry()
        let id = try #require(try json(await api(jobs).handle(request("POST", "/api/v1/test/render")))["job"]?["id"]?.stringValue)
        jobs.update(id, AgentJobUpdate(.running, progress: 0.25))
        let r = await api(jobs).handle(request("GET", "/api/v1/jobs/\(id)"))
        #expect(r.status == 200)
        #expect(try json(r)["job"] == .object(["id": .string(id), "kind": "render", "status": "running", "progress": 0.25]))

        let missing = await api(jobs).handle(request("GET", "/api/v1/jobs/job-nope"))
        #expect(missing.status == 404)
        #expect(try json(missing)["error"]?["code"] == "not_found")
        #expect(await api(jobs).handle(request("DELETE", "/api/v1/jobs/job-nope")).status == 404)
        // Without a registry no job is known either.
        let bare = AgentAPI(port: 9002) { _, _ in .object([:]) }
        #expect(await bare.handle(request("GET", "/api/v1/jobs/job-1")).status == 404)
    }

    @Test func cancel() async throws {
        let jobs = registry()
        let id = try #require(try json(await api(jobs).handle(request("POST", "/api/v1/test/render")))["job"]?["id"]?.stringValue)
        let r = await api(jobs).handle(request("DELETE", "/api/v1/jobs/\(id)"))
        #expect(r.status == 200)
        #expect(try json(r)["job"]?["status"] == "canceled")
        #expect(jobs.job(id)?.status == .cancelled)
        // Cancelling a finished job: 409 with its final state.
        let again = await api(jobs).handle(request("DELETE", "/api/v1/jobs/\(id)"))
        #expect(again.status == 409)
        #expect(try json(again)["error"]?["code"] == "not_available")
        #expect(try json(again)["job"]?["status"] == "canceled")
        // A kind that cannot be cancelled: 409, and the job runs on.
        let fixed = try #require(try json(await api(jobs, cancellable: false).handle(request("POST", "/api/v1/test/render")))["job"]?["id"]?.stringValue)
        #expect(await api(jobs).handle(request("DELETE", "/api/v1/jobs/\(fixed)")).status == 409)
        #expect(jobs.job(fixed)?.status == .queued)
        // DELETE needs the agent header like every change.
        var noHeader = request("DELETE", "/api/v1/jobs/\(fixed)")
        noHeader.headers[AgentSecurity.agentHeader.lowercased()] = nil
        #expect(await api(jobs).handle(noHeader).status == 403)
    }

    @Test func statusListsQueuedAndRunningJobs() async throws {
        let jobs = registry()
        let empty = try json(await api(jobs).handle(request("GET", "/api/v1/status")))
        #expect(empty["jobs"] == .array([]))
        #expect(empty["app"]?["name"] == "Flimmer")
        let a = jobs.start(kind: "image"), b = jobs.start(kind: "video"), c = jobs.start(kind: "image")
        jobs.update(b.id, AgentJobUpdate(.running, progress: 0.5))
        jobs.update(c.id, AgentJobUpdate(.done))
        let status = try json(await api(jobs).handle(request("GET", "/api/v1/status")))
        guard case .array(let listed)? = status["jobs"] else { Issue.record("no jobs"); return }
        #expect(listed.map { $0["id"] } == [.string(a.id), .string(b.id)], "finished jobs are not listed")
        #expect(listed.map { $0["status"] } == ["queued", "running"])
        // …in a batch too.
        let batch = try json(await api(jobs).handle(request("POST", "/api/v1/batch", body: #"{"steps":[{"op":"status.get"}]}"#)))
        guard case .array(let steps)? = batch["results"], case .array(let inBatch)? = steps.first?["result"]?["jobs"] else {
            Issue.record("no jobs in batch"); return
        }
        #expect(inBatch.count == 2)
    }

    /// Pass 8, J1: once a plan's job was done, `status.jobs` was empty and `jobs.get` needed the
    /// id only the sibling had. `jobs.list` answers every job still kept, newest first, the
    /// finished ones with their result; after the retention (or past the most recent 50) none.
    @Test func jobsListAnswersFinishedJobsWithTheirResultNewestFirst() async throws {
        let clock = JobClock(), ids = JobIDs()
        let jobs = AgentJobRegistry(retention: 60 * 60, maxFinished: 3, now: { clock.now }, makeID: { ids.next() })
        let plan = jobs.start(kind: "siblingPlan")
        jobs.update(plan.id, AgentJobUpdate(.done, result: ["created": .array([.object(["clipId": "58f3bc93", "kind": "take"])])]))
        clock.advance(10)
        let running = jobs.start(kind: "image")
        jobs.update(running.id, AgentJobUpdate(.running, progress: 0.5))
        let status = try json(await api(jobs).handle(request("GET", "/api/v1/status")))
        #expect(jobItems(status["jobs"]).map { $0["id"] } == [.string(running.id)], "status still lists only what runs")
        let r = await api(jobs).handle(request("GET", "/api/v1/jobs"))
        #expect(r.status == 200)
        let listed = jobItems(try json(r)["jobs"])
        #expect(listed.map { $0["id"] } == [.string(running.id), .string(plan.id)], "newest first")
        #expect(listed[1]["status"] == "done" && jobItems(listed[1]["result"]?["created"]).first?["clipId"] == "58f3bc93")
        #expect(listed[1]["finishedAt"]?.stringValue != nil && listed[0]["finishedAt"] == nil && listed[0]["createdAt"]?.stringValue != nil)
        // At most the most recent finished ones…
        for _ in 0..<3 { let j = jobs.start(kind: "image"); jobs.update(j.id, AgentJobUpdate(.done)) }
        let afterMore = (jobItems(try json(await api(jobs).handle(request("GET", "/api/v1/jobs")))["jobs"]))
        #expect(!afterMore.contains { $0["id"] == .string(plan.id) }, "past the most recent 3 finished, the oldest is gone")
        // …and for the retention after they finished.
        clock.advance(2 * 60 * 60)
        let later = (jobItems(try json(await api(jobs).handle(request("GET", "/api/v1/jobs")))["jobs"]))
        #expect(later.map { $0["id"] } == [.string(running.id)], "only the running job is left")
    }

    @Test func batchRecordsAJobWithoutWaiting() async throws {
        let jobs = registry()
        let body = #"{"steps":[{"op":"test.render"},{"op":"jobs.get","params":{"id":"job-1"}},{"op":"canvas.addNote","params":{"text":"a"}}]}"#
        let r = await api(jobs).handle(request("POST", "/api/v1/batch", body: body))
        #expect(r.status == 200)
        guard case .array(let results)? = try json(r)["results"] else { Issue.record("no results"); return }
        #expect(results.map { $0["status"] } == [202, 200, 200])
        #expect(results[0]["result"]?["job"]?["status"] == "queued", "the job is recorded as started, not awaited")
        #expect(results[1]["result"]?["job"]?["id"] == "job-1")
        #expect(jobs.job("job-1")?.status == .queued)
    }

    @Test func registryHasTheJobOperations() throws {
        let get = AgentOperations.named("jobs.get"), cancel = AgentOperations.named("jobs.cancel")
        #expect(get?.method == .GET && get?.path == "/api/v1/jobs/{id}" && get?.paid == false)
        #expect(cancel?.method == .DELETE && cancel?.path == "/api/v1/jobs/{id}" && cancel?.paid == false)
        #expect(AgentOperations.all.filter(\.startsJob).map(\.name) == ["project.exportPackage", "project.importPackage", "generate.queue", "audio.applySiblingPlan"])
        #expect(AgentOperations.named("generate.queue")?.json["startsJob"] == true)
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        let jobsSection = guide.range(of: "## Long-running jobs")
        #expect(jobsSection != nil)
        let quickstart = try #require(guide.range(of: "## Quickstart"))
        let jobs = try #require(jobsSection)
        #expect(quickstart.lowerBound < jobs.lowerBound)
        let conventions = try #require(guide.range(of: "## Conventions"))
        #expect(jobs.lowerBound < conventions.lowerBound)
        #expect(guide.contains("| 422 | `unprocessable` |"))
    }
}

@Suite struct AgentUnprocessableTests {
    @Test func encodesTheReasonInsideError() {
        let error = AgentAPIError.unprocessable("nothing_to_change", "Nothing to change.")
        #expect(error.status == 422 && error.code.rawValue == "unprocessable")
        #expect(error.json == .object(["error": .object(["code": "unprocessable", "message": "Nothing to change.", "reason": "nothing_to_change"])]))
        #expect(AgentAPIError(.notFound, "x").json["error"]?["reason"] == nil)
    }

    @Test func passesThroughTheDispatcherAndBatches() async throws {
        let api = AgentAPI(port: 9002) { op, _ in
            if op.name == "canvas.updateNode" { throw AgentAPIError.unprocessable("node_locked", "The node is locked.") }
            return .object([:])
        }
        let r = await api.handle(request("PATCH", "/api/v1/canvas/nodes/n1", body: #"{"x":1}"#))
        #expect(r.status == 422)
        #expect(try json(r)["error"] == .object(["code": "unprocessable", "message": "The node is locked.", "reason": "node_locked"]))
        // In a batch the step fails as step_failed; the cause keeps its reason.
        let batch = await api.handle(request("POST", "/api/v1/batch", body: #"{"steps":[{"op":"canvas.updateNode","params":{"id":"n1","x":1}}]}"#))
        #expect(batch.status == 422)
        let value = try json(batch)
        #expect(value["error"]?["code"] == "step_failed" && value["error"]?["step"] == 0)
        #expect(value["failed"]?["error"]?["reason"] == "node_locked")
    }
}

/// A generation followed as a job: the generation coordinator talks to `StubProtocol` with a fake model,
/// so nothing reaches a real server or a paid service.
@MainActor
@Suite struct AgentGenerationJobTests {
    func make(host: String, accept: Bool = true) -> (GenerationCoordinator, CanvasModel) {
        StubProtocol.setHandler({ request in
            guard accept, request.url!.path == "/api/ai/generate" else { return (400, #"{"error":"Unknown model: fake-model"}"#) }
            return (200, #"{"data":{"generationId":"g1","status":"processing","estimatedCost":0}}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let canvas = CanvasModel()
        return (GenerationCoordinator(api: api, canvas: canvas, events: nil), canvas)
    }

    func image(_ prompt: String) -> ImageGenerationRequest {
        ImageGenerationRequest(prompt: prompt, model: "fake-model", width: 1024, height: 1024, workspaceId: "w")
    }

    /// Waits for `condition`, at most 10 s, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    func until(_ condition: @MainActor () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        if !condition() { Issue.record("until: the condition did not hold within 10 s", sourceLocation: sourceLocation) }
    }

    @Test func followsTheGenerationToDone() async throws {
        let (coordinator, canvas) = make(host: "agent-job-done")
        let jobs = registry()
        let local = await coordinator.generateImage(image("harbour"), anchor: .zero)
        let job = jobs.startGeneration(local, in: coordinator)
        #expect(job.kind == "image" && job.status == .running, "sent to the (stub) server: running")

        coordinator.handle(.generationProgress(id: "g1", progress: 40, message: nil))     // percent
        await until { jobs.all.first?.progress == 0.4 }
        #expect(jobs.job(job.id)?.progress == 0.4)
        coordinator.handle(.generationProgress(id: "g1", progress: 0.6, message: nil))    // fraction
        #expect(jobs.job(job.id)?.progress == 0.6)

        coordinator.handle(.generationCompleted(.init(generationId: "g1", images: [
            .init(url: "/uploads/generated/g1-a.png", width: 1024, height: 1024, seed: nil),
            .init(url: "/uploads/generated/g1-b.png", width: 1024, height: 1024, seed: nil),
        ])))
        await until { jobs.all.first?.status == .done }
        let done = try #require(jobs.job(job.id))
        #expect(done.status == .done && done.progress == 1)
        #expect(done.result?["nodeIds"] == .array(["gen-g1-0", "gen-g1-1"]))
        #expect(done.result?["urls"] == .array(["http://agent-job-done/uploads/generated/g1-a.png", "http://agent-job-done/uploads/generated/g1-b.png"]))
        #expect(done.result?["generationId"] == "g1")
        #expect(canvas.nodesByID["gen-g1-0"] != nil && canvas.nodesByID["gen-g1-1"] != nil)
        // Clearing the strip afterwards does not change the finished job.
        coordinator.dismissFinished()
        #expect(jobs.job(job.id)?.status == .done)
        #expect(jobs.active.isEmpty)
    }

    @Test func aFailedGenerationFailsTheJob() async throws {
        let (coordinator, _) = make(host: "agent-job-failed")
        let jobs = registry()
        let local = await coordinator.generateImage(image("harbour"), anchor: .zero)
        let job = jobs.startGeneration(local, in: coordinator)
        coordinator.handle(.generationFailed(id: "g1", error: "Content policy"))
        let failed = try #require(jobs.job(job.id))
        #expect(failed.status == .failed && failed.error?.code == .internal)
        #expect(failed.error?.message.contains("Content policy") == true)
        // A finished job cannot be cancelled.
        #expect(throws: AgentAPIError.self) { try jobs.cancel(job.id) }
    }

    @Test func aRefusedSubmitIsAFailedJob() async throws {
        let (coordinator, _) = make(host: "agent-job-refused", accept: false)
        let jobs = registry()
        let local = await coordinator.generateImage(image("harbour"), anchor: .zero)
        let job = jobs.startGeneration(local, in: coordinator)
        #expect(job.status == .failed && job.error?.message.contains("Unknown model: fake-model") == true)
    }

    @Test func aQueuedGenerationCanBeCancelledASentOneCannot() async throws {
        let (coordinator, _) = make(host: "agent-job-cancel")
        let jobs = registry()
        coordinator.pauseQueue()
        let waiting = jobs.startGeneration(await coordinator.generateImage(image("wait"), anchor: .zero), in: coordinator)
        #expect(waiting.status == .queued && waiting.progress == 0)
        let cancelled = try jobs.cancel(waiting.id)
        #expect(cancelled.status == .cancelled)
        #expect(coordinator.jobs.isEmpty, "removed from the queue, never sent")

        coordinator.resumeQueue()
        let sent = jobs.startGeneration(await coordinator.generateImage(image("go"), anchor: .zero), in: coordinator)
        #expect(sent.status == .running)
        do { _ = try jobs.cancel(sent.id); Issue.record("cancelled a sent generation") } catch {
            #expect(error.code == .notAvailable && error.extra["job"]?["status"] == "running")
        }
        #expect(jobs.job(sent.id)?.status == .running)
    }

    @Test func removedFromTheStrip() async throws {
        let (coordinator, _) = make(host: "agent-job-removed")
        let jobs = registry()
        coordinator.pauseQueue()
        let queued = jobs.startGeneration(await coordinator.generateImage(image("a"), anchor: .zero), in: coordinator)
        coordinator.dismiss(try #require(coordinator.jobs.first?.id))      // the user removes it
        #expect(jobs.job(queued.id)?.status == .cancelled)

        coordinator.resumeQueue()
        let running = jobs.startGeneration(await coordinator.generateImage(image("b"), anchor: .zero), in: coordinator)
        coordinator.dismiss(try #require(coordinator.jobs.first?.id))
        #expect(jobs.job(running.id)?.status == .failed && jobs.job(running.id)?.error?.code == .notAvailable)
    }

    @Test func mapping() {
        let last = AgentJob(id: "j", kind: "image", status: .running)
        #expect(AgentJobUpdate.generation(nil, last: AgentJob(id: "j", kind: "image")).status == .cancelled)
        #expect(AgentJobUpdate.generation(nil, last: last).status == .failed)
    }

    /// The series' job statuses (the series' shared rules): what Flimmer WRITES to an agent is
    /// `canceled`, American spelling, never `cancelled`.
    @Test func aJobsStatusIsWrittenCanceledWithOneL() throws {
        #expect(AgentJob.Status.allCases.map(\.rawValue) == ["queued", "running", "done", "failed", "canceled"])
        var job = AgentJob(id: "j", kind: "image", status: .cancelled)
        job.progress = 0
        #expect(job.json["status"] == "canceled")
        #expect(AgentJob.Status.cancelled.isFinished)
        // The guide and the operation list say the same word; the old one stands only in Changes.
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", operations: AgentOperations.all)
        let changes = try #require(guide.range(of: "### Changes")), after = try #require(guide.range(of: "## Operations"))
        let outside = String(guide[..<changes.lowerBound]) + String(guide[after.lowerBound...])
        #expect(!outside.contains("cancelled") && !outside.contains("cancelling"), "British spelling outside Changes")
        #expect(outside.contains("`failed` or `canceled`"))
        #expect(guide[changes.lowerBound..<after.lowerBound].contains("**A job's status is `canceled`, not `cancelled`.**"))
        for op in AgentOperations.all { #expect(!op.summary.contains("cancelled"), "\(op.name)") }
    }
}
