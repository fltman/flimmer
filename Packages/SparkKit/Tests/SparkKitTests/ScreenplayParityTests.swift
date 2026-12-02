import Foundation
import Testing
@testable import SparkKit

private func b(_ t: ScreenplayElement, _ s: String, _ attrs: [String: JSONValue] = [:]) -> ScreenplayBlock {
    ScreenplayBlock(type: t, text: s, attrs: attrs)
}

private func stubAPI(_ host: String, _ handler: @escaping StubProtocol.Handler) -> APIClient {
    StubProtocol.setHandler(handler, host: host)
    return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                     session: StubProtocol.session)
}

private func bodyJSON(_ r: URLRequest) -> JSONValue? {
    FakeShotServer.bodyData(r).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
}

// MARK: - Diff keeps edits in their own paragraph (so web marks elsewhere survive)

@Suite struct ScreenplayDiffAlignmentTests {
    @Test func deletingOneParagraphAndEditingAnotherTouchesOnlyThose() {
        let old = [b(.action, "Ett"), b(.action, "Två"), b(.action, "Tre"), b(.action, "Fyra"), b(.action, "Fem")]
        // Delete "Två", edit "Fyra" → "Fyra!".
        let new = [b(.action, "Ett"), b(.action, "Tre"), b(.action, "Fyra!"), b(.action, "Fem")]
        let ops = ScreenplayDiff.ops(from: old, to: new)
        #expect(ops == [.delete(index: 1, old: "Två"), .set(index: 2, old: "Fyra", block: new[2])])
    }

    @Test func insertingBeforeAnEditedParagraphDoesNotRewriteIt() {
        let old = [b(.sceneHeading, "INT. KÖK"), b(.character, "ANNA"), b(.dialogue, "Hej")]
        let new = [b(.sceneHeading, "INT. KÖK"), b(.action, "Det regnar."), b(.character, "ANNA"), b(.dialogue, "Hej då")]
        let ops = ScreenplayDiff.ops(from: old, to: new)
        // The cue is never `set` to an action (which would make the bridge rebuild it).
        #expect(ops == [.insert(index: 1, block: new[1]), .set(index: 3, old: "Hej", block: new[3])])
    }

    @Test func emptiedParagraphIsChangedInPlace() {
        let old = [b(.action, "A"), b(.action, "Lång text här")]
        let new = [b(.action, "A"), b(.action, "")]
        #expect(ScreenplayDiff.ops(from: old, to: new) == [.set(index: 1, old: "Lång text här", block: new[1])])
    }

    @Test func largeReplacementsStillRoundTrip() {
        let old = (0..<400).map { b(.action, "rad \($0)") }
        let new = (0..<300).map { b(.dialogue, "ny \($0)") }
        #expect(ScreenplayDiff.apply(ScreenplayDiff.ops(from: old, to: new), to: old) == new)
    }
}

// MARK: - Block attributes

@Suite struct ScreenplayAttrsTests {
    @Test func untouchedBlocksKeepWhatTheServerSent() {
        let loaded = b(.character, "ANNA", ["characterName": .string("ANNA"), "futureAttr": .number(3)])
        #expect(ScreenplayBlock.attrs(for: .character, text: "ANNA", loaded: loaded) == loaded.attrs)
        // Editing a cue updates a characterName the web set, keeps the rest.
        let edited = ScreenplayBlock.attrs(for: .character, text: "BO (V.O.)", loaded: loaded)
        #expect(edited == ["characterName": .string("BO"), "futureAttr": .number(3)])
        // A cue without characterName does not get one.
        #expect(ScreenplayBlock.attrs(for: .character, text: "BO", loaded: b(.character, "ANNA")).isEmpty)
    }

    @Test func headingsReadTheirPartsAndClearStaleOnes() {
        let loaded = b(.sceneHeading, "INT. KÖK - NATT", ["intExt": .string("INT"), "location": .string("KÖK"), "timeOfDay": .string("NATT")])
        let a = ScreenplayBlock.attrs(for: .sceneHeading, text: "EXT. GÅRDEN", loaded: loaded)
        #expect(a == ["intExt": .string("EXT"), "location": .string("GÅRDEN"), "timeOfDay": .null])
        // A new heading gets its parts; nothing to clear.
        #expect(ScreenplayBlock.attrs(for: .sceneHeading, text: "INT./EXT. BIL - DAG", loaded: nil)
                == ["intExt": .string("INT./EXT"), "location": .string("BIL"), "timeOfDay": .string("DAG")])
        // A paragraph that changed element starts without the old element's attributes.
        #expect(ScreenplayBlock.attrs(for: .action, text: "ANNA", loaded: b(.character, "ANNA", ["characterName": .string("ANNA")])).isEmpty)
    }

    @Test func headingParts() {
        let p = ScreenplayHeadingParts("int. köket – natt")
        #expect(p.intExt == "INT" && p.location == "köket" && p.timeOfDay == "natt")
        let q = ScreenplayHeadingParts("EXT. SKOG - VID SJÖN")
        #expect(q.location == "SKOG - VID SJÖN" && q.timeOfDay == nil)
        #expect(ScreenplayHeadingParts("KÖKET").intExt == nil)
    }
}

// MARK: - Writing aids

@Suite struct ScreenplayWritingTests {
    @Test func autoDetectsHeadingsAndTransitions() {
        #expect(ScreenplayAutoFormat.detectedElement(for: "INT. KÖK", current: .action) == .sceneHeading)
        #expect(ScreenplayAutoFormat.detectedElement(for: "ext. gård", current: .transition) == .sceneHeading)
        #expect(ScreenplayAutoFormat.detectedElement(for: "CUT TO:", current: .action) == .transition)
        #expect(ScreenplayAutoFormat.detectedElement(for: "TO:", current: .action) == nil)
        #expect(ScreenplayAutoFormat.detectedElement(for: "Anna säger:", current: .action) == nil)
        // Cues and dialogue are never reclassified.
        #expect(ScreenplayAutoFormat.detectedElement(for: "INT. KÖK", current: .dialogue) == nil)
        #expect(ScreenplayAutoFormat.detectedElement(for: "INTERVJU", current: .action) == nil)
    }

    @Test func pagesFollowTheWebLineCount() {
        // 55 one-line actions of 1+1 lines = 110 lines → page 2 starts at block 27 (27·2 = 54, 28·2 > 55).
        let blocks = (0..<55).map { b(.action, "Rad \($0)") }
        let starts = ScreenplayPagination.pageStarts(in: blocks)
        #expect(starts == [27, 54])
        #expect(ScreenplayPagination.pageCount(of: blocks) == 3)
        #expect(ScreenplayPagination.page(ofBlock: 26, starts: starts) == 1 && ScreenplayPagination.page(ofBlock: 27, starts: starts) == 2)
        #expect(ScreenplayPagination.pageCount(of: []) == 1)
        // A long dialogue wraps at 35 characters.
        #expect(ScreenplayPagination.lines(of: b(.dialogue, String(repeating: "a", count: 71))) == 3)
        #expect(ScreenplayPagination.wordCount(of: [b(.action, "Anna  går\nut"), b(.character, "BO")]) == 4)
    }

    @Test func suggestsNamesExtensionsAndLocations() {
        let data = ScreenplayAutocompleteData(characters: ["Anna", "Annika", "Bo"], locations: ["Köket", "Källaren"])
        #expect(ScreenplayAutocomplete.suggestions(for: "an", element: .character, data: data) == ["ANNA", "ANNIKA"])
        #expect(ScreenplayAutocomplete.suggestions(for: "BO", element: .character, data: data)
                == ["BO (V.O.)", "BO (O.S.)", "BO (O.C.)", "BO (CONT'D)"])
        #expect(ScreenplayAutocomplete.suggestions(for: "INT. kö", element: .sceneHeading, data: data) == ["INT. KÖKET"])
        #expect(ScreenplayAutocomplete.suggestions(for: "INT. KÖKET - NATT", element: .sceneHeading, data: data).isEmpty)
        #expect(ScreenplayAutocomplete.suggestions(for: "an", element: .action, data: data).isEmpty)
    }

    @Test func mergesNamesFromTheScriptButNotTheLineBeingTyped() {
        let script = [b(.sceneHeading, "INT. VINDEN - DAG"), b(.character, "CARL (V.O.)"), b(.character, "CA")]
        let merged = ScreenplayAutocompleteData(characters: ["Anna"]).merging(scriptNames: script, excluding: 2)
        #expect(merged.characters == ["Anna", "CARL"] && merged.locations == ["VINDEN"])
        #expect(ScreenplayAutocomplete.suggestions(for: "CA", element: .character, data: merged) == ["CARL"])
    }

    @Test func sceneHeadingsForSync() throws {
        let blocks = [b(.action, "x"), b(.sceneHeading, "INT. KÖK - NATT"), b(.sceneHeading, "  "),
                      b(.sceneHeading, "VINDEN", ["intExt": .string("INT"), "timeOfDay": .string("DAG")])]
        let h = SceneHeadingSync.headings(in: blocks)
        #expect(h.map(\.index) == [0, 1] && h[0].location == "KÖK" && h[0].timeOfDay == "NATT")
        #expect(h[1].intExt == "INT" && h[1].location == "VINDEN" && h[1].timeOfDay == "DAG")
        // The server's schema needs the nullable keys present.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SceneHeadingSync(index: 0, text: "X"))) as? [String: Any]
        #expect(json?.keys.sorted() == ["index", "intExt", "location", "text", "timeOfDay"])
    }
}

// MARK: - Export

@Suite struct ScreenplayExportTests {
    @Test func fountainReadsBackAsTheSameElements() {
        let blocks = [b(.sceneHeading, "INT. KÖK - NATT"), b(.action, "Anna kommer in.\nHon är blöt."),
                      b(.character, "ANNA"), b(.parenthetical, "tyst"), b(.dialogue, "Hej."),
                      b(.transition, "CUT TO:"), b(.sceneHeading, "VINDEN"), b(.action, "EXT. är ett ord"),
                      b(.transition, "Svart")]
        let text = ScreenplayExport.fountain(blocks, title: "Mitt manus")
        #expect(text.hasPrefix("Title: Mitt manus\n\nINT. KÖK - NATT\n\nAnna kommer in.\nHon är blöt.\n\nANNA\n(tyst)\nHej.\n\nCUT TO:\n\n.VINDEN"))
        let back = ScreenplayText.blocks(fromFountain: text)
        #expect(back.map(\.element) == blocks.map(\.element))
        #expect(back.map(\.text) == ["INT. KÖK - NATT", "Anna kommer in.\nHon är blöt.", "ANNA", "(tyst)", "Hej.",
                                     "CUT TO:", "VINDEN", "EXT. är ett ord", "SVART"])
    }

    @Test func fdxEscapesAndTypesParagraphs() {
        let xml = ScreenplayExport.fdx([b(.character, "anna"), b(.parenthetical, "tyst"), b(.action, "A & B <\u{1}>")], title: "T\"x")
        #expect(xml.contains(#"<Paragraph Type="Character">"#) && xml.contains("<Text>ANNA</Text>"))
        #expect(xml.contains("<Text>(tyst)</Text>") && xml.contains("<Text>A &amp; B &lt;&gt;</Text>"))
        #expect(xml.contains("<Text>T&quot;x</Text>") && xml.hasPrefix("<?xml"))
        #expect((try? XMLDocument(xmlString: xml)) != nil)
    }

    @Test(.swedish) func safeFileNames() {
        #expect(ScreenplayExport.fileName(for: "Akt 1/2: utkast", format: .fdx) == "Akt 1-2- utkast.fdx")
        #expect(ScreenplayExport.fileName(for: "  ", format: .pdf) == "Manus.pdf")
        #expect(ScreenplayExport.fileName(for: "..dold", format: .fountain) == "dold.fountain")
    }
}

// MARK: - Comments, sync and story over the API

@Suite struct ScreenplayCollaborationAPITests {
    @Test func commentsThreadAndLocate() throws {
        let json = #"[{"id":"comment-1","scriptId":"s1","text":"Bra","quotedText":"Anna kommer","author":"You","parentId":null,"createdAt":"2026-11-13T10:00:00.000Z"},{"id":"native-2","scriptId":"s1","text":"Svar","quotedText":"","author":"Bo","parentId":"comment-1","createdAt":"2026-11-13T11:00:00.000Z"},{"id":"comment-3","scriptId":"s1","text":"Tidig","quotedText":"borta","author":"You","parentId":null,"createdAt":"2026-11-12T10:00:00.000Z"}]"#
        let comments = try APIClient.decoder.decode([ScriptComment].self, from: Data(json.utf8))
        let threads = ScriptCommentThread.threads(from: comments)
        #expect(threads.map(\.id) == ["comment-3", "comment-1"] && threads[1].replies.map(\.id) == ["native-2"])
        #expect(comments[1].isNative && !comments[0].isNative)
        let script = [b(.sceneHeading, "INT. KÖK"), b(.action, "Sen: Anna kommer in.")]
        let loc = try #require(threads[1].location(in: script))
        #expect(loc.block == 1 && loc.range == NSRange(location: 5, length: 11))
        #expect(threads[0].location(in: script) == nil)
        #expect(ScriptComment.newId().hasPrefix("native-"))
    }

    @Test func sendsTheBodiesTheServerValidates() async throws {
        let api = stubAPI("sp-collab") { r in
            let body = bodyJSON(r)
            switch (r.httpMethod, r.url?.path) {
            case ("POST", "/api/scripts/s1/comments"):
                guard body?["parentId"]?.stringValue == "comment-1", body?["author"]?.stringValue == "Bo",
                      body?["id"]?.stringValue?.hasPrefix("native-") == true else { return (400, #"{"error":"bad"}"#) }
                return (200, #"{"data":{"id":"native-x","scriptId":"s1","text":"Ok","quotedText":"","author":"Bo","parentId":"comment-1","createdAt":"2026-11-13T10:00:00.000Z"}}"#)
            case ("DELETE", "/api/scripts/s1/comments/native-x"):
                return (200, #"{"data":{"success":true}}"#)
            case ("GET", "/api/projects/p1/screenplay/autocomplete"):
                return (200, #"{"data":{"characters":["Anna"],"locations":["Köket"]}}"#)
            case ("POST", "/api/projects/p1/screenplay/sync-scenes"):
                guard case .array(let h)? = body?["sceneHeadings"], h.count == 1, body?["storyId"]?.stringValue == "st1" else {
                    return (400, #"{"error":"bad"}"#)
                }
                return body?["dryRun"] == .bool(true)
                    ? (200, #"{"data":{"preview":true,"toCreate":["INT. KÖK"],"toUpdate":[],"toUnlink":["GAMMAL"],"toReorder":[]}}"#)
                    : (200, #"{"data":{"created":1,"updated":0,"unlinked":1}}"#)
            case ("PATCH", "/api/scripts/s1"):
                // Clearing the story must send an explicit null.
                guard case .object(let o)? = body, o["storyId"] == .null, o.count == 1 else { return (400, #"{"error":"bad"}"#) }
                return (200, #"{"data":{"id":"s1","projectId":"p1","name":"M","storyId":null,"createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z"}}"#)
            default:
                return (404, #"{"error":"Not found"}"#)
            }
        }
        let reply = try await api.saveScriptComment(scriptId: "s1", text: "Ok", quotedText: "", author: "Bo", parentId: "comment-1")
        #expect(reply.parentId == "comment-1")
        try await api.deleteScriptComment(scriptId: "s1", commentId: "native-x")
        #expect(try await api.screenplayAutocomplete(projectId: "p1").locations == ["Köket"])
        let headings = [SceneHeadingSync(index: 0, text: "INT. KÖK", intExt: "INT", location: "KÖK")]
        let preview = try await api.previewSceneSync(projectId: "p1", headings: headings, storyId: "st1")
        #expect(preview.toCreate == ["INT. KÖK"] && preview.toUnlink == ["GAMMAL"] && !preview.isEmpty)
        #expect(try await api.syncScenes(projectId: "p1", headings: headings, storyId: "st1") == SceneSyncResult(created: 1, updated: 0, unlinked: 1))
        #expect(try await api.assignScript("s1", toStory: nil).storyId == nil)
    }
}

// MARK: - Beat board and structure templates

@Suite struct ScreenplayStructureTests {
    let script = [b(.action, "Förtext"), b(.sceneHeading, "INT. KÖK"), b(.action, String(repeating: "x", count: 130)),
                  b(.sceneHeading, "EXT. GÅRD"), b(.character, "ANNA"), b(.dialogue, "Hej"),
                  b(.sceneHeading, "INT. VIND"), b(.action, "Mörkt.")]

    @Test func beatsAreTheHeadedScenes() {
        let beats = ScreenplayBeats.beats(in: script)
        #expect(beats.map(\.heading) == ["INT. KÖK", "EXT. GÅRD", "INT. VIND"])
        #expect(beats.map(\.blockIndex) == [1, 3, 6])
        #expect(beats[0].excerpt.count == 121 && beats[1].excerpt.isEmpty && beats[2].excerpt == "Mörkt.")
    }

    @Test func movingASceneKeepsTheTextBeforeTheFirstHeading() {
        let moved = ScreenplayBeats.moveScene(from: 2, to: 0, in: script)
        #expect(moved.map(\.text).prefix(4) == ["Förtext", "INT. VIND", "Mörkt.", "INT. KÖK"])
        #expect(moved.count == script.count)
        #expect(ScreenplayBeats.moveScene(from: 0, to: 5, in: script) == script)
        #expect(ScreenplayBeats.moveScene(from: 0, to: 2, in: script).last?.text == script[2].text)
    }

    @Test func aTrailingEmptyParagraphStaysAtTheEnd() {
        let withTail = script + [b(.action, "")]
        let moved = ScreenplayBeats.moveScene(from: 2, to: 0, in: withTail)
        #expect(moved.map(\.text).prefix(4) == ["Förtext", "INT. VIND", "Mörkt.", "INT. KÖK"])
        #expect(moved.last?.text == "" && moved.count == withTail.count)
        #expect(!moved.dropLast().contains { $0.text.isEmpty })
    }

    @Test(.swedish) func templatesBuildASkeletonAndPlaceScenes() throws {
        #expect(StructureTemplate.builtIn.count == 6)
        let five = try #require(StructureTemplate.builtIn.first { $0.id == "five-act" })
        let blocks = five.blocks
        #expect(blocks.count == 10 && blocks[0].text == "INT. AKT I: EXPOSITION - DAG" && blocks[1].element == .action)
        #expect(five.beat(forScene: 0, sceneCount: 10)?.label == "Akt I: Exposition")
        #expect(five.beat(forScene: 9, sceneCount: 10)?.label == "Akt V: Upplösning")
        #expect(five.beat(forScene: 0, sceneCount: 0) == nil)
    }

    @Test(.swedish) func customTemplatesPersist() throws {
        let defaults = try #require(UserDefaults(suiteName: "screenplay-structure-\(UUID().uuidString)"))
        let store = CustomStructureTemplates(defaults: defaults)
        #expect(store.add(name: "  ", author: "", beats: [StructureBeat(label: "A", description: "", percentage: 5)]) == nil)
        let t = try #require(store.add(name: "Min", author: "", beats: [StructureBeat(label: "Slut", description: "", percentage: 140),
                                                                     StructureBeat(label: " ", description: "", percentage: 3),
                                                                     StructureBeat(label: "Start", description: "d", percentage: 2)]))
        #expect(t.isCustom && t.author == "Egen" && t.beats.map(\.label) == ["Start", "Slut"] && t.beats.last?.percentage == 100)
        #expect(CustomStructureTemplates(defaults: defaults).all == [t])
        store.remove(t.id)
        #expect(store.all.isEmpty)
    }
}
