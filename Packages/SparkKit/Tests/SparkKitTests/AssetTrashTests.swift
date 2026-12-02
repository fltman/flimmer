import Foundation
import Testing
import CoreGraphics
@testable import SparkKit

/// The asset trash in the app: ⌘Z of a linked editor's save removes its uses and trashes the
/// upload (⇧⌘Z restores it and records the version again), a 409 `asset_in_use` comes back as
/// `AssetInUseError` with what uses the asset, a server without the trash changes nothing and
/// fails nothing, and the agent API's `assets.delete` / `assets.restore`.
@MainActor
@Suite(.serialized) struct AssetTrashTests {
    let original = "/uploads/generated/original.png"

    private func imageNode() -> CanvasNode {
        CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 300, data: ["url": .string(original)])
    }

    /// One save from the linked app, uploaded and recorded; then the canvas's own save.
    private func save(_ api: APIClient, _ server: FakeAssetServer, _ versions: LinkedImageVersions,
                      _ canvas: CanvasModel) async throws -> String {
        let file = TestTemp.root.appendingPathComponent("trash-\(UUID().uuidString).png")
        try encodedImage(.png, width: 40, height: 20).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let url = try #require(try await api.upload(files: [file], workspaceId: "w", projectId: "p").first?.url)
        _ = await versions.record(uploadedURL: url, size: CGSize(width: 40, height: 20))
        server.saveNode(try #require(canvas.nodesByID["img"]))
        return url
    }

    // MARK: Linked edits

    @Test func undoingALinkedSaveRemovesItsVersionAndTrashesItsUploadAndRedoBringsThemBack() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        let api = server.api("trash-linked")
        let canvas = CanvasModel(nodes: [imageNode()])
        let link = await LinkedImageVersions.link(try #require(canvas.nodesByID["img"]), editedIn: "glimmer", api: api,
                                                  canvas: canvas, originalSize: CGSize(width: 40, height: 20), projectId: "p")
        let first = try await save(api, server, link, canvas)
        let second = try await save(api, server, link, canvas)
        #expect(server.versions(of: "A").map(\.url) == [original, first, second])
        #expect(canvas.undoHookName == LinkedVersionHistory.actionName)
        let history = try #require(link.histories.last)
        #expect(history.uploadAssetId == "upload-asset-2" && history.originalAssetId == "A")

        // ⌘Z: the node shows the first save again, saved at once; the version goes; the upload
        // goes to the trash (the fake refuses it while the saved canvas or a version shows it).
        canvas.undo()
        await history.idle()
        #expect(history.lastError == nil)
        #expect(canvas.nodesByID["img"]?.url == first)
        #expect(server.versions(of: "A").map(\.url) == [original, first])
        #expect(server.trashedAssets == ["upload-asset-2"])
        let calls = server.requests.drop { !$0.hasPrefix("PATCH") }
        #expect(Array(calls) == ["PATCH /api/projects/p/canvas", "DELETE /api/assets/A/versions/A-v3", "DELETE /api/assets/upload-asset-2"],
                "the uses first, then the trash")

        // ⇧⌘Z: out of the trash, the version recorded again.
        canvas.redo()
        await history.idle()
        #expect(history.lastError == nil)
        #expect(canvas.nodesByID["img"]?.url == second)
        #expect(server.trashedAssets.isEmpty)
        #expect(server.versions(of: "A").map(\.url) == [original, first, second])
        #expect(history.versionId == "A-v3")

        // Both saves undone: both uploads in the trash, only the original left in the history.
        server.saveNode(try #require(canvas.nodesByID["img"]))
        canvas.undo()
        await history.idle()
        canvas.undo()
        await link.histories[0].idle()
        #expect(link.histories[0].lastError == nil)
        #expect(canvas.nodesByID["img"]?.url == original)
        #expect(server.trashedAssets == ["upload-asset-1", "upload-asset-2"])
        #expect(server.versions(of: "A").map(\.url) == [original])
    }

    @Test func onAServerWithoutTheTrashALinkedUndoLeavesTheUploadAndFailsNothing() async throws {
        let server = FakeAssetServer(hasTrash: false)
        server.addAsset("A", url: original)
        let api = server.api("trash-linked-old")
        let canvas = CanvasModel(nodes: [imageNode()])
        let link = await LinkedImageVersions.link(try #require(canvas.nodesByID["img"]), editedIn: "photoshop", api: api,
                                                  canvas: canvas, originalSize: nil, projectId: "p")
        let url = try await save(api, server, link, canvas)
        let history = try #require(link.histories.first)
        canvas.undo()
        await history.idle()
        #expect(history.lastError == nil)
        #expect(canvas.nodesByID["img"]?.url == original)
        #expect(server.trashedAssets.isEmpty)
        canvas.redo()
        await history.idle()
        #expect(history.lastError == nil)
        #expect(server.versions(of: "A").last?.url == url)
    }

    @Test func withoutAnAssetTheUndoTrashesTheUploadTheNodePointedAt() async throws {
        let server = FakeAssetServer()
        let api = server.api("trash-linked-pointed")
        let canvas = CanvasModel(nodes: [CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 300,
                                                    data: ["url": .string("https://example.com/a.png")])])
        let link = await LinkedImageVersions.link(try #require(canvas.nodesByID["img"]), editedIn: "glimmer", api: api,
                                                  canvas: canvas, originalSize: nil, projectId: "p")
        _ = try await save(api, server, link, canvas)
        let history = try #require(link.histories.first)
        #expect(history.originalAssetId == nil)
        canvas.undo()
        await history.idle()
        #expect(history.lastError == nil && server.trashedAssets == ["upload-asset-1"])
        #expect(canvas.nodesByID["img"]?.url == "https://example.com/a.png")
        canvas.redo()
        await history.idle()
        #expect(server.trashedAssets.isEmpty)
    }

    @Test func withoutAProjectALinkedSaveIsAPlainStep() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        let api = server.api("trash-linked-noproject")
        let canvas = CanvasModel(nodes: [imageNode()])
        let link = await LinkedImageVersions.link(try #require(canvas.nodesByID["img"]), editedIn: "glimmer", api: api,
                                                  canvas: canvas, originalSize: nil)
        _ = try await save(api, server, link, canvas)
        #expect(link.histories.isEmpty && canvas.undoHookName == nil && canvas.canUndo)
    }

    // MARK: 409, older servers

    @Test func aRefusedTrashComesBackWithWhatUsesTheAsset() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addAsset("U", url: "/uploads/user/u.png")
        server.addVersion("A", url: "/uploads/user/u.png", ["editedIn": "glimmer"])
        server.saveNode(CanvasNode(id: "n1", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["url": "/uploads/user/u.png"]))
        let api = server.api("trash-409")
        do {
            _ = try await api.trashAsset("U")
            Issue.record("expected asset_in_use")
        } catch let inUse as AssetInUseError {
            #expect(Set(inUse.usedBy.map(\.kind)) == ["canvasNode", "assetVersion"])
            #expect(inUse.usedBy.first { $0.kind == "assetVersion" }?.assetId == "A")
        }
        #expect(server.trashedAssets.isEmpty)
        #expect(try await api.trashAsset("A") == .done)
        #expect(try await api.trashAsset("A") == .done, "already in the trash")
        #expect(try await api.restoreAsset("A") == .done)
        #expect(try await api.restoreAsset("A") == .done, "already out of it")
    }

    @Test(.swedish) func theSummarySaysWhatUsesTheAsset() throws {
        let error = AssetInUseError(usedBy: [AssetUse(kind: "canvasNode", id: "n1"), AssetUse(kind: "take", id: "t1"),
                                             AssetUse(kind: "canvasNode", id: "n2")])
        #expect(error.summary == "Används av: 2 noder på canvas, 1 take")
        #expect(error.localizedDescription == error.summary)
        #expect(AssetInUseError(usedBy: [AssetUse(kind: "projectImage", id: "p"), AssetUse(kind: "assetVersion", id: "v")]).summary
                == "Används av: 1 projektbild, 1 version av en annan bild")
        // The server's body.
        let body = #"{"error":"asset_in_use","message":"x","usedBy":[{"kind":"take","id":"t1","shotId":"s1"},{"kind":"canvasNode","id":"n","projectId":"p"}]}"#
        let decoded = try #require(AssetInUseError.decode(Data(body.utf8)))
        #expect(decoded.usedBy == [AssetUse(kind: "take", id: "t1", shotId: "s1"), AssetUse(kind: "canvasNode", id: "n", projectId: "p")])
        #expect(AssetInUseError.decode(Data(#"{"error":"Conflict"}"#.utf8)) == nil)
    }

    @Test func aServerWithoutTheTrashIsUnsupportedNotAFailure() async throws {
        let server = FakeAssetServer(hasTrash: false)
        server.addAsset("A", url: original)
        let api = server.api("trash-old")
        #expect(try await api.trashAsset("A") == .unsupported)
        #expect(try await api.restoreAsset("A") == .unsupported)
        #expect(APIClient.isMissingRoute(APIError.server(status: 404, message: "Not found")))
        #expect(!APIClient.isMissingRoute(APIError.server(status: 404, message: "Asset not found")))
    }

    // MARK: Agent API

    @Test func theAgentOperationsAreAdvancedWithASchemaAndACall() throws {
        let delete = try #require(AgentOperations.named("assets.delete"))
        let restore = try #require(AgentOperations.named("assets.restore"))
        #expect(delete.tier == .advanced && restore.tier == .advanced)
        #expect(delete.method == .DELETE && delete.path == "/api/v1/assets/{id}")
        #expect(restore.method == .POST && restore.path == "/api/v1/assets/{id}/restore")
        for op in [delete, restore] {
            #expect(!op.paid && op.requires == .signedIn)
            #expect(op.json["call"] == .object(["method": .string(op.method.rawValue), "path": .string(op.path)]))
            #expect(op.paramsSchema["required"] == .array(["id"]))
            #expect(op.paramsSchema["properties"]?["id"]?["x-in"] == "path")
        }
        #expect(delete.errors.contains { $0.contains("`asset_in_use`") })
        #expect(AgentRouter.match(method: "DELETE", path: "/api/v1/assets/abc") != .notFound)
    }

    @Test(.swedish) func theAgentOperationsMapTheServersAnswers() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addAsset("U", url: "/uploads/user/u.png")
        server.saveNode(CanvasNode(id: "n1", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["url": "/uploads/user/u.png"]))
        let api = server.api("trash-agent")

        let deleted = try await AgentAssetOperations.perform("assets.delete", id: "A", api: api)
        #expect(deleted == .object(["deleted": "A", "restore": .object(["method": "POST", "path": "/api/v1/assets/A/restore"])]))
        #expect(try await AgentAssetOperations.perform("assets.restore", id: "A", api: api) == .object(["restored": "A"]))

        // 409 asset_in_use → 422 unprocessable, reason asset_in_use, with usedBy.
        do {
            _ = try await AgentAssetOperations.perform("assets.delete", id: "U", api: api)
            Issue.record("expected 422")
        } catch let e as AgentAPIError {
            #expect(e.code == .unprocessable && e.status == 422 && e.reason == "asset_in_use")
            #expect(e.json["usedBy"] == .array([.object(["kind": "canvasNode", "id": "n1"])]))
            #expect(e.json["error"]?["reason"] == "asset_in_use")
            #expect(e.message.contains("Används av: 1 nod på canvas"))
        }
        // Unknown or not in the trash → 404.
        await #expect(throws: AgentAPIError(.notFound, "No asset with id nope outside the trash.")) {
            _ = try await AgentAssetOperations.perform("assets.delete", id: "nope", api: api)
        }
        await #expect(throws: AgentAPIError(.notFound, "No asset with id A in the trash.")) {
            _ = try await AgentAssetOperations.perform("assets.restore", id: "A", api: api)
        }
        // A server without the trash → 409 not_available.
        let old = FakeAssetServer(hasTrash: false)
        old.addAsset("A", url: original)
        do {
            _ = try await AgentAssetOperations.perform("assets.delete", id: "A", api: old.api("trash-agent-old"))
            Issue.record("expected not_available")
        } catch let e as AgentAPIError {
            #expect(e.code == .notAvailable && e.status == 409)
        }
    }

    // MARK: Events

    @Test func assetsChangedIsDecoded() {
        let frame = #"{"type":"assets:changed","payload":{"workspaceId":"w1","assetIds":["a1"],"change":"trashed"},"timestamp":"x"}"#
        guard case .assetsChanged(let workspace, let ids, let change)? = EventSocket.decode(Data(frame.utf8)) else {
            Issue.record("not decoded"); return
        }
        #expect(workspace == "w1" && ids == ["a1"] && change == "trashed")
    }
}
