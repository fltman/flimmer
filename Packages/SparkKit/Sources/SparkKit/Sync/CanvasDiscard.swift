import Foundation
import Observation

// SLÄNG WAITS FOR A SAVE ALREADY ON ITS WAY.
//
// Släng (the canvas journals' question at sign-out, `SignOutCanvasJournals`) let the journals go
// at once. A save of one of those canvases could still be on its way to the server (the close
// question waits at most 8 s and then goes on), and the saver kept the window's saves that
// waited behind it, its loop and its teardown. The server could then take changes after the user
// had chosen to throw them away, and nothing said so: a silent late write.
//
// Now, at Släng (`CanvasJournals.discardAll`, the only way to it):
// - Not sent yet: never sent. A journal let go by Släng is `discarded`, and its saver sends
//   nothing more (`CanvasSaver.save`, `sendJournal`): the saves that waited for the one on its
//   way, the replay's, the window's loop and its teardown return without a request.
// - Already on its way: it cannot be called back for certain, and Flimmer does not pretend it
//   can. `CanvasDiscardWait` follows every save on its way in those journals, from before they
//   are let go, until each came back, taken or refused, as a project opened again waits for the
//   last save of a window that closed (the journal's `savesOnTheirWay`,
//   `watchLandings`). Past `PreviousCanvasSaveWait.showAfter` (0.3 s) the window says
//   "Väntar på att förra sparningen blir klar…", the same line.
// - Taken: "N ändringar hann sparas innan du slängde" (`CanvasDiscardLanded`), with Visa, which
//   opens the project and selects them (`CanvasDiscardReveal`).
// - Refused (or never answered): nothing was written and nothing is shown, apart from Släng itself.
//
// There is no Stopp here. Stopp could not call the save back either: it would only let the
// sign-out go on while the write could still land, and the notice would then come where Visa
// cannot show it (signed out). The wait ends by itself when the server answers or the request
// times out.
//
// Spara som nytt projekt lets its journal go with `retire`, not `discard`: a save on its way
// there still goes to the old project, as before, and nothing is told.

/// What the server took of the saves that were on their way in one project when the user chose
/// Släng: the notice "N ändringar hann sparas innan du slängde".
public struct CanvasDiscardLanded: Sendable, Equatable {
    public var owner: DraftOwner
    public var projectName: String
    /// The nodes the server took, added or changed, by id in order: Visa selects them.
    public var changed: [String]
    /// The nodes it removed.
    public var removed: [String]

    public init(owner: DraftOwner, projectName: String, changed: [String], removed: [String]) {
        self.owner = owner
        self.projectName = projectName
        self.changed = changed
        self.removed = removed
    }

    /// N, the changes that were saved: one per node.
    public var count: Int { changed.count + removed.count }

    /// "N ändringar hann sparas innan du slängde", for every project together.
    public static func title(_ landed: [CanvasDiscardLanded]) -> String {
        L("canvasJournal.discard.landed.title", count: landed.reduce(0) { $0 + $1.count })
    }
    /// Where they are: the project's name ("den" for one change, "de N ändringarna" for more), or
    /// the number of projects.
    public static func message(_ landed: [CanvasDiscardLanded]) -> String {
        if landed.count == 1, let one = landed.first { return L("canvasJournal.discard.landed.message", count: one.count, one.projectName) }
        return L("canvasJournal.discard.landed.messageProjects", count: landed.count)
    }
    /// The project Visa opens: the one with the most changes saved.
    public static func shown(_ landed: [CanvasDiscardLanded]) -> CanvasDiscardLanded? {
        landed.max { $0.count < $1.count }
    }
    public static var showTitle: String { L("canvasJournal.discard.landed.show") }
    public static var showHelp: String { L("canvasJournal.discard.landed.showHelp") }
    public static var signOutTitle: String { L("canvasJournal.discard.landed.signOut") }
}

/// Släng's saves already on their way, followed until each came back. One per
/// `CanvasJournals` (`discardWait`); `follow` is called only by `CanvasJournals.discardAll`.
@MainActor
@Observable
public final class CanvasDiscardWait {
    /// A save that was on its way at Släng has not come back yet.
    public private(set) var isWaiting = false
    /// It has waited longer than `showAfter`: the window shows the line.
    public private(set) var isShown = false

    @ObservationIgnored private let showAfter: Duration
    /// By journal: the journal, the saves followed, its watcher.
    @ObservationIgnored private var following: [ObjectIdentifier: (journal: CanvasJournal, saves: Set<Int>, watcher: Int)] = [:]
    /// What the server took, by project, until `landed()` hands it out.
    @ObservationIgnored private var taken: [DraftOwner: (name: String, changed: Set<String>, removed: Set<String>)] = [:]
    @ObservationIgnored private var takenOrder: [DraftOwner] = []
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var shows: Task<Void, Never>?

    public init(showAfter: Duration = PreviousCanvasSaveWait.showAfter) {
        self.showAfter = showAfter
    }

    /// Släng, before `journals` are let go: every save on its way in them is followed from now.
    /// Nothing suspends here, so no landing is missed between Släng and the watchers.
    func follow(_ journals: [CanvasJournal]) {
        for journal in journals where !journal.savesOnTheirWay.isEmpty {
            let id = ObjectIdentifier(journal)
            if let known = following[id] {
                following[id] = (journal: journal, saves: known.saves.union(journal.savesOnTheirWay), watcher: known.watcher)
            } else {
                let watcher = journal.watchLandings { [weak self] landing in self?.landed(landing, in: id) }
                following[id] = (journal: journal, saves: journal.savesOnTheirWay, watcher: watcher)
            }
        }
        guard !following.isEmpty, !isWaiting else { return }
        isWaiting = true
        shows = Task { [weak self, showAfter] in
            try? await Task.sleep(for: showAfter)
            guard !Task.isCancelled, let self, self.isWaiting else { return }
            self.isShown = true
        }
    }

    /// What the server took of the saves followed, once every one came back, taken or refused (at
    /// once when none is on its way), by project. Handed out once: empty when nothing was taken.
    public func landed() async -> [CanvasDiscardLanded] {
        if isWaiting { await withCheckedContinuation { waiters.append($0) } }
        let all = takenOrder.compactMap { owner in
            taken[owner].map { CanvasDiscardLanded(owner: owner, projectName: $0.name, changed: $0.changed.sorted(), removed: $0.removed.sorted()) }
        }
        taken = [:]
        takenOrder = []
        return all.filter { $0.count > 0 }
    }

    private func landed(_ landing: CanvasSaveLanding, in id: ObjectIdentifier) {
        guard var followed = following[id], followed.saves.remove(landing.save) != nil else { return }
        let journal = followed.journal
        if let took = landing.taken {
            let owner = journal.owner
            if taken[owner] == nil { takenOrder.append(owner) }
            var project = taken[owner] ?? (name: journal.projectName, changed: [], removed: [])
            project.changed.formUnion(took.upserts.map(\.id))
            project.changed.subtract(took.removals)
            project.removed.formUnion(took.removals)
            project.removed.subtract(took.upserts.map(\.id))
            taken[owner] = project
        }
        if followed.saves.isEmpty {
            journal.stopWatching(followed.watcher)
            following = following.filter { $0.key != id }
        } else {
            following[id] = followed
        }
        guard following.isEmpty else { return }
        shows?.cancel()
        shows = nil
        isWaiting = false
        isShown = false
        let all = waiters
        waiters = []
        for waiter in all { waiter.resume() }
    }
}

/// Visa in "N ändringar hann sparas innan du slängde": the project opens with the
/// nodes the server took selected. Every project window of the user is made again
/// (`reopens`, the browser's detail), since Släng let their journals go: a fresh session reads the
/// server's canvas, keeps a journal again, and saves as before.
@MainActor
@Observable
public final class CanvasDiscardReveal {
    public static let shared = CanvasDiscardReveal()

    public struct Request: Sendable, Equatable {
        public let id = UUID()
        public var owner: DraftOwner
        public var nodes: Set<String>
    }

    /// The project to open, and what to select there; nil once its screen took it.
    public private(set) var request: Request?
    /// Counts up with each Visa: the project screens are made again.
    public private(set) var reopens = 0

    public init() {}

    public func show(_ landed: CanvasDiscardLanded) {
        request = Request(owner: landed.owner, nodes: Set(landed.changed))
        reopens += 1
    }

    /// The project's screen has its canvas: the nodes asked for are selected there (those it has;
    /// a removed one has nothing to select), on the canvas of the first. Once. False when nothing
    /// was asked for this project.
    @discardableResult
    public func take(projectId: String, in canvas: CanvasModel) -> Bool {
        guard let request, request.owner.projectId == projectId else { return false }
        self.request = nil
        let ids = request.nodes.filter { canvas.nodesByID[$0] != nil }
        if let first = ids.min(), let node = canvas.nodesByID[first], node.canvasId != canvas.currentCanvasId {
            canvas.enterCanvas(node.canvasId)
        }
        canvas.selection = ids
        return true
    }
}
