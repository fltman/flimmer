import Foundation
import Testing
@testable import SparkKit

@Suite struct MentionTests {
    let entities = [
        LibraryEntity(id: "c1", name: "Anna", referenceAssetIds: ["a1"],
                      states: [.init(id: "s1", label: "Regn", description: nil, referenceAssetIds: ["a2"], sortOrder: 0),
                               .init(id: "s2", label: "Natt", description: nil, referenceAssetIds: [], sortOrder: 1)],
                      kind: .character),
        LibraryEntity(id: "c2", name: "Anna Karin", referenceAssetIds: ["a3"], kind: .character),
        LibraryEntity(id: "l1", name: "Stadstorget", referenceAssetIds: ["a4", "a1"], kind: .location),
    ]

    @Test func longestNameWinsAndStatesFallBack() {
        let c = Mentions.candidates(from: entities)
        #expect(Mentions.referencedAssetIds(in: "@anna karin vid @Stadstorget", candidates: c) == ["a3", "a4", "a1"])
        #expect(Mentions.referencedAssetIds(in: "@Anna (Regn) och @Anna (Natt)", candidates: c) == ["a2", "a1"])
        #expect(Mentions.referencedAssetIds(in: "mail anna@example.com, @Okänd", candidates: c).isEmpty)
    }

    @Test func activeQueryAndCompletion() {
        #expect(Mentions.activeQuery(in: "en bild på @an") == "an")
        #expect(Mentions.activeQuery(in: "@") == "")
        #expect(Mentions.activeQuery(in: "mejl a@b") == nil)
        #expect(Mentions.activeQuery(in: "@ ") == nil)
        let c = Mentions.candidates(from: entities)
        let s = Mentions.suggestions(for: "an", in: c)
        #expect(s.first?.name == "Anna")
        #expect(Mentions.suggestions(for: "torg", in: c).map(\.name) == ["Stadstorget"])
        #expect(Mentions.complete("en bild på @an", with: s[0]) == "en bild på @Anna ")
    }

    @Test func unicodeCaseFoldingDoesNotCrash() {
        let c = Mentions.candidates(from: [LibraryEntity(id: "x", name: "İstanbul", referenceAssetIds: ["z"])])
        _ = Mentions.referencedAssetIds(in: "@İSTANBUL @i̇stanbul @İ", candidates: c)
    }
}

@Suite struct EventDecodingTests {
    @Test func decodesGenerationEvents() throws {
        let completed = ##"{"type":"generation:completed","payload":{"generationId":"g1","assets":["as1"],"images":[{"url":"http://localhost:3001/uploads/generated/img-g1-0.png","width":1024,"height":576,"seed":7,"mimeType":"image/png"}],"model":"m","provider":"p","prompt":"x","userId":"u","userName":"Alice","createdAt":"2026-11-13T10:00:00.000Z","durationMs":1200},"timestamp":"2026-11-13T10:00:00.000Z"}"##
        guard case .generationCompleted(let p)? = EventSocket.decode(Data(completed.utf8)) else { Issue.record("not decoded"); return }
        #expect(p.images?.first?.width == 1024 && p.userName == "Alice")
        guard case .generationProgress("g2", 0.5, "Rendering")? = EventSocket.decode(Data(##"{"type":"generation:progress","payload":{"generationId":"g2","progress":0.5,"message":"Rendering"}}"##.utf8)) else { Issue.record("progress"); return }
        guard case .generationFailed("g3", "boom")? = EventSocket.decode(Data(##"{"type":"generation:failed","payload":{"generationId":"g3","error":"boom"}}"##.utf8)) else { Issue.record("failed"); return }
        guard case .other("world:unknown")? = EventSocket.decode(Data(##"{"type":"world:unknown","payload":{}}"##.utf8)) else { Issue.record("other"); return }
    }
}

@Suite struct ReadableErrorTests {
    @Test func extractsProviderMessage() {
        let raw = #"OpenRouter error (404): {"error":{"message":"google/gemini-2.0-flash-exp:free is no longer available on OpenRouter","code":404},"user_id":"x"}"#
        #expect(GenerationCoordinator.readableError(raw) == "OpenRouter error (404): google/gemini-2.0-flash-exp:free is no longer available on OpenRouter")
        #expect(GenerationCoordinator.readableError(#"{"error":"No API key"}"#) == "No API key")
        #expect(GenerationCoordinator.readableError("plain failure") == "plain failure")
        #expect(GenerationCoordinator.readableError("broken {json") == "broken {json")
    }
}

@Suite struct PlacementTests {
    @Test func imagesLaidOutLikeWebClient() {
        var p = GenerationCompleted(generationId: "g", images: [
            .init(url: "u0", width: 1600, height: 900, seed: nil), .init(url: "u1", width: nil, height: nil, seed: nil),
        ], model: "m", prompt: "p")
        p.seed = 42
        let nodes = GenerationCoordinator.nodes(for: p, anchor: CGPoint(x: 1000, y: 500), requestedSize: CGSize(width: 1024, height: 1024))
        #expect(nodes.map(\.id) == ["gen-g-0", "gen-g-1"])
        #expect(nodes[0].x == 1000 - 320 && nodes[0].y == 400)
        #expect(nodes[1].x == nodes[0].x + 320)
        #expect(nodes[0].width == 300 && abs(nodes[0].height - 168.75) < 0.01)
        #expect(nodes[1].height == 300, "falls back to requested aspect")
        #expect(nodes[0].data["seed"] == 42 && nodes[0].prompt == "p" && nodes[0].url == "u0")
    }

    @Test func videoCentredOnAnchor() {
        let p = GenerationCompleted(generationId: "v", generationType: "video",
                                    video: .init(url: "vid.mp4", width: 1280, height: 720, duration: 8, thumbnailUrl: nil))
        let n = GenerationCoordinator.nodes(for: p, anchor: .zero, requestedSize: .zero)
        #expect(n.count == 1 && n[0].id == "gen-video-v" && n[0].type == .video)
        #expect(n[0].x == -200 && n[0].width == 400 && n[0].data["duration"] == 8)
    }
}

@MainActor
@Suite struct CoordinatorTests {
    // 9
    @Test func ettResultatSomLandarMittIEttDragTarInteMarkeringen() async {
        let (coordinator, canvas) = makeCoordinator(host: "gen-drag", generationId: "late")
        canvas.add(CanvasNode(id: "mine", type: .stickyNote, x: 500, y: 500, width: 10, height: 10))
        canvas.selection = ["mine"]
        await coordinator.generateImage(request(), anchor: .zero)
        canvas.beginGesture(.move)
        canvas.move(canvas.selection, by: CGSize(width: 5, height: 0))
        coordinator.handle(.generationCompleted(GenerationCompleted(generationId: "late", images: [.init(url: "y", width: 1, height: 1, seed: nil)])))
        #expect(canvas.selection == ["mine"], "draget håller fortfarande i det användaren tog")
        canvas.move(canvas.selection, by: CGSize(width: 5, height: 0))
        canvas.endGesture()
        #expect(canvas.nodesByID["gen-late-0"]?.x == -160, "resultatet står där det landade")
        canvas.undo()
        #expect(canvas.nodesByID["mine"]?.x == 500 && canvas.nodesByID["gen-late-0"] != nil,
                "flytten är användarens steg och resultatet ett eget")
    }

    func makeCoordinator(host: String, generationId: String) -> (GenerationCoordinator, CanvasModel) {
        StubProtocol.setHandler({ request in
            request.url!.path == "/api/ai/generate"
                ? (200, #"{"data":{"generationId":"\#(generationId)","status":"processing","estimatedCost":0}}"#)
                : (404, #"{"error":"nope"}"#)
        }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let canvas = CanvasModel()
        return (GenerationCoordinator(api: api, canvas: canvas, events: nil), canvas)
    }

    func request() -> ImageGenerationRequest {
        ImageGenerationRequest(prompt: "a cat", model: "m", width: 1024, height: 1024, workspaceId: "w")
    }

    @Test func placesOnlyOwnGenerations() async {
        let (coordinator, canvas) = makeCoordinator(host: "gen-own", generationId: "mine")
        await coordinator.generateImage(request(), anchor: .zero)
        #expect(coordinator.jobs.first?.generationId == "mine")
        coordinator.handle(.generationCompleted(GenerationCompleted(generationId: "someone-else", images: [.init(url: "x", width: 1, height: 1, seed: nil)])))
        #expect(canvas.nodesByID.isEmpty)
        coordinator.handle(.generationCompleted(GenerationCompleted(generationId: "mine", images: [.init(url: "y", width: 1, height: 1, seed: nil)])))
        #expect(Set(canvas.nodesByID.keys) == ["gen-mine-0"])
        #expect(coordinator.jobs.first?.status == .completed)
        #expect(canvas.selection == ["gen-mine-0"])
        // A duplicate event (e.g. reconnect) must not re-add or move the node.
        canvas.move(["gen-mine-0"], by: CGSize(width: 50, height: 0))
        coordinator.handle(.generationCompleted(GenerationCompleted(generationId: "mine", images: [.init(url: "y", width: 1, height: 1, seed: nil)])))
        let movedX = canvas.nodesByID["gen-mine-0"]?.x ?? .nan
        #expect(movedX == -160 + 50)
    }

    @Test func doesNotDuplicateNodePlacedByWebClient() async {
        let (coordinator, canvas) = makeCoordinator(host: "gen-dup", generationId: "g")
        await coordinator.generateImage(request(), anchor: .zero)
        canvas.apply(.upserted([CanvasNode(id: "gen-g-0", type: .image, x: 999, y: 999, width: 300, height: 300, data: ["url": "web"])]))
        coordinator.handle(.generationCompleted(GenerationCompleted(generationId: "g", images: [.init(url: "native", width: 1, height: 1, seed: nil)])))
        #expect(canvas.nodesByID["gen-g-0"]?.x == 999)
    }

    @Test func failureAndSubmitErrorsAreReported() async {
        let (coordinator, _) = makeCoordinator(host: "gen-fail", generationId: "f")
        await coordinator.generateImage(request(), anchor: .zero)
        coordinator.handle(.generationFailed(id: "f", error: "No API key"))
        #expect(coordinator.jobs.first?.status == .failed("No API key"))

        StubProtocol.setHandler({ _ in (400, #"{"error":"Unknown model: m"}"#) }, host: "gen-fail")
        await coordinator.generateImage(request(), anchor: .zero)
        #expect(coordinator.jobs.first?.status == .failed("Unknown model: m"))
        coordinator.dismissFinished()
        #expect(coordinator.jobs.isEmpty)
    }
}
