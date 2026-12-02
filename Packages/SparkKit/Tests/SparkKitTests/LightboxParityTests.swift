import Testing
import Foundation
import CoreGraphics
@testable import SparkKit

@Suite struct ViewerZoomTests {
    let viewport = CGSize(width: 800, height: 600)

    @Test func stepsAndClampsLikeTheWebLightbox() {
        var zoom = ViewerZoom()
        #expect(!zoom.isZoomed && zoom.percent == 100 && !zoom.canPan)
        zoom.zoomIn(viewport: viewport)
        #expect(zoom.percent == 130 && zoom.canPan)
        zoom.zoomOut(viewport: viewport)
        #expect(zoom.percent == 100 && !zoom.isZoomed, "in then out lands on exactly 100 %")
        for _ in 0..<40 { zoom.zoomIn(viewport: viewport) }
        #expect(zoom.scale == ViewerZoom.maxScale && !zoom.canZoomIn)
        for _ in 0..<80 { zoom.zoomOut(viewport: viewport) }
        #expect(zoom.scale == ViewerZoom.minScale && !zoom.canZoomOut)
        zoom.reset()
        #expect(zoom.scale == 1 && zoom.offset == .zero)
    }

    @Test func zoomKeepsThePointUnderThePointerStill() {
        var zoom = ViewerZoom()
        let anchor = CGPoint(x: 100, y: -50)
        zoom.setScale(2, anchor: anchor, viewport: viewport)
        // Picture point c is drawn at c * scale + offset; the one under the anchor was c = anchor.
        #expect(abs(anchor.x * zoom.scale + zoom.offset.width - anchor.x) < 0.0001)
        #expect(abs(anchor.y * zoom.scale + zoom.offset.height - anchor.y) < 0.0001)
        let before = CGPoint(x: (anchor.x - zoom.offset.width) / zoom.scale, y: (anchor.y - zoom.offset.height) / zoom.scale)
        zoom.zoom(by: 1.5, anchor: anchor, viewport: viewport)
        let after = CGPoint(x: (anchor.x - zoom.offset.width) / zoom.scale, y: (anchor.y - zoom.offset.height) / zoom.scale)
        #expect(abs(before.x - after.x) < 0.0001 && abs(before.y - after.y) < 0.0001)
    }

    @Test func panStaysInsideThePictureAndOnlyWhenZoomedIn() {
        var zoom = ViewerZoom()
        zoom.pan(by: CGSize(width: 50, height: 50), viewport: viewport)
        #expect(zoom.offset == .zero, "nothing to pan at 100 %")
        zoom.setScale(2, viewport: viewport)
        zoom.pan(by: CGSize(width: 10_000, height: -10_000), viewport: viewport)
        #expect(zoom.offset == CGSize(width: 400, height: -300), "at 200 % the picture overflows by half a viewport per side")
        zoom.setScale(0.5, viewport: viewport)
        #expect(zoom.offset == .zero, "a picture smaller than the viewport is centred")
    }

    @Test func doubleClickTogglesBetweenWholePictureAndTwoHundredPercent() {
        var zoom = ViewerZoom()
        zoom.toggle(anchor: CGPoint(x: 40, y: 30), viewport: viewport)
        #expect(zoom.percent == 200 && zoom.offset == CGSize(width: -40, height: -30))
        zoom.toggle(anchor: .zero, viewport: viewport)
        #expect(!zoom.isZoomed && zoom.offset == .zero)
    }
}

@Suite struct UpscaleComparisonTests {
    private func image(_ data: [String: JSONValue], type: CanvasNode.Kind = .image) -> CanvasNode {
        CanvasNode(id: "n", type: type, x: 0, y: 0, width: 300, height: 200, data: data)
    }

    @Test func webUpscaledNodeIsComparable() {
        // Exactly what client/src/stores/upscaleStore.ts writes.
        let node = image(["url": "/uploads/up.png", "originalUrl": "/uploads/a.png", "upscaled": true, "upscaleScale": 4])
        #expect(node.upscaleComparison == UpscaleComparison(originalURL: "/uploads/a.png", upscaledURL: "/uploads/up.png", scale: 4))
    }

    @Test func nodesWithoutAnOriginalAreNot() {
        #expect(image(["url": "/uploads/a.png"]).upscaleComparison == nil)
        #expect(image(["url": "/uploads/a.png", "originalUrl": "/uploads/o.png"]).upscaleComparison == nil, "the web requires upscaled: true")
        #expect(image(["url": "/uploads/a.png", "originalUrl": "/uploads/a.png", "upscaled": true]).upscaleComparison == nil)
        #expect(image(["url": "/uploads/a.png", "originalUrl": "", "upscaled": true]).upscaleComparison == nil)
        #expect(image(["url": "/uploads/v.mp4", "originalUrl": "/uploads/a.png", "upscaled": true], type: .video).upscaleComparison == nil)
        // The web's side-by-side copy: `upscaledFrom` is a node id, and there is no original picture.
        #expect(image(["url": "/uploads/up.png", "upscaledFrom": "gen-123-0", "upscaleScale": 2]).upscaleComparison == nil)
    }

    @Test func earlierNativeUpscalesAreComparableWithoutAScale() {
        let node = image(["url": "http://h/uploads/up.png", "upscaledFrom": "/uploads/a.png"])
        #expect(node.upscaleComparison == UpscaleComparison(originalURL: "/uploads/a.png", upscaledURL: "http://h/uploads/up.png", scale: nil))
    }

    @Test func applyingAnUpscaleWritesTheWebsKeys() {
        var node = image(["url": "/uploads/a.png", "thumbnailUrl": "/uploads/thumbs/a.webp", "prompt": "en katt"])
        node.applyUpscale(url: "/uploads/up.png", sentURL: "http://h/uploads/a.png", scale: 2)
        #expect(node.url == "/uploads/up.png" && node.thumbnailUrl == nil && node.prompt == "en katt")
        #expect(node.data["originalUrl"] == "/uploads/a.png" && node.data["upscaled"] == true && node.data["upscaleScale"] == 2)
        #expect(node.upscaleComparison?.scale == 2)
        let once = node
        node.applyUpscale(url: "/uploads/up.png", sentURL: nil, scale: 4)
        #expect(node == once, "applying the same result twice changes nothing")
    }

    @MainActor @Test func coordinatorMarksTheNodeSoTheWebOffersCompare() async {
        StubProtocol.setHandler({ r in
            r.url!.path == "/api/ai/upscale" ? (200, #"{"data":{"jobId":"up-9","status":"processing"}}"#) : (404, "{}")
        }, host: "upscale-keys")
        let api = APIClient(baseURL: URL(string: "http://upscale-keys")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let node = image(["url": "/uploads/a.png"])
        let canvas = CanvasModel(nodes: [node])
        let coordinator = GenerationCoordinator(api: api, canvas: canvas, events: nil)
        await coordinator.upscale(node, scale: 4, imageURL: "http://upscale-keys/uploads/a.png", workspaceId: "w", projectId: nil)
        coordinator.handle(.upscaleCompleted(jobId: "up-9", url: "/uploads/up.png", width: 1200, height: 800, originalUrl: nil))
        let data = canvas.nodesByID["n"]?.data
        #expect(data?["upscaled"] == true && data?["originalUrl"] == "/uploads/a.png" && data?["upscaleScale"] == 4)
        #expect(canvas.nodesByID["n"]?.upscaleComparison == UpscaleComparison(originalURL: "/uploads/a.png", upscaledURL: "/uploads/up.png", scale: 4))
    }
}

@Suite struct PromptInfoTests {
    @Test func readsTheKeysTheWebPanelReads() {
        let node = CanvasNode(id: "gen-1-0", type: .image, x: 0, y: 0, width: 300, height: 300, data: [
            "url": "/uploads/a.png", "prompt": "en katt", "negativePrompt": "hund", "stylePreset": "noir",
            "model": "flux-pro", "provider": "fal", "seed": 123456789, "generationId": "g-1",
            "generatedByName": "Anna", "createdAt": "2026-11-13T10:00:00.000Z",
            "referenceImageUrls": .array(["/uploads/r1.png", "/uploads/r2.png"]),
            "aiDescription": "En katt på en stol", "aiKeywords": .array(["katt", "stol"]),
        ])
        let info = PromptInfo(node: node)
        #expect(info.prompt == "en katt" && info.negativePrompt == "hund" && info.stylePreset == "noir")
        #expect(info.model == "flux-pro" && info.provider == "fal" && info.seed == "123456789" && info.generationId == "g-1")
        #expect(info.generatedByName == "Anna" && info.createdAt != nil && !info.isVideo)
        #expect(info.referenceImageUrls == ["/uploads/r1.png", "/uploads/r2.png"] && info.aiKeywords == ["katt", "stol"])
        #expect(info.hasGenerationData && info.hasAnalysis)
    }

    @Test func anUploadedFileHasNoGenerationData() {
        let node = CanvasNode(id: "u", type: .video, x: 0, y: 0, width: 1, height: 1,
                              data: ["url": "/uploads/v.mp4", "filename": "klipp.mp4", "duration": 4.5, "seed": "abc", "generationId": ""])
        let info = PromptInfo(node: node)
        #expect(!info.hasGenerationData && !info.hasAnalysis && info.isVideo)
        #expect(info.filename == "klipp.mp4" && info.duration == 4.5 && info.seed == "abc" && info.generationId == nil)
    }

    @Test func provenanceChainIsLaidOutLikeTheWebTab() throws {
        // The shape server/src/routes/generation/history.ts returns (inside `data`).
        let json = #"""
        [{"id":"g3","type":"generation","prompt":"final","model":"flux","provider":"fal","seed":42,"imageUrl":"/uploads/g3.png","cost":0.04,"createdAt":"2026-11-13T10:00:00.000Z","referenceImageUrls":["/uploads/g1.png"],"resultAssetIds":["a3"]},
         {"id":"g1","type":"generation","prompt":"first","model":"flux","provider":"fal","imageUrl":"/uploads/g1.png","cost":0.02,"createdAt":"2026-11-12T10:00:00.000Z","resultAssetIds":[]},
         {"id":"g2","type":"generation","prompt":"second","model":"flux","provider":"fal","imageUrl":"/uploads/g2.png","resultAssetIds":[]},
         {"id":"a9","type":"upscale","imageUrl":"/uploads/up.png","model":"ESRGAN 2x","createdAt":"2026-11-13T11:00:00.000Z"}]
        """#
        let chain = ProvenanceChain(try APIClient.decoder.decode([ProvenanceNode].self, from: Data(json.utf8)))
        #expect(chain.current?.id == "g3" && chain.current?.seed == "42" && chain.current?.createdAt != nil)
        #expect(chain.ancestors.map(\.id) == ["g2", "g1"])
        #expect(chain.upscales.map(\.id) == ["a9"] && chain.upscales.first?.model == "ESRGAN 2x")
        #expect(abs((chain.totalCost ?? 0) - 0.06) < 0.000001)
        #expect(ProvenanceChain([]).isEmpty && ProvenanceChain([ProvenanceNode(id: "x", type: .generation)]).totalCost == nil)
    }

    @Test func provenanceAndStoredAnalysisUseTheServersRoutes() async throws {
        let seen = Seen()
        StubProtocol.setHandler({ r in
            seen.add("\(r.url!.path)?\(r.url!.query ?? "")")
            switch r.url!.path {
            case "/api/generations/g-1/provenance":
                return (200, #"{"data":[{"id":"g-1","type":"generation","prompt":"p","model":"m","provider":"x","seed":7}]}"#)
            case "/api/assets/lookup":
                return (200, #"{"data":{"id":"a1","type":"image","url":"/uploads/a.png","width":2048,"height":1024,"metadata":{"aiDescription":"En katt","aiKeywords":["katt"]}}}"#)
            default:
                return (404, #"{"error":"Not found"}"#)
            }
        }, host: "provenance")
        let api = APIClient(baseURL: URL(string: "http://provenance")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let chain = try await api.provenance(generationId: "g-1")
        #expect(chain.current?.seed == "7" && chain.ancestors.isEmpty)
        let analysis = try await api.assetAnalysis(url: "/uploads/a.png")
        #expect(analysis.aiDescription == "En katt" && analysis.aiKeywords == ["katt"] && analysis.width == 2048 && analysis.hasDescription)
        #expect(!seen.all.contains { $0.contains("analyze") }, "reading the stored description must not start a paid analysis")
        _ = try await api.assetAnalysis(url: "/uploads/a.png", startAnalysis: true)
        #expect(seen.all.last?.contains("analyze=1") == true)
    }

    @Test func assetWithoutMetadataHasNoDescription() throws {
        let asset = try APIClient.decoder.decode(AssetAnalysis.self, from: Data(#"{"id":"a","type":"image","url":"/u.png","metadata":null}"#.utf8))
        #expect(!asset.hasDescription && asset.width == nil)
    }
}

@Suite struct MediaDownloadTests {
    private func node(_ data: [String: JSONValue], type: CanvasNode.Kind = .image) -> CanvasNode {
        CanvasNode(id: "n", type: type, x: 0, y: 0, width: 1, height: 1, data: data)
    }

    @Test(.swedish) func suggestedFilenameKeepsTheRealExtension() {
        let png = URL(string: "http://h/uploads/generated/abc.png")!
        #expect(MediaDownload.suggestedFilename(for: node([:]), url: png) == "abc.png")
        #expect(MediaDownload.suggestedFilename(for: node(["filename": "Katt på stol"]), url: png) == "Katt på stol.png")
        #expect(MediaDownload.suggestedFilename(for: node(["filename": "foto.jpeg"]), url: URL(string: "http://h/u/x.jpg")!) == "foto.jpeg")
        #expect(MediaDownload.suggestedFilename(for: node(["filename": "original.jpg"]), url: png) == "original.png", "an upscaled jpg is a png now")
        #expect(MediaDownload.suggestedFilename(for: node(["filename": "a/b:c.png"]), url: png) == "a-b-c.png")
        #expect(MediaDownload.suggestedFilename(for: node([:], type: .video), url: URL(string: "http://h/stream")!) == "stream.mp4")
        #expect(MediaDownload.suggestedFilename(for: node([:]), url: URL(string: "http://h")!) == "bild.png")
    }

    @Test func savesTheDownloadedFileAndReplacesAnOldOne() async throws {
        StubProtocol.setHandler({ r in r.url!.path == "/uploads/a.png" ? (200, "PICTURE") : (404, "nope") }, host: "media-download")
        let folder = TestTemp.root.appending(path: "sparkkit-download-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appending(path: "a.png")
        try await MediaDownload.save(from: URL(string: "http://media-download/uploads/a.png")!, to: target, session: StubProtocol.session)
        #expect(try String(contentsOf: target, encoding: .utf8) == "PICTURE")
        try Data("OLD".utf8).write(to: target)
        try await MediaDownload.save(from: URL(string: "http://media-download/uploads/a.png")!, to: target, session: StubProtocol.session)
        #expect(try String(contentsOf: target, encoding: .utf8) == "PICTURE")
        await #expect(throws: MediaDownload.Failure.server(status: 404)) {
            try await MediaDownload.save(from: URL(string: "http://media-download/uploads/missing.png")!, to: target, session: StubProtocol.session)
        }
        #expect(try String(contentsOf: target, encoding: .utf8) == "PICTURE", "a failed download leaves the old file alone")
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}
