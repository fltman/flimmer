import Foundation

// SEND TO FLIMMER IN THE UNDO HISTORY (the series' Send to Flimmer contract, the series' shared rules).
//
// A plan from a sibling is ONE undo step, named "Begärt av Jämmer" / "Requested by Jämmer"
// after the sibling that sent it. ⌘Z takes away every new clip and track, puts each original's
// mute back as it was just before this plan (one an earlier plan muted stays muted) and puts
// the track settings back; ⇧⌘Z carries the plan out again from the kept files WITH
// THE SAME IDS (on a server with `ServerInfo.redoIds`), so whatever refers to a clip still
// finds it.
//
// The transcripts a sibling sends for the plan's new clips (Jämmer's Send to Flimmer: the plan,
// then one `audio.setTranscript` per take) belong to the same step. The rule, without any
// clock: only the FIRST transcript stored for each clip the plan made joins the plan's step,
// when it comes from the same named sibling and nothing has happened in the undo history since
// the plan's step was registered (no other step, no undo, no redo, no group open). A second
// transcript for the same clip, one for a clip the plan did not make, and one after anything
// else in the history are each a step of their own ("Begärt av Jämmer" too), so one ⌘Z takes
// back exactly one of them. (Pass 9: Jämmer sent the transcripts again, twice, with nothing
// in between in Flimmer's history, and both went into the plan's step.) Undoing the plan
// removes its clips, and with them their transcripts; redoing it puts the clips back and then
// each joined transcript on its clip.
//
// The redo does not need the sibling's files: ⌘Z asks the server to keep each new clip's file
// (`ServerInfo.redoKeepsFiles`, `SiblingPlanEditing.deleteAudioKeepingFile`) and ⇧⌘Z puts the
// clip back from it (`restoreKeptAudio`). The kept files live as long as the redo can happen
// (`KeptForRedo`). A redo that cannot be done says why (`Problem`, `reported`), in the window
// and to the plan's job.

/// Where a plan's step stores the transcripts that came with it. `SiblingPlanServerTranscripts`
/// is the server's; tests use a fake.
public protocol SiblingPlanTranscripts: Sendable {
    func put(_ transcript: AudioTranscript, clipId: String) async throws
}

/// `SiblingPlanTranscripts` on the open project of an `APIClient`.
public struct SiblingPlanServerTranscripts: SiblingPlanTranscripts {
    public let api: APIClient
    public let projectId: String
    public init(api: APIClient, projectId: String) { self.api = api; self.projectId = projectId }

    public func put(_ transcript: AudioTranscript, clipId: String) async throws {
        _ = try await api.putTranscript(.clip(clipId), projectId: projectId, transcript.body(replaceEdited: true))
    }
}

/// One plan in the undo history, with the transcripts that joined it.
@MainActor
public final class SiblingPlanStep {
    public let resolved: SiblingPlanResolved
    /// What the plan made the last time it was carried out (a redo replaces it, same ids).
    public private(set) var applied: SiblingPlanApplied
    /// The step's name in the Edit menu: "Begärt av Jämmer".
    public let name: String
    /// The sibling that sent the plan (`X-Sibling`), "" for a caller that names none.
    public let sibling: String
    /// The transcripts that came with the plan, by the item whose clip they belong to: the
    /// first one per clip (a later one is a step of its own).
    public private(set) var transcripts: [Int: AudioTranscript] = [:]
    /// True from the step's registration until anything else happens in the undo history.
    public private(set) var isLatest = false

    private let editing: any SiblingPlanEditing
    private let store: any SiblingPlanTranscripts
    private let file: @Sendable (String) async -> URL?
    /// After an undo or a redo: the clips it concerned (the app reads the timeline and those
    /// clips' transcripts again).
    private let changed: @MainActor ([String]) async -> Void
    private weak var undoManager: UndoManager?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?
    /// Errors while undoing or redoing (the app logs them).
    public var failed: @MainActor (String, any Error) -> Void = { _, _ in }
    /// What became of the step after ⌘Z or ⇧⌘Z: the app tells the window (a problem) and the
    /// plan's job, which an agent may be reading (`jobs.get`).
    public var reported: @MainActor (Report) -> Void = { _ in }

    /// What `reported` is told.
    public enum Report: Sendable {
        case undone
        case redone
        /// It could not be done, or not all of it (`Problem` says why, for the window and the agent).
        case problem(Problem)
    }

    /// Why an undo or a redo of the plan could not be done.
    public struct Problem: Sendable {
        public enum Kind: String, Sendable { case undo, redo }
        public let kind: Kind
        /// The step's name ("Begärt av Jämmer").
        public let name: String
        public let error: any Error

        public init(kind: Kind, name: String, error: any Error) {
            self.kind = kind
            self.name = name
            // A plan that stopped says why it stopped.
            self.error = (error as? SiblingPlanRun.Stopped)?.cause ?? error
        }

        /// For the window, in the app's language. `describe` words an error this type does not
        /// know (the app's own text for a server's answer).
        public func text(describe: (any Error) -> String) -> String {
            if case SiblingPlanRun.Failure.notKept(let clip, _)? = error as? SiblingPlanRun.Failure {
                return L("siblingPlan.redo.notKept", name, clip)
            }
            // A take group someone changed since: nothing was written, and the step is gone.
            if error.isTakeGroupStale { return L("takeGroups.stale", name) }
            return kind == .redo ? L("siblingPlan.redo.failed", name, describe(error)) : L("siblingPlan.undo.failed", name, describe(error))
        }

        /// The agent API's code for it: `file_not_kept`, `redo_failed` or `undo_failed`.
        public var reason: String {
            if case SiblingPlanRun.Failure.notKept? = error as? SiblingPlanRun.Failure { return "file_not_kept" }
            if error.isTakeGroupStale { return "stale" }
            return kind == .redo ? "redo_failed" : "undo_failed"
        }

        /// For an agent, in English (the API's language).
        public var agentText: String {
            if error.isTakeGroupStale {
                return kind == .redo
                    ? "The user's redo (⇧⌘Z) of the plan was not done: a take group of the plan was changed in Flimmer since, so nothing was put back and the step left the user's history."
                    : "The user's undo (⌘Z) of the plan was not done: a take group of the plan was changed in Flimmer since, so nothing was written and the step left the user's history."
            }
            let what = kind == .redo ? "The user's redo (⇧⌘Z) of the plan could not be done, and nothing was put back"
                                     : "The user's undo (⌘Z) of the plan could not take everything back"
            return "\(what): \(error.localizedDescription)"
        }
    }

    /// The files the server kept for this step's redo when ⌘Z took the plan's clips away
    /// (`SiblingPlanApplied.takeBack`). It lives as long as the redo does: the undo manager
    /// holds it in the redo's closure, and when it lets the redo go without doing it (a new
    /// step after the undo, the history cleared, the step forgotten as the project closes, the
    /// step falling out of the history, the window closing) the server is told to delete them.
    final class KeptForRedo: @unchecked Sendable {
        var ids: Set<String> = []
        /// The redo ran: it took the files (or let them go itself).
        var taken = false
        private let release: @Sendable ([String]) -> Void
        init(release: @escaping @Sendable ([String]) -> Void) { self.release = release }
        deinit { if !taken, !ids.isEmpty { release(ids.sorted()) } }
    }

    public init(resolved: SiblingPlanResolved, applied: SiblingPlanApplied, editing: any SiblingPlanEditing,
                transcripts: any SiblingPlanTranscripts, sibling: String, name: String,
                file: @escaping @Sendable (String) async -> URL?, changed: @escaping @MainActor ([String]) async -> Void = { _ in }) {
        self.resolved = resolved
        self.applied = applied
        self.editing = editing
        self.store = transcripts
        self.sibling = sibling
        self.name = name
        self.file = file
        self.changed = changed
    }

    /// Registers the plan as one undo step of its own, and from then on watches the history
    /// for anything that comes after it.
    public func register(on undoManager: UndoManager) {
        self.undoManager = undoManager
        registerUndo(on: undoManager)
        let center = NotificationCenter.default
        let names: [Notification.Name] = [.NSUndoManagerDidOpenUndoGroup, .NSUndoManagerDidCloseUndoGroup,
                                          .NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange,
                                          .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
        observers = names.map { name in
            // Posted on the thread the undo manager is used on (`queue: nil`): to the main actor
            // through the hop, never `assumeIsolated`, which traps off the main thread.
            center.addObserver(forName: name, object: undoManager, queue: nil) { [weak self] _ in
                MainActorHop.run { self?.isLatest = false }
            }
        }
        isLatest = true
    }

    /// Whether a transcript stored for `clipId`, asked for by `sibling`, is part of this plan:
    /// it is when the clip is one the plan made and has no transcript in the step yet (only the
    /// first per clip joins), the same named sibling sent both, and nothing has happened in the
    /// undo history since the plan (`isLatest`, no group open, the plan's step on top). Then it
    /// is kept with the step (a redo stores it again) and true is the answer; otherwise the
    /// caller makes it a step of its own.
    public func join(_ transcript: AudioTranscript, clipId: String, sibling: String) -> Bool {
        guard isLatest, !self.sibling.isEmpty, sibling == self.sibling,
              let manager = undoManager, manager.groupingLevel == 0, !manager.isUndoing, !manager.isRedoing,
              manager.canUndo, manager.undoActionName == name,
              let made = applied.created.first(where: { $0.clip.id == clipId }),
              transcripts[made.item] == nil else { return false }
        transcripts[made.item] = transcript
        return true
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// The clips the plan made, as they are now.
    public var clipIds: [String] { applied.created.map(\.clip.id) }

    /// Waits for an undo or redo that is still running (tests, and the next undo or redo).
    public func settled() async { await pending?.value }

    private func registerUndo(on undoManager: UndoManager) {
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: self) { step in MainActor.assumeIsolated { step.undo() } }
            undoManager.setActionName(name)
        }
    }

    private func registerRedo(on undoManager: UndoManager, kept: KeptForRedo) {
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: self) { step in MainActor.assumeIsolated { step.redo(kept) } }
            undoManager.setActionName(name)
        }
    }

    /// Takes the step out of the undo history (the project closes): a redo it still had lets
    /// the server delete the files kept for it.
    public func forget() {
        undoManager?.removeAllActions(withTarget: self)
        UndoMenu.stepRegistered()
    }

    /// ⌘Z: every new clip (and with it its transcript) and track goes, each original's mute
    /// is as it was before the plan, the tracks are as before. The server keeps the clips'
    /// files for the redo (`ServerInfo.redoKeepsFiles`), so ⇧⌘Z does not depend on the
    /// sibling's uploads, which it may delete at once (pass 9, error B).
    private func undo() {
        isLatest = false
        let kept = KeptForRedo(release: { [editing] ids in Task { await editing.discardKeptAudio(ids) } })
        if let undoManager { registerRedo(on: undoManager, kept: kept) }
        let previous = pending
        pending = Task { [self, weak kept] in
            await previous?.value
            let ids = clipIds
            let outcome = await applied.takeBack(editing, keepingFiles: true, stopOnStale: true)
            if outcome.stale, let error = outcome.error {
                // A take group changed since the plan: nothing was written; the step leaves the
                // history (its redo, registered above, with it) and the window says why.
                kept?.taken = true
                undoManager?.removeAllActions(withTarget: self)
                UndoMenu.stepRegistered()
                reported(.problem(Problem(kind: .undo, name: name, error: error)))
                await changed(ids)
                return
            }
            // The redo already gone (a new step came at once): nothing will use the files.
            if let kept { kept.ids = outcome.kept } else if !outcome.kept.isEmpty { await editing.discardKeptAudio(outcome.kept.sorted()) }
            if let error = outcome.error {
                failed("undoing a sibling plan", error)
                reported(.problem(Problem(kind: .undo, name: name, error: error)))
            } else {
                reported(.undone)
            }
            await changed(ids)
        }
    }

    /// ⇧⌘Z: the plan again, from the files the server kept (else the sibling's uploads), with
    /// the ids it had; then the transcripts that came with it, each on its clip. When it cannot
    /// be done nothing is put back, the step leaves the history (there is nothing for ⌘Z to
    /// take back), and the window and the agent are told why.
    private func redo(_ kept: KeptForRedo) {
        kept.taken = true
        isLatest = false
        if let undoManager { registerUndo(on: undoManager) }
        let previous = pending
        pending = Task { [self] in
            await previous?.value
            let files = kept.ids
            do {
                applied = try await SiblingPlanRun.apply(resolved, editing: editing, file: file, again: applied, kept: files)
                for (item, transcript) in transcripts.sorted(by: { $0.key < $1.key }) {
                    guard let clip = applied.created.first(where: { $0.item == item })?.clip else { continue }
                    do { try await store.put(transcript, clipId: clip.id) } catch { failed("storing a transcript again", error) }
                }
                reported(.redone)
            } catch {
                failed("redoing a sibling plan", error)
                // What the server still keeps for it is of no use now.
                if !files.isEmpty { await editing.discardKeptAudio(files.sorted()) }
                undoManager?.removeAllActions(withTarget: self)
                UndoMenu.stepRegistered()
                // What the redo made and could not take back again is an undo step of its own.
                if let left = (error as? SiblingPlanRun.Stopped)?.left, !left.isEmpty, let undoManager {
                    SiblingPlanLeftovers(left: left, editing: editing, name: name, changed: changed).register(on: undoManager)
                }
                reported(.problem(Problem(kind: .redo, name: name, error: error)))
            }
            await changed(clipIds)
        }
    }
}

/// What a plan that stopped (canceled or failed: `SiblingPlanRun.Stopped`) made and could not
/// take back: one undo step of its own, under the plan's name ("Begärt av Jämmer"), so that
/// nothing a plan made is ever on the timeline without a step that ⌘Z takes away (pass 10,
/// error C). ⌘Z takes it back the way the plan's own ⌘Z does (`SiblingPlanApplied.takeBack`,
/// the files not kept: there is no redo); what still cannot be taken back stays one step. The
/// undo manager keeps the step (its closure holds it).
@MainActor
public final class SiblingPlanLeftovers {
    /// What is still there.
    public private(set) var left: SiblingPlanApplied
    public let name: String
    private let editing: any SiblingPlanEditing
    private let changed: @MainActor ([String]) async -> Void
    private weak var undoManager: UndoManager?
    private var pending: Task<Void, Never>?
    /// After ⌘Z: what could still not be taken back (empty when all of it went).
    public var undone: @MainActor (SiblingPlanApplied) -> Void = { _ in }

    public init(left: SiblingPlanApplied, editing: any SiblingPlanEditing, name: String,
                changed: @escaping @MainActor ([String]) async -> Void = { _ in }) {
        self.left = left
        self.editing = editing
        self.name = name
        self.changed = changed
    }

    public func register(on undoManager: UndoManager) {
        self.undoManager = undoManager
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: self) { [self] _ in MainActor.assumeIsolated { undo() } }
            undoManager.setActionName(name)
        }
    }

    /// Waits for an undo that is still running (tests).
    public func settled() async { await pending?.value }

    private func undo() {
        let previous = pending
        pending = Task { [self] in
            await previous?.value
            let ids = left.created.map(\.clip.id)
            left = await left.takeBack(editing, keepingFiles: false).left
            // Still something there: ⌘Z can try again.
            if !left.isEmpty, let undoManager { register(on: undoManager) }
            undone(left)
            await changed(ids)
        }
    }
}
