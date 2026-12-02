import AppKit
import SwiftUI
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "quit")

/// Quit always works (SparkKit `QuitPolicy`): with a sheet open the sheet is closed the way it
/// closes (SwiftUI's dismiss, `QuitSheets.swift`) and the app quits the usual way; with work that
/// would be lost the app asks once.
///
/// Why the app has a Quit command of its own: the system's item sends `terminate:` and is
/// validated against the window that has the keyboard, and with a sheet up it did nothing
/// (live pass 2026-11-16, the look/moodboard sheet). This command is a plain button, enabled
/// always: decide, ask if something is held (the sheets are still open, so "Avbryt" leaves
/// everything as it was), and then quit FOR CERTAIN. The confirmed path does not depend on a
/// sheet ending or on AppKit doing its part (SparkKit `QuitProgress`): in a live pass "Avsluta
/// ändå" closed the question and left the app running with the sheet open.
@MainActor
enum QuitController {
    /// Work that quitting would lose, by id, declared by the views it belongs to.
    private(set) static var holds: [String: QuitHold] = [:]
    /// How far a confirmed quit has come. Once confirmed it stays so: nobody is asked twice.
    private(set) static var progress = QuitProgress()
    private static var confirmedAt: Date?
    private static var watch: Timer?
    /// Closes the open sheets, one at a time, before the termination (`QuitSheetCloser`).
    private static var sheetCloser = QuitSheetCloser()
    private static var sheetTimer: Timer?

    /// Everything a termination does before the process ends, in order and once (SparkKit
    /// `QuitCleanup`): the normal termination (`applicationShouldTerminate`) and the last
    /// resort below both run THIS, so the last resort leaves nothing undone that AppKit's way
    /// would have done.
    static let cleanup = QuitCleanup(.init(
        markUploads: {
            // Uploads still going: the project says so when it opens next (`InterruptedUploads`).
            InterruptedUploads().mark(holdIds: Array(holds.keys))
        },
        saveWindowState: {
            for window in NSApp.windows where !window.frameAutosaveName.isEmpty { window.saveFrame(usingName: window.frameAutosaveName) }
        },
        flush: {
            // The project windows' drafts and tool results that wait for a quiet moment.
            ProjectDraftStore.shared.flushAll()
            // The canvas changes the server has not confirmed, on this Mac now.
            CanvasJournals.shared.flushAll()
            UserDefaults.standard.synchronize()
        },
        removeTemporaryFiles: {
            // Uploads a sibling sent and no plan used, and the kept files of plans: not past the
            // run, also when the last resort ends it (it never reaches `applicationWillTerminate`).
            AgentUploads.shared.removeFilesNow()
        },
        saveCanvases: {
            // Every open project's canvas changes, now and with no quiet wait (no window closes
            // at quit).
            // BEFORE the helper stops: in Work on This Mac the save goes to the helper. Each save
            // is a task nobody cancels; the cleanup waits for them at most
            // `QuitCleanup.saveCanvasesWithin`, and what is not saved by then leaves this step
            // pending (the log and the last resort's record say so).
            // Screenplay text first: on this Mac, then the last batches.
            await ScriptJournals.shared.flushAll()
            return await OpenProjectSessions.shared.saveAll()
        },
        stopLocalHelper: {
            // In order: a shutdown request (requests in flight finish, the last backup is
            // taken, the database closes), then SIGTERM, then SIGKILL (`LocalServer.stop`).
            await AppSession.current?.shutdownLocal()
        },
        dropHelperSecret: {
            // The helper's secret lives in its endpoint (gone with `stop`) and in these cookies.
            LocalServerEndpoint.removeMediaCookies()
        }))

    /// Records one use of the last resort: the unified log (a fault, so that it is kept and
    /// seen) and the app's own record in its defaults (`QuitLastResortLog`: a count and the
    /// latest uses, read at the next launch). What was pending is in both.
    private static func recordLastResort(_ reason: QuitLastResort.Reason, pendingBefore: [QuitCleanupStage], replacingLatest: Bool = false) {
        let use = QuitLastResort(at: Date(), reason: reason, elapsed: confirmedAt.map { Date().timeIntervalSince($0) } ?? 0,
                                 pendingBefore: pendingBefore, pendingAtExit: replacingLatest ? cleanup.pending : [],
                                 holds: holds.keys.sorted(), openSheets: openSheets().count)
        let line = QuitLastResortLog().record(use, replacingLatest: replacingLatest)
        log.fault("\(line, privacy: .public)")
    }

    /// At launch: says once (in the log) if the last quit was a last-resort one.
    static func reportLastQuit() {
        if let line = QuitLastResortLog().takeUnreported() { log.error("the previous quit: \(line, privacy: .public)") }
    }

    static func hold(_ hold: QuitHold) { holds[hold.id] = hold }
    static func release(_ id: String) { holds[id] = nil }
    static func isHeld(_ id: String) -> Bool { holds[id] != nil }

    /// Every sheet in the app: the sheets on its windows, and the sheets on those.
    static func openSheets() -> [(window: NSWindow, sheet: NSWindow)] {
        var found: [(NSWindow, NSWindow)] = []
        var visited = Set<ObjectIdentifier>()
        func walk(_ window: NSWindow) {
            guard visited.insert(ObjectIdentifier(window)).inserted, let sheet = window.attachedSheet else { return }
            found.append((window, sheet))
            walk(sheet)
        }
        NSApp.windows.forEach(walk)
        return found
    }

    /// The decision for the app as it is now, asked if it must be. True: quit.
    static func confirm() -> Bool {
        let sheets = openSheets()
        switch QuitPolicy.decide(holds: holds.values.sorted { $0.id < $1.id }, openSheets: sheets.count) {
        case .quit:
            return true
        case .ask(let held):
            // A project's canvas changes not kept on this Mac either: its journal writes once more
            // first, and the question offers Exportera ändringarna… (SparkKit `QuitCanvasExport`).
            return QuitCanvasExport.confirm(held, guards: OpenProjectSessions.shared.leaveGuards) { message, export in
                ask(QuitPolicy.question, message, proceed: QuitPolicy.quitAnyway, export: export)
            }
        }
    }

    /// Leaving Work on This Mac for a server stops the helper (`AppSession.switchMode`): with
    /// paid jobs in flight in it (the hold `LocalPaidJobsHold.id`) it asks first, as quitting
    /// does. True: go on.
    static func confirmStoppingHelper(_ message: String) -> Bool {
        ask(LocalPaidJobsHold.switchTitle, message, proceed: LocalPaidJobsHold.switchAnyway) == .quitAnyway
    }

    /// The one question before work the user has not finished is ended: the quit's, and a switch
    /// of mode that stops the helper. The first button goes on and is destructive; Avbryt is the
    /// second; `export` (Exportera ändringarna…, block export) the third.
    private static func ask(_ title: String, _ message: String, proceed: String, export: String? = nil) -> QuitCanvasExport.Answer {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        // action: sheets.avslutsfraganGaVidare
        alert.addButton(withTitle: proceed)
        // action: chrome.stangUtanAndring
        alert.addButton(withTitle: QuitPolicy.cancel)
        alert.buttons.first?.hasDestructiveAction = true
        // action: sheets.avslutsfraganExporteraAndringarna
        if let export { alert.addButton(withTitle: export) }
        // ⌘Q and then Return must not end an export or a render: no button takes Return (not
        // Exportera ändringarna… either), and Avbryt takes Esc in both languages.
        alert.returnNeverConfirms(cancel: 1)
        // Application-modal: it shows over whatever sheet is open, and no sheet is touched
        // until it is answered.
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .quitAnyway
        case .alertThirdButtonReturn: return .export
        default: return .cancel
        }
    }

    /// The Quit command (Flimmer › Avsluta Flimmer, ⌘Q).
    static func requestQuit() {
        // Something unsaved in Settings: its own question first (Spara / Släng / Avbryt),
        // and after Spara or Släng the quit is asked for again; Avbryt ends it.
        if progress.mustDecide, SettingsWindowCloser.askBeforeQuit(then: { requestQuit() }) { return }
        guard !progress.mustDecide || confirm() else { return }
        quitConfirmed()
    }

    /// The user has chosen to quit: from here the app ends, whatever the sheets and AppKit do.
    static func quitConfirmed() {
        markConfirmed()
        NSApp.terminate(nil)
        // Still here. Either the termination waits for the local helper (the delegate was
        // reached and answers later), or AppKit did not act with a sheet up. Then close the
        // sheets the way they close and terminate again, in a turn of its own so that nothing
        // here depends on it; the watch started in `markConfirmed` ends the app if that does
        // not either.
        guard !progress.delegateReached else { return }
        DispatchQueue.main.async {
            guard !progress.delegateReached else { return }
            closeSheetsThenTerminate()
        }
    }

    /// The open sheets close in order, then the app terminates the usual way (SparkKit
    /// `QuitSheetCloser`): each SwiftUI sheet, the innermost first, through SwiftUI's own
    /// dismiss (`OpenSheetRegistry`, filled by `appSheet`), since `endSheet` does not close a
    /// SwiftUI sheet; what is left after them (an alert or a panel AppKit attached, a SwiftUI
    /// sheet that would not close) is ended with `endSheet`; and then `NSApp.terminate`, which
    /// now reaches `applicationShouldTerminate` and the shared cleanup.
    private static func closeSheetsThenTerminate() {
        guard sheetTimer == nil else { return }
        let registry = OpenSheetRegistry.shared
        progress.closeSheets(registry.order.count)
        log.notice("quit: closing \(registry.order.count) sheet(s) before terminating")
        let start = Date()
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !progress.delegateReached else { stopSheetTimer(); return }
                switch sheetCloser.step(swiftUISheets: registry.order, windowSheets: openSheets().count, now: Date().timeIntervalSince(start)) {
                case .close(let id):
                    registry.close(id)
                case .wait:
                    break
                case .endRemainingSheets:
                    // The innermost sheet first, so that each window is free when its own sheet ends.
                    for (window, sheet) in openSheets().reversed() { window.endSheet(sheet) }
                case .terminate:
                    stopSheetTimer()
                    NSApp.terminate(nil)
                }
            }
        }
        // Common modes: it also runs while a sheet or a modal question has the run loop.
        RunLoop.main.add(timer, forMode: .common)
        sheetTimer = timer
    }

    private static func stopSheetTimer() {
        sheetTimer?.invalidate()
        sheetTimer = nil
    }

    /// Records the decision and starts the watch (before anything that could fail).
    private static func markConfirmed() {
        progress.confirm()
        guard watch == nil else { return }
        let start = Date()
        confirmedAt = start
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard progress.step(elapsed: Date().timeIntervalSince(start)) == .finishWithoutAppKit else { return }
                finishWithoutAppKit()
            }
        }
        // Common modes: the watch also runs while a sheet or a modal question has the run loop.
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
        // And should the main thread never come round again: the same end, from outside it.
        // Nothing can be cleaned up from here (the cleanup is the main thread's); it is recorded.
        let cleanup = cleanup
        DispatchQueue.global().asyncAfter(deadline: .now() + QuitProgress.finishWithin + QuitProgress.cleanupWithin + 5) {
            let use = QuitLastResort(at: Date(), reason: .mainThreadStuck, elapsed: Date().timeIntervalSince(start),
                                     pendingBefore: cleanup.pending, pendingAtExit: cleanup.pending, holds: [], openSheets: 0)
            let line = QuitLastResortLog().record(use)
            log.fault("\(line, privacy: .public)")
            exit(0)   // exit: recorded
        }
    }

    /// The end without AppKit, the last resort. Acceptable only because everything the normal
    /// termination does is done first: the use is recorded with what was pending, the shared
    /// cleanup runs (or the run that the normal termination already started is waited for:
    /// nothing is done twice), and only then the process exits. The cleanup has
    /// `QuitProgress.cleanupWithin` to finish (the helper's own stop is bounded below that);
    /// if it does not, that is recorded too, with what was not done, before the exit.
    private static func finishWithoutAppKit() {
        watch?.invalidate()
        let pending = cleanup.pending
        let reason: QuitLastResort.Reason = progress.delegateReached ? .terminationDidNotFinish : .delegateNotReached
        recordLastResort(reason, pendingBefore: pending)
        let limit = Timer(timeInterval: QuitProgress.cleanupWithin, repeats: false) { _ in
            MainActor.assumeIsolated {
                recordLastResort(.cleanupTimedOut, pendingBefore: pending, replacingLatest: true)
                exit(0)   // exit: recorded
            }
        }
        RunLoop.main.add(limit, forMode: .common)
        Task {
            await cleanup.run()
            limit.invalidate()
            // A step the run could not do (canvas changes that were not saved, or not answered
            // within their limit): the record of this use says so before the exit.
            if !cleanup.isComplete { recordLastResort(reason, pendingBefore: pending, replacingLatest: true) }
            UserDefaults.standard.synchronize()
            exit(0)   // exit: recorded
        }
    }

    /// For `applicationShouldTerminate`: a quit that did not come through the command (the
    /// Dock, logging out, an Apple event) gets the same decision, and a confirmed one is
    /// never asked again.
    static func shouldTerminate() -> Bool {
        if progress.mustDecide {
            // The Settings window's question first, as for the Quit command.
            if SettingsWindowCloser.askBeforeQuit(then: { requestQuit() }) { return false }
            guard confirm() else { return false }
            markConfirmed()
        }
        progress.reachDelegate()
        return true
    }
}

/// Flimmer › Avsluta Flimmer, in place of the system's item.
struct QuitCommand: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appTermination) {
            // action: sheets.avslutaFlimmer
            Button(L("menu.quit")) { QuitController.requestQuit() }
                .keyboardShortcut("q", modifiers: .command)
        }
    }
}

extension View {
    /// While `held` is true, quitting asks first and names this (`QuitPolicy`). For work the
    /// user would lose without having been told: unsaved edits, something still being sent.
    func holdsQuit(_ id: String, _ summary: String, when held: Bool) -> some View {
        onChange(of: held, initial: true) { _, now in
            if now { QuitController.hold(QuitHold(id: id, summary: summary)) } else { QuitController.release(id) }
        }
        .onDisappear { QuitController.release(id) }
    }
}
