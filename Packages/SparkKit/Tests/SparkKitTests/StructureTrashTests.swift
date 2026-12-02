import Foundation
import Testing
@testable import SparkKit

private func stubAPI(_ host: String, _ handler: @escaping StubProtocol.Handler) -> APIClient {
    StubProtocol.setHandler(handler, host: host)
    return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                     session: StubProtocol.session)
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: Data(json.utf8))
}

/// A server with a project, its trash and the routes that fill and empty it. In memory.
///
///     Ett (st1): Hamnen (sc1: Båten sh1, Kajen sh2), Taket (sc2: Utsikten sh3)
///     Två (st2): Källaren (sc3)
private final class FakeTrashServer: @unchecked Sendable {
    enum Kind { case current, noField, old }
    private let lock = NSLock()
    private let kind: Kind
    private var trashedStories: [String] = []
    private var trashedScenes: [String: String?] = [:]   // scene -> the story it went with (nil: on its own)
    private var trashedShots: [String: String?] = [:]    // shot -> the scene or story it went with
    private var log: [String] = []
    private var readLog: [String] = []
    /// The GET requests, in order.
    var reads: [String] { lock.lock(); defer { lock.unlock() }; return readLog }
    /// When set, every request fails as if the server were gone.
    var unreachable = false

    static let stories: [(id: String, name: String, scenes: [(id: String, name: String, shots: [(id: String, name: String)])])] = [
        ("st1", "Ett", [("sc1", "Hamnen", [("sh1", "Båten"), ("sh2", "Kajen")]), ("sc2", "Taket", [("sh3", "Utsikten")])]),
        ("st2", "Två", [("sc3", "Källaren", [])]),
    ]

    init(_ kind: Kind = .current) { self.kind = kind }

    /// The requests that change something, in order.
    var changes: [String] { lock.lock(); defer { lock.unlock() }; return log }

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let method = r.httpMethod ?? "", path = r.url?.path ?? ""
        if method == "GET" { readLog.append("GET \(path)") }
        if unreachable { return (503, #"{"error":"Service unavailable"}"#) }
        func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) }
        func data(_ o: Any) -> (Int, String) { (200, json(["data": o])) }
        let parts = path.split(separator: "/").map(String.init)   // api, <table>, <id>, …
        switch (method, path) {
        case ("GET", "/api/auth/me"):
            var body: [String: Any] = ["data": ["id": "u1", "email": "a@b.test", "name": "A"]]
            if kind == .current { body["server"] = ["autoAnalyze": false, "structureTrash": true] }
            if kind == .noField { body["server"] = ["autoAnalyze": false] }
            return (200, json(body))
        case ("GET", "/api/projects/p1"):
            let stories = Self.stories.filter { !trashedStories.contains($0.id) }.enumerated().map { i, story in
                ["id": story.id, "projectId": "p1", "name": story.name, "sortOrder": i,
                 "scenes": story.scenes.filter { trashedScenes[$0.id] == nil }.enumerated().map { j, scene in
                     ["id": scene.id, "storyId": story.id, "name": scene.name, "sortOrder": j] }] as [String: Any]
            }
            return data(["id": "p1", "workspaceId": "w", "name": "P", "myRole": "owner", "stories": stories])
        case ("GET", "/api/projects/p1/trash"):
            // A server from before the trash has no such route: its policy answers "Not found".
            guard kind != .old else { return (404, #"{"error":"Not found"}"#) }
            let at = "2026-11-16T09:00:00.000Z"
            return data([
                "stories": trashedStories.map { id in ["id": id, "name": Self.stories.first { $0.id == id }!.name, "deletedAt": at, "sceneCount": 0, "shotCount": 0] },
                "scenes": trashedScenes.filter { $0.value == nil }.keys.sorted().map { id in
                    let story = Self.stories.first { $0.scenes.contains { $0.id == id } }!
                    return ["id": id, "name": story.scenes.first { $0.id == id }!.name, "storyId": story.id, "storyName": story.name,
                            "storyInTrash": trashedStories.contains(story.id), "deletedAt": at, "shotCount": 0] as [String: Any]
                },
                "shots": trashedShots.filter { $0.value == nil }.keys.sorted().map { id in
                    let scene = Self.stories.flatMap(\.scenes).first { $0.shots.contains { $0.id == id } }!
                    return ["id": id, "name": scene.shots.first { $0.id == id }!.name, "sceneId": scene.id, "sceneName": scene.name,
                            "sceneInTrash": trashedScenes[scene.id] != nil, "deletedAt": at] as [String: Any]
                },
            ])
        case ("GET", _) where parts.count == 3 && parts[1] == "scenes":
            let scene = Self.stories.flatMap(\.scenes).first { $0.id == parts[2] }
            guard let scene, trashedScenes[scene.id] == nil else { return (404, #"{"error":"Scene not found"}"#) }
            let shots = scene.shots.filter { trashedShots[$0.id] == nil }.enumerated().map { i, shot in
                ["id": shot.id, "sceneId": scene.id, "name": shot.name, "status": "none", "sortOrder": i] as [String: Any]
            }
            return data(["id": scene.id, "shots": shots])
        case ("DELETE", _) where parts.count == 3:
            log.append("\(method) \(path)")
            let id = parts[2]
            switch parts[1] {
            case "stories":
                guard let story = Self.stories.first(where: { $0.id == id }), !trashedStories.contains(id) else { return (404, #"{"error":"Story not found"}"#) }
                let active = story.scenes.filter { trashedScenes[$0.id] == nil }
                // Before the trash: a story with scenes is refused, an empty one is deleted for good.
                if kind == .old, !active.isEmpty { return (400, #"{"error":"Cannot delete story with scenes. Delete or move scenes first."}"#) }
                trashedStories.append(id)
                for scene in active {
                    trashedScenes[scene.id] = .some(id)
                    for shot in scene.shots where trashedShots[shot.id] == nil { trashedShots[shot.id] = .some(id) }
                }
            case "scenes":
                guard let scene = Self.stories.flatMap(\.scenes).first(where: { $0.id == id }), trashedScenes[id] == nil else { return (404, #"{"error":"Scene not found"}"#) }
                trashedScenes[id] = .some(nil)
                for shot in scene.shots where trashedShots[shot.id] == nil { trashedShots[shot.id] = .some(id) }
            case "shots":
                guard trashedShots[id] == nil else { return (404, #"{"error":"Shot not found"}"#) }
                trashedShots[id] = .some(nil)
            default: return (404, #"{"error":"Not found"}"#)
            }
            return data(["success": true])
        case ("POST", _) where parts.count == 4 && parts[3] == "restore":
            log.append("\(method) \(path)")
            guard kind != .old || parts[1] == "shots" else { return (404, #"{"error":"Not found"}"#) }
            let id = parts[2]
            switch parts[1] {
            case "stories":
                guard trashedStories.contains(id) else { return (404, #"{"error":"Story not found in the trash"}"#) }
                trashedStories.removeAll { $0 == id }
                for (scene, with) in trashedScenes where with == id { trashedScenes[scene] = nil }
                for (shot, with) in trashedShots where with == id { trashedShots[shot] = nil }
                return data(["id": id])
            case "scenes":
                guard let with = trashedScenes[id], with == nil else { return (404, #"{"error":"Scene not found in the trash"}"#) }
                let story = Self.stories.first { $0.scenes.contains { $0.id == id } }!
                if trashedStories.contains(story.id) {
                    return (409, json(["error": "The scene's story is in the trash: restore the story first", "code": "story_in_trash", "storyId": story.id]))
                }
                trashedScenes[id] = nil
                for (shot, with) in trashedShots where with == id { trashedShots[shot] = nil }
                return data(["id": id])
            case "shots":
                guard let with = trashedShots[id], with == nil else { return (404, #"{"error":"Shot not found"}"#) }
                let scene = Self.stories.flatMap(\.scenes).first { $0.shots.contains { $0.id == id } }!
                if trashedScenes[scene.id] != nil {
                    return (409, json(["error": "The shot's scene is in the trash: restore the scene, and the shot comes back with it", "code": "scene_in_trash", "sceneId": scene.id]))
                }
                trashedShots[id] = nil
                return data(["id": id, "sceneId": scene.id, "name": scene.shots.first { $0.id == id }!.name, "status": "none", "sortOrder": 0])
            default: return (404, #"{"error":"Not found"}"#)
            }
        default:
            return (404, #"{"error":"Not found"}"#)
        }
    }
}

// MARK: - What the confirmation says

@Suite struct StructureDeleteConfirmationTests {
    private typealias C = StructureDeleteConfirmation

    @Test(.swedish) func withTheTrashItSaysWhatGoesThereAndThatItComesBack() {
        #expect(C.message(.story(scenes: 2, shots: 5), trash: .available)
                == "Storyn, 2 scener och 5 shots läggs i projektets papperskorg. Du kan återställa storyn därifrån, med allt som följde med.")
        #expect(C.message(.story(scenes: 1, shots: 1), trash: .available)
                == "Storyn, 1 scen och 1 shot läggs i projektets papperskorg. Du kan återställa storyn därifrån, med allt som följde med.")
        #expect(C.message(.story(scenes: 3, shots: 0), trash: .available)
                == "Storyn och 3 scener läggs i projektets papperskorg. Du kan återställa storyn därifrån, med allt som följde med.")
        #expect(C.message(.story(scenes: 0, shots: 0), trash: .available) == "Storyn läggs i projektets papperskorg. Du kan återställa den därifrån.")
        #expect(C.message(.scene(shots: 3), trash: .available)
                == "Scenen och 3 shots läggs i projektets papperskorg. Du kan återställa scenen därifrån, med allt som följde med.")
        #expect(C.message(.scene(shots: 1), trash: .available)
                == "Scenen och 1 shot läggs i projektets papperskorg. Du kan återställa scenen därifrån, med allt som följde med.")
        #expect(C.message(.scene(shots: 0), trash: .available) == "Scenen läggs i projektets papperskorg. Du kan återställa den därifrån.")
        #expect(C.actionTitle(trash: .available) == "Lägg i papperskorgen")
    }

    @Test(.swedish) func aCountThatHasNotBeenReadIsNeverGivenAsANumber() {
        // The shots of a scene are read after the structure: until then no number is claimed, and not zero.
        #expect(C.message(.scene(shots: nil), trash: .available)
                == "Scenen och dess shots läggs i projektets papperskorg. Du kan återställa scenen därifrån, med allt som följde med.")
        #expect(C.message(.story(scenes: 2, shots: nil), trash: .available)
                == "Storyn, 2 scener och deras shots läggs i projektets papperskorg. Du kan återställa storyn därifrån, med allt som följde med.")
        #expect(C.message(.story(scenes: 1, shots: nil), trash: .available)
                == "Storyn, 1 scen och dess shots läggs i projektets papperskorg. Du kan återställa storyn därifrån, med allt som följde med.")
        #expect(C.message(.story(scenes: 0, shots: nil), trash: .available) == "Storyn läggs i projektets papperskorg. Du kan återställa den därifrån.")
        #expect(C.message(.scene(shots: nil), trash: .missing)
                == "Scenen och dess shots raderas för gott, med sina takes. Servern har ingen papperskorg för stories och scener. Det går inte att ångra.")
    }

    @Test(.swedish) func withoutTheTrashItSaysForGoodAndOnlyAnEmptyStoryIsOffered() {
        #expect(C.message(.scene(shots: 3), trash: .missing)
                == "Scenen och 3 shots raderas för gott, med sina takes. Servern har ingen papperskorg för stories och scener. Det går inte att ångra.")
        #expect(C.message(.scene(shots: 1), trash: .missing)
                == "Scenen och 1 shot raderas för gott, med sina takes. Servern har ingen papperskorg för stories och scener. Det går inte att ångra.")
        #expect(C.message(.scene(shots: 0), trash: .missing)
                == "Scenen raderas för gott. Servern har ingen papperskorg för stories och scener. Det går inte att ångra.")
        #expect(C.message(.story(scenes: 0, shots: 0), trash: .missing)
                == "Storyn raderas för gott. Servern har ingen papperskorg för stories och scener. Det går inte att ångra.")
        // The old restriction: that server refuses a story with scenes, so it is not offered.
        #expect(C.message(.story(scenes: 1, shots: 0), trash: .missing) == nil)
        #expect(C.message(.story(scenes: 2, shots: 5), trash: .missing) == nil)
        #expect(C.refusal(.story(scenes: 2, shots: 5), trash: .missing)
                == "Servern har ingen papperskorg för stories och scener, och tar bara bort en tom story. Ta bort storyns scener först, eller uppdatera servern.")
        #expect(C.actionTitle(trash: .missing) == "Radera för gott")
    }

    @Test(.swedish) func whileTheServerHasNotAnsweredNothingIsPromisedEitherWay() {
        for target in [C.Target.story(scenes: 2, shots: 5), .story(scenes: 0, shots: 0), .scene(shots: 3), .scene(shots: 0)] {
            #expect(C.message(target, trash: .unknown) == nil)
            #expect(C.refusal(target, trash: .unknown)
                    == "Servern svarar inte just nu, så det går inte att se om det som raderas kan återställas. Försök igen.")
        }
        #expect(C.refusal(.scene(shots: 3), trash: .available) == nil && C.refusal(.scene(shots: 3), trash: .missing) == nil)
    }

    @Test(.swedish) func noTextEverPromisesBoth() {
        // The trash and "för gott" are never in the same message, whatever the counts.
        for trash in [ProjectStore.StructureTrashSupport.available, .missing] {
            for scenes in 0...3 {
                for shots in [nil, 0, 1, 2] as [Int?] {
                    for target in [C.Target.story(scenes: scenes, shots: shots), .scene(shots: shots)] {
                        guard let text = C.message(target, trash: trash) else { continue }
                        #expect(text.contains("läggs i projektets papperskorg") == (trash == .available), "\(text)")
                        #expect(text.contains("för gott") == (trash == .missing), "\(text)")
                        #expect(text.contains("Det går inte att ångra") == (trash == .missing), "\(text)")
                        #expect(!text.contains("0 "), "a count of zero is left out: \(text)")
                    }
                }
            }
        }
    }
}

// MARK: - Whether the server has the trash

@MainActor
@Suite struct StructureTrashSupportTests {
    @Test func theServerSaysItInItsAnswerAboutItself() throws {
        #expect(try decode(SignedInAccount.self, #"{"data":{"id":"u","email":"a@b.test","name":"A"},"server":{"autoAnalyze":false,"structureTrash":true}}"#).server
                == ServerInfo(autoAnalyze: false, structureTrash: true))
        // An older server lacks the field; anything but a boolean counts as not said.
        #expect(try decode(SignedInAccount.self, #"{"data":{"id":"u","email":"a@b.test","name":"A"},"server":{"autoAnalyze":true}}"#).server?.structureTrash == nil)
        #expect(try decode(SignedInAccount.self, #"{"data":{"id":"u","email":"a@b.test","name":"A"},"server":{"structureTrash":"yes"}}"#).server?.structureTrash == nil)
        #expect(try decode(SignedInAccount.self, #"{"data":{"id":"u","email":"a@b.test","name":"A"}}"#).server == nil)
    }

    @Test func aServerThatSaysSoHasTheTrashAndAnyStoryCanBeDeleted() async {
        let server = FakeTrashServer(.current)
        let store = ProjectStore(api: stubAPI("trash-support-current") { server.handle($0) }, projectId: "p1")
        await store.load()
        // Until the server has answered, only an empty story (the old rule), and neither is empty.
        #expect(store.structureTrash == .unknown)
        #expect(!store.canDeleteStory("st1") && !store.canDeleteStory("st2"))
        #expect(await store.checkStructureTrash() == .available)
        #expect(store.canDeleteStory("st1") && store.canDeleteStory("st2") && !store.canDeleteStory("nope"))
        #expect(store.contents(ofStory: "st1") == (2, 3))
        #expect(store.contents(ofStory: "st2") == (1, 0))
        #expect(store.shotCount(inScene: "sc1") == 2 && store.shotCount(inScene: "never-read") == nil)
    }

    @Test func aServerWithTheTrashButWithoutTheFieldIsAskedForTheTrashItself() async {
        // The server that got the trash before it learned to say so.
        let server = FakeTrashServer(.noField)
        let store = ProjectStore(api: stubAPI("trash-support-nofield") { server.handle($0) }, projectId: "p1")
        #expect(await store.checkStructureTrash() == .available)
    }

    @Test(.swedish) func aServerFromBeforeTheTrashHasNoneAndOnlyAnEmptyStoryCanBeDeleted() async {
        let server = FakeTrashServer(.old)
        let store = ProjectStore(api: stubAPI("trash-support-old") { server.handle($0) }, projectId: "p1")
        await store.load()
        #expect(await store.checkStructureTrash() == .missing)
        #expect(!store.canDeleteStory("st1"))
        #expect(!(await store.deleteStory("st1")), "not even asked for")
        #expect(store.lastError == "Storyn har scener. Radera scenerna först.")
        #expect(server.changes.isEmpty)
    }

    @Test func noAnswerLeavesItUnknownAndTheNextQuestionAsksAgain() async {
        let server = FakeTrashServer(.current)
        server.unreachable = true
        let store = ProjectStore(api: stubAPI("trash-support-gone") { server.handle($0) }, projectId: "p1")
        #expect(await store.checkStructureTrash() == .unknown)
        server.unreachable = false
        #expect(await store.checkStructureTrash() == .available)
    }
}

// MARK: - Delete and restore as undo steps

@MainActor
@Suite struct StructureTrashEditorTests {
    private func manager() -> UndoManager {
        let m = UndoManager()
        m.groupsByEvent = false
        return m
    }

    private func setUp(_ host: String, _ kind: FakeTrashServer.Kind = .current) async -> (FakeTrashServer, ProjectStore, StructureTrashEditor, EditRef<Int>) {
        let server = FakeTrashServer(kind)
        let store = ProjectStore(api: stubAPI(host) { server.handle($0) }, projectId: "p1")
        await store.load()
        let editor = StructureTrashEditor(store: store)
        let changes = EditRef(0)
        editor.onChange = { changes.value += 1 }
        return (server, store, editor, changes)
    }

    private func names(_ store: ProjectStore) -> [String] { store.stories.map { "\($0.name): \($0.sortedScenes.map(\.name).joined(separator: ", "))" } }

    @Test(.swedish) func deletingAStoryWithScenesIsOneStepAndUndoRestoresItWhole() async {
        let (server, store, editor, changes) = await setUp("trash-editor-story")
        let m = manager()
        store.selectedSceneId = "sc2"
        #expect(await editor.delete(.story("st1"), undoManager: m))
        #expect(names(store) == ["Två: Källaren"])
        #expect(store.selectedSceneId == "sc3", "the selection moves to a scene that is still there")
        #expect(store.shots(in: "sc1").isEmpty)
        #expect(m.canUndo && m.undoActionName == "Radera story")

        m.undo()
        await editor.history.idle()
        #expect(names(store) == ["Ett: Hamnen, Taket", "Två: Källaren"])
        #expect(store.shots(in: "sc1").map(\.name) == ["Båten", "Kajen"] && store.shots(in: "sc2").map(\.name) == ["Utsikten"])
        #expect(store.selectedSceneId == "sc2", "and comes back with the undo")
        #expect(m.canRedo && !m.canUndo)

        m.redo()
        await editor.history.idle()
        #expect(names(store) == ["Två: Källaren"])
        #expect(server.changes == ["DELETE /api/stories/st1", "POST /api/stories/st1/restore", "DELETE /api/stories/st1"])
        #expect(changes.value == 3, "the timeline's audio is read again after each")
    }

    @Test(.swedish) func deletingASceneIsOneStepAndUndoRestoresItWithItsShots() async {
        let (server, store, editor, _) = await setUp("trash-editor-scene")
        let m = manager()
        #expect(await editor.delete(.scene("sc1"), undoManager: m))
        #expect(names(store) == ["Ett: Taket", "Två: Källaren"])
        #expect(m.undoActionName == "Radera scen")
        m.undo()
        await editor.history.idle()
        #expect(names(store) == ["Ett: Hamnen, Taket", "Två: Källaren"])
        #expect(store.shots(in: "sc1").map(\.name) == ["Båten", "Kajen"])
        #expect(server.changes == ["DELETE /api/scenes/sc1", "POST /api/scenes/sc1/restore"])
    }

    @Test func onAServerWithoutTheTrashADeleteLeavesNoStepBecauseItCannotBeUndone() async {
        let (server, store, editor, _) = await setUp("trash-editor-old", .old)
        let m = manager()
        #expect(await editor.delete(.scene("sc3"), undoManager: m))
        #expect(names(store) == ["Ett: Hamnen, Taket", "Två: "])
        #expect(!m.canUndo, "there is nothing that could bring it back")
        // The story is empty now: that server takes it, for good.
        #expect(await editor.delete(.story("st2"), undoManager: m))
        #expect(!m.canUndo)
        // And a story with scenes is refused before the server is asked.
        #expect(!(await editor.delete(.story("st1"), undoManager: m)))
        #expect(server.changes == ["DELETE /api/scenes/sc3", "DELETE /api/stories/st2"])
    }

    @Test func aRefusedDeleteLeavesNoStep() async {
        let (_, _, editor, changes) = await setUp("trash-editor-refused")
        let m = manager()
        #expect(!(await editor.delete(.scene("no-such-scene"), undoManager: m)))
        #expect(!m.canUndo && changes.value == 0)
    }

    @Test(.swedish) func aRestoreIsOneStepAndUndoPutsItBackInTheTrash() async throws {
        let (server, store, editor, _) = await setUp("trash-editor-restore")
        _ = await store.deleteScene("sc2")
        let m = manager()
        try await editor.restore(.scene("sc2"), undoManager: m)
        #expect(names(store) == ["Ett: Hamnen, Taket", "Två: Källaren"])
        #expect(m.undoActionName == "Återställ scen")
        #expect(editor.notice == nil, "the user's own restore needs no notice")
        m.undo()
        await editor.history.idle()
        #expect(names(store) == ["Ett: Hamnen", "Två: Källaren"])
        m.redo()
        await editor.history.idle()
        #expect(names(store) == ["Ett: Hamnen, Taket", "Två: Källaren"])
        #expect(server.changes == ["DELETE /api/scenes/sc2", "POST /api/scenes/sc2/restore", "DELETE /api/scenes/sc2", "POST /api/scenes/sc2/restore"])
    }

    @Test func aRefusedRestoreThrowsTheServersAnswerAndLeavesNoStep() async {
        let (_, store, editor, _) = await setUp("trash-editor-refusal")
        let m = manager()
        await #expect(throws: APIError.server(status: 404, message: "Story not found in the trash")) {
            try await editor.restore(.story("st1"), undoManager: m)
        }
        // A scene deleted on its own, then its story: the scene cannot come back first.
        _ = await store.deleteScene("sc1")
        await store.checkStructureTrash()
        _ = await store.deleteStory("st1")
        await #expect(throws: APIError.server(status: 409, message: "The scene's story is in the trash: restore the story first",
                                                 answer: ServerAnswer(code: "story_in_trash"))) {
            try await editor.restore(.scene("sc1"), undoManager: m)
        }
        #expect(!m.canUndo)
    }

    @Test(.swedish) func whatASiblingAskedForSaysWhoAsked() async throws {
        let (_, store, editor, _) = await setUp("trash-editor-sibling")
        await store.checkStructureTrash()
        _ = await store.deleteStory("st2")
        let m = manager()
        try await editor.restore(.story("st2"), undoManager: m)
        // The editor itself says nothing about who asked: every change a sibling asks for is
        // shown by the agent API's one notice (`SiblingRequestNoticeTests`).
        #expect(editor.notice == nil)
        #expect(SiblingRequestText.describe("stories.restore", name: "Två") == "Storyn ”Två” återställdes ur papperskorgen.")
        #expect(m.undoActionName == "Återställ story", "the undo step keeps its name, whoever asked")

        #expect(StructureTrashEditor.requestedBy("glimmer") == L("siblingRequest.requestedBy", "Glimmer"))
        #expect(StructureTrashEditor.requestedBy("Jammer") == L("siblingRequest.requestedBy", "Jämmer"))
        #expect(StructureTrashEditor.requestedBy("klimmer") == L("siblingRequest.requestedBy", "klimmer"), "an app this version does not know, by its own slug")
        // A header is the caller's own word: it is shown short and plain.
        #expect(StructureTrashEditor.requestedBy("<b>x</b>\n" + String(repeating: "a", count: 100)).count == L("siblingRequest.requestedBy", "").count + 40)
        #expect(StructureTrashEditor.requestedBy("  ") == L("siblingRequest.requestedBy", L("siblingRequest.anotherApp")))
        #expect(StructureTrashEditor.restoredText(.scene("x"), name: nil) == "Scenen återställdes ur papperskorgen.")
        #expect(StructureTrashEditor.restoredText(.shot("x"), name: "1A") == "Shoten ”1A” återställdes ur papperskorgen.")
        #expect(StructureTrashEditor.stepName(.shot("x"), restoring: false) == "Radera shot")
    }
}

// MARK: - Someone else puts the open scene in the trash

@MainActor
@Suite struct StructureTrashedElsewhereTests {
    private func setUp(_ host: String) async -> (FakeTrashServer, ProjectStore, ProjectStore, StructureTrashEditor) {
        let server = FakeTrashServer(.current)
        let mine = ProjectStore(api: stubAPI(host) { server.handle($0) }, projectId: "p1")
        let theirs = ProjectStore(api: stubAPI("\(host)-other") { server.handle($0) }, projectId: "p1")
        await mine.load()
        await theirs.load()
        await theirs.checkStructureTrash()
        return (server, mine, theirs, StructureTrashEditor(store: mine))
    }

    private func trashed(_ kind: StructureTrashChange.Kind, _ id: String, scenes: [String], by name: String = "Anna") -> ServerEvent {
        .structureTrash(StructureTrashChange(projectId: "p1", kind: kind, id: id, name: "x", sceneIds: scenes, byUserId: "u2", byName: name))
    }

    @Test(.swedish) func theEventsAreReadFromTheSocket() {
        let frame = Data(#"{"type":"structure:trashed","payload":{"projectId":"p1","kind":"scene","id":"sc1","name":"Hamnen","sceneIds":["sc1"],"by":{"userId":"u2","name":"Anna"}},"timestamp":"2026-11-16T10:00:00.000Z"}"#.utf8)
        guard case .structureTrash(let change)? = EventSocket.decode(frame) else { Issue.record("structure:trashed"); return }
        #expect(change == StructureTrashChange(projectId: "p1", restored: false, kind: .scene, id: "sc1", name: "Hamnen", sceneIds: ["sc1"], byUserId: "u2", byName: "Anna"))
        #expect(change.removedText == "Scenen togs bort av Anna. Den ligger i papperskorgen.")
        let back = Data(#"{"type":"structure:restored","payload":{"projectId":"p1","kind":"story","id":"st1","name":"Ett","sceneIds":["sc1","sc2"],"by":{"userId":"u2","name":"Anna"}}}"#.utf8)
        guard case .structureTrash(let restored)? = EventSocket.decode(back) else { Issue.record("structure:restored"); return }
        #expect(restored.restored && restored.kind == .story && restored.sceneIds == ["sc1", "sc2"])
        // Who did it may be missing; a kind this app does not know is not an event it acts on.
        let bare = Data(#"{"type":"structure:trashed","payload":{"projectId":"p1","kind":"story","id":"st1"}}"#.utf8)
        guard case .structureTrash(let nameless)? = EventSocket.decode(bare) else { Issue.record("bare"); return }
        #expect(nameless.removedText == "Storyn togs bort av någon annan. Den ligger i papperskorgen." && nameless.sceneIds.isEmpty)
        #expect(EventSocket.decode(Data(#"{"type":"structure:trashed","payload":{"projectId":"p1","kind":"act","id":"a"}}"#.utf8)) == nil)
    }

    @Test(.swedish) func theUserWhoHadTheSceneOpenLeavesItAndIsToldByWhom() async {
        let (_, mine, theirs, editor) = await setUp("trashed-elsewhere-scene")
        mine.selectedSceneId = "sc1"
        #expect(await theirs.deleteScene("sc1"))
        mine.apply(trashed(.scene, "sc1", scenes: ["sc1"]))
        #expect(mine.selectedSceneId == "sc2", "the view has left the scene")
        #expect(mine.stories.first?.sortedScenes.map(\.name) == ["Taket"], "and it is gone at once, before the structure is read again")
        #expect(mine.shots(in: "sc1").isEmpty)
        #expect(editor.notice?.text == "Scenen togs bort av Anna. Den ligger i papperskorgen.")
        #expect(editor.notice?.spoken == "Scenen togs bort av Anna. Den ligger i papperskorgen.")
    }

    @Test(.swedish) func aStoryThatGoesTakesTheOpenSceneWithIt() async {
        let (_, mine, theirs, editor) = await setUp("trashed-elsewhere-story")
        mine.selectedSceneId = "sc2"
        #expect(await theirs.deleteStory("st1"))
        mine.apply(trashed(.story, "st1", scenes: ["sc1", "sc2"], by: "Bo"))
        #expect(mine.stories.map(\.name) == ["Två"])
        #expect(mine.selectedSceneId == "sc3")
        #expect(editor.notice?.text == "Storyn togs bort av Bo. Den ligger i papperskorgen.")
    }

    @Test func aSceneThatWasNotOpenGoesWithoutANotice() async {
        let (_, mine, theirs, editor) = await setUp("trashed-elsewhere-other")
        mine.selectedSceneId = "sc1"
        #expect(await theirs.deleteScene("sc2"))
        mine.apply(trashed(.scene, "sc2", scenes: ["sc2"]))
        #expect(mine.selectedSceneId == "sc1" && editor.notice == nil)
        #expect(mine.stories.first?.sortedScenes.map(\.name) == ["Hamnen"])
        // Another project's event is not this project's.
        mine.apply(.structureTrash(StructureTrashChange(projectId: "p2", kind: .scene, id: "sc1", sceneIds: ["sc1"], byName: "Anna")))
        #expect(mine.selectedSceneId == "sc1" && editor.notice == nil)
        // Something coming back is read with the structure; nothing is said.
        mine.apply(.structureTrash(StructureTrashChange(projectId: "p1", restored: true, kind: .scene, id: "sc2", sceneIds: ["sc2"], byName: "Anna")))
        #expect(editor.notice == nil)
    }

    @Test(.swedish) func theUsersOwnDeleteIsNotNewsToThem() async {
        let (_, mine, _, editor) = await setUp("trashed-elsewhere-own")
        mine.selectedSceneId = "sc1"
        #expect(await editor.delete(.scene("sc1"), undoManager: nil))
        // The server's event about it arrives a moment later.
        mine.apply(trashed(.scene, "sc1", scenes: ["sc1"], by: "Jag själv"))
        #expect(editor.notice == nil)
        #expect(mine.selectedSceneId == "sc2")
        // A refused delete does not make the next event the user's own.
        #expect(!(await mine.deleteScene("no-such-scene")))
        mine.selectedSceneId = "sc2"
        mine.apply(trashed(.scene, "sc2", scenes: ["sc2"]))
        #expect(editor.notice?.text == "Scenen togs bort av Anna. Den ligger i papperskorgen.")
    }

    /// The live pass: "Not found" as the window's subtitle after a scene went to the trash.
    /// The server's "shots changed" for the scene being deleted scheduled a re-read of it; the
    /// re-read came after the delete and its 404 was shown as an error.
    @Test func nothingAsksForASceneThatWasJustDeletedAndItsAnswerIsNeverAnError() async {
        let (server, _, mine, _) = await setUp("trashed-no-refetch")
        await mine.refreshScene("sc1")
        #expect(mine.shotCount(inScene: "sc1") != nil && mine.lastError == nil)
        // The event arrives while the delete is on its way: a re-read is scheduled.
        mine.refreshDelay = .milliseconds(1)
        mine.apply(.shotsChanged(projectId: "p1", sceneIds: ["sc1"]))
        func sceneReads() -> Int { server.reads.filter { $0 == "GET /api/scenes/sc1" }.count }
        let readsBefore = sceneReads()
        #expect(await mine.deleteScene("sc1"))
        let asked = server.changes.count
        // What the scheduled re-read did, and events that keep coming about the scene.
        await mine.refreshScene("sc1")
        mine.apply(.shotsChanged(projectId: "p1", sceneIds: ["sc1"]))
        mine.apply(.clipsChanged(projectId: "p1", shotId: "sh1", sceneId: "sc1"))
        await mine.refreshScene("sc1")
        #expect(mine.lastError == nil)
        #expect(mine.shotCount(inScene: "sc1") == nil)
        #expect(sceneReads() == readsBefore, "the deleted scene was asked for: \(server.reads.suffix(6))")
        #expect(server.changes.count == asked)
        // Someone else's scene going to the trash is the same.
        await mine.refreshScene("sc2")
        mine.apply(trashed(.scene, "sc2", scenes: ["sc2"]))
        await mine.refreshScene("sc2")
        #expect(mine.lastError == nil)
        // Back from the trash, it is read again; a scene that really is not there still says so.
        #expect(await mine.restoreFromTrash(.scene("sc1")))
        await mine.refreshScene("sc1")
        #expect(mine.shotCount(inScene: "sc1") != nil && mine.lastError == nil)
        await mine.refreshScene("no-such-scene")
        #expect(mine.lastError != nil)
    }
}

// MARK: - The agent API

@MainActor
@Suite struct AgentTrashOperationsTests {
    private func setUp(_ host: String, _ kind: FakeTrashServer.Kind = .current) async -> (FakeTrashServer, APIClient, ProjectStore, StructureTrashEditor) {
        let server = FakeTrashServer(kind)
        let api = stubAPI(host) { server.handle($0) }
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        await store.checkStructureTrash()
        return (server, api, store, StructureTrashEditor(store: store))
    }

    private func error(_ body: () async throws -> JSONValue) async -> AgentAPIError? {
        do { _ = try await body(); return nil } catch { return error as? AgentAPIError }
    }

    @Test func theOperationsAreRegisteredAdvancedAndUndoable() throws {
        let ops = Dictionary(uniqueKeysWithValues: AgentOperations.all.map { ($0.name, $0) })
        let list = try #require(ops["trash.list"]), story = try #require(ops["stories.restore"]), scene = try #require(ops["scenes.restore"]), shot = try #require(ops["shots.restore"])
        #expect([list.method.rawValue, list.path] == ["GET", "/api/v1/trash"])
        #expect([story.method.rawValue, story.path] == ["POST", "/api/v1/stories/{id}/restore"])
        #expect([scene.method.rawValue, scene.path] == ["POST", "/api/v1/scenes/{id}/restore"])
        for op in [list, story, scene, shot] {
            #expect(op.tier == .advanced, "\(op.name)")
            #expect(op.requires == .openProject && !op.paid && !op.startsJob, "\(op.name)")
        }
        #expect(!list.undoable && story.undoable && scene.undoable && shot.undoable)
        // No operation deletes a story or a scene.
        #expect(!AgentOperations.all.contains { $0.method == .DELETE && ($0.path.hasPrefix("/api/v1/stories") || $0.path.hasPrefix("/api/v1/scenes") || $0.path.hasPrefix("/api/v1/trash")) })
        #expect(!AgentOperations.all.contains { $0.name == "stories.delete" || $0.name == "scenes.delete" })
        // Routed, and in the listing siblings read.
        guard case .operation(let routed, let params) = AgentRouter.match(method: "POST", path: "/api/v1/stories/9b40/restore") else {
            Issue.record("stories.restore is not routed"); return
        }
        #expect(routed.name == "stories.restore" && params == ["id": "9b40"])
        #expect(AgentRouter.match(method: "DELETE", path: "/api/v1/stories/9b40") == .notFound)
        #expect(AgentRouter.match(method: "DELETE", path: "/api/v1/scenes/9b40") == .notFound)
        #expect(scene.errors.contains { $0.hasPrefix("409 `not_available`: the scene's story is in the trash") })
        #expect(shot.errors.contains { $0.hasPrefix("409 `not_available`: the shot's scene is in the trash") })
    }

    @Test(.swedish) func theListIsTheServersAndRestoringAnswersWhatCameBack() async throws {
        let (server, api, store, editor) = await setUp("agent-trash-list")
        _ = await store.deleteStory("st2")
        _ = await store.deleteScene("sc2")
        _ = await store.deleteShot("sh1")
        let listed = try await AgentTrashOperations.list(projectId: "p1", api: api)
        func rows(_ key: String) -> [JSONValue] { if case .array(let rows)? = listed[key] { rows } else { [] } }
        #expect(rows("stories").compactMap { $0["id"]?.stringValue } == ["st2"])
        #expect(rows("scenes").compactMap { $0["id"]?.stringValue } == ["sc2"])
        #expect(rows("shots").compactMap { $0["id"]?.stringValue } == ["sh1"])
        #expect(rows("scenes").first?["storyInTrash"] == .bool(false))
        guard case .object(let fields) = listed else { Issue.record("not an object"); return }
        #expect(Set(fields.keys) == ["stories", "scenes", "shots", "projects"])
        // No workspace named (or a server without that trash): no projects, not an error.
        #expect(rows("projects").isEmpty)

        let m = UndoManager(); m.groupsByEvent = false
        #expect(try await AgentTrashOperations.restore(.story("st2"), editor: editor, undoManager: m) == .object(["restored": "st2", "kind": "story"]))
        #expect(try await AgentTrashOperations.restore(.scene("sc2"), editor: editor, undoManager: m) == .object(["restored": "sc2", "kind": "scene"]))
        #expect(try await AgentTrashOperations.restore(.shot("sh1"), editor: editor, undoManager: m) == .object(["restored": "sh1", "kind": "shot"]))
        #expect(store.stories.map(\.name) == ["Ett", "Två"] && store.shots(in: "sc1").map(\.name) == ["Båten", "Kajen"])
        #expect(editor.notice == nil, "a plain agent is not a sibling: no notice")
        // Each restore is its own undo step in Flimmer: the last one first.
        #expect(m.undoActionName == "Återställ shot")
        m.undo()
        await editor.history.idle()
        #expect(store.shots(in: "sc1").map(\.name) == ["Kajen"])
        #expect(m.undoActionName == "Återställ scen")
        #expect(server.changes.suffix(4) == ["POST /api/stories/st2/restore", "POST /api/scenes/sc2/restore", "POST /api/shots/sh1/restore", "DELETE /api/shots/sh1"])

        #expect(AgentTrashOperations.item("stories.restore", id: "a") == .story("a"))
        #expect(AgentTrashOperations.item("scenes.restore", id: "a") == .scene("a"))
        #expect(AgentTrashOperations.item("shots.restore", id: "a") == .shot("a"))
        #expect(AgentTrashOperations.item("shots.delete", id: "a") == nil)
    }

    @Test func whatIsNotInTheTrashIsNotFound() async {
        let (_, _, _, editor) = await setUp("agent-trash-404")
        for item in [ProjectStore.TrashItem.story("st1"), .scene("sc1"), .shot("sh1"), .story("no-such")] {
            let e = await error { try await AgentTrashOperations.restore(item, editor: editor, undoManager: nil) }
            #expect(e?.code == .notFound && e?.status == 404, "\(item)")
            #expect(e?.message.contains("in the trash of the open project") == true)
        }
        let empty = await error { try await AgentTrashOperations.restore(.story(""), editor: editor, undoManager: nil) }
        #expect(empty?.code == .badRequest)
    }

    @Test func aSceneWhoseStoryIsInTheTrashAndAShotWhoseSceneIsAreNotAvailableWithASentence() async {
        let (_, _, store, editor) = await setUp("agent-trash-409")
        _ = await store.deleteShot("sh1")       // on its own
        _ = await store.deleteScene("sc1")      // then its scene
        _ = await store.deleteScene("sc2")      // on its own
        _ = await store.deleteStory("st1")      // then its story
        let shot = await error { try await AgentTrashOperations.restore(.shot("sh1"), editor: editor, undoManager: nil) }
        #expect(shot?.code == .notAvailable && shot?.status == 409, "not 500 internal")
        #expect(shot?.message.hasPrefix("The shot's scene is in the trash, so the shot cannot be restored on its own.") == true)
        #expect(shot?.message.hasSuffix("Nothing was restored.") == true)
        let scene = await error { try await AgentTrashOperations.restore(.scene("sc2"), editor: editor, undoManager: nil) }
        #expect(scene?.code == .notAvailable && scene?.status == 409)
        #expect(scene?.message.hasPrefix("The scene's story is in the trash, so the scene cannot be restored on its own.") == true)
        // The outer one first, then it works.
        #expect(await error { try await AgentTrashOperations.restore(.story("st1"), editor: editor, undoManager: nil) } == nil)
        #expect(await error { try await AgentTrashOperations.restore(.scene("sc2"), editor: editor, undoManager: nil) } == nil)
    }

    @Test func aServerWithoutTheTrashIsNotAvailableAndSaysWhy() async {
        let (_, api, _, editor) = await setUp("agent-trash-old", .old)
        let list = await error { try await AgentTrashOperations.list(projectId: "p1", api: api) }
        #expect(list?.code == .notAvailable)
        #expect(list?.message.contains("has no trash for stories and scenes") == true)
        let restore = await error { try await AgentTrashOperations.restore(.story("st1"), editor: editor, undoManager: nil) }
        #expect(restore?.code == .notAvailable)
    }

    @Test(.swedish) func aRestoreASiblingAsksForShowsRequestedBy() async throws {
        let (_, _, store, editor) = await setUp("agent-trash-sibling")
        _ = await store.deleteScene("sc2")
        let trash = try decode(ProjectTrash.self, #"""
        {"stories":[],"scenes":[{"id":"sc2","name":"Taket","storyId":"st1","storyName":"Ett","storyInTrash":false,"deletedAt":"2026-11-16T08:00:00.000Z","shotCount":1}],"shots":[]}
        """#)
        #expect(AgentCaller.sibling == nil)
        let m = UndoManager(); m.groupsByEvent = false
        try await AgentCaller.$sibling.withValue("glimmer") {
            _ = try await AgentTrashOperations.restore(.scene("sc2"), editor: editor, undoManager: m)
        }
        // Who asked is said in ONE place, where the agent API runs the operation, not by the
        // restore itself: the editor has no notice, and the one notice has the words.
        #expect(editor.notice == nil)
        #expect(AgentTrashOperations.name(of: .scene("sc2"), in: trash) == "Taket")
        #expect(SiblingRequestText.describe("scenes.restore", name: "Taket") == "Scenen ”Taket” återställdes ur papperskorgen.")
        #expect(SiblingRequestText.requestedBy("glimmer") == L("siblingRequest.requestedBy", "Glimmer"))
        #expect(m.canUndo && m.undoActionName == "Återställ scen", "undoable like the user's own, under the same name")
        // A refused request shows nothing.
        editor.dismissNotice()
        _ = await AgentCaller.$sibling.withValue("glimmer") {
            await error { try await AgentTrashOperations.restore(.scene("sc2"), editor: editor, undoManager: m) }
        }
        #expect(editor.notice == nil)
    }
}

// MARK: - How old the trash is

@Suite struct ProjectTrashAgeTests {
    private func trash(_ ages: [TimeInterval], now: Date) -> ProjectTrash {
        ProjectTrash(
            stories: ages.prefix(1).map { .init(id: "s", name: "S", deletedAt: now.addingTimeInterval(-$0), sceneCount: 0, shotCount: 0) },
            scenes: ages.dropFirst().prefix(1).map { .init(id: "sc", name: "Sc", storyId: "s", storyName: "S", storyInTrash: false, deletedAt: now.addingTimeInterval(-$0), shotCount: 0) },
            shots: ages.dropFirst(2).map { .init(id: "sh", name: "Sh", sceneId: "sc", sceneName: "Sc", sceneInTrash: false, deletedAt: now.addingTimeInterval(-$0)) })
    }

    @Test(.swedish) func theSheetSaysHowOldTheOldestItemIs() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        #expect(trash([3 * day, 12 * day + 3600, 60], now: now).oldestLine(now: now) == "Äldst: 12 dagar", "the oldest of the three kinds")
        #expect(trash([12 * day], now: now).oldestLine(now: now) == "Äldst: 12 dagar")
        #expect(trash([day], now: now).oldestLine(now: now) == "Äldst: 1 dag")
        #expect(trash([2 * day - 1], now: now).oldestLine(now: now) == "Äldst: 1 dag", "rounded down: never called older than it is")
        #expect(trash([day - 1], now: now).oldestLine(now: now) == "Äldst: 23 timmar")
        #expect(trash([3600], now: now).oldestLine(now: now) == "Äldst: 1 timme")
        #expect(trash([300], now: now).oldestLine(now: now) == "Äldst: 5 minuter")
        #expect(trash([60], now: now).oldestLine(now: now) == "Äldst: 1 minut")
        #expect(trash([5], now: now).oldestLine(now: now) == "Äldst: mindre än en minut")
        #expect(trash([-30], now: now).oldestLine(now: now) == "Äldst: mindre än en minut", "a clock that is a little off does not give a negative age")
        #expect(ProjectTrash().oldestLine(now: now) == nil && ProjectTrash().oldest == nil)
    }
}

// MARK: - The AI writer: the kept text, and interrupted turns

@Suite(.swedish) struct ScriptChatFollowUpTests {
    private static let rewritten = ScriptChatChange(tool: "update_screenplay", action: "updated", kind: "screenplay", id: "m", name: "Manus", fields: ["content"],
                                                    previous: .init(versionId: "v1", label: "Före AI-skribentens ändring 2026-11-16 14:05"))
    private static let created = ScriptChatChange(tool: "create_scene", action: "created", kind: "scene", id: "sc9", name: "Fyren")

    @Test func aReplacedTextSaysThatTheEarlierTextIsKeptAndWhere() throws {
        #expect(Self.rewritten.line == "Ändrade manuset ”Manus” (text). Den tidigare texten finns kvar under Versioner: ”Före AI-skribentens ändring 2026-11-16 14:05”")
        let decoded = try decode(ScriptChatChange.self, #"""
        {"tool":"update_screenplay","action":"updated","kind":"screenplay","id":"m","name":"Manus","fields":["content"],
         "previous":{"versionId":"v1","label":"Före AI-skribentens ändring 2026-11-16 14:05"}}
        """#)
        #expect(decoded == Self.rewritten)
        // An older server keeps nothing, and nothing is claimed.
        let old = try decode(ScriptChatChange.self, #"{"tool":"update_screenplay","action":"updated","kind":"screenplay","id":"m","name":"Manus","fields":["content"]}"#)
        #expect(old.previous == nil && old.line == "Ändrade manuset ”Manus” (text)")
        // Something that is not a kept version is not one.
        let odd = try decode(ScriptChatChange.self, #"{"tool":"update_screenplay","action":"updated","kind":"screenplay","id":"m","name":"Manus","fields":["content"],"previous":true}"#)
        #expect(odd.previous == nil && odd.line == "Ändrade manuset ”Manus” (text)")
        #expect(ScriptChatChange(tool: "update_screenplay", action: "updated", kind: "screenplay", id: "m", name: "Manus", fields: ["content"],
                                 previous: .init(versionId: "v", label: " ")).line == "Ändrade manuset ”Manus” (text). Den tidigare texten finns kvar under Versioner")
        #expect(ScriptChatChangeList.spoken([Self.rewritten])
                == "Ändrade: 1 ändring. Ändrade manuset ”Manus” (text). Den tidigare texten finns kvar under Versioner: ”Före AI-skribentens ändring 2026-11-16 14:05”.")
    }

    @Test func anInterruptedTurnIsInTheHistoryWithItsListAndItsOwnHeading() throws {
        let history = try decode([ScriptChatMessage].self, #"""
        [{"id":"m1","role":"user","content":"Lägg till en scen vid fyren","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:00.000Z"},
         {"id":"m2","role":"assistant","content":"Svaret avbröts innan det blev klart.","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:03.000Z",
          "changes":[{"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"}],"refused":[],"interrupted":true},
         {"id":"m3","role":"user","content":"Fortsätt","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:01:00.000Z"},
         {"id":"m4","role":"assistant","content":"Klart.","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:01:03.000Z",
          "changes":[{"tool":"create_scene","action":"created","kind":"scene","id":"sc9","name":"Fyren"}],"refused":[]}]
        """#)
        #expect(history[1].interrupted && !history[3].interrupted && !history[0].interrupted)
        let items = ScriptChatTranscript.items(history)
        #expect(items.map(\.id) == ["m1", "m2", "m3", "m4"])
        #expect(items[1].interrupted && items[1].changes == [Self.created])
        #expect(items[1].text == "", "the heading says it: the server's placeholder is not shown twice")
        #expect(items[1].tools == ["create_scene"], "what ran is told from the changes")
        #expect(ScriptChatChangeList.heading(interrupted: items[1].interrupted) == "Ändrade innan svaret avbröts:")
        #expect(ScriptChatChangeList.spoken(items[1].changes, heading: ScriptChatChangeList.heading(interrupted: true))
                == "Ändrade innan svaret avbröts: 1 ändring. Skapade scenen ”Fyren”.")
        #expect(!items[3].interrupted && ScriptChatChangeList.heading(interrupted: items[3].interrupted) == "Ändrade:")
    }

    @Test func anInterruptedTurnThatWasOnlyRefusedADeletionKeepsItsText() throws {
        let history = try decode([ScriptChatMessage].self, #"""
        [{"id":"m1","role":"user","content":"Rensa","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:00.000Z"},
         {"id":"m2","role":"assistant","content":"Svaret avbröts innan det blev klart.","toolCalls":null,"toolName":null,"timestamp":"2026-11-16T10:00:03.000Z",
          "changes":[],"refused":[{"tool":"delete_story","kind":"story","id":"s1","name":"Avsnitt ett"}],"interrupted":true}]
        """#)
        let item = try #require(ScriptChatTranscript.items(history).last)
        #expect(item.interrupted && item.changes.isEmpty)
        #expect(item.text == "Svaret avbröts innan det blev klart.", "no list to put a heading over: the text says it")
        #expect(ScriptChatTranscript.toolSummary(item.tools, refused: item.refusedTools) == "fick inte ta bort story")
    }

    @Test func theListInMemoryIsShownOnlyUntilTheHistoryHasIt() {
        let streamed = [Self.created]
        let user = ScriptChatMessage(id: "u", role: .user, content: "Lägg till en scen")
        let answer = ScriptChatMessage(id: "a", role: .assistant, content: "Klart.", changes: streamed)
        let interrupted = ScriptChatMessage(id: "i", role: .assistant, content: "Svaret avbröts innan det blev klart.", changes: streamed, interrupted: true)
        // A finished turn: its answer carries the list.
        #expect(ScriptChatChangeList.unfinished(streamed, finished: true, history: [user, answer]).isEmpty)
        // Cancelled or failed, and the server has stored the turn: the history shows it, once.
        #expect(ScriptChatChangeList.unfinished(streamed, finished: false, history: [user, interrupted]).isEmpty)
        // Cancelled, and the row is not there yet (the server stores it when it notices): kept in view.
        #expect(ScriptChatChangeList.unfinished(streamed, finished: false, history: [user]) == streamed)
        // An earlier turn's answer is not this turn's.
        #expect(ScriptChatChangeList.unfinished(streamed, finished: false, history: [user, answer, user]) == streamed)
        #expect(ScriptChatChangeList.unfinished(streamed, finished: false, history: [user, interrupted, user]) == streamed)
        // The history could not be read, or an older server that stores no interrupted turn.
        #expect(ScriptChatChangeList.unfinished(streamed, finished: false, history: nil) == streamed)
        #expect(ScriptChatChangeList.unfinished(streamed, finished: true, history: nil) == streamed)
        #expect(ScriptChatChangeList.unfinished([], finished: false, history: [user]).isEmpty)
    }

    // MARK: A screenplay stays when its story goes to the trash

    @Test(.swedish) func theScreenplayListSaysThatItsStoryIsInTheTrash() throws {
        func script(_ json: String) throws -> Script {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(Script.self, from: Data(#"{"id":"s","projectId":"p","name":"Manus","createdAt":"2026-11-16T10:00:00Z","updatedAt":"2026-11-16T10:00:00Z","storyId":"st"\#(json)}"#.utf8))
        }
        let trashed = try script(#","storyInTrash":true,"storyName":"Hamnen""#)
        #expect(ScreenplayStoryMark.text(for: trashed) == "Storyn ”Hamnen” ligger i papperskorgen")
        #expect(ScreenplayStoryMark.accessibilityLabel(for: trashed) == "Manus. Storyn ”Hamnen” ligger i papperskorgen. Manuset är kvar. Välj Återställ storyn för att få tillbaka storyn.")
        #expect(ScreenplayStoryMark.text(for: try script(#","storyInTrash":true"#)) == "Storyn ligger i papperskorgen")
        #expect(ScreenplayStoryMark.text(for: try script(#","storyInTrash":true,"storyName":"  ""#)) == "Storyn ligger i papperskorgen")
        // The story is not in the trash, or an older server that does not say: nothing is shown.
        #expect(ScreenplayStoryMark.text(for: try script(#","storyInTrash":false"#)) == nil)
        let old = try script("")
        #expect(old.storyInTrash == nil && ScreenplayStoryMark.text(for: old) == nil && ScreenplayStoryMark.accessibilityLabel(for: old) == nil)
        #expect(ScreenplayStoryMark.restoreTitle == "Återställ storyn")
    }

    @Test(.swedish) func deletingAStorySaysThatItsScreenplaysStay() throws {
        typealias C = StructureDeleteConfirmation
        #expect(C.screenplayNote(.story(scenes: 2, shots: 5)) == "Manus som hör till storyn blir kvar.")
        #expect(C.screenplayNote(.story(scenes: 0, shots: nil)) == "Manus som hör till storyn blir kvar.")
        #expect(C.screenplayNote(.scene(shots: 3)) == nil)
        // The dialog shows it, and the list has the mark with the way back.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        // (The question is one view modifier now, `StructureDeleteDialog`, used by the scene menu and the scene headers.)
        let views = try String(contentsOf: root.appendingPathComponent("App/Sources/Shots/ShotBoardView.swift"), encoding: .utf8)
        #expect(views.contains("StructureDeleteConfirmation.screenplayNote(target)") && views.contains("message: message + note"))
        let screen = try String(contentsOf: root.appendingPathComponent("App/Sources/Screenplay/ScreenplayScreen.swift"), encoding: .utf8)
        #expect(screen.contains("ScreenplayStoryMark.text(for: script)") && screen.contains("ScreenplayStoryMark.restoreTitle")
                && screen.contains("session.structureTrash.restore(.story(storyId)"))
    }
}
