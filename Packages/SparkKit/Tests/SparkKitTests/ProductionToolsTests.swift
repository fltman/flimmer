import Foundation
import Testing
import CoreGraphics
@testable import SparkKit

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: Data(json.utf8))
}

private func jsonObject(_ value: some Encodable) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: APIClient.encoder.encode(value)) as? [String: Any] ?? [:]
}

@Suite struct ProductionToolsDecodingTests {
    @Test func scoutReportRoundTripsThroughDraft() throws {
        let report = try decode(ScoutReport.self, #"""
        {"id":"r1","locationId":"l1","projectId":"p1","scoutedById":null,"status":"submitted","visitDate":"2026-11-12T09:30:00.000Z",
         "address":"Storgatan 1","gpsCoordinates":{"lat":59.3,"lng":18.07},"photoAssetIds":["a1"],"parkingNotes":null,"powerNotes":"3-fas",
         "soundNotes":null,"lightNotes":null,"permitRequired":true,"permitNotes":null,"estimatedCost":1200.5,"pros":"Ljust","cons":null,
         "overallRating":4,"approvedById":null,"approvedAt":null,"notes":null,"createdAt":"2026-11-12T10:00:00.000Z","updatedAt":"2026-11-12T10:00:00.000Z"}
        """#)
        #expect(report.status == .submitted && report.photos == ["a1"] && report.estimatedCost == 1200.5)
        let draft = ScoutReportDraft(report)
        let body = try jsonObject(draft)
        #expect(body["address"] as? String == "Storgatan 1")
        #expect(body["parkingNotes"] as? String == "")       // never null: Zod rejects it
        #expect(body["overallRating"] as? Int == 4)
        #expect((body["visitDate"] as? String)?.hasSuffix("Z") == true)
        var unrated = draft
        unrated.overallRating = 0
        unrated.estimatedCost = nil
        let body2 = try jsonObject(unrated)
        #expect(body2["overallRating"] == nil && body2["estimatedCost"] == nil)
    }

    @Test func exportPresetsAndBatchResult() throws {
        let presets = try decode([ExportPreset].self, #"""
        [{"id":"builtin-youtube","workspaceId":"w","name":"YouTube","format":"fcpxml","resolution":{"width":1920,"height":1080,"label":"1920x1080"},
          "settings":{"quality":"high","fileNameTemplate":"{project}_{scene}"},"isDefault":true,"createdAt":"2024-01-01T00:00:00.000Z"},
         {"id":"c1","workspaceId":"w","name":"Egen","format":"csv","resolution":{"width":640,"height":360,"label":"640x360"},
          "watermark":{"enabled":true,"text":"UTKAST","position":"center","opacity":0.4,"scale":0.5},"settings":{},"isDefault":false,"createdAt":"2026-11-13T10:00:00.000Z"}]
        """#)
        #expect(presets[0].isBuiltIn && !presets[1].isBuiltIn)
        #expect(presets[1].watermark?.position == .center && presets[0].settings.quality == .high)
        let result = try decode(BatchExportResult.self, #"""
        {"projectId":"p","presetId":"c1","presetName":"Egen","totalScenes":2,"succeeded":1,"exports":[
          {"sceneId":"s1","format":"csv","resolution":{"width":640,"height":360},"quality":"standard","fileName":"P_Scen 1_all_1.csv","url":"/uploads/exports/1-s1-P_Scen 1_all_1.csv","status":"success"},
          {"sceneId":"s2","format":"pdf","resolution":{"width":640,"height":360},"quality":"standard","fileName":"x.pdf","status":"error","error":"use Storyboard PDF"}]}
        """#)
        #expect(result.exports.map(\.succeeded) == [true, false])
        let api = APIClient(baseURL: URL(string: "http://localhost:3001")!, tokenStore: MemoryTokenStore())
        let exportURL = try #require(result.exports[0].url)
        #expect(api.mediaURL(encoding: exportURL)?.absoluteString == "http://localhost:3001/uploads/exports/1-s1-P_Scen%201_all_1.csv")
        #expect(!ExportFormat.pdf.supportsBatch && ExportFormat.edl.supportsBatch)
    }

    @Test func uniqueFileNamesDoNotOverwrite() throws {
        let dir = TestTemp.root.appendingPathComponent("spark-unique-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = APIClient.uniqueFile(named: "a/b.csv", in: dir)
        #expect(first.lastPathComponent == "a-b.csv")
        try Data("x".utf8).write(to: first)
        #expect(APIClient.uniqueFile(named: "a/b.csv", in: dir).lastPathComponent == "a-b 2.csv")
    }

    @Test func promptHistoryPageAndQuery() throws {
        let page = try decode(PromptHistoryPage.self, #"""
        {"data":[{"id":"e1","workspaceId":"w","projectId":null,"userId":"u","prompt":"En katt i regn","negativePrompt":null,"model":"flux","provider":"fal",
          "dimensions":{"width":1360,"height":768},"resultUrl":null,"resultThumbnail":null,"favorited":true,"rating":null,"tags":[],"usageCount":3,
          "createdAt":"2026-11-13T10:00:00.000Z"}],"pagination":{"page":1,"total":1,"totalPages":1,"limit":20}}
        """#)
        #expect(page.data[0].favorited && page.data[0].rating == nil && page.pagination.total == 1)
        let q = PromptHistoryQuery(text: "  katt ", favoritesOnly: true, minRating: 3, sort: .rated, limit: 500)
        #expect(q.items == ["q": "katt", "favorited": "true", "rating": "3", "sort": "rated", "page": "1", "limit": "100"])
        #expect(PromptHistoryQuery().items["q"] == nil)
    }

    @Test func assetVersionReplacesNodeImage() throws {
        let v = try decode(AssetVersion.self, #"""
        {"id":"v2","assetId":"a1","version":2,"url":"/uploads/v2.png","thumbnailUrl":null,"width":1000,"height":500,"metadata":{},"status":"promoted","createdAt":"2026-11-13T10:00:00.000Z","createdBy":"u"}
        """#)
        let node = CanvasNode(id: "n1", type: .image, x: 0, y: 0, width: 300, height: 300,
                              data: ["url": .string("/uploads/v1.png"), "thumbnailUrl": .string("/t.png"), "assetId": .string("a1")])
        let updated = node.showing(v)
        #expect(updated.url == "/uploads/v2.png" && updated.thumbnailUrl == nil && updated.height == 150)
        #expect(updated.data["previousUrl"]?.stringValue == "/uploads/v1.png" && updated.data["assetId"]?.stringValue == "a1")
    }

    @Test func assetIdComesFromNodeDataOrLookup() async throws {
        StubProtocol.setHandler({ r in
            r.url?.path == "/api/assets/lookup" && r.url?.query?.contains("x.png") == true
                ? (200, #"{"data":{"id":"looked-up","type":"image","url":"/uploads/x.png"}}"#) : (404, #"{"error":"Not found"}"#)
        }, host: "assetid")
        let api = APIClient(baseURL: URL(string: "http://assetid")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let withData = CanvasNode(id: "node-uuid", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["assetId": .string("a1"), "url": .string("/uploads/x.png")])
        #expect(await api.assetId(for: withData) == "a1")
        let without = CanvasNode(id: "node-uuid", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["url": .string("/uploads/x.png")])
        #expect(await api.assetId(for: without) == "looked-up")
        let unknown = CanvasNode(id: "node-uuid", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["url": .string("/uploads/y.png")])
        #expect(await api.assetId(for: unknown) == nil)
    }

    @Test(.swedish) func suggestionsToleratesOddLLMOutput() throws {
        let list = try decode([ShotSuggestion].self, #"""
        [{"id":"sug-1","type":"missing_shot","severity":"high","title":"Etablering saknas","description":"Lägg till en totalbild","sceneId":"s1","afterShotId":null,"suggestedShotType":"wide"},
         {"id":"sug-2","type":"pacing","severity":"critical","title":"Långsamt","description":"…"}]
        """#)
        #expect(list[0].canApply && list[0].severity == .high && list[0].typeTitle == "Saknad bild")
        #expect(list[1].severity == .medium && !list[1].canApply)
        #expect(ShotSuggestion.Severity.high < .low)
        let body = try jsonObject(list[0])
        #expect(body["sceneId"] as? String == "s1" && body["title"] as? String == "Etablering saknas")
    }

    @Test func chainOfTitleAndChanges() throws {
        let chain = try decode(ChainOfTitle.self, #"""
        {"project":{"id":"p","name":"P"},"activeStyleReference":null,"styleReferences":[{"id":"s1","name":"Noir","promptFragment":"high contrast","isActive":false,"createdAt":"2026-11-01T00:00:00.000Z"}],
         "generations":[{"id":"g1","timestamp":"2026-11-02T00:00:00.000Z","prompt":"a","model":"flux","provider":"fal","seed":42,"status":"completed","resultAssetIds":["x"],"styleReferenceId":"s1"},
                        {"id":"g2","timestamp":"2026-11-03T00:00:00.000Z","prompt":"b","model":"flux","provider":"fal","seed":"abc","status":"failed","resultAssetIds":null,"styleReferenceId":null}],
         "totalGenerations":2}
        """#)
        #expect(chain.withStyleReference == 1 && chain.withoutStyleReference == 1)
        #expect(chain.styleName(for: chain.generations[0]) == "Noir")
        let events = try decode([ChangeEvent].self, #"""
        [{"id":"c1","projectId":"p","sourceType":"character","sourceId":"x","changeType":"updated","changeSummary":"Anna byter namn",
          "affectedEntities":[{"type":"scene","id":"s1","name":"Scen 1"}],"propagationStatus":"pending","createdById":null,
          "createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z"}]
        """#)
        #expect(events[0].affected.map(\.name) == ["Scen 1"] && events[0].propagationStatus == .pending)
    }

    @Test func timeSummaryFormatting() throws {
        let rows = try decode([TimeSummaryRow].self, #"[{"userId":"u","userName":"Ada","userAvatar":null,"totalSeconds":7500,"todaySeconds":59}]"#)
        #expect(TimeSummaryRow.format(rows[0].totalSeconds) == "2 h 05 min")
        #expect(TimeSummaryRow.format(rows[0].todaySeconds) == "< 1 min")
        #expect(TimeSummaryRow.format(0) == "0 min" && TimeSummaryRow.format(600) == "10 min")
    }
}

@Suite struct ComfyUITests {
    @Test func decodesEventsAndFoldsThemIntoAJob() throws {
        func frame(_ s: String) -> ComfyUIEvent? { ComfyUIEvent.decode(Data(s.utf8)) }
        #expect(frame(#"{"type":"generation:started","payload":{"generationId":"g"}}"#) == nil)
        let start = try #require(frame(#"{"type":"comfyui:execution_start","payload":{"promptId":"p1","nodeId":"n1"}}"#))
        #expect(start == .executionStart(promptId: "p1", nodeId: "n1") && start.canvasNodeId == "n1")
        #expect(frame(#"{"type":"comfyui:progress","payload":{"promptId":"p1","node":"3"}}"#) == .progress(promptId: "p1", node: "3", nodeId: nil))
        #expect(frame(#"{"type":"comfyui:progress","payload":{"promptId":"p1","node":7}}"#) == .progress(promptId: "p1", node: "7", nodeId: nil))
        let step = try #require(frame(#"{"type":"comfyui:step_progress","payload":{"promptId":"p1","value":5,"max":20,"nodeId":"n1"}}"#))
        let error = try #require(frame(#"{"type":"comfyui:execution_error","payload":{"promptId":"p1","error":"OOM"}}"#))

        var job = ComfyUIJob(promptId: "p1", canvasNodeId: "n1", label: "Bild")
        job.apply(start)
        #expect(job.state == .running && !job.isFinished)
        job.apply(step)
        #expect(job.fraction == 0.25)
        job.apply(.stepProgress(promptId: "other", value: 20, max: 20, nodeId: nil))
        #expect(job.fraction == 0.25)
        var failed = job
        failed.apply(error)
        #expect(failed.state == .failed("OOM") && failed.isFinished)
        job.apply(try #require(frame(#"{"type":"comfyui:execution_complete","payload":{"promptId":"p1","nodeId":"n1"}}"#)))
        #expect(job.state == .completed && job.fraction == 1)
    }

    @Test func historyQueuedAndImportDecoding() throws {
        let history = try decode(ComfyUIHistory.self, #"""
        {"prompt":[1,"p1",{}],"outputs":{"9":{"images":[{"filename":"a.png","subfolder":"","type":"output"},{"filename":"b.png","subfolder":"","type":"output"}]},"3":{}},
         "status":{"status_str":"success","completed":true,"messages":[]}}
        """#)
        #expect(history.imageCount == 2 && history.isComplete)
        var job = ComfyUIJob(promptId: "p1", canvasNodeId: nil, label: "x")
        job.apply(history)
        #expect(job.state == .completed)
        #expect(try decode(ComfyUIQueued.self, #"{"prompt_id":"q1","number":4,"node_errors":{}}"#).promptId == "q1")
        #expect(try decode(ComfyUIQueued.self, #"{"promptId":"q2","number":1}"#).promptId == "q2")
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let imported = try decode(ComfyUIImport.self, #"{"imported":1,"assets":[{"id":"a","url":"data:image/jpeg;base64,\#(png.base64EncodedString())","filename":"x.jpg"}]}"#)
        let decoded = try #require(imported.assets[0].decodedImage)
        #expect(decoded.data == png && decoded.fileExtension == "jpg")
        #expect(ComfyUIImport.decodeDataURL("/uploads/x.png") == nil)
        #expect(!imported.assets[0].isStoredFile)
        let stored = try decode(ComfyUIImport.self, #"{"imported":1,"assets":[{"id":"b","url":"/uploads/generated/comfyui-b.png","filename":"y.png","width":1024,"height":768}]}"#)
        #expect(stored.assets[0].isStoredFile && stored.assets[0].width == 1024 && stored.assets[0].height == 768)
        #expect(JSONValue.object(parsing: #"{"3":{"class_type":"KSampler"}}"#)?["3"]?["class_type"]?.stringValue == "KSampler")
        #expect(JSONValue.object(parsing: "[1,2]") == nil)
    }

    /// The shared bridge is changed only by a server administrator (server, 2026-11-16): the
    /// status says whether this user may, and the panel shows the control or the reason.
    @Test(.swedish) func theBridgeControlIsForThoseWhoMayUseIt() throws {
        func status(_ json: String) throws -> ComfyUIStatus { try decode(ComfyUIStatus.self, json) }
        let admin = try status(#"{"connected":true,"url":"ws://localhost:8188/ws","queueRemaining":0,"queueRunning":0,"currentPromptId":null,"canChange":true,"changeRefusal":null}"#)
        #expect(admin.bridgeChange == .allowed)
        #expect(admin.bridgeChange.reason == nil)
        let member = try status(#"{"connected":true,"url":"ws://localhost:8188/ws","canChange":false,"changeRefusal":"not_server_admin"}"#)
        #expect(member.bridgeChange == .notServerAdmin)
        #expect(member.bridgeChange.reason == "Bryggan delas av alla på servern. Bara serverns administratörer kan ansluta eller koppla från den.")
        let unset = try status(#"{"connected":false,"url":"ws://localhost:8188/ws","canChange":false,"changeRefusal":"no_server_admins"}"#)
        #expect(unset.bridgeChange == .setOnServer)
        #expect(unset.bridgeChange.reason?.contains("COMFYUI_WS_URL") == true)
        #expect(unset.bridgeChange.reason?.contains("SERVER_ADMIN_EMAILS") == true)
        // In both languages, from the catalog (pass 8: the Swedish stood in the English panel).
        let notAdmin = bothLanguages { ComfyUIStatus.BridgeChange.notServerAdmin.reason ?? "" }
        #expect(notAdmin.en == "The bridge is shared by everyone on the server. Only the server’s administrators can connect or disconnect it.")
        let onServer = bothLanguages { ComfyUIStatus.BridgeChange.setOnServer.reason ?? "" }
        #expect(onServer.sv.hasPrefix("Bryggan delas av alla på servern och ställs in där servern startas"))
        #expect(onServer.en.hasPrefix("The bridge is shared by everyone on the server and is set where the server is started (COMFYUI_WS_URL)."))
        // A server from before the rule says nothing: the control is shown, as it was.
        #expect(try status(#"{"connected":false}"#).bridgeChange == .allowed)
        // A reason the app does not know is still a refusal.
        #expect(try status(#"{"connected":false,"canChange":false,"changeRefusal":"something_new"}"#).bridgeChange == .notServerAdmin)
    }

    @Test func workflowsAreScopedByWorkspace() async throws {
        StubProtocol.setHandler({ r in
            let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            switch (r.httpMethod!, r.url!.path) {
            case ("GET", "/api/comfyui/workflows"):
                return r.url?.query == "workspaceId=w1" ? (200, #"{"data":[{"id":"wf","workspaceId":"w1","name":"Img2img","description":"","workflow":{"1":{}},"createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z"}]}"#) : (400, #"{"error":"missing ws"}"#)
            case ("POST", "/api/comfyui/workflows"):
                return body["workspaceId"] as? String == "w1" && body["name"] as? String == "Ny"
                    ? (200, #"{"data":{"id":"new","workspaceId":"w1","name":"Ny","description":"","workflow":{}}}"#) : (400, #"{"error":"bad"}"#)
            default: return (404, #"{"error":"Not found"}"#)
            }
        }, host: "comfy")
        let api = APIClient(baseURL: URL(string: "http://comfy")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        #expect(try await api.comfyUIWorkflows(workspaceId: "w1").map(\.name) == ["Img2img"])
        #expect(try await api.saveComfyUIWorkflow(workspaceId: "w1", name: "Ny", workflow: [:]).id == "new")
    }
}

@Suite struct CommentPinTests {
    private func comment(_ id: String, x: Double?, y: Double?, parent: String? = nil, resolved: Bool = false, minute: Int) -> CommentEntry {
        CommentEntry(id: id, targetType: "scene", targetId: "s", userId: "u", content: id, pinX: x, pinY: y, parentId: parent,
                     resolved: resolved, createdAt: Date(timeIntervalSince1970: Double(minute * 60)), user: nil)
    }

    @Test func pinsComeFromPositionedRootsAndClusterByViewDistance() {
        let comments = [
            comment("a", x: 100, y: 100, minute: 3),
            comment("a-reply", x: nil, y: nil, parent: "a", minute: 4),
            comment("b", x: 110, y: 100, minute: 2),
            comment("c", x: 400, y: 400, resolved: true, minute: 1),
            comment("unpinned", x: nil, y: nil, minute: 5),
        ]
        let pins = CommentPin.pins(from: comments, target: .scene("s"))
        #expect(pins.map(\.id) == ["a", "b", "c"])
        #expect(pins[0].count == 2 && pins[0].position == CGPoint(x: 100, y: 100))
        // 10 world units apart: one marker at zoom 1 (radius 24 pt), separate at zoom 4 (40 pt apart).
        let near = CommentPinCluster.group(pins, radius: 24, zoom: 1)
        #expect(near.count == 2 && near[0].count == 3 && near[0].position == CGPoint(x: 100, y: 100))
        #expect(near[1].allResolved && !near[0].allResolved)
        #expect(CommentPinCluster.group(pins, radius: 24, zoom: 4).count == 3)
        let many = CommentPinCluster(pins: Array(repeating: pins[0], count: 5), position: .zero)
        #expect(many.badge == "9+")
    }
}

@MainActor
@Suite struct TimeTrackerTests {
    final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        var fail = false
        func add(_ v: Int) throws { try lock.withLock { if fail { throw APIError.transport("offline") }; values.append(v) } }
        var all: [Int] { lock.withLock { values } }
    }

    @Test func countsOnlyActiveTicksAndFlushesWholeSeconds() async {
        let sent = Sent()
        final class Flag { var on = true }
        let active = Flag()
        let tracker = TimeTracker(send: { try sent.add($0) }, isActive: { active.on })
        tracker.tick(seconds: 5)
        tracker.tick(seconds: 2.5)
        active.on = false
        tracker.tick(seconds: 5)
        await tracker.flush()
        #expect(sent.all == [7] && tracker.pendingSeconds == 0.5 && tracker.reportedSeconds == 7)

        active.on = true
        for _ in 0..<100 { tracker.tick(seconds: 5) }   // 500 s pending
        await tracker.flush()
        #expect(sent.all == [7, 300])                    // at most 300 per beat
        sent.fail = true
        await tracker.flush()
        #expect(tracker.lastError != nil && tracker.pendingSeconds == 200.5)
        sent.fail = false
        await tracker.stop()
        #expect(sent.all == [7, 300, 200] && tracker.lastError == nil)
    }

    @Test func runLoopFlushesOnSchedule() async throws {
        let sent = Sent()
        let tracker = TimeTracker(send: { try sent.add($0) }, isActive: { true }, tickInterval: .milliseconds(1000), flushEvery: 2)
        tracker.start()
        #expect(tracker.isRunning)
        // Not "after 2.5 s exactly two seconds were sent": on a busy machine the sleep overran
        // and a third tick came, or a tick came late and only one had. The loop is shown to tick
        // and flush by itself by waiting until two seconds have been sent, and it never sends
        // more seconds than have passed.
        let clock = ContinuousClock(), began = clock.now
        while sent.all.reduce(0, +) < 2 {
            #expect(clock.now - began < .seconds(60), "the run loop sent nothing in a minute")
            if clock.now - began >= .seconds(60) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        await tracker.stop()
        #expect(!tracker.isRunning)
        let total = sent.all.reduce(0, +), passed = Int((clock.now - began) / .seconds(1))
        #expect(total >= 2 && total <= passed + 1, "\(total) s sent in \(passed) s")
    }
}

@Suite(.serialized) struct ExternalEditLinkTests {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [ExternalEditLink.Event] = []
        private var uploadedBytes: [Data] = []
        func record(_ e: ExternalEditLink.Event) { lock.withLock { events.append(e) } }
        func uploaded(_ d: Data) { lock.withLock { uploadedBytes.append(d) } }
        var all: [ExternalEditLink.Event] { lock.withLock { events } }
        var uploads: [Data] { lock.withLock { uploadedBytes } }
    }

    /// Waits for `condition`, at most `timeout` seconds, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    private func waitFor(_ condition: () -> Bool, timeout: Double = 10, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        if !condition() { Issue.record("waitFor: the condition did not hold within \(timeout) s", sourceLocation: sourceLocation) }
    }

    @Test func uploadsEachSaveAndHandsBackTheNewURL() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-ps-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let png = try makePNG(width: 8, height: 8)
        defer { try? FileManager.default.removeItem(at: png) }
        let file = try await ExternalEditLink.prepareWorkingCopy(nodeId: "../evil/node 1", from: png, baseDirectory: base)
        #expect(file.deletingLastPathComponent().lastPathComponent == "___evil_node_1")
        #expect(file.pathExtension == "png" && file.path.hasPrefix(base.path))

        let recorder = Recorder()
        let link = ExternalEditLink(nodeId: "n1", file: file, upload: { copy in
            #expect(copy != file)               // uploads a copy, never the watched file
            recorder.uploaded(try Data(contentsOf: copy))
            return "/uploads/edited-\(recorder.uploads.count).png"
        }, onEvent: { recorder.record($0) })
        try await link.start(debounce: .milliseconds(200))

        // Atomic save (temp file renamed over the original), like Photoshop.
        try Data("save one".utf8).write(to: file, options: .atomic)
        try await waitFor { recorder.all.contains(.updated(url: "/uploads/edited-1.png")) }
        #expect(recorder.uploads == [Data("save one".utf8)])

        // In-place write on the replaced file.
        try await Task.sleep(for: .milliseconds(1100))  // HFS/APFS mtime granularity safety
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" + two".utf8))
        try handle.close()
        // The event comes AFTER the upload has answered: wait for the event itself. (Waiting
        // for the upload and then counting events at once failed on a busy machine.)
        func updates() -> Int { recorder.all.filter { if case .updated = $0 { true } else { false } }.count }
        try await waitFor({ recorder.uploads.count == 2 && updates() == 2 }, timeout: 30)
        #expect(recorder.uploads.last == Data("save one + two".utf8))
        #expect(updates() == 2)

        await link.unlink()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func failedUploadIsReported() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-ps-fail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let png = try makePNG(width: 4, height: 4)
        defer { try? FileManager.default.removeItem(at: png) }
        let file = try await ExternalEditLink.prepareWorkingCopy(nodeId: "n2", from: png, baseDirectory: base)
        let recorder = Recorder()
        let link = ExternalEditLink(nodeId: "n2", file: file, upload: { _ in throw APIError.transport("nere") },
                                    onEvent: { recorder.record($0) })
        try await link.start(debounce: .milliseconds(150))
        try Data("x".utf8).write(to: file, options: .atomic)
        try await waitFor { recorder.all.contains { if case .failed = $0 { true } else { false } } }
        #expect(recorder.all.first == .uploading)
        #expect(recorder.all.contains(.failed(APIError.transport("nere").localizedDescription)))
        await link.stop()
    }
}

/// Free endpoints only (no uploads, no paid LLM calls, ComfyUI is never connected).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveProductionToolsTests {
    private func login() async throws -> (APIClient, Workspace) {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        return (api, workspace)
    }

    @Test func scoutsTimeAndChanges() async throws {
        let (api, workspace) = try await login()
        let project = try await api.createProject(in: workspace.id, name: "Live scouts test")
        let location = try await api.createEntity(.location, projectId: project.id, name: "Hamnen", description: nil, referenceAssetIds: [])
        var draft = ScoutReportDraft(visitDate: Date(), address: "Kajen 3", gpsCoordinates: .init(lat: 57.7, lng: 11.97),
                                     powerNotes: "Uttag vid kajen", overallRating: 4)
        let created = try await api.createScoutReport(locationId: location.id, projectId: project.id, draft)
        #expect(created.status == .draft && created.address == "Kajen 3" && created.overallRating == 4)
        draft.notes = "Blåsigt"
        draft.overallRating = 0
        let updated = try await api.updateScoutReport(created.id, draft)
        #expect(updated.notes == "Blåsigt")
        let submitted = try await api.setScoutReportStatus(created.id, .submitted)
        #expect(submitted.status == .submitted)
        let approved = try await api.setScoutReportStatus(created.id, .approved)
        #expect(approved.status == .approved && approved.approvedAt != nil)
        #expect(try await api.scoutReports(locationId: location.id).map(\.id) == [created.id])
        try await api.deleteScoutReport(created.id)
        #expect(try await api.scoutReports(locationId: location.id).isEmpty)

        try await api.timeHeartbeat(projectId: project.id, seconds: 42)
        let tracker = await TimeTracker(api: api, projectId: project.id, isActive: { true })
        await tracker.tick(seconds: 8)
        await tracker.flush()
        let me = try await api.me()
        let rows = try await api.timeSummary(projectId: project.id)
        let mine = try #require(rows.first { $0.userId == me.id })
        #expect(mine.totalSeconds == 50 && mine.todaySeconds == 50)

        #expect(try await api.changeEvents(projectId: project.id).isEmpty)

        // Comment pins on a scene, in world coordinates.
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Sc")
        let root = try await api.addPinnedComment(target: .scene(scene.id), content: "Flytta lampan", pinX: 120.5, pinY: -40,
                                                  workspaceId: workspace.id)
        _ = try await api.addPinnedComment(target: .scene(scene.id), content: "Ok", pinX: nil, pinY: nil, parentId: root.id,
                                           workspaceId: workspace.id)
        _ = try await api.addComment(targetType: "scene", targetId: scene.id, content: "Utan nål", workspaceId: workspace.id)
        try await api.editComment(root.id, content: "Flytta lampan åt vänster")
        let pins = try await api.commentPins(for: .scene(scene.id))
        #expect(pins.count == 1)
        #expect(pins.first?.position == CGPoint(x: 120.5, y: -40) && pins.first?.count == 2)
        #expect(pins.first?.thread.root.content == "Flytta lampan åt vänster")
    }

    @Test func templatesPresetsAndPromptHistory() async throws {
        let (api, workspace) = try await login()
        let templates = try await api.projectTemplates()
        #expect(templates.contains { $0.id == "commercial-30s" })
        let detail = try await api.projectTemplate("commercial-30s")
        #expect(!detail.stories.isEmpty)
        let project = try await api.applyTemplate("commercial-30s", workspaceId: workspace.id, projectName: "Live mall")
        // The creator must be a member (bug in the original server, fixed since).
        let structure = try await api.project(project.id)
        let sceneIds = structure.sortedStories.flatMap(\.sortedScenes).map(\.id)
        #expect(sceneIds.count == templates.first { $0.id == "commercial-30s" }?.sceneCount)

        let presets = try await api.exportPresets(workspaceId: workspace.id)
        #expect(presets.filter(\.isBuiltIn).count == 5)
        let preset = try await api.createExportPreset(workspaceId: workspace.id, name: "Live CSV", format: .csv,
                                                      resolution: .init(width: 1280, height: 720),
                                                      settings: .init(fileNameTemplate: "{project}_{scene}", quality: .draft))
        let renamed = try await api.updateExportPreset(workspaceId: workspace.id, id: preset.id, ExportPresetInput(name: "Live CSV 2"))
        #expect(renamed.name == "Live CSV 2" && renamed.format == .csv)
        let result = try await api.batchExport(projectId: project.id, presetId: preset.id, sceneIds: Array(sceneIds.prefix(2)))
        #expect(result.succeeded == 2 && result.exports.allSatisfy(\.succeeded))
        let dir = TestTemp.root.appendingPathComponent("spark-live-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exportURL = try #require(result.exports[0].url)
        let file = try await api.downloadMedia(exportURL, fileName: result.exports[0].fileName, to: dir)
        #expect(try String(contentsOf: file, encoding: .utf8).isEmpty == false)
        try await api.deleteExportPreset(workspaceId: workspace.id, id: preset.id)
        #expect(try await api.exportPresets(workspaceId: workspace.id).contains { $0.id == preset.id } == false)

        let marker = "Live prompt \(UUID().uuidString.prefix(6))"
        let entry = try await api.savePrompt(PromptEntryInput(workspaceId: workspace.id, projectId: project.id, prompt: marker,
                                                              model: "test-model", provider: "test", width: 1024, height: 576))
        let again = try await api.savePrompt(PromptEntryInput(workspaceId: workspace.id, projectId: project.id, prompt: marker,
                                                              model: "test-model", provider: "test", width: 1024, height: 576))
        #expect(again.id == entry.id && again.usageCount == entry.usageCount + 1)
        #expect(try await api.toggleFavoritePrompt(entry.id).favorited)
        #expect(try await api.ratePrompt(entry.id, rating: 4).rating == 4)
        #expect(try await api.reusePrompt(entry.id).usageCount == again.usageCount + 1)
        let found = try await api.promptHistory(workspaceId: workspace.id, .init(text: marker, favoritesOnly: true, minRating: 4))
        #expect(found.data.map(\.id) == [entry.id])
        #expect(try await api.promptTemplates(workspaceId: workspace.id).count >= 1)
        try await api.deletePrompt(entry.id)
        #expect(try await api.promptHistory(workspaceId: workspace.id, .init(text: marker)).data.isEmpty)
    }

    @Test func assetVersionsAndComfyUIWorkflows() async throws {
        let (api, workspace) = try await login()
        // Versions need a real asset; reuse one from the workspace without uploading (uploads
        // trigger paid image analysis). Skip quietly when the account has none.
        let hits = try await api.searchAssets(workspaceId: workspace.id, AssetSearchQuery(type: "image"))
        if let asset = hits.data.first {
            let before = try await api.assetVersions(assetId: asset.id)
            let v = try await api.createAssetVersion(assetId: asset.id, url: asset.url, width: 640, height: 360, metadata: ["source": .string("live-test")])
            #expect(v.version == (before.map(\.version).max() ?? 0) + 1 && v.status == .active)
            #expect(try await api.promoteAssetVersion(assetId: asset.id, versionId: v.id).status == .promoted)
            #expect(try await api.archiveAssetVersion(assetId: asset.id, versionId: v.id).status == .archived)
            try await api.deleteAssetVersion(assetId: asset.id, versionId: v.id)
            #expect(try await api.assetVersions(assetId: asset.id).contains { $0.id == v.id } == false)
        }

        let status = try await api.comfyUIStatus()
        #expect(status.url != nil)
        let wf = try await api.saveComfyUIWorkflow(workspaceId: workspace.id, name: "Live wf", description: "test",
                                                   workflow: ["1": .object(["class_type": .string("LoadImage"), "inputs": .object(["image": .string("__IMAGE_URL__")])])])
        #expect(try await api.comfyUIWorkflows(workspaceId: workspace.id).contains { $0.id == wf.id && $0.name == "Live wf" })
        let renamed = try await api.saveComfyUIWorkflow(workspaceId: workspace.id, id: wf.id, name: "Live wf 2", workflow: wf.workflow)
        #expect(renamed.id == wf.id && renamed.name == "Live wf 2")
        try await api.deleteComfyUIWorkflow(wf.id)
        #expect(try await api.comfyUIWorkflows(workspaceId: workspace.id).contains { $0.id == wf.id } == false)
    }
}

@Suite struct ProjectTemplateLanguageTests {
    /// The template's name is only a placeholder: typing replaces it, an empty field uses it.
    @Test func projectNameIsTypedOrTheTemplatesName() {
        #expect(ProjectTemplate.projectName(typed: "", suggested: "Kortfilm (5 min)") == "Kortfilm (5 min)")
        #expect(ProjectTemplate.projectName(typed: "  ", suggested: "Kortfilm (5 min)") == "Kortfilm (5 min)")
        #expect(ProjectTemplate.projectName(typed: " Fyrvaktaren ", suggested: "Kortfilm (5 min)") == "Fyrvaktaren")
        #expect(ProjectTemplate.projectName(typed: "", suggested: "").isEmpty)
    }

    /// Template content follows the app's language: every template call asks for `lang=sv`
    /// in Swedish (and `lang=en` in English).
    @Test(.swedish) func templateCallsAskForTheAppLanguage() async throws {
        #expect(Localization.$override.withValue(.english) { ProjectTemplate.contentLanguage } == "en")
        #expect(ProjectTemplate.contentLanguage == "sv")
        AudioStubProtocol.setHandler({ r in
            guard URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "lang", value: "sv")] else {
                return .json(400, #"{"error":"no lang"}"#)
            }
            switch (r.httpMethod, r.url?.path()) {
            case ("GET", "/api/templates"):
                return .json(200, #"{"data":[{"id":"short-film","name":"Kortfilm (5 min)","category":"narrative","sceneCount":5}]}"#)
            case ("GET", "/api/templates/short-film"):
                return .json(200, #"{"data":{"id":"short-film","name":"Kortfilm (5 min)","stories":[{"name":"Akt 1: Uppbyggnad","scenes":[{"name":"Scen 1: Öppning","shots":[{"description":"Etablerande vidbild av platsen","shotType":"wide"}]}]}]}}"#)
            case ("POST", "/api/templates/short-film/apply"):
                let b = AudioStubProtocol.body(r)
                guard b["workspaceId"] as? String == "w-1", b["projectName"] as? String == "Fyrvaktaren" else { return .json(400, #"{"error":"bad"}"#) }
                return .json(201, #"{"data":{"id":"p-1","workspaceId":"w-1","name":"Fyrvaktaren","createdById":"u-1","createdAt":"2026-11-15T10:00:00.000Z","updatedAt":"2026-11-15T10:00:00.000Z"}}"#)
            default:
                return .json(404, #"{"error":"Not found"}"#)
            }
        }, host: "templates-lang")
        let api = AudioStubProtocol.api("templates-lang")
        #expect(try await api.projectTemplates().first?.name == "Kortfilm (5 min)")
        #expect(try await api.projectTemplate("short-film").stories.first?.name == "Akt 1: Uppbyggnad")
        #expect(try await api.applyTemplate("short-film", workspaceId: "w-1", projectName: "Fyrvaktaren").name == "Fyrvaktaren")
    }
}
