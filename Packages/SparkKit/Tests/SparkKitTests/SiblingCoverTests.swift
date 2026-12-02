import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

// "Flimmer, gör ett omslag till det här avsnittet": Glimmer (and Jämmer for the waveform) as
// fakes on loopback ports, the cover flow, the 1400 px retry, the paid gate and the one undo
// step on the canvas. Nothing here reaches the real apps or a server, and no request carries
// allowPaid: true (every steps body is checked).

/// Glimmer's operations as it lists them (shape of GET /api/v1/operations), trimmed.
let fakeGlimmerOperations: JSONValue = {
    func schema(_ props: [String: JSONValue], required: [String] = []) -> JSONValue {
        .object(["type": "object", "properties": .object(props), "required": .array(required.map(JSONValue.string))])
    }
    let text: JSONValue = .object(["type": "string"])
    let id: JSONValue = .object(["type": "string", "x-in": "path"])
    func endpoint(_ name: String, _ method: String, _ path: String) -> JSONValue {
        .object(["name": .string(name), "description": .string("\(name) (endpoint)"), "params": schema(["id": id], required: ["id"]),
                 "paid": false, "undoable": false, "startsJob": false,
                 "call": .object(["method": .string(method), "path": .string("/api/v1/documents/{id}/\(path)")])])
    }
    return .object(["operations": .array([
        .object(["name": "add_text", "description": "Add a text layer.",
                 "params": schema(["text": text, "color": text, "size": .object(["type": "number"]), "bold": .object(["type": "boolean"]),
                                   "x": .object(["type": "number"]), "y": .object(["type": "number"]),
                                   "position": .object(["type": "string", "enum": .array(["top", "center", "bottom"])])], required: ["text", "position"]),
                 "paid": false, "undoable": true, "startsJob": false]),
        .object(["name": "add_waveform", "description": "Draw the waveform of the sound open in Jämmer.",
                 "params": schema(["document": text, "color": text, "height": .object(["type": "number"]), "width": .object(["type": "number"]),
                                   "bars": .object(["type": "number"]),
                                   "style": .object(["type": "string", "enum": .array(["bars", "wave"])]),
                                   "position": .object(["type": "string", "enum": .array(["center", "top", "bottom"])])]),
                 "paid": false, "undoable": true, "startsJob": false]),
        .object(["name": "generate_layer", "description": "Generate a new image from a text prompt as a new layer.",
                 "params": schema(["prompt": text], required: ["prompt"]), "paid": true, "undoable": true, "startsJob": true]),
        .object(["name": "apply_filter", "description": "Apply a filter.",
                 "params": schema(["type": text, "params": .object(["type": "object"])], required: ["type"]),
                 "paid": false, "undoable": true, "startsJob": false]),
        endpoint("export", "POST", "export"), endpoint("image", "GET", "image"),
        endpoint("undo", "POST", "undo"), endpoint("redo", "POST", "redo"),
    ])])
}()

/// A black square JPEG of `side` pixels (what Glimmer's podcast-cover export gives).
func coverJPEG(side: Int) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    CGImageDestinationFinalize(dest)
    return data as Data
}

actor FakeGlimmerState {
    var created: [(query: String?, body: JSONValue)] = []
    var stepBodies: [JSONValue] = []
    var exportBodies: [JSONValue] = []
    /// `add_image` requests (POST …/layers): the query, the Content-Type and the bytes.
    var layers: [(query: [String: String], contentType: String?, body: Data)] = []
    /// Every request in the order it came: "create", "layers", "steps:<ops>", "export".
    var order: [String] = []
    /// `add_image` answers 422 bad_image.
    var layersFail = false
    func setLayersFail(_ v: Bool) { layersFail = v }
    func layer(_ q: [String: String], _ type: String?, _ body: Data) { layers.append((q, type, body)); order.append("layers") }
    func note(_ what: String) { order.append(what) }
    /// 3000 px can't get under the limit: 422 over_byte_limit unless `size` is 1400.
    var overLimitAt3000 = false
    /// Answer steps with a job (202), as a paid or async request is answered.
    var stepsAsJob = false
    var jobPolls = 0
    /// The export answers 500 (Glimmer could not render the cover).
    var exportFails = false
    func setExportFails(_ v: Bool) { exportFails = v }
    func setOverLimit(_ v: Bool) { overLimitAt3000 = v }
    func setStepsAsJob(_ v: Bool) { stepsAsJob = v }
    func create(_ q: String?, _ b: JSONValue) { created.append((q, b)) }
    func steps(_ b: JSONValue) { stepBodies.append(b) }
    func export(_ b: JSONValue) { exportBodies.append(b) }
    func poll() -> Int { jobPolls += 1; return jobPolls }
}

/// The fake's two exports, made once per process: encoding a 3000² and
/// a 1400² JPEG at every start of the fake took a core at the start of the run.
let fakeGlimmerCovers = (big: coverJPEG(side: 3000), small: coverJPEG(side: 1400))

func startFakeGlimmer(_ state: FakeGlimmerState) async throws -> FakeSibling {
    let (big, small) = fakeGlimmerCovers
    return try await FakeSibling.start(appName: "Glimmer") { r in
        let json = (try? JSONDecoder().decode(JSONValue.self, from: r.body)) ?? .null
        func results(_ body: JSONValue) -> JSONValue {
            guard case .array(let steps)? = body["steps"] else { return .array([]) }
            return .array(steps.enumerated().map { i, s in .object(["index": .number(Double(i)), "op": s["op"] ?? .null, "status": "done"]) })
        }
        switch (r.method, r.path) {
        case ("GET", "/api/v1/operations"): return .json(fakeGlimmerOperations)
        case ("POST", "/api/v1/documents"):
            await state.note("create")
            await state.create(r.query["name"], json)
            return .json(.object(["document": .object(["id": "cover-doc", "width": 3000, "height": 3000])]), status: 201)
        case ("POST", "/api/v1/documents/cover-doc/layers"):
            await state.layer(r.query, r.header("content-type"), r.body)
            if await state.layersFail {
                return .json(.object(["error": .object(["code": "unprocessable", "reason": "bad_image", "message": "Glimmer can't read this image."])]), status: 422)
            }
            // The title graphic's layer by its name (Titelgrafik ur Flimmer), the still's otherwise.
            let name = r.query["name"] ?? "Image"
            let id = name.contains("Titel") || name.contains("Title") ? "layer-title" : "layer-still"
            return .json(.object(["layer": .object(["id": .string(id), "name": .string(name),
                                                    "bounds": .object(["x": 0, "y": 0, "width": 3000, "height": 3000])]),
                                  "document": .object(["id": "cover-doc"])]), status: 201)
        case ("POST", "/api/v1/documents/cover-doc/steps"):
            if case .array(let list)? = json["steps"] { await state.note("steps:" + list.compactMap { $0["op"]?.stringValue }.joined(separator: ",")) }
            await state.steps(json)
            if await state.stepsAsJob {
                return .json(.object(["job": .object(["id": "gjob", "kind": "steps", "document": "cover-doc", "status": "running", "progress": 0])]), status: 202)
            }
            return .json(.object(["results": results(json), "document": .object(["id": "cover-doc"])]))
        case ("GET", "/api/v1/jobs/gjob"):
            let n = await state.poll()
            let body = await state.stepBodies.last ?? .null
            return .json(.object(["job": .object(["id": "gjob", "kind": "steps", "status": n < 2 ? "running" : "done", "progress": n < 2 ? 0.5 : 1,
                                                  "result": .object(["results": results(body)])])]))
        case ("POST", "/api/v1/documents/cover-doc/export"):
            await state.note("export")
            await state.export(json)
            if await state.exportFails {
                return .json(.object(["error": .object(["code": "internal", "message": "The cover could not be rendered."])]), status: 500)
            }
            if await state.overLimitAt3000, json["size"] != 1400 {
                return .json(.object(["error": .object(["code": "unprocessable", "reason": "over_byte_limit",
                                                        "message": "The cover can't get under 512000 bytes: the smallest is 600000 bytes."])]), status: 422)
            }
            return AgentHTTPResponse(status: 200, contentType: "image/jpeg", body: json["size"] == 1400 ? small : big)
        default:
            return .json(.object(["error": .object(["code": "not_found", "message": .string("No route \(r.method) \(r.path)")])]), status: 404)
        }
    }
}

/// Records what the cover flow asked Flimmer to import.
actor FakeCoverImports {
    var imports: [(image: CoverImage, fileName: String, episode: CoverEpisode)] = []
    func add(_ i: CoverImage, _ f: String, _ e: CoverEpisode) -> (url: String, assetId: String?, nodeId: String) {
        imports.append((i, f, e))
        return ("/uploads/user/cover-\(imports.count).jpg", "asset-\(imports.count)", "node-\(imports.count)")
    }
}

/// What the cover's undo step asked the server to do. `hasTrash: false` is a server from before
/// the asset trash. Like the server, the trash refuses an asset the saved canvas still shows,
/// or that is the project picture.
actor FakeCoverAssets: CoverAssetEditing {
    var log: [String] = []
    var projectImage: String? = "/uploads/user/old.png"
    var assetProject: [String: String?] = [:]
    let hasTrash: Bool
    var trashed: Set<String> = []
    /// The node ids the server's saved canvas has that show the upload.
    var savedNodes: Set<String> = []
    init(hasTrash: Bool = true) { self.hasTrash = hasTrash }
    func saveCanvasChanges(projectId: String, upsert: [CanvasNode], remove: [String]) async throws {
        log.append("canvas save -\(remove.joined(separator: ","))")
        for n in upsert where n.url == "/uploads/user/cover.jpg" { savedNodes.insert(n.id) }
        savedNodes.subtract(remove)
    }
    func saved(_ nodeId: String) { savedNodes.insert(nodeId) }
    func trashAsset(_ assetId: String) async throws -> AssetTrashOutcome {
        guard hasTrash else { log.append("trash \(assetId): no route"); return .unsupported }
        var uses = savedNodes.map { AssetUse(kind: "canvasNode", id: $0) }
        if projectImage == "/uploads/user/cover.jpg" { uses.append(AssetUse(kind: "projectImage", id: "p1")) }
        if !uses.isEmpty { log.append("trash \(assetId): in use"); throw AssetInUseError(usedBy: uses) }
        log.append("trash \(assetId)")
        trashed.insert(assetId)
        return .done
    }
    func restoreAsset(_ assetId: String) async throws -> AssetTrashOutcome {
        guard hasTrash else { log.append("restore \(assetId): no route"); return .unsupported }
        log.append("restore \(assetId)")
        trashed.remove(assetId)
        return .done
    }
    func uploadCover(_ file: URL, workspaceId: String, projectId: String) async throws -> (url: String, assetId: String?) {
        log.append("upload \(file.lastPathComponent) \(try Data(contentsOf: file).count)")
        assetProject["asset-9"] = projectId
        return ("/uploads/user/cover.jpg", "asset-9")
    }
    func setAssetProject(_ assetId: String, projectId: String?) async throws {
        log.append("asset \(assetId) → \(projectId ?? "none")")
        assetProject[assetId] = projectId
    }
    func projectImage(projectId: String) async throws -> String? { projectImage }
    func replaceProjectImage(projectId: String, with url: String?) async throws {
        log.append("project image \(url ?? "none")")
        projectImage = url
    }
}

let episode1 = CoverEpisode(title: "Avsnitt 1", storyId: "story-1", sceneIds: ["scene-1"])

@Suite(.serialized, .swedish) struct SiblingCoverTests {
    struct Setup {
        var glimmer: FakeSibling
        var glimmerState: FakeGlimmerState
        var jammer: FakeSibling?
        var jammerState: FakeJammerState
        var glimmerSibling: Sibling
        var jammerSibling: Sibling
        var directory: SiblingDirectory
        var tools: SiblingToolSet
        var imports: FakeCoverImports
        func stop() { glimmer.stop(); jammer?.stop() }
    }

    func setUp(jammerRunning: Bool = true) async throws -> Setup {
        let gState = FakeGlimmerState(), jState = FakeJammerState()
        let glimmer = try await startFakeGlimmer(gState)
        let jammer = jammerRunning ? try await startFakeJammer(jState) : nil
        var jPort = jammer?.port ?? 0
        if jammer == nil { jPort = try await closedPort() }
        let gSibling = Sibling(slug: "glimmer", appName: "Glimmer", displayName: "Glimmer", bundleIdentifier: "com.brattoo.glimmer", ports: [glimmer.port])
        let jSibling = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer", ports: [jPort])
        let directory = SiblingDirectory.forTests()
        let (catalog, _) = await SiblingCatalog.load(from: [gSibling, jSibling], directory: directory)
        let tools = catalog.everything
        return Setup(glimmer: glimmer, glimmerState: gState, jammer: jammer, jammerState: jState, glimmerSibling: gSibling,
                     jammerSibling: jSibling, directory: directory, tools: tools, imports: FakeCoverImports())
    }

    static let episodeWAV = Data("RIFF....WAVEfmt episode".utf8)

    func roundTrip(_ s: Setup, audio: Data? = episodeWAV) -> SiblingRoundTrip {
        var rt = SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: s.directory) { _ in throw SiblingError.noClip }
        let imports = s.imports
        var flow = SiblingCoverFlow(directory: s.directory, episode: episode1, episodeAudio: { audio }) { image, name, episode in
            await imports.add(image, name, episode)
        }
        flow.jammer = s.jammerSibling
        rt.cover = flow
        return rt
    }

    func jammerRequests(_ s: Setup) async -> Int { await s.jammer?.log.requests.count ?? 0 }

    /// No test may send allowPaid: true, to Glimmer or to Jämmer.
    func expectNothingPaid(_ s: Setup) async {
        for body in await s.glimmerState.stepBodies { #expect(body["allowPaid"] == false) }
        for body in await s.jammerState.stepBodies { #expect(body["allowPaid"] == false) }
        let jammerLog = await s.jammer?.log.requests ?? []
        for r in await s.glimmer.log.requests + jammerLog {
            #expect(!String(decoding: r.body, as: UTF8.self).contains("\"allowPaid\":true"), "\(r.path)")
        }
    }

    // MARK: Discovery and tools

    @Test(.swedish) func glimmerIsFoundByItsAppNameAndCalledLikeAnAgent() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let jammerPort = try #require(s.jammer?.port)
        let closed = try await closedPort()
        let glimmer = Sibling(slug: "glimmer", appName: "Glimmer", displayName: "Glimmer", bundleIdentifier: "x",
                              ports: [closed, jammerPort, s.glimmer.port])
        let directory = SiblingDirectory.forTests()
        #expect(await directory.port(of: glimmer) == s.glimmer.port, "Jämmer on a guessed port is skipped")
        #expect(await directory.probed == [closed, jammerPort, s.glimmer.port])
        for r in await s.glimmer.log.requests {
            #expect(r.header("x-glimmer-agent") == "1" && r.header("x-sibling") == "flimmer" && r.header("origin") == nil, "\(r.path)")
        }
        #expect(Sibling.glimmer.notRunningMessage == "Glimmer kör inte.")
        #expect(Sibling.glimmer.ports == [9001] + Array(9101...9119) && Sibling.glimmer.bundleIdentifier == "com.brattoo.glimmer")
    }

    @Test func glimmersOperationsBecomeToolsBesideJammers() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let names = s.tools.tools.map(\.name)
        #expect(names.contains("glimmer_add_text") && names.contains("glimmer_add_waveform") && names.contains("glimmer_generate_layer"))
        #expect(names.contains("jammer_gain") && names.contains("jammer_echo"), "a turn can use both")
        for gone in ["glimmer_export", "glimmer_image", "glimmer_undo", "glimmer_redo"] {
            #expect(!names.contains(gone), "\(gone): Flimmer exports the cover itself, on a new document")
        }
        #expect(s.tools.entry(forTool: "glimmer_add_text")?.sibling.slug == "glimmer")
        #expect(s.tools.entry(forTool: "glimmer_generate_layer")?.operation.paid == true)
        // Description and params pass through unchanged.
        let text = try #require(s.tools.tools.first { $0.name == "glimmer_add_text" })
        #expect(text.description == "Add a text layer.")
        #expect(text.parameters["required"] == .array(["text", "position"]))
        #expect(SiblingCallDescription.title(tool: "glimmer_add_text") == "Glimmer: add text")
    }

    @Test func aMixedTurnIsCheckedAsAWholeBeforeAnythingIsSent() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let before = (await s.glimmer.log.requests.count, await jammerRequests(s))
        let calls = [SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 3]),
                     SiblingCall(id: "t", tool: "glimmer_add_text", args: ["text": "Avsnitt 1"]),   // position missing
                     SiblingCall(id: "x", tool: "glimmer_nope")]
        let outcome = await roundTrip(s).run(calls, tools: s.tools, clip: original(), allowPaid: false)
        #expect(outcome.results.map(\.id) == ["g", "t", "x"])
        #expect(outcome.results.allSatisfy { $0.result["status"] == "skipped" })
        #expect(outcome.invalid.map(\.tool) == ["glimmer_add_text", "glimmer_nope"])
        #expect(outcome.summary.contains("”position” saknas men krävs."))
        #expect(await s.glimmer.log.requests.count == before.0, "not a single request to Glimmer")
        let jammerAfter = await jammerRequests(s)
        #expect(jammerAfter == before.1, "nor to Jämmer")
        #expect(await s.imports.imports.isEmpty)
    }

    // MARK: The cover

    /// The pilot: the episode's audio to Jämmer, a 3000 × 3000 cover with its waveform and title
    /// in Glimmer, the export, and the cover back to Flimmer.
    @Test func coverWithTheWaveformFromJammer() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let calls = SiblingCoverFlow.defaultCalls(episode: episode1)
        #expect(calls.map(\.tool) == ["glimmer_add_waveform", "glimmer_add_text"])
        let lines = ProgressLines()
        let outcome = await roundTrip(s).run(calls, tools: s.tools, clip: nil, allowPaid: false) { await lines.add($0) }

        // Jämmer: the episode's audio as "Flimmer – Avsnitt 1".
        let opened = await s.jammerState.opened
        #expect(opened.map(\.name) == ["Flimmer – Avsnitt 1"])
        #expect(opened.first?.body == Self.episodeWAV)
        #expect(outcome.coverAudioDocument?.id == "doc-1")

        // Glimmer: a blank black 3000 × 3000 document, one steps request, the cover export.
        let created = await s.glimmerState.created
        #expect(created.count == 1)
        #expect(created.first?.query == "Flimmer – Avsnitt 1")
        #expect(created.first?.body == .object(["width": 3000, "height": 3000, "background": "black", "name": "Flimmer – Avsnitt 1"]))
        let steps = await s.glimmerState.stepBodies
        #expect(steps.count == 1, "one /steps request: one undo step in Glimmer")
        // A narrow, half-transparent band at the bottom (grey: no picture to take a colour from),
        // and the title, white on the black, right above it.
        let origin = CoverLayout.textOrigin("Avsnitt 1", size: 330, side: 3000)
        #expect(steps.first?["steps"] == .array([
            .object(["op": "add_waveform", "params": .object(["color": "#9E9E9E", "height": 0.08, "width": 0.75, "position": "bottom", "style": "bars",
                                                             "document": "doc-1"])]),
            .object(["op": "set_layer", "params": .object(["opacity": 0.5])]),
            .object(["op": "add_text", "params": .object(["text": "Avsnitt 1", "color": "#FFFFFF", "bold": true, "size": 330,
                                                         "x": .number(origin.x), "y": .number(origin.y)])]),
        ]), "the waveform is the episode's Jämmer document")
        #expect(outcome.coverTitle?.json == .object(["kind": "text", "graphic": .null, "color": "#FFFFFF"]))
        #expect(await s.glimmerState.layers.isEmpty, "no still: nothing behind it, the black stays")
        #expect(outcome.coverBackground == nil)
        #expect(await s.jammerState.waveformAsks == ["64"], "Jämmer's waveform asked once, as Glimmer asks it, and it had sound")
        #expect(await s.glimmerState.exportBodies == [.object(["preset": "podcast-cover", "maxBytes": 512_000])])
        for r in await s.glimmer.log.requests {
            #expect(r.header("x-glimmer-agent") == "1" && r.header("x-sibling") == "flimmer" && r.header("origin") == nil, "\(r.path)")
        }

        // Flimmer: the cover is imported.
        let imported = try #require(await s.imports.imports.first)
        #expect(imported.image.format == "jpeg" && imported.image.width == 3000 && imported.image.height == 3000)
        #expect(imported.image.data.count <= 512_000 && !imported.image.retried)
        #expect(imported.fileName == "Avsnitt 1 (Glimmer).jpg")
        let cover = try #require(outcome.cover)
        #expect(cover.nodeId == "node-1" && cover.assetId == "asset-1" && cover.url == "/uploads/user/cover-1.jpg")
        #expect(cover.glimmerDocument.id == "cover-doc" && cover.jammerDocument?.id == "doc-1")
        #expect(outcome.results.map(\.id) == ["cover-waveform", "cover-title"])
        #expect(outcome.results.allSatisfy { $0.result["status"] == "done" })
        #expect(outcome.results[1].result["cover"]?["width"] == 3000 && outcome.results[1].result["cover"]?["onCanvas"] == true)
        #expect(outcome.results.map(SiblingCallStatus.init) == [.done, .done])
        #expect(outcome.summary.contains("ligger på canvasen") && outcome.summary.contains("är kvar öppet"))
        // The agent API's summary is English whatever the app's language (D1: it followed the app).
        #expect(outcome.englishSummary.contains("is on the canvas beside the story’s scenes") && outcome.englishSummary.contains("is still open in Glimmer"),
                "\(outcome.englishSummary)")
        #expect(!outcome.englishSummary.contains("canvasen"))
        #expect(await lines.list.contains { $0.contains("Skickar avsnittets ljud till Jämmer") })
        let paths = await s.glimmer.log.paths
        #expect(!paths.contains { $0.hasSuffix("/close") || $0.hasPrefix("DELETE") }, "Glimmer's document is left open")
        await expectNothingPaid(s)
    }

    @Test(.swedish) func withoutJammerTheCoverHasItsTitleOnly() async throws {
        let s = try await setUp(jammerRunning: false)
        defer { s.stop() }
        #expect(!s.tools.tools.contains { $0.name.hasPrefix("jammer_") })
        let outcome = await roundTrip(s).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(outcome.results[0].result["status"] == "skipped")
        #expect(outcome.results[0].result["reason"]?.stringValue?.contains("not running") == true)
        #expect(SiblingCallStatus(outcome.results[0]) == .skipped)
        #expect(outcome.results[1].result["status"] == "done")
        let steps = await s.glimmerState.stepBodies
        #expect(steps.first?["steps"] == .array([.object(["op": "add_text", "params": .object(["text": "Avsnitt 1", "color": "#FFFFFF",
                                                                                                "position": "bottom", "bold": true, "size": 330])])]))
        #expect(outcome.cover?.image.width == 3000 && outcome.cover?.jammerDocument == nil)
        #expect(outcome.summary.contains("Jämmer kör inte. Omslaget fick bara titeln."))
        // The card says the reason on the skipped step's own row, in Swedish.
        #expect(outcome.skipReasons == [outcome.results[0].id: "Jämmer kör inte. Omslaget fick bara titeln."])
        #expect(SiblingCallStatus.note(for: outcome.results[0], userReason: outcome.skipReasons[outcome.results[0].id])
                == "Jämmer kör inte. Omslaget fick bara titeln.")
        #expect(SiblingCallStatus.note(for: outcome.results[1], userReason: outcome.skipReasons[outcome.results[1].id]) == nil)
        await expectNothingPaid(s)
    }

    /// Jämmer runs but cannot open the episode's sound: the waveform step is skipped, and the
    /// card's row for it says why (not only "Hoppades över"); the cover is made with its title.
    @Test func whenJammerCannotOpenTheEpisodesSoundTheSkippedStepSaysWhy() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.jammerState.setRefusesDocuments(true)
        let outcome = await roundTrip(s).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        let wave = outcome.results[0]
        #expect(wave.result["status"] == "skipped")
        #expect(wave.result["reason"]?.stringValue?.hasPrefix("the episode's audio could not be opened in Jämmer") == true)
        #expect(SiblingCallStatus(wave) == .skipped)
        let reason = try #require(outcome.skipReasons[wave.id])
        #expect(reason.hasPrefix("Avsnittets ljud kunde inte öppnas i Jämmer: ") && reason.hasSuffix(" Omslaget fick bara titeln."))
        #expect(reason.count > "Avsnittets ljud kunde inte öppnas i Jämmer:  Omslaget fick bara titeln.".count, "Jämmer's own words are in it")
        let note = SiblingCallStatus.note(for: wave, userReason: outcome.skipReasons[wave.id])
        #expect(note == reason)
        #expect(SiblingCallStatus.rowValue(label: SiblingCallStatus.skipped.label, note: note) == "Hoppades över: \(reason)")
        // Only the skipped step has a reason; the cover itself is made.
        #expect(outcome.skipReasons.count == 1)
        #expect(outcome.results[1].result["status"] == "done" && outcome.cover != nil)
        #expect(await s.jammerState.opened.isEmpty)
        await expectNothingPaid(s)
    }

    @Test func anEpisodeWithoutAudioAlsoGetsItsTitleOnly() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let outcome = await roundTrip(s, audio: nil).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.jammerState.opened.isEmpty)
        #expect(outcome.results[0].result["status"] == "skipped")
        #expect(outcome.skipReasons[outcome.results[0].id] == "Avsnittet har inget ljud på tidslinjen, så omslaget fick bara titeln.")
        #expect(outcome.cover != nil)
    }

    /// 422 over_byte_limit at 3000 px: once more at 1400.
    @Test func overTheByteLimitTheCoverIsExportedAt1400() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.glimmerState.setOverLimit(true)
        let outcome = await roundTrip(s).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.glimmerState.exportBodies == [
            .object(["preset": "podcast-cover", "maxBytes": 512_000]),
            .object(["preset": "podcast-cover", "maxBytes": 512_000, "size": 1400]),
        ])
        let image = try #require(outcome.cover?.image)
        #expect(image.width == 1400 && image.height == 1400 && image.retried)
        #expect(outcome.results[1].result["cover"]?["retriedAt1400"] == true)
    }

    /// The steps ran in Glimmer, but the cover never came out of it: the steps are `failed`
    /// (so the card shows its error line), the result says that the EXPORT fell, and what is
    /// left in Glimmer: the document, still open there, by its name.
    @Test func aFailedExportFailsTheStepsAndSaysWhatIsLeftInGlimmer() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.glimmerState.setExportFails(true)
        let outcome = await roundTrip(s).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(outcome.cover == nil && !outcome.cancelled)
        #expect(await s.imports.imports.isEmpty)
        #expect(outcome.results.map(\.id) == ["cover-waveform", "cover-title"])
        for result in outcome.results {
            #expect(result.result["status"] == "failed", "\(result.id)")
            #expect(result.result["failedStage"] == "export")
            #expect(result.result["remains"]?["glimmerDocument"] == .object(["id": "cover-doc", "name": "Flimmer – Avsnitt 1", "open": true]))
            let error = result.result["error"]?.stringValue ?? ""
            #expect(error.contains("exporting the cover from Glimmer failed") && error.contains(#"The document "Flimmer – Avsnitt 1" is still open in Glimmer"#), "\(error)")
        }
        #expect(outcome.results.map(SiblingCallStatus.init) == [.failed, .failed])
        // The card: which stage fell, and what is left where.
        #expect(outcome.summary.contains("Exporten av omslaget från Glimmer misslyckades"), "\(outcome.summary)")
        #expect(outcome.summary.contains("Dokumentet ”Flimmer – Avsnitt 1” är kvar öppet i Glimmer."))
        #expect(outcome.englishSummary.contains("Exporting the cover from Glimmer failed") &&
                outcome.englishSummary.contains("The document “Flimmer – Avsnitt 1” is still open in Glimmer."), "\(outcome.englishSummary)")
        // What the app's error line is made from (`SiblingAssistant`): a failed result, and the summary.
        #expect(outcome.results.contains { $0.result["status"] == "failed" } && !outcome.summary.isEmpty)
        let paths = await s.glimmer.log.paths
        #expect(!paths.contains { $0.hasSuffix("/close") || $0.hasPrefix("DELETE") }, "Glimmer's document is left open")
    }

    /// The cover came out of Glimmer but Flimmer could not take it in: the IMPORT fell.
    @Test func aFailedImportFailsTheStepsAndSaysWhatIsLeftInGlimmer() async throws {
        let s = try await setUp()
        defer { s.stop() }
        struct UploadRefused: LocalizedError { var errorDescription: String? { "Servern tog inte emot filen." } }
        var rt = SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: s.directory) { _ in throw SiblingError.noClip }
        var flow = SiblingCoverFlow(directory: s.directory, episode: episode1, episodeAudio: { Self.episodeWAV }) { _, _, _ in throw UploadRefused() }
        flow.jammer = s.jammerSibling
        rt.cover = flow
        let outcome = await rt.run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(outcome.cover == nil)
        #expect(await s.glimmerState.exportBodies.count == 1, "the export itself went well")
        for result in outcome.results {
            #expect(result.result["status"] == "failed" && result.result["failedStage"] == "import", "\(result.id)")
            #expect(result.result["error"]?.stringValue?.contains("importing it into Flimmer failed: Servern tog inte emot filen.") == true)
            #expect(result.result["remains"]?["glimmerDocument"]?["name"] == "Flimmer – Avsnitt 1")
        }
        #expect(outcome.summary.contains("kunde inte läggas in i Flimmer (hemtagningen misslyckades): Servern tog inte emot filen."), "\(outcome.summary)")
        #expect(outcome.summary.contains("Dokumentet ”Flimmer – Avsnitt 1” är kvar öppet i Glimmer."))
    }

    @Test func aStepsJobIsFollowedToItsEnd() async throws {
        let s = try await setUp()
        defer { s.stop() }
        await s.glimmerState.setStepsAsJob(true)
        let outcome = await roundTrip(s).run(SiblingCoverFlow.defaultCalls(episode: episode1), tools: s.tools, clip: nil, allowPaid: false)
        #expect(await s.glimmerState.jobPolls == 2)
        #expect(outcome.results.allSatisfy { $0.result["status"] == "done" })
        #expect(outcome.cover != nil)
        await expectNothingPaid(s)
    }

    /// generate_layer is paid: without Flimmer's confirmation nothing at all is sent.
    @Test(.swedish) func aGeneratedBackgroundNeedsThePaidConfirmation() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let before = (await s.glimmer.log.requests.count, await jammerRequests(s))
        let calls = SiblingCoverFlow.defaultCalls(episode: episode1, background: "Ett regnigt hamnkvarter i skymning")
        #expect(calls.first?.tool == "glimmer_generate_layer", "the background goes under the waveform and the title")
        let outcome = await roundTrip(s).run(calls, tools: s.tools, clip: nil, allowPaid: false)
        #expect(outcome.results.allSatisfy { $0.result["status"] == "failed" })
        #expect(outcome.results[0].result["error"] == .string(SiblingError.paidNotConfirmed("generate_layer").localizedDescription))
        #expect(await s.glimmer.log.requests.count == before.0, "not a single request to Glimmer")
        let jammerAfter = await jammerRequests(s)
        #expect(jammerAfter == before.1, "the episode's audio was not sent either")
        let imports = await s.imports.imports
        #expect(outcome.cover == nil && imports.isEmpty)
        // The confirmation Flimmer shows first: Glimmer gives no price.
        let action = PaidAction.siblingOperation(.glimmer, operations: ["generate_layer"])
        #expect(action.kind == .siblingOperation && action.title == "Kör generate_layer i Glimmer?")
        #expect(action.price == .fixed(.unknown))
        #expect(PaidPriceText.summary(.unknown).hasPrefix("Priset är okänt."))
        await expectNothingPaid(s)
    }

    /// One turn, both siblings, in the model's order: a new take from Jämmer and a cover from Glimmer.
    @Test func aTurnCanMixJammerAndGlimmer() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        let timeline = FakeTimeline()
        var rt = SiblingRoundTrip(editing: timeline, projectId: "p1", directory: s.directory) { _ in (source, false) }
        rt.cover = roundTrip(s).cover
        let calls = [SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 6]),
                     SiblingCall(id: "t", tool: "glimmer_add_text", args: ["text": "Avsnitt 1", "position": "bottom"])]
        let outcome = await rt.run(calls, tools: s.tools, clip: original(), allowPaid: false)
        #expect(outcome.results.map(\.id) == ["g", "t"])
        #expect(outcome.results.allSatisfy { $0.result["status"] == "done" })
        #expect(outcome.take?.newTrack.originalName == "Repliken (Jämmer).wav")
        #expect(outcome.cover?.nodeId == "node-1")
        #expect(await s.jammerState.opened.map(\.name) == ["Flimmer – Repliken"], "no waveform asked for: only the clip went to Jämmer")
        #expect(await s.glimmerState.stepBodies.count == 1)
        await expectNothingPaid(s)
    }

    @Test func aGlimmerTurnOutsideAProjectFailsClearly() async throws {
        let s = try await setUp()
        defer { s.stop() }
        let rt = SiblingRoundTrip(editing: FakeTimeline(), projectId: "p1", directory: s.directory) { _ in throw SiblingError.noClip }
        let outcome = await rt.run([SiblingCall(id: "t", tool: "glimmer_add_text", args: ["text": "A", "position": "top"])],
                                   tools: s.tools, clip: nil, allowPaid: false)
        #expect(outcome.results[0].result["status"] == "failed")
        #expect(await s.glimmerState.created.isEmpty)
    }

    // MARK: Back in Flimmer: one undo step

    @MainActor
    @Test func theCoverIsOneUndoStepOnTheCanvas() async throws {
        let shotNode = CanvasNode(id: "shot-img", type: .image, x: 0, y: 100, width: 300, height: 200, data: ["url": "/uploads/take-1.png"])
        let other = CanvasNode(id: "other", type: .stickyNote, x: 2000, y: 0, width: 200, height: 150, data: [:])
        let canvas = CanvasModel(nodes: [shotNode, other])
        let assets = FakeCoverAssets()
        let image = CoverImage(data: coverJPEG(side: 3000), format: "jpeg", width: 3000, height: 3000)
        let history = try await CoverImporter.importCover(image, fileName: "Avsnitt 1 (Glimmer).jpg", editing: assets, canvas: canvas,
                                                          workspaceId: "w1", projectId: "p1", storyMediaURLs: ["/uploads/take-1.png"])
        let node = try #require(canvas.nodesByID[history.nodeId])
        #expect(node.type == .image && node.url == "/uploads/user/cover.jpg" && node.data["assetId"] == "asset-9")
        #expect(node.x == 340 && node.y == 100 && node.width == 300 && node.height == 300, "right of the story's scenes")
        #expect(canvas.selection == [history.nodeId])
        #expect(canvas.undoHookName == CoverHistory.actionName)
        #expect(await assets.log.first?.hasPrefix("upload Avsnitt 1 (Glimmer).jpg") == true)

        // "Använd som projektbild" joins the same step.
        try await history.useAsProjectImage()
        let picture = await assets.projectImage
        #expect(history.isProjectImage && picture == "/uploads/user/cover.jpg")
        #expect(canvas.undoHookName == CoverHistory.actionName, "still the step on top")

        // The canvas's own save has the node on the server.
        await assets.saved(history.nodeId)

        // ⌘Z: the node, the project picture and the upload, in one step: the uses go first
        // (the picture, and the node saved at once), then the upload goes to the trash.
        canvas.undo()
        await history.idle()
        #expect(canvas.nodesByID[history.nodeId] == nil && history.isUndone)
        #expect(history.lastError == nil)
        #expect(await assets.projectImage == "/uploads/user/old.png", "the earlier picture is back")
        #expect(await assets.trashed == ["asset-9"], "the upload is in the trash")
        #expect(await assets.assetProject["asset-9"] == .some("p1"), "not moved out of the project: the trash hides it")
        #expect(!canvas.canUndo, "nothing else was an undo step")

        // ⇧⌘Z puts it all back: out of the trash first, then the uses.
        canvas.redo()
        await history.idle()
        #expect(canvas.nodesByID[history.nodeId] != nil && !history.isUndone)
        #expect(await assets.trashed.isEmpty)
        #expect(await assets.projectImage == "/uploads/user/cover.jpg")
        #expect(await assets.log == ["upload Avsnitt 1 (Glimmer).jpg \(image.data.count)", "project image /uploads/user/cover.jpg",
                                     "project image /uploads/user/old.png", "canvas save -\(history.nodeId)", "trash asset-9",
                                     "restore asset-9", "project image /uploads/user/cover.jpg"])

        // And again: undo works every time.
        canvas.undo()
        await history.idle()
        #expect(await assets.trashed == ["asset-9"] && history.lastError == nil)
    }

    /// A server from before the asset trash: ⌘Z takes the upload out of the project, as before,
    /// and ⇧⌘Z puts it back; nothing fails.
    @MainActor
    @Test func onAServerWithoutTheTrashTheCoverUndoMovesTheUploadOutOfTheProject() async throws {
        let canvas = CanvasModel(nodes: [])
        let assets = FakeCoverAssets(hasTrash: false)
        let image = CoverImage(data: coverJPEG(side: 400), format: "jpeg", width: 400, height: 400)
        let history = try await CoverImporter.importCover(image, fileName: "x.jpg", editing: assets, canvas: canvas,
                                                          workspaceId: "w1", projectId: "p1")
        canvas.undo()
        await history.idle()
        #expect(history.lastError == nil)
        #expect(await assets.assetProject["asset-9"] == .some(nil), "the upload is out of the project")
        canvas.redo()
        await history.idle()
        #expect(history.lastError == nil)
        #expect(await assets.assetProject["asset-9"] == .some("p1"))
        #expect(await assets.log == ["upload x.jpg \(image.data.count)", "canvas save -\(history.nodeId)", "trash asset-9: no route",
                                     "asset asset-9 → none", "restore asset-9: no route", "asset asset-9 → p1"])
    }

    /// The trash refuses while the asset is still used (here: someone made it the project's
    /// picture elsewhere): the undo says so and leaves the asset where it is.
    @MainActor
    @Test(.swedish) func aCoverUndoTheServerRefusesTellsWhatUsesTheAsset() async throws {
        let canvas = CanvasModel(nodes: [])
        let assets = FakeCoverAssets()
        let history = try await CoverImporter.importCover(CoverImage(data: coverJPEG(side: 400), format: "jpeg", width: 400, height: 400),
                                                          fileName: "x.jpg", editing: assets, canvas: canvas, workspaceId: "w1", projectId: "p1")
        var told: [String] = []
        history.onError = { told.append($0) }
        try await assets.replaceProjectImage(projectId: "p1", with: "/uploads/user/cover.jpg")   // not through the history
        canvas.undo()
        await history.idle()
        #expect(history.lastError == "Används av: 1 projektbild")
        #expect(told == ["Används av: 1 projektbild"])
        #expect(await assets.trashed.isEmpty && canvas.nodesByID[history.nodeId] == nil)
    }

    @MainActor
    @Test func withoutTheStoryOnTheCanvasTheCoverGoesBesideEverything() async throws {
        let canvas = CanvasModel(nodes: [CanvasNode(id: "n", type: .stickyNote, x: 10, y: 20, width: 200, height: 150, data: [:])])
        let history = try await CoverImporter.importCover(CoverImage(data: coverJPEG(side: 1400), format: "jpeg", width: 1400, height: 1400),
                                                          fileName: "x.jpg", editing: FakeCoverAssets(), canvas: canvas,
                                                          workspaceId: "w1", projectId: "p1")
        let node = try #require(canvas.nodesByID[history.nodeId])
        #expect(node.x == 250 && node.y == 20)
        // A read-only canvas takes nothing, and the upload is taken back out of the project.
        let readOnly = CanvasModel(nodes: [])
        readOnly.isReadOnly = true
        let assets = FakeCoverAssets()
        await #expect(throws: APIError.self) {
            _ = try await CoverImporter.importCover(CoverImage(data: Data(), format: "jpeg", width: 1, height: 1), fileName: "x.jpg",
                                                    editing: assets, canvas: readOnly, workspaceId: "w1", projectId: "p1")
        }
        #expect(await assets.log.isEmpty)
    }

    // MARK: The episode

    @Test func theEpisodeIsTheSelectedStoryElseTheProject() {
        let s1 = ProjectScene(id: "a", storyId: "st1", name: "Bryggan", sortOrder: 0)
        let s2 = ProjectScene(id: "b", storyId: "st1", name: "Kajen", sortOrder: 1)
        let s3 = ProjectScene(id: "c", storyId: "st2", name: "Torget", sortOrder: 0)
        let st1 = Story(id: "st1", projectId: "p", name: "Avsnitt 1", description: nil, sortOrder: 0, scenes: [s1, s2])
        let st2 = Story(id: "st2", projectId: "p", name: " ", description: nil, sortOrder: 1, scenes: [s3])
        let scenes = [ProjectStore.SceneRef(story: st1, scene: s1), ProjectStore.SceneRef(story: st1, scene: s2),
                      ProjectStore.SceneRef(story: st2, scene: s3)]
        #expect(CoverEpisode.resolve(projectName: "Podden", scenes: scenes, selectedSceneId: "b")
                == CoverEpisode(title: "Avsnitt 1", storyId: "st1", sceneIds: ["a", "b"]))
        #expect(CoverEpisode.resolve(projectName: "Podden", scenes: scenes, selectedSceneId: "c").title == "Podden", "a story without a name")
        #expect(CoverEpisode.resolve(projectName: "Podden", scenes: scenes, selectedSceneId: nil) == CoverEpisode(title: "Podden"))
        #expect(episode1.documentName == "Flimmer – Avsnitt 1")
        #expect(episode1.fileName(CoverImage(data: Data(), format: "png", width: 1, height: 1)) == "Avsnitt 1 (Glimmer).png")
        #expect(SiblingCoverFlow.meansEpisode(nil) && SiblingCoverFlow.meansEpisode("episode") && SiblingCoverFlow.meansEpisode(""))
        #expect(!SiblingCoverFlow.meansEpisode("Intervju"), "a Jämmer document the user named is kept")
    }

    @Test func theEpisodeGoesToTheCopilotInItsContext() throws {
        let context = CopilotContext(projectId: "p1", projectName: "Podden", activeSceneId: nil, activeSceneName: nil, selectedNodeIds: [],
                                     viewMode: "canvas", shotCount: nil, sceneCount: nil, episode: CopilotEpisode(episode1))
        let json = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(context))
        #expect(json["episode"] == .object(["title": "Avsnitt 1", "storyId": "story-1"]))
        let none = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(
            CopilotContext(projectId: "p1", projectName: nil, activeSceneId: nil, activeSceneName: nil, selectedNodeIds: [],
                           viewMode: nil, shotCount: nil, sceneCount: nil)))
        #expect(none["episode"] == nil)
    }

    @Test func coverImagesAreRecognised() {
        let jpeg = coverJPEG(side: 1400)
        #expect(CoverImage.inspect(jpeg)?.format == "jpeg" && CoverImage.inspect(jpeg)?.width == 1400)
        #expect(CoverImage.inspect(Data("not an image".utf8)) == nil)
        #expect(SiblingCallStatus.reverted.label(in: .glimmer) == "Ångrat i Glimmer")
    }
}

// MARK: - The episode's audio mix

@Suite struct EpisodeAudioMixTests {
    func samples(_ wav: Data) throws -> [[Float]] {
        let url = TestTemp.root.appendingPathComponent("mix-check-\(UUID().uuidString).wav")
        try wav.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return (0..<Int(file.processingFormat.channelCount)).map { c in Array(UnsafeBufferPointer(start: buffer.floatChannelData![c], count: Int(buffer.frameLength))) }
    }

    func peak(_ x: ArraySlice<Float>) -> Float { x.map(abs).max() ?? 0 }

    @Test func clipsAtTheirPlacesWithTheirLevels() throws {
        let a = try sineWAV(seconds: 0.5, rate: 22_050, channels: 1)
        let b = try sineWAV(seconds: 0.5, rate: 44_100, channels: 2)
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        var ta = AudioTrack(id: "a", duration: 0.5)
        ta.volume = 1
        var tb = AudioTrack(id: "b", duration: 0.5, startTime: 0.1, endTime: 0.4)   // 0.3 s audible
        tb.volume = 0.5
        let wav = try EpisodeAudioMix.wav24([
            EpisodeAudioMix.Clip(file: a, track: ta, start: 0),
            EpisodeAudioMix.Clip(file: b, track: tb, start: 1.0, trackVolume: 0.8),
        ], blockFrames: 4_096)
        #expect(wav.sampleRate == 44_100 && wav.channels == 2, "the highest rate, stereo when a clip is")
        #expect(wav.frames == 57_330, "1.0 s + 0.3 s at 44.1 kHz")
        let header = try #require(ClipAudio.header(of: wav.data))
        #expect(header.bitsPerSample == 24 && header.sampleRate == 44_100 && header.channels == 2)
        let s = try samples(wav.data)
        #expect(abs(peak(s[0][1_000..<20_000]) - 0.5) < 0.02, "clip a (mono) resampled, at full level, on both channels")
        #expect(abs(peak(s[1][1_000..<20_000]) - 0.5) < 0.02)
        #expect(peak(s[0][23_000..<44_000]) < 0.001, "silence between the clips")
        #expect(abs(peak(s[0][45_000..<57_000]) - 0.5 * 0.5 * 0.8) < 0.02, "clip b at its volume times its track's")
    }

    @Test func fadesShapeTheMix() throws {
        let a = try sineWAV(seconds: 1, rate: 8_000, channels: 1)
        defer { try? FileManager.default.removeItem(at: a) }
        var t = AudioTrack(id: "a", duration: 1)
        t.fadeIn = 0.5
        let wav = try EpisodeAudioMix.wav24([EpisodeAudioMix.Clip(file: a, track: t, start: 0)])
        let s = try samples(wav.data)
        #expect(peak(s[0][0..<400]) < 0.05, "the start of the fade-in is quiet")
        #expect(abs(peak(s[0][6_000..<8_000]) - 0.5) < 0.02)
    }

    @Test func whatTheRenderHears() {
        var muted = TimelineTrack(id: "t2", name: "Musik", position: 1)
        muted.muted = true
        let loud = TimelineTrack(id: "t1", name: "Tal", position: 0)
        var a = AudioTrack(id: "a", duration: 2, timelineOffset: 1)
        a.trackId = "t1"
        var b = AudioTrack(id: "b", duration: 2)
        b.trackId = "t2"
        var silent = AudioTrack(id: "c", duration: 2)
        silent.trackId = "t1"
        silent.volume = 0
        let layout = TimelineLayout(shots: [], tracks: [a, b, silent], lanes: [loud, muted])
        let audible = EpisodeAudioMix.audible(layout, mix: TimelineMix(tracks: [loud, muted], soloed: ["t2"], mutedClips: ["a"]))
        #expect(audible.map(\.track.id) == ["a"], "muted tracks and silent clips are out; solo and clip mutes are preview-only")
        #expect(audible.first?.start == 1)
    }

    /// A clip muted for everyone (`audio_tracks.muted`, the original of a take) is left out of
    /// the render (render-filters.ts mixClips), so it is left out of the siblings' mix too.
    @Test func aClipMutedForAllIsNotInTheMix() {
        let lane = TimelineTrack(id: "t1", name: "Tal", position: 0)
        var original = AudioTrack(id: "original", duration: 2)
        original.trackId = "t1"
        original.muted = true
        var take = AudioTrack(id: "take", duration: 2)
        take.trackId = "t1"
        take.muted = false
        var plain = AudioTrack(id: "plain", duration: 2, timelineOffset: 3)
        plain.trackId = "t1"
        let layout = TimelineLayout(shots: [], tracks: [original, take, plain], lanes: [lane])
        let audible = EpisodeAudioMix.audible(layout, mix: TimelineMix(tracks: [lane]))
        #expect(audible.map(\.track.id) == ["take", "plain"])
    }
}
