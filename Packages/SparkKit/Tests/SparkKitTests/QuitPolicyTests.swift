import Foundation
import Testing
@testable import SparkKit

/// Quit always works: a sheet never keeps the app running, and only work that would be lost
/// is asked about (Support/QuitPolicy.swift).
@Suite struct QuitPolicyTests {
    private let settings = QuitHold(id: "workspaceSettings.general", summary: "Arbetsytans inställningar har ändringar som inte är sparade.")
    private let upload = QuitHold(id: "upload.p1", summary: "En uppladdning till ”Hamnen” pågår fortfarande.")

    @Test func withNothingHeldItQuitsWhateverSheetsAreOpen() {
        #expect(QuitPolicy.decide(holds: [], openSheets: 0) == .quit(closingSheets: 0))
        // The live pass: the look/moodboard sheet was open, and Quit did nothing.
        #expect(QuitPolicy.decide(holds: [], openSheets: 1) == .quit(closingSheets: 1))
        // A sheet on a sheet (a paid question over a tool sheet), and sheets in two windows.
        #expect(QuitPolicy.decide(holds: [], openSheets: 3) == .quit(closingSheets: 3))
        #expect(QuitPolicy.decide(holds: [], openSheets: -1) == .quit(closingSheets: 0))
    }

    @Test func workThatWouldBeLostIsAskedAboutOnceWithOrWithoutASheet() {
        for sheets in [0, 1, 2] {
            #expect(QuitPolicy.decide(holds: [settings], openSheets: sheets) == .ask([settings]))
            #expect(QuitPolicy.decide(holds: [settings, upload], openSheets: sheets) == .ask([settings, upload]))
        }
        // The same thing declared twice is named once.
        #expect(QuitPolicy.decide(holds: [upload, upload, settings], openSheets: 1) == .ask([upload, settings]))
    }

    /// There is no third answer: every state either quits or asks.
    @Test func itNeverDoesNothing() {
        for holds in [[], [settings], [settings, upload]] {
            for sheets in 0...4 {
                switch QuitPolicy.decide(holds: holds, openSheets: sheets) {
                case .quit(let closing): #expect(holds.isEmpty && closing == sheets)
                case .ask(let asked): #expect(!holds.isEmpty && asked == holds)
                }
            }
        }
    }

    @Test(.swedish) func theQuestionNamesWhatWouldBeLost() {
        #expect(QuitPolicy.question == "Avsluta Flimmer?")
        #expect(QuitPolicy.message([settings]) == "Arbetsytans inställningar har ändringar som inte är sparade.\nDet går förlorat om du avslutar nu.")
        #expect(QuitPolicy.message([settings, upload]).components(separatedBy: "\n") == [settings.summary, upload.summary, "De går förlorade om du avslutar nu."])
        #expect([QuitPolicy.quitAnyway, QuitPolicy.cancel] == [L("quit.anyway"), L("common.cancel")])
    }

    /// The app's side is AppKit and cannot run here: the source is read for the order that
    /// makes the rule hold (ask before anything else; then record the decision and start the
    /// watch BEFORE asking AppKit to terminate, and terminate before any sheet is touched, so
    /// that the confirmed path depends on neither), for the command that replaces the system's
    /// item, and for the delegate asking the same and never twice.
    @Test func theAppQuitsThroughThePolicy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let controller = try String(contentsOf: root.appendingPathComponent("App/Sources/Support/QuitController.swift"), encoding: .utf8)
        let request = try #require(controller.range(of: "static func requestQuit()")).lowerBound
        let body = String(controller[request...])
        let confirm = try #require(body.range(of: "guard !progress.mustDecide || confirm() else { return }")).lowerBound
        let confirmed = try #require(body.range(of: "static func quitConfirmed()")).lowerBound
        let mark = try #require(body.range(of: "markConfirmed()")).lowerBound
        let terminate = try #require(body.range(of: "NSApp.terminate(nil)")).lowerBound
        let end = try #require(body.range(of: "window.endSheet(sheet)")).lowerBound
        #expect(confirm < confirmed && confirmed < mark && mark < terminate && terminate < end)
        // The watch ends the app by itself, and the decision is never taken back.
        #expect(controller.contains("progress.step(elapsed:") && controller.contains("exit(0)"))
        #expect(!controller.contains("decided = false"))
        let should = String(controller[try #require(controller.range(of: "static func shouldTerminate()")).lowerBound...])
        #expect(should.contains("if progress.mustDecide {") && should.contains("progress.reachDelegate()"))
        #expect(controller.contains("QuitPolicy.decide(holds:"))
        #expect(controller.contains("CommandGroup(replacing: .appTermination)") && controller.contains(#".keyboardShortcut("q", modifiers: .command)"#))
        #expect(!controller.contains(".disabled("), "the Quit command is never disabled")
        let app = try String(contentsOf: root.appendingPathComponent("App/Sources/SparkApp.swift"), encoding: .utf8)
        #expect(app.contains("QuitCommand()"))
        #expect(app.contains("guard QuitController.shouldTerminate() else { return .terminateCancel }"))
    }

    // MARK: The confirmed path (live pass: "Avsluta ändå" left the app running)

    @Test func aQuitIsDecidedOnceAndNeverAgain() {
        var progress = QuitProgress()
        #expect(progress.mustDecide)
        // The delegate asked before any decision changes nothing.
        progress.reachDelegate()
        #expect(progress.mustDecide && !progress.delegateReached)
        progress.confirm()
        #expect(!progress.mustDecide)
        // `applicationShouldTerminate` comes after the confirmation: it does not ask again.
        progress.reachDelegate()
        #expect(!progress.mustDecide && progress.delegateReached)
        progress.confirm()
        #expect(!progress.mustDecide)
    }

    @Test func nothingHappensByItselfBeforeTheUserHasChosen() {
        let progress = QuitProgress()
        for elapsed in [0.0, 2, 60, 3600] { #expect(progress.step(elapsed: elapsed) == .wait) }
    }

    /// What the pass saw: confirmed, and AppKit never came to the app delegate (a sheet was
    /// open). The app then ends by itself, without waiting for any sheet.
    @Test func aConfirmedQuitThatAppKitDoesNotCarryOutEndsAnyway() {
        var progress = QuitProgress()
        progress.confirm()
        #expect(progress.step(elapsed: 0) == .wait)
        #expect(progress.step(elapsed: QuitProgress.reachDelegateWithin - 0.1) == .wait)
        #expect(progress.step(elapsed: QuitProgress.reachDelegateWithin) == .finishWithoutAppKit)
        #expect(progress.step(elapsed: 8) == .finishWithoutAppKit)
    }

    /// The delegate was reached and waits for the local helper to stop: that gets its time,
    /// and no more.
    @Test func aTerminationWaitingForTheLocalHelperIsBounded() {
        var progress = QuitProgress()
        progress.confirm()
        progress.reachDelegate()
        #expect(progress.step(elapsed: QuitProgress.reachDelegateWithin) == .wait)
        #expect(progress.step(elapsed: QuitProgress.finishWithin - 0.1) == .wait)
        #expect(progress.step(elapsed: QuitProgress.finishWithin) == .finishWithoutAppKit)
    }
}
