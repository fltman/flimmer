import Testing
@testable import SparkKit

@MainActor
@Suite struct CanvasPressTests {
    // 10
    @Test func handtagetGällerBaraMarkeringsverktygetUtanMellanslag() {
        func kind(_ tool: CanvasModel.Tool, space: Bool = false, handle: Bool = true, node: Bool = true) -> CanvasPress.Kind {
            CanvasPress.kind(tool: tool, spaceHeld: space, onHandle: handle, overNode: node, canEdit: true)
        }
        #expect(kind(.select) == .resize)
        #expect(kind(.select, space: true) == .pan, "mellanslaget panorerar, också över handtaget")
        #expect(kind(.pan) == .pan, "Handen tar aldrig handtaget")
        for tool in [CanvasModel.Tool.pen, .arrow, .rectangle, .ellipse, .line] { #expect(kind(tool) == .draw, "\(tool)") }
        #expect(kind(.select, handle: false) == .node)
        #expect(kind(.select, handle: false, node: false) == .marquee)
    }

    // 11
    @Test @concurrent nonisolated func klicketFrågarCanvasPressOchDragetFlyttarDetSomTogs() async throws {
        let view = try AppSource.read("App/Sources/Canvas/CanvasNSView.swift")
        let down = try #require(AppSource.body(of: "override func mouseDown(with event: NSEvent)", in: view))
        #expect(down.contains("CanvasPress.kind("))
        #expect(view.contains("case moving(ids: Set<String>, last: CGPoint)"))
        let dragged = try #require(AppSource.body(of: "override func mouseDragged(with event: NSEvent)", in: view))
        #expect(!dragged.contains("model.move(model.selection"), "ett resultat som landar mitt i draget flyttas inte med")
    }
}
