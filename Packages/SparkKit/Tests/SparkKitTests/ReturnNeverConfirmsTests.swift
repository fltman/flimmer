import AppKit
import Foundation
import Testing
@testable import SparkKit

/// Return never starts what costs money and
/// never deletes or ends something, and Esc cancels in both languages, also in an NSAlert (where
/// AppKit gives Esc only to a button titled exactly "Cancel"). The checks read App/Sources, so
/// that a new question with a wrong default button fails here until it is fixed.
@MainActor
@Suite struct ReturnNeverConfirmsTests {
    nonisolated static let root = PromptBarPaidConfirmationTests.repo.appendingPathComponent("App/Sources")

    /// Every Swift file under App/Sources, by its path below it, with its lines.
    nonisolated static func files() throws -> [(file: String, lines: [String])] {
        try SourceCorpus.sources(under: "App/Sources").map {
            (String($0.path.dropFirst("App/Sources/".count)), AppSource.defaultKeysSpelledOut($0.text).components(separatedBy: "\n"))
        }
    }

    nonisolated static func isComment(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("//") }

    /// What a default button may never do: pay, confirm a paid question or its notice, delete,
    /// remove, trash, or quit.
    nonisolated static let forbidden = ["paid.ask(", "presenter.confirm(", "sendAfterNotice(", "role: .destructive", ".delete(", "delete(",
                            "remove(", "trash(", "deleteAudio(", "quitConfirmed", "startOver"]

    // MARK: NSAlert

    @Test func anAlertsCancelAnswersEscAndNoButtonAnswersReturn() {
        let alert = NSAlert()
        alert.addButton(withTitle: "Avsluta ändå")
        alert.addButton(withTitle: "Avbryt")
        #expect(alert.buttons[0].keyEquivalent == "\r", "AppKit gives Return to the first button, whatever it does")
        alert.returnNeverConfirms(cancel: 1)
        #expect(alert.buttons[0].keyEquivalent == "", "Avsluta ändå needs a click")
        #expect(alert.buttons[1].keyEquivalent == "\u{1b}", "Avbryt answers Esc, also in Swedish")
        // The quit's third button: Return does not export either.
        let three = NSAlert()
        three.addButton(withTitle: "Avsluta ändå")
        three.addButton(withTitle: "Avbryt")
        three.addButton(withTitle: QuitCanvasExport.exportTitle)
        three.returnNeverConfirms(cancel: 1)
        #expect(three.buttons.map(\.keyEquivalent) == ["", "\u{1b}", ""], "Exportera ändringarna… needs a click")
    }

    /// Every NSAlert in the app (and in SparkKit) is made safe right after its buttons.
    @Test @concurrent nonisolated func everyAlertInTheAppIsMadeSafe() async throws {
        var alerts: [String] = []
        var sources = try Self.files()
        for (path, text) in try SourceCorpus.sources(under: "Packages/SparkKit/Sources/SparkKit") {
            sources.append((URL(fileURLWithPath: path).lastPathComponent, text.components(separatedBy: "\n")))
        }
        for (file, lines) in sources {
            for (i, line) in lines.enumerated() where line.contains("NSAlert()") && !Self.isComment(line) {
                alerts.append(file)
                let after = lines[i..<min(lines.count, i + 14)].joined(separator: "\n")
                #expect(after.contains(".returnNeverConfirms(cancel:"), "\(file):\(i + 1): an NSAlert whose Avbryt has no Esc, or whose first button takes Return")
            }
        }
        #expect(alerts == ["Support/QuitController.swift"], "a new NSAlert: make it safe with returnNeverConfirms and list it here")
        let quit = try HitTargetTests.source("Support/QuitController.swift")
        #expect(quit.contains("alert.addButton(withTitle: QuitPolicy.cancel)\n        alert.buttons.first?.hasDestructiveAction = true"))
        // The quit's question and the switch of mode that stops the helper are the one alert.
        #expect(quit.contains("return QuitCanvasExport.confirm(held, guards: OpenProjectSessions.shared.leaveGuards) { message, export in\n                ask(QuitPolicy.question, message, proceed: QuitPolicy.quitAnyway, export: export)"))
        // Exportera ändringarna… is the third button, added before the keys are set.
        let third = try #require(quit.range(of: "if let export { alert.addButton(withTitle: export) }"))
        let keys = try #require(quit.range(of: "alert.returnNeverConfirms(cancel: 1)"))
        #expect(third.upperBound < keys.lowerBound)
        #expect(quit.contains("ask(LocalPaidJobsHold.switchTitle, message, proceed: LocalPaidJobsHold.switchAnyway)"))
        #expect(quit.contains("alert.returnNeverConfirms(cancel: 1)"), "Avbryt is the second button")
    }

    // MARK: Default buttons in sheets

    /// The reviewed default buttons, per file: a new one fails until it is looked at. None of them
    /// pays or deletes (checked below); the deletion questions' are their Avbryt.
    nonisolated static let defaultButtons: [String: Int] = [
        "Agent/AgentSplash.swift": 1,                      // Stäng
        "AudioTools/RadioPlaySheet.swift": 1,              // Spara in "Spara rollerna i ”…”?" (free, deletes nothing)
        "Creative/HistorySheet.swift": 1,                  // Avbryt in "Återställ projektet …?"
        "Pipeline/ScriptToAnimaticSheet.swift": 2,         // Försök igen (free: no AI model), Klar
        "Production/ProductionScreen.swift": 1,            // Välj (a date)
        "ProductionTools/CommentPinsOverlay.swift": 3,     // Skicka (a comment, free), Avbryt in the delete question, Fortsätt skriva in "Släng kommentaren?"
        "ProductionTools/ExportPresetsSheet.swift": 1,     // Skapa/Spara a preset
        "Projects/ProjectBrowserView.swift": 2,            // OK, the form's Skapa/Spara
        "Projects/ProjectPackageViews.swift": 5,           // Importera, Klar, Öppna, Stäng, Stäng
        "Projects/ProjectScreen.swift": 1,                 // Försök igen in "Ändringarna kunde inte sparas" (fix1b: saves the canvas, free, deletes nothing; Esc is Avbryt)
        "Screenplay/SceneSyncSheet.swift": 1,              // Klar
        "Screenplay/ScriptJournalViews.swift": 1,          // Avbryt in "Släng din text?"; the sheets themselves have none
        "ScreenplayTools/ScriptBranchesPanel.swift": 1,    // Avbryt in the branch question
        "ScreenplayTools/ScriptChatPanel.swift": 1,        // Avbryt in "Rensa …?"
        "Session/InviteLinkViews.swift": 4,                // OK, Klar, Gå med, Logga in och gå med
        "Session/LocalModeViews.swift": 4,                 // Fortsätt, Försök igen, Återställ senaste säkerhetskopia, Avbryt in "Börja om …?"
        "Session/LoginView.swift": 1,                      // Logga in
        "Settings/AppSettingsView.swift": 2,               // Avbryt in "Logga ut?", Spara in "Spara ändringarna i inställningarna?" (deletes nothing)
        "Settings/WorkspaceSettingsSheet.swift": 7,        // Avbryt in four delete questions and in "Stäng utan att kopiera?", Skapa länk, Kopiera
        "Shots/ShotBoardView.swift": 1,                    // Avbryt in the structure delete question
        "Support/ExportPreflightSheet.swift": 1,           // Fortsätt (an export, free)
        "Support/MissingMediaViews.swift": 1,              // Klar
        "Support/PaidActionConfirmation.swift": 2,         // the missing key's Öppna inställningar / OK; NOT the paid button
        "Support/SignOutQuestion.swift": 3,                // Behåll in "Det finns osparade utkast i … projekt." and in "Ändringar på canvasen i … projekt har inte sparats på servern.": keeps them, deletes nothing; Esc too. Visa in "N ändringar hann sparas innan du slängde": opens the project, deletes nothing; Esc is Logga ut
        "Support/SparkTheme.swift": 1,                     // sparkDefaultAction() itself (the default key with the readable fill; block dark)
        "Support/TitledButton.swift": 1,                   // the key itself
        "Support/ToolSheet.swift": 4,                      // the form's Spara (returnConfirms), Avbryt in confirmDelete and confirmDestructive, Spara in "Spara ändringarna?" (free, deletes nothing)
        "Timeline/PackageExportJob.swift": 2,              // Klar, Stäng
        "Timeline/TimelineScreen.swift": 2,                // Klar in the takes chooser, Avbryt in "Ta bort spåret?"
    ]

    @Test @concurrent nonisolated func noDefaultButtonPaysOrDeletes() async throws {
        var found: [String: Int] = [:]
        for (file, lines) in try Self.files() {
            for (i, line) in lines.enumerated() where line.contains(".defaultAction") && !Self.isComment(line) {
                found[file, default: 0] += line.components(separatedBy: ".defaultAction").count - 1
                guard file != "Support/TitledButton.swift" else { continue }
                // The button the key belongs to: back to the nearest Button( or TitledButton( (or the line itself).
                var start = i
                while start > max(0, i - 12), !lines[start].contains("Button(") { start -= 1 }
                let chunk = lines[start...i].joined(separator: "\n")
                for word in Self.forbidden where chunk.contains(word) {
                    Issue.record("\(file):\(i + 1): the default button (Return) runs \(word)")
                }
            }
        }
        #expect(found == Self.defaultButtons, "a default button was added or removed: check that it neither pays nor deletes, and list it")
    }

    /// The paid question and the notice before a text request have no default button: Esc is Avbryt.
    @Test @concurrent nonisolated func thePaidQuestionAndTheNoticeHaveNoDefaultButton() async throws {
        let paid = try HitTargetTests.source("Support/PaidActionConfirmation.swift")
        let confirm = try #require(paid.range(of: "Button(PaidPriceText.button(estimate, verb: action.verb)) {"))
        let button = String(paid[confirm.lowerBound...].prefix(600))
        #expect(!button.contains(".defaultAction"))
        let cancel = try #require(paid.range(of: #"Button(L("common.cancel"), role: .cancel) { presenter.cancel() }"#))
        #expect(paid[cancel.upperBound...].prefix(80).contains(".keyboardShortcut(.cancelAction)"))
        let notice = try HitTargetTests.source("Support/TextNotice.swift")
        #expect(!notice.contains(".defaultAction"))
        #expect(notice.contains(".keyboardShortcut(.cancelAction)"))
    }

    /// A sheet's form button that starts a paid request does not take Return from the sheet's fields.
    @Test @concurrent nonisolated func aFormButtonThatPaysDoesNotTakeReturn() async throws {
        var paying = 0
        for (file, lines) in try Self.files() {
            for (i, line) in lines.enumerated() where line.contains("ToolSheetFormActions(") && !Self.isComment(line) {
                let call = lines[i..<min(lines.count, i + 8)].joined(separator: "\n")
                guard let end = call.range(of: "\n            }") ?? call.range(of: "}\n") else { continue }
                let body = String(call[..<end.upperBound])
                if body.contains("paid.ask(") {
                    paying += 1
                    #expect(body.contains("returnConfirms: false"), "\(file):\(i + 1): Return in the sheet would start a paid request")
                }
            }
        }
        #expect(paying == 1, "the moodboard from a script (LookDevSheet); a new one is checked the same way")
        let sheet = try HitTargetTests.source("Support/ToolSheet.swift")
        #expect(sheet.contains(".keyboardShortcut(returnConfirms ? .defaultAction : nil)"))
    }

    /// In a question that deletes (a destructive button, or one that removes a track), Avbryt is
    /// the default button, and nothing else is.
    @Test @concurrent nonisolated func inADeletionQuestionAvbrytIsTheDefault() async throws {
        var questions = 0
        for (file, lines) in try Self.files() {
            for (i, line) in lines.enumerated() where (line.contains("confirmationDialog(") || line.contains(".alert(")) && !Self.isComment(line)
                && !line.contains("PlaybackMute") {
                var block: [String] = []
                for next in lines[i..<min(lines.count, i + 18)] {
                    if next.contains("} message:") { break }
                    block.append(next)
                }
                let text = block.joined(separator: "\n")
                guard text.contains("role: .destructive") || line.contains(".delete.title") else { continue }
                questions += 1
                let defaults = block.indices.filter { block[$0].contains(".keyboardShortcut(.defaultAction)") }
                #expect(defaults.count == 1, "\(file):\(i + 1): a deletion question needs Avbryt as its one default button")
                if let d = defaults.first {
                    var start = d
                    while start > 0, !block[start].contains("Button(") { start -= 1 }
                    // One exception, the Mac's own: "Spara ändringarna?" before an unsaved sheet
                    // closes has Spara as its default (it costs nothing and deletes nothing; Släng
                    // is never the default and Esc is Avbryt). The animatic; and the
                    // Settings window before it closes or Flimmer quits ("settings.unsaved.save").
                    // And one more of the same kind: "Ändringarna kunde inte sparas"
                    // before a project window closes with canvas changes the server did not take
                    // has Försök igen as its default ("project.unsavedClose.retry"): it saves once
                    // more, costs nothing and deletes nothing; Stäng ändå is never the default, and
                    // Esc is Avbryt.
                    if text.contains("\"toolSheet.unsaved.save\"") || text.contains("\"settings.unsaved.save\"") {
                        #expect(block[start].contains("L(\"common.save\")"), "\(file):\(i + 1): Spara is the default in the unsaved question")
                    } else if text.contains("\"\(ProjectCloseGuard.questionId).retry\"") {
                        #expect(block[start].contains("Button(ProjectCloseGuard.retryTitle)"), "\(file):\(i + 1): Försök igen is the default in the unsaved close question")
                        #expect(ProjectCloseGuard.defaultAnswer == .retry && ProjectCloseGuard.escapeAnswer == .cancel)
                        // Exportera ändringarna… is never the default.
                        #expect(!block[start].contains("exportTitle") && ProjectCloseGuard.defaultAnswer != .export)
                    } else {
                        #expect(block[start].contains("role: .cancel"), "\(file):\(i + 1): the default button is not Avbryt")
                    }
                }
            }
        }
        #expect(questions >= 15, "the deletion questions were found (\(questions))")
    }

    /// The invite link is shown once: Return copies it, and Klar before a copy asks.
    @Test @concurrent nonisolated func theInviteLinkIsNotClosedByReturn() async throws {
        let sheet = try HitTargetTests.source("Settings/WorkspaceSettingsSheet.swift")
        let copy = try #require(sheet.range(of: #"Button(copied ? L("share.copied") : L("common.copy")) { copy(made.link) }"#))
        #expect(sheet[copy.upperBound...].prefix(80).contains(".keyboardShortcut(.defaultAction)"))
        #expect(sheet.contains(#"Button(L("common.done")) { if copied { dismiss() } else { confirmClose = true } }"# + "\n                        .keyboardShortcut(.cancelAction)"))
    }
}

/// The timeline's window-wide keys (⌫, ← →, Home,
/// End, Esc, ⌥↑ ⌥↓ ⌥T) never take a key from a field, a text view or a control that uses it.
@MainActor
@Suite struct KeyFocusTests {
    @Test func aControlThatTakesTextOrArrowsKeepsTheKey() {
        for responder: NSResponder in [NSTextView(), NSTextField(), NSSearchField(), NSTokenField(), NSComboBox()] {
            #expect(KeyFocus.of(responder) == .text, "\(type(of: responder))")
            #expect(!KeyFocus.of(responder).windowKeysApply)
        }
        for responder: NSResponder in [NSSlider(), NSStepper(), NSTableView(), NSOutlineView(), NSCollectionView(),
                                       NSSegmentedControl(), NSPopUpButton(), NSDatePicker(), NSColorWell(), NSMatrix()] {
            #expect(KeyFocus.of(responder) == .control, "\(type(of: responder))")
            #expect(!KeyFocus.of(responder).windowKeysApply, "\(type(of: responder)): ⌫ and ← → go to it")
        }
    }

    @Test func otherwiseTheWindowsKeysApply() {
        for responder: NSResponder? in [nil, NSWindow(), NSView(), NSButton(), NSImageView()] {
            #expect(KeyFocus.of(responder).windowKeysApply, "\(responder.map { "\(type(of: $0))" } ?? "nil")")
        }
    }

    @Test func aClickOnTheTracksTakesTheKeysBackFromAControlButNotFromAField() {
        #expect(KeyFocus.control.clickOnTheTimelineTakesTheKeys)
        #expect(!KeyFocus.text.clickOnTheTimelineTakesTheKeys)
        #expect(!KeyFocus.free.clickOnTheTimelineTakesTheKeys)
    }

    @Test @concurrent nonisolated func theTimelinesMonitorAsks() async throws {
        let screen = try HitTargetTests.source("Timeline/TimelineScreen.swift")
        #expect(screen.contains("KeyFocus.of(window.firstResponder).windowKeysApply, editingAudio == nil else { return event }"))
        #expect(!screen.contains("!(window.firstResponder is NSText)"), "only text was let through before")
        #expect(screen.contains("KeyFocus.of(window.firstResponder).clickOnTheTimelineTakesTheKeys"))
        #expect(screen.components(separatedBy: "NSEvent.addLocalMonitorForEvents(matching: .keyDown)").count - 1 == 1,
                "one key monitor in the window, and it asks KeyFocus")
    }
}
