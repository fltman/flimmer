import Foundation
import Testing
@testable import SparkKit

/// ⌘Z after deleting audio clips puts each one back as it was. Before, the timeline uploaded the
/// kept file again with a new id and without `sourceTrackId`, so a take came back as a clip of
/// its own: no longer a take of its original.
@Suite struct DeletedAudioRestoreTests {
    /// A made-up server: what the undo asks for, and the clips it has.
    final class Server: DeletedAudioRestoring, @unchecked Sendable {
        struct Upload: Equatable { var id: String; var sourceTrackId: String?; var trackId: String?; var offset: Double?; var kept: Bool }
        let keepsIds: Bool
        let lock = NSLock()
        var uploads: [Upload] = []
        var states: [String: AudioClipState] = [:]
        var made = 0
        init(keepsIds: Bool) { self.keepsIds = keepsIds }

        private func clip(_ id: String, _ source: String?, _ track: String?) -> AudioTrack {
            var t = AudioTrack(id: id, duration: 2, trackId: track)
            t.sourceTrackId = source
            return t
        }
        func uploadAudio(_ file: URL, sceneId: String?, sourceTrackId: String?, timelineOffset: Double?, trackId: String?) async throws -> AudioTrack {
            lock.withLock {
                made += 1
                let id = "new-\(made)"
                uploads.append(Upload(id: id, sourceTrackId: sourceTrackId, trackId: trackId, offset: timelineOffset, kept: false))
                return clip(id, sourceTrackId, trackId)
            }
        }
        func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String) async throws -> AudioTrack {
            lock.withLock {
                uploads.append(Upload(id: id, sourceTrackId: sourceTrackId, trackId: trackId, offset: timelineOffset, kept: true))
                return clip(id, sourceTrackId, trackId)
            }
        }
        func setAudioState(_ id: String, _ state: AudioClipState) async throws {
            lock.withLock { states[id] = state }
        }
        var relinked: [String: [String]] = [:]
        func relinkTakes(_ takes: [String], to original: String) async throws {
            lock.withLock { relinked[original, default: []] += takes }
        }
    }

    static let file = URL(fileURLWithPath: "/nowhere/Repliken.wav")

    /// The muted original of a take, linked to a shot, and its take on another track.
    static func originalAndTake() -> (original: DeletedAudioClip, take: DeletedAudioClip) {
        var original = AudioTrack(id: "orig", duration: 4, timelineOffset: 2, linkedShotId: "shot-1", clipRelativeOffset: 0.5, trackId: "t1")
        original.muted = true
        var take = AudioTrack(id: "take", duration: 4, timelineOffset: 2.5, trackId: "t2")
        take.sourceTrackId = "orig"
        take.muted = false
        return (DeletedAudioClip(original, name: "Repliken.wav"), DeletedAudioClip(take, name: "Repliken (Jämmer).wav"))
    }

    @Test func aDeletedTakeComesBackAsATakeOfItsOriginal() async {
        let (_, take) = Self.originalAndTake()
        let server = Server(keepsIds: true)
        let restored = await DeletedAudioRestore.restoreAll([.init(clip: take, file: Self.file)], on: server, exists: { $0 == "orig" })
        #expect(restored.failure == nil)
        #expect(restored.ids == ["take": "take"], "the id it had")
        #expect(server.uploads == [.init(id: "take", sourceTrackId: "orig", trackId: "t2", offset: 2.5, kept: true)])
        #expect(server.states["take"]?.muted == false && server.states["take"]?.trackId == "t2")
    }

    @Test func anOriginalAndItsTakeDeletedTogetherComeBackLinkedMutedAndOnTheirShot() async {
        let (original, take) = Self.originalAndTake()
        // Without ids from the server: new ids, and the take points at its original's new one.
        let server = Server(keepsIds: false)
        let items = [DeletedAudioRestore.Item(clip: take, file: Self.file), .init(clip: original, file: Self.file)]
        let restored = await DeletedAudioRestore.restoreAll(items, on: server, exists: { _ in false })
        #expect(restored.failure == nil)
        #expect(server.uploads.map(\.id) == ["new-1", "new-2"], "the original first")
        #expect(restored.ids == ["orig": "new-1", "take": "new-2"])
        #expect(server.uploads[1].sourceTrackId == "new-1")
        let state = server.states["new-1"]
        #expect(state?.muted == true, "the original is still muted for everyone")
        #expect(state?.linkedShotId == "shot-1" && state?.clipRelativeOffset == 0.5, "and follows its shot")
    }

    /// A take restored after an earlier undo gave its original a new id finds it by that id;
    /// a take whose original is gone comes back without the link (the server would refuse it).
    @Test func theOriginalByTheIdItHasNowOrNoLink() async {
        let (_, take) = Self.originalAndTake()
        let server = Server(keepsIds: true)
        _ = await DeletedAudioRestore.restoreAll([.init(clip: take, file: Self.file)], on: server,
                                                 live: { $0 == "orig" ? "orig-again" : $0 }, exists: { $0 == "orig-again" })
        #expect(server.uploads.last?.sourceTrackId == "orig-again")
        _ = await DeletedAudioRestore.restoreAll([.init(clip: take, file: Self.file)], on: server, exists: { _ in false })
        #expect(server.uploads.last?.sourceTrackId == nil)
    }

    /// A file that is not a WAV goes up as a form upload (no id to give).
    @Test func notAWAVGetsANewId() async {
        let (_, take) = Self.originalAndTake()
        let server = Server(keepsIds: true)
        let restored = await DeletedAudioRestore.restoreAll([.init(clip: take, file: URL(fileURLWithPath: "/nowhere/a.mp3"))], on: server,
                                                            exists: { _ in true })
        #expect(restored.ids == ["take": "new-1"] && server.uploads.first?.kept == false && server.uploads.first?.sourceTrackId == "orig")
    }

    /// An original deleted while its take stays: the delete cleared the take's link on the server
    /// (ON DELETE SET NULL), and the undo links it to the original again, by the id the original
    /// has now.
    @Test func aTakeThatStayedIsLinkedToItsOriginalAgain() async {
        let (originalClip, _) = Self.originalAndTake()
        var original = AudioTrack(id: "orig", duration: 4, timelineOffset: 2, trackId: "t1")
        original.muted = true
        var take = AudioTrack(id: "take", duration: 4, timelineOffset: 2.5, trackId: "t2")
        take.sourceTrackId = "orig"
        let other = AudioTrack(id: "other", duration: 1)
        let deleted = DeletedAudioClip(original, name: originalClip.name, others: [take, other])
        #expect(deleted.keptTakes == ["take"], "only its takes, of the clips that stay")
        #expect(DeletedAudioClip(original, name: "x").keptTakes.isEmpty)

        // With ids from the server: back as "orig", the take linked to it.
        let server = Server(keepsIds: true)
        let restored = await DeletedAudioRestore.restoreAll([.init(clip: deleted, file: Self.file)], on: server, exists: { $0 == "take" })
        #expect(restored.failure == nil && restored.ids == ["orig": "orig"])
        #expect(server.relinked == ["orig": ["take"]])
        // Without: a new id, and the take (by the id it has now) is linked to that one.
        let fresh = Server(keepsIds: false)
        _ = await DeletedAudioRestore.restoreAll([.init(clip: deleted, file: Self.file)], on: fresh,
                                                 live: { $0 == "take" ? "take-again" : $0 }, exists: { $0 == "take-again" })
        #expect(fresh.relinked == ["new-1": ["take-again"]])
        // A take that is gone meanwhile is not asked for.
        let gone = Server(keepsIds: true)
        _ = await DeletedAudioRestore.restoreAll([.init(clip: deleted, file: Self.file)], on: gone, exists: { _ in false })
        #expect(gone.relinked.isEmpty)
    }
}
