import CoreGraphics
import Testing
@testable import SparkKit

// A FIT NEVER PUTS A NODE UNDER THE ZOOM CONTROL (Sources/SparkKit/Sync/CanvasChromeLayout.swift),
// and a fitted canvas is fitted again when a notice takes room from it.
@Suite struct CanvasChromeLayoutTests {
    private let minimap = CGSize(width: 200, height: 130)

    /// Every combination of what the canvas can show: the room a fit uses and the zoom
    /// control's frame never meet, and neither do the room and the resting prompt bar.
    @Test func theRoomAFitUsesIsClearOfTheZoomControlAndThePromptBar() {
        for canEdit in [true, false] {
            for width in [700.0, 1100, 1232, 1400, 2000] as [CGFloat] {
                for strip in [44.0, 105] as [CGFloat] {
                    for extra in [0.0, 44, 62, 120] as [CGFloat] {
                        for map in [nil, minimap] as [CGSize?] {
                            let layout = CanvasChromeLayout(canEdit: canEdit, viewWidth: width, stripHeight: strip, promptExtra: extra, minimapSize: map)
                            let view = CGSize(width: width, height: 860)
                            let room = CanvasFit.availableRect(viewSize: view, insets: layout.insets)
                            let control = layout.zoomControlFrame(viewSize: view)
                            #expect(!room.intersects(control), "\(layout): the room \(room) meets the zoom control \(control)")
                            #expect(control.minY - room.maxY >= 8 - 0.001 || layout.zoomBesidePrompt, "8 points of air above the control")
                            if canEdit {
                                let barTop = view.height - CanvasChromeLayout.bottomPadding - layout.restingPromptHeight
                                #expect(room.maxY <= barTop - 8 + 0.001, "\(layout): the room reaches the prompt bar")
                            }
                        }
                    }
                }
            }
        }
    }

    /// The fault as seen (look run, "Livepass uppladdningar"): the bar could not send and
    /// showed its notice, the insets counted a bar of 52 points, and the zoom control lay
    /// inside the room the fit used.
    @Test func aPromptBarThatCannotSendCountsItsNotice() throws {
        let view = CGSize(width: 1100, height: 800)
        let notice: CGFloat = 46
        let withNotice = CanvasChromeLayout(canEdit: true, viewWidth: view.width, stripHeight: 105, promptExtra: notice, minimapSize: minimap)
        #expect(!withNotice.zoomBesidePrompt)
        // What the insets were: the collapsed bar only.
        let old = CanvasChromeLayout(canEdit: true, viewWidth: view.width, stripHeight: 105, minimapSize: minimap)
        let oldRoom = CanvasFit.availableRect(viewSize: view, insets: old.insets)
        let control = withNotice.zoomControlFrame(viewSize: view)
        #expect(oldRoom.intersects(control), "the fault: the control was inside the room")
        #expect(withNotice.insets.bottom == old.insets.bottom + notice)

        // A tall column of nodes, fitted: its lowest node is above the control.
        let content = CGRect(x: 0, y: 0, width: 600, height: 2400)
        let fit = try #require(CanvasFit.viewport(content: content, viewSize: view, insets: withNotice.insets))
        let shown = CGRect(x: (content.minX - fit.origin.x) * fit.zoom, y: (content.minY - fit.origin.y) * fit.zoom,
                           width: content.width * fit.zoom, height: content.height * fit.zoom)
        #expect(shown.maxY <= control.minY, "\(shown) reaches the zoom control at \(control)")
        // What the user is typing does not move a fit: the bar's height right now is not in the insets.
        #expect(withNotice.insets == CanvasChromeLayout(canEdit: true, viewWidth: view.width, stripHeight: 105, promptExtra: notice, minimapSize: minimap).insets)
        #expect(withNotice.zoomControlFrame(viewSize: view, promptHeight: 300).minY < control.minY)
    }

    @MainActor private func shown(_ node: CanvasNode, in model: CanvasModel) -> CGRect {
        CGRect(x: (node.x - model.viewportOrigin.x) * model.zoom, y: (node.y - model.viewportOrigin.y) * model.zoom,
               width: node.width * model.zoom, height: node.height * model.zoom)
    }

    /// A notice above the project takes its room from the canvas view. A canvas that is still
    /// as a fit left it is fitted again; one the user has moved is left alone.
    @MainActor
    @Test func aFittedCanvasIsFittedAgainWhenTheViewChangesSize() throws {
        let nodes = [CanvasNode(id: "top", type: .image, x: 0, y: 0, width: 800, height: 400),
                     CanvasNode(id: "low", type: .image, x: 0, y: 1400, width: 800, height: 400)]
        let layout = CanvasChromeLayout(canEdit: true, viewWidth: 1100, stripHeight: 105, minimapSize: nil)
        func lowestIsClear(_ model: CanvasModel) -> Bool {
            shown(nodes[1], in: model).maxY <= layout.zoomControlFrame(viewSize: model.viewSize).minY
        }
        for commanded in [false, true] {
            let model = CanvasModel(nodes: nodes)
            model.viewSize = CGSize(width: 1100, height: 942)
            model.contentInsets = layout.insets
            if commanded { model.zoomToFit() } else { #expect(model.fitOnFirstOpen()) }
            #expect(lowestIsClear(model))
            let zoom = model.zoom
            // The notice appears: 87 points less.
            model.viewSize = CGSize(width: 1100, height: 855)
            #expect(model.zoom < zoom, "fitted again in the smaller room (commanded: \(commanded))")
            #expect(lowestIsClear(model))
            // An agent's edit does not end the fitted state; the notice goes, and it is fitted again.
            let before = model.zoom
            model.keepingFit { model.add(CanvasNode(id: "note-\(commanded)", type: .stickyNote, x: 900, y: 0, width: 200, height: 150)) }
            model.viewSize = CGSize(width: 1100, height: 942)
            #expect(model.zoom > before)
        }

        // The user has panned: nothing moves the view behind their back.
        let model = CanvasModel(nodes: nodes)
        model.viewSize = CGSize(width: 1100, height: 942)
        model.contentInsets = layout.insets
        model.zoomToFit()
        model.pan(byView: CGSize(width: 10, height: 0))
        let (zoom, origin) = (model.zoom, model.viewportOrigin)
        model.viewSize = CGSize(width: 1100, height: 855)
        model.contentInsets = CanvasChromeLayout(canEdit: true, viewWidth: 1100, stripHeight: 44).insets
        #expect(model.zoom == zoom && model.viewportOrigin == origin)
        // And the user's own edit ends the fitted state too.
        let edited = CanvasModel(nodes: nodes)
        edited.viewSize = CGSize(width: 1100, height: 942)
        edited.zoomToFit()
        edited.add(CanvasNode(id: "mine", type: .stickyNote, x: 900, y: 0, width: 200, height: 150))
        let editedZoom = edited.zoom
        edited.viewSize = CGSize(width: 1100, height: 855)
        #expect(edited.zoom == editedZoom)
    }
}
