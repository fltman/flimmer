import Foundation
import Observation

/// A long-running job of the local agent API, the same shape in Glimmer, Flimmer and Jämmer:
/// `{"job":{"id","kind","status","progress","error"?,"result"?}}`.
public struct AgentJob: Sendable, Equatable, Identifiable {
    public enum Status: String, Sendable, CaseIterable {
        case queued, running, done, failed
        /// Written `canceled` in every answer (American spelling, the series' job statuses:
        /// the series' shared rules; it was `cancelled` until 2026-11-17).
        case cancelled = "canceled"

        /// done, failed or cancelled: the job will not change again.
        public var isFinished: Bool { self == .done || self == .failed || self == .cancelled }
    }

    /// Why a job failed: `{code, message}` with the API's error codes.
    public struct Failure: Sendable, Equatable {
        public var code: AgentAPIError.Code
        public var message: String

        public init(_ code: AgentAPIError.Code, _ message: String) {
            self.code = code
            self.message = message
        }
    }

    public var id: String
    /// What the job does, e.g. `image` or `video` for a generation.
    public var kind: String
    public var status: Status
    /// 0…1.
    public var progress: Double
    public var error: Failure?
    public var result: [String: JSONValue]?
    public var createdAt: Date
    /// When the job reached done, failed or cancelled.
    public var finishedAt: Date?

    public init(id: String, kind: String, status: Status = .queued, progress: Double = 0, error: Failure? = nil,
                result: [String: JSONValue]? = nil, createdAt: Date = .now, finishedAt: Date? = nil) {
        self.id = id
        self.kind = kind
        self.status = status
        self.progress = progress
        self.error = error
        self.result = result
        self.createdAt = createdAt
        self.finishedAt = finishedAt
    }

    /// The job object (without the `job` wrapper).
    public var json: JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(id), "kind": .string(kind), "status": .string(status.rawValue), "progress": .number(progress),
        ]
        if let error { object["error"] = .object(["code": .string(error.code.rawValue), "message": .string(error.message)]) }
        if let result { object["result"] = .object(result) }
        return .object(object)
    }

    /// The job object with when it was started and finished (`jobs.list`).
    public var listed: JSONValue {
        guard case .object(var object) = json else { return json }
        let iso = ISO8601DateFormatter()
        object["createdAt"] = .string(iso.string(from: createdAt))
        if let finishedAt { object["finishedAt"] = .string(iso.string(from: finishedAt)) }
        return .object(object)
    }

    /// `{"job": …}`, the body of a 202, of `jobs.get` and of `jobs.cancel`.
    public var response: JSONValue { .object(["job": json]) }
}

/// What the work behind a job reports: its state now.
public struct AgentJobUpdate: Sendable, Equatable {
    public var status: AgentJob.Status
    /// nil keeps the progress the job has.
    public var progress: Double?
    public var error: AgentJob.Failure?
    public var result: [String: JSONValue]?

    public init(_ status: AgentJob.Status, progress: Double? = nil, error: AgentJob.Failure? = nil,
                result: [String: JSONValue]? = nil) {
        self.status = status
        self.progress = progress
        self.error = error
        self.result = result
    }

    public static func failed(_ code: AgentAPIError.Code, _ message: String) -> AgentJobUpdate {
        AgentJobUpdate(.failed, error: .init(code, message))
    }
}

/// The agent API's jobs, in memory, on the main actor like the app state they follow
/// (`AgentController`, `GenerationCoordinator`).
///
/// Queued and running jobs are always kept. Finished ones (done, failed, cancelled) stay
/// retrievable for `retention` (30 minutes), and at most the `maxFinished` (50) most recent.
@MainActor
public final class AgentJobRegistry {
    /// What cancelling the work behind a job did.
    public enum CancelOutcome: Sendable, Equatable {
        case cancelled
        /// The work cannot be stopped (now); the message says why. Answered as 409 `not_available`.
        case notSupported(String)
    }

    public typealias Cancel = @MainActor () -> CancelOutcome
    /// Cancels work that has to ask someone first (a generation the server runs).
    public typealias AsyncCancel = @MainActor () async -> CancelOutcome
    /// Reads the work's state now; given the job as last recorded.
    public typealias Read = @MainActor (AgentJob) -> AgentJobUpdate

    public static let defaultRetention: TimeInterval = 30 * 60
    public static let defaultMaxFinished = 50

    public let retention: TimeInterval
    public let maxFinished: Int

    private struct Entry {
        var job: AgentJob
        var cancel: Cancel?
        var cancelAsync: AsyncCancel?
        var read: Read?
    }

    private var entries: [String: Entry] = [:]
    /// Ids, oldest first.
    private var order: [String] = []
    private let now: @MainActor () -> Date
    private let makeID: @MainActor () -> String

    public init(retention: TimeInterval = defaultRetention, maxFinished: Int = defaultMaxFinished,
                now: @escaping @MainActor () -> Date = { .now },
                makeID: @escaping @MainActor () -> String = { "job-" + UUID().uuidString.lowercased() }) {
        self.retention = retention
        self.maxFinished = maxFinished
        self.now = now
        self.makeID = makeID
    }

    // MARK: Starting and updating

    /// Registers a new queued job. `cancel` stops the work behind it; without one, cancelling
    /// answers 409 `not_available`. `cancelAsync`, when given, is what `cancelWaiting(_:)` uses.
    @discardableResult
    public func start(kind: String, cancel: Cancel? = nil, cancelAsync: AsyncCancel? = nil) -> AgentJob {
        prune()
        let job = AgentJob(id: makeID(), kind: kind, createdAt: now())
        entries[job.id] = Entry(job: job, cancel: cancel, cancelAsync: cancelAsync)
        order.append(job.id)
        return job
    }

    /// Records the work's state. A finished job never changes again; progress stays within
    /// 0…1 and is 1 once done.
    @discardableResult
    public func update(_ id: String, _ update: AgentJobUpdate) -> AgentJob? {
        guard var entry = entries[id] else { return nil }
        guard !entry.job.status.isFinished else { return entry.job }
        entry.job.status = update.status
        if let p = update.progress, p.isFinite { entry.job.progress = min(max(p, 0), 1) }
        if update.status == .done { entry.job.progress = 1 }
        if update.status == .failed {
            entry.job.error = update.error ?? .init(.internal, "The job failed.")
        }
        if let result = update.result { entry.job.result = result }
        if update.status.isFinished {
            entry.job.finishedAt = now()
            entry.cancel = nil
            entry.cancelAsync = nil
            entry.read = nil
        }
        entries[id] = entry
        return entry.job
    }

    /// What became of a job's work afterwards, in its `result` under `key`, also once the job is
    /// finished (its status never changes again): a sibling plan's undo and redo
    /// (`result.history`), which an agent reading `jobs.get` then sees.
    @discardableResult
    public func note(_ id: String, _ key: String, _ value: JSONValue) -> AgentJob? {
        guard var entry = entries[id] else { return nil }
        var result = entry.job.result ?? [:]
        result[key] = value
        entry.job.result = result
        entries[id] = entry
        return entry.job
    }

    /// Keeps the job in step with its work: `read` runs now, whenever what it read changes
    /// (Observation), and before the job is answered, until the job is finished.
    public func follow(_ id: String, read: @escaping Read) {
        guard entries[id] != nil, entries[id]?.job.status.isFinished == false else { return }
        entries[id]?.read = read
        observe(id)
    }

    private func observe(_ id: String) {
        guard let read = entries[id]?.read, let job = entries[id]?.job else { return }
        let update = withObservationTracking {
            read(job)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe(id) }
        }
        self.update(id, update)
    }

    /// Reads the work of an unfinished job once more (in case an observation was missed).
    private func refresh(_ id: String) {
        guard let entry = entries[id], let read = entry.read else { return }
        update(id, read(entry.job))
    }

    // MARK: Answering

    /// The job, or nil when the id is unknown or the job has expired.
    public func job(_ id: String) -> AgentJob? {
        refresh(id)
        prune()
        return entries[id]?.job
    }

    /// Queued and running jobs, oldest first (`status.jobs`).
    public var active: [AgentJob] {
        for id in order { refresh(id) }
        prune()
        return order.compactMap { entries[$0]?.job }.filter { !$0.status.isFinished }
    }

    /// Every retrievable job, newest first (`jobs.list`), unfinished ones read once more.
    public var recent: [AgentJob] {
        for id in order { refresh(id) }
        prune()
        return order.reversed().compactMap { entries[$0]?.job }
    }

    /// Every retrievable job, oldest first.
    public var all: [AgentJob] {
        prune()
        return order.compactMap { entries[$0]?.job }
    }

    /// Cancels a queued or running job. Throws 404 `not_found` for an unknown id, and 409
    /// `not_available` (with the job under `job`) when it has finished or its work cannot be stopped.
    public func cancel(_ id: String) throws(AgentAPIError) -> AgentJob {
        guard let job = job(id) else { throw unknown(id) }
        guard !job.status.isFinished else {
            throw AgentAPIError(.notAvailable, "The job \(id) has already finished (\(job.status.rawValue)); there is nothing to cancel.",
                                extra: ["job": job.json])
        }
        guard let cancel = entries[id]?.cancel else {
            throw AgentAPIError(.notAvailable, "A \(job.kind) job cannot be canceled.", extra: ["job": job.json])
        }
        switch cancel() {
        case .cancelled:
            return update(id, AgentJobUpdate(.cancelled)) ?? job
        case .notSupported(let why):
            throw AgentAPIError(.notAvailable, why, extra: ["job": (entries[id]?.job ?? job).json])
        }
    }

    /// `jobs.cancel`: the work's own `cancelAsync` when it has one (it may wait for a server),
    /// else `cancel(_:)`. The same answers: the job `canceled`, 404, or 409 `not_available` with
    /// the job when it finished first or cannot be stopped.
    public func cancelWaiting(_ id: String) async throws(AgentAPIError) -> AgentJob {
        guard let job = job(id) else { throw unknown(id) }
        guard let work = entries[id]?.cancelAsync else { return try cancel(id) }
        guard !job.status.isFinished else {
            throw AgentAPIError(.notAvailable, "The job \(id) has already finished (\(job.status.rawValue)); there is nothing to cancel.",
                                extra: ["job": job.json])
        }
        let outcome = await work()
        refresh(id)
        let current = entries[id]?.job ?? job
        switch outcome {
        case .cancelled:
            if current.status == .cancelled { return current }
            guard !current.status.isFinished else {
                throw AgentAPIError(.notAvailable, "The job \(id) finished (\(current.status.rawValue)) before it could be canceled.",
                                    extra: ["job": current.json])
            }
            return update(id, AgentJobUpdate(.cancelled)) ?? current
        case .notSupported(let why):
            throw AgentAPIError(.notAvailable, why, extra: ["job": current.json])
        }
    }

    /// 404 for a job id that was never issued or has expired.
    public func unknown(_ id: String) -> AgentAPIError {
        AgentAPIError(.notFound, "No job with id \(id). Finished jobs are kept for \(Int(retention / 60)) minutes, at most the last \(maxFinished); GET /api/v1/jobs lists the ones still kept.")
    }

    // MARK: Retention

    private func prune() {
        let cutoff = now().addingTimeInterval(-retention)
        var finished = 0
        // Newest first, so the most recent finished jobs are the ones kept.
        for id in order.reversed() {
            guard let job = entries[id]?.job, job.status.isFinished else { continue }
            finished += 1
            if finished > maxFinished || (job.finishedAt ?? job.createdAt) < cutoff { entries[id] = nil }
        }
        order.removeAll { entries[$0] == nil }
    }
}
