import Foundation
import Observation

/// Whether an imported project is in the project browser's list yet: an
/// import's job is `done` only once it is, so `projects.list` has the new project and
/// `projects.open` opens it at once. Before, the job was done when the server had made the
/// project, and the list was read again later (a counter the browser watched): an agent that
/// opened the project right away got 404.
///
/// The app reads the list again when the import has ended (`begin`) and says when that read is
/// over (`end`), with whether the project is in it. A read that failed, or a list without it, is
/// said in the job's result (`listed: false`), never waited for without end.
@MainActor
@Observable
public final class ImportedProjectListing {
    public enum State: Sendable, Equatable {
        /// The import has not ended yet.
        case notAsked
        /// The list is being read again.
        case reading
        /// The read is over; `listed`: the project is in the list.
        case read(listed: Bool)
    }

    public private(set) var state: State = .notAsked

    public init() {}

    public func begin() { state = .reading }
    public func end(listed: Bool) { state = .read(listed: listed) }

    /// When `transfer` has imported a project: the list is read again (`reload`, which returns
    /// when the read is over), and then `listed` says whether the new project is in it.
    public func follow(_ transfer: ProjectPackageTransfer, reload: @escaping @MainActor () async -> Void,
                       listed: @escaping @MainActor (String) -> Bool) {
        transfer.onFinish = { [weak self] state in
            guard case .imported(let projectId, _, _) = state, let self else { return }
            self.begin()
            // The job (`startPackageTransfer(_:kind:listing:)`) is not done until this has ended.
            Task { @MainActor in
                await reload()
                self.end(listed: listed(projectId))
            }
        }
    }
}

extension AgentJobRegistry {
    /// A job that follows one export or import of a project package (`project.exportPackage`,
    /// `project.importPackage`). Canceling it stops the transfer and the server's job: an import
    /// then leaves no project and no file, an export no file.
    /// `listing`: for an import, the job is done only once the project list has been read again
    /// (`ImportedProjectListing`); its result then has `listed`.
    @discardableResult
    public func startPackageTransfer(_ transfer: ProjectPackageTransfer, kind: String, listing: ImportedProjectListing? = nil) -> AgentJob {
        let job = start(kind: kind) { [weak transfer] in
            guard let transfer, transfer.isRunning else {
                return .notSupported("The package job has already ended.")
            }
            transfer.cancel()
            return .cancelled
        }
        follow(job.id) { [transfer, listing] _ in Self.update(for: transfer.state, overall: transfer.overallFraction, listing: listing?.state) }
        return self.job(job.id) ?? job
    }

    /// The job's state for a transfer's state.
    nonisolated static func update(for state: ProjectPackageTransfer.State, overall: Double?,
                                   listing: ImportedProjectListing.State? = nil) -> AgentJobUpdate {
        switch state {
        case .idle: return AgentJobUpdate(.queued)
        case .running: return AgentJobUpdate(.running, progress: overall ?? 0)
        case .exported(let url, let bytes):
            return AgentJobUpdate(.done, result: ["path": .string(url.path), "size": .number(Double(bytes))])
        case .imported(let projectId, let name, let ignored):
            var result: [String: JSONValue] = ["projectId": .string(projectId), "name": .string(name),
                                               "ignoredFields": .array(ignored.map(JSONValue.string))]
            switch listing {
            case nil: break
            // Made on the server; the list is being read again: not done until it has been.
            case .notAsked, .reading: return AgentJobUpdate(.running, progress: 0.99)
            case .read(let listed): result["listed"] = .bool(listed)
            }
            return AgentJobUpdate(.done, result: result)
        case .failed(_, let failure):
            let words = failure.reason.map { "\(failure.agentMessage) (\($0))" } ?? failure.agentMessage
            return .failed(failure.agentCode, words)
        case .canceled: return AgentJobUpdate(.cancelled)
        }
    }
}
