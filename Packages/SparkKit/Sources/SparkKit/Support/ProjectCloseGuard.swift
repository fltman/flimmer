import Foundation
import Observation

/// What an open project checks before it is closed under the user: canvas changes
/// the server has not taken are sent first, and nothing that ends the project goes on unasked
/// while they are not on the server. Now they are kept on this Mac as well (the
/// project's `CanvasJournal`) and sent when the project opens again, which the question says. Every way
/// that ends a project the user is working in goes through here: the window's close (⌘W, the red
/// button: `ProjectWindowCloser`), another project or the start page in the sidebar, and every
/// other switch of project (`ProjectSelectionGate`), another workspace, an invite that opens its
/// workspace, signing out (`SignOutFlow`, before its drafts' question) and a switch between Work
/// on This Mac and a server (`AppSession.switchMode`, after its paid-jobs question).
///
/// - Nothing unsaved: it goes on at once, as before.
/// - Changes not sent yet, or a save on its way: they are saved now, waited for at most
///   `QuitCleanup.saveCanvasesWithin` (the quit's own limit). Saved: it goes on, with no question.
/// - Still not saved (the server refused, did not answer in time, or cannot be reached): the
///   question "Ändringarna kunde inte sparas", as the quit's:
///   **Försök igen** (the default: it saves, costs nothing and destroys nothing) saves once more
///   and goes on when that goes through, and asks again when it does not; **Avbryt** (Esc) stays
///   in the project with its changes; **Stäng ändå** (destructive) goes on: the changes stay in
///   the journal on this Mac and are sent when the project opens again, which the
///   message says (`projectClose.messageKept`); without a journal (no user id, or it could not be
///   written) they are lost, as the old message says.
/// - Block export: before the question the journal tries once more to write (a write that goes
///   through now gives the "kept" text). When it still could not, the question has a fourth
///   button, **Exportera ändringarna…** (never the default): the canvas and its waiting changes
///   go to a file the user picks (`CanvasJournalRescue.export`), and only when that file has been
///   written and read back whole does it go on. A cancelled panel or a failed export leaves the
///   question, with why.
///
/// A project the server no longer has (trashed, deleted, the user removed) has nothing to save
/// to: `hasUnsavedCanvas` is false for it, so it is never waited for or asked about; its own
/// notice says what was not saved (`ProjectTrashedNotice`).
@MainActor
@Observable
public final class ProjectCloseGuard {
    public enum Answer: Sendable, Equatable { case retry, cancel, closeAnyway, export }

    /// Return: Försök igen. It is the default without being the cancel button, the one
    /// exception beside "Spara ändringarna?" in ReturnNeverConfirmsTests.
    public nonisolated static let defaultAnswer = Answer.retry
    /// Esc: Avbryt.
    public nonisolated static let escapeAnswer = Answer.cancel
    /// The question's id, for its buttons' accessibility identifiers (`<id>.retry`, `.cancel`,
    /// `.closeAnyway`, `.export`).
    public nonisolated static let questionId = "project.unsavedClose"

    /// The open project (held weakly: the guard never keeps a window's session alive).
    @ObservationIgnored public weak var session: (any QuitSaving)?
    @ObservationIgnored public var projectName: String
    /// Brings the project's window forward when the question comes (set by the window's hook):
    /// a sign-out or a switch of mode asked for in another window shows it where it is.
    @ObservationIgnored public var present: (@MainActor () -> Void)?
    /// The question is showing.
    public private(set) var asking = false
    /// It waits for a save before it goes on or asks.
    public private(set) var saving = false
    /// The question has Exportera ändringarna…: the changes are not kept on this
    /// Mac (the journal could not be written, also when it tried once more just before), and
    /// there is something to export. Set when the question comes.
    public private(set) var offersExport = false
    /// Why the last Exportera ändringarna… did not go through, under the question that stays.
    public private(set) var exportFailure: String?
    /// The panel where the user picks the file, given the name it offers (the app's NSSavePanel:
    /// `exportsThroughSavePanel`; a test's own folder). Nil back: the panel was cancelled.
    @ObservationIgnored public var chooseExportFile: (@MainActor (_ suggestedName: String) -> URL?)?
    /// Writes the file and reads it back whole; throws when either did not go through.
    @ObservationIgnored public var writeExport: @MainActor (CanvasJournalOrphan, URL) throws -> Void = { try CanvasJournalRescue.export($0, to: $1) }
    /// An export's error in the user's words (the app's `UserFacingError`).
    @ObservationIgnored public var describe: @MainActor (any Error) -> String = { $0.localizedDescription }
    @ObservationIgnored private let within: TimeInterval
    @ObservationIgnored private var proceed: (@MainActor () -> Void)?
    @ObservationIgnored private var stay: (@MainActor () -> Void)?
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// `within`: how long a save is waited for (tests give a short one).
    public init(projectName: String = "", within: TimeInterval = QuitCleanup.saveCanvasesWithin) {
        self.projectName = projectName
        self.within = within
    }

    /// The project's session (which owns this guard) went away while it asked, its window
    /// with it: as Avbryt, so that whoever waits for the answer (a sign-out, a switch of mode:
    /// `mayLeave`) is told and never hangs.
    isolated deinit {
        stay?()
    }

    /// True while it saves or asks: a second request then does nothing.
    public var isBusy: Bool { asking || saving }

    /// True: go on now (nothing unsaved; `proceed` is NOT run). False: not now; `proceed` runs
    /// when the save has gone through or the user chose Stäng ändå, `stay` after Avbryt (or when
    /// the question went away unanswered). While it saves or asks already, false and neither runs.
    @discardableResult
    public func attempt(_ proceed: @escaping @MainActor () -> Void, stay: (@MainActor () -> Void)? = nil) -> Bool {
        guard !isBusy else { return false }
        guard session?.hasUnsavedCanvas == true else { return true }
        self.proceed = proceed
        self.stay = stay
        saving = true
        // Weakly: the save keeps the guard while it runs, never after (see `deinit`).
        settling = Task { [weak self] in await self?.saveThenProceedOrAsk() }
        return false
    }

    /// As `attempt`, and `proceed` runs now when there is nothing to save.
    public func leave(_ proceed: @escaping @MainActor () -> Void, stay: (@MainActor () -> Void)? = nil) {
        if attempt(proceed, stay: stay) { proceed() }
    }

    /// Waits for what `attempt` or Försök igen started (for tests).
    public func settled() async { await settling?.value }

    /// A button of the question: the question goes at once (so that SwiftUI's own dismissal
    /// right after is not taken for one without an answer), and the answer follows.
    public func choose(_ answer: Answer) {
        asking = false
        settling = Task { await self.answer(answer) }
    }

    /// The question went away without a button (its window closed for a quit, or the project's
    /// view left its window while it asked): as Avbryt.
    public func dismissed() {
        guard asking else { return }
        asking = false
        finishStaying()
    }

    public func answer(_ answer: Answer) async {
        asking = false
        switch answer {
        case .retry:
            saving = true
            await saveThenProceedOrAsk()
        case .cancel:
            finishStaying()
        case .closeAnyway:
            finishProceeding()
        case .export:
            // Only a file written and read back whole lets the project go; otherwise the question stays.
            if exportCanvas() {
                finishProceeding()
            } else {
                asking = true
                present?()
            }
        }
    }

    /// Exportera ändringarna…: the canvas and its waiting changes go to the file the user picks,
    /// which is read back whole. True only then; a cancelled panel or a failure is false (the
    /// failure is said in `exportFailure`). Takes nothing away: the journal stays as it is.
    public func exportCanvas() -> Bool {
        exportFailure = nil
        guard let changes = session?.canvasExport, let chooseExportFile else { return false }
        let name = ExportFileName.file(changes.projectName, ext: "json", fallback: CanvasJournalRescue.exportFallbackName)
        guard let url = chooseExportFile(name) else { return false }
        do {
            try writeExport(changes, url)
            return true
        } catch {
            exportFailure = L("projectClose.exportFailed", describe(error))
            return false
        }
    }

    private func saveThenProceedOrAsk() async {
        saving = true
        // The save runs in a task of its own that nothing cancels (the Stop rule), and is waited
        // for at most the limit: a save that hangs does not hold the user, it asks.
        let saved: Bool
        if let session {
            let answer = await QuitCleanup.answer(within: within) { [weak session] in
                guard let session else { return true }
                return await session.saveBeforeQuit()
            }
            saved = answer == true
        } else {
            saved = true
        }
        saving = false
        if saved, session?.hasUnsavedCanvas != true {
            finishProceeding()
        } else {
            // On this Mac once more before it asks: a write that goes through now
            // says "kept" and offers no export.
            let kept = session?.retryKeepingCanvasOnThisMac() == true
            offersExport = !kept && session?.canvasExport != nil
            exportFailure = nil
            asking = true
            present?()
        }
    }

    private func finishProceeding() {
        let action = proceed
        proceed = nil
        stay = nil
        action?()
    }

    private func finishStaying() {
        let action = stay
        proceed = nil
        stay = nil
        action?()
    }

    // MARK: Several projects, one question at a time

    /// Before something that ends every open project (signing out, a switch of mode): each
    /// project with canvas changes the server has not taken goes through its own question, one
    /// after the other. `then` runs when all may go; `stay` (and nothing more) after an Avbryt.
    public static func leave(_ guards: [ProjectCloseGuard], then: @escaping @MainActor () -> Void,
                             stay: (@MainActor () -> Void)? = nil) {
        guard let first = guards.first else { then(); return }
        let rest = Array(guards.dropFirst())
        // Busy already (a question of its own is showing): nothing goes on until it is answered.
        if first.isBusy { stay?(); return }
        first.leave({ ProjectCloseGuard.leave(rest, then: then, stay: stay) }, stay: stay)
    }

    /// The same, awaited: true when every project may go. The list is read inside (an
    /// autoclosure) and not held while it waits, so that a project whose session goes away while
    /// it asks takes its guard with it, and the guard's `deinit` answers Avbryt: never a hang.
    public static func mayLeave(_ guards: @autoclosure () -> [ProjectCloseGuard]) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            ProjectCloseGuard.leave(guards(), then: { continuation.resume(returning: true) }, stay: { continuation.resume(returning: false) })
        }
    }

    public nonisolated static var title: String { L("projectClose.title") }
    /// `kept`: the changes are in the project's journal on this Mac, so Stäng ändå
    /// loses nothing: they are sent when the project opens again.
    public nonisolated static func message(projectName: String, kept: Bool = false) -> String {
        kept ? L("projectClose.messageKept", projectName) : L("projectClose.message", projectName)
    }
    /// `exported`: the question offers Exportera ändringarna…, and says so.
    public nonisolated static func message(projectName: String, kept: Bool = false, exported: Bool) -> String {
        exported && !kept ? L("projectClose.messageExport", projectName) : message(projectName: projectName, kept: kept)
    }
    public var message: String {
        let text = Self.message(projectName: projectName, kept: session?.keepsCanvasOnThisMac == true, exported: offersExport)
        return exportFailure.map { text + "\n\n" + $0 } ?? text
    }
    public nonisolated static var retryTitle: String { L("projectClose.retry") }
    public nonisolated static var closeAnywayTitle: String { L("projectClose.closeAnyway") }
    public nonisolated static var exportTitle: String { L("projectClose.export") }
}

/// The project a window shows (the sidebar's selection), changed only through the open
/// project's `ProjectCloseGuard`: every switch, from the sidebar, the start page,
/// the palette, a notification, the presence list, a new project, an agent's `projects.open`,
/// goes through `request`. After Avbryt the old project stays and is marked again in the
/// sidebar: `remarks` counts up, and a list bound to the selection reads it too, so it is drawn
/// again with the old project (setting `shown` to the value it has would not tell anyone); while
/// it saves the sidebar keeps the old one marked too.
@MainActor
@Observable
public final class ProjectSelectionGate {
    /// The project shown (nil: the start page).
    public private(set) var shown: String?
    /// How often the old project was marked again (the sidebar redraws on it; also for tests).
    public private(set) var remarks = 0
    /// The guard of the project shown now.
    @ObservationIgnored public weak var openGuard: ProjectCloseGuard?

    public init(_ shown: String? = nil) { self.shown = shown }

    /// Show `id` (nil: the start page), after the open project's question if it must ask.
    public func request(_ id: String?) {
        guard id != shown else { return }
        leave { [weak self] in self?.shown = id }
    }

    /// Something else that ends the open project in this window (another workspace, an invite
    /// that opens its workspace): through the same question. `stay` after Avbryt.
    public func leave(then: @escaping @MainActor () -> Void, stay: (@MainActor () -> Void)? = nil) {
        guard let openGuard else { then(); return }
        if openGuard.attempt(then, stay: { [weak self] in self?.remark(); stay?() }) {
            then()
        } else {
            // Saving or asking: the sidebar keeps the old project marked meanwhile.
            remark()
        }
    }

    /// The project is gone from the server (the trash, deleted, the user removed), or the list it
    /// was in is not this window's any more: nothing to save to, so no wait and no question.
    public func force(_ id: String?) { shown = id }

    /// True while the open project's question is showing (an agent is told, not kept waiting).
    public var isAsking: Bool { openGuard?.asking == true }

    private func remark() { remarks += 1 }
}
