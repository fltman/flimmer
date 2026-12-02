import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

/// A file-event source that never fires: the tests call `fileSaved()` themselves.
private final class SilentEvents: FileEventSource, @unchecked Sendable {
    func start(_ handler: @escaping @Sendable () -> Void) throws {}
    func stop() {}
}

/// Writes in place like a linked app's save: same inode, truncated, then the bytes.
private func saveInPlace(_ data: Data, to file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.truncate(atOffset: 0)
    try handle.write(contentsOf: data)
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

/// Something that happens once: fired from anywhere, awaited without a clock.
final class UploadLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func fire() {
        let resume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            fired = true
            defer { waiters = [] }
            return waiters
        }
        for waiter in resume { waiter.resume() }
    }
    func wait() async {
        await withCheckedContinuation { continuation in
            let already = lock.withLock { () -> Bool in
                if fired { return true }
                waiters.append(continuation)
                return false
            }
            if already { continuation.resume() }
        }
    }
}

// MARK: - A link that ends while its upload runs

/// The project closes (or the link is ended) while a save is on its way. The upload is held
/// open by the test, so "while it runs" is a state and not a moment.
@Suite(.temporaryFolders) struct LinkEndsMidUploadTests {
    private struct Refused: Error {}

    private func link(_ store: LinkedEditStore, entered: UploadLatch, released: UploadLatch, fails: Bool,
                      count: EditRef<Int>) async throws -> (ExternalEditLink, URL) {
        let file = try LinkedEditRecordTests.copy(in: store)
        let link = ExternalEditLink(nodeId: "node-1", file: file, checks: .none, events: { _ in SilentEvents() }, upload: { _ in
            entered.fire()
            await released.wait()
            if fails { throw Refused() }
            count.value += 1
            return "/x/1"
        }, onEvent: { _ in })
        try await link.start()
        return (link, file)
    }

    @Test func closedMidUploadAndTheUploadSucceedsIsNotListed() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("mid-ok"))
        let entered = UploadLatch(), released = UploadLatch(), count = EditRef(0)
        let (link, file) = try await link(store, entered: entered, released: released, fails: false, count: count)
        let entry = LinkedEditStore.entry(of: file)
        try saveInPlace(Data("save one".utf8), to: file)
        let saving = Task { await link.fileSaved() }
        await entered.wait()
        // On its way: the record says what is being sent, before any answer.
        #expect(try LinkedEditStore.record(forEntry: entry)?.pendingUpload?.size == 8)
        #expect(try LinkedEditStore.record(forEntry: entry)?.lastUpload == nil)

        // The project closes: the watcher stops, the upload goes on, the copy is still live.
        await link.stop()
        #expect(await !link.isWatching && LinkedEditStore.isLive(file))
        #expect(store.unreturned(projectId: "p1").isEmpty, "never listed while its upload runs")
        let closing = Task { await link.unlink() }

        released.fire()
        await saving.value
        #expect(await closing.value == false, "the save came back: nothing is kept")
        #expect(count.value == 1)
        #expect(!LinkedEditStore.isLive(file))
        #expect(!exists(entry) && !exists(LinkedEditStore.recordURL(forEntry: entry)))
        #expect(store.unreturned(projectId: "p1").isEmpty)
    }

    /// Without the wait in `unlink()`: the record is written by the upload's end all the same.
    @Test func theUploadsEndWritesTheRecordWhoeverIsStillThere() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("mid-record"))
        let entered = UploadLatch(), released = UploadLatch(), count = EditRef(0)
        let (link, file) = try await link(store, entered: entered, released: released, fails: false, count: count)
        let entry = LinkedEditStore.entry(of: file)
        try saveInPlace(Data("save one".utf8), to: file)
        let saving = Task { await link.fileSaved() }
        await entered.wait()
        await link.stop()
        released.fire()
        await saving.value
        let record = try #require(try LinkedEditStore.record(forEntry: entry))
        #expect(record.lastUpload?.sameContent(as: try FileFingerprint.of(file)) == true && record.pendingUpload == nil)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .returned && store.unreturned().isEmpty)
        #expect(await link.unlink() == false)
    }

    @Test func closedMidUploadAndTheUploadFailsIsListed() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("mid-fail"))
        let entered = UploadLatch(), released = UploadLatch(), count = EditRef(0)
        let (link, file) = try await link(store, entered: entered, released: released, fails: true, count: count)
        try saveInPlace(Data("save one".utf8), to: file)
        let saving = Task { await link.fileSaved() }
        await entered.wait()
        await link.stop()
        let closing = Task { await link.unlink() }
        released.fire()
        await saving.value
        #expect(await closing.value == true, "kept: the save never came back")
        #expect(!LinkedEditStore.isLive(file))
        let found = store.unreturned(projectId: "p1")
        #expect(found.count == 1 && found.first?.file.path == file.path)
        #expect(try Data(contentsOf: file) == Data("save one".utf8))
        // Whether the server got it is not known from the record: it is asked before the list.
        #expect(found.first?.uploadInDoubt == true && found.first?.doubt == .unchecked)
        let listed = await LinkedEditArrival.settle(found) { _ in .notArrived }
        #expect(listed.count == 1 && listed.first?.doubt == nil && listed.first?.uploadInDoubt == false)
        #expect(try LinkedEditStore.record(forEntry: LinkedEditStore.entry(of: file))?.pendingUpload == nil)
        #expect(store.unreturned(projectId: "p1").first?.uploadInDoubt == false, "an ordinary unreturned edit from now on")
    }

    /// A second save lands while the upload of the first runs, and then the project closes:
    /// the first is recorded, the second never went, so the copy is kept for it.
    @Test func aSaveAfterTheOneBeingUploadedIsStillKept() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("mid-second"))
        let entered = UploadLatch(), released = UploadLatch(), count = EditRef(0)
        let (link, file) = try await link(store, entered: entered, released: released, fails: false, count: count)
        try saveInPlace(Data("save one".utf8), to: file)
        let saving = Task { await link.fileSaved() }
        await entered.wait()
        try saveInPlace(Data("save two!".utf8), to: file)
        await link.stop()
        let closing = Task { await link.unlink() }
        released.fire()
        await saving.value
        #expect(await closing.value == true)
        let found = try #require(store.unreturned(projectId: "p1").first)
        #expect(found.record.lastUpload?.size == 8 && !found.uploadInDoubt, "save one came back; save two is plainly unreturned")
        #expect(count.value == 1)
    }
}

// MARK: - The same, through Jämmer's real path

@MainActor
@Suite(.serialized, .temporaryFolders) struct JammerLinkEndsMidUploadTests {
    struct Setup {
        let store: LinkedEditStore
        let server: FakeAudioServer
        let api: APIClient
        let edit: LinkedAudioEdit
        let undo: UndoManager
        let entered: UploadLatch
        let release: DispatchSemaphore
        let saved: Data
    }

    /// A clip linked to Jämmer and saved there once; the server holds the take's upload open.
    private func setUp(_ name: String) async throws -> Setup {
        let root = TestTemp.folder(name)
        let store = LinkedEditStore(root: root)
        let server = FakeAudioServer()
        let entered = UploadLatch(), release = DispatchSemaphore(value: 0)
        StubProtocol.setHandler({ request in
            if request.url?.path == "/api/projects/p1/audio/upload" {
                entered.fire()
                release.wait()
            }
            return server.handle(request)
        }, host: name)
        let api = APIClient(baseURL: URL(string: "http://\(name)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let sources = root.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let file = try await JammerEdit.prepareWorkingCopy(clipId: "orig", from: try toneFile("wav", seconds: 0.4, in: sources), name: "Repliken",
                                                           baseDirectory: store.baseDirectory(for: .jammer))
        try LinkedEditStore.begin(file: file, projectId: "p1", editor: .jammer, kind: .audio, clipId: "orig", originalName: "Repliken")
        let undo = UndoManager()
        let edit = LinkedAudioEdit(clip: server.original, file: file, projectId: "p1", editing: api, undoManager: undo, events: { _ in SilentEvents() })
        edit.takes.currentOriginal = { server.original }
        try await edit.start()
        let saved = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.9, in: sources))
        try saveInPlace(saved, to: file)
        return Setup(store: store, server: server, api: api, edit: edit, undo: undo, entered: entered, release: release, saved: saved)
    }

    @Test func theProjectClosesWhileTheTakeGoesUp() async throws {
        let s = try await setUp("mid-jammer-ok")
        let link = s.edit.link
        let saving = Task { await link.fileSaved() }
        await s.entered.wait()
        // The project closes (`JammerEditController.tearDown`): the link ends, and the take's
        // undo step has no history to go into.
        await link.stop()
        s.edit.takes.undoManager = nil
        let edit = s.edit
        let closing = Task { await edit.unlink() }
        #expect(s.store.unreturned(projectId: "p1").isEmpty)
        s.release.signal()
        await saving.value
        #expect(await closing.value == false)

        // The take is on the server, once, in place; the copy and its record are gone.
        let takes = s.server.snapshot.values.filter { $0.sourceTrackId == "orig" }
        #expect(takes.count == 1 && takes.first?.bytes == s.saved && takes.first?.timelineOffset == 2.5)
        #expect(s.server.take("orig")?.volume == 0)
        #expect(s.server.requests.filter { $0.hasPrefix("upload") }.count == 1)
        #expect(!exists(LinkedEditStore.entry(of: s.edit.file)))
        #expect(s.store.unreturned(projectId: "p1").isEmpty, "not listed: fetching it in would have made a second take")
        #expect(!s.undo.canUndo)
    }

    @Test func theProjectClosesAndTheTakesUploadFails() async throws {
        let s = try await setUp("mid-jammer-fail")
        s.server.failNextUpload = true
        let link = s.edit.link
        let saving = Task { await link.fileSaved() }
        await s.entered.wait()
        await link.stop()
        let edit = s.edit
        let closing = Task { await edit.unlink() }
        s.release.signal()
        await saving.value
        #expect(await closing.value == true)
        #expect(s.server.snapshot.keys.sorted() == ["orig"])
        let found = s.store.unreturned(projectId: "p1")
        #expect(found.count == 1 && found.first?.uploadInDoubt == true)
        // Asked: the server has no take of the clip, so it is an ordinary "Hämta in".
        let listed = await LinkedEditArrival.settle(found) { edit in
            try await LinkedEditArrival.check(edit, api: s.api, nodeURL: nil, fetch: { _ in Data() })
        }
        #expect(listed.count == 1 && listed.first?.doubt == nil)
        #expect(s.server.requests.last == "list")
    }
}

// MARK: - Flimmer quit while an upload ran: is it already there?

@MainActor
@Suite(.serialized, .temporaryFolders, .swedish) struct UploadCutOffTests {
    // MARK: Sound

    struct Sound {
        let store: LinkedEditStore
        let server: FakeAudioServer
        let api: APIClient
        let edit: UnreturnedEdit
        let saved: Data
    }

    /// A clip that was saved in Jämmer; its upload started, and then Flimmer was gone: the
    /// record says "being sent", nothing else, and no link is live.
    private func sound(_ name: String, ext: String = "wav") async throws -> Sound {
        let root = TestTemp.folder(name)
        let store = LinkedEditStore(root: root)
        let server = FakeAudioServer()
        StubProtocol.setHandler({ server.handle($0) }, host: name)
        let api = APIClient(baseURL: URL(string: "http://\(name)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let sources = root.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let file = try await JammerEdit.prepareWorkingCopy(clipId: "orig", from: try toneFile(ext, seconds: 0.4, in: sources), name: "Repliken",
                                                           baseDirectory: store.baseDirectory(for: .jammer))
        try LinkedEditStore.begin(file: file, projectId: "p1", editor: .jammer, kind: .audio, clipId: "orig", originalName: "Repliken")
        let saved = try Data(contentsOf: try toneFile(ext, seconds: 0.4, level: 0.9, in: sources))
        try saveInPlace(saved, to: file)
        LinkedEditStore.markUploadStarted(workingCopy: file, from: file)
        let edit = try #require(store.unreturned(projectId: "p1").first)
        #expect(edit.uploadInDoubt && edit.doubt == .unchecked)
        return Sound(store: store, server: server, api: api, edit: edit, saved: saved)
    }

    private func take(_ bytes: Data, offset: Double, name: String = "Repliken (Jämmer).wav") -> FakeAudioServer.Clip {
        FakeAudioServer.Clip(id: "take-9", name: name, bytes: bytes, trackId: "T2", timelineOffset: offset, clipRelativeOffset: 0.5,
                             endTime: 1.75, duration: 1.75, sourceTrackId: "orig")
    }

    private func settle(_ s: Sound, readable: Bool = true) async -> [UnreturnedEdit] {
        let server = s.server
        return await LinkedEditArrival.settle([s.edit]) { edit in
            try await LinkedEditArrival.check(edit, api: s.api, nodeURL: nil, fetch: { url in
                guard readable, let clip = server.snapshot.values.first(where: { "/uploads/audio/\($0.id).wav" == url }) else {
                    throw APIError.server(status: 404, message: "Not found")
                }
                return clip.bytes
            })
        }
    }

    @Test func theTakeIsThereAndInPlaceSoNothingIsListed() async throws {
        let s = try await sound("cut-audio-there")
        s.server.put(take(s.saved, offset: 2.5))
        s.server.change("orig") { $0.volume = 0 }
        #expect(await settle(s).isEmpty)
        #expect(!exists(LinkedEditStore.entry(of: s.edit.file)) && s.store.unreturned().isEmpty)
        #expect(s.server.requests == ["list"], "asked, and nothing uploaded")
    }

    /// The upload landed, and Flimmer quit before the take was placed and the original muted:
    /// "Hämta in" makes it whole, and there is one take afterwards, not two.
    @Test func aTakeThatWasNeverPutInPlaceIsReplacedNotDoubled() async throws {
        let s = try await sound("cut-audio-half")
        s.server.put(take(s.saved, offset: 0))
        let listed = await settle(s)
        let edit = try #require(listed.first)
        guard case .unfinished(.take(let half)) = edit.doubt else { Issue.record("\(String(describing: edit.doubt))"); return }
        #expect(half.id == "take-9" && !edit.fetchNeedsConfirmation && edit.doubtText?.contains("utan en kopia till") == true)
        #expect(exists(edit.file), "kept until it is fetched in")

        let undo = UndoManager()
        let takes = try await UnreturnedEditReturn.audio(edit, clip: s.server.original, projectId: "p1", editing: s.api, undoManager: undo) { takes in
            takes.currentOriginal = { s.server.original }
        }
        let now = s.server.snapshot.values.filter { $0.sourceTrackId == "orig" }
        #expect(now.count == 1 && now.first?.id == "take-1" && now.first?.timelineOffset == 2.5 && now.first?.bytes == s.saved)
        #expect(s.server.requests.contains("delete take-9") && s.server.take("orig")?.volume == 0)
        #expect(undo.canUndo && !exists(edit.file))
        takes.forgetUndo()
    }

    @Test func noTakeOnTheServerMeansAnOrdinaryFetch() async throws {
        let s = try await sound("cut-audio-none")
        let listed = await settle(s)
        #expect(listed.count == 1 && listed.first?.doubt == nil && listed.first?.uploadInDoubt == false)
        // A take with other content (an earlier save) that was read is not it either.
        let t = try await sound("cut-audio-other")
        t.server.put(take(Data("another save".utf8), offset: 2.5))
        #expect(await settle(t).first?.doubt == nil)
    }

    /// The server cannot be asked: the edit is listed, says so, and is not uploaded.
    @Test func withoutAnAnswerNothingIsUploaded() async throws {
        let s = try await sound("cut-audio-unasked")
        let listed = await LinkedEditArrival.settle([s.edit]) { _ in throw APIError.transport("offline") }
        let edit = try #require(listed.first)
        #expect(edit.doubt == .unchecked && edit.doubtText?.contains("inte kunnat fråga servern") == true)
        await #expect(throws: UnreturnedEditReturn.Failure.notChecked) {
            try await UnreturnedEditReturn.audio(edit, clip: s.server.original, projectId: "p1", editing: s.api, undoManager: nil)
        }
        #expect(s.server.requests.isEmpty && exists(edit.file))
    }

    /// A take that cannot be compared by content (it could not be read, or the server
    /// converted it): named, and "Hämta in" asks first.
    @Test func aTakeThatMayBeItIsNamedAndFetchingAsksFirst() async throws {
        let s = try await sound("cut-audio-maybe")
        s.server.put(take(s.saved, offset: 2.5))
        let unread = try #require(await settle(s, readable: false).first)
        #expect(unread.doubt == .possibly(["Repliken (Jämmer).wav"]) && unread.fetchNeedsConfirmation)
        #expect(unread.doubtText?.contains("kan redan ha kommit fram som ”Repliken (Jämmer).wav”") == true)

        // FLAC goes up as FLAC and is kept as WAV: what the server has can never equal the file.
        let f = try await sound("cut-audio-flac", ext: "flac")
        f.server.put(take(Data("converted on the server".utf8), offset: 2.5))
        #expect(await settle(f).first?.doubt == .possibly(["Repliken (Jämmer).wav"]))
        #expect(exists(f.edit.file))
    }

    // MARK: A picture

    let original = "/uploads/generated/original.png"

    private func picture(_ store: LinkedEditStore) throws -> (edit: UnreturnedEdit, saved: Data) {
        let file = try ExternalEditLink.workingCopyLocation(nodeId: "img", source: URL(fileURLWithPath: "/x/original.png"), fileExtension: "png",
                                                            base: store.baseDirectory(for: .glimmer))
        try encodedImage(.png, width: 40, height: 20, red: 0.2).write(to: file)
        try LinkedEditStore.begin(file: file, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", assetId: "A",
                                  originalName: "original", originalPixelSize: CGSize(width: 40, height: 20))
        let saved = try encodedImage(.png, width: 40, height: 20, red: 0.9)
        try saveInPlace(saved, to: file)
        LinkedEditStore.markUploadStarted(workingCopy: file, from: file)
        return (try #require(store.unreturned(projectId: "p").first), saved)
    }

    private func canvas(showing url: String) -> CanvasModel {
        CanvasModel(nodes: [CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 300,
                                       data: ["url": .string(url), "assetId": .string("A")])])
    }

    @Test func aVersionTheCanvasAlreadyShowsIsNotListed() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("cut-image-there"))
        let (edit, saved) = try picture(store)
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addVersion("A", url: "/uploads/user/landed.png", ["editedIn": "glimmer"])
        let api = server.api("cut-image-there")
        let listed = await LinkedEditArrival.settle([edit]) { edit in
            try await LinkedEditArrival.check(edit, api: api, nodeURL: "/uploads/user/landed.png", fetch: { _ in saved })
        }
        #expect(listed.isEmpty && !exists(LinkedEditStore.entry(of: edit.file)))
        #expect(!server.requests.contains("POST /api/assets/upload"))
    }

    /// The version was recorded and Flimmer quit before the canvas showed it: "Hämta in"
    /// shows that version (one undo step) and uploads nothing.
    @Test func aVersionTheCanvasDoesNotShowIsShownNotUploadedAgain() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("cut-image-half"))
        let (edit, saved) = try picture(store)
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addVersion("A", url: original, ["source": "original"])
        server.addVersion("A", url: "/uploads/user/landed.png", ["editedIn": "glimmer"])
        let api = server.api("cut-image-half")
        let canvas = canvas(showing: original)
        let bytes: [String: Data] = [original: try encodedImage(.png, width: 40, height: 20, red: 0.2), "/uploads/user/landed.png": saved]
        let listed = await LinkedEditArrival.settle([edit]) { edit in
            try await LinkedEditArrival.check(edit, api: api, nodeURL: canvas.nodesByID["img"]?.url, fetch: { url in
                guard let data = bytes[url] else { throw APIError.server(status: 404, message: "Not found") }
                return data
            })
        }
        let found = try #require(listed.first)
        guard case .unfinished(.version(let version)) = found.doubt else { Issue.record("\(String(describing: found.doubt))"); return }
        #expect(version.url == "/uploads/user/landed.png")

        let versions = try await UnreturnedEditReturn.image(found, api: api, canvas: canvas, workspaceId: "w", projectId: "p")
        #expect(!server.requests.contains("POST /api/assets/upload"), "nothing is uploaded a second time")
        #expect(server.versions(of: "A").count == 2, "and no second version")
        #expect(canvas.nodesByID["img"]?.url == "/uploads/user/landed.png" && versions.versions == 1)
        #expect(canvas.canUndo && canvas.undoHookName == LinkedVersionHistory.actionName)
        #expect(!exists(LinkedEditStore.entry(of: edit.file)) && store.unreturned().isEmpty)
    }

    @Test func noSuchVersionMeansAnOrdinaryFetchAndOneThatCannotBeReadIsNamed() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("cut-image-none"))
        let (edit, _) = try picture(store)
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        server.addVersion("A", url: "/uploads/user/earlier.png", ["editedIn": "glimmer"])
        server.addVersion("A", url: "/uploads/user/other-app.png", ["editedIn": "photoshop"])
        let api = server.api("cut-image-none")
        let unread = await LinkedEditArrival.settle([edit]) { edit in
            try await LinkedEditArrival.check(edit, api: api, nodeURL: original, fetch: { _ in throw APIError.transport("gone") })
        }
        #expect(unread.first?.doubt == .possibly(["version 1"]) && unread.first?.fetchNeedsConfirmation == true)
        let read = await LinkedEditArrival.settle([edit]) { edit in
            try await LinkedEditArrival.check(edit, api: api, nodeURL: original, fetch: { _ in Data("something else".utf8) })
        }
        #expect(read.count == 1 && read.first?.doubt == nil)
        #expect(try LinkedEditStore.record(forEntry: LinkedEditStore.entry(of: edit.file))?.pendingUpload == nil)
    }

    // MARK: A save that is finished after its link has gone

    @Test func aDetachedSaveStoresTheNodeItselfAndAMissingPictureIsAFailure() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("detached-image"))
        let (edit, _) = try picture(store)
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        let api = server.api("detached-image")
        let canvas = canvas(showing: original)
        let versions = await LinkedImageVersions.link(try #require(canvas.nodesByID["img"]), editedIn: "glimmer", api: api, canvas: canvas,
                                                      originalSize: CGSize(width: 40, height: 20), projectId: "p")
        // Linked: the project's own save stores the node.
        try await versions.save(edit.file, workspaceId: "w")
        #expect(!server.requests.contains("PATCH /api/projects/p/canvas"))
        // The project has closed: the node is stored here.
        let saved = try await versions.save(edit.file, workspaceId: "w", detached: { true })
        #expect(server.requests.last == "PATCH /api/projects/p/canvas" && canvas.nodesByID["img"]?.url == saved.url)
        // The picture left the canvas: the save has not come back.
        canvas.remove(["img"])
        await #expect(throws: UnreturnedEditReturn.Failure.targetGone) { try await versions.save(edit.file, workspaceId: "w") }
    }
}
