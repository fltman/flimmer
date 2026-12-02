import Foundation
import Testing
@testable import SparkKit

/// Timeline tracks: the rows clips sit in, what the preview plays (mute, solo, volume),
/// room in a track, and the server's first tracks matching the app's old lane packing.
@Suite(.swedish) struct TimelineTracksTests {
    // MARK: The server packs like the app

    struct Fixture: Decodable {
        struct Case: Decodable {
            struct Timeline: Decodable {
                struct S: Decodable { let id: String; let sceneId: String; let duration: Double? }
                let sceneIds: [String]
                let shots: [S]
            }
            struct C: Decodable {
                let id: String; let sceneId: String?; let linkedShotId: String?; let clipRelativeOffset: Double?
                let timelineOffset: Double?; let startTime: Double?; let endTime: Double?; let duration: Double?
                let createdAt: String
            }
            let name: String
            let timeline: Timeline
            let clips: [C]
            let lanes: [String: Int]
            let laneCount: Int
        }
        let cases: [Case]
    }

    /// `Fixtures/audio-lanes.json` is the same file as the server's test fixture: the server
    /// makes a project's first tracks with this packing, so both must agree on every case.
    @Test func lanePackingMatchesTheServersFixture() throws {
        let url = try #require(Bundle.module.url(forResource: "audio-lanes", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        #expect(fixture.cases.count >= 6)
        for c in fixture.cases {
            let shots = c.timeline.shots.enumerated().map { i, s in
                Shot(id: s.id, sceneId: s.sceneId, name: s.id, duration: s.duration, sortOrder: i)
            }
            let clips = c.clips.map { c in
                AudioTrack(id: c.id, duration: c.duration ?? 0, startTime: c.startTime ?? 0, endTime: c.endTime ?? 0,
                           timelineOffset: c.timelineOffset ?? 0, linkedShotId: c.linkedShotId,
                           clipRelativeOffset: c.clipRelativeOffset, sceneId: c.sceneId, createdAt: c.createdAt)
            }
            let visible = TimelineLayout.visibleClips(clips, sceneIds: Set(c.timeline.sceneIds))
            let layout = TimelineLayout(shots: shots, tracks: visible)
            let lanes = Dictionary(layout.audio.map { ($0.id, $0.lane) }, uniquingKeysWith: { a, _ in a })
            #expect(lanes == c.lanes, "\(c.name)")
            #expect(layout.laneCount == c.laneCount, "\(c.name)")
        }
    }

    // MARK: Rows are tracks

    @Test func clipsSitInTheirTracksRowInTrackOrder() {
        let lanes = [TimelineTrack(id: "B", name: "Musik", position: 1), TimelineTrack(id: "A", name: "Dialog", position: 0)]
        let clips = [
            AudioTrack(id: "1", duration: 2, timelineOffset: 0, trackId: "B"),
            AudioTrack(id: "2", duration: 2, timelineOffset: 1, trackId: "A"),
            AudioTrack(id: "3", duration: 2, timelineOffset: 5, trackId: nil),     // not placed yet: first row
        ]
        let layout = TimelineLayout(shots: [], tracks: clips, lanes: lanes)
        #expect(layout.lanes.map(\.id) == ["A", "B"])
        #expect(layout.laneCount == 2)
        #expect(Dictionary(layout.audio.map { ($0.id, $0.lane) }, uniquingKeysWith: { a, _ in a }) == ["1": 1, "2": 0, "3": 0])
        #expect(layout.occupied(excluding: ["3"]) == [
            .init(start: 0, end: 2, trackId: "B"), .init(start: 1, end: 3, trackId: "A"),
        ])
        // An empty track still has its row.
        #expect(TimelineLayout(shots: [], tracks: [], lanes: lanes).laneCount == 2)
    }

    @Test func movingAndNamingTracks() {
        let tracks = (0..<4).map { TimelineTrack(id: "t\($0)", name: "Ljud \($0 + 1)", position: $0) }
        #expect(TimelineTrack.moving("t3", to: 0, in: tracks).map(\.id) == ["t3", "t0", "t1", "t2"])
        #expect(TimelineTrack.moving("t0", to: 9, in: tracks).map(\.position) == [0, 1, 2, 3])
        #expect(TimelineTrack.moving("t0", to: 9, in: tracks).last?.id == "t0")
        #expect(TimelineTrack.nextName(after: tracks) == "Ljud 5")
        #expect(TimelineTrack.nextName(after: [TimelineTrack(id: "x", name: "Ljud 2", position: 0)]) == "Ljud 3")
        let patch = TrackPatch(name: "Dialog", muted: true, volume: 1.4)
        #expect(patch.volume == 1, "volume is kept within 0…1")
        #expect(patch.undoing(tracks[0]) == TrackPatch(name: "Ljud 1", muted: false, volume: 1))
        #expect(tracks[0].applying(patch).name == "Dialog" && tracks[0].applying(patch).muted)
        #expect(TrackPatch().isEmpty && !patch.isEmpty)
    }

    @Test func trackPatchSendsOnlyWhatChangesAndNeverSolo() throws {
        let json = String(decoding: try JSONEncoder().encode(TrackPatch(muted: true)), as: UTF8.self)
        #expect(json == #"{"muted":true}"#)
        let track = try JSONDecoder().decode(TimelineTrack.self, from: Data(#"{"id":"t","projectId":"p","name":"Ljud 1","position":0,"muted":false,"locked":true,"volume":0.5,"solo":true}"#.utf8))
        #expect(track.locked && track.volume == 0.5)
        let encoded = String(decoding: try JSONEncoder().encode(track), as: UTF8.self)
        #expect(!encoded.contains("solo"))
    }

    // MARK: What the preview plays

    @Test func muteSoloAndClipMuteDecideWhatIsHeard() {
        let tracks = [TimelineTrack(id: "A", name: "A", position: 0), TimelineTrack(id: "B", name: "B", position: 1, muted: true),
                      TimelineTrack(id: "C", name: "C", position: 2, volume: 0.5)]
        let a = AudioTrack(id: "a", duration: 1, trackId: "A")
        let b = AudioTrack(id: "b", duration: 1, trackId: "B")
        let c = AudioTrack(id: "c", duration: 1, trackId: "C")
        var mix = TimelineMix(tracks: tracks)
        #expect([a, b, c].map(mix.isAudible) == [true, false, true])
        // Any solo: only soloed tracks play (and a muted track stays silent even when soloed).
        mix = TimelineMix(tracks: tracks, soloed: ["C"])
        #expect([a, b, c].map(mix.isAudible) == [false, false, true])
        mix = TimelineMix(tracks: tracks, soloed: ["B", "C"])
        #expect([a, b, c].map(mix.isAudible) == [false, false, true])
        // A clip's own mute (local, preview-only).
        mix = TimelineMix(tracks: tracks, mutedClips: ["a"])
        #expect([a, b, c].map(mix.isAudible) == [false, false, true])
        // A solo on a track that is gone counts for nothing.
        #expect(TimelineMix(tracks: tracks, soloed: ["gone"]).isAudible(a))
        // A clip without a track plays unless something is soloed.
        let loose = AudioTrack(id: "x", duration: 1)
        #expect(TimelineMix(tracks: tracks).isAudible(loose) && !TimelineMix(tracks: tracks, soloed: ["A"]).isAudible(loose))
    }

    @Test func trackVolumeMultipliesTheClipsGain() {
        let tracks = [TimelineTrack(id: "C", name: "C", position: 0, volume: 0.5)]
        var clip = AudioTrack(id: "c", duration: 4, trackId: "C")
        clip.volume = 0.8
        clip.fadeIn = 2
        let mix = TimelineMix(tracks: tracks)
        #expect(abs(mix.gain(clip, at: 3) - 0.4) < 1e-9)
        #expect(abs(mix.gain(clip, at: 1) - 0.2) < 1e-9)   // half-way through the fade
        #expect(mix.trackVolume(nil) == 1)
    }

    @Test func theRenderMixIgnoresSoloAndClipMutes() {
        let tracks = [TimelineTrack(id: "A", name: "A", position: 0), TimelineTrack(id: "B", name: "B", position: 1, muted: true)]
        let local = TimelineMix(tracks: tracks, soloed: ["A"], mutedClips: ["a"]).render
        #expect(local.soloed.isEmpty && local.mutedClips.isEmpty)
        #expect(local.isAudible(track: "A") && !local.isAudible(track: "B"))
    }

    @Test func soloIsKeptPerProjectOnThisMac() throws {
        let defaults = try #require(UserDefaults(suiteName: "TimelineTracksTests.solo"))
        defer { defaults.removePersistentDomain(forName: "TimelineTracksTests.solo") }
        TimelineSolo.save(["A", "B"], projectId: "p1", defaults: defaults)
        #expect(TimelineSolo.load(projectId: "p1", defaults: defaults) == ["A", "B"])
        #expect(TimelineSolo.load(projectId: "p2", defaults: defaults).isEmpty)
        TimelineSolo.save([], projectId: "p1", defaults: defaults)
        #expect(defaults.object(forKey: TimelineSolo.key(projectId: "p1")) == nil)
    }

    // MARK: Room in a track

    @Test func aClipThatFitsStaysWhereItWasDropped() {
        let others: [TrackPlacement.Occupied] = [.init(start: 0, end: 2, trackId: "A"), .init(start: 5, end: 8, trackId: "A")]
        #expect(TrackPlacement.shift([.init(id: "x", start: 2, length: 3, trackId: "A")], among: others) == 0)
        // Overlapping a clip in another track does not matter.
        #expect(TrackPlacement.shift([.init(id: "x", start: 0, length: 1, trackId: "B")], among: others) == 0)
    }

    @Test func aClipOnAnotherGoesToTheNearestFreeSpot() {
        let others: [TrackPlacement.Occupied] = [.init(start: 0, end: 2, trackId: "A"), .init(start: 5, end: 8, trackId: "A")]
        // Just over the first clip's end: after it.
        #expect(TrackPlacement.shift([.init(id: "x", start: 1.5, length: 1, trackId: "A")], among: others) == 0.5)
        // Just over the next clip's start: before it.
        #expect(TrackPlacement.shift([.init(id: "x", start: 4.5, length: 1, trackId: "A")], among: others) == -0.5)
        // Too long for the gap: after the last clip.
        #expect(TrackPlacement.shift([.init(id: "x", start: 3, length: 4, trackId: "A")], among: others) == 5)
        // Never before the start of the timeline.
        #expect(TrackPlacement.shift([.init(id: "x", start: 0.5, length: 1.8, trackId: "A")], among: others) == 1.5)
    }

    @Test func aGroupMovesTogetherToRoomForAll() {
        let others: [TrackPlacement.Occupied] = [.init(start: 4, end: 6, trackId: "A"), .init(start: 0, end: 1, trackId: "B")]
        let group: [TrackPlacement.Moving] = [.init(id: "x", start: 3, length: 1.5, trackId: "A"), .init(id: "y", start: 0.5, length: 1, trackId: "B")]
        let shift = TrackPlacement.shift(group, among: others)
        #expect(TrackPlacement.fits(group.map { var m = $0; m.start += shift; return m }, among: others))
        #expect(shift == 3)   // the nearest shift where both fit
    }

    // MARK: Clip state and events

    @Test func clipStateCarriesItsTrack() throws {
        var clip = AudioTrack(id: "c", duration: 3, trackId: "A")
        var state = clip.clipState
        #expect(state.trackId == "A")
        state.trackId = "B"
        clip.apply(state)
        #expect(clip.trackId == "B")
        let json = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        #expect(json.contains(#""trackId":"B""#))
        state.trackId = nil
        #expect(!String(decoding: try JSONEncoder().encode(state), as: UTF8.self).contains("trackId"), "older servers get no trackId")
    }

    @Test func trackAndShotEventsDecode() {
        let tracks = Data(#"{"type":"tracks:changed","payload":{"projectId":"p1","trackId":"t"}}"#.utf8)
        guard case .tracksChanged(let project)? = EventSocket.decode(tracks) else { Issue.record("tracks:changed"); return }
        #expect(project == "p1")
        let shots = Data(#"{"type":"shots:changed","payload":{"projectId":"p1","sceneIds":["a","b"]}}"#.utf8)
        guard case .shotsChanged(let p, let sceneIds)? = EventSocket.decode(shots) else { Issue.record("shots:changed"); return }
        #expect(p == "p1" && sceneIds == ["a", "b"])
    }

    @Test func lockedAndTrackWithClipsErrors() {
        #expect(APIError.server(status: 423, message: "track_locked").isTrackLocked)
        #expect(!APIError.server(status: 400, message: "x").isTrackLocked)
        #expect(APIError.server(status: 409, message: "track_has_clips").isTrackWithClips)
        #expect(TimelineTrack.lockedMessage("Musik").contains("Musik"))
    }
}

/// Track edits are single undo steps whose undo puts the shared state back.
@MainActor
@Suite struct TimelineTrackUndoTests {
    @Test func aTrackEditUndoesToWhatItWas() async {
        let m = UndoManager()
        m.groupsByEvent = false
        let history = EditHistory()
        var server = [TimelineTrack(id: "A", name: "Ljud 1", position: 0), TimelineTrack(id: "B", name: "Ljud 2", position: 1)]
        func save(_ id: String, _ patch: TrackPatch) {
            if let p = patch.position { server = TimelineTrack.moving(id, to: p, in: server) }
            var fields = patch; fields.position = nil
            server = server.map { $0.id == id ? $0.applying(fields) : $0 }
        }
        let patch = TrackPatch(position: 0, muted: true, locked: true, volume: 0.3)
        let undo = patch.undoing(server[1])
        m.beginUndoGrouping()
        history.perform("Ändra spår", undoManager: m, perform: { save("B", patch) }, undo: { save("B", undo) })
        m.endUndoGrouping()
        await history.idle()
        #expect(server.map(\.id) == ["B", "A"] && server[0].muted && server[0].locked && server[0].volume == 0.3)
        m.undo()
        await history.idle()
        #expect(server.map(\.id) == ["A", "B"] && !server[1].muted && !server[1].locked && server[1].volume == 1)
        m.redo()
        await history.idle()
        #expect(server.map(\.id) == ["B", "A"])
    }
}

/// Removing a track sends its target as a real query parameter.
@Suite struct TrackRemovalRequestTests {
    final class Seen: @unchecked Sendable { var urls: [URL] = []; var bodies: [Data?] = [] }

    @Test func moveClipsToIsAQueryParameter() async throws {
        let seen = Seen()
        StubProtocol.setHandler({ r in seen.urls.append(r.url!); seen.bodies.append(FakeShotServer.bodyData(r)); return (200, #"{"data":{"success":true}}"#) }, host: "tracks-delete")
        let api = APIClient(baseURL: URL(string: "http://tracks-delete")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        try await api.deleteTimelineTrack("t1", moveClipsTo: "t2")
        try await api.deleteTimelineTrack("t3")
        #expect(seen.urls.map(\.path) == ["/api/timeline-tracks/t1", "/api/timeline-tracks/t3"])
        #expect(seen.urls.first?.query == "moveClipsTo=t2")
        #expect(seen.urls.last?.query == nil)
        // No body at all: a JSON "null" is refused by the server's body parser.
        #expect(seen.bodies.allSatisfy { $0 == nil || $0!.isEmpty })
    }
}

/// Every API call tells the server how to name a track it makes itself, in the app's language
/// (server `lib/track-names.ts`); a media request does not carry it.
@Suite struct TrackNameHeaderTests {
    final class Seen: @unchecked Sendable { var headers: [String?] = [] }

    func headers(host: String) async throws -> [String?] {
        let seen = Seen()
        StubProtocol.setHandler({ r in seen.headers.append(r.value(forHTTPHeaderField: TimelineTrack.nameHeader)); return (200, #"{"data":[]}"#) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        _ = try await api.timelineTracks(projectId: "p1")
        let _: [TimelineTrack] = try await api.sendRaw("POST", "/api/projects/p1/audio/upload", body: Data(), contentType: "multipart/form-data; boundary=x")
        #expect(api.mediaRequest(for: URL(string: "http://\(host)/uploads/a.wav")!).value(forHTTPHeaderField: TimelineTrack.nameHeader) == nil)
        return seen.headers
    }

    @Test(.english) func englishAppAsksForAudioN() async throws {
        #expect(try await headers(host: "track-name-en") == ["Audio%20%7Bn%7D", "Audio%20%7Bn%7D"])
    }

    @Test(.swedish) func swedishAppAsksForLjudN() async throws {
        #expect(try await headers(host: "track-name-sv") == ["Ljud%20%7Bn%7D", "Ljud%20%7Bn%7D"])
    }
}

/// Moving a shot into another scene: both scenes renumber locally at once.
@MainActor
@Suite struct ShotMoveAcrossScenesTests {
    @Test func aShotMovesIntoAnotherSceneAndBack() async {
        let server = FakeShotServer()
        for (i, id) in ["a", "b", "c"].enumerated() { server.seed(id, scene: "sc1", order: i) }
        server.seed("x", scene: "sc2", order: 0)
        StubProtocol.setHandler({ server.handle($0) }, host: "ps-move-across")
        let api = APIClient(baseURL: URL(string: "http://ps-move-across")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        #expect(await store.moveShot("b", toScene: "sc2", at: 0))
        #expect(store.shots(in: "sc1").map(\.id) == ["a", "c"] && store.shots(in: "sc1").map(\.sortOrder) == [0, 1])
        #expect(store.shots(in: "sc2").map(\.id) == ["b", "x"] && store.shots(in: "sc2").map(\.sortOrder) == [0, 1])
        #expect(store.place(of: "b")?.sceneId == "sc2")
        let sent = server.patches.last
        #expect(sent?.0 == "b" && sent?.1["sceneId"] as? String == "sc2" && sent?.1["position"] as? Int == 0)
        // Back where it was (what undo does).
        #expect(await store.moveShot("b", toScene: "sc1", at: 1))
        #expect(store.shots(in: "sc1").map(\.id) == ["a", "b", "c"])
        #expect(store.shots(in: "sc2").map(\.id) == ["x"])
    }
}
