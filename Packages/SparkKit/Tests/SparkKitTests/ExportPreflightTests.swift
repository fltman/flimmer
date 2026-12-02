import Foundation
import Testing
@testable import SparkKit

/// Every export says how many files are missing before it is made (Models/ExportPreflight.swift),
/// and the agent API tells "only the thumbnail is left" from "nothing is left"
/// (Agent/AgentMissingMedia.swift).
@MainActor
@Suite struct ExportPreflightTests {
    /// The server's shape (videoproducer services/export-preflight.ts).
    nonisolated static let json = #"""
    {"projectId":"p1","missing":2,"withThumbnail":1,"shotsTotal":4,
     "shots":[{"shotId":"s2","shotName":"1B","sceneId":"sc1","sceneName":"Scen 1","state":"gone","assetIds":["a1"]},
              {"shotId":"s3","shotName":"2A","sceneId":"sc2","sceneName":"Scen 2","state":"thumbnailOnly","assetIds":["a2"]},
              {"shotId":"s4","shotName":"2B","sceneId":"sc2","sceneName":"Scen 2","state":"gone","assetIds":["a1"]}],
     "scenes":[{"sceneId":"sc1","sceneName":"Scen 1","shots":1},{"sceneId":"sc2","sceneName":"Scen 2","shots":2}]}
    """#
    static func preflight() throws -> ExportPreflight { try APIClient.decoder.decode(ExportPreflight.self, from: Data(json.utf8)) }

    @Test(.swedish) func theQuestionSaysHowManyFilesWhichShotsAndWhatItMeansForThisExport() throws {
        let question = ExportPreflightQuestion(kind: .finalCutPackage, host: "project", preflight: try Self.preflight())
        #expect(question.headline == "2 filer som Final Cut-paketet använder finns inte kvar på servern")
        #expect(question.message == "3 shots i 2 scener berörs. Filerna kommer inte med i paketet. Paketets fil missing-media.txt räknar upp dem. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        #expect(question.sceneLines == ["Scen 1: 1B (filen saknas helt)", "Scen 2: 2A (miniatyren finns kvar), 2B (filen saknas helt)"])
        #expect(question.kind.continueTitle == "Exportera ändå" && ExportPreflightQuestion.cancelTitle == "Avbryt")
        #expect(question.spoken.components(separatedBy: "\n").count == 4)
        // One file, one shot; and every kind has its own words.
        let one = ExportPreflight(missing: 1, shots: [.init(shotId: "s", shotName: "1A", sceneName: "Scen 1", state: "thumbnailOnly")])
        let share = ExportPreflightQuestion(kind: .shareLink, host: "share", preflight: one)
        #expect(share.headline == "1 fil som delningslänken använder finns inte kvar på servern")
        #expect(share.message == "1 shot i 1 scen berörs. Den som öppnar länken ser en miniatyr i låg upplösning i stället för originalet i 1 shot. Filen går inte att hämta tillbaka. Generera den igen eller byt ut filen.")
        // A share link says what the receiver sees, with the numbers: thumbnails in low
        // resolution where they are left, and how many shots cannot be shown at all.
        let mixed = ExportPreflightQuestion(kind: .shareLink, host: "share", preflight: try Self.preflight())
        #expect(mixed.shareConsequence == "Den som öppnar länken ser en miniatyr i låg upplösning i stället för originalet i 1 shot. 2 shots kan inte visas alls: där står det att filen inte finns kvar.")
        #expect(mixed.message.hasPrefix("3 shots i 2 scener berörs. Den som öppnar länken ser en miniatyr"))
        func shot(_ n: Int, _ state: String) -> ExportPreflight.Shot { .init(shotId: "s\(n)", shotName: "\(n)", sceneName: "Scen 1", state: state) }
        let many = ExportPreflightQuestion(kind: .shareLink, host: "share",
                                           preflight: ExportPreflight(missing: 28, shots: (0..<26).map { shot($0, "thumbnailOnly") } + (26..<28).map { shot($0, "gone") }))
        #expect(many.shareConsequence == "Den som öppnar länken ser miniatyrer i låg upplösning i stället för originalen i 26 shots. 2 shots kan inte visas alls: där står det att filen inte finns kvar.")
        let allGone = ExportPreflightQuestion(kind: .shareLink, host: "share", preflight: ExportPreflight(missing: 1, shots: [shot(1, "gone")]))
        #expect(allGone.shareConsequence == "1 shot kan inte visas alls: där står det att filen inte finns kvar.")
        #expect(share.kind.continueTitle == "Skapa länken ändå")
        #expect(Set(ExportKind.allCases.map(\.consequence)).count >= 5 && ExportKind.allCases.allSatisfy { !$0.noun.isEmpty && !$0.continueTitle.isEmpty })
    }

    @Test func nothingMissingOrNothingKnownGoesOnWithoutAQuestion() async throws {
        let model = ExportPreflightModel()
        #expect(await model.confirm(.timelineFile, host: "project") { ExportPreflight(missing: 0, shots: []) })
        #expect(await model.confirm(.timelineFile, host: "project") { nil }, "an older server: nothing is known")
        #expect(await model.confirm(.timelineFile, host: "project") { throw URLError(.timedOut) }, "a failed check never stops an export")
        #expect(model.question == nil)
    }

    @Test func somethingMissingAsksOnceAndTheAnswerDecides() async throws {
        let model = ExportPreflightModel()
        let preflight = try Self.preflight()
        for goOn in [true, false] {
            let asked = Task { await model.confirm(.storyboardPDF, host: "storyboardPDF") { preflight } }
            await TestWait.until { model.question != nil }
            #expect(model.question?.kind == .storyboardPDF && model.question?.host == "storyboardPDF" && model.question?.preflight.missing == 2)
            model.answer(goOn)
            #expect(await asked.value == goOn)
            #expect(model.question == nil)
        }
        // A second export while a question is up: the first is answered "no", one question at a time.
        let first = Task { await model.confirm(.finalCutPackage, host: "project") { preflight } }
        await TestWait.until { model.question != nil }
        let firstId = model.question?.id
        let second = Task { await model.confirm(.shareLink, host: "share") { preflight } }
        await TestWait.until { model.question?.id != firstId }
        #expect(await first.value == false)
        #expect(model.question?.kind == .shareLink)
        model.answer(true)
        #expect(await second.value)
        // Answering when nothing is asked does nothing.
        model.answer(true)
        #expect(model.question == nil)
    }

    @Test func thePreflightIsAskedWithTheExportsScopeAndAnOlderServerIsNothingKnown() async throws {
        nonisolated(unsafe) var asked: [String] = []
        let lock = NSLock()
        StubProtocol.setHandler({ request in
            lock.withLock { asked.append((request.url?.path ?? "") + (request.url?.query.map { "?\($0)" } ?? "")) }
            return request.url?.path == "/api/projects/p1/export/preflight" ? (200, #"{"data":\#(Self.json)}"#) : (404, #"{"error":"Not found"}"#)
        }, host: "export-preflight.test")
        let api = APIClient(baseURL: URL(string: "http://export-preflight.test")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let answer = try #require(try await api.exportPreflight(projectId: "p1", sceneIds: ["sc1", "sc2"]))
        #expect(answer.missing == 2 && answer.shots.map(\.shotName) == ["1B", "2A", "2B"] && answer.shots[1].isGone == false)
        #expect(try await api.exportPreflight(projectId: "p1") != nil)
        #expect(try await api.exportPreflight(projectId: "older") == nil)
        #expect(lock.withLock { asked } == ["/api/projects/p1/export/preflight?sceneIds=sc1,sc2", "/api/projects/p1/export/preflight", "/api/projects/older/export/preflight"])
    }

    /// The app's side, by the source (the app target has no unit tests): every export asks the
    /// one question first, and every control of the question has an identifier.
    @Test @concurrent nonisolated func everyExportAsksFirstAndTheQuestionsControlsHaveIdentifiers() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let sheet = source("Support/ExportPreflightSheet.swift"), let session = source("Projects/ProjectSession.swift"), let screen = source("Projects/ProjectScreen.swift"),
              let timeline = source("Timeline/TimelineScreen.swift"), let pdf = source("Creative/TeamChatPanel.swift"),
              let presets = source("ProductionTools/ExportPresetsSheet.swift"), let animatic = source("AudioTools/AnimaticScreen.swift"),
              let render = source("Timeline/TimelineRenderSheet.swift") else { return }
        for id in ["exportPreflight.sheet", "exportPreflight.headline", "exportPreflight.message", "exportPreflight.shots", "exportPreflight.cancel", "exportPreflight.continue"] {
            #expect(sheet.contains(".accessibilityIdentifier(\"\(id)\")"), "\(id)")
        }
        /// The question comes before the request that makes the export, in the same function.
        func asksBefore(_ text: String, _ ask: String, _ make: String, _ what: String) {
            guard let asked = text.range(of: ask), let made = text.range(of: make) else { Issue.record("\(what): not found"); return }
            #expect(asked.lowerBound < made.lowerBound, "\(what)")
        }
        asksBefore(session, "confirmExport(.finalCutPackage", "packageExport.start(api: api", "Final Cut package")
        asksBefore(timeline, "confirmExport(.timelineFile", "session.api.exportTimeline(format", "plain exports")
        asksBefore(pdf, "confirmExport(.storyboardPDF", "session.api.storyboardPDF(", "storyboard PDF")
        asksBefore(presets, "confirmExport(.batchExport", "session.api.batchExport(", "batch export")
        asksBefore(animatic, "confirmExport(.animatic", "session.api.createAnimatic(", "animatic")
        // Each asking view shows the question over itself.
        for (text, host) in [(screen, "project"), (pdf, "storyboardPDF"), (presets, "exportPresets"), (animatic, "animatic")] {
            #expect(text.contains(".exportPreflightQuestion(session.exportPreflight, host: ExportPreflightHost.\(host))"), "\(host)")
        }
        // What starts an export is pressed by identifier too.
        #expect(timeline.contains(#".accessibilityIdentifier("timeline.export.\(format.rawValue)")"#))
        // The render names the shots in its own sheet, before it starts.
        #expect(render.contains("MissingMediaText.exportWarning(session.shotsWithMissingMedia(inScenes: sceneIds))") && render.contains("render.missingMedia"))
    }

    // MARK: The agent API

    @Test func mediaMissingIsARegisteredReadOfTheAdvancedTier() throws {
        let op = try #require(AgentOperations.all.first { $0.name == "media.missing" })
        #expect([op.method.rawValue, op.path] == ["GET", "/api/v1/projects/current/media/missing"])
        #expect(op.tier == .advanced && op.requires == .openProject && !op.paid && !op.startsJob && !op.undoable)
        guard case .operation(let routed, _) = AgentRouter.match(method: "GET", path: "/api/v1/projects/current/media/missing") else {
            Issue.record("media.missing is not routed"); return
        }
        #expect(routed.name == "media.missing")
        // The project's own routes are not shadowed by it, nor it by them.
        guard case .operation(let open, let params) = AgentRouter.match(method: "POST", path: "/api/v1/projects/6f1c/open") else { Issue.record("projects.open is not routed"); return }
        #expect(open.name == "projects.open" && params["id"] == "6f1c")
        #expect(op.summary.contains("thumbnailOnly") && op.summary.contains("gone"))
    }

    @Test func theAnswerTellsThumbnailOnlyFromGone() throws {
        let report = try MissingMediaRowsTests.report()
        let answer = AgentMissingMedia.report(report)
        #expect(answer["missing"]?.doubleValue == 8 && answer["thumbnailOnly"]?.doubleValue == 2 && answer["gone"]?.doubleValue == 6)
        guard case .array(let files)? = answer["files"] else { Issue.record("no files"); return }
        func file(_ key: String, _ id: String) -> JSONValue? { files.first { $0[key]?.stringValue == id } }
        let a1 = try #require(file("assetId", "a1"))
        #expect(a1["state"]?.stringValue == "thumbnailOnly" && a1["thumbnailUrl"]?.stringValue == "/uploads/thumbs/a1.webp" && a1["nodeId"] == .null)
        #expect(a1["prompt"]?.stringValue?.hasPrefix("A lighthouse") == true && a1["createdAt"]?.stringValue == "2026-11-03T09:10:00.000Z")
        guard case .array(let takes)? = a1["usedIn"]?["takes"] else { Issue.record("no takes"); return }
        #expect(takes.first?["shotName"]?.stringValue == "Shot 4B" && takes.first?["sceneName"]?.stringValue == "Scen 2")
        let a2 = try #require(file("assetId", "a2"))
        #expect(a2["state"]?.stringValue == "gone" && a2["thumbnailUrl"] == .null, "nothing an agent could try to show")
        // A canvas node's own file: by node id, no asset.
        let film = try #require(file("nodeId", "film"))
        #expect(film["assetId"] == .null && film["state"]?.stringValue == "gone" && film["kind"]?.stringValue == "video")
        #expect(try #require(file("nodeId", "film-thumb"))["state"]?.stringValue == "thumbnailOnly")
        // On listed nodes and shots: the two fields, or nothing at all.
        #expect(AgentMissingMedia.fields(nil).isEmpty)
        #expect(AgentMissingMedia.fields(.missing) == ["fileMissing": true, "state": "gone"])
        #expect(AgentMissingMedia.fields(.originalMissing(thumbnail: "/uploads/thumbs/a.webp")) == ["fileMissing": true, "state": "thumbnailOnly"])
        #expect(AgentMissingMedia.unsupported.status == 409)
    }

    @Test @concurrent nonisolated func aShotSaysWhatItsShownTakeIsMissing() async throws {
        func shot(_ takes: String) throws -> Shot {
            try APIClient.decoder.decode(Shot.self, from: Data(#"{"id":"s","sceneId":"sc","name":"1A","status":"none","sortOrder":0,"takes":[\#(takes)]}"#.utf8))
        }
        func take(_ id: String, asset: String, selected: Bool, version: Int = 1) -> String {
            #"{"id":"\#(id)","shotId":"s","assetId":"\#(asset)","version":\#(version),"isSelected":\#(selected),"asset":{"id":"\#(asset)","type":"image","url":"/uploads/generated/\#(asset).png","filename":"Image"}}"#
        }
        let index = MissingMediaIndex(try MissingMediaRowsTests.report(), server: nil)
        #expect(index.availability(ofShot: try shot(take("t1", asset: "a2", selected: true))) == .missing)
        #expect(index.availability(ofShot: try shot(take("t1", asset: "a1", selected: true))) == .originalMissing(thumbnail: "/uploads/thumbs/a1.webp"))
        #expect(index.availability(ofShot: try shot(take("t1", asset: "here", selected: true))) == nil)
        // An older take that is gone is not what the shot shows.
        #expect(index.availability(ofShot: try shot(take("t1", asset: "here", selected: true) + "," + take("t2", asset: "a2", selected: false, version: 2))) == nil)
        #expect(index.availability(ofShot: try shot("")) == nil)
        // The app's side, by the source.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let controller = try? String(contentsOf: root.appendingPathComponent("App/Sources/Agent/AgentController.swift"), encoding: .utf8) else { return }
        #expect(controller.contains(#"case "media.missing": return try await missingMedia()"#))
        #expect(controller.contains("missing: canvas.mediaAvailability(of: node)"))
        #expect(controller.contains("AgentMissingMedia.fields(session.missingMedia.availability(ofShot: shot))"))
    }
}
