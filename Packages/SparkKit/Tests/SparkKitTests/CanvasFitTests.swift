import Testing
import Foundation
import CoreGraphics
@testable import SparkKit

@Suite struct CanvasFitTests {
    /// After a fit the minimap covered the node in the top right corner. With the minimap's
    /// corner given, fitted content is beside it or below it, whichever shows it larger; content
    /// that would not reach it is fitted as before.
    @Test func aFitLeavesRoomForTheMinimapInTheCorner() throws {
        let view = CGSize(width: 1200, height: 800)
        let edges = CanvasFit.Insets(top: 100, leading: 60, bottom: 60, trailing: 0)
        var withMap = edges
        withMap.cornerWidth = 220; withMap.cornerHeight = 144
        let corner = CGRect(x: 1200 - 220, y: 100, width: 220, height: 144)
        func shown(_ content: CGRect, _ fit: CanvasFit.Viewport) -> CGRect {
            CGRect(x: (content.minX - fit.origin.x) * fit.zoom, y: (content.minY - fit.origin.y) * fit.zoom,
                   width: content.width * fit.zoom, height: content.height * fit.zoom)
        }
        // A wide board, a tall one, a square one, one that fills the view and a huge one.
        let boards = [CGRect(x: 0, y: 0, width: 4000, height: 900), CGRect(x: -500, y: 200, width: 600, height: 3000),
                      CGRect(x: 0, y: 0, width: 2000, height: 2000), CGRect(x: 0, y: 0, width: 1140, height: 640),
                      CGRect(x: 0, y: 0, width: 8000, height: 6000)]
        for board in boards {
            let fit = try #require(CanvasFit.viewport(content: board, viewSize: view, insets: withMap))
            let rect = shown(board, fit)
            #expect(!rect.intersects(corner), "\(board) lands at \(rect)")
            // And still inside what the edges leave.
            #expect(rect.minX >= 60 - 0.5 && rect.maxX <= 1200 + 0.5 && rect.minY >= 100 - 0.5 && rect.maxY <= 740 + 0.5, "\(board) lands at \(rect)")
            // Never smaller than both ways round it would need.
            var beside = edges, below = edges
            beside.trailing = 220; below.top = 244
            let zooms = [beside, below].compactMap { CanvasFit.viewport(content: board, viewSize: view, insets: $0)?.zoom }
            #expect(fit.zoom == zooms.max())
        }
        // Content that the plain fit keeps clear of the corner is fitted exactly as before.
        let small = CGRect(x: 0, y: 0, width: 300, height: 200)
        #expect(CanvasFit.viewport(content: small, viewSize: view, insets: withMap) == CanvasFit.viewport(content: small, viewSize: view, insets: edges))
        // No minimap: nothing changes.
        for board in boards { #expect(CanvasFit.viewport(content: board, viewSize: view, insets: edges) == CanvasFit.viewport(content: board, viewSize: view, insets: CanvasFit.Insets(top: 100, leading: 60, bottom: 60, trailing: 0, cornerWidth: 0, cornerHeight: 0))) }
        // A window too small to have room beside or below the corner: the plain fit.
        let tiny = CGSize(width: 320, height: 300)
        #expect(CanvasFit.viewport(content: boards[0], viewSize: tiny, insets: withMap) == CanvasFit.viewport(content: boards[0], viewSize: tiny, insets: edges))
    }

    /// The live pass, window 1440 × 900: after the zoom-to-fit COMMAND (79 %) the film at
    /// [1163,305 236×132] lay under the minimap at [1268,222 200×130]; the fit when the project
    /// opened did not. In the canvas view's own coordinates (the view is 1173 × 848 at 307,92):
    /// the film at [856,213], the minimap at [961,130]. The command used a second fit that
    /// ignored the insets; now there is one.
    @MainActor @Test func theCommandFitsAsTheOpeningDoesAndLeavesNothingUnderTheMinimap() async throws {
        let view = CGSize(width: 1173, height: 848)
        let minimap = CGRect(x: 961, y: 130, width: 200, height: 130)
        let insets = CanvasFit.Insets(top: 124, leading: 64, bottom: 70, trailing: 0, cornerWidth: 12 + 200 + 8, cornerHeight: 6 + 130 + 8)
        let nodes = [CanvasNode(id: "film", type: .video, x: 983, y: 0, width: 299, height: 167),
                     CanvasNode(id: "still", type: .image, x: 0, y: 367, width: 299, height: 167)]
        func shown(_ node: CanvasNode, zoom: CGFloat, origin: CGPoint) -> CGRect {
            CGRect(x: (node.x - origin.x) * zoom, y: (node.y - origin.y) * zoom, width: node.width * zoom, height: node.height * zoom)
        }
        // The fault as it was: the whole view, no insets, 80 pt of padding.
        let old = try #require(CanvasFit.viewport(content: CGRect(x: 0, y: 0, width: 1282, height: 534), viewSize: view, padding: 80))
        #expect(abs(old.zoom - 0.79) < 0.005)
        let before = shown(nodes[0], zoom: old.zoom, origin: old.origin)
        #expect(abs(before.minX - 856) < 2 && abs(before.minY - 213) < 2 && before.intersects(minimap), "\(before)")

        func model() -> CanvasModel {
            let model = CanvasModel(nodes: nodes)
            model.viewSize = view
            model.contentInsets = insets
            return model
        }
        let opened = model()
        #expect(opened.fitOnFirstOpen())
        let commanded = model()
        commanded.zoom = 2; commanded.viewportOrigin = CGPoint(x: 500, y: 500)
        commanded.zoomToFit()
        #expect(commanded.zoom == opened.zoom && commanded.viewportOrigin == opened.viewportOrigin)
        for node in nodes {
            let rect = shown(node, zoom: commanded.zoom, origin: commanded.viewportOrigin)
            #expect(!rect.intersects(minimap), "\(node.id) lands at \(rect)")
            #expect(rect.minX >= 64 - 0.5 && rect.maxX <= view.width + 0.5 && rect.minY >= 124 - 0.5 && rect.maxY <= view.height - 70 + 0.5, "\(node.id) lands at \(rect)")
        }
        // One fit: nothing in the app or the package fits in another way.
        let package = try await AppSource.load("Packages/SparkKit/Sources/SparkKit/Sync/CanvasModel.swift")
        #expect(!package.contains("func zoomToFit(viewSize"))
        if let screen = try? await AppSource.load("App/Sources/Projects/ProjectScreen.swift") {
            #expect(screen.contains("session.canvas.zoomToFit()") && !screen.contains("zoomToFit(viewSize"))
        }
    }

    @Test func fitsContentCentredWithoutInsets() throws {
        let fit = try #require(CanvasFit.viewport(content: CGRect(x: 100, y: 100, width: 2000, height: 1000),
                                                  viewSize: CGSize(width: 1000, height: 800), padding: 0))
        #expect(fit.zoom == 0.5)
        // Content centre (1100, 600) lands on the view centre (500, 400).
        #expect(abs((1100 - fit.origin.x) * fit.zoom - 500) < 0.001)
        #expect(abs((600 - fit.origin.y) * fit.zoom - 400) < 0.001)
    }

    @Test func insetsShrinkAndShiftTheFit() throws {
        let insets = CanvasFit.Insets(top: 100, leading: 60, bottom: 100, trailing: 0)
        let content = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let fit = try #require(CanvasFit.viewport(content: content, viewSize: CGSize(width: 1060, height: 700),
                                                  insets: insets, padding: 0))
        #expect(fit.zoom == 0.5)   // 500 pt of free height
        // The content stays inside the free area: below the strip, above the prompt bar.
        let top = (content.minY - fit.origin.y) * fit.zoom
        let bottom = (content.maxY - fit.origin.y) * fit.zoom
        let left = (content.minX - fit.origin.x) * fit.zoom
        #expect(abs(top - 100) < 0.001)
        #expect(abs(bottom - 600) < 0.001)
        #expect(left >= 60)
    }

    @Test func neverZoomsInPastOneHundredPercent() throws {
        let fit = try #require(CanvasFit.viewport(content: CGRect(x: 0, y: 0, width: 10, height: 10),
                                                  viewSize: CGSize(width: 1000, height: 800)))
        #expect(fit.zoom == 1)
    }

    @Test func hugeContentIsClampedToTheZoomRange() throws {
        let fit = try #require(CanvasFit.viewport(content: CGRect(x: 0, y: 0, width: 1_000_000, height: 10),
                                                  viewSize: CGSize(width: 1000, height: 800)))
        #expect(fit.zoom == 0.05)
    }

    @Test func emptyViewHasNoFit() {
        #expect(CanvasFit.viewport(content: CGRect(x: 0, y: 0, width: 10, height: 10), viewSize: .zero) == nil)
    }

    @Test func insetsLargerThanTheViewAreIgnored() {
        let rect = CanvasFit.availableRect(viewSize: CGSize(width: 400, height: 150),
                                           insets: .init(top: 90, leading: 56, bottom: 90, trailing: 0))
        #expect(rect.minY == 0 && rect.height == 150)
        #expect(rect.minX == 56 && rect.width == 344)
    }

    @Test func zoomSteps() {
        #expect(CanvasFit.step(from: 1, up: true) == 1.25)
        #expect(CanvasFit.step(from: 1, up: false) == 0.75)
        #expect(CanvasFit.step(from: 0.6, up: true) == 0.67)
        #expect(CanvasFit.step(from: 5, up: true) == 5)
        #expect(CanvasFit.step(from: 0.05, up: false) == 0.05)
    }

    @MainActor
    @Test func modelFitsOnceOnFirstOpenAndRespectsTheUser() {
        let model = CanvasModel(nodes: [CanvasNode(id: "a", type: .image, x: 0, y: 0, width: 4000, height: 1000)])
        model.viewSize = CGSize(width: 1000, height: 800)
        model.contentInsets = .init(top: 100, bottom: 100)
        #expect(model.fitOnFirstOpen())
        #expect(model.zoom < 1)
        #expect(!model.fitOnFirstOpen(), "only the first open fits")

        // Still untouched: new insets (collapsing the timeline strip) re-fit.
        let origin = model.viewportOrigin
        model.contentInsets = .init(top: 40, bottom: 100)
        #expect(model.viewportOrigin != origin)

        // After the user navigates, nothing moves the viewport behind their back.
        model.pan(byView: CGSize(width: 10, height: 0))
        let panned = model.viewportOrigin
        model.contentInsets = .init(top: 0, bottom: 0)
        #expect(model.viewportOrigin == panned)
        #expect(!model.fitOnFirstOpen())
    }

    @MainActor
    @Test func emptyCanvasFitsWhenContentArrives() {
        let model = CanvasModel()
        model.viewSize = CGSize(width: 1000, height: 800)
        #expect(!model.fitOnFirstOpen())
        model.apply(.snapshot([CanvasNode(id: "a", type: .image, x: 5000, y: 5000, width: 100, height: 100)]))
        #expect(model.fitOnFirstOpen())
        #expect(model.zoom == 1)
        #expect(abs(model.viewPoint(fromWorld: CGPoint(x: 5050, y: 5050)).x - 500) < 0.001)
    }

    @MainActor
    @Test func zoomCommandsKeepTheCentre() {
        let model = CanvasModel()
        model.viewSize = CGSize(width: 1000, height: 800)
        let centre = model.placementCenter
        model.zoomIn()
        #expect(model.zoomPercent == 125)
        #expect(abs(model.placementCenter.x - centre.x) < 0.001)
        model.zoomOut(); model.zoomOut()
        #expect(model.zoomPercent == 75)
        model.resetZoom()
        #expect(model.zoomPercent == 100)
        #expect(abs(model.placementCenter.y - centre.y) < 0.001)
    }
}

@Suite(.swedish) struct GenerationAvailabilityTests {
    @Test func providerNames() {
        #expect(ProviderName.display("openai") == "OpenAI")
        #expect(ProviderName.display("fal-ai") == "fal.ai")
        #expect(ProviderName.display("openrouter") == "OpenRouter")
        #expect(ProviderName.display("custom") == "Egna modeller")
        #expect(ProviderName.display("runway") == "Runway")
    }

    @Test func availability() {
        let none: [String: String?] = ["openai": nil, "fal": nil]
        let fal: [String: String?] = ["openai": nil, "fal": "fal_…abcd"]
        #expect(GenerationAvailability.evaluate(modelProvider: "openai", hasModels: false, apiKeys: fal) == .noModels)
        #expect(GenerationAvailability.evaluate(modelProvider: "openai", hasModels: true, apiKeys: none) == .noKeys)
        #expect(GenerationAvailability.evaluate(modelProvider: "openai", hasModels: true, apiKeys: fal) == .missingKey(.openai))
        #expect(GenerationAvailability.evaluate(modelProvider: "fal-ai", hasModels: true, apiKeys: fal) == .ready)
        #expect(GenerationAvailability.evaluate(modelProvider: "custom", hasModels: true, apiKeys: none) == .ready)
        #expect(GenerationAvailability.evaluate(modelProvider: "openai", hasModels: true, apiKeys: nil) == .ready,
                "unknown settings never block")
        #expect(GenerationAvailability.evaluate(modelProvider: "google", hasModels: true, apiKeys: ["openrouter": "sk-…"]) == .ready)
        #expect(GenerationAvailability.evaluate(modelProvider: "openai", hasModels: true, apiKeys: ["openai": ""]) == .noKeys)
    }

    @Test(.swedish) func costLanguage() {
        #expect(CostEstimate.usd(0.04).menuBadge() == "≈ $0,04")
        #expect(CostEstimate.unknown.menuBadge() == "Kostar")
        #expect(CostEstimate.free.menuBadge() == nil)
        #expect(CostEstimate.usd(0.04).spokenLabel() == "kostar ungefär $0,04")
        #expect(CostEstimate.unknown.spokenLabel() == "kostnaden är okänd")
        #expect(CostEstimate.free.unitLabel(per: "bild") == "gratis")
        #expect(CostEstimate.usd(0.04).unitLabel(per: "bild") == "≈ $0,04/bild")
        #expect(CostEstimate.unknown.unitLabel(per: "bild") == nil)
        #expect(CostEstimate.unknown.isPaid && !CostEstimate.free.isPaid)
    }
}
