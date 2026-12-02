import Foundation
import Observation

/// When an open project has loaded everything its window loads before it is usable (block
/// agentready): the one signal an agent waits for, never a single property of it.
///
/// Before, `projects.open` waited only for `ProjectStore.project` to be set, and the store sets
/// it before the shots of its scenes are read (`ProjectStore.load`); the catalogue, the missing
/// media and the journal's replay were loaded beside it (`ProjectSession.run`, `async let`) and
/// not waited for at all. An agent's next step could then see no shots, a 404 for a shot, "no
/// such model" or the canvas from before the replay, and after 10 s the open answered success
/// without saying anything.
///
/// Now every load of `ProjectSession.run` before its save loop goes through `track` (a source
/// test holds that each one does and each `Load` is tracked once), and the agent API waits for
/// `isReady` with `wait(limit:)`: a continuation that `done` resumes, never a poll. At the limit
/// it fails loudly: 409 `not_available`, reason `not_ready`, with `notReady`, the loads that are
/// still going. A load that fails is done too (the session then says why the way it always has,
/// `lastError`, offline): ready means "nothing more is on its way", not "everything worked".
@MainActor
@Observable
public final class SessionReadiness {
    /// What `ProjectSession.run` loads before its save loop starts, in its order.
    public enum Load: String, CaseIterable, Sendable {
        /// The canvas's live connection (`CanvasModel.start`).
        case canvas
        /// The project, its stories, scenes and the shots of every scene (`ProjectStore.load`).
        case structure
        /// The library's entities.
        case library
        /// The prompt bar's model catalogue and keys (`PromptBarModel.load`).
        case catalog
        case notifications
        case teamChat
        case prices
        /// Which originals the server no longer has.
        case missingMedia
        /// The structure remembered for offline use, or shown from it.
        case offlineCache
        /// What waited in the canvas journal on this Mac, sent (`CanvasJournalReplay`).
        case journalReplay
    }

    /// The agent API's longest wait for the loads (from when it begins to wait).
    public nonisolated static let agentLimit: Duration = .seconds(20)

    /// The loads still going.
    public private(set) var pending: Set<Load>
    @ObservationIgnored private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var lastWaiter = 0

    public init(_ loads: Set<Load> = Set(Load.allCases)) { pending = loads }

    /// Nothing more is on its way.
    public var isReady: Bool { pending.isEmpty }

    /// Runs `load` and counts it done when it returns (failed or not).
    @discardableResult
    public func track<T>(_ which: Load, _ load: @MainActor () async -> T) async -> T {
        let value = await load()
        done(which)
        return value
    }

    /// `which` has finished.
    public func done(_ which: Load) {
        guard pending.remove(which) != nil, pending.isEmpty else { return }
        let all = waiters
        waiters = [:]
        for continuation in all.values { continuation.resume() }
    }

    /// Waits until every load is done, at most `limit` (`.zero`: only looks). Throws `notReady`
    /// at the limit, and when the caller is cancelled meanwhile.
    public func wait(limit: Duration = SessionReadiness.agentLimit) async throws(AgentAPIError) {
        guard !isReady else { return }
        if limit > .zero {
            lastWaiter += 1
            let id = lastWaiter
            let limiter = Task { @MainActor [weak self] in
                try? await Task.sleep(for: limit)
                self?.release(id)
            }
            // Nothing suspends between the check above and the continuation: no `done` is missed.
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if isReady { continuation.resume() } else { waiters[id] = continuation }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.release(id) }
            }
            limiter.cancel()
        }
        if !isReady { throw notReady }
    }

    private func release(_ id: Int) {
        waiters.removeValue(forKey: id)?.resume()
    }

    /// 409 `not_available`, reason `not_ready`, with `notReady`: the loads still going, by name.
    public var notReady: AgentAPIError {
        let names = Load.allCases.filter { pending.contains($0) }.map(\.rawValue)
        return AgentAPIError(.notAvailable,
                             "The project is open but has not finished loading (\(names.joined(separator: ", ")) still loading), so nothing was read or changed. Ask again in a moment.",
                             reason: "not_ready", extra: ["notReady": .array(names.map(JSONValue.string))])
    }
}
