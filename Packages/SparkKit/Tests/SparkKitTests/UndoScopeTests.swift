import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite(.swedish) struct UndoScopeTests {
    // 12
    @Test func menynOchKommandoZFöljerLägetSomÄrFramme() {
        let canvas = CanvasModel()
        let scopes = ProjectUndoScopes(canvas: canvas)
        scopes.shots.separateStep {
            scopes.shots.registerUndo(withTarget: scopes) { _ in }
            scopes.shots.setActionName("Återställ shot")
        }
        canvas.add(CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 10, height: 10))
        let menu = UndoMenuState()
        menu.manager = { scopes.current }

        scopes.active = .canvas; menu.refresh()
        #expect(menu.undoTitle == "Ångra Ny lapp" && menu.canUndo)
        scopes.active = .shots; menu.refresh()
        #expect(menu.undoTitle == "Ångra Återställ shot")
        scopes.active = .screenplay; menu.refresh()
        #expect(menu.undoTitle == "Ångra" && !menu.canUndo, "inget steg i manuset: grått, inte ett steg ur ett annat läge")

        scopes.active = .shots
        scopes.current?.undo()
        #expect(canvas.nodesByID["a"] != nil, "⌘Z i Shots ångrar inte canvasen (proven K1, C2)")

        canvas.isReadOnly = true
        scopes.active = .canvas; menu.refresh()
        #expect(!menu.canUndo, "i läsläge lovar menyn inget som inte går")
    }

    // 13
    @Test @concurrent nonisolated func menynFrågarLägetOchCanvasvynHarIngenEgenStack() async throws {
        let menu = try AppSource.read("App/Sources/Support/EditMenuUndoTitles.swift")
        let manager = try #require(AppSource.body(of: "static func manager()", in: menu))
        #expect(manager.contains("as? NSText") && manager.contains("UndoScopeRouter.manager(for:"))
        let perform = try #require(AppSource.body(of: "static func perform(undo: Bool)", in: menu))
        #expect(perform.contains("as? NSText"), "bara en text tar ⌘Z genom kedjan; annars historiken menyn visar")
        let view = try AppSource.read("App/Sources/Canvas/CanvasNSView.swift")
        #expect(view.contains("override var undoManager: UndoManager?"))
        #expect(!view.contains("model.undo()") && !view.contains("model.redo()"))
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains("UndoScopeRouter.register("))
        #expect(screen.contains("UndoMenuState.shared.schedule()"), "byte av läge byter menyns titel direkt")
    }

    // 14
    @Test @concurrent nonisolated func ingenVyVäljerFönstretsHistorikSjälv() async throws {
        for file in AppSource.swiftFiles(under: "App/Sources") where !file.hasSuffix("EditMenuUndoTitles.swift") {
            let text = try AppSource.read(file)
            #expect(!text.contains("@Environment(\\.undoManager)"), "\(file): välj dokumentets historik (session.undo.…)")
            #expect(!text.contains("session.undoManager"), "\(file)")
        }
    }
}
