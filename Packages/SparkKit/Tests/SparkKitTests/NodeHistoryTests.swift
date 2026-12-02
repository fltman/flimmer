import Testing
import Foundation
@testable import SparkKit

@Suite(.swedish) struct NodeHistoryTests {
    private let anna = CanvasEditor(userId: "u-anna", name: "Anna")
    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .gmt, year: 2026, month: 11, day: day, hour: hour))!
    }
    private func note(_ text: String = "Hej", id: String = "n1") -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: 10, y: 20, width: 200, height: 150, data: ["text": .string(text), "color": "yellow"])
    }
    private func picture(_ data: [String: JSONValue], id: String = "img") -> CanvasNode {
        CanvasNode(id: id, type: .image, x: 0, y: 0, width: 300, height: 200, data: data)
    }

    // MARK: Stamps

    @Test func addingStampsTheCreatorAndEditingStampsTheEditor() {
        let added = NodeHistory.stamped(note(), previous: nil, by: anna, at: date(2))
        #expect(added.data["createdBy"] == "u-anna" && added.data["createdByName"] == "Anna")
        #expect(added.data["createdAt"]?.stringValue.flatMap(PromptInfo.date) == date(2))
        #expect(added.data["editedAt"] == nil)

        var moved = added
        moved.x += 100; moved.zIndex = 9; moved.groupId = "g"
        #expect(NodeHistory.stamped(moved, previous: added, by: anna, at: date(3)) == moved, "moving is not an edit")

        var edited = added
        edited.data["text"] = "Hej då"
        let stamped = NodeHistory.stamped(edited, previous: added, by: CanvasEditor(userId: "u-bo", name: "Bo"), at: date(4))
        #expect(stamped.data["editedBy"] == "u-bo" && stamped.data["editedByName"] == "Bo")
        #expect(stamped.data["createdByName"] == "Anna", "the creator stays")
    }

    @Test func aGeneratedNodeKeepsItsGeneratorAndDate() {
        let generated = picture(["url": "/a.png", "generatedBy": "u-bo", "createdAt": "2026-11-01T10:00:00Z"])
        let added = NodeHistory.stamped(generated, previous: nil, by: anna, at: date(2))
        #expect(added.data["createdBy"] == nil && added.data["createdAt"] == "2026-11-01T10:00:00Z")
    }

    @MainActor @Test func theCanvasStampsOnlyWhenItKnowsTheEditor() {
        let canvas = CanvasModel(nodes: [])
        canvas.add(note())
        let plain = canvas.allNodes[0]
        #expect(plain.data["createdBy"] == nil, "no editor, no stamps")

        canvas.editor = anna
        canvas.now = { self.date(5) }
        canvas.update(plain.id) { $0.data["text"] = "Ny text" }
        #expect(canvas.nodesByID[plain.id]?.data["editedByName"] == "Anna")
        canvas.add(CanvasNode(id: "t1", type: .textLabel, x: 500, y: 500, width: 240, height: 40, data: ["text": "Text"]))
        let label = canvas.allNodes.first { $0.type == .textLabel }
        #expect(label?.data["createdByName"] == "Anna")
    }

    // MARK: Differences and restoring

    @Test func changesNameWhatDiffersButNotWhereItSits() {
        var b = note()
        b.x = 999; b.zIndex = 5; b.data["canvasId"] = "sub"; b.data["assetId"] = "a1"; b.data["editedAt"] = "x"
        #expect(NodeHistory.changes(from: note(), to: b).isEmpty)
        b.data["text"] = "Annat"; b.width = 400; b.data["color"] = "pink"; b.data["mood"] = "glad"
        #expect(NodeHistory.changes(from: note(), to: b) == ["texten", "färgen", "storleken", "andra egenskaper"])
        let pics = NodeHistory.changes(from: picture(["url": "/a.png"]), to: picture(["url": "/b.png", "thumbnailUrl": "/t.png"]))
        #expect(pics == ["bilden"])
    }

    @Test func restoringASavedStateKeepsThePlaceAndTheStamps() {
        var current = note("Nu")
        current.x = 500; current.zIndex = 7; current.groupId = "g"; current.locked = true
        current.data["canvasId"] = "sub"; current.data["createdByName"] = "Anna"; current.data["editedByName"] = "Bo"
        var saved = note("Då")
        saved.width = 320; saved.data["color"] = "pink"; saved.data["createdByName"] = "Någon annan"
        let restored = NodeHistory.restoring(current, to: saved)
        #expect(restored.text == "Då" && restored.color == "pink" && restored.width == 320)
        #expect(restored.x == 500 && restored.zIndex == 7 && restored.groupId == "g" && restored.locked)
        #expect(restored.data["canvasId"] == "sub" && restored.data["createdByName"] == "Anna" && restored.data["editedByName"] == "Bo")
    }

    @Test func restoringAnImageKeepsTheOneShownNow() {
        let current = picture(["url": "/new.png", "thumbnailUrl": "/new-t.png", "assetId": "a2", "previousUrl": "/old.png"])
        let back = NodeHistory.restoringImage(current, to: "/old.png")
        #expect(back.url == "/old.png" && back.data["previousUrl"] == "/new.png")
        #expect(back.thumbnailUrl == nil && back.data["assetId"] == nil)
    }

    // MARK: Events

    @Test func aGeneratedPictureTellsItsWholeStory() {
        let node = picture([
            "url": "/up.png", "generationId": "g-1", "prompt": "a red door", "model": "gpt-image-1",
            "generatedBy": "u-bo", "createdAt": "2026-11-03T12:00:00Z",
            "upscaled": true, "originalUrl": "/a.png", "upscaleScale": 2,
            "editedByName": "Anna", "editedAt": "2026-11-09T12:00:00Z",
        ])
        let chain = ProvenanceChain([
            ProvenanceNode(id: "g-1", type: .generation, prompt: "a red door", model: "gpt-image-1", createdAt: date(3)),
            ProvenanceNode(id: "g-0", type: .generation, prompt: "a door", model: "flux", imageUrl: "/ref.png", createdAt: date(1)),
            ProvenanceNode(id: "u-1", type: .upscale, model: "ESRGAN 2x", imageUrl: "/up.png", createdAt: date(4)),
        ])
        let v1 = AssetVersion(id: "v1", assetId: "a", version: 1, url: "/a.png", thumbnailUrl: nil, width: 1024, height: 768,
                              metadata: nil, status: .promoted, createdAt: date(5), createdBy: "u-anna")
        let v2 = AssetVersion(id: "v2", assetId: "a", version: 2, url: "/up.png", thumbnailUrl: "/up-t.png", width: 2048, height: 1536,
                              metadata: nil, status: .active, createdAt: date(6), createdBy: "u-bo")
        let events = NodeHistory.events(.init(node: node, chain: chain, versions: [v2, v1],
                                              names: ["u-bo": "Bo", "u-anna": "Anna"]))
        #expect(events.map(\.kind) == [.edited, .version, .version, .upscaled, .generated, .madeFrom])
        let made = events.first { $0.kind == .generated }
        #expect(made?.actor == "Bo" && made?.detail == "gpt-image-1 · ”a red door”")
        #expect(events.first { $0.kind == .upscaled }?.title == "Uppskalad 2×")
        #expect(events.first { $0.kind == .upscaled }?.date == date(4), "dated from the chain's upscale")
        let versions = events.filter { $0.kind == .version }
        #expect(versions.map(\.title) == ["Version 2 sparad", "Version 1 sparad"])
        #expect(versions[0].isCurrent && versions[0].restore == nil, "the version on the canvas can't be restored")
        #expect(versions[1].restore == .assetVersion(v1) && versions[1].actor == "Anna")
        #expect(versions[1].detail == "Huvudversion · 1024 × 768")
        #expect(events.first?.actor == "Anna")
    }

    @Test func anUploadIsDatedAndCreditedFromTheAsset() {
        let asset = AssetDetails(id: "a", url: "/a.png", filename: "scan.png", createdById: "u-bo", createdAt: date(2))
        let events = NodeHistory.events(.init(node: picture(["url": "/a.png", "filename": "scan.png"]), asset: asset, names: ["u-bo": "Bo"]))
        #expect(events.count == 1)
        #expect(events[0].kind == .uploaded && events[0].actor == "Bo" && events[0].date == date(2) && events[0].detail == "scan.png")
    }

    @Test(.swedish) func savedCanvasVersionsGiveOneEventPerDistinctEarlierState() {
        var now = note("Tredje")
        now.data["createdByName"] = "Anna"
        now.data["createdAt"] = .string(date(1).ISO8601Format())
        var moved = note("Första"); moved.x = 400
        let states = [
            SavedNodeState(versionId: "c1", versionName: "Utkast", savedAt: date(2), node: note("Första")),
            SavedNodeState(versionId: "c2", versionName: "Utkast 2", savedAt: date(3), node: moved),   // only moved
            SavedNodeState(versionId: "c3", versionName: "Andra", savedAt: date(4), node: note("Andra")),
            SavedNodeState(versionId: "c4", versionName: "Som nu", savedAt: date(5), node: note("Tredje")),
        ]
        let events = NodeHistory.events(.init(node: now, savedStates: states.shuffled()))
        #expect(events.map(\.id) == ["saved-c3", "saved-c1", "made"])
        #expect(events[0].title == "Med i den sparade canvasen ”Andra”" && events[0].detail == "Skiljer sig i texten")
        #expect(events[0].restore == .savedState(note("Andra")))
        #expect(events[2].kind == .created && events[2].title == "Lapp skapad" && events[2].actor == "Anna")
    }

    @Test func aSwappedImageCanBePutBack() {
        let node = picture(["url": "/b.png", "previousUrl": "/a.png", "assetVersion": 2,
                            "editedByName": "Bo", "editedAt": "2026-11-07T12:00:00Z"])
        let events = NodeHistory.events(.init(node: node))
        #expect(events.map(\.kind) == [.edited, .replacedImage])
        #expect(events[1].restore == .previousImage("/a.png") && events[1].actor == "Bo")
    }

    @Test func undatedEventsFollowTheEventBeforeThem() {
        let a = NodeHistoryEvent(id: "a", kind: .generated, date: date(1), title: "a")
        let b = NodeHistoryEvent(id: "b", kind: .upscaled, title: "b")
        let c = NodeHistoryEvent(id: "c", kind: .version, date: date(3), title: "c")
        #expect(NodeHistory.newestFirst([a, b, c]).map(\.id) == ["c", "b", "a"])
        #expect(NodeHistory.newestFirst([b, a]).map(\.id) == ["a", "b"])
    }

    // MARK: Related

    @Test func relatedFindsSourceVariantsAndDerivedItems() {
        let source = picture(["url": "/s.png"], id: "src")
        let me = picture(["url": "/a.png", "generationId": "g", "sourceNodeId": "src"], id: "me")
        var sibling = picture(["url": "/b.png", "generationId": "g"], id: "sib"); sibling.y = 50
        let derived = picture(["url": "/c.png", "sourceNodeId": "me"], id: "der")
        let webUpscale = picture(["url": "/d.png", "upscaledFrom": "me"], id: "up")
        let group = CanvasNode(id: "grp", type: .group, x: 0, y: 0, width: 10, height: 10, data: ["generationId": "g"])
        let unrelated = picture(["url": "/e.png", "generationId": "other"], id: "x")
        let related = NodeHistory.related(to: me, in: [unrelated, derived, group, sibling, me, webUpscale, source])
        #expect(related.map(\.id) == ["src", "sib", "der", "up"])
        #expect(related.map(\.relation) == [.source, .variant, .derived, .derived])
    }

    // MARK: Saved states from the server

    @Test func savedStatesReadTheNewestVersionsThatHoldTheNode() async throws {
        let seen = HistorySeen()
        StubProtocol.setHandler({ r in
            seen.add(r.url!.path)
            switch r.url!.path {
            case "/api/scenes/sc/versions":
                return (200, #"{"data":[{"id":"old","name":"Gammal","createdAt":"2026-11-01T10:00:00.000Z","nodeCount":1},{"id":"new","name":"Ny","createdAt":"2026-11-05T10:00:00.000Z","nodeCount":2},{"id":"mid","name":"Mitten","createdAt":"2026-11-03T10:00:00.000Z","nodeCount":0}]}"#)
            case "/api/scenes/sc/versions/new":
                return (200, #"{"data":{"id":"new","name":"Ny","nodes":[{"id":"n1","type":"sticky_note","x":0,"y":0,"width":200,"height":150,"data":{"text":"Ny"}},{"id":"other","type":"text_label","data":{}}]}}"#)
            case "/api/scenes/sc/versions/mid":
                return (200, #"{"data":{"id":"mid","name":"Mitten","nodes":[]}}"#)
            default:
                return (404, #"{"error":"Not found"}"#)
            }
        }, host: "saved-states")
        let api = APIClient(baseURL: URL(string: "http://saved-states")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let states = try await api.savedStates(of: "n1", sceneId: "sc", limit: 2)
        #expect(states.map(\.versionId) == ["new"])
        #expect(states.first?.node.text == "Ny" && states.first?.versionName == "Ny")
        #expect(!seen.all.contains("/api/scenes/sc/versions/old"), "only the newest `limit` versions are read")
    }
}

private final class HistorySeen: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func add(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
}
