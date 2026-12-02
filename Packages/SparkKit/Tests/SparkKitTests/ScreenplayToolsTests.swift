import Foundation
import Testing
@testable import SparkKit

private func stubAPI(_ host: String, _ handler: @escaping StubProtocol.Handler) -> APIClient {
    StubProtocol.setHandler(handler, host: host)
    return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                     session: StubProtocol.session)
}

private func bodyJSON(_ r: URLRequest) -> JSONValue? {
    FakeShotServer.bodyData(r).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: Data(json.utf8))
}

// MARK: - SSE + script chat

@Suite struct SSEParserTests {
    @Test func parsesFramesAcrossArbitraryChunks() {
        let stream = "event: token\ndata: {\"content\":\"Hej \"}\n\nevent: token\r\ndata: {\"content\":\"värld – åäö\"}\r\n\r\n: keepalive\n\nevent: tool_progress\ndata: {\"tools\":[\"create_scene\",\"create_shot\"]}\n\nevent: done\ndata: {\"toolCallCount\":2}\n\n"
        let bytes = Array(stream.utf8)
        // Every chunk size, including ones that split multi-byte UTF-8 characters.
        for size in [1, 2, 3, 7, 64, bytes.count] {
            var parser = SSEParser()
            var frames: [SSEMessage] = []
            var i = 0
            while i < bytes.count {
                frames += parser.feed(bytes[i..<min(i + size, bytes.count)])
                i += size
            }
            if let last = parser.finish() { frames.append(last) }
            let events = frames.compactMap(ScriptChatEvent.init)
            #expect(events == [.token("Hej "), .token("värld – åäö"), .toolProgress(["create_scene", "create_shot"]), .done(toolCallCount: 2)],
                    "chunk size \(size)")
        }
    }

    @Test func multiLineDataDefaultEventAndTrailingFrame() {
        var parser = SSEParser()
        var frames = parser.feed(Array("data: a\ndata: b\n\nevent: error\ndata: {\"message\":\"Kaputt\"}".utf8))
        if let last = parser.finish() { frames.append(last) }
        #expect(frames == [SSEMessage(event: "message", data: "a\nb"), SSEMessage(event: "error", data: #"{"message":"Kaputt"}"#)])
        #expect(ScriptChatEvent(frames[1]) == .error("Kaputt"))
        #expect(ScriptChatEvent(frames[0]) == nil)
    }
}

@Suite struct ScriptChatTests {
    @Test func streamsEventsAndSendsMessageBody() async throws {
        let sse = "event: token\ndata: {\"content\":\"Jag \"}\n\nevent: token\ndata: {\"content\":\"skapar en scen.\"}\n\nevent: tool_progress\ndata: {\"tools\":[\"create_scene\"]}\n\nevent: done\ndata: {\"toolCallCount\":1}\n\n"
        let api = stubAPI("chat-stream") { r in
            let body = bodyJSON(r)
            let ok = r.httpMethod == "POST" && r.url?.path == "/api/projects/p1/script-chat/message/stream"
                && r.value(forHTTPHeaderField: "Authorization") == "Bearer t"
                && r.value(forHTTPHeaderField: "Accept") == "text/event-stream"
                && body?["message"]?.stringValue == "Skriv en öppningsscen"
                && body?["imageIds"] == .array(["img-1"])
            return ok ? (200, sse) : (400, #"{"error":"bad request"}"#)
        }
        var events: [ScriptChatEvent] = []
        for try await e in api.streamScriptChatMessage(projectId: "p1", message: "Skriv en öppningsscen", imageIds: ["img-1"],
                                                      session: StubProtocol.session) {
            events.append(e)
        }
        #expect(events == [.token("Jag "), .token("skapar en scen."), .toolProgress(["create_scene"]), .done(toolCallCount: 1)])
    }

    @Test func omitsEmptyImageIds() throws {
        let api = APIClient(baseURL: URL(string: "http://x")!, tokenStore: MemoryTokenStore())
        let r = try api.scriptChatStreamRequest(projectId: "p", message: "Hej", imageIds: [], token: "tok")
        #expect(bodyJSON(r) == .object(["message": "Hej"]))
        #expect(r.url?.absoluteString == "http://x/api/projects/p/script-chat/message/stream")
    }

    @Test func errorBeforeHeadersThrowsServerError() async {
        let api = stubAPI("chat-stream-err") { _ in (403, #"{"error":"Read-only access"}"#) }
        await #expect(throws: APIError.server(status: 403, message: "Read-only access")) {
            for try await _ in api.streamScriptChatMessage(projectId: "p1", message: "x", session: StubProtocol.session) {}
        }
    }

    @Test func decodesHistoryAttachmentsAndStructure() throws {
        let history = try decode([ScriptChatMessage].self, """
        [{"id":"m1","role":"user","content":"Hej","toolCalls":null,"toolName":null,"timestamp":"2026-11-13T10:00:00.000Z"},
         {"id":"m2","role":"assistant","content":"","toolCalls":[{"id":"c1","type":"function","function":{"name":"create_scene","arguments":"{}"}}],"toolName":null,"timestamp":"2026-11-13T10:00:01.000Z"},
         {"id":"m3","role":"tool","content":"{\\"ok\\":true}","toolCalls":null,"toolName":"create_scene","timestamp":"2026-11-13T10:00:02.000Z"}]
        """)
        #expect(history.map(\.role) == [.user, .assistant, .tool])
        #expect(history[1].toolCallNames == ["create_scene"])
        #expect(history[2].toolName == "create_scene")

        let attachments = try decode([ScriptChatAttachment].self, """
        [{"id":"a1","name":"synopsis.pdf","kind":"pdf","mimeType":"application/pdf","sizeBytes":1234,"createdAt":"2026-11-13T10:00:00.000Z"}]
        """)
        #expect(attachments.first?.kind == .pdf && attachments.first?.sizeBytes == 1234)

        let tree = try decode([StructureStory].self, """
        [{"id":"s1","name":"Akt 1","description":null,"scenes":[{"id":"sc1","name":"Torget","description":"","intExt":"EXT","timeOfDay":"DAG",
          "shots":[{"id":"sh1","name":"Etablering","description":"","shotType":"wide","duration":3.5}]}]}]
        """)
        #expect(tree[0].scenes[0].shots[0].duration == 3.5)
    }

    @Test func attachmentUploadUsesFileFieldAndRejectsUnknownTypes() async throws {
        let file = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).md")
        try "# Synopsis\nEn kort text.".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let api = stubAPI("chat-attach") { r in
            let text = String(decoding: FakeShotServer.bodyData(r) ?? Data(), as: UTF8.self)
            let ok = r.url?.path == "/api/projects/p1/script-chat/attachments"
                && text.contains(#"name="file"; filename="\#(file.lastPathComponent)""#) && text.contains("Content-Type: text/markdown")
            return ok ? (201, #"{"data":{"id":"a1","name":"x.md","kind":"text","mimeType":"text/markdown","sizeBytes":20,"createdAt":"2026-11-13T10:00:00.000Z"}}"#)
                      : (400, #"{"error":"bad"}"#)
        }
        let a = try await api.uploadScriptChatAttachment(projectId: "p1", file: file)
        #expect(a.kind == .text)
        await #expect(throws: ScreenplayToolError.self) {
            _ = try await api.uploadScriptChatAttachment(projectId: "p1", file: URL(fileURLWithPath: "/tmp/movie.mov"))
        }
    }
}

// MARK: - Dramaturg

@Suite(.swedish) struct ScreenplayAnalysisTests {
    @Test func structureAnalysisToleratesLooseShapes() throws {
        let a = try decode(ScreenplayStructureAnalysis.self, """
        {"structure":{"acts":[{"label":"Akt 1","startScene":"1","endScene":3,"description":"Uppsättning"}],"incitingIncident":"Brevet","midpoint":"","climax":"Branden"},
         "characters":[{"name":"ANNA","lineCount":"42","wordCount":310.0,"sceneAppearances":[1,2,"3"],"dialoguePercentage":"38%"}],
         "pacing":"not an array"}
        """)
        #expect(a.acts.first?.startScene == 1 && a.acts.first?.endScene == 3)
        #expect(a.incitingIncident == "Brevet" && a.midpoint == nil && a.resolution == nil)
        #expect(a.characters.first?.lineCount == 42 && a.characters.first?.sceneAppearances == [1, 2, 3])
        #expect(a.characters.first?.dialoguePercentage == 38)
        #expect(a.pacing.isEmpty)
    }

    @Test func decodesOtherAnalyses() throws {
        let arcs = try decode(EmotionalArcsAnalysis.self, #"{"arcs":[{"name":"Anna","points":[{"scene":1,"emotion":"rädd","intensity":"7"}]}]}"#)
        #expect(arcs.arcs[0].points[0].scene == "1" && arcs.arcs[0].points[0].intensity == 7)

        let rel = try decode(RelationshipAnalysis.self, #"{"characters":["Anna","Bo"],"relationships":[{"from":"Anna","to":"Bo","type":"rival","description":"Tävlar"}]}"#)
        #expect(rel.relationships.first?.type == "rival" && RelationshipAnalysis.typeTitle("family") == "familj")

        let voice = try decode(DialogueVoiceAnalysis.self, #"{"characters":[{"name":"Anna","avgWordCount":8.5,"vocabulary":"rik","tone":"torr","distinctiveness":9,"sample":"Nej."}],"similarities":[{"charA":"Anna","charB":"Bo","similarity":72,"reason":"Samma rytm"}],"overallScore":"7.5","suggestions":["Ge Bo en egen röst"]}"#)
        #expect(voice.overallScore == 7.5 && voice.similarities[0].similarity == 72 && voice.suggestions.count == 1)

        let themes = try decode(ThemeAnalysis.self, #"{"themes":[{"name":"Skuld","scenes":[{"scene":"1","presence":8,"note":""},{"scene":"2","presence":2,"note":""}]},{"name":"Hopp","scenes":[{"scene":"2","presence":5,"note":""},{"scene":"3","presence":9,"note":""}]}]}"#)
        #expect(themes.sceneLabels == ["1", "2", "3"])

        let whatIf = try decode(WhatIfAnalysis.self, #"{"summary":"Allt rasar","impacts":[{"area":"Struktur","description":"Akt 2 försvinner","severity":"HIGH"}]}"#)
        #expect(whatIf.impacts.first?.severity == "high")

        let genre = try decode(GenreComparison.self, #"{"films":[{"title":"Fargo","similarity":"85%","notes":"Snö och skuld"}],"strengths":["Ton"],"gaps":[]}"#)
        #expect(genre.films[0].similarityValue == 85 && genre.films[0].similarity == "85%")

        let space = try decode(SpaceLensAnalysis.self, #"{"scenes":[{"sceneIndex":0,"sceneName":"Köket","proximity":"intim","verticality":{"hasLevels":true,"highGround":"Bo","description":"Trappa"},"barriers":[{"object":"bord","symbolism":"avstånd"}],"thresholds":[{"description":"dörren","crossed":true,"crossedBy":"Anna"}],"spatialEnergy":6}],"diagnostics":[{"severity":"praise","message":"Bra","affectedScenes":[0]}]}"#)
        #expect(space.scenes[0].verticality == "Trappa · Övertag: Bo" && space.scenes[0].thresholds[0].crossed == true)
        #expect(space.diagnostics[0].affectedScenes == [0] && space.visualCallbacks.isEmpty)
    }

    @Test func encodesRequestsAndChecksLimits() async throws {
        let api = stubAPI("analysis") { r in
            let b = bodyJSON(r)
            switch r.url?.path {
            case "/api/projects/p1/screenplay/what-if":
                return b?["content"]?.stringValue == "INT. KÖK" && b?["scenario"]?.stringValue == "Om Anna dör"
                    ? (200, #"{"data":{"summary":"S","impacts":[]}}"#) : (400, #"{"error":"bad"}"#)
            case "/api/projects/p1/screenplay/compare-genre":
                return b?["genre"] == nil ? (200, #"{"data":{"films":[],"strengths":[],"gaps":[]}}"#) : (400, #"{"error":"genre"}"#)
            case "/api/projects/p1/screenplay/rewrite":
                return b?["instruction"]?.stringValue == "Kortare" ? (200, #"{"data":{"rewritten":"Kort."}}"#) : (400, #"{"error":"bad"}"#)
            case "/api/projects/p1/screenplay/rewrite-chat":
                guard case .array(let h)? = b?["conversationHistory"], h.count == 20, h.first?["id"] == nil,
                      h.last?["content"]?.stringValue == "svar 24" else { return (400, #"{"error":"history"}"#) }
                return (200, #"{"data":{"message":"Här:\n```screenplay\nINT. KÖK - NATT\n```"}}"#)
            default: return (404, #"{"error":"Not found"}"#)
            }
        }
        #expect(try await api.whatIf(projectId: "p1", content: "INT. KÖK", scenario: "Om Anna dör").summary == "S")
        #expect(try await api.compareGenre(projectId: "p1", content: "INT. KÖK", genre: "  ").films.isEmpty)
        #expect(try await api.rewriteScreenplay(projectId: "p1", text: "Lång text.", instruction: "Kortare") == "Kort.")
        let history = (0..<25).map { RewriteChatTurn(role: $0 % 2 == 0 ? .user : .assistant, content: "svar \($0)") }
        let reply = try await api.rewriteChat(projectId: "p1", scriptContent: "INT. KÖK", userMessage: "Mörkare", history: history)
        #expect(ScreenplayText.fencedBlocks(in: reply) == ["INT. KÖK - NATT"])

        await #expect(throws: ScreenplayAnalysisError.empty) { _ = try await api.analyzeThemes(projectId: "p1", content: " \n") }
        await #expect(throws: ScreenplayAnalysisError.tooLong(limit: 100_000)) {
            _ = try await api.analyzeScreenplay(projectId: "p1", content: String(repeating: "a", count: 100_001))
        }
    }
}

// MARK: - Text helpers

@Suite struct ScreenplayTextTests {
    @Test func parsesFountain() {
        let text = """
        Title: Snön
        Author: Anna

        INT. KÖK - NATT

        Anna står vid fönstret.
        Snön faller.

        ANNA (V.O.)
        (viskar)
        Han kommer inte.
        Aldrig.

        .FLASHBACK

        CUT TO:

        [[en anteckning]]
        BO
        Jo.
        """
        let blocks = ScreenplayText.blocks(fromFountain: text)
        #expect(blocks.map(\.element) == [.sceneHeading, .action, .character, .parenthetical, .dialogue, .sceneHeading, .transition, .character, .dialogue])
        #expect(blocks[1].text == "Anna står vid fönstret.\nSnön faller.")
        #expect(blocks[2].text == "ANNA (V.O.)" && blocks[4].text == "Han kommer inte.\nAldrig.")
        #expect(blocks[5].text == "FLASHBACK")
        #expect(blocks[7].text == "BO")
    }

    @Test func plainTextRoundTripsThroughParser() {
        let blocks = [
            ScreenplayBlock(type: .sceneHeading, text: "ext. torget - dag"),
            ScreenplayBlock(type: .action, text: "Folk rusar förbi."),
            ScreenplayBlock(type: .character, text: "Bo"),
            ScreenplayBlock(type: .parenthetical, text: "andfådd"),
            ScreenplayBlock(type: .dialogue, text: "Vänta!"),
            ScreenplayBlock(type: .transition, text: "cut to:"),
        ]
        let text = ScreenplayText.plainText(from: blocks)
        #expect(text == "EXT. TORGET - DAG\n\nFolk rusar förbi.\n\nBO\n(andfådd)\nVänta!\n\nCUT TO:")
        #expect(ScreenplayText.blocks(fromFountain: text).map(\.element) == blocks.map(\.element))
    }

    @Test func tipTapDocumentRoundTrips() {
        let blocks = [
            ScreenplayBlock(type: .sceneHeading, text: "INT. KÖK - NATT", attrs: ["intExt": "INT"]),
            ScreenplayBlock(type: .action, text: "Rad ett\nRad två"),
            ScreenplayBlock(type: .action, text: ""),
        ]
        let doc = ScreenplayJSON.document(from: blocks)
        #expect(doc["type"]?.stringValue == "doc")
        if case .array(let nodes)? = doc["content"] {
            #expect(nodes[2]["content"] == nil)
            if case .array(let inline)? = nodes[1]["content"] { #expect(inline.map { $0["type"]?.stringValue } == ["text", "hardBreak", "text"]) }
        } else { Issue.record("no content") }
        #expect(ScreenplayJSON.blocks(from: doc) == blocks)
        #expect(ScreenplayJSON.textContent(of: blocks) == "INT. KÖK - NATT\nRad ettRad två")
    }

    @Test(.swedish) func replacesScenesByHeading() {
        let current = ScreenplayText.blocks(fromFountain: "Kall öppning.\n\nINT. KÖK - NATT\n\nGammal handling.\n\nEXT. TORGET - DAG\n\nFolk.")
        let scenes = ScreenplaySceneRange.scenes(in: current)
        #expect(scenes.map(\.heading) == ["Inledning", "INT. KÖK - NATT", "EXT. TORGET - DAG"])
        let rewrite = ScreenplayText.blocks(fromFountain: "int. kök – natt\n\nNy handling.\n\nINT. VIND - NATT\n\nNy scen.")
        #expect(ScreenplayReplacement.hasMatchingScenes(rewrite, in: current))
        let merged = ScreenplayReplacement.matchingScenes.apply(rewrite, to: current)
        #expect(merged.map(\.text) == ["Kall öppning.", "int. kök – natt", "Ny handling.", "EXT. TORGET - DAG", "Folk.", "INT. VIND - NATT", "Ny scen."])
        let one = ScreenplayReplacement.scene(2).apply([ScreenplayBlock(type: .action, text: "X")], to: current)
        #expect(one.map(\.text) == ["Kall öppning.", "INT. KÖK - NATT", "Gammal handling.", "X"])
        #expect(ScreenplayReplacement.append.apply(rewrite, to: current).count == current.count + rewrite.count)
    }

    @Test func extractsFences() {
        let message = "Förslag:\n```screenplay\nINT. KÖK - NATT\n\nAnna tänder ljuset.\n```\nOch en till:\n```\nBO\nHej.\n```"
        #expect(ScreenplayText.fencedBlocks(in: message) == ["INT. KÖK - NATT\n\nAnna tänder ljuset.", "BO\nHej."])
    }
}

// MARK: - Breakdown

@Suite struct ScriptBreakdownTests {
    static let breakdownJSON = """
    {"id":"b1","scriptId":"s1","projectId":"p1","status":"draft","appliedAt":null,"createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z",
     "breakdown":{"characters":[{"name":"ANNA","description":"Huvudperson","sceneAppearances":[0,1]}],
      "locations":[{"name":"Köket","description":"Trångt","timeOfDay":"NATT","sceneAppearances":[0]}],
      "props":[{"name":"Brevet","sceneAppearances":[1.0]}],
      "scenes":[{"heading":"INT. KÖK - NATT","description":"Anna väntar","locationName":"Köket","charactersPresent":["ANNA"],"dialogue":[{"character":"ANNA","line":"Han kommer inte."}]}]}}
    """

    @Test func decodesBreakdownLeniently() throws {
        let b = try decode(ScriptBreakdown.self, Self.breakdownJSON)
        #expect(!b.isApplied && b.breakdown.characters[0].sceneAppearances == [0, 1])
        #expect(b.breakdown.props[0].description == "" && b.breakdown.props[0].sceneAppearances == [1])
        #expect(b.breakdown.scenes[0].dialogue[0].line == "Han kommer inte.")
        let broken = try decode(ScriptBreakdown.self, #"{"id":"b2","scriptId":"s1","projectId":"p1","status":"applied","createdAt":"2026-11-13T10:00:00Z","updatedAt":"2026-11-13T10:00:00Z","breakdown":null}"#)
        #expect(broken.isApplied && broken.breakdown.scenes.isEmpty)
    }

    @Test func applyEncodesOnlyGivenSelections() async throws {
        let api = stubAPI("breakdown-apply") { r in
            guard r.url?.path == "/api/breakdowns/b1/apply", let b = bodyJSON(r) else { return (404, #"{"error":"Not found"}"#) }
            let ok = b == .object(["selectedCharacters": .array(["ANNA"]), "selectedSceneIndices": .array([0]), "storyId": "st1"])
            return ok ? (200, #"{"data":{"success":true,"created":{"characters":1,"locations":0,"props":0,"scenes":1,"shots":1}}}"#)
                      : (400, #"{"error":"body"}"#)
        }
        let r = try await api.applyBreakdown("b1", selection: BreakdownApplySelection(selectedCharacters: ["ANNA"], selectedSceneIndices: [0], storyId: "st1"))
        #expect(r.created.scenes == 1 && r.created.shots == 1)
    }

    @Test func importRejectsPDFBeforeSending() async {
        let api = stubAPI("import-reject") { _ in (500, "") }
        await #expect(throws: ScreenplayToolError.unsupportedFile("draft.pdf", allowed: "Fountain, TXT, Final Draft (FDX)")) {
            _ = try await api.importScript("s1", file: URL(fileURLWithPath: "/tmp/draft.pdf"))
        }
        #expect(APIClient.scriptImportTypes.keys.sorted() == ["fdx", "fountain", "txt"])
    }

    /// The question before an import (R2.1): it is built from the FILE, and the only
    /// request before the yes is the preview, which writes nothing. The app used to send the
    /// writing import first and propose the row's old `screenplayJson` ("+0 −0").
    @Test func importAsksWithTheFilesTextAndSendsNothingThatWrites() async throws {
        final class Paths: @unchecked Sendable { let lock = NSLock(); var list: [String] = []
            func add(_ p: String) { lock.lock(); list.append(p); lock.unlock() } }
        let paths = Paths()
        let api = stubAPI("import-preview") { r in
            paths.add("\(r.httpMethod ?? "") \(r.url?.path ?? "")")
            guard r.httpMethod == "POST", r.url?.path == "/api/scripts/s1/import/preview" else { return (500, #"{"error":"wrote"}"#) }
            return (200, #"{"data":{"scriptId":"s1","filename":"p23-e3.fountain","format":"fountain","content":"EXT. HAMNEN - NATT\n\nBåten lägger till.\n","screenplayJson":{"type":"doc","content":[{"type":"sceneHeading","content":[{"type":"text","text":"EXT. HAMNEN - NATT"}]},{"type":"action","content":[{"type":"text","text":"Båten lägger till."}]}]}}}"#)
        }
        let file = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).fountain")
        try "EXT. HAMNEN - NATT\n\nBåten lägger till.\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let preview = try await api.previewScriptImport("s1", file: file)
        #expect(preview.blocks == [ScreenplayBlock(type: .sceneHeading, text: "EXT. HAMNEN - NATT"), ScreenplayBlock(type: .action, text: "Båten lägger till.")])
        #expect(preview.filename == "p23-e3.fountain" && preview.format == "fountain")
        #expect(paths.list == ["POST /api/scripts/s1/import/preview"])
        // Without the server's document, the file's text parsed as Fountain (never the stored script).
        let bare = ScriptImportPreview(filename: "a.fountain", content: "INT. KÖK - DAG\n\nKaffe.\n", format: "fountain")
        #expect(bare.blocks.map(\.text) == ["INT. KÖK - DAG", "Kaffe."])
    }

    /// The yes: the stored text is saved as a version BEFORE the live text is replaced, and when
    /// the version cannot be saved nothing is replaced.
    @MainActor @Test func theYesSavesAVersionFirstAndReplacesNothingWithoutIt() async throws {
        final class Log: @unchecked Sendable { let lock = NSLock(); var list: [String] = []; var refuse = false
            func add(_ p: String) { lock.lock(); list.append(p); lock.unlock() } }
        let log = Log()
        let api = stubAPI("import-yes") { r in
            log.add(r.url?.path ?? "")
            guard r.url?.path == "/api/scripts/s1/versions", !log.refuse else { return (500, #"{"error":"no","code":"internal_error"}"#) }
            return (200, #"{"data":{"id":"v1","wordCount":3,"label":"Före ändring","createdAt":"2026-11-19T10:00:00Z"}}"#)
        }
        let old = [ScreenplayBlock(type: .sceneHeading, text: "INT. TORGET - DAG")]
        let server = FakeScreenplayServer(old)
        let session = ScreenplaySession(transport: server)
        session.flushDelay = .milliseconds(1)
        await session.start()
        for _ in 0..<200 where !session.hasLoaded { try? await Task.sleep(for: .milliseconds(5)) }
        let file = [ScreenplayBlock(type: .sceneHeading, text: "EXT. HAMNEN - NATT")]

        log.refuse = true
        await #expect(throws: APIError.self) {
            try await session.replaceAllSavingVersion(file, api: api, scriptId: "s1", label: "Före ändring", name: "Använd förslag", settle: .zero)
        }
        #expect(session.blocks == old)
        #expect(server.received.isEmpty, "nothing was sent to the live document")

        log.refuse = false
        try await session.replaceAllSavingVersion(file, api: api, scriptId: "s1", label: "Före ändring", name: "Använd förslag", settle: .zero)
        #expect(session.blocks == file)
        for _ in 0..<200 where server.doc != file { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(server.doc == file, "the live document has the file's text")
        #expect(log.list == ["/api/scripts/s1/versions", "/api/scripts/s1/versions"])
    }

    @Test func scriptDocumentFallsBackToFountain() throws {
        let doc = try decode(ScriptDocument.self, #"{"id":"s1","projectId":"p1","storyId":null,"name":"M","content":"INT. KÖK - NATT\n\nTyst.","format":"fountain","screenplayJson":null,"yjsBinary":"AAA=","createdAt":"2026-11-13T10:00:00Z","updatedAt":"2026-11-13T10:00:00Z"}"#)
        #expect(doc.blocks.map(\.element) == [.sceneHeading, .action])
    }

    @Test func historyRemembersNewestFirst() {
        let suite = "spark-test-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let h = BreakdownHistory(suiteName: suite)
        h.remember("a", scriptId: "s"); h.remember("b", scriptId: "s"); h.remember("a", scriptId: "s")
        #expect(h.ids(scriptId: "s") == ["a", "b"])
        h.forget("a", scriptId: "s")
        #expect(h.ids(scriptId: "s") == ["b"] && h.ids(scriptId: "other").isEmpty)
    }
}

// MARK: - Continuity

@Suite(.swedish) struct ContinuityTests {
    @Test func decodesIssuesAndLinks() throws {
        let issues = try decode([ContinuityIssue].self, """
        [{"id":"i1","projectId":"p1","type":"costume","severity":"error","description":"Annas jacka byter färg","sceneIds":["sc1",2,null],
          "entityType":"character","entityId":null,"status":"open","resolvedById":null,"resolvedAt":null,"createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z"}]
        """)
        #expect(issues[0].sceneIds == ["sc1"] && issues[0].typeTitle == "Kostym" && issues[0].severityTitle == "Fel")

        let links = try decode([SceneCharacterLink].self, """
        [{"id":"l1","sceneId":"sc1","characterId":"c1","entityStateId":null,"costume":"Röd jacka","costumeAssetIds":[],"makeup":null,"notes":null,"sortOrder":0,
          "createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z",
          "character":{"id":"c1","projectId":"p1","name":"Anna","description":null,"referenceAssetIds":null},"entityState":null}]
        """)
        #expect(links[0].character?.name == "Anna" && links[0].costume == "Röd jacka")
        let counts = try decode([String: SceneEntityCounts].self, #"{"sc1":{"characters":2,"locations":1,"props":0}}"#)
        #expect(counts["sc1"]?.characters == 2)
    }

    @Test func encodesDoubleOptionalState() throws {
        func json(_ f: SceneCharacterFields) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(f)) }
        #expect(try json(SceneCharacterFields(costume: "Röd")) == .object(["costume": "Röd"]))
        #expect(try json(SceneCharacterFields(entityStateId: .some(nil))) == .object(["entityStateId": .null]))
        #expect(try json(SceneCharacterFields(entityStateId: "st1", notes: "")) == .object(["entityStateId": "st1", "notes": ""]))
    }

    @Test func linkCharacterMergesFieldsIntoBody() async throws {
        let api = stubAPI("continuity-link") { r in
            let b = bodyJSON(r)
            let ok = r.url?.path == "/api/scenes/sc1/characters" && b == .object(["characterId": "c1", "costume": "Röd jacka"])
            return ok ? (200, #"{"data":{"id":"l1","sceneId":"sc1","characterId":"c1","costume":"Röd jacka","character":{"id":"c1","name":"Anna"}}}"#)
                      : (400, #"{"error":"body"}"#)
        }
        let link = try await api.linkCharacter(sceneId: "sc1", characterId: "c1", fields: SceneCharacterFields(costume: "Röd jacka"))
        #expect(link.character?.name == "Anna")
    }
}

// MARK: - Branches / stash / revisions

@Suite(.swedish) struct ScriptBranchTests {
    @Test func branchUpdateSendsTipTapAndMapsMissingBranch() async throws {
        let blocks = [ScreenplayBlock(type: .sceneHeading, text: "INT. KÖK - NATT"), ScreenplayBlock(type: .action, text: "Tyst.")]
        let api = stubAPI("branches") { r in
            let b = bodyJSON(r)
            switch r.url?.path {
            case "/api/scripts/s1/branches/b1":
                let ok = b?["content"]?.stringValue == "INT. KÖK - NATT\nTyst." && b?["screenplayJson"]?["type"]?.stringValue == "doc"
                return ok ? (200, #"{"data":{"id":"b1","scriptId":"s1","name":"Mörkare","content":"x","screenplayJson":null,"parentBranchId":null,"createdAt":"2026-11-13T10:00:00Z","updatedAt":"2026-11-13T10:00:00Z"}}"#)
                          : (400, #"{"error":"body"}"#)
            default: return (200, "{}")
            }
        }
        #expect(try await api.updateScriptBranch(scriptId: "s1", branchId: "b1", blocks: blocks).name == "Mörkare")
        await #expect(throws: APIError.server(status: 404, message: "Grenen finns inte längre.")) {
            _ = try await api.updateScriptBranch(scriptId: "s1", branchId: "gone", blocks: blocks)
        }
    }

    @Test func stashHelpers() {
        #expect(ScriptStashItem.detectKind([ScreenplayBlock(type: .character, text: "ANNA"), ScreenplayBlock(type: .dialogue, text: "Hej")]) == .dialogue)
        #expect(ScriptStashItem.detectKind([ScreenplayBlock(type: .sceneHeading, text: "INT. X")]) == .scene)
        #expect(ScriptStashItem.detectKind([ScreenplayBlock(type: .action, text: "Y")]) == .action)
        #expect(ScriptStashItem.newId() != ScriptStashItem.newId())
        #expect(RevisionColor.order.count == 8 && RevisionColor.title("goldenrod") == "Guldgul")
    }
}

// MARK: - Story clock

@Suite(.swedish) struct StoryClockTests {
    static let analyzeResponse = """
    {"data":{"beats":[{"position":0,"label":"Opening Image","description":"Anna ensam","sceneIndex":0,"sceneName":"Köket","act":1},
                      {"position":"4","label":"Midpoint","description":"Brevet","sceneIndex":null,"sceneName":"","act":"2"},
                      {"position":7,"label":"Climax","sceneIndex":"1","act":4}],
             "balance":{"act1":"30%","act2":20,"act3":25.5},
             "symmetryPairs":[{"posA":0,"posB":4,"relationship":"Ensam → tillsammans"}],
             "suggestions":["Stärk botten","",3]},
     "storyId":"st1"}
    """

    @Test func decodesAnalyzeClockLeniently() throws {
        let r = try decode(StoryClockResult.self, Self.analyzeResponse)
        #expect(r.storyId == "st1")
        let a = r.analysis
        #expect(a.beats.count == 3 && a.beats[1].position == 4 && a.beats[1].sceneIndex == nil && a.beats[1].act == 2)
        #expect(a.beats[2].sceneIndex == 1 && a.beats[2].description == "")
        #expect(a.balance == .init(act1: 30, act2: 20, act3: 25.5, act4: nil))
        #expect(a.symmetryPairs.first?.posB == 4 && a.suggestions == ["Stärk botten", "3"])
        #expect(a.beat(at: 7)?.label == "Climax" && a.beat(at: 3) == nil)

        // Not saved (ambiguous target) and a model that returned junk.
        let unsaved = try decode(StoryClockResult.self, #"{"data":"nonsense","storyId":null}"#)
        #expect(unsaved.storyId == nil && unsaved.analysis.isEmpty)
        let missing = try decode(StoryClockResult.self, #"{"data":{"beats":{"position":0}}}"#)
        #expect(missing.storyId == nil && missing.analysis.beats.isEmpty)
    }

    @Test func decodesSavedClockFromProjectDetail() throws {
        let stories = try decode([StoryClockState].self, """
        [{"id":"st1","projectId":"p1","name":"Akt","sortOrder":0,"storyClockData":{"beats":[{"position":1,"sceneIndex":1,"label":"Inciting"},{"position":2,"sceneId":"sc1"}]},
          "scenes":[{"id":"sc2","storyId":"st1","name":"B","sortOrder":0,"actNumber":null,"clockPosition":null,"createdAt":"2026-11-13T10:00:01Z"},
                    {"id":"sc1","storyId":"st1","name":"A","sortOrder":0,"actNumber":1,"clockPosition":0,"createdAt":"2026-11-13T10:00:00Z"},
                    {"id":"sc3","storyId":"st1","name":"C","sortOrder":1,"createdAt":"2026-11-13T09:00:00Z"}]},
         {"id":"st2","projectId":"p1","name":"Tom","sortOrder":1,"storyClockData":null}]
        """)
        let s = stories[0]
        #expect(s.scenes.map(\.id) == ["sc1", "sc2", "sc3"])
        #expect(s.scene(at: 0)?.id == "sc1")          // the scene row's clockPosition
        #expect(s.scene(at: 1)?.id == "sc2")          // the analysis' sceneIndex into ordered scenes
        #expect(s.scene(at: 2)?.id == "sc1")          // a manual sceneId in the analysis
        #expect(s.scene(at: 5) == nil)
        #expect(stories[1].clock == nil && stories[1].scenes.isEmpty)
    }

    @Test func assignmentsClearPreviousHolderAndEncodeNulls() throws {
        let state = try decode(StoryClockState.self, #"{"id":"st1","name":"S","sortOrder":0,"scenes":[{"id":"a","name":"A","sortOrder":0,"clockPosition":4,"actNumber":3},{"id":"b","name":"B","sortOrder":1}]}"#)
        let moves = StoryClockAssignment.assign(sceneId: "b", toPosition: 4, in: state)
        #expect(moves == [StoryClockAssignment(sceneId: "a", actNumber: nil, clockPosition: nil),
                          StoryClockAssignment(sceneId: "b", actNumber: 3, clockPosition: 4)])
        #expect(StoryClockAssignment.assign(sceneId: nil, toPosition: 4, in: state).map(\.sceneId) == ["a"])
        #expect(StoryClock.act(forPosition: 0) == 1 && StoryClock.act(forPosition: 3) == 2 && StoryClock.act(forPosition: 7) == 4)
        #expect(StoryClock.mirror(of: 6) == 2 && StoryClock.beats.count == 8)

        let json = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(moves[0]))
        #expect(json == .object(["sceneId": "a", "actNumber": .null, "clockPosition": .null]))
    }

    @Test func assigningRewritesRawClockData() throws {
        let a = try decode(StoryClockAnalysis.self, #"{"beats":[{"position":2,"label":"Lock-In","sceneIndex":3,"extra":"kept"},{"position":5,"sceneIndex":1}],"suggestions":["x"]}"#)
        let updated = a.assigning(sceneId: "sc9", sceneName: "Torget", sceneIndex: 1, toPosition: 2)
        #expect(updated["beats"] == .array([
            .object(["position": 2, "label": "Lock-In", "sceneIndex": 1, "extra": "kept", "sceneId": "sc9", "sceneName": "Torget"]),
            // The scene's previous beat is released.
            .object(["position": 5, "sceneIndex": .null, "sceneId": .null, "sceneName": ""]),
        ]))
        #expect(updated["suggestions"] == .array(["x"]))
        let added = StoryClockAnalysis(loose: a.assigning(sceneId: nil, sceneName: nil, sceneIndex: nil, toPosition: 6))
        #expect(added.beat(at: 6)?.label == "Botten" && added.beat(at: 6)?.act == 4 && added.beat(at: 6)?.sceneId == nil)
        #expect(added.beat(at: 2)?.sceneIndex == 3)

        // Clearing a beat the model filled by index: the index goes, so the beat shows empty.
        let state = try decode(StoryClockState.self, #"{"id":"st1","name":"S","sortOrder":0,"storyClockData":{"beats":[{"position":0,"sceneIndex":0}]},"scenes":[{"id":"a","name":"A","sortOrder":0,"clockPosition":0}]}"#)
        let clear = state.assignment(sceneId: nil, toPosition: 0)
        #expect(clear.assignments == [StoryClockAssignment(sceneId: "a", actNumber: nil, clockPosition: nil)])
        #expect(StoryClockAnalysis(loose: try #require(clear.storyClockData)).beat(at: 0)?.sceneIndex == nil)
        let set = state.assignment(sceneId: "a", toPosition: 3)
        #expect(set.assignments == [StoryClockAssignment(sceneId: "a", actNumber: 2, clockPosition: 3)])
        let moved = StoryClockAnalysis(loose: try #require(set.storyClockData))
        #expect(moved.beat(at: 3)?.sceneId == "a" && moved.beat(at: 3)?.sceneName == "A" && moved.beat(at: 0)?.sceneIndex == nil)
    }

    @Test func requestsSendTargetsAndPatchBody() async throws {
        let api = stubAPI("story-clock") { r in
            let b = bodyJSON(r)
            switch (r.httpMethod, r.url?.path) {
            case ("POST", "/api/projects/p1/screenplay/analyze-clock"):
                let ok = b?["content"]?.stringValue == "INT. KÖK" && b?["scriptId"]?.stringValue == "s1" && b?["storyId"] == nil
                return ok ? (200, Self.analyzeResponse) : (400, #"{"error":"body"}"#)
            case ("PATCH", "/api/projects/p1/screenplay/clock-assignments"):
                let ok = b?["storyId"]?.stringValue == "st1" && b?["storyClockData"]?["beats"] != nil
                    && b?["assignments"] == .array([.object(["sceneId": "a", "actNumber": 1, "clockPosition": 0])])
                return ok ? (200, #"{"data":{"updated":1}}"#) : (400, #"{"error":"body"}"#)
            case ("GET", "/api/projects/p1"):
                return (200, #"{"data":{"id":"p1","workspaceId":"w","name":"P","stories":[{"id":"st1","name":"S","sortOrder":0,"storyClockData":{"beats":[]},"scenes":[]}]}}"#)
            default: return (404, #"{"error":"Not found"}"#)
            }
        }
        let r = try await api.analyzeStoryClock(projectId: "p1", content: "INT. KÖK", storyId: nil, scriptId: "s1")
        #expect(r.storyId == "st1" && r.analysis.beats.count == 3)
        let n = try await api.saveClockAssignments(projectId: "p1", storyId: "st1",
                                                   assignments: [StoryClockAssignment(sceneId: "a", actNumber: 1, clockPosition: 0)],
                                                   storyClockData: r.analysis.raw)
        #expect(n == 1)
        let clocks = try await api.storyClocks(projectId: "p1")
        #expect(clocks.map(\.id) == ["st1"] && clocks[0].clock?.isEmpty == true)
        await #expect(throws: ScreenplayAnalysisError.empty) {
            _ = try await api.analyzeStoryClock(projectId: "p1", content: "  ", storyId: nil, scriptId: nil)
        }
    }
}

// MARK: - Insertion at the cursor

@Suite struct ScreenplayInsertionTests {
    let doc = [ScreenplayBlock(type: .sceneHeading, text: "INT. KÖK - NATT", attrs: ["location": "KÖK"]),
               ScreenplayBlock(type: .action, text: "Anna väntar."),
               ScreenplayBlock(type: .character, text: "ANNA"),
               ScreenplayBlock(type: .dialogue, text: "Han kommer inte.")]
    let stash = [ScreenplayBlock(type: .character, text: "BO"), ScreenplayBlock(type: .dialogue, text: "Jo.")]

    private func at(_ b: Int, _ o: Int) -> ScreenplaySelection { ScreenplaySelection(caret: ScreenplayTextPosition(block: b, offset: o)) }

    @Test func splitsParagraphForMultipleBlocks() {
        // Mid-action: "Anna " | stash | "väntar."
        let r = ScreenplayInsertion.insert(stash, into: doc, at: at(1, 5))
        #expect(r.blocks.map(\.text) == ["INT. KÖK - NATT", "Anna ", "BO", "Jo.", "väntar.", "ANNA", "Han kommer inte."])
        #expect(r.blocks[4].element == .action && r.replaced == 1..<2 && r.replacement == 1..<5)
        #expect(r.caret == ScreenplayTextPosition(block: 3, offset: 3))
    }

    @Test func atParagraphEdgesAddsNoBlankParagraphs() {
        let end = ScreenplayInsertion.insert(stash, into: doc, at: at(1, 12))
        #expect(end.blocks.map(\.text) == ["INT. KÖK - NATT", "Anna väntar.", "BO", "Jo.", "ANNA", "Han kommer inte."])
        let start = ScreenplayInsertion.insert(stash, into: doc, at: at(2, 0))
        #expect(start.blocks.map(\.text) == ["INT. KÖK - NATT", "Anna väntar.", "BO", "Jo.", "ANNA", "Han kommer inte."])
        #expect(start.replacement == 2..<5 && start.caret == ScreenplayTextPosition(block: 3, offset: 3))
        // Into an empty document.
        #expect(ScreenplayInsertion.insert(stash, into: [], at: at(0, 0)).blocks == stash)
    }

    @Test func singleBlockOfSameElementIsInline() {
        let r = ScreenplayInsertion.insert([ScreenplayBlock(type: .dialogue, text: "aldrig ")], into: doc, at: at(3, 11))
        #expect(r.blocks[3].text == "Han kommer aldrig inte." && r.blocks.count == 4 && r.caret == ScreenplayTextPosition(block: 3, offset: 18))
        // A different element mid-paragraph splits; into an empty paragraph it takes over.
        let split = ScreenplayInsertion.insert([ScreenplayBlock(type: .action, text: "Paus.")], into: doc, at: at(3, 4))
        #expect(split.blocks.suffix(3).map(\.text) == ["Han ", "Paus.", "kommer inte."])
        let empty = ScreenplayInsertion.insert([ScreenplayBlock(type: .action, text: "Paus.")],
                                               into: doc + [ScreenplayBlock(type: .character, text: "")], at: at(4, 0))
        #expect(empty.blocks.last == ScreenplayBlock(type: .action, text: "Paus.") && empty.blocks.count == 5)
    }

    @Test func replacesAndDeletesSelections() {
        let sel = ScreenplaySelection(start: ScreenplayTextPosition(block: 3, offset: 4), end: ScreenplayTextPosition(block: 1, offset: 5))
        #expect(ScreenplayInsertion.selectedBlocks(in: doc, selection: sel).map(\.text) == ["väntar.", "ANNA", "Han "])
        let deleted = ScreenplayInsertion.insert([], into: doc, at: sel)
        #expect(deleted.blocks.map(\.text) == ["INT. KÖK - NATT", "Anna kommer inte."] && deleted.blocks[1].element == .action)
        #expect(deleted.replaced == 1..<4 && deleted.caret == ScreenplayTextPosition(block: 1, offset: 5))
        let replaced = ScreenplayInsertion.insert(stash, into: doc, at: sel)
        #expect(replaced.blocks.map(\.text) == ["INT. KÖK - NATT", "Anna ", "BO", "Jo.", "kommer inte."])
        #expect(replaced.blocks[4].element == .dialogue)
        // Heading attributes stay with the heading's start.
        let inHeading = ScreenplayInsertion.insert(stash, into: doc, at: at(0, 4))
        #expect(inHeading.blocks[0].attrs == ["location": "KÖK"] && inHeading.blocks[3].attrs.isEmpty)
    }

    @Test func utf16OffsetsAndSceneContext() {
        let emoji = [ScreenplayBlock(type: .action, text: "Hej 👋 där")]
        // "Hej 👋" is 6 UTF-16 units.
        let r = ScreenplayInsertion.insert([ScreenplayBlock(type: .action, text: "!")], into: emoji, at: at(0, 6))
        #expect(r.blocks[0].text == "Hej 👋! där")
        let wave = ScreenplaySelection(start: .init(block: 0, offset: 4), end: .init(block: 0, offset: 6))
        #expect(ScreenplayInsertion.selectedBlocks(in: emoji, selection: wave).map(\.text) == ["👋"])
        #expect(ScreenplayInsertion.sceneHeading(in: doc, at: .init(block: 3, offset: 0)) == "INT. KÖK - NATT")
        #expect(ScreenplayInsertion.sceneHeading(in: Array(doc.dropFirst()), at: .init(block: 1, offset: 0)) == "")
        #expect(ScreenplayInsertion.selectedBlocks(in: doc, selection: at(1, 3)).isEmpty)
    }
}

// MARK: - Breakdown editing

@Suite struct BreakdownEditTests {
    @Test func updateSendsWholeContentAndDecodesEcho() async throws {
        var content = try decode(ScriptBreakdown.self, ScriptBreakdownTests.breakdownJSON).breakdown
        content.props.append(ScriptBreakdown.Element(name: "Nyckeln", description: "Rostig", sceneAppearances: [0]))
        content.characters[0].name = "ANNA B"
        let api = stubAPI("breakdown-update") { r in
            guard r.httpMethod == "PATCH", r.url?.path == "/api/breakdowns/b1", let b = bodyJSON(r),
                  case .array(let chars)? = b["breakdown"]?["characters"] else { return (404, #"{"error":"Not found"}"#) }
            let ok = chars.first?["name"]?.stringValue == "ANNA B"
                && b["breakdown"]?["props"] == .array([.object(["name": "Brevet", "description": "", "sceneAppearances": .array([1])]),
                                                       .object(["name": "Nyckeln", "description": "Rostig", "sceneAppearances": .array([0])])])
            guard ok, let echo = try? JSONEncoder().encode(b["breakdown"]) else { return (400, #"{"error":"body"}"#) }
            return (200, #"{"data":{"id":"b1","scriptId":"s1","projectId":"p1","status":"draft","createdAt":"2026-11-13T10:00:00Z","updatedAt":"2026-11-13T11:00:00Z","breakdown":"#
                         + String(decoding: echo, as: UTF8.self) + "}}")
        }
        let updated = try await api.updateBreakdown("b1", content: content)
        #expect(updated.breakdown == content)
    }

    @Test func sceneListHelpers() {
        #expect(ScriptBreakdown.Element.parseScenes("1, 3 ,x, 0, 3") == [0, 2])
        #expect(ScriptBreakdown.Element(name: "A", sceneAppearances: [0, 2]).scenesText == "1, 3")
        var c = ScriptBreakdown.Content(characters: [ScriptBreakdown.Element(name: " "), ScriptBreakdown.Element(name: " Bo ")])
        c = c.cleaned
        #expect(c.characters.map(\.name) == ["Bo"])
    }
}

// MARK: - Live (free endpoints only)

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveScreenplayToolsTests {
    private func login() async throws -> APIClient {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        return api
    }

    @Test func branchesStashAndRevisions() async throws {
        let api = try await login()
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live screenplay tools test")
        let script = try await api.createScriptDocument(projectId: project.id, name: "Grenar", content: "INT. KÖK - NATT\nTyst.", format: "fountain")
        #expect(try await api.scriptDocuments(projectId: project.id).contains { $0.id == script.id && $0.format == "fountain" })

        let created = try await api.createScriptBranch(scriptId: script.id, name: "Mörkare slut")
        #expect(created.content == "INT. KÖK - NATT\nTyst.")
        let blocks = [ScreenplayBlock(type: .sceneHeading, text: "INT. KÖK - NATT"), ScreenplayBlock(type: .action, text: "Ljuset slocknar.")]
        let updated = try await api.updateScriptBranch(scriptId: script.id, branchId: created.id, blocks: blocks)
        #expect(updated.blocks == blocks)
        #expect(try await api.scriptBranches(scriptId: script.id).map(\.name) == ["Mörkare slut"])
        #expect(try await api.scriptBranch(scriptId: script.id, branchId: created.id).blocks == blocks)

        #expect(try await api.mergeScriptBranch(scriptId: script.id, branchId: created.id) == "Mörkare slut")
        let merged = try #require(try await api.scriptDocuments(projectId: project.id).first { $0.id == script.id })
        #expect(merged.blocks == blocks)
        #expect(try await api.scriptVersions(scriptId: script.id).contains { $0.label == "Before merge: Mörkare slut" })
        try await api.deleteScriptBranch(scriptId: script.id, branchId: created.id)
        #expect(try await api.scriptBranches(scriptId: script.id).isEmpty)

        let item = try await api.addToStash(scriptId: script.id, text: "ANNA\nKanske i morgon.", kind: .dialogue, sceneContext: "INT. KÖK - NATT")
        #expect(try await api.scriptStash(scriptId: script.id).map(\.id) == [item.id])
        #expect(item.kind == .dialogue)
        try await api.deleteStashItem(scriptId: script.id, itemId: item.id)
        #expect(try await api.scriptStash(scriptId: script.id).isEmpty)

        let r1 = try await api.createScriptRevision(scriptId: script.id, label: "Blå revision")
        let r2 = try await api.createScriptRevision(scriptId: script.id, label: "Rosa revision")
        #expect([r1.revisionColor, r2.revisionColor] == ["blue", "pink"])
        let versions = try await api.scriptVersions(scriptId: script.id)
        #expect(versions.filter { $0.isRevision == true }.compactMap(\.revisionColor).sorted() == ["blue", "pink"])

        let renamed = try await api.renameScript(script.id, name: "Grenar 2")
        #expect(renamed.name == "Grenar 2")
        try await api.deleteScript(script.id)
    }

    /// The import against the real server, as the app does it (R2.1): the preview
    /// leaves the screenplay exactly as it was (Cancel), and the yes puts the file's text in the
    /// live document, where an editor that opens the screenplay afterwards finds it, with the
    /// text before kept as a version.
    @MainActor @Test func importPreviewWritesNothingAndTheYesReachesTheEditor() async throws {
        let api = try await login()
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live import test")
        let script = try await api.createScriptDocument(projectId: project.id, name: "Import")
        func open() async throws -> ScreenplaySession {
            let s = ScreenplaySession(transport: WebSocketScreenplayTransport(api: api, scriptId: script.id))
            s.flushDelay = .milliseconds(10)
            await s.start()
            let deadline = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < deadline, !s.hasLoaded { try? await Task.sleep(for: .milliseconds(20)) }
            try #require(s.hasLoaded)
            return s
        }
        func stored() async throws -> ScriptDocument { try #require(try await api.scriptDocuments(projectId: project.id).first { $0.id == script.id }) }
        let editor = try await open()
        let old = [ScreenplayBlock(type: .sceneHeading, text: "INT. TORGET - DAG"), ScreenplayBlock(type: .action, text: "Anna väntar vid fontänen.")]
        editor.edit(old)
        await editor.flushNow()
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline, !((try? await stored())?.content.contains("Anna väntar") ?? false) { try? await Task.sleep(for: .milliseconds(50)) }
        let before = try await stored()
        #expect(before.content.contains("Anna väntar"))

        let file = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).fountain")
        try "EXT. HAMNEN - NATT\n\nBåten lägger till.\n\nJONAS\nDu kom.\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        // The question, then Cancel: the screenplay is exactly what it was, in the row and in the editor.
        let preview = try await api.previewScriptImport(script.id, file: file)
        #expect(preview.blocks.map(\.text) == ["EXT. HAMNEN - NATT", "Båten lägger till.", "JONAS", "Du kom."])
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try await stored() == before, "the preview wrote nothing")
        #expect(editor.blocks == old)
        #expect(try await api.scriptVersions(scriptId: script.id).isEmpty)

        // The question again, then the yes (what ApplyScriptChangeSheet does).
        let again = try await api.previewScriptImport(script.id, file: file)
        try await editor.replaceAllSavingVersion(again.blocks, api: api, scriptId: script.id, label: "Före import av test", name: "Använd förslag")
        await editor.stop()

        // An editor that opens the screenplay now shows the file.
        let reader = try await open()
        #expect(reader.blocks.map(\.text) == ["EXT. HAMNEN - NATT", "Båten lägger till.", "JONAS", "Du kom."])
        await reader.stop()
        #expect(try await stored().content.contains("Båten lägger till."))
        #expect(try await api.scriptVersions(scriptId: script.id).contains { $0.label == "Före import av test" })
        try await api.deleteScript(script.id)
    }

    @Test func importBreakdownAndContinuityCrud() async throws {
        let api = try await login()
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live continuity test")
        let script = try await api.createScriptDocument(projectId: project.id, name: "Import")

        let file = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).fountain")
        try "INT. KÖK - NATT\n\nAnna väntar.\n\nANNA\nHan kommer inte.\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let imported = try await api.importScript(script.id, file: file)
        #expect(imported.format == "fountain" && imported.content.contains("Han kommer inte."))
        #expect(imported.blocks.map(\.element) == [.sceneHeading, .action, .character, .dialogue])

        // No list endpoint and generation is paid: only the 404 path is free to exercise.
        await #expect(throws: APIError.self) { _ = try await api.breakdown(UUID().uuidString.lowercased()) }
        await #expect(throws: APIError.self) {
            _ = try await api.updateBreakdown(UUID().uuidString.lowercased(), content: ScriptBreakdown.Content(props: [ScriptBreakdown.Element(name: "Brevet")]))
        }

        #expect(try await api.continuityIssues(projectId: project.id).isEmpty)
        await #expect(throws: APIError.self) { _ = try await api.setContinuityIssueStatus(UUID().uuidString.lowercased(), .resolved) }

        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Köket")
        let anna = try await api.createEntity(.character, projectId: project.id, name: "Anna", description: nil, referenceAssetIds: [])
        let kitchen = try await api.createEntity(.location, projectId: project.id, name: "Köket", description: nil, referenceAssetIds: [])
        let letter = try await api.createEntity(.prop, projectId: project.id, name: "Brevet", description: nil, referenceAssetIds: [])

        var c = try await api.linkCharacter(sceneId: scene.id, characterId: anna.id, fields: SceneCharacterFields(costume: "Röd jacka"))
        #expect(c.character?.name == "Anna" && c.costume == "Röd jacka")
        c = try await api.updateSceneCharacter(c.id, fields: SceneCharacterFields(makeup: "Blåmärke", notes: "Gråtit"))
        #expect(c.makeup == "Blåmärke" && c.costume == "Röd jacka" && c.character?.name == "Anna")
        var l = try await api.linkLocation(sceneId: scene.id, locationId: kitchen.id, setDressing: "Disk i hon")
        l = try await api.updateSceneLocation(l, notes: "Natt")
        #expect(l.location?.name == "Köket" && l.setDressing == "Disk i hon" && l.notes == "Natt")
        var p = try await api.linkProp(sceneId: scene.id, propId: letter.id, quantity: 2)
        p = try await api.updateSceneProp(p, quantity: 3)
        #expect(p.prop?.name == "Brevet" && p.quantity == 3)

        #expect(try await api.sceneCharacters(sceneId: scene.id).map(\.id) == [c.id])
        #expect(try await api.sceneLocations(sceneId: scene.id).first?.location?.name == "Köket")
        #expect(try await api.sceneProps(sceneId: scene.id).first?.quantity == 3)
        #expect(try await api.sceneEntityCounts(projectId: project.id)[scene.id] == SceneEntityCounts(characters: 1, locations: 1, props: 1))
        #expect(try await api.characterAppearances(characterId: anna.id).first?.scene?.name == "Köket")

        try await api.unlinkSceneCharacter(c.id)
        try await api.unlinkSceneLocation(l.id)
        try await api.unlinkSceneProp(p.id)
        #expect(try await api.sceneEntityCounts(projectId: project.id)[scene.id] == SceneEntityCounts(characters: 0, locations: 0, props: 0))
    }

    /// Free only: reading the saved clock and manual assignments. `analyze-clock` is paid and never called.
    @Test func storyClockAssignments() async throws {
        let api = try await login()
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live story clock test")
        let story = try await api.createStory(projectId: project.id, name: "Klockan")
        let kitchen = try await api.createScene(storyId: story.id, name: "Köket")
        let square = try await api.createScene(storyId: story.id, name: "Torget")

        var state = try #require(try await api.storyClocks(projectId: project.id).first { $0.id == story.id })
        #expect(state.clock == nil && Set(state.scenes.map(\.id)) == [kitchen.id, square.id])
        #expect(state.scenes.allSatisfy { $0.clockPosition == nil && $0.actNumber == nil })

        // Put Köket on the midpoint, with clock data like an earlier analysis left it.
        let clockData: JSONValue = .object(["beats": .array([.object(["position": 4, "label": "Midpoint", "description": "Brevet", "sceneIndex": .null, "act": 2])]),
                                            "balance": .object(["act1": 25, "act2": 25, "act3": 25, "act4": 25]), "symmetryPairs": .array([]),
                                            "suggestions": .array(["Stärk botten"])])
        var change = state.assignment(sceneId: kitchen.id, toPosition: 4)
        #expect(change.storyClockData == nil)
        let n = try await api.saveClockAssignments(projectId: project.id, storyId: story.id, assignments: change.assignments, storyClockData: clockData)
        #expect(n == 1)
        state = try #require(try await api.storyClocks(projectId: project.id).first { $0.id == story.id })
        #expect(state.clock?.beat(at: 4)?.description == "Brevet" && state.clock?.suggestions == ["Stärk botten"])
        #expect(state.scene(at: 4)?.id == kitchen.id && state.scenes.first { $0.id == kitchen.id }?.actNumber == 3)

        // Move Torget onto the same beat: Köket is released, the clock data follows.
        change = state.assignment(sceneId: square.id, toPosition: 4)
        try await api.saveClockAssignments(projectId: project.id, storyId: story.id, assignments: change.assignments, storyClockData: change.storyClockData)
        state = try #require(try await api.storyClocks(projectId: project.id).first { $0.id == story.id })
        #expect(state.scene(at: 4)?.id == square.id && state.clock?.beat(at: 4)?.sceneId == square.id)
        #expect(state.scenes.first { $0.id == kitchen.id }?.clockPosition == nil)

        // Clear the beat.
        change = state.assignment(sceneId: nil, toPosition: 4)
        try await api.saveClockAssignments(projectId: project.id, storyId: story.id, assignments: change.assignments, storyClockData: change.storyClockData)
        state = try #require(try await api.storyClocks(projectId: project.id).first { $0.id == story.id })
        #expect(state.scene(at: 4) == nil && state.scenes.allSatisfy { $0.clockPosition == nil })

        // A scene from another project is refused by the policy.
        let other = try await api.createProject(in: workspace.id, name: "Live story clock other")
        let otherStory = try await api.createStory(projectId: other.id, name: "Annan")
        let foreign = try await api.createScene(storyId: otherStory.id, name: "Främmande")
        await #expect(throws: APIError.self) {
            try await api.saveClockAssignments(projectId: project.id, storyId: story.id,
                                               assignments: [StoryClockAssignment(sceneId: foreign.id, actNumber: 1, clockPosition: 0)])
        }
    }

    @Test func scriptChatFreeEndpoints() async throws {
        let api = try await login()
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live script chat test")
        let story = try await api.createStory(projectId: project.id, name: "Akt 1")
        _ = try await api.createScene(storyId: story.id, name: "Torget")

        #expect(try await api.scriptChatHistory(projectId: project.id).isEmpty)
        let tree = try await api.scriptChatStructure(projectId: project.id)
        #expect(tree.first?.name == "Akt 1" && tree.first?.scenes.first?.name == "Torget")

        // Text attachments are free (extraction only); images would cost a vision call.
        let file = TestTemp.root.appendingPathComponent("spark-test-\(UUID().uuidString).txt")
        try "Synopsis: Anna väntar på Bo som aldrig kommer.".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let attachment = try await api.uploadScriptChatAttachment(projectId: project.id, file: file)
        #expect(attachment.kind == .text && attachment.name == file.lastPathComponent)
        #expect(try await api.scriptChatAttachments(projectId: project.id).map(\.id) == [attachment.id])
        try await api.deleteScriptChatAttachment(projectId: project.id, id: attachment.id)
        #expect(try await api.scriptChatAttachments(projectId: project.id).isEmpty)
        try await api.clearScriptChatHistory(projectId: project.id)
    }
}

// MARK: - What the AI writer changed, and the project's trash

@Suite struct ScriptChatChangesTests {
    private static let created = ScriptChatChange(tool: "create_scene", action: "created", kind: "scene", id: "sc9", name: "Fyren")
    private static let updated = ScriptChatChange(tool: "update_shot", action: "updated", kind: "shot", id: "sh2", name: "Kajen", fields: ["dialogue", "duration"])

    @Test func theStreamCarriesEachChangeAndTheWholeListWhenDone() async throws {
        let sse = """
        event: tool_progress\ndata: {"tools":["create_scene","update_shot"]}\n\n\
        event: change\ndata: {"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"}\n\n\
        event: change\ndata: {"tool":"update_shot","action":"updated","kind":"shot","id":"sh2","name":"Kajen","fields":["dialogue","duration"]}\n\n\
        event: token\ndata: {"content":"Klart."}\n\n\
        event: done\ndata: {"toolCallCount":2,"changes":[{"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"},\
        {"tool":"update_shot","action":"updated","kind":"shot","id":"sh2","name":"Kajen","fields":["dialogue","duration"]}],"refused":[]}\n\n
        """
        let api = stubAPI("chat-changes") { _ in (200, sse) }
        var events: [ScriptChatEvent] = []
        for try await e in api.streamScriptChatMessage(projectId: "p1", message: "Lägg till en scen", session: StubProtocol.session) { events.append(e) }
        #expect(events == [
            .toolProgress(["create_scene", "update_shot"]), .change(Self.created), .change(Self.updated), .token("Klart."),
            .done(toolCallCount: 2, changes: [Self.created, Self.updated], refused: []),
        ])
    }

    @Test func anOlderServerSendsNoListAndATurnWithoutChangesAnEmptyOne() {
        // Before the list existed: `done` has only the count. Nothing extra is shown.
        #expect(ScriptChatEvent(SSEMessage(event: "done", data: #"{"toolCallCount":3}"#)) == .done(toolCallCount: 3, changes: nil, refused: []))
        #expect(ScriptChatEvent(SSEMessage(event: "done", data: #"{"toolCallCount":0,"changes":[],"refused":[]}"#))
                == .done(toolCallCount: 0, changes: [], refused: []))
        // A refused deletion comes with the answer; nothing was changed.
        #expect(ScriptChatEvent(SSEMessage(event: "done", data: #"{"toolCallCount":1,"changes":[],"refused":[{"tool":"delete_story","kind":"story","id":"s1","name":"Avsnitt ett"}]}"#))
                == .done(toolCallCount: 1, changes: [], refused: [ScriptChatRefusal(tool: "delete_story", kind: "story", id: "s1", name: "Avsnitt ett")]))
        // A change this app cannot read is skipped; the ones it can read are still shown.
        #expect(ScriptChatEvent(SSEMessage(event: "done", data: #"{"toolCallCount":2,"changes":[{"nonsense":true},{"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"}]}"#))
                == .done(toolCallCount: 2, changes: [Self.created], refused: []))
        #expect(ScriptChatEvent(SSEMessage(event: "change", data: "not json")) == nil)
    }

    @Test(.swedish) func eachChangeIsOneLineInSwedish() {
        #expect(Self.created.line == "Skapade scenen ”Fyren”")
        #expect(Self.updated.line == "Ändrade shoten ”Kajen” (replik och längd)")
        #expect(ScriptChatChange(tool: "create_story", action: "created", kind: "story", id: "s", name: "Avsnitt två").line == "Skapade storyn ”Avsnitt två”")
        #expect(ScriptChatChange(tool: "update_screenplay", action: "updated", kind: "screenplay", id: "m", name: "Manus", fields: ["content"]).line
                == "Ändrade manuset ”Manus” (text)")
        #expect(ScriptChatChange(tool: "create_revision", action: "created", kind: "revision", id: "r", name: "Utkast 1").line == "Skapade revisionen ”Utkast 1”")
        #expect(ScriptChatChange(tool: "update_scene", action: "updated", kind: "scene", id: "x", name: "Taket", fields: ["name", "intExt", "timeOfDay"]).line
                == "Ändrade scenen ”Taket” (namn, int/ext och tid på dygnet)")
        // What a newer server may send is shown by its own words, never dropped.
        #expect(ScriptChatChange(tool: "move_shot", action: "moved", kind: "shot", id: "x", name: "Båten", fields: ["position"]).line == "Moved shoten ”Båten” (position)")
        #expect(ScriptChatChange(tool: "x", action: "created", kind: "beat", id: "x", name: "").line == "Skapade beat")

        #expect(ScriptChatChangeList.heading == "Ändrade:")
        #expect(ScriptChatChangeList.lines([Self.created, Self.updated]) == ["Skapade scenen ”Fyren”", "Ändrade shoten ”Kajen” (replik och längd)"])
        #expect(ScriptChatChangeList.spoken([Self.created, Self.updated])
                == "Ändrade: 2 ändringar. Skapade scenen ”Fyren”. Ändrade shoten ”Kajen” (replik och längd).")
        #expect(ScriptChatChangeList.spoken([Self.created]) == "Ändrade: 1 ändring. Skapade scenen ”Fyren”.")
        #expect(ScriptChatChangeList.spoken([]) == "")
    }

    @Test(.swedish) func theHistoryShowsTheListUnderTheAnswerThatMadeTheChanges() throws {
        let history = try decode([ScriptChatMessage].self, #"""
        [{"id":"m1","role":"user","content":"Lägg till en scen vid fyren","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:00.000Z"},
         {"id":"m2","role":"assistant","content":"","toolCalls":[{"id":"c1","type":"function","function":{"name":"create_scene","arguments":"{}"}},
            {"id":"c2","type":"function","function":{"name":"update_shot","arguments":"{}"}}],"toolName":null,"timestamp":"2026-11-16T10:00:01.000Z"},
         {"id":"m3","role":"tool","content":"Created scene","toolCalls":null,"toolName":"create_scene","timestamp":"2026-11-16T10:00:02.000Z"},
         {"id":"m4","role":"tool","content":"Updated shot","toolCalls":null,"toolName":"update_shot","timestamp":"2026-11-16T10:00:02.500Z"},
         {"id":"m5","role":"assistant","content":"Jag lade till Fyren.","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:03.000Z",
          "changes":[{"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"},
                     {"tool":"update_shot","action":"updated","kind":"shot","id":"sh2","name":"Kajen","fields":["dialogue","duration"]}],"refused":[]},
         {"id":"m6","role":"user","content":"Vad tycker du om slutet?","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:01:00.000Z"},
         {"id":"m7","role":"assistant","content":"Det är starkt.","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:01:01.000Z"}]
        """#)
        #expect(history[4].changes == [Self.created, Self.updated])
        #expect(history[6].changes == nil, "no list from the server: nothing extra is shown")
        let items = ScriptChatTranscript.items(history)
        #expect(items.map(\.id) == ["m1", "m5", "m6", "m7"])
        #expect(items[1].tools == ["create_scene", "update_shot"])
        #expect(ScriptChatChangeList.lines(items[1].changes) == ["Skapade scenen ”Fyren”", "Ändrade shoten ”Kajen” (replik och längd)"])
        #expect(items[3].changes.isEmpty && items[0].changes.isEmpty)
    }

    @Test(.swedish) func aRefusedDeletionIsNeverShownAsADeletion() throws {
        let history = try decode([ScriptChatMessage].self, #"""
        [{"id":"m1","role":"user","content":"Vad tycker du om slutet?","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:00.000Z"},
         {"id":"m2","role":"assistant","content":"","toolCalls":[{"id":"c1","type":"function","function":{"name":"delete_story","arguments":"{}"}}],"toolName":null,"timestamp":"2026-11-16T10:00:01.000Z"},
         {"id":"m3","role":"tool","content":"NOT DELETED.","toolCalls":null,"toolName":"delete_story","timestamp":"2026-11-16T10:00:02.000Z"},
         {"id":"m4","role":"assistant","content":"Klart.\n\nInget togs bort. AI-skribenten kan inte ta bort stories, scener eller shots.","toolCalls":null,"toolName":null,
          "timestamp":"2026-11-16T10:00:03.000Z","changes":[],"refused":[{"tool":"delete_story","kind":"story","id":"s1","name":"Avsnitt ett"}]}]
        """#)
        let item = try #require(ScriptChatTranscript.items(history).last)
        #expect(item.refusedTools == ["delete_story"])
        #expect(item.changes.isEmpty)
        #expect(item.text.contains("Inget togs bort."))
        #expect(ScriptChatTranscript.toolSummary(item.tools, refused: item.refusedTools) == "fick inte ta bort story")
        // While the turn runs the outcome is not known; an older server's history is told as it was.
        #expect(ScriptChatTranscript.toolSummary(["delete_scene", "create_shot", "create_shot"], running: true) == "bad om att ta bort scen, skapade shot ×2")
        #expect(ScriptChatTranscript.toolSummary(["delete_shot"]) == "tog bort shot")
    }

    @Test(.swedish) func aTurnThatOnlyChangedThingsStillGetsItsList() {
        // The model wrote nothing after its tools: the list is shown on its own.
        let messages = [
            ScriptChatMessage(id: "u", role: .user, content: "Döp om Taket"),
            ScriptChatMessage(id: "a", role: .assistant, content: "", toolCallNames: ["update_scene"],
                              changes: [ScriptChatChange(tool: "update_scene", action: "updated", kind: "scene", id: "x", name: "Takterrassen", fields: ["name"])]),
        ]
        let items = ScriptChatTranscript.items(messages)
        #expect(items.count == 2)
        #expect(ScriptChatChangeList.lines(items[1].changes) == ["Ändrade scenen ”Takterrassen” (namn)"])
    }

    @Test func theNonStreamingReplyCarriesTheListToo() async throws {
        let api = stubAPI("chat-reply") { _ in
            (200, #"{"data":{"message":"Klart.","toolCallCount":1,"changes":[{"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"}],"refused":[]}}"#)
        }
        let reply = try await api.sendScriptChatMessage(projectId: "p1", message: "Hej")
        #expect(reply.changes == [Self.created])
        let old = stubAPI("chat-reply-old") { _ in (200, #"{"data":{"message":"Klart.","toolCallCount":1}}"#) }
        #expect(try await old.sendScriptChatMessage(projectId: "p1", message: "Hej").changes == nil)
    }
}

@Suite struct ProjectTrashTests {
    @Test(.swedish) func decodesTheTrashAndSaysWhatCannotBeRestoredYet() throws {
        let trash = try decode(ProjectTrash.self, #"""
        {"stories":[{"id":"s2","name":"Två","deletedAt":"2026-11-16T09:00:00.000Z","sceneCount":1,"shotCount":4}],
         "scenes":[{"id":"sc1","name":"Hamnen","storyId":"s1","storyName":"Ett","storyInTrash":false,"deletedAt":"2026-11-16T08:00:00.000Z","shotCount":2},
                   {"id":"sc7","name":"Taket","storyId":"s2","storyName":"Två","storyInTrash":true,"deletedAt":"2026-11-15T08:00:00.000Z","shotCount":1}],
         "shots":[{"id":"sh3","name":"Båten","sceneId":"sc1","sceneName":"Hamnen","sceneInTrash":true,"deletedAt":"2026-11-14T08:00:00.000Z"}]}
        """#)
        #expect(trash.count == 4 && !trash.isEmpty)
        #expect(trash.stories[0].contents == "1 scen, 4 shots")
        #expect(trash.scenes[0].contents == "i Ett · 2 shots" && trash.scenes[0].blocked == nil)
        #expect(trash.scenes[1].contents == "i Två · 1 shot" && trash.scenes[1].blocked == "Återställ storyn ”Två” först.")
        #expect(trash.shots[0].blocked == "Återställ scenen ”Hamnen” först.")
        #expect(ProjectTrash().isEmpty)
    }

    @Test func restoresThroughTheServersRoutes() async throws {
        let seen = Seen()
        let api = stubAPI("project-trash") { r in
            seen.add("\(r.httpMethod ?? "") \(r.url?.path ?? "")")
            switch r.url?.path {
            case "/api/projects/p1/trash": return (200, #"{"data":{"stories":[],"scenes":[],"shots":[]}}"#)
            case "/api/scenes/sc7/restore": return (409, #"{"error":"The scene's story is in the trash: restore the story first","code":"story_in_trash","storyId":"s2"}"#)
            default: return (200, #"{"data":{"id":"x","restoredSceneIds":[],"restoredShotIds":[]}}"#)
            }
        }
        #expect(try await api.projectTrash(projectId: "p1").isEmpty)
        try await api.restoreStory("s2")
        try await api.restoreScene("sc1")
        await #expect(throws: APIError.server(status: 409, message: "The scene's story is in the trash: restore the story first",
                                                 answer: ServerAnswer(code: "story_in_trash"))) {
            try await api.restoreScene("sc7")
        }
        #expect(seen.all == ["GET /api/projects/p1/trash", "POST /api/stories/s2/restore", "POST /api/scenes/sc1/restore", "POST /api/scenes/sc7/restore"])
    }
}

/// The requests a stubbed server saw, in order.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
}
