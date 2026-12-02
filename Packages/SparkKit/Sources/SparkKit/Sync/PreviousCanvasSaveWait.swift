import Foundation
import Observation

/// A project opened again waits for the last save of a window that closed.
///
/// Before, a project window could close with its last save still on its way (the close waits at
/// most 8 seconds, then asks or goes on), and the project could be opened again in this run. The
/// new window has a saver of its own and read the server's canvas at once. The old save then came
/// back confirmed and emptied the project's journal (one per project in this process,
/// `CanvasJournals.shared`), after the new window's GET: the new window showed the canvas from
/// before the change, while the server and the collaborators had it.
///
/// Now the project's screen waits, before its GET, for every save that was on its way in the
/// project's journal (`CanvasJournal.savesOnTheirWay`): until each came back, taken or refused.
/// - Taken: the GET has the change.
/// - Refused (or never answered): its entries stay in the journal, and the new window's replay
///   sends them (`CanvasJournalReplay`), as after a quit.
/// - A wait longer than `showAfter` (0.3 s) shows "Väntar på att förra sparningen blir klar…" with
///   Stopp. Stopp opens the project at once, and nothing is thrown away: the journal is replayed
///   as usual, and what the old save brings to the server afterwards is shown in the new window
///   (`afterStop`, `CanvasModel.adoptLanded`), since its GET came before it.
///
/// An agent's `projects.open` waits the same way (`AgentProjectOpening`), and `status.get` says
/// why (`agentStatus`).
@MainActor
@Observable
public final class PreviousCanvasSaveWait {
    public enum Outcome: Sendable, Equatable {
        /// Nothing of the project was on its way: opened at once.
        case nothingOnItsWay
        /// Every save that was on its way came back, taken or refused.
        case landed
        /// Stopp (or the window went away while it waited).
        case stopped
    }

    /// How long a wait goes unseen: a save that comes back in time shows nothing.
    public nonisolated static let showAfter: Duration = .milliseconds(300)

    /// It waits now.
    public private(set) var isWaiting = false
    /// It has waited longer than `showAfter`: the window shows the line and Stopp.
    public private(set) var isShown = false
    /// When the wait began (for the agent's status).
    public private(set) var since: Date?

    @ObservationIgnored private let showAfter: Duration
    @ObservationIgnored private var continuation: CheckedContinuation<Outcome, Never>?
    @ObservationIgnored private var journal: CanvasJournal?
    @ObservationIgnored private var watcher: Int?
    /// The saves this wait is for: those on their way when it began.
    @ObservationIgnored private var waitingFor: Set<Int> = []
    @ObservationIgnored private var stopped = false
    /// What the server took after Stopp, before `afterStop` was given.
    @ObservationIgnored private var lateTaken: [CanvasSaveLanding.Taken] = []
    @ObservationIgnored private var follower: (@MainActor (CanvasSaveLanding.Taken) -> Void)?

    public init(showAfter: Duration = PreviousCanvasSaveWait.showAfter) {
        self.showAfter = showAfter
    }

    /// Waits for the saves on their way in `journal` (the project's live journal in this run,
    /// `CanvasJournals.liveJournal`; nil: none), or until Stopp. Returns at once when nothing is
    /// on its way. Cancelling the caller is as Stopp.
    public func wait(for journal: CanvasJournal?) async -> Outcome {
        guard continuation == nil, let journal, !journal.savesOnTheirWay.isEmpty else { return .nothingOnItsWay }
        // A wait before this one, stopped, may still follow its saves: this one replaces it.
        if let watcher { self.journal?.stopWatching(watcher) }
        watcher = nil
        follower = nil
        lateTaken = []
        self.journal = journal
        waitingFor = journal.savesOnTheirWay
        stopped = false
        isWaiting = true
        since = .now
        watcher = journal.watchLandings { [weak self] landing in self?.landed(landing) }
        let shows = Task { [weak self, showAfter] in
            try? await Task.sleep(for: showAfter)
            guard !Task.isCancelled, let self, self.isWaiting else { return }
            self.isShown = true
        }
        // Nothing suspends between the watcher and the continuation: no landing is missed.
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stop() }
        }
        shows.cancel()
        isWaiting = false
        isShown = false
        since = nil
        return outcome
    }

    /// Stopp: the project opens now. The saves on their way go on (nothing cancels a save, the
    /// Stop rule), and what they bring to the server is handed to `afterStop`.
    public func stop() {
        guard let continuation else { return }
        self.continuation = nil
        stopped = true
        continuation.resume(returning: .stopped)
    }

    /// After Stopp: `action` gets what the server took from the saves this wait was for, those
    /// that came back already and those still to come (the new window shows them,
    /// `CanvasModel.adoptLanded`). Nothing after a wait that ended by itself.
    public func afterStop(_ action: @escaping @MainActor (CanvasSaveLanding.Taken) -> Void) {
        guard stopped else { return }
        let taken = lateTaken
        lateTaken = []
        for each in taken { action(each) }
        if watcher != nil { follower = action }
    }

    /// For `status.get` while it waits (nil otherwise): the project being opened and why it is not
    /// open yet.
    public func agentStatus(projectId: String) -> JSONValue? {
        guard isWaiting else { return nil }
        return .object(["projectId": .string(projectId), "waitingFor": .string("previous_save"),
                        "since": since.map { .string(ISO8601DateFormatter().string(from: $0)) } ?? .null])
    }

    private func landed(_ landing: CanvasSaveLanding) {
        guard waitingFor.remove(landing.save) != nil else { return }
        if stopped, let taken = landing.taken {
            if let follower { follower(taken) } else { lateTaken.append(taken) }
        }
        guard waitingFor.isEmpty else { return }
        if let watcher { journal?.stopWatching(watcher) }
        watcher = nil
        follower = nil
        journal = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: .landed)
        }
    }

    public static var message: String { L("canvasJournal.previousSave.waiting") }
    public static var stopTitle: String { L("canvasJournal.previousSave.stop") }
    public static var stopHelp: String { L("canvasJournal.previousSave.stopHelp") }
}
