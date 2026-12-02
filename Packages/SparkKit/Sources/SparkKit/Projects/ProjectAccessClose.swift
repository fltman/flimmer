import Foundation

/// An open project's side of losing the access (block 403→404): what `ProjectAccessClose` does
/// to it, in the app the `ProjectSession`.
@MainActor
public protocol AccessLosingSession: AnyObject {
    var accessProjectId: String { get }
    var accessProjectName: String { get }
    /// Nothing more is sent: the save loop and the journal's replay stop (`goneFromServer`), and
    /// the window asks no close question for it.
    func markGone()
    /// The canvas and screenplay channels stop, so that nothing connects again.
    func stopChannels() async
    /// The project's canvas journal on this Mac (nil without a user id).
    var accessJournal: CanvasJournal? { get }
    /// Files still being uploaded.
    var uploadsInFlight: Int { get }
    /// The canvas's own count, when there is no journal to count from.
    var canvasUnsavedWithoutJournal: (changed: Int, removed: Int) { get }
    /// What Exportera ändringarna… writes (the journal's entries in memory, on its base).
    var canvasExport: CanvasJournalOrphan? { get }
    /// Screenplay text that was not sent, with the script's name.
    var unsentScreenplay: UnsentScreenplay? { get }
    /// The window's close question, when it shows one (it goes: the notice takes over).
    var leaveGuard: ProjectCloseGuard? { get }
}

/// Screenplay text the server had not confirmed when the project was lost, read from the script
/// journal (so a batch that was on its way and got 404 counts; block script journal): the notice
/// says it, and that it is kept on this Mac when the journal was written, and offers Exportera manuset….
public struct UnsentScreenplay: Sendable, Equatable {
    public var scriptName: String
    public var blocks: [ScreenplayBlock]
    /// In the script journal on this Mac (written, not let go): after Stäng it is offered in the
    /// project list's banner, for Spara som nytt projekt.
    public var keptOnThisMac: Bool
    public init(scriptName: String, blocks: [ScreenplayBlock], keptOnThisMac: Bool = false) {
        self.scriptName = scriptName
        self.blocks = blocks
        self.keptOnThisMac = keptOnThisMac
    }
    /// Exportera manuset… writes it as Fountain.
    public var fountain: String { ScreenplayExport.fountain(blocks, title: scriptName) }
}

/// What the project was closed with when the access went: why, what had not been saved, whether
/// the canvas's changes are kept on this Mac, and the copies the notice exports from.
public struct ProjectAccessLoss: Sendable, Equatable {
    public var projectId: String
    public var projectName: String
    public var reason: ProjectAccess.Reason
    public var unsaved: UnsavedWork
    public var keptOnThisMac: Bool
    /// The canvas as this Mac has it, captured at the close: Exportera ändringarna… works from
    /// it also when the journal could not be written.
    public var rescue: CanvasJournalOrphan?
    public var screenplay: UnsentScreenplay?

    public init(projectId: String, projectName: String, reason: ProjectAccess.Reason, unsaved: UnsavedWork, keptOnThisMac: Bool,
                rescue: CanvasJournalOrphan?, screenplay: UnsentScreenplay?) {
        self.projectId = projectId
        self.projectName = projectName
        self.reason = reason
        self.unsaved = unsaved
        self.keptOnThisMac = keptOnThisMac
        self.rescue = rescue
        self.screenplay = screenplay
    }

    /// The quit's hold on this project (`QuitCanvasExport.holdId`) goes when the changes are kept
    /// on this Mac; otherwise it stays, and the quit exports from `rescue`.
    public var releasesQuitHold: Bool { keptOnThisMac || unsaved.canvasChanged + unsaved.canvasRemoved == 0 }

    public var notice: ProjectTrashedNotice {
        var notice = ProjectTrashedNotice(projectId: projectId, projectName: projectName, why: .init(reason), unsaved: unsaved)
        if case .removed(let name) = reason { notice.byName = name }
        if case .trashed(let name) = reason { notice.byName = name }
        notice.rescue = unsaved.canvasChanged + unsaved.canvasRemoved > 0 ? rescue : nil
        notice.screenplay = screenplay
        return notice
    }

    /// The agent API's `closed` (`noProject`, `status.get`'s `closedProject`).
    public var agentJSON: JSONValue {
        .object([
            "projectId": .string(projectId),
            "name": .string(projectName),
            "reason": .string(reason.agentReason),
            "unsaved": .object([
                "canvasChanged": .number(Double(unsaved.canvasChanged)),
                "canvasRemoved": .number(Double(unsaved.canvasRemoved)),
                "uploads": .number(Double(unsaved.uploads)),
                "screenplay": .bool(unsaved.screenplay != nil),
                // In the script journal on this Mac: offered after the close.
                "screenplayKeptOnThisMac": .bool(unsaved.screenplayKeptOnThisMac),
                "other": .array(unsaved.other.map(JSONValue.string)),
            ]),
            "keptOnThisMac": .bool(keptOnThisMac),
            "exportOffered": .bool(notice.offersExportChanges || notice.offersExportScreenplay),
        ])
    }
}

/// THE CLOSE WHEN THE ACCESS WENT (block 403→404, plan 3.4), on the main thread, in this order:
///  1. `markGone`: no more saves, no replay, no close question.
///  2. The channels stop: nothing connects again. The screenplay's session writes its journal as
/// it stops, so its unsent text is on this Mac before it is counted.
///  3. The journal writes once more (`writeAgain`, block export).
///  4. Saves on their way are waited for (`PreviousCanvasSaveWait`, block reopen): the server
///     answers 404 at once, so the wait is short; one taken before the removal is confirmed in the
///     journal, one refused stays there.
///  5. The unsaved is counted from the journal's waiting entries (so a save that was on its way
///     counts), not from the canvas; plus uploads and unsent screenplay text.
///  6. The canvas is captured for Exportera ändringarna… (works also if the journal could not be
///     written).
/// The caller then shows the notice and closes the window (`WorkflowNavigation.projectAccessLost`).
public enum ProjectAccessClose {
    @MainActor
    public static func close(_ session: AccessLosingSession, reason: ProjectAccess.Reason,
                             wait: PreviousCanvasSaveWait = PreviousCanvasSaveWait()) async -> ProjectAccessLoss {
        session.markGone()
        // The close question goes (as Avbryt): the notice takes over, with Exportera.
        session.leaveGuard?.dismissed()
        await session.stopChannels()
        let journal = session.accessJournal
        _ = journal?.writeAgain()
        _ = await wait.wait(for: journal)
        var changed = 0, removed = 0
        if let journal {
            for entry in journal.pending {
                switch entry.op {
                case .upsert: changed += 1
                case .remove: removed += 1
                }
            }
        } else {
            (changed, removed) = session.canvasUnsavedWithoutJournal
        }
        let kept = journal?.isKeptOnThisMac == true && !(journal?.isEmpty ?? true)
        let screenplay = session.unsentScreenplay
        let unsaved = UnsavedWork(canvasChanged: changed, canvasRemoved: removed, uploads: session.uploadsInFlight,
                                  canvasKeptOnThisMac: kept, screenplay: screenplay?.scriptName,
                                  screenplayKeptOnThisMac: screenplay?.keptOnThisMac ?? false)
        return ProjectAccessLoss(projectId: session.accessProjectId, projectName: session.accessProjectName, reason: reason,
                                 unsaved: unsaved, keptOnThisMac: kept, rescue: session.canvasExport, screenplay: screenplay)
    }
}
