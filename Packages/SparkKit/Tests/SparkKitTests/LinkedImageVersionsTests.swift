import Foundation
import Testing
import CoreGraphics
@testable import SparkKit

/// Reads a text field out of a multipart request, as a test's fake server needs it.
enum MultipartBody {
    /// The value of the text field `name`; nil when the request has no such field.
    static func field(_ name: String, in request: URLRequest) -> String? {
        let text = String(decoding: FakeShotServer.bodyData(request) ?? Data(), as: UTF8.self)
        guard let head = text.range(of: "name=\"\(name)\"\r\n\r\n") else { return nil }
        let rest = text[head.upperBound...]
        return rest.range(of: "\r\n").map { String(rest[..<$0.lowerBound]) }
    }
}

/// A fake server with what "Redigera i Glimmer/Photoshop" touches: uploads (each one makes an
/// asset of its own, as `POST /api/assets/upload` does), `/assets/lookup`, `/assets/of-url`
/// (the asset a URL is a version of, following a split history back) and the asset versions.
final class FakeAssetServer: @unchecked Sendable {
    struct Asset { let id: String; let url: String }
    struct Version { let assetId: String; let version: Int; let url: String; let metadata: [String: String] }

    private let lock = NSLock()
    private var assets: [Asset] = []
    private var versions: [Version] = []
    private var uploads = 0
    /// False: a server from before `/assets/of-url` (the path falls through to `/assets/:id`).
    let hasOfURL: Bool
    /// False: a server from before the asset trash (its policy answers 404 `Not found`).
    let hasTrash: Bool
    private(set) var requests: [String] = []
    /// For each upload, the `autoAnalyze` field it sent (nil: none, so the server's setting decides).
    private(set) var uploadAutoAnalyze: [String?] = []
    private(set) var trashed: Set<String> = []
    /// The saved canvas (`PATCH /api/projects/:id/canvas`): node id → the URLs it shows.
    private var canvas: [String: [String]] = [:]

    init(hasOfURL: Bool = true, hasTrash: Bool = true) { self.hasOfURL = hasOfURL; self.hasTrash = hasTrash }

    var trashedAssets: Set<String> { lock.withLock { trashed } }
    /// What the canvas's own save would have sent after an edit.
    func saveNode(_ node: CanvasNode) { lock.withLock { canvas[node.id] = [node.url, node.thumbnailUrl].compactMap { $0 } } }

    /// As the server: what uses an asset (the saved canvas, another asset's versions).
    private func uses(of a: Asset) -> [[String: Any]] {
        var uses: [[String: Any]] = canvas.filter { $0.value.contains(a.url) }.map { ["kind": "canvasNode", "id": $0.key] }
        uses += versions.filter { $0.assetId != a.id && $0.url == a.url }.map { ["kind": "assetVersion", "id": "\($0.assetId)-v\($0.version)", "assetId": $0.assetId] }
        return uses
    }

    func addAsset(_ id: String, url: String) { lock.withLock { assets.append(Asset(id: id, url: url)) } }
    func addVersion(_ assetId: String, url: String, _ metadata: [String: String]) {
        lock.withLock {
            let n = (versions.filter { $0.assetId == assetId }.map(\.version).max() ?? 0) + 1
            versions.append(Version(assetId: assetId, version: n, url: url, metadata: metadata))
        }
    }
    func versions(of assetId: String) -> [Version] { lock.withLock { versions.filter { $0.assetId == assetId } } }
    func asset(withURL url: String) -> Asset? { lock.withLock { assets.first { $0.url == url } } }
    var allVersions: [Version] { lock.withLock { versions } }

    func api(_ host: String) -> APIClient {
        StubProtocol.setHandler({ [self] r in handle(r) }, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    private func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
    private func assetJSON(_ a: Asset) -> [String: Any] { ["id": a.id, "type": "image", "url": a.url] }
    private func versionJSON(_ v: Version) -> [String: Any] {
        ["id": "\(v.assetId)-v\(v.version)", "assetId": v.assetId, "version": v.version, "url": v.url, "width": 10, "height": 10,
         "metadata": v.metadata, "status": "active", "createdAt": "2026-11-15T10:00:00.000Z"]
    }

    private func handle(_ r: URLRequest) -> (Int, String) {
        let path = r.url?.path() ?? ""
        let method = r.httpMethod ?? "GET"
        let query = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = { (name: String) in query.first { $0.name == name }?.value ?? "" }
        return lock.withLock { () -> (Int, String) in
            requests.append("\(method) \(path)")
            switch (method, path) {
            case ("POST", "/api/assets/upload"):
                uploads += 1
                uploadAutoAnalyze.append(MultipartBody.field(AssetUploadKind.autoAnalyzeField, in: r))
                let url = "/uploads/user/upload-\(uploads).png"
                assets.append(Asset(id: "upload-asset-\(uploads)", url: url))
                return (200, json(["data": [["url": url, "filename": "x.png", "mimeType": "image/png", "size": 1]]]))
            case ("GET", "/api/assets/lookup"):
                guard let a = assets.first(where: { $0.url == q("url") && !trashed.contains($0.id) }) else { return (404, #"{"error":"Asset not found"}"#) }
                return (200, json(["data": assetJSON(a)]))
            case ("GET", "/api/assets/of-url") where hasOfURL:
                guard let a = ofURL(q("url")) else { return (404, #"{"error":"Asset not found"}"#) }
                return (200, json(["data": assetJSON(a)]))
            case ("GET", "/api/assets/of-url"):
                return (500, #"{"error":"Internal server error"}"#)   // "of-url" taken as an asset id
            default:
                break
            }
            let parts = path.split(separator: "/").map(String.init)   // api assets :id versions
            if method == "PATCH", parts.count == 4, parts[1] == "projects", parts[3] == "canvas" {
                let body = AudioStubProtocol.body(r)
                for n in body["upsert"] as? [[String: Any]] ?? [] {
                    let data = n["data"] as? [String: Any] ?? [:]
                    canvas[n["id"] as? String ?? ""] = [data["url"], data["thumbnailUrl"]].compactMap { $0 as? String }
                }
                for id in body["remove"] as? [String] ?? [] { canvas[id] = nil }
                return (200, json(["data": ["ok": true]]))
            }
            if parts.count >= 3, parts[1] == "assets", method == "DELETE" || (method == "POST" && parts.last == "restore") {
                let id = parts[2]
                if parts.count == 5, parts[3] == "versions" {   // DELETE a version
                    let before = versions.count
                    versions.removeAll { "\($0.assetId)-v\($0.version)" == parts[4] }
                    return before == versions.count ? (404, #"{"error":"Version not found"}"#) : (200, #"{"message":"Version deleted"}"#)
                }
                guard hasTrash else { return (404, #"{"error":"Not found"}"#) }
                guard let a = assets.first(where: { $0.id == id }) else { return (404, #"{"error":"Asset not found"}"#) }
                if method == "POST" {
                    guard trashed.remove(id) != nil else { return (404, #"{"error":"Asset not in the trash"}"#) }
                    return (200, json(["data": assetJSON(a)]))
                }
                guard !trashed.contains(id) else { return (404, #"{"error":"Asset not found"}"#) }
                let used = uses(of: a)
                if !used.isEmpty { return (409, json(["error": "asset_in_use", "message": "in use", "usedBy": used])) }
                trashed.insert(id)
                return (200, json(["data": ["id": id]]))
            }
            if parts.count == 4, parts[1] == "assets", parts[3] == "versions" {
                let id = parts[2]
                if method == "GET" {
                    return (200, json(["data": versions.filter { $0.assetId == id }.map(versionJSON)]))
                }
                let body = AudioStubProtocol.body(r)
                let n = (versions.filter { $0.assetId == id }.map(\.version).max() ?? 0) + 1
                let meta = (body["metadata"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
                let v = Version(assetId: id, version: n, url: body["url"] as? String ?? "", metadata: meta)
                versions.append(v)
                return (201, json(["data": versionJSON(v)]))
            }
            return (404, #"{"error":"not found"}"#)
        }
    }

    /// As the server: the asset `url` is a version of (not one keeping its own URL as its first
    /// version), followed back while that asset's URL is a version of another; else by URL.
    private func ofURL(_ url: String) -> Asset? {
        var found: Asset?
        var seen = Set<String>()
        var current = url
        while let owner = versions.first(where: { v in
            v.url == current && !seen.contains(v.assetId) && assets.first(where: { $0.id == v.assetId })?.url != current
        }).flatMap({ v in assets.first { $0.id == v.assetId } }) {
            seen.insert(owner.id)
            found = owner
            current = owner.url
        }
        return found ?? assets.first { $0.url == url }
    }
}

@MainActor
@Suite(.serialized) struct LinkedImageVersionsTests {
    let original = "/uploads/generated/original.png"

    /// One save from the linked app: uploaded (an asset of its own), then recorded.
    private func save(_ api: APIClient, _ versions: LinkedImageVersions) async throws -> LinkedImageVersions.Outcome {
        let file = TestTemp.root.appendingPathComponent("linked-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }   // before the write: also a write that fails half-way
        try encodedImage(.png, width: 40, height: 20).write(to: file)
        let url = try #require(try await api.upload(files: [file], workspaceId: "w", projectId: "p").first?.url)
        return await versions.record(uploadedURL: url, size: CGSize(width: 40, height: 20))
    }

    private func imageNode(_ data: [String: JSONValue]) -> CanvasNode {
        CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 300, data: data)
    }

    /// Two saves, Flimmer quits, the node is opened in Glimmer again, one more save: every
    /// version is on the image's original asset, none on the assets the uploads made.
    @Test func aRestartInTheMiddleOfEditsKeepsEveryVersionOnTheOriginalAsset() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        let api = server.api("linked-restart")

        // First session. The node, like every generated image, has no assetId.
        let canvas1 = CanvasModel(nodes: [imageNode(["url": .string(original)])])
        let first = await LinkedImageVersions.link(try #require(canvas1.nodesByID["img"]), editedIn: "glimmer", api: api,
                                                   canvas: canvas1, originalSize: CGSize(width: 40, height: 20))
        #expect(first.assetId == "A")
        #expect(canvas1.nodesByID["img"]?.data["assetId"]?.stringValue == "A", "recorded on the node when linked")
        #expect(!canvas1.canUndo, "remembering the asset is not an undo step")
        for _ in 0..<2 {
            guard case .version(let v) = try await save(api, first) else { Issue.record("no version"); return }
            #expect(v.assetId == "A")
        }
        #expect(canvas1.canUndo)
        #expect(canvas1.nodesByID["img"]?.url == "/uploads/user/upload-2.png")

        // Restart: a new canvas with the nodes as they were saved, a new link.
        let canvas2 = CanvasModel(nodes: Array(canvas1.nodesByID.values))
        let second = await LinkedImageVersions.link(try #require(canvas2.nodesByID["img"]), editedIn: "glimmer", api: api,
                                                    canvas: canvas2, originalSize: CGSize(width: 40, height: 20))
        #expect(second.assetId == "A")
        guard case .version(let v3) = try await save(api, second) else { Issue.record("no version"); return }
        #expect(v3.assetId == "A" && v3.version == 4)

        #expect(server.versions(of: "A").map(\.url) == [original, "/uploads/user/upload-1.png", "/uploads/user/upload-2.png",
                                                         "/uploads/user/upload-3.png"])
        #expect(server.versions(of: "A").first?.metadata["source"] == "original", "the original is recorded once")
        // Each version says which save it is, also across the restart: "Glimmer", "Glimmer 2", "Glimmer 3".
        #expect(server.versions(of: "A").map { $0.metadata["name"] } == [nil, "Glimmer", "Glimmer 2", "Glimmer 3"])
        #expect(v3.savedName == "Glimmer 3")
        #expect(Set(server.allVersions.map(\.assetId)) == ["A"], "nothing on the uploads' own assets")
        #expect(canvas2.nodesByID["img"]?.data["assetId"]?.stringValue == "A")
    }

    /// A node edited before the fix: its URL is the latest save, it has no assetId, and its
    /// versions are on the original asset. It is resolved to that asset, not the upload's, and
    /// the asset is written into the node.
    @Test func aLegacyNodeWithoutAssetIdIsResolvedToItsOriginalAsset() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addAsset("U1", url: "/uploads/user/old-1.png")
        server.addAsset("U2", url: "/uploads/user/old-2.png")
        server.addVersion("A", url: original, ["source": "original"])
        server.addVersion("A", url: "/uploads/user/old-1.png", ["editedIn": "glimmer"])
        server.addVersion("A", url: "/uploads/user/old-2.png", ["editedIn": "glimmer"])
        let api = server.api("linked-legacy")
        let legacy = imageNode(["url": .string("/uploads/user/old-2.png"), "previousUrl": .string("/uploads/user/old-1.png"),
                                "assetVersion": .number(3)])

        // What the old code did: the latest upload's asset.
        #expect(await api.assetId(for: legacy) == "U2")
        #expect(await api.originalAssetId(for: legacy) == "A")

        let canvas = CanvasModel(nodes: [legacy])
        let link = await LinkedImageVersions.link(legacy, editedIn: "photoshop", api: api, canvas: canvas, originalSize: nil)
        #expect(link.assetId == "A")
        #expect(canvas.nodesByID["img"]?.data["assetId"]?.stringValue == "A", "persisted the first time")
        #expect(!canvas.canUndo)
        guard case .version(let v) = try await save(api, link) else { Issue.record("no version"); return }
        #expect(v.assetId == "A" && v.version == 4 && v.metadata?["editedIn"]?.stringValue == "photoshop")
        #expect(server.versions(of: "A").count == 4, "the original is already there: not recorded again")
        #expect(server.versions(of: "U2").isEmpty)
    }

    /// A history an older client already split (versions on A, then on the upload U2 whose own
    /// URL is a version of A) still resolves to A.
    @Test func anAlreadySplitHistoryResolvesToTheFirstAsset() async throws {
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addAsset("U1", url: "/uploads/user/old-1.png")
        server.addAsset("U2", url: "/uploads/user/old-2.png")
        server.addVersion("A", url: original, ["source": "original"])
        server.addVersion("A", url: "/uploads/user/old-1.png", ["editedIn": "glimmer"])
        server.addVersion("U1", url: "/uploads/user/old-1.png", ["source": "original"])
        server.addVersion("U1", url: "/uploads/user/old-2.png", ["editedIn": "glimmer"])
        let api = server.api("linked-split")
        #expect(await api.originalAssetId(for: imageNode(["url": .string("/uploads/user/old-2.png")])) == "A")
    }

    /// A server without `/assets/of-url`: the previous picture's asset, when it has the current
    /// picture as a version; otherwise the plain lookup (an image never edited).
    @Test func aServerWithoutOfURLFallsBackToThePreviousPicture() async throws {
        let server = FakeAssetServer(hasOfURL: false)
        server.addAsset("A", url: original)
        server.addAsset("U1", url: "/uploads/user/old-1.png")
        server.addVersion("A", url: original, ["source": "original"])
        server.addVersion("A", url: "/uploads/user/old-1.png", ["editedIn": "glimmer"])
        let api = server.api("linked-old-server")
        let edited = imageNode(["url": .string("/uploads/user/old-1.png"), "previousUrl": .string(original)])
        #expect(await api.originalAssetId(for: edited) == "A")
        #expect(await api.originalAssetId(for: imageNode(["url": .string(original)])) == "A")
        #expect(await api.originalAssetId(for: imageNode(["url": .string("/uploads/none.png")])) == nil)
        #expect(await api.originalAssetId(for: imageNode(["url": .string("/x"), "assetId": .string("stored")])) == "stored")
    }

    /// No asset (an external URL): the node points at each upload, keeping the previous URL.
    @Test func withoutAnAssetTheNodePointsAtTheUpload() async throws {
        let server = FakeAssetServer()
        let api = server.api("linked-no-asset")
        let canvas = CanvasModel(nodes: [imageNode(["url": .string("https://example.com/a.png")])])
        let link = await LinkedImageVersions.link(try #require(canvas.nodesByID["img"]), editedIn: "glimmer", api: api,
                                                  canvas: canvas, originalSize: nil)
        #expect(link.assetId == nil && canvas.nodesByID["img"]?.data["assetId"] == nil)
        guard case .pointedAt(let url, nil) = try await save(api, link) else { Issue.record("expected the upload's URL"); return }
        #expect(canvas.nodesByID["img"]?.url == url)
        #expect(canvas.nodesByID["img"]?.data["previousUrl"]?.stringValue == "https://example.com/a.png")
        #expect(server.allVersions.isEmpty)
        canvas.remove(["img"])
        #expect(await link.record(uploadedURL: "/uploads/user/late.png", size: nil).isNodeGone)
    }
}

extension LinkedImageVersions.Outcome {
    var isNodeGone: Bool { if case .nodeGone = self { true } else { false } }
}
