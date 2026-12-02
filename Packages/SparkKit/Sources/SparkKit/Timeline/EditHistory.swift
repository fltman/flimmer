import Foundation

/// The server calls of a project's edits, one after another in the order they were made, so a
/// quick ⌘Z right after a drag never overtakes the drag's own save. A project has ONE queue
/// (`ProjectSession.editQueue`), shared by the timeline's history and the shot, shot-length and
/// trash editors: a shot moved from the storyboard and an audio clip moved on the timeline then
/// reach the server in the order they were made, while each history still forgets only its own
/// steps (`EditHistory.clear`).
@MainActor
public final class EditQueue {
    public typealias Work = @MainActor () async -> Void

    private var tail: Task<Void, Never>?
    /// Server calls still queued or running.
    public private(set) var pending = 0

    public init() {}

    /// Runs `work` after everything queued before it.
    public func enqueue(_ work: @escaping Work) {
        let previous = tail
        pending += 1
        tail = Task { @MainActor [weak self] in
            await previous?.value
            await work()
            self?.pending -= 1
        }
    }

    /// Runs `work` after everything queued before it and returns its result, or throws its error,
    /// when it is done: the agent API's shot and scene edits (`AgentShotEdits`, block agentready),
    /// which answer only when their change has landed, in the order it was made.
    public func run<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            enqueue {
                do { continuation.resume(returning: try await work()) } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Waits until every queued call has finished.
    public func idle() async {
        while let current = tail {
            await current.value
            if tail == current { return }
        }
    }
}

/// Undo and redo for edits that are saved on the server (the timeline, shots). Every edit is
/// one step on the `UndoManager` it is given, so ⌘Z / ⇧⌘Z in the Edit menu undo and redo it, and
/// the server calls run through `queue` (`EditQueue`), one after another in the order they were
/// made. Histories that share a queue keep their own steps: `clear` forgets only this one's.
@MainActor
public final class EditHistory {
    public typealias Work = @MainActor () async -> Void

    /// Where this history's server calls run (shared with the project's other histories).
    public let queue: EditQueue
    /// Server calls still queued or running, this history's and those of the others on its queue.
    public var pending: Int { queue.pending }

    /// A history with a queue of its own, or on a shared `queue`.
    public init(queue: EditQueue = EditQueue()) { self.queue = queue }

    /// Runs `work` after everything queued before it.
    public func enqueue(_ work: @escaping Work) { queue.enqueue(work) }

    /// Waits until every queued call has finished.
    public func idle() async { await queue.idle() }

    /// Makes an edit as one undo step named `name`: runs `perform` now, `undo` on ⌘Z and
    /// `perform` again on redo. Without an undo manager the edit is still made.
    public func perform(_ name: String, undoManager: UndoManager?, perform: @escaping Work, undo: @escaping Work) {
        enqueue(perform)
        if let undoManager { register(name, on: undoManager, back: undo, forth: perform) }
    }

    /// Makes an edit the server may refuse: runs `perform` in the queue and only when it
    /// returns true (the change was made) records it as one undo step named `name`, so a
    /// refused edit leaves no empty step. ⌘Z runs `undo`; redo runs `perform` again.
    public func attempt(_ name: String, undoManager: UndoManager?, perform: @escaping @MainActor () async -> Bool,
                        undo: @escaping Work) {
        enqueue { [weak self] in
            guard await perform(), let self, let undoManager else { return }
            self.register(name, on: undoManager, back: undo, forth: { _ = await perform() })
        }
    }

    /// Work that reports whether it was done. False: it could not be done because the thing
    /// changed since (a take group someone else changed: 409 `stale`), nothing was written, and
    /// the step leaves the history (decision 2026-11-19, 9). The work says why itself.
    public typealias CheckedWork = @MainActor () async -> Bool

    /// An edit the server may refuse, with an undo and a redo it may refuse too: `perform` runs
    /// in the queue, and only when it was done is it recorded as one undo step named `name`.
    /// When ⌘Z or ⇧⌘Z cannot be done, the step leaves the history (its other half with it).
    public func attemptChecked(_ name: String, undoManager: UndoManager?, perform: @escaping CheckedWork, undo: @escaping CheckedWork) {
        enqueue { [weak self] in
            guard await perform(), let self, let undoManager else { return }
            let token = Step()
            self.steps.append(token)
            self.registerChecked(name, on: undoManager, token: token, back: undo, forth: perform)
        }
    }

    /// One checked step's own target, so that it alone can leave the history (UndoManager does
    /// not retain its targets: `steps` does).
    final class Step {}
    private var steps: [Step] = []

    private func registerChecked(_ name: String, on undoManager: UndoManager, token: Step, back: @escaping CheckedWork, forth: @escaping CheckedWork) {
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: token) { [weak self] token in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Registering while undoing records the redo (and while redoing, the undo).
                    self.registerChecked(name, on: undoManager, token: token, back: forth, forth: back)
                    self.enqueue { [weak self] in
                        guard !(await back()) else { return }
                        undoManager.removeAllActions(withTarget: token)
                        self?.steps.removeAll { $0 === token }
                        UndoMenu.stepRegistered()
                    }
                }
            }
            undoManager.setActionName(name)
        }
    }

    /// Records a step whose change has already been made (for example while dragging).
    public func record(_ name: String, undoManager: UndoManager?, undo: @escaping Work, redo: @escaping Work) {
        if let undoManager { register(name, on: undoManager, back: undo, forth: redo) }
    }

    /// Forgets this history's steps (when the timeline closes, so ⌘Z elsewhere never edits it).
    public func clear(_ undoManager: UndoManager?) {
        undoManager?.removeAllActions(withTarget: self)
        for step in steps { undoManager?.removeAllActions(withTarget: step) }
        steps = []
    }

    /// Each edit is a step of its own (`UndoManager.separateStep`): many are recorded after a
    /// server call returns, outside any event, and must not join whatever else was registered
    /// meanwhile. While undoing or redoing it is the opposite step the manager is building.
    private func register(_ name: String, on undoManager: UndoManager, back: @escaping Work, forth: @escaping Work) {
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: self) { history in
                MainActor.assumeIsolated {
                    history.enqueue(back)
                    // Registering while undoing records the redo (and while redoing, the undo).
                    history.register(name, on: undoManager, back: forth, forth: back)
                }
            }
            undoManager.setActionName(name)
        }
    }
}

/// A value that changes while an edit is undone and redone, such as the id of an audio clip
/// that is uploaded again on redo.
public final class EditRef<Value>: @unchecked Sendable {
    public var value: Value
    public init(_ value: Value) { self.value = value }
}
