import Foundation

/// The quit's question when an open project has canvas changes the server did not take and that
/// could not be kept on this Mac either (the hold `project.quitHold.canvas`; block export): the
/// same way out as the project window's close question (`ProjectCloseGuard`).
///
/// - Before it asks, each such project's journal tries once more to write. A project whose
///   changes are kept on this Mac now is not asked about (the quit loses nothing of it); with
///   nothing else held, Flimmer quits without a question.
/// - Otherwise the question has a third button, **Exportera ändringarna…**, never the default
///   (Return confirms nothing in it; Esc is Avbryt). It writes each such project's canvas and its
///   waiting changes to a file the user picks, one panel after the other, through the project's
///   own `ProjectCloseGuard.exportCanvas`: written and read back whole, or it did not go through.
/// - All went through: what else is held is asked about again, without that button, or Flimmer
///   quits when nothing is. One did not (a cancelled panel, a failed write): the question comes
///   again, with why.
@MainActor
public enum QuitCanvasExport {
    public enum Answer: Sendable, Equatable { case quitAnyway, cancel, export }

    /// The hold a project's window declares while such changes wait (`ProjectScreen`).
    public nonisolated static func holdId(projectId: String) -> String { "canvas.\(projectId)" }

    public nonisolated static var exportTitle: String { ProjectCloseGuard.exportTitle }

    /// The quit's decision when something is held (`QuitPolicy.decide` gave `.ask(held)`).
    /// `guards`: the open projects' questions (`OpenProjectSessions.leaveGuards`). `ask` shows the
    /// question with its message, and Exportera ändringarna… when `export` is not nil. True: quit.
    public static func confirm(_ held: [QuitHold], guards: [ProjectCloseGuard],
                               ask: (_ message: String, _ export: String?) -> Answer) -> Bool {
        var left = held
        var exportable: [(hold: String, closeGuard: ProjectCloseGuard)] = []
        for closeGuard in guards {
            guard let session = closeGuard.session, let projectId = session.canvasExport?.owner.projectId else { continue }
            let hold = holdId(projectId: projectId)
            guard left.contains(where: { $0.id == hold }) else { continue }
            if session.retryKeepingCanvasOnThisMac() {
                left.removeAll { $0.id == hold }
            } else {
                exportable.append((hold, closeGuard))
            }
        }
        var failure: String?
        while !left.isEmpty {
            let message = QuitPolicy.message(left) + (failure.map { "\n\n" + $0 } ?? "")
            switch ask(message, exportable.isEmpty ? nil : exportTitle) {
            case .quitAnyway:
                return true
            case .cancel:
                return false
            case .export:
                failure = nil
                for (hold, closeGuard) in exportable {
                    guard closeGuard.exportCanvas() else {
                        failure = closeGuard.exportFailure
                        break
                    }
                    left.removeAll { $0.id == hold }
                    exportable.removeAll { $0.hold == hold }
                }
            }
        }
        return true
    }
}
