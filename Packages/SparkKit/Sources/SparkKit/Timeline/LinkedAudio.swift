import Foundation

// MARK: - Linked audio when shots move

/// What the server did with audio linked to moving shots (a shot move or a scene reorder):
/// clips that would have overlapped another clip in their track went to another track, or to
/// a track the move made. `undo` puts it all back.
public struct LinkedAudioMoves: Codable, Sendable, Equatable {
    public struct Retrack: Codable, Sendable, Equatable {
        public var clipId: String
        public var fromTrackId: String
        public var toTrackId: String
        public init(clipId: String, fromTrackId: String, toTrackId: String) {
            self.clipId = clipId; self.fromTrackId = fromTrackId; self.toTrackId = toTrackId
        }
    }

    public var retracked: [Retrack]
    public var createdTracks: [TimelineTrack]
    public var removedTracks: [String]

    public init(retracked: [Retrack] = [], createdTracks: [TimelineTrack] = [], removedTracks: [String] = []) {
        self.retracked = retracked; self.createdTracks = createdTracks; self.removedTracks = removedTracks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        retracked = try c.decodeIfPresent([Retrack].self, forKey: .retracked) ?? []
        createdTracks = try c.decodeIfPresent([TimelineTrack].self, forKey: .createdTracks) ?? []
        removedTracks = try c.decodeIfPresent([String].self, forKey: .removedTracks) ?? []
    }

    /// What the move back sends: the clips back in their old tracks, the new tracks removed.
    /// `liveClip`/`liveTrack` give the ids things have now (an undo may have made them again).
    public func undo(liveClip: (String) -> String = { $0 }, liveTrack: (String) -> String = { $0 }) -> TrackRestore {
        TrackRestore(clipTracks: Dictionary(retracked.map { (liveClip($0.clipId), liveTrack($0.fromTrackId)) }, uniquingKeysWith: { a, _ in a }),
                     removeTracks: createdTracks.map { liveTrack($0.id) })
    }
}

/// The undo of a move: the server puts these clips in these tracks instead of choosing, and
/// removes these tracks if they are empty afterwards. An empty restore still means "do not
/// choose" (so a move back is exact).
public struct TrackRestore: Codable, Sendable, Equatable {
    public var clipTracks: [String: String]
    public var removeTracks: [String]
    public init(clipTracks: [String: String] = [:], removeTracks: [String] = []) {
        self.clipTracks = clipTracks; self.removeTracks = removeTracks
    }
}

/// A shot after a move, with what happened to its linked audio (nil from an older server).
public struct ShotMoveResult: Decodable, Sendable {
    public var shot: Shot
    public var linkedAudio: LinkedAudioMoves?
    enum CodingKeys: String, CodingKey { case linkedAudio }
    public init(from decoder: Decoder) throws {
        shot = try Shot(from: decoder)
        linkedAudio = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(LinkedAudioMoves.self, forKey: .linkedAudio)
    }
}

public enum LinkedAudio {
    /// The locked tracks that hold audio linked to these shots: a move of them is refused
    /// until those tracks are unlocked. In track order.
    public static func lockedTracks(for shotIds: Set<String>, clips: [AudioTrack], tracks: [TimelineTrack]) -> [TimelineTrack] {
        let ids = Set(clips.filter { $0.linkedShotId.map(shotIds.contains) == true }.compactMap(\.trackId))
        return TimelineTrack.ordered(tracks).filter { $0.locked && ids.contains($0.id) }
    }

    /// The shots that move when a story's scenes go from `old` to `new` order: those of every
    /// scene whose place changed (as the server counts them).
    public static func movingShots(from old: [String], to new: [String], shots: (String) -> [Shot]) -> Set<String> {
        Set(new.enumerated().filter { i, id in !old.indices.contains(i) || old[i] != id }.flatMap { shots($0.element).map(\.id) })
    }

    /// What the timeline offers when a move is refused for a locked track.
    public static func unlockOfferTitle(_ tracks: [TimelineTrack]) -> String {
        if tracks.count == 1 { return L("linkedAudio.locked.one", tracks[0].name) }
        return L("linkedAudio.locked.many", TimelineTrack.quotedNames(tracks))
    }

    public static func unlockOfferButton(_ tracks: [TimelineTrack]) -> String {
        tracks.count == 1 ? L("linkedAudio.unlock.move.one") : L("linkedAudio.unlock.move.many")
    }
}

public extension APIClient {
    /// Moves a shot to `position` (0-based) in `sceneId` (its own scene if nil); the server
    /// renumbers both scenes, linked audio follows the shot and goes to another track where it
    /// would overlap. `restore` is for undo (the tracks are put back, nothing is chosen).
    func moveShot(_ id: String, toScene sceneId: String?, position: Int?, restore: TrackRestore? = nil) async throws -> ShotMoveResult {
        struct Body: Encodable { let sceneId: String?; let position: Int?; let restoreTracks: TrackRestore? }
        return try await patch("/api/shots/\(id)", Body(sceneId: sceneId, position: position, restoreTracks: restore))
    }

    /// Sets a shot's length. The shots after it move, and the server puts their linked audio
    /// in another track where it would now overlap (as for a move). Refused (423
    /// `track_locked`) when it would shift linked audio in a locked track. `restore` is for undo.
    func setShotDuration(_ id: String, _ duration: Double, restore: TrackRestore? = nil) async throws -> ShotMoveResult {
        struct Body: Encodable { let duration: Double; let restoreTracks: TrackRestore? }
        return try await patch("/api/shots/\(id)", Body(duration: duration, restoreTracks: restore))
    }

    /// Sets the order of a story's scenes (exactly the story's scenes, each once), with the
    /// same handling of linked audio as a shot move.
    @discardableResult
    func setSceneOrder(storyId: String, sceneIds: [String], restore: TrackRestore? = nil) async throws -> LinkedAudioMoves {
        struct Body: Encodable { let sceneIds: [String]; let restoreTracks: TrackRestore? }
        struct Reply: Decodable { let linkedAudio: LinkedAudioMoves? }
        let reply: Reply = try await put("/api/stories/\(storyId)/scene-order", Body(sceneIds: sceneIds, restoreTracks: restore))
        return reply.linkedAudio ?? LinkedAudioMoves()
    }
}

// MARK: - One undo step: unlock (if asked), move, and back

/// A shot move, scene reorder or shot length change as one undo step, with its linked audio. `perform` unlocks the
/// tracks in `unlock` first (the user chose "Lås upp spåret och flytta" or "… och ändra"), then moves; `undo`
/// moves back with the tracks restored exactly (clips back where they were, tracks the move
/// made removed) and locks those tracks again. A redo moves again; tracks it makes again get
/// new ids, reported through `onTrackRemade`.
@MainActor
public final class LinkedAudioMoveEdit {
    public struct Place: Sendable, Equatable {
        public var sceneId: String
        public var index: Int
        public init(sceneId: String, index: Int) { self.sceneId = sceneId; self.index = index }
    }

    public enum Move: Sendable, Equatable {
        case shot(id: String, from: Place, to: Place)
        case scenes(storyId: String, from: [String], to: [String])
        /// A new length (seconds): the shots after it move with their linked audio.
        case length(id: String, from: Double, to: Double)
    }

    public let move: Move
    public let unlock: [String]
    public private(set) var result: LinkedAudioMoves?
    /// Whether the move is in effect (so an undo has something to take back).
    public private(set) var done = false
    public var liveClip: (String) -> String = { $0 }
    public var liveTrack: (String) -> String = { $0 }
    public var onTrackRemade: (_ old: String, _ new: String) -> Void = { _, _ in }

    private let store: ProjectStore
    private let api: APIClient

    public init(_ move: Move, unlock: [String] = [], store: ProjectStore, api: APIClient) {
        self.move = move
        self.unlock = unlock
        self.store = store
        self.api = api
    }

    public func perform() async throws {
        for id in unlock { _ = try await api.updateTimelineTrack(liveTrack(id), TrackPatch(locked: false)) }
        do {
            let previous = result
            let moves: LinkedAudioMoves
            switch move {
            case .shot(let id, _, let to): moves = try await store.moveShotWithAudio(id, toScene: to.sceneId, at: to.index)
            case .scenes(let storyId, _, let to): moves = try await store.setSceneOrderWithAudio(to, in: storyId)
            case .length(let id, _, let to): moves = try await store.setShotDurationWithAudio(id, to)
            }
            if let previous {
                for (old, new) in zip(previous.createdTracks, moves.createdTracks) { onTrackRemade(old.id, new.id) }
            }
            result = moves
            done = true
        } catch {
            // Refused: the tracks this step unlocked are locked again, so nothing changed.
            for id in unlock { _ = try? await api.updateTimelineTrack(liveTrack(id), TrackPatch(locked: true)) }
            throw error
        }
    }

    public func undo() async throws {
        guard done else { return }
        done = false
        let restore = (result ?? LinkedAudioMoves()).undo(liveClip: liveClip, liveTrack: liveTrack)
        switch move {
        case .shot(let id, let from, _): _ = try await store.moveShotWithAudio(id, toScene: from.sceneId, at: from.index, restore: restore)
        case .scenes(let storyId, let from, _): _ = try await store.setSceneOrderWithAudio(from, in: storyId, restore: restore)
        case .length(let id, let from, _): _ = try await store.setShotDurationWithAudio(id, from, restore: restore)
        }
        for id in unlock { _ = try await api.updateTimelineTrack(liveTrack(id), TrackPatch(locked: true)) }
    }
}

// MARK: - Empty scenes on the scene row

/// A scene of the story without shots, shown on the scene row after the last shot so a shot
/// can be dropped into it. `start`/`end` in seconds at the current zoom.
public struct EmptySceneSlot: Sendable, Equatable, Identifiable {
    public var sceneId: String
    public var start: Double
    public var end: Double
    public var id: String { sceneId }
    public init(sceneId: String, start: Double, end: Double) { self.sceneId = sceneId; self.start = start; self.end = end }
}

public extension TimelineLayout {
    /// The story's scenes (in story order) that have no shots on this timeline, one slot each
    /// after the last shot: `width` seconds wide with `gap` before each.
    func emptyScenes(_ storySceneIds: [String], width: Double, gap: Double) -> [EmptySceneSlot] {
        let used = Set(scenes.map(\.sceneId))
        var t = shots.last?.end ?? 0
        return storySceneIds.filter { !used.contains($0) }.map { id in
            t += gap
            defer { t += width }
            return EmptySceneSlot(sceneId: id, start: t, end: t + width)
        }
    }

    /// Where a shot dragged with its centre to `center` (seconds) goes: the empty scene under
    /// it (as its only shot), or the scene the centre lands in and the place among that
    /// scene's other shots. Before the first scene is the first scene; after the last, the last.
    func dropPlace(for shotId: String, center: Double, emptyScenes: [EmptySceneSlot] = []) -> LinkedAudioMoveEdit.Place? {
        if let slot = emptyScenes.first(where: { center >= $0.start && center < $0.end }) {
            return .init(sceneId: slot.sceneId, index: 0)
        }
        guard let first = scenes.first, let last = scenes.last else { return nil }
        let span = scenes.first { center >= $0.start && center < $0.end } ?? (center < first.start ? first : last)
        let others = shots.filter { $0.shot.sceneId == span.sceneId && $0.id != shotId }
        return .init(sceneId: span.sceneId, index: others.filter { $0.start + $0.duration / 2 < center }.count)
    }
}
