import Testing
import Foundation
@testable import SparkKit

/// One triangle as glTF, written by hand.
private enum Triangle {
    static let bin: Data = [Float(0), 0, 0, 1, 0, 0, 0, 1, 0].withUnsafeBufferPointer { Data(buffer: $0) }
    static let dataURI = "data:application/octet-stream;base64," + bin.base64EncodedString()

    static func json(bufferURI: String? = nil, images: [[String: Any]] = [], version: String = "2.0") -> [String: Any] {
        var buffer: [String: Any] = ["byteLength": bin.count]
        if let bufferURI { buffer["uri"] = bufferURI }
        var json: [String: Any] = [
            "asset": ["version": version], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0]]]]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"]],
            "bufferViews": [["buffer": 0, "byteOffset": 0, "byteLength": bin.count]],
            "buffers": [buffer],
        ]
        if !images.isEmpty { json["images"] = images }
        return json
    }

    static func gltf(bufferURI: String? = dataURI, images: [[String: Any]] = [], version: String = "2.0") throws -> Data {
        try JSONSerialization.data(withJSONObject: json(bufferURI: bufferURI, images: images, version: version))
    }

    static func glb(_ json: [String: Any] = json(), version: Int = 2) throws -> Data {
        var j = try JSONSerialization.data(withJSONObject: json)
        while j.count % 4 != 0 { j.append(0x20) }
        var out = Data()
        func u32(_ v: Int) { out.append(contentsOf: withUnsafeBytes(of: UInt32(v).littleEndian, Array.init)) }
        out.append(contentsOf: [0x67, 0x6C, 0x54, 0x46]); u32(version); u32(12 + 8 + j.count + 8 + bin.count)
        u32(j.count); u32(0x4E4F534A); out.append(j)
        u32(bin.count); u32(0x004E4942); out.append(bin)
        return out
    }

    /// Writes `data` as `name` in a folder of its own; the caller removes the folder.
    static func file(_ name: String, _ data: Data) throws -> URL {
        let folder = TestTemp.root.appendingPathComponent("spark-model-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(path: String, body: String)] = []
    func add(_ path: String, _ body: String) { lock.withLock { values.append((path, body)) } }
    var all: [(path: String, body: String)] { lock.withLock { values } }
}

@Suite struct ModelDropRouteTests {
    @Test func aDroppedFileGoesToTheUploadForItsKind() {
        func route(_ name: String) -> CanvasDropRoute { APIClient.canvasDropRoute(for: URL(fileURLWithPath: "/tmp/\(name)")) }
        #expect(route("marble.glb") == .model && route("Scen.GLTF") == .model && route("a.b.glb") == .model)
        #expect(route("bild.png") == .media && route("film.mp4") == .media && route("FOTO.JPG") == .media)
        #expect(route("röst.wav") == .audio && route("musik.mp3") == .audio)
        // The other 3D formats belong to 3D-världar, not the canvas; a model's side files are not models.
        #expect(route("scan.ply") == .unsupported && route("mesh.obj") == .unsupported && route("scene.usdz") == .unsupported)
        #expect(route("scene.bin") == .unsupported && route("glb") == .unsupported && route("model.glb.txt") == .unsupported)
        #expect(APIClient.canvasDropTypes.hasSuffix("GLB, glTF"))
    }

    @Test func modelsAreNeverAnAssetUpload() async throws {
        // `/api/assets/upload` takes pictures and video only; the client refuses before sending.
        let api = APIClient(baseURL: URL(string: "http://model-not-asset")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        #expect(APIClient.uploadMimeType(for: URL(fileURLWithPath: "/tmp/a.glb")) == nil)
        #expect(APIClient.uploadMimeType(for: URL(fileURLWithPath: "/tmp/a.gltf")) == nil)
        await #expect(throws: UploadError.unsupportedType("a.glb")) {
            _ = try await api.upload(files: [URL(fileURLWithPath: "/tmp/a.glb")], workspaceId: "w", projectId: nil)
        }
    }
}

@Suite struct ModelUploadTests {
    static let answer = #"{"data":{"id":"m1","originalName":"tri.glb","url":"/uploads/3d-models/m1.glb","format":"glb"}}"#

    fileprivate static func api(host: String, seen: Requests) -> APIClient {
        StubProtocol.setHandler({ r in
            seen.add(r.url!.path, String(decoding: FakeShotServer.bodyData(r) ?? Data(), as: UTF8.self))
            return (200, answer)
        }, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    @Test func aGLBAndASelfContainedGLTFGoToTheModelLibraryWithTheirTypes() async throws {
        let seen = Requests()
        let api = Self.api(host: "model-upload-ok", seen: seen)
        let glb = try Triangle.file("tri.glb", try Triangle.glb())
        let gltf = try Triangle.file("tri.gltf", try Triangle.gltf())
        defer { Triangle.remove(glb); Triangle.remove(gltf) }

        let model = try await api.uploadWorld3D(glb, workspaceId: "ws-1")
        #expect(model.url == "/uploads/3d-models/m1.glb")
        _ = try await api.uploadWorld3D(gltf, workspaceId: "ws-1")

        let sent = seen.all
        #expect(sent.map(\.path) == ["/api/world3d/upload", "/api/world3d/upload"])
        #expect(sent[0].body.contains(#"name="file"; filename="tri.glb""#) && sent[0].body.contains("Content-Type: model/gltf-binary"))
        #expect(sent[0].body.contains(#"name="workspaceId""#) && sent[0].body.contains("ws-1"))
        #expect(sent[1].body.contains(#"name="file"; filename="tri.gltf""#) && sent[1].body.contains("Content-Type: model/gltf+json"))

        // On the canvas: an image node with the model's address, which is all a reload needs.
        let node = CanvasNode.model3D(url: model.url, name: model.originalName, centredAt: .zero)
        let reloaded = try JSONDecoder().decode(CanvasNode.self, from: try JSONEncoder().encode(node))
        #expect(reloaded.isModel3D && reloaded.url == "/uploads/3d-models/m1.glb" && reloaded.data["filename"] == "tri.glb")
    }

    @Test(.swedish) func aGLTFWithSeparateFilesIsRefusedBeforeAnythingIsSent() async throws {
        let seen = Requests()
        let api = Self.api(host: "model-upload-external", seen: seen)
        let images: [[String: Any]] = [["uri": "wood.png"], ["uri": Triangle.dataURI], ["uri": "https://example.com/a.png"]]
        let gltf = try Triangle.file("scen.gltf", try Triangle.gltf(bufferURI: "scen.bin", images: images))
        // The side file lying next to it does not help: only the one file is uploaded.
        try Triangle.bin.write(to: gltf.deletingLastPathComponent().appendingPathComponent("scen.bin"))
        let glb = try Triangle.file("yttre.glb", try Triangle.glb(Triangle.json(images: [["uri": "wood.png"]])))
        defer { Triangle.remove(gltf); Triangle.remove(glb) }

        let expected = GLTFError.separateFiles(["scen.bin", "wood.png", "https://example.com/a.png"])
        await #expect(throws: expected) { _ = try await api.uploadWorld3D(gltf, workspaceId: "ws-1") }
        await #expect(throws: GLTFError.separateFiles(["wood.png"])) { _ = try await api.uploadWorld3D(glb, workspaceId: "ws-1") }
        #expect(seen.all.isEmpty, "nothing was uploaded")

        #expect(expected.errorDescription
                == "Modellen hänvisar till separata filer (scen.bin, wood.png, https://example.com/a.png) och kan inte visas. Exportera den som GLB, eller som glTF med inbäddade data.")
        #expect(GLTFError.separateFiles(["a", "b", "c", "d"]).errorDescription?.contains("(a, b, c, …)") == true)
    }

    @Test(.swedish) func aFileThatIsNotGLTFIsRefusedBeforeAnythingIsSent() async throws {
        let seen = Requests()
        let api = Self.api(host: "model-upload-bad", seen: seen)
        let html = Data("<!doctype html><html><script>alert(1)</script></html>".utf8)
        let good = try Triangle.glb()
        let cases: [(String, Data, GLTFError)] = [
            ("sida.glb", html, .notGLTF),
            ("sida.gltf", html, .notGLTF),
            ("tom.glb", Data(), .notGLTF),
            ("lista.gltf", Data("[1, 2]".utf8), .notGLTF),
            ("utan-asset.gltf", Data(#"{"scenes": []}"#.utf8), .notGLTF),
            ("etta.glb", try Triangle.glb(version: 1), .unsupportedVersion("1")),
            ("etta.gltf", try Triangle.gltf(version: "1.0"), .unsupportedVersion("1.0")),
            ("huvud.glb", good.prefix(12), .invalid(.truncated)),
            ("kapad.glb", good.prefix(60), .invalid(.truncated)),
        ]
        for (name, data, error) in cases {
            let file = try Triangle.file(name, data)
            defer { Triangle.remove(file) }
            await #expect(throws: error, "\(name)") { _ = try await api.uploadWorld3D(file, workspaceId: "ws-1") }
        }
        // A .gltf over the server's limit (a sparse file: nothing is written).
        let big = try Triangle.file("stor.gltf", Data("{".utf8))
        defer { Triangle.remove(big) }
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(GLTFFile.jsonLimit) + 1)
        try handle.close()
        await #expect(throws: GLTFError.jsonTooLarge) { _ = try await api.uploadWorld3D(big, workspaceId: "ws-1") }
        #expect(seen.all.isEmpty)
        #expect(GLTFFile.jsonLimit == 64 * 1024 * 1024, "the server's GLTF_JSON_MAX_BYTES")
        #expect(GLTFError.jsonTooLarge.errorDescription == "En .gltf-fil får vara högst 64 MB. Exportera modellen som GLB i stället.")
    }

    @Test func theOtherFormatsAreSentAsTheyAre() async throws {
        let seen = Requests()
        let api = Self.api(host: "model-upload-ply", seen: seen)
        let ply = try Triangle.file("scan.ply", Data("ply\nformat ascii 1.0\nend_header\n".utf8))
        defer { Triangle.remove(ply) }
        _ = try await api.uploadWorld3D(ply, workspaceId: "ws-1")
        #expect(seen.all.map(\.path) == ["/api/world3d/upload"])
    }

    @Test func theExportersFilesPassTheCheck() throws {
        for name in ["rutig-kub.glb", "piedestal.glb", "rutig-kub-inbaddad.gltf"] {
            let url = try #require(Bundle.module.url(forResource: "Fixtures/models/\(name)", withExtension: nil))
            #expect(throws: Never.self, "\(name)") { try GLTFFile.checkUploadable(url) }
        }
    }

    @Test(.swedish) func theAlertNamesEachRefusedFileAndWhatToDoInstead() {
        #expect(GLTFFile.refusalMessage([]) == nil)
        #expect(GLTFFile.refusalTitle == "3D-modellen kan inte läggas på canvasen")
        let one = GLTFFile.refusalMessage([("scen.gltf", .separateFiles(["scen.bin"]))])
        #expect(one == "scen.gltf: Modellen hänvisar till separata filer (scen.bin) och kan inte visas. Exportera den som GLB, eller som glTF med inbäddade data.")
        let two = GLTFFile.refusalMessage([("a.gltf", .separateFiles(["a.bin"])), ("b.glb", .notGLTF)])
        #expect(two?.split(separator: "\n").count == 2 && two?.hasSuffix("b.glb: Filen är inte en glTF-modell.") == true)
    }
}

/// Against a real server (free endpoints only: the model upload and the canvas): a GLB and a
/// self-contained glTF go up, are read back from the address the canvas node keeps, and the
/// node survives a save and a reload of the canvas. The server refuses on its own what the app
/// refuses before sending.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveModelUploadTests {
    @Test func modelsGoUpAreShownAndSurviveAReload() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live model test")

        var nodes: [CanvasNode] = []
        for (name, data) in [("Triangel åäö.glb", try Triangle.glb()), ("tri.gltf", try Triangle.gltf())] {
            let file = try Triangle.file(name, data)
            defer { Triangle.remove(file) }
            let model = try await api.uploadWorld3D(file, workspaceId: workspace.id)
            print("TESTFILE", model.url)
            #expect(model.originalName == name && GLTFFile.isModel(model.url))
            let remote = try #require(api.resolveMediaURL(model.url))
            #expect(try await GLTFLoader.load(from: remote).triangleCount == 1)
            let (_, response) = try await URLSession.shared.data(from: remote)
            let http = try #require(response as? HTTPURLResponse)
            #expect(http.value(forHTTPHeaderField: "X-Content-Type-Options") == "nosniff")
            #expect(http.value(forHTTPHeaderField: "Content-Type") == APIClient.world3dTypes[remote.pathExtension])
            nodes.append(.model3D(url: model.url, name: model.originalName, centredAt: CGPoint(x: 400 * nodes.count, y: 0)))
        }
        #expect(try await api.world3dModels(workspaceId: workspace.id).filter { World3DViewing.of(format: $0.format, hasSceneData: $0.hasSceneData) == .gltf }.count >= 2)

        try await api.saveCanvasChanges(projectId: project.id, upsert: nodes, remove: [])
        let reloaded = try await api.canvasNodes(projectId: project.id).filter(\.isModel3D)
        #expect(Set(reloaded.compactMap(\.url)) == Set(nodes.compactMap(\.url)))
        for node in reloaded {
            let remote = try #require(node.url.flatMap(api.resolveMediaURL))
            #expect(try await GLTFLoader.load(from: remote).triangleCount == 1)
        }

        // Past the app's own check (as another client would send it): the server says no.
        let fields = ["workspaceId": workspace.id]
        for (name, data) in [("scen.gltf", try Triangle.gltf(bufferURI: "scen.bin")),
                             ("sida.glb", Data("<!doctype html><html></html>".utf8))] {
            let file = try Triangle.file(name, data)
            defer { Triangle.remove(file) }
            do {
                let _: World3DModelDetail = try await api.uploadMultipart(path: "/api/world3d/upload", fileField: "file", files: [file],
                                                                          fields: fields, allowedTypes: APIClient.world3dTypes)
                Issue.record("\(name) was accepted")
            } catch let APIError.server(status, message, _) {
                #expect(status == 400, "\(name): \(message)")
            }
        }
    }
}
