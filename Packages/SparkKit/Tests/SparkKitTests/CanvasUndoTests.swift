import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

@MainActor
@Suite(.swedish) struct CanvasNamedUndoTests {
    static func note(_ id: String, x: Double = 0, text: String = "a") -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: x, y: 0, width: 10, height: 10, zIndex: 1, data: ["text": .string(text)])
    }
    static func frame(_ id: String) -> CanvasNode {
        CanvasNode(id: id, type: .group, x: 0, y: 0, width: 200, height: 120, zIndex: 1, data: ["label": "Ram"])
    }

    // 1
    @Test func enNyLappÄrEttNamngivetStegSomMenynSer() {
        let canvas = CanvasModel()
        canvas.add(Self.note("a"))
        let m = canvas.undoManager
        #expect(m.canUndo && m.undoActionName == "Ny lapp")
        #expect(UndoMenu.undoTitle(m) == "Ångra Ny lapp")
        m.undo()
        #expect(canvas.nodesByID["a"] == nil && !m.canUndo)
        #expect(UndoMenu.redoTitle(m) == "Gör om Ny lapp")
        m.redo()
        #expect(canvas.nodesByID["a"] != nil)
    }

    // 2
    @Test func ettDragÄrEttStegSomHeterFlytta() {
        let canvas = CanvasModel(nodes: [Self.note("a")])
        canvas.beginGesture(.move)
        for _ in 0..<10 { canvas.move(["a"], by: CGSize(width: 1, height: 0)) }
        canvas.endGesture()
        #expect(canvas.undoManager.undoActionName == "Flytta")
        canvas.undoManager.undo()
        #expect(canvas.nodesByID["a"]?.x == 0 && !canvas.canUndo, "ett ⌘Z tar hela draget")
    }

    // 3
    @Test func enGestInutiEnGestÄrFortfarandeEttSteg() {
        // Som ett drag som släpps över en portal: dropIntoWormhole har egna begin/end inne i draget.
        let canvas = CanvasModel(nodes: [Self.note("a")])
        canvas.beginGesture(.move)
        canvas.move(["a"], by: CGSize(width: 5, height: 0))
        canvas.beginGesture()
        canvas.move(["a"], by: CGSize(width: 5, height: 0))
        canvas.endGesture()
        canvas.move(["a"], by: CGSize(width: 5, height: 0))
        canvas.endGesture()
        canvas.undo()
        #expect(canvas.nodesByID["a"]?.x == 0, "ett steg, inte två")
        #expect(!canvas.canUndo)
        #expect(canvas.undoManager.redoActionName == "Flytta", "den yttre gestens namn")
    }

    // 4 (post 13)
    @Test func fästMotRutnätPåTreNoderÄrEttSteg() throws {
        let size = CanvasModel.gridSize
        let nodes = (0..<3).map { Self.note("n\($0)", x: Double($0) * size * 3 + 7) }
        let canvas = CanvasModel(nodes: nodes)
        canvas.snapNodesToGrid(Set(nodes.map(\.id)))
        let snapped = try nodes.allSatisfy { try #require(canvas.nodesByID[$0.id]).x.truncatingRemainder(dividingBy: size) == 0 }
        #expect(snapped)
        canvas.undo()
        #expect(nodes.allSatisfy { canvas.nodesByID[$0.id]?.x == $0.x }, "ett ⌘Z tar tillbaka alla tre")
        #expect(!canvas.canUndo)
        #expect(canvas.undoManager.redoActionName == "Fäst mot rutnät")
    }

    // 5 (post 20)
    @Test func attFällaIhopEnRamÄrIngetSteg() {
        let canvas = CanvasModel(nodes: [Self.frame("g")])
        canvas.toggleCollapse("g")
        #expect(canvas.nodesByID["g"]?.isCollapsed == true)
        #expect(!canvas.canUndo, "ett visningsläge är aldrig ett ångrasteg")
        #expect(canvas.takePendingChanges().upserts.map(\.id) == ["g"], "men det sparas och syns för de andra, som i dag")
    }

    // 6 (post 20)
    @Test func ångraEnFlyttLåterRamenStåHopfälld() {
        let canvas = CanvasModel(nodes: [Self.frame("g")])
        canvas.move(["g"], by: CGSize(width: 50, height: 0))
        canvas.toggleCollapse("g")
        canvas.undo()
        #expect(canvas.nodesByID["g"]?.x == 0, "⌘Z tar flytten, inte hopfällningen")
        #expect(canvas.nodesByID["g"]?.isCollapsed == true, "och ramen står kvar som den visas")
    }

    // 7 (risk 5.1)
    @Test func ångraTarBaraTillbakaDetStegetÄndrade() throws {
        let canvas = CanvasModel(nodes: [Self.note("a")])
        canvas.move(["a"], by: CGSize(width: 100, height: 0))
        var theirs = try #require(canvas.nodesByID["a"])
        theirs.data["text"] = "Annas text"
        canvas.apply(.upserted([theirs]))                    // en annan användare skrev i lappen
        canvas.undo()
        #expect(canvas.nodesByID["a"]?.x == 0)
        #expect(canvas.nodesByID["a"]?.text == "Annas text", "den andras ändring står kvar")
    }

    // 8
    @Test func varjeCanvasåtgärdHarEttEgetNamn() {
        func name(_ body: (CanvasModel) -> Void) -> String {
            let canvas = CanvasModel(nodes: [Self.note("a"), Self.note("b", x: 40), Self.frame("g")])
            canvas.selection = ["a", "b"]
            body(canvas)
            return canvas.undoManager.undoActionName
        }
        let cases: [(String, String)] = [
            (name { $0.add(Self.note("c")) }, "Ny lapp"),
            (name { $0.remove(["a", "b"]) }, "Ta bort 2 objekt"),
            (name { _ = $0.duplicate(["a"]) }, "Duplicera"),
            (name { _ = $0.groupSelection() }, "Gruppera"),
            (name { $0.toggleLock(["a"]) }, "Lås"),
            (name { $0.bringToFront(["a"]) }, "Lägg överst"),
            (name { $0.applyLayout(.row) }, "Ordna automatiskt"),
            (name { $0.update("a", step: .editText) { $0.data["text"] = "ny" } }, "Ändra text"),
            (name { _ = $0.addDrawing(.rectangle, from: .zero, to: CGPoint(x: 80, y: 60)) }, "Rita rektangel"),
            (name { $0.replaceAll(with: [Self.note("z")]) }, "Återställ version"),
        ]
        for (got, want) in cases {
            #expect(got == want)
            #expect(got != CanvasStep.change.title, "ingen åtgärd heter bara reservnamnet")
        }
    }
}
