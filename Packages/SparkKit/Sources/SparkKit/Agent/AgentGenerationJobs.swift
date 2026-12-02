import Foundation

// `generate.queue` as an agent job: the job follows the generation's row in
// `GenerationCoordinator.jobs`, which the event socket (`generation:progress`, `:completed`,
// `:failed`) and its polling fallback keep up to date.

extension AgentJobUpdate {
    /// The agent job state of a generation.
    ///
    /// | Generation (`GenerationCoordinator.Status`) | Job |
    /// |---|---|
    /// | `queued` (waiting for a slot in Flimmer's queue) | `queued`, progress 0 |
    /// | `submitting`, `processing(progress)` | `running`, with the reported progress |
    /// | `completed` | `done`, progress 1, `result` with the canvas node ids and media URLs |
    /// | `failed(message)` | `failed`, error `internal` with the message |
    /// | `canceled(mayHaveBeenCharged)` | `canceled`, `result: {"mayHaveBeenCharged": …}` |
    /// | gone from the strip while queued (the user removed it) | `canceled` |
    /// | gone while running | `failed`, error `not_available` |
    public static func generation(_ job: GenerationCoordinator.Job?, last: AgentJob) -> AgentJobUpdate {
        guard let job else {
            return last.status == .queued
                ? AgentJobUpdate(.cancelled)
                : .failed(.notAvailable, "The generation was removed from Flimmer's generation strip before it finished, so its result will not be placed on the canvas.")
        }
        switch job.status {
        case .queued:
            return AgentJobUpdate(.queued, progress: 0)
        case .submitting:
            return AgentJobUpdate(.running)
        case .processing(let progress, _):
            // Providers report 0…1 or 0…100.
            return AgentJobUpdate(.running, progress: progress.map { $0 > 1 ? $0 / 100 : $0 })
        case .completed:
            var result: [String: JSONValue] = [
                "nodeIds": .array(job.resultNodeIds.map(JSONValue.string)),
                "urls": .array(job.resultURLs.map(JSONValue.string)),
            ]
            if let id = job.generationId { result["generationId"] = .string(id) }
            return AgentJobUpdate(.done, progress: 1, result: result)
        case .failed(let message):
            return .failed(.internal, "The generation failed: \(message)")
        case .canceled(let mayHaveBeenCharged):
            return AgentJobUpdate(.cancelled, result: ["mayHaveBeenCharged": .bool(mayHaveBeenCharged)])
        }
    }
}

extension AgentJobRegistry {
    /// Starts a job that follows the generation `localID` of `coordinator`.
    ///
    /// Cancelling goes the same way as the prompt bar's ✕ (`GenerationCoordinator.cancel`):
    /// one waiting in Flimmer's own queue is removed and never sent; one the server runs is
    /// cancelled there, which asks the AI service to stop where it can, and nothing that comes
    /// after becomes a result. The canceled job's `result.mayHaveBeenCharged` says whether it may
    /// have been charged. A server from before that answers 409 `not_available`.
    @discardableResult
    public func startGeneration(_ localID: GenerationCoordinator.Job.ID, in coordinator: GenerationCoordinator) -> AgentJob {
        let kind = coordinator.jobs.first { $0.id == localID }?.kind == .video ? "video" : "image"
        let job = start(kind: kind, cancel: { [weak coordinator] in
            // Without waiting (`cancel(_:)`): only one still in Flimmer's own queue.
            guard let coordinator, let generation = coordinator.jobs.first(where: { $0.id == localID }) else {
                return .notSupported("The generation is no longer in Flimmer's generation strip.")
            }
            guard generation.status == .queued else {
                return .notSupported("The generation has already been sent to the AI service; it is canceled through Flimmer's server (jobs.cancel).")
            }
            coordinator.dismiss(localID)
            return .cancelled
        }, cancelAsync: { [weak coordinator] in
            guard let coordinator, coordinator.jobs.contains(where: { $0.id == localID }) else {
                return .notSupported("The generation is no longer in Flimmer's generation strip.")
            }
            switch await coordinator.cancel(localID) {
            case .canceled: return .cancelled
            case .finished: return .notSupported("The generation finished before it could be canceled.")
            // Stopped while it was being sent: Flimmer sends the server's cancel as soon as the
            // server has answered with the id; the job's result says the cost.
            case .notYet: return .cancelled
            case .unsupported: return .notSupported("Flimmer's server cannot cancel a generation that it has started (it is older than that). Wait for it to finish; the user can remove the result with ⌘Z or delete it on the canvas.")
            case .failed(let why): return .notSupported("The cancel could not be sent: \(why)")
            }
        })
        follow(job.id) { [weak coordinator] last in
            guard let coordinator else {
                return .failed(.notAvailable, "The project was closed in Flimmer before the generation finished.")
            }
            return .generation(coordinator.jobs.first { $0.id == localID }, last: last)
        }
        return self.job(job.id) ?? job
    }
}
