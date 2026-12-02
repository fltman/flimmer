import Foundation
import Testing
@testable import SparkKit

/// Block scriptname (app half, after videoproducer 32d6a6e): a library character, location or
/// prop has an optional name in the screenplay (`scriptName`, Namn i manuset), sent only to a
/// server that says it knows it (`server.libraryScriptName`; an older one refuses the field with
/// 400 `unknown_field`), and matched by the screenplay's cast before the name. Two entries with the
/// same name in the screenplay are never guessed between.

/// A library server with one character (Otávio, c) that records every write's body, and says
/// `libraryScriptName` in `GET /api/auth/me` unless it is `old`.
final class FakeScriptNameServer: @unchecked Sendable {
    let lock = NSLock()
    let old: Bool
    var scriptName: String?
    var bodies: [[String: Any]] = []
    var accountCalls = 0

    init(old: Bool = false, scriptName: String? = nil) { self.old = old; self.scriptName = scriptName }

    func written() -> [[String: Any]] { lock.withLock { bodies } }

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func row(_ id: String, _ name: String) -> [String: Any] {
            ["id": id, "projectId": "p", "name": name, "referenceAssetIds": [String](), "states": [Any](),
             "scriptName": scriptName.map { $0 as Any } ?? NSNull()]
        }
        func json(_ o: Any) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: ["data": o])) ?? Data(), as: UTF8.self) }
        switch (r.httpMethod ?? "GET", r.url?.path ?? "") {
        case ("GET", "/api/auth/me"):
            accountCalls += 1
            let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#
            return (200, old ? #"{"data":\#(user)}"# : #"{"data":\#(user),"server":{"libraryScriptName":true}}"#)
        case ("GET", "/api/projects/p/characters"):
            return (200, json([row("c", "Otávio \"O Cobra\" Valente")]))
        case ("GET", _):
            return (200, #"{"data":[]}"#)
        case ("PATCH", "/api/characters/c"):
            bodies.append(body)
            if old, body["scriptName"] != nil { return (400, #"{"error":"Unknown field","code":"unknown_field"}"#) }
            if let value = body["scriptName"] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                scriptName = trimmed.isEmpty ? nil : trimmed
            } else if body.keys.contains("scriptName") {
                scriptName = nil
            }
            return (200, json(row("c", "Otávio \"O Cobra\" Valente")))
        case ("POST", "/api/projects/p/characters"):
            bodies.append(body)
            if old, body["scriptName"] != nil { return (400, #"{"error":"Unknown field","code":"unknown_field"}"#) }
            return (201, json(["id": "c2", "projectId": "p", "name": body["name"] ?? "", "referenceAssetIds": [String](),
                               "scriptName": body["scriptName"] ?? NSNull()]))
        default:
            return (404, #"{"error":"not found"}"#)
        }
    }
}

@MainActor
@Suite(.swedish) struct LibraryScriptNameTests {
    func api(_ host: String, _ server: FakeScriptNameServer) -> APIClient {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    // MARK: The model

    @Test func decodesWithAndWithoutTheName() throws {
        let with = try JSONDecoder().decode(LibraryEntity.self, from: Data(#"{"id":"c","name":"Otávio","referenceAssetIds":[],"scriptName":"COBRA"}"#.utf8))
        #expect(with.scriptName == "COBRA" && with.screenplayName == "COBRA")
        let null = try JSONDecoder().decode(LibraryEntity.self, from: Data(#"{"id":"c","name":"Otávio","referenceAssetIds":[],"scriptName":null}"#.utf8))
        #expect(null.scriptName == nil && null.screenplayName == nil)
        // A server from before the field sends no key at all.
        let older = try JSONDecoder().decode(LibraryEntity.self, from: Data(#"{"id":"c","name":"Otávio","referenceAssetIds":[]}"#.utf8))
        #expect(older.scriptName == nil)
        #expect(LibraryEntity(id: "x", name: "X", scriptName: "  ").screenplayName == nil)
    }

    @Test func theServerSaysItKnowsTheField() throws {
        #expect(ServerInfo(libraryScriptName: true).libraryScriptName == true)
        #expect((try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"libraryScriptName":true}"#.utf8))).libraryScriptName == true)
        #expect((try JSONDecoder().decode(ServerInfo.self, from: Data(#"{}"#.utf8))).libraryScriptName == nil)
        #expect((try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"libraryScriptName":"yes"}"#.utf8))).libraryScriptName == nil)
    }

    @Test func aTypedNameIsOneTrimmedLine() {
        #expect(LibraryEntity.normalizedScriptName("  COBRA \n") == "COBRA")
        #expect(LibraryEntity.normalizedScriptName("SUPPER CLUB\t–\nROOFTOP") == "SUPPER CLUB – ROOFTOP")
        #expect(LibraryEntity.normalizedScriptName("   ") == "")
    }

    // MARK: Sending it

    @Test func setAndClearGoToAServerThatKnowsIt() async throws {
        let server = FakeScriptNameServer()
        let client = api("scriptname-new", server)
        let entity = LibraryEntity(id: "c", name: "Otávio \"O Cobra\" Valente")
        let set = try await client.updateEntity(entity, scriptName: " COBRA ")
        #expect(set.scriptName == "COBRA")
        #expect(server.written().last?["scriptName"] as? String == "COBRA")
        // Clearing sends the empty string (a nil would be left out of the body and change nothing).
        let cleared = try await client.updateEntity(set, scriptName: "")
        #expect(cleared.scriptName == nil)
        #expect(server.written().last?["scriptName"] as? String == "")
        // Without a scriptName the field is left out, so it is left as it is.
        _ = try await client.updateEntity(cleared, name: "Otávio")
        #expect(server.written().last?.keys.contains("scriptName") == false)
        // The yes is remembered: one question for all of it.
        #expect(server.lock.withLock { server.accountCalls } == 1)
        let created = try await client.createEntity(.character, projectId: "p", name: "Lúcia", description: nil, referenceAssetIds: [],
                                                    scriptName: "DAMA")
        #expect(created.scriptName == "DAMA" && server.written().last?["scriptName"] as? String == "DAMA")
    }

    @Test func neverSentToAServerWithoutTheFlag() async throws {
        let server = FakeScriptNameServer(old: true)
        let client = api("scriptname-old", server)
        let entity = LibraryEntity(id: "c", name: "Otávio \"O Cobra\" Valente")
        _ = try await client.updateEntity(entity, description: "Boss", scriptName: "COBRA")
        _ = try await client.updateEntity(entity, scriptName: "")
        _ = try await client.createEntity(.character, projectId: "p", name: "Lúcia", description: nil, referenceAssetIds: [], scriptName: "DAMA")
        let bodies = server.written()
        #expect(bodies.count == 3)
        #expect(bodies.allSatisfy { !$0.keys.contains("scriptName") }, "an older server refuses the field with 400 unknown_field")
        #expect(bodies.first?["description"] as? String == "Boss")
        // A no is asked again next time (the server may have been updated).
        #expect(server.lock.withLock { server.accountCalls } == 3)
    }

    @Test func theStoreOffersTheFieldOnlyWhenTheServerHasIt() async {
        let newer = LibraryStore(api: api("scriptname-store-new", FakeScriptNameServer(scriptName: "COBRA")), projectId: "p")
        await newer.load()
        #expect(newer.scriptNameSupported)
        #expect(newer.entities.first?.scriptName == "COBRA")
        let older = LibraryStore(api: api("scriptname-store-old", FakeScriptNameServer(old: true)), projectId: "p")
        await older.load()
        #expect(!older.scriptNameSupported)
        #expect(older.entities.first?.scriptName == nil)
    }

    @Test func settingTheNameIsOneStepThatUndoes() async throws {
        let server = FakeScriptNameServer()
        let store = LibraryStore(api: api("scriptname-undo", server), projectId: "p")
        await store.load()
        let editor = LibraryEditor(store: store, history: EditHistory(queue: EditQueue()))
        let m = UndoManager(); m.groupsByEvent = false
        #expect(await editor.update("c", name: nil, description: nil, scriptName: "COBRA", undoManager: m))
        #expect(store.entities.first?.scriptName == "COBRA")
        #expect(m.undoActionName == "Ändra ”Otávio \"O Cobra\" Valente”")
        m.undo(); await editor.history.idle()
        // ⌘Z clears it again: the empty string, since there was none before.
        #expect(server.written().last?["scriptName"] as? String == "")
        #expect(store.entities.first?.scriptName == nil)
    }
}

// MARK: - Matching the screenplay

private func h(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .sceneHeading, text: t) }
private func a(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .action, text: t) }
private func c(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .character, text: t) }
private func d(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .dialogue, text: t) }

private let otavio = LibraryEntity(id: "c-otavio", name: "Otávio \"O Cobra\" Valente", scriptName: "COBRA", kind: .character)
private let lucia = LibraryEntity(id: "c-lucia", name: "Lúcia Varela", scriptName: "DAMA", kind: .character)
private let rooftop = LibraryEntity(id: "l-roof", name: "The Supper Club, the roof", scriptName: "SUPPER CLUB – ROOFTOP", kind: .location)

private let blood: [ScreenplayBlock] = [
    h("INT. SUPPER CLUB – ROOFTOP - NIGHT"),
    a("COBRA lights a cigar. DAMA watches him."),
    c("COBRA"), d("You came."),
    c("DAMA (V.O.)"), d("I always do."),
    h("EXT. HARBOUR - DAWN"),
    a("Lúcia walks alone."),
    c("COBRA (CONT'D)"), d("Wait."),
]

@Suite struct ScreenplayScriptNameMatchTests {
    @Test func theCueResolvesToTheEntryByItsNameInTheScreenplay() {
        let index = ScreenplayCast.NameIndex([otavio, lucia])
        #expect(index.match("COBRA")?.id == "c-otavio")
        #expect(index.resolve("COBRA") == .entity(otavio))
        // The full name still matches, and no nickname is guessed from the quotes.
        #expect(index.match(ScreenplayCast.key(otavio.name))?.id == "c-otavio")
        #expect(index.match("O COBRA") == nil)
        // Lúcia's first name is still hers; DAMA is too.
        #expect(index.match("LÚCIA")?.id == "c-lucia" && index.match("DAMA")?.id == "c-lucia")
    }

    @Test func aSharedNameInTheScreenplayIsNeverGuessed() {
        let twinA = LibraryEntity(id: "c-a", name: "Ana Souza", scriptName: "TWIN", kind: .character)
        let twinB = LibraryEntity(id: "c-b", name: "Bia Souza", scriptName: "twin", kind: .character)
        // Even an entry called TWIN loses to the names in the screenplay: it is shared, so no one.
        let named = LibraryEntity(id: "c-t", name: "Twin", kind: .character)
        let index = ScreenplayCast.NameIndex([twinA, twinB, named])
        guard case .shared(let list)? = index.resolve("TWIN") else { Issue.record("not shared"); return }
        #expect(Set(list.map(\.id)) == ["c-a", "c-b"])
        #expect(index.match("TWIN") == nil)
        #expect(index.sharedBy("TWIN") == ["Ana Souza", "Bia Souza"])
        #expect(index.scriptNameAlias(for: twinA) == nil)
    }

    @Test func withoutNamesInTheScreenplayTheOldRulesHold() {
        let anna = LibraryEntity(id: "c-anna", name: "Anna Berg", kind: .character)
        let erik = LibraryEntity(id: "c-erik", name: "Erik", kind: .character)
        let index = ScreenplayCast.NameIndex([anna, erik])
        #expect(index.match("ANNA BERG")?.id == "c-anna")
        #expect(index.match("ANNA")?.id == "c-anna", "a unique first name")
        #expect(index.match("ERIK")?.id == "c-erik")
        #expect(index.match("COBRA") == nil)
        #expect(index.sharedBy("ANNA").isEmpty)
    }

    @Test func aFirstNameThatIsSomeonesNameInTheScreenplayIsTheirs() {
        let anna = LibraryEntity(id: "c-anna", name: "Anna Berg", kind: .character)
        let other = LibraryEntity(id: "c-x", name: "Maria Lind", scriptName: "ANNA", kind: .character)
        let index = ScreenplayCast.NameIndex([anna, other])
        #expect(index.match("ANNA")?.id == "c-x")
        #expect(index.firstNameAlias(for: anna) == nil)
    }

    @Test func theCastShowsTheLibraryNameWithTheCue() throws {
        let cast = ScreenplayCast(blocks: blood, library: [otavio, lucia, rooftop])
        // One Otávio, with COBRA under him: no separate COBRA "not in the library".
        #expect(!cast.characters.contains { $0.key == "COBRA" })
        let o = try #require(cast.characters.first { $0.libraryId == "c-otavio" })
        #expect(o.name == otavio.name && o.scriptName == "COBRA")
        #expect(o.appearance(in: 0) == .init(speeches: 1, mentions: 1))
        #expect(o.appearance(in: 1) == .init(speeches: 1, mentions: 0))
        let l = try #require(cast.characters.first { $0.libraryId == "c-lucia" })
        #expect(l.scriptName == "DAMA")
        #expect(l.appearance(in: 0) == .init(speeches: 1, mentions: 1))
        #expect(l.appearance(in: 1) == .init(speeches: 0, mentions: 1))
        #expect(cast.characters.allSatisfy { $0.libraryId != nil })
        // The heading's place is the library location by its name in the screenplay.
        #expect(cast.locations.first?.libraryId == "l-roof" && cast.locations.first?.scriptName == "SUPPER CLUB – ROOFTOP")
    }

    @Test func theCastShowsASharedNameAsItsOwnWithBothNamed() throws {
        let twin = LibraryEntity(id: "c-y", name: "Yara Valente", scriptName: "COBRA", kind: .character)
        let cast = ScreenplayCast(blocks: blood, library: [otavio, twin, lucia])
        let cobra = try #require(cast.characters.first { $0.key == "COBRA" })
        #expect(cobra.libraryId == nil)
        #expect(cobra.sharedBy == ["Otávio \"O Cobra\" Valente", "Yara Valente"])
        #expect(cobra.speeches == 2 && cobra.appearance(in: 0)?.mentions == 1)
        #expect(!cast.characters.contains { $0.libraryId == "c-otavio" || $0.libraryId == "c-y" })
    }

    @Test func aNameLikeTheNameShowsNothingExtra() {
        let erik = LibraryEntity(id: "c-erik", name: "Erik", scriptName: "ERIK", kind: .character)
        let cast = ScreenplayCast(blocks: [h("INT. RUM - DAG"), c("ERIK"), d("Hej.")], library: [erik])
        #expect(cast.characters.first?.libraryId == "c-erik" && cast.characters.first?.scriptName == nil)
    }

    @Test func propsAreFoundByTheirNameInTheScreenplayToo() {
        let gun = LibraryEntity(id: "p-gun", name: "Colt revolver", scriptName: "COLT", kind: .prop)
        let cast = ScreenplayCast(blocks: [h("INT. RUM - NATT"), a("He lifts the COLT.")], library: [gun])
        #expect(cast.props.first?.libraryId == "p-gun" && cast.props.first?.mentions == 1 && cast.props.first?.scriptName == "COLT")
    }

    @Test func theMapHasOneNodeWithTheCueUnderTheName() throws {
        let cast = ScreenplayCast(blocks: blood, library: [otavio, lucia])
        var graph = ScreenplayEntityGraph(cast: cast, kinds: [.character])
        #expect(graph.node("character:COBRA") == nil)
        let node = try #require(graph.nodes.first { $0.libraryId == "c-otavio" })
        #expect(node.name == otavio.name && node.scriptName == "COBRA" && node.sharedBy.isEmpty)
        #expect(graph.edges.count == 1)
        // The Dramaturg's analysis names him by his cue: the same node, no new one.
        let json = #"{"characters":["COBRA","DAMA"],"relationships":[{"from":"COBRA","to":"DAMA","type":"Rival","description":""}]}"#
        graph.apply(try APIClient.decoder.decode(RelationshipAnalysis.self, from: Data(json.utf8)), library: [otavio, lucia])
        #expect(graph.nodes.count == 2)
        #expect(graph.edges.first?.relation?.type == "rival")
    }

    @Test func theMapShowsASharedNameHonestly() throws {
        let twin = LibraryEntity(id: "c-y", name: "Yara Valente", scriptName: "COBRA", kind: .character)
        let graph = ScreenplayEntityGraph(cast: ScreenplayCast(blocks: blood, library: [otavio, twin, lucia]), kinds: [.character])
        let node = try #require(graph.node("character:COBRA"))
        #expect(node.libraryId == nil && node.sharedBy == ["Otávio \"O Cobra\" Valente", "Yara Valente"])
    }

    // MARK: Name suggestions

    @Test func suggestionsOfferTheNameInTheScreenplayAndSayWhose() {
        let server = ScreenplayAutocompleteData(characters: ["Otávio \"O Cobra\" Valente", "Lúcia Varela"], locations: ["The Supper Club, the roof"])
        let data = server.merging(library: [otavio, lucia, rooftop])
        #expect(data.characters.prefix(2) == ["COBRA", "DAMA"])
        #expect(ScreenplayAutocomplete.suggestions(for: "CO", element: .character, data: data) == ["COBRA"])
        #expect(ScreenplayAutocomplete.libraryNames(for: "COBRA (V.O.)", element: .character, data: data) == [otavio.name])
        #expect(ScreenplayAutocomplete.suggestions(for: "INT. SUP", element: .sceneHeading, data: data) == ["INT. SUPPER CLUB – ROOFTOP"])
        #expect(ScreenplayAutocomplete.libraryNames(for: "INT. SUPPER CLUB – ROOFTOP", element: .sceneHeading, data: data) == [rooftop.name])
        #expect(ScreenplayAutocomplete.libraryNames(for: "LÚCIA VARELA", element: .character, data: data).isEmpty)
        // The script's own names keep the hints.
        let typed = data.merging(scriptNames: [c("MAJA")])
        #expect(typed.characters.contains("MAJA") && typed.libraryNames == data.libraryNames)
    }

    @Test func aSharedNameIsOfferedOnceWithBothNamed() {
        let twin = LibraryEntity(id: "c-y", name: "Yara Valente", scriptName: "Cobra", kind: .character)
        let data = ScreenplayAutocompleteData().merging(library: [otavio, twin])
        #expect(data.characters == ["COBRA"])
        #expect(ScreenplayAutocomplete.libraryNames(for: "COBRA", element: .character, data: data) == [otavio.name, "Yara Valente"])
    }
}
