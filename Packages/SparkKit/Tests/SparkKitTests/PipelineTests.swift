import Foundation
import Testing
@testable import SparkKit

private let sampleScript = """
Title: Kaffet
Author: Test

FADE IN:

INT. KÖK - DAG

Karin häller upp kaffe. Koppen svämmar över.

KARIN
Vad gör du här?

OLLE (V.O.)
(viskar)
Jag bor här: sedan i går.

Olle sätter sig.

Han ler.

EXT. GATA - NATT

Regn mot asfalten.

KARIN (CONT'D)
Vi går.
Nu.

INT. KÖK - DAG

KARIN
Nej.

KARIN
Nej.
"""

private func plan(_ text: String = sampleScript, options: ScriptAnimaticPlan.Options = .init()) -> ScriptAnimaticPlan {
    ScriptAnimaticPlan(blocks: ScreenplayText.blocks(fromFountain: text), options: options)
}

@Suite(.swedish) struct ScriptAnimaticPlanTests {
    @Test func oneShotPerBeatWithNamedDialogue() {
        let p = plan()
        #expect(p.scenes.map(\.name) == ["INT. KÖK - DAG", "EXT. GATA - NATT", "INT. KÖK - DAG (2)"])
        let kitchen = p.scenes[0].shots
        #expect(kitchen.map(\.kind) == [.action, .dialogue, .dialogue, .action, .action])
        #expect(kitchen[0].dialogue == nil)
        #expect(kitchen[0].description == "Karin häller upp kaffe. Koppen svämmar över.")
        #expect(kitchen[1].dialogue == "KARIN: Vad gör du här?")
        // Extension dropped, parenthetical kept as context, colon inside the line untouched.
        #expect(kitchen[2].dialogue == "OLLE: Jag bor här: sedan i går.")
        #expect(kitchen[2].description == "OLLE (viskar)")
        // Line breaks inside a speech become spaces.
        #expect(p.scenes[1].shots.map(\.dialogue) == [nil, "KARIN: Vi går. Nu."])
        #expect(p.scenes[2].shots.map(\.dialogue) == ["KARIN: Nej.", "KARIN: Nej."])
        // Ids are unique across the plan.
        #expect(Set(p.includedShots.map(\.id)).count == p.includedShots.count)
    }

    @Test func segmentsMatchWhatTheServerDerives() {
        let p = plan()
        #expect(p.segments.map(\.characterName) == ["KARIN", "OLLE", "KARIN", "KARIN", "KARIN"])
        #expect(p.segments[1].line == "Jag bor här: sedan i går.")
        #expect(p.speakers == ["KARIN", "OLLE"])
        #expect(p.billableCharacters == p.segments.reduce(0) { $0 + $1.line.count })
    }

    @Test func optionsAndDeselection() {
        #expect(plan(options: .init(mergeConsecutiveAction: true)).scenes[0].shots.last?.description == "Olle sätter sig.\n\nHan ler.")
        #expect(plan(options: .init(includeAction: false)).includedShots.allSatisfy { $0.kind == .dialogue })
        var p = plan()
        p.scenes[1].isIncluded = false
        p.scenes[0].shots[1].isIncluded = false
        #expect(p.includedScenes.count == 2)
        #expect(p.segments.map(\.line) == ["Jag bor här: sedan i går.", "Nej.", "Nej."])
        // Editing the speaker changes what the radio play will call it.
        p.scenes[0].shots[2].speaker = "Olle: far (V.O.)"
        #expect(p.segments[0].characterName == "Olle far")
    }

    @Test func headinglessAndEmptyScripts() {
        #expect(plan("").isEmpty)
        #expect(plan("FADE IN:").isEmpty)
        let p = plan("Det regnar.\n\nANNA\nHej.")
        #expect(p.scenes.map(\.name) == ["Inledning"])
        #expect(p.scenes[0].shots.count == 2)
    }

    @Test func speakerNamesAreSafeForTheServer() {
        #expect(ScriptAnimaticPlan.speakerName(fromCue: "KARIN (O.S.) ^") == "KARIN")
        #expect(ScriptAnimaticPlan.speakerName(fromCue: "  ") == "Narrator")
        let long = ScriptAnimaticPlan.speakerName(fromCue: String(repeating: "Å", count: 80))
        #expect(long.utf16.count <= 49)
        // The server only splits on a colon before UTF-16 index 50.
        let segs = RadioPlayPreview.segments(fromDialogue: ["\(long): Hej", "Bara berättande text", "  ", nil,
                                                            String(repeating: "x", count: 50) + ": sent kolon", ": tom"])
        #expect(segs.map(\.characterName) == [long, "Narrator", "Narrator", "Narrator"])
        #expect(segs[0].line == "Hej")
    }

    @Test func sceneKeysIgnoreNumbersAndDashes() {
        let key = ScriptAnimaticPlan.sceneKey
        #expect(key("12. INT. KÖK – DAG") == key("int. kök - dag"))
        #expect(key("INT. KÖK - DAG #12#") == key("INT.  KÖK - DAG."))
        #expect(key("INT. KÖK - DAG (2)") != key("INT. KÖK - DAG"))
        #expect(key("2001") == "2001")
    }

    @Test func durationsFollowLineLength() {
        #expect(ScriptAnimaticPlan.estimatedDuration(forLine: "Nej.") == 1.5)
        #expect(ScriptAnimaticPlan.estimatedDuration(forLine: String(repeating: "a", count: 60)) == 4.6)
        #expect(ScriptAnimaticPlan.estimatedDuration(forDialogue: "KARIN: " + String(repeating: "a", count: 60)) == 4.6)
    }

    @Test func shotOrderMirrorsTheServer() {
        let shots = [Shot(id: "b2", sceneId: "b", name: "", sortOrder: 1), Shot(id: "a1", sceneId: "a", name: "", sortOrder: 0),
                     Shot(id: "b1", sceneId: "b", name: "", sortOrder: 0), Shot(id: "x", sceneId: "other", name: ""),
                     Shot(id: "c1", sceneId: "c", name: "", sortOrder: 0)]
        // Equal sortOrder: the requested order decides. A lower sortOrder still wins.
        let ordered = RadioPlayPreview.orderedShots(shots, scenes: [(id: "a", sortOrder: 0), (id: "b", sortOrder: 0), (id: "c", sortOrder: -1)],
                                                    requestedSceneIds: ["b", "a", "c"])
        #expect(ordered.map(\.id) == ["c1", "b1", "b2", "a1"])
    }
}

@Suite(.swedish) struct ScriptAnimaticDiffTests {
    @Test func everythingIsNewInAnEmptyProject() {
        let diff = ScriptAnimaticDiff(plan: plan(), existing: .init())
        #expect(diff.scenesToCreate == 3 && diff.shotsToCreate == 9 && diff.existingShots == 0)
        #expect(!diff.isSatisfied)
        #expect(diff.summary == "3 nya scener, 9 nya shots")
    }

    @Test func existingScenesAndShotsAreNotDuplicated() {
        let existing = ProjectStructureSnapshot(scenes: [
            .init(id: "s1", name: "int. kök – dag", shots: [
                Shot(id: "k1", sceneId: "s1", name: "Shot 1", dialogue: "KARIN:  Vad gör du här?"),
                Shot(id: "k2", sceneId: "s1", name: "Eget", description: "olle sätter sig."),
                Shot(id: "k3", sceneId: "s1", name: "Han ler."),
                Shot(id: "k4", sceneId: "s1", name: "Annat", dialogue: "OLLE: Något helt annat"),
            ]),
            .init(id: "s3", name: "INT. KÖK - DAG (2)", shots: [Shot(id: "n1", sceneId: "s3", name: "x", dialogue: "KARIN: Nej.")]),
        ])
        let diff = ScriptAnimaticDiff(plan: plan(), existing: existing)
        #expect(diff.scenes.map(\.existingSceneId) == ["s1", nil, "s3"])
        // Matched by dialogue, by description and by name; the unrelated shot is left alone.
        #expect(diff.scenes[0].shots.map(\.existingShotId) == [nil, "k1", nil, "k2", "k3"])
        // Two identical lines need two shots: only one exists.
        #expect(diff.scenes[2].shots.map(\.existingShotId) == ["n1", nil])
        #expect(diff.scenesToCreate == 1 && diff.shotsToCreate == 5 && diff.existingShots == 4)
        #expect(diff.summary == "1 ny scen, 5 nya shots · 2 scener och 4 shots finns redan")
    }

    @Test func deselectedPartsAreLeftOut() {
        var p = plan()
        p.scenes[0].isIncluded = false
        p.scenes[1].shots[0].isIncluded = false
        let diff = ScriptAnimaticDiff(plan: p, existing: .init())
        #expect(diff.scenes.map(\.plan.name) == ["EXT. GATA - NATT", "INT. KÖK - DAG (2)"])
        #expect(diff.shotsToCreate == 3)
    }
}

// MARK: - The whole chain against a fake server

/// In-memory fake of the free endpoints the flow uses, mirroring the server's behaviour
/// (scene `sortOrder` 0, radio play segments from `NAME: line`, 3 s animatic shots).
private final class FakePipelineServer: @unchecked Sendable {
    let lock = NSLock()
    var stories: [[String: Any]] = []
    var scenes: [[String: Any]] = []
    var shots: [[String: Any]] = []
    var radioPlays: [[String: Any]] = []
    var animatics: [[String: Any]] = []
    var posts: [String] = []
    /// Shot creations left before the server starts failing (nil = never).
    var shotBudget: Int?
    var nextId = 0

    let now = "2026-01-02T03:04:05.000Z"

    func id(_ prefix: String) -> String { nextId += 1; return "\(prefix)\(nextId)" }

    func orderedShots(_ sceneIds: [String]) -> [[String: Any]] {
        sceneIds.flatMap { sid in
            shots.filter { $0["sceneId"] as? String == sid }.sorted { ($0["sortOrder"] as! Int) < ($1["sortOrder"] as! Int) }
        }
    }

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let path = r.url!.path
        let parts = path.split(separator: "/").map(String.init)
        let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func json(_ o: Any, _ status: Int = 200) -> (Int, String) {
            (status, String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self))
        }
        if r.httpMethod == "POST" { posts.append(path) }
        switch (r.httpMethod!, path) {
        case ("GET", "/api/projects/p1"):
            let tree = stories.map { story -> [String: Any] in
                var s = story
                s["scenes"] = scenes.filter { $0["storyId"] as? String == story["id"] as? String }
                return s
            }
            return json(["id": "p1", "workspaceId": "w", "name": "P", "myRole": "owner", "stories": tree])
        case ("POST", "/api/projects/p1/stories"):
            let story: [String: Any] = ["id": id("st"), "projectId": "p1", "name": body["name"]!, "sortOrder": 0]
            stories.append(story)
            return json(story, 201)
        case ("POST", let p) where p.hasPrefix("/api/stories/") && p.hasSuffix("/scenes"):
            let scene: [String: Any] = ["id": id("sc"), "storyId": parts[2], "name": body["name"]!, "sortOrder": 0]
            scenes.append(scene)
            return json(scene, 201)
        case ("GET", let p) where p.hasPrefix("/api/scenes/"):
            return json(["id": parts[2], "shots": shots.filter { $0["sceneId"] as? String == parts[2] }])
        case ("POST", let p) where p.hasPrefix("/api/scenes/") && p.hasSuffix("/shots"):
            if let budget = shotBudget {
                if budget <= 0 { return (500, #"{"error":"Databasen svarar inte"}"#) }
                shotBudget = budget - 1
            }
            var shot: [String: Any] = ["id": id("sh"), "sceneId": parts[2], "name": body["name"]!, "status": "none",
                                       "sortOrder": body["sortOrder"] ?? 0]
            if let d = body["description"] { shot["description"] = d }
            if let d = body["dialogue"] { shot["dialogue"] = d }
            shots.append(shot)
            return json(shot, 201)
        case ("GET", "/api/projects/p1/radio-plays"):
            return json(radioPlays)
        case ("POST", "/api/projects/p1/radio-play"):
            let sceneIds = body["sceneIds"] as! [String]
            let segments = RadioPlayPreview.segments(fromDialogue: orderedShots(sceneIds).map { $0["dialogue"] as? String })
                .map { ["characterName": $0.characterName, "line": $0.line] }
            let play: [String: Any] = ["id": id("rp"), "projectId": "p1", "name": body["name"]!, "sceneIds": sceneIds,
                                       "voiceAssignments": [String: String](), "status": "draft", "segments": segments,
                                       "createdAt": now, "updatedAt": now]
            radioPlays.insert(play, at: 0)
            return json(play)
        case ("GET", "/api/projects/p1/animatics"):
            return json(animatics)
        case ("POST", "/api/projects/p1/animatic"):
            let sceneIds = body["sceneIds"] as! [String]
            var animatic: [String: Any] = ["id": id("an"), "projectId": "p1", "name": body["name"]!, "sceneIds": sceneIds, "fps": 24,
                                           "status": "draft", "createdAt": now, "updatedAt": now,
                                           "timeline": orderedShots(sceneIds).map { ["shotId": $0["id"]!, "duration": 3] }]
            if let rp = body["radioPlayId"] { animatic["radioPlayId"] = rp }
            animatics.insert(animatic, at: 0)
            return json(animatic)
        case ("PATCH", let p) where p.hasPrefix("/api/animatics/"):
            guard let i = animatics.firstIndex(where: { $0["id"] as? String == parts[2] }) else { return (404, #"{"error":"nope"}"#) }
            for (k, v) in body { animatics[i][k] = v }
            return json(animatics[i])
        default:
            return (404, #"{"error":"not found: \#(path)"}"#)
        }
    }
}

@MainActor
@Suite(.swedish) struct ScriptAnimaticRunTests {
    private func make(_ host: String) -> (FakePipelineServer, ScriptAnimaticRun) {
        let server = FakePipelineServer()
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return (server, ScriptAnimaticRun(api: api, projectId: "p1"))
    }

    @Test func createsScenesShotsRadioPlayAndLinkedAnimatic() async throws {
        let (server, run) = make("pipeline-ok")
        await run.run(plan: plan(), name: "Kaffet")

        #expect(run.isFinished && run.failure == nil)
        #expect(server.stories.count == 1)
        let sceneNames = try server.scenes.map { try #require($0["name"] as? String) }
        #expect(sceneNames == ["INT. KÖK - DAG", "EXT. GATA - NATT", "INT. KÖK - DAG (2)"])
        #expect(server.shots.count == 9 && run.createdShots == 9 && run.createdScenes == 3)
        let sceneIds = try server.scenes.map { try #require($0["id"] as? String) }
        #expect(run.sceneIds == sceneIds)
        #expect(run.radioPlay?.segments.map(\.characterName) == ["KARIN", "OLLE", "KARIN", "KARIN", "KARIN"])
        #expect(run.animatic?.radioPlayId == run.radioPlay?.id)
        #expect(run.animatic?.timeline.count == 9)
        // Silent shots keep 3 s; dialogue shots get a reading-time length.
        #expect(run.animatic?.timeline.map(\.duration) == [3, 1.6, 2.3, 3, 3, 3, 1.5, 1.5, 1.5])
        #expect(run.state(of: .shots) == .done("9 shots skapade"))
        // Nothing paid was called.
        #expect(!server.posts.contains { $0.contains("generate") })

        // A second run finds everything and creates nothing.
        let before = server.posts.count
        await run.run(plan: plan(), name: "Kaffet")
        #expect(server.posts.count == before)
        #expect(run.isFinished && server.radioPlays.count == 1 && server.animatics.count == 1)
        #expect(run.state(of: .scenes) == .done("3 scener fanns redan"))
    }

    @Test func aFailedRunKeepsWhatItMadeAndResumes() async throws {
        let (server, run) = make("pipeline-resume")
        server.shotBudget = 4
        await run.run(plan: plan(), name: "Kaffet")

        #expect(run.failure?.step == .shots)
        #expect(run.failure?.message.contains("Databasen svarar inte") == true)
        #expect(run.failure?.message.contains("finns kvar") == true)
        #expect(run.state(of: .scenes).isFinished && run.state(of: .radioPlay) == .pending)
        #expect(server.scenes.count == 3 && server.shots.count == 4 && server.radioPlays.isEmpty)

        server.lock.withLock { server.shotBudget = nil }
        await run.run(plan: plan(), name: "Kaffet")
        #expect(run.isFinished)
        #expect(server.scenes.count == 3 && server.shots.count == 9)
        #expect(run.createdShots == 9)
        // Order within the first scene is the script's.
        let first = try server.orderedShots([run.sceneIds[0]]).map { try #require($0["name"] as? String) }
        #expect(first.first == "Karin häller upp kaffe. Koppen svämmar…" && first.last == "Han ler.")
        #expect(run.radioPlay?.segments.count == 5 && run.animatic?.timeline.count == 9)
    }

    @Test func aScriptWithoutDialogueSkipsTheRadioPlay() async {
        let (server, run) = make("pipeline-silent")
        await run.run(plan: plan("INT. RUM - DAG\n\nTystnad."), name: "")
        #expect(run.isFinished && run.radioPlay == nil && server.radioPlays.isEmpty)
        #expect(run.animatic?.name == "Animatic" && run.animatic?.radioPlayId == nil)
        if case .skipped = run.state(of: .radioPlay) {} else { Issue.record("radio play step should be skipped") }
    }

    @Test func anEmptyPlanFailsWithoutCalls() async {
        let (server, run) = make("pipeline-empty")
        await run.run(plan: plan(""), name: "X")
        #expect(run.failure?.step == .scenes && server.posts.isEmpty)
    }
}

// MARK: - Cost

@Suite struct CostEstimateTests {
    let rates = CostRates(elevenLabsUSDPer1000Characters: 0.30)

    @Test(.swedish) func elevenLabsIsPerThousandCharacters() {
        #expect(CostEstimate.elevenLabs(characters: 400, rates: rates).label() == "≈ $0,12")
        #expect(CostEstimate.elevenLabs(characters: 0, rates: rates).label() == "Gratis")
        #expect(CostEstimate.elevenLabs(characters: 1, rates: rates).label() == "< $0,01")
        #expect(CostEstimate.usd(2500).label() == "≈ $2\u{00A0}500")
    }

    @Test(.swedish) func llmUsesCharactersOverFour() throws {
        #expect(CostEstimate.tokens(forCharacters: 4001) == 1001)
        let pricing = try JSONDecoder().decode(DiscoveredModel.Pricing.self, from: Data(#"{"prompt":0.000003,"completion":0.000015}"#.utf8))
        let estimate = CostEstimate.llm(inputCharacters: 40_000, outputCharacters: 4_000, pricing: pricing)
        #expect(abs((estimate.usd ?? 0) - 0.045) < 1e-9)
        // Per-million prices are recognised; missing or "varies" prices are unknown.
        let perMillion = try JSONDecoder().decode(DiscoveredModel.Pricing.self, from: Data(#"{"prompt":3,"completion":15}"#.utf8))
        #expect(abs((CostEstimate.llm(inputCharacters: 40_000, outputCharacters: 4_000, pricing: perMillion).usd ?? 0) - 0.045) < 1e-9)
        let varies = try JSONDecoder().decode(DiscoveredModel.Pricing.self, from: Data(#"{"prompt":-1}"#.utf8))
        #expect(CostEstimate.llm(inputCharacters: 100, pricing: varies) == .unknown)
        #expect(CostEstimate.llm(inputCharacters: 100, pricing: nil).label() == "kostnad okänd")
    }

    @Test func priceBookResolvesWorkspaceDefaults() throws {
        let catalog = try JSONDecoder().decode(ModelCatalog.self, from: Data("""
        {"models":[{"id":"img","name":"I","provider":"fal","costPerImage":0.04,"priceSource":"fal","priceFetchedAt":"2026-11-17T03:00:00.000Z","dimensions":[]},
                   {"id":"tok","name":"T","provider":"openrouter","costPerImage":3e-07,"dimensions":[]}],
         "videoModels":[{"id":"vid","name":"V","provider":"fal","costPerGeneration":0.5,"priceSource":"table","priceAsOf":"2026-11-17","dimensions":[]}]}
        """.utf8))
        let models = try JSONDecoder().decode([DiscoveredModel].self, from: Data("""
        [{"id":"chat-1","name":"C","provider":"openrouter","type":"multimodal","pricing":{"prompt":0.000001,"completion":0.000002}}]
        """.utf8))
        let settings = try JSONDecoder().decode(WorkspaceSettings.self, from: Data(#"{"defaultModel":"img","defaultVideoModel":"vid","defaultChatModel":"chat-1"}"#.utf8))
        let book = ModelPriceBook(catalog: catalog, textModels: models, settings: settings)
        #expect(book.image(count: 3) == .usd(0.04 * 3))
        #expect(book.image(modelId: "tok") == .unknown)
        #expect(book.image(modelId: "missing") == .unknown)
        #expect(book.video() == .usd(0.5))
        // No script model set: the chat model is used.
        #expect(abs((book.llm(.script, inputCharacters: 4_000_000).usd ?? 0) - 1) < 1e-9)
        #expect(book.llm(.vision, inputCharacters: 100) == .unknown)
        #expect(ModelPriceBook().llm(.chat, inputCharacters: 100) == .unknown)
        #expect(book.image() + .unknown == .unknown)
        #expect((book.image() + book.video()).usd == 0.54)
    }

    @Test func ratesPersistAndFallBack() throws {
        let name = "cost-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(CostRates(defaults: defaults) == CostRates())
        // No ElevenLabs price until the user enters the price of their own plan: an ElevenLabs
        // run's price is then unknown (it used to be an assumed 0.30 US$ per 1 000 characters).
        #expect(CostRates().elevenLabsUSDPer1000Characters == nil)
        #expect(CostEstimate.elevenLabs(characters: 400) == .unknown)
        CostRates(elevenLabsUSDPer1000Characters: 0.18).save(to: defaults)
        #expect(CostRates(defaults: defaults).elevenLabsUSDPer1000Characters == 0.18)
        defaults.set(-1.0, forKey: CostRates.elevenLabsDefaultsKey)
        #expect(CostRates(defaults: defaults).elevenLabsUSDPer1000Characters == nil, "not a price: none")
        CostRates().save(to: defaults)
        #expect(defaults.object(forKey: CostRates.elevenLabsDefaultsKey) == nil, "taking the price away removes it")
    }
}

@Suite struct ProjectCostSummaryTests {
    @Test func totalsPerModelAndDayForOneProject() throws {
        let json = """
        {"data":[
          {"id":"1","provider":"fal","model":"flux","cost":0.04,"status":"completed","projectId":"p","createdAt":"2026-03-01T10:00:00.000Z","prompt":"x"},
          {"id":"2","provider":"fal","model":"flux","cost":0.04,"status":"completed","projectId":"p","createdAt":"2026-03-01T12:00:00.000Z"},
          {"id":"3","provider":"fal","model":"kling","cost":0.5,"status":"completed","projectId":"p","createdAt":"2026-03-02T09:00:00.000Z"},
          {"id":"4","provider":"fal","model":"kling","cost":null,"status":"processing","projectId":"p","createdAt":"2026-03-02T09:30:00.000Z"},
          {"id":"5","provider":"fal","model":"flux","status":"failed","projectId":"p","createdAt":"2026-03-02T10:00:00.000Z"},
          {"id":"6","provider":"fal","model":"flux","cost":9,"status":"completed","projectId":"other","createdAt":"2026-03-02T10:00:00.000Z"},
          {"id":"7","provider":"fal","model":"flux","cost":9,"status":"completed","projectId":null,"createdAt":"2026-03-02T10:00:00.000Z"}
        ],"exportedAt":"2026-03-03T00:00:00.000Z","total":7}
        """
        struct Envelope: Decodable { let data: [GenerationLogEntry] }
        let entries = try APIClient.decoder.decode(Envelope.self, from: Data(json.utf8)).data
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let s = ProjectCostSummary(entries: entries, projectId: "p", calendar: utc)
        #expect(s.count == 4 && s.failed == 1 && s.unpriced == 1)
        #expect(abs(s.totalCost - 0.58) < 1e-9)
        #expect(s.models.map(\.model) == ["kling", "flux"])
        #expect(s.models[0].count == 2 && s.models[0].unpriced == 1)
        #expect(s.days.map(\.count) == [2, 2])
        #expect(abs(s.days[0].cost - 0.08) < 1e-9)
        #expect(s.dayModels.map(\.model) == ["flux", "kling"])
        #expect(ProjectCostSummary(entries: entries, projectId: "none").isEmpty)
    }

    /// A row without a date (or with one that cannot be read) counts in the totals and per model, but
    /// stays off the day axis: as `.distantPast` it made the axis 2 000 years wide and its step about
    /// 74 000 days.
    @Test func rowsWithoutADateStayOffTheDayAxisButCount() throws {
        let json = """
        [{"id":"1","provider":"fal","model":"flux","cost":0.04,"status":"completed","projectId":"p","createdAt":"2026-03-01T10:00:00.000Z"},
         {"id":"2","provider":"fal","model":"flux","cost":0.10,"status":"completed","projectId":"p"},
         {"id":"3","provider":"fal","model":"kling","cost":0.50,"status":"completed","projectId":"p","createdAt":null},
         {"id":"4","provider":"fal","model":"kling","cost":0.20,"status":"completed","projectId":"p","createdAt":"not a date"},
         {"id":"5","provider":"fal","model":"flux","cost":0.04,"status":"completed","projectId":"p","createdAt":"2026-03-21T10:00:00.000Z"},
         {"id":"6","provider":"fal","model":"flux","status":"failed","projectId":"p"}]
        """
        let entries = try APIClient.decoder.decode([GenerationLogEntry].self, from: Data(json.utf8))
        #expect(entries.map { $0.createdAt == nil } == [false, true, true, true, false, true])
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let s = ProjectCostSummary(entries: entries, projectId: "p", calendar: utc)
        #expect(s.count == 5 && s.undated == 3 && s.failed == 1)
        #expect(abs(s.totalCost - 0.88) < 1e-9, "the undated rows are in the total")
        #expect(s.models.first { $0.model == "kling" }?.count == 2 && abs((s.models.first { $0.model == "kling" }?.cost ?? 0) - 0.7) < 1e-9)
        #expect(s.days.map(\.count) == [1, 1], "only the dated rows have a day")
        #expect(s.days.allSatisfy { $0.day > Date(timeIntervalSince1970: 0) })
        #expect(s.dayModels.reduce(0) { $0 + $1.count } == 2)
        #expect(s.dayStride(calendar: utc) == 3, "20 days: a label every third day, not every 74 000th")
        let onlyUndated = ProjectCostSummary(entries: [entries[1]], projectId: "p", calendar: utc)
        #expect(onlyUndated.days.isEmpty && onlyUndated.count == 1 && onlyUndated.dayStride(calendar: utc) == 1)
    }
}

// MARK: - Live

/// The whole chain against a real server (free endpoints only) when SPARK_LIVE_URL is set.
/// Uses its own account, registered on first use.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LivePipelineTests {
    static let email = "native-e2e-pipe@spark.test"
    static let password = "native-e2e-password"

    /// Retries while the dev server restarts.
    func retrying<T: Sendable>(_ attempts: Int = 5, _ body: () async throws -> T) async throws -> T {
        var last: Error?
        for _ in 0..<attempts {
            do { return try await body() } catch let error as APIError {
                guard case .transport = error else { throw error }
                last = error
                try await Task.sleep(for: .seconds(3))
            }
        }
        throw last!
    }

    func login() async throws -> APIClient {
        let base = URL(string: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"]!)!
        var request = URLRequest(url: base.appending(path: "api/auth/register"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["email": Self.email, "password": Self.password, "name": "Native E2E Pipe"])
        _ = try? await URLSession.shared.data(for: request)   // 409 when the account exists
        let api = APIClient(baseURL: base, tokenStore: MemoryTokenStore())
        _ = try await retrying { try await api.login(email: Self.email, password: Self.password) }
        return api
    }

    @Test func scriptToAnimaticChainAgainstRealServer() async throws {
        let api = try await login()
        let workspace = try #require(try await retrying { try await api.workspaces() }.first)
        let project = try await retrying { try await api.createProject(in: workspace.id, name: "Live pipeline \(Int(Date().timeIntervalSince1970))") }

        let plan = plan()
        let run = ScriptAnimaticRun(api: api, projectId: project.id)
        // A restart of the dev server mid-run is exactly what resuming is for.
        for _ in 0..<4 where !run.isFinished {
            await run.run(plan: plan, name: "Kaffet")
            if run.failure != nil { try await Task.sleep(for: .seconds(3)) }
        }
        #expect(run.isFinished, "\(String(describing: run.failure))")

        let (_, structure) = try await retrying { try await ScriptAnimaticRun.snapshot(api: api, projectId: project.id) }
        #expect(structure.scenes.count == 3)
        #expect(structure.scenes.reduce(0) { $0 + $1.shots.count } == 9)
        #expect(ScriptAnimaticDiff(plan: plan, existing: structure).isSatisfied)

        let play = try #require(run.radioPlay)
        let stored = try await retrying { try await api.radioPlay(play.id) }
        #expect(stored.segments.map(\.characterName) == ["KARIN", "OLLE", "KARIN", "KARIN", "KARIN"])
        #expect(stored.segments.map(\.line) == plan.segments.map(\.line))
        #expect(stored.status == .draft && stored.segments.allSatisfy { !$0.hasAudio })
        #expect(stored.sceneIds == run.sceneIds)

        let animatic = try #require(run.animatic)
        let storedAnimatic = try await retrying { try await api.animatic(animatic.id) }
        #expect(storedAnimatic.radioPlayId == play.id)
        #expect(storedAnimatic.timeline.count == 9)
        #expect(storedAnimatic.timeline.map(\.duration) == [3, 1.6, 2.3, 3, 3, 3, 1.5, 1.5, 1.5])
        // The timeline follows the script: scene by scene, shot by shot.
        let byId = Dictionary(uniqueKeysWithValues: structure.scenes.flatMap(\.shots).map { ($0.id, $0) })
        #expect(storedAnimatic.timeline.compactMap { byId[$0.shotId]?.dialogue }
                == ["KARIN: Vad gör du här?", "OLLE: Jag bor här: sedan i går.", "KARIN: Vi går. Nu.", "KARIN: Nej.", "KARIN: Nej."])

        // Running again creates nothing new.
        await run.run(plan: plan, name: "Kaffet")
        #expect(run.isFinished && run.radioPlay?.id == play.id && run.animatic?.id == animatic.id)
        #expect(try await retrying { try await api.radioPlays(projectId: project.id) }.count == 1)
        #expect(try await retrying { try await api.animatics(projectId: project.id) }.count == 1)
        let again = try await retrying { try await ScriptAnimaticRun.snapshot(api: api, projectId: project.id) }.structure
        #expect(again.scenes.reduce(0) { $0 + $1.shots.count } == 9)
    }

    @Test func costEndpointsDecodeAgainstRealServer() async throws {
        let api = try await login()
        let workspace = try #require(try await retrying { try await api.workspaces() }.first)
        let log = try await retrying { try await api.generationLog(workspaceId: workspace.id) }
        let recent = try await retrying { try await api.recentGenerations(workspaceId: workspace.id) }
        #expect(recent.count <= 50 && recent.count <= log.count)
        // This account never generates anything, so its projects have spent nothing.
        #expect(ProjectCostSummary(entries: log, projectId: "none").isEmpty)
        // Settings and model lists only; never throws.
        let book = await api.priceBook(workspaceId: workspace.id)
        #expect(book.settings != nil)
    }
}
