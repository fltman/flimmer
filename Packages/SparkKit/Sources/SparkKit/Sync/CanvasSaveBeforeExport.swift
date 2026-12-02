import Foundation

/// A project package is made from what the server has, so the project's canvas is saved first:
/// on both paths, Arkiv › Exportera projekt… and the agent's
/// `project.exportPackage`.
///
/// Before, a change made on the canvas went to the server with the window's loop about two
/// seconds later (`CanvasSaver`), and the export did not wait for it: a package exported within
/// those two seconds, from the menu or by an agent right after `canvas.*`, did not have the
/// change. Now, before the server is asked to make the package (`ProjectPackageTransfer.export`'s
/// `saveCanvasFirst`), every open window of the project sends what it has pending at once (after
/// a save already on its way, the saver's own rule), and the saves still on their way in the
/// project's journal (a window of it that closed, block reopen) are waited for. No timer.
///
/// A save the server refused for a node (the node points at a file the user cannot
/// reach) is kept on this Mac, not on the server, so a package would silently lack it. The
/// export then does not start, and says which node and what to do (`refused`); changes that could
/// not be sent at all stop it too (`notSaved`). Nothing is exported without them.
public enum CanvasSaveBeforeExport {
    public enum Outcome: Sendable, Equatable {
        /// The server has every change of the canvas.
        case saved
        /// The server refused these nodes; their changes are kept on this Mac only.
        /// `nodeName`: the first node as the window names it.
        case refused(CanvasMediaRefusal, nodeName: String?)
        /// Changes could not be sent; the save's error as the user reads it.
        case notSaved(String)
    }

    /// What stands in a window after its save: the refusal it shows, or changes still unsent.
    @MainActor
    public static func standing(refusal: CanvasMediaRefusal?, nodeName: (String) -> String?, unsent: Bool, saveError: String?) -> Outcome {
        if let refusal { return .refused(refusal, nodeName: nodeName(refusal.firstNodeId)) }
        if unsent { return .notSaved(saveError ?? "") }
        return .saved
    }

    /// Every window in `windows` that shows `projectId` saves now, one after another, and then
    /// the saves on their way in `journal` (the project's live journal: a window of it that
    /// closed) come back. The first window's refusal or failure is the answer.
    /// `wait`: the wait for those saves (a test's, to see it waiting).
    @MainActor
    public static func save(projectId: String, windows: [any CanvasExportSaving], journal: CanvasJournal?,
                            wait: PreviousCanvasSaveWait? = nil) async -> Outcome {
        for window in windows where window.exportProjectId == projectId {
            let outcome = await window.saveBeforeExport()
            if outcome != .saved { return outcome }
        }
        // A closed window's last save: taken or refused, it has come back before the package is made.
        if let journal, !journal.savesOnTheirWay.isEmpty {
            _ = await (wait ?? PreviousCanvasSaveWait()).wait(for: journal)
        }
        return .saved
    }

    /// The open windows of the app (`OpenProjectSessions`) and the project's live journal in this
    /// run (`CanvasJournals.shared`; `owner` nil: none), as `ProjectPackageTransfer.export` takes it.
    @MainActor
    public static func openWindows(of projectId: String, owner: DraftOwner?) -> @MainActor () async -> Outcome {
        {
            let windows = OpenProjectSessions.shared.sessions.compactMap { $0 as? any CanvasExportSaving }
            return await save(projectId: projectId, windows: windows, journal: owner.flatMap { CanvasJournals.shared.liveJournal(for: $0) })
        }
    }
}

/// An open project window, as the export before a package sees it (`CanvasSaveBeforeExport`).
@MainActor
public protocol CanvasExportSaving: AnyObject {
    /// The project its canvas is.
    var exportProjectId: String { get }
    /// Sends what is pending now, after a save on its way, and says what stands afterwards.
    func saveBeforeExport() async -> CanvasSaveBeforeExport.Outcome
}

extension ProjectPackageTransfer {
    /// Why an export did not start because of the canvas (`CanvasSaveBeforeExport`).
    static func failure(_ outcome: CanvasSaveBeforeExport.Outcome) -> Failure? {
        switch outcome {
        case .saved:
            return nil
        case .refused(let refusal, let nodeName):
            let ids = refusal.nodeIds.joined(separator: ", ")
            return Failure(message: L("projectPackage.canvasRefused", nodeName ?? refusal.firstNodeId), agentCode: .notAvailable,
                           agentMessage: "Nothing was exported: the server refused the canvas's change of node \(ids), which points at a file the user cannot reach. The change is kept on this Mac, not on the server, so the package would not have it. Change or remove the file in the node (the window says which, with Välj noden), then export again.",  // i18n:ok: the agent API's own English, quoting the window's Swedish button
                           reason: "canvas_refused")
        case .notSaved(let why):
            return Failure(message: L("projectPackage.canvasNotSaved", why), agentCode: .notAvailable,
                           agentMessage: "Nothing was exported: the canvas's latest changes could not be saved on the server (\(why)), so the package would not have them. Try again when the server answers.",
                           reason: "canvas_not_saved")
        }
    }
}
