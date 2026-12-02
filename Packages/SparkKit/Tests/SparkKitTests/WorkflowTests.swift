import Foundation
import Testing
@testable import SparkKit

@Suite struct WorkflowEventTests {
    @Test func workflowProgressBecomesFraction() {
        let json = ##"{"type":"generation:progress","payload":{"generationId":"wf-1","completedSteps":3,"totalSteps":6,"latestImage":"x","stepLabel":"Close-up"}}"##
        guard case .generationProgress("wf-1", let p?, let m?)? = EventSocket.decode(Data(json.utf8)) else { Issue.record("no"); return }
        #expect(p == 0.5 && m == "3/6 · Close-up")
    }

    @Test func upscaleEvents() {
        guard case .upscaleCompleted("u1", "http://h/up.png", 2048, 2048, "http://h/a.png")? = EventSocket.decode(Data(##"{"type":"upscale:completed","payload":{"jobId":"u1","assetId":"a","url":"http://h/up.png","width":2048,"height":2048,"originalUrl":"http://h/a.png","scale":2}}"##.utf8)) else { Issue.record("completed"); return }
        guard case .upscaleFailed("u2", "FAL_KEY not configured")? = EventSocket.decode(Data(##"{"type":"upscale:failed","payload":{"jobId":"u2","error":"FAL_KEY not configured"}}"##.utf8)) else { Issue.record("failed"); return }
    }

    @Test func workflowCompletedDecodesLabels() throws {
        let json = ##"{"type":"generation:completed","payload":{"generationId":"wf-9","images":[{"url":"u","width":1344,"height":768,"label":"Wide"}],"isWorkflow":true,"workflowType":"scene_coverage","groupLabel":"Scene Coverage","sourceNodeId":"n1","sceneId":null}}"##
        guard case .generationCompleted(let p)? = EventSocket.decode(Data(json.utf8)) else { Issue.record("no"); return }
        #expect(p.isWorkflow == true && p.images?.first?.label == "Wide" && p.groupLabel == "Scene Coverage")
    }
}

@Suite struct WorkflowPlacementTests {
    @Test func gridInsideGroup() {
        var p = GenerationCompleted(generationId: "wf-1", images: (0..<5).map { i in
            .init(url: "u\(i)", width: 1600, height: 900, seed: nil, label: "L\(i)")
        })
        p.groupLabel = "Scene Coverage"
        p.isWorkflow = true
        let nodes = GenerationCoordinator.workflowNodes(for: p, anchor: CGPoint(x: 100, y: 500))
        let group = nodes[0]
        let images = Array(nodes.dropFirst())
        #expect(group.type == .group && group.label == "Scene Coverage" && group.id == "wfgroup-wf-1")
        #expect(images.count == 5 && images.allSatisfy { $0.groupId == group.id })
        #expect(images[0].x == 120 && images[1].x == 440 && images[3].x == 120, "3 columns")
        #expect(images[3].y > images[0].y + images[0].height, "second row below first")
        #expect(images.allSatisfy { group.frame.contains($0.frame) }, "group encloses all images")
        #expect(images[2].prompt == "L2")
    }
}

@MainActor
@Suite struct UpscaleTests {
    @Test func completedUpscaleSwapsURL() async {
        StubProtocol.setHandler({ r in
            r.url!.path == "/api/ai/upscale" ? (200, #"{"data":{"jobId":"up-1","status":"processing"}}"#) : (404, "{}")
        }, host: "upscale-ok")
        let api = APIClient(baseURL: URL(string: "http://upscale-ok")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let node = CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 200,
                              data: ["url": "/uploads/a.png", "thumbnailUrl": "/uploads/thumbs/a.webp"])
        let canvas = CanvasModel(nodes: [node])
        let coordinator = GenerationCoordinator(api: api, canvas: canvas, events: nil)
        await coordinator.upscale(node, scale: 2, imageURL: "http://upscale-ok/uploads/a.png", workspaceId: "w", projectId: nil)
        coordinator.handle(.upscaleCompleted(jobId: "up-1", url: "http://upscale-ok/uploads/up.png", width: 600, height: 400, originalUrl: nil))
        #expect(canvas.nodesByID["img"]?.url == "http://upscale-ok/uploads/up.png")
        #expect(canvas.nodesByID["img"]?.data["upscaledFrom"] == "/uploads/a.png")
        #expect(canvas.nodesByID["img"]?.thumbnailUrl == nil)
        #expect(coordinator.jobs.first?.status == .completed)
        #expect(canvas.canUndo, "upscale swap is undoable")
    }
}

@MainActor
@Suite struct LipsyncTests {
    @Test func lipsyncCompletionNotifiesInsteadOfPlacing() async {
        StubProtocol.setHandler({ r in
            r.url!.path == "/api/ai/generate-lipsync" ? (200, #"{"data":{"generationId":"ls-1","status":"processing"}}"#) : (404, "{}")
        }, host: "lipsync")
        let api = APIClient(baseURL: URL(string: "http://lipsync")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let canvas = CanvasModel()
        let coordinator = GenerationCoordinator(api: api, canvas: canvas, events: nil)
        var completedShot: String?
        coordinator.onLipsyncCompleted = { completedShot = $0 }
        let req = LipsyncRequest(videoUrl: "http://x/v.mp4", audioTrackId: "a", shotStartTime: 0, shotDuration: 3,
                                 audioTimelineOffset: 0, audioTrimStart: 0, model: "m", workspaceId: "w", projectId: "p", shotId: "shot-1")
        await coordinator.generateLipsync(req, shotName: "Shot 1")
        coordinator.handle(.generationCompleted(GenerationCompleted(generationId: "ls-1", generationType: "lipsync",
                                                                    video: .init(url: "http://x/out.mp4", width: 1, height: 1, duration: 3, thumbnailUrl: nil))))
        #expect(completedShot == "shot-1")
        #expect(canvas.nodesByID.isEmpty, "lipsync results become takes, not canvas nodes")
        #expect(coordinator.jobs.first?.status == .completed)
    }
}
