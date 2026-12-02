import Foundation
import Testing
@testable import SparkKit

/// The Settings window asks
/// "Spara ändringarna i inställningarna?" before it closes with something unsaved (⌘W, the red
/// button, Esc, and quitting), with Spara as the default, Släng destructive and Esc as Avbryt. Keys
/// go to the Keychain only, and nothing typed there is written to disk.
@MainActor
@Suite(.swedish) struct SettingsCloseGuardTests {
    static func guarded() -> (SettingsCloseGuard, SettingsDrafts) {
        let drafts = SettingsDrafts()
        drafts.accountName.adoptSaved("Anna")
        return (SettingsCloseGuard(drafts: drafts), drafts)
    }

    @Test func ändratOchOsparatGerArketOchIngetÄndratGerInget() {
        let (closeGuard, drafts) = Self.guarded()
        var closed = 0
        #expect(closeGuard.attempt { closed += 1 } && closed == 1 && !closeGuard.asking, "inget ändrat: fönstret stängs utan fråga")

        drafts.localKeys[.openRouter] = "   "
        drafts.accountName.value = "Anna "
        #expect(!drafts.isDirty, "blanksteg och samma namn är inget osparat")
        #expect(closeGuard.attempt { closed += 1 } && closed == 2)

        drafts.localKeys[.openRouter] = "sk-or-v1-abc"
        drafts.accountName.value = "Anna Lind"
        #expect(!closeGuard.attempt { closed += 1 }, "ändrat och osparat: arket först")
        #expect(closeGuard.asking && closed == 2)
        #expect(closeGuard.title == "Spara ändringarna i inställningarna?")
        #expect(closeGuard.message == "Inte sparat: namnet och nycklarna.")
    }

    @Test func escGerAvbrytOchSparaÄrStandard() async {
        let (closeGuard, drafts) = Self.guarded()
        drafts.localKeys[.fal] = "fal-key"
        var closed = false
        closeGuard.attempt { closed = true }
        #expect(SettingsCloseGuard.escapeAnswer == .cancel && SettingsCloseGuard.defaultAnswer == .save)
        await closeGuard.answer(SettingsCloseGuard.escapeAnswer)
        #expect(!closed && !closeGuard.asking, "Avbryt: fönstret står kvar")
        #expect(drafts.localKeys[.fal] == "fal-key", "och utkastet med det")
    }

    @Test func sparaSparar() async {
        let (closeGuard, drafts) = Self.guarded()
        drafts.localKeys[.openRouter] = " sk-or-v1-abc \n"
        drafts.accountName.value = "Anna Lind"
        var saved: [String] = []
        var succeeds = false
        closeGuard.save = {
            saved.append("\(drafts.keysToSave[.openRouter] ?? "")|\(drafts.nameToSave ?? "")")
            return succeeds
        }
        var closed = 0
        closeGuard.attempt { closed += 1 }
        await closeGuard.answer(.save)
        #expect(saved == ["sk-or-v1-abc|Anna Lind"] && closed == 0, "sparningen misslyckades: fönstret står kvar")
        succeeds = true
        closeGuard.attempt { closed += 1 }
        await closeGuard.answer(.save)
        #expect(saved.count == 2 && closed == 1, "sparat: fönstret stängs")
    }

    @Test func slängSläpperUtkasten() async {
        let (closeGuard, drafts) = Self.guarded()
        drafts.localKeys[.openRouter] = "sk-or-v1-abc"
        drafts.accountName.value = "Anna Lind"
        var closed = false
        closeGuard.save = { Issue.record("Släng sparar inget"); return true }
        closeGuard.attempt { closed = true }
        await closeGuard.answer(.discard)
        #expect(closed && drafts.localKeys.isEmpty && drafts.accountName.value == "Anna" && !drafts.isDirty)
    }

    /// The window's own parts: the question with its buttons, the close, Esc and quitting.
    @Test @concurrent nonisolated func fönstretFrågarVidStängningOchAvslut() async throws {
        let view = try AppSource.read("App/Sources/Settings/AppSettingsView.swift")
        #expect(view.contains(#"Button(L("common.save")) { Task { await closeGuard.answer(.save) } }"# + "\n                .keyboardShortcut(.defaultAction)\n                .accessibilityIdentifier(\"settings.unsaved.save\")"))
        #expect(view.contains(#"Button(L("toolSheet.unsaved.discard"), role: .destructive) { Task { await closeGuard.answer(.discard) } }"#))
        #expect(view.contains(#"Button(L("common.cancel"), role: .cancel) { Task { await closeGuard.answer(SettingsCloseGuard.escapeAnswer) } }"#))
        #expect(view.contains(".onExitCommand { SettingsWindowCloser.requestClose() }"), "Esc i fönstret")
        #expect(view.contains(#".holdsQuit("settings.unsaved""#), "avslutet håller kvar, för fönstret och inte för en flik")
        let pane = try AppSource.read("App/Sources/Settings/ModeSettingsPane.swift")
        #expect(!pane.contains(".holdsQuit("), "fliken släppte spärren när man bytte flik")
        let closer = try AppSource.read("App/Sources/Settings/SettingsWindowCloser.swift")
        let shouldClose = try #require(AppSource.body(of: "func windowShouldClose(_ sender: NSWindow) -> Bool", in: closer))
        #expect(shouldClose.contains("let closeGuard = SettingsCloseGuard.shared") && shouldClose.contains("if closeGuard.drafts.isDirty {")
                && shouldClose.contains("closeGuard.attempt"), "⌘W och den röda knappen")
        #expect(closer.contains("nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any?"), "SwiftUI:s egen delegat får resten")
        let quit = try AppSource.read("App/Sources/Support/QuitController.swift")
        let request = try #require(AppSource.body(of: "static func requestQuit()", in: quit))
        #expect(request.contains("SettingsWindowCloser.askBeforeQuit"))
        let terminate = try #require(AppSource.body(of: "static func shouldTerminate() -> Bool", in: quit))
        #expect(terminate.contains("SettingsWindowCloser.askBeforeQuit"))
        // Keys to the Keychain only, and nothing of the drafts to disk.
        let model = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Support/SettingsCloseGuard.swift")
        for word in ["UserDefaults", "FileManager", ".write(", "DraftArchive", "Keychain("] {
            #expect(!model.contains(word), "inställningarnas utkast skrivs aldrig: \(word)")
        }
        let store = try #require(AppSource.body(of: "static func storeKeys(", in: pane))
        #expect(store.contains("try LocalAIKeys().set(changes)") && !store.contains("UserDefaults") && !store.contains("write("))
    }
}
