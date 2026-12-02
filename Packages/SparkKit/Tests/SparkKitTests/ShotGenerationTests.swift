import Testing
import Foundation
@testable import SparkKit

@Suite struct ShotGenerationPrefillTests {
    private func shot(description: String? = nil, type: ShotType? = nil, camera: String? = nil,
                      takeURL: String? = nil, takeType: String = "image", thumbnail: String? = nil) -> Shot {
        var shot = Shot(id: "s1", sceneId: "sc", name: "Shot 1", description: description, shotType: type,
                        cameraMovement: camera, thumbnailUrl: thumbnail)
        if let takeURL {
            let asset = Asset(id: "a1", type: takeType, url: takeURL, thumbnailUrl: takeType == "video" ? "/uploads/poster.jpg" : nil,
                              filename: nil, mimeType: nil, width: nil, height: nil)
            shot.takes = [Take(id: "t1", shotId: "s1", clipId: nil, assetId: "a1", version: 1, isSelected: true, notes: nil, asset: asset)]
        }
        return shot
    }

    @Test func theDescriptionLeadsWithFramingAndCameraMovement() {
        let fill = ShotGenerationPrefill(shot: shot(description: " En kvinna vid fönstret ", type: .closeUp, camera: "långsam åkning"),
                                         source: GenerationSource(prompt: "old prompt", model: "fal-ai/flux"))
        #expect(fill.prompt == "En kvinna vid fönstret, close-up, långsam åkning")
        #expect(fill.modelId == "fal-ai/flux")
        #expect(fill.mode == .image)
    }

    @Test func framingAlreadyInTheDescriptionIsNotRepeated() {
        let fill = ShotGenerationPrefill(shot: shot(description: "Close-up of a hand", type: .closeUp, camera: "  "), source: nil)
        #expect(fill.prompt == "Close-up of a hand")
        #expect(fill.modelId == nil && fill.negativePrompt == nil)
    }

    @Test func aClosingFullStopGoesWhenFramingFollows() {
        let fill = ShotGenerationPrefill(shot: shot(description: "Mjukt morgonljus, regn mot rutan.", type: .medium), source: nil)
        #expect(fill.prompt == "Mjukt morgonljus, regn mot rutan, medium shot")
        // Alone, the description keeps its punctuation.
        #expect(ShotGenerationPrefill(shot: shot(description: "Regn mot rutan.", type: .custom), source: nil).prompt == "Regn mot rutan.")
    }

    @Test func withoutADescriptionTheSourcePromptIsReusedAsItWas() {
        let fill = ShotGenerationPrefill(shot: shot(type: .wide),
                                         source: GenerationSource(prompt: "a foggy harbour", negativePrompt: "text", model: "m"))
        #expect(fill.prompt == "a foggy harbour")
        #expect(fill.negativePrompt == "text")
        #expect(ShotGenerationPrefill(shot: shot(), source: nil).prompt.isEmpty)
    }

    @Test func aVideoTakePrefillsAVideo() {
        let fill = ShotGenerationPrefill(shot: shot(description: "Bilen kör iväg", takeURL: "/uploads/clip.mp4", takeType: "video"),
                                         source: nil)
        #expect(fill.mode == .video)
    }

    @Test func theSourceIsFoundOnTheCanvasByTheTakesFile() {
        let s = shot(takeURL: "/uploads/a.png", thumbnail: "/uploads/thumb.png")
        #expect(GenerationSource.candidateURLs(for: s) == ["/uploads/a.png", "/uploads/thumb.png"])
        let unrelated = CanvasNode(type: .image, x: 0, y: 0, width: 10, height: 10,
                                   data: ["url": "/uploads/b.png", "prompt": "other", "model": "x"])
        let plain = CanvasNode(type: .image, x: 0, y: 0, width: 10, height: 10, data: ["url": "/uploads/a.png"])
        let made = CanvasNode(type: .image, x: 0, y: 0, width: 10, height: 10,
                              data: ["url": "/uploads/a.png", "prompt": "a red door", "model": "gpt-image-1", "negativePrompt": ""])
        #expect(GenerationSource.onCanvas(for: s, nodes: [unrelated, plain]) == nil, "a node without generation data says nothing")
        let found = GenerationSource.onCanvas(for: s, nodes: [unrelated, plain, made])
        #expect(found == GenerationSource(prompt: "a red door", model: "gpt-image-1"))
        #expect(found?.negativePrompt == nil, "blank values are dropped")
    }

    @Test func assetDetailsReadTheGenerationFromTheLookup() async throws {
        StubProtocol.setHandler({ r in
            guard r.url!.path == "/api/assets/lookup" else { return (404, "{}") }
            return (200, #"""
            {"data":{"id":"a1","url":"/uploads/a.png","filename":"a.png","mimeType":"image/png","fileSize":1200,
             "width":1024,"height":768,"createdById":"u-1","createdAt":"2026-11-02T10:00:00.000Z",
             "metadata":{"generationId":"g-1","prompt":"a red door","negativePrompt":"blur","model":"gpt-image-1","provider":"openai","seed":42}}}
            """#)
        }, host: "asset-details")
        let api = APIClient(baseURL: URL(string: "http://asset-details")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let asset = try await api.assetDetails(url: "/uploads/a.png")
        #expect(asset.createdById == "u-1" && asset.createdAt != nil && asset.fileSize == 1200)
        #expect(asset.generationId == "g-1" && asset.seed == "42" && asset.provider == "openai")
        #expect(GenerationSource(asset) == GenerationSource(prompt: "a red door", negativePrompt: "blur", model: "gpt-image-1"))
    }
}
