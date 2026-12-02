import Foundation

/// A track on the timeline ("Ljud 1"…): the row audio clips sit in. Name, order, mute, lock
/// and volume are saved on the server and shared with everyone in the project; mute and
/// volume also apply to the render. Solo is not here: it is local to each user and only
/// changes what the preview plays (`TimelineSolo`).
public struct TimelineTrack: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var kind: String
    public var name: String
    public var position: Int
    public var muted: Bool
    public var locked: Bool
    /// 0…1, multiplies the volume of every clip in the track.
    public var volume: Double

    public init(id: String, projectId: String = "p", kind: String = "audio", name: String, position: Int,
                muted: Bool = false, locked: Bool = false, volume: Double = 1) {
        self.id = id
        self.projectId = projectId
        self.kind = kind
        self.name = name
        self.position = position
        self.muted = muted
        self.locked = locked
        self.volume = volume
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "audio"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
    }

    /// The tracks in the order the timeline shows them.
    public static func ordered(_ tracks: [TimelineTrack]) -> [TimelineTrack] {
        tracks.enumerated().sorted { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }.map(\.element)
    }

    /// The order after moving `id` to `index` (0-based), as the server renumbers it.
    public static func moving(_ id: String, to index: Int, in tracks: [TimelineTrack]) -> [TimelineTrack] {
        var list = ordered(tracks)
        guard let from = list.firstIndex(where: { $0.id == id }) else { return list }
        let item = list.remove(at: from)
        list.insert(item, at: min(max(0, index), list.count))
        for i in list.indices { list[i].position = i }
        return list
    }

    /// A name for a new track: "Ljud n" ("Audio n") with the first free n, in the app's language
    /// when the track is made (the name is the document's: it does not change with the language).
    public static func nextName(after tracks: [TimelineTrack]) -> String {
        let names = Set(tracks.map(\.name))
        var n = tracks.count + 1
        func name(_ n: Int) -> String { L("track.defaultName", Localization.number(Double(n))) }
        while names.contains(name(n)) { n += 1 }
        return name(n)
    }

    /// The header with which every API request tells the server how to name a track it makes
    /// itself (the first tracks from the clips, a new clip's track, the one a shot move makes for
    /// linked audio): server `lib/track-names.ts`. Without it the server names them "Ljud n".
    public static let nameHeader = "X-Flimmer-Track-Name"

    /// "Audio {n}" / "Ljud {n}": the name pattern in the app's language, percent-encoded (a
    /// header carries only ASCII). The server puts the number where `{n}` is.
    public static var nameHeaderValue: String {
        L("track.defaultName", "{n}").addingPercentEncoding(withAllowedCharacters: headerSafe) ?? ""
    }
    private static let headerSafe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    /// Track names as a list for a sentence: "”Ljud 1” och ”Ljud 2”" / "“Audio 1” and “Audio 2”".
    static func quotedNames(_ tracks: [TimelineTrack]) -> String {
        Localization.list(tracks.map { L("track.quoted", $0.name) })
    }
}

/// Fields a track PATCH may change. Only non-nil fields are sent.
public struct TrackPatch: Encodable, Sendable, Equatable {
    public var name: String?
    public var position: Int?
    public var muted: Bool?
    public var locked: Bool?
    public var volume: Double?

    public init(name: String? = nil, position: Int? = nil, muted: Bool? = nil, locked: Bool? = nil, volume: Double? = nil) {
        self.name = name
        self.position = position
        self.muted = muted
        self.locked = locked
        self.volume = volume.map { min(max($0, 0), 1) }
    }

    public var isEmpty: Bool { self == TrackPatch() }

    /// The patch that puts `track`'s fields named in `self` back.
    public func undoing(_ track: TimelineTrack) -> TrackPatch {
        TrackPatch(name: name == nil ? nil : track.name, position: position == nil ? nil : track.position,
                   muted: muted == nil ? nil : track.muted, locked: locked == nil ? nil : track.locked,
                   volume: volume == nil ? nil : track.volume)
    }
}

public extension TimelineTrack {
    func applying(_ patch: TrackPatch) -> TimelineTrack {
        var t = self
        if let v = patch.name { t.name = v }
        if let v = patch.position { t.position = v }
        if let v = patch.muted { t.muted = v }
        if let v = patch.locked { t.locked = v }
        if let v = patch.volume { t.volume = v }
        return t
    }
}

// MARK: - What the preview plays

/// What is heard in the preview: a clip plays unless its track is muted (shared), the clip is
/// muted with its own shared flag, its own local mute is on, or another track is soloed. Standard NLE solo: once any track is soloed
/// only soloed tracks play. Solo is local and preview-only; the render applies the shared
/// track mute and volume and nothing else (`TimelineMix.render`).
public struct TimelineMix: Sendable, Equatable {
    public var tracks: [String: TimelineTrack]
    public var soloed: Set<String>
    public var mutedClips: Set<String>

    public init(tracks: [TimelineTrack], soloed: Set<String> = [], mutedClips: Set<String> = []) {
        self.tracks = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // A solo on a track that no longer exists counts for nothing.
        self.soloed = soloed.intersection(self.tracks.keys)
        self.mutedClips = mutedClips
    }

    public var anySoloed: Bool { !soloed.isEmpty }

    /// Whether the track's clips play in the preview.
    public func isAudible(track id: String?) -> Bool {
        guard let id, let track = tracks[id] else { return !anySoloed }
        if track.muted { return false }
        return !anySoloed || soloed.contains(id)
    }

    /// Whether the clip plays in the preview: not muted with its own shared flag (which the
    /// render follows too), not muted here, and its track audible.
    public func isAudible(_ clip: AudioTrack) -> Bool {
        !clip.isMutedForAll && !mutedClips.contains(clip.id) && isAudible(track: clip.trackId)
    }

    /// The track's volume (1 for a clip without a track).
    public func trackVolume(_ id: String?) -> Double {
        id.flatMap { tracks[$0] }.map { min(max($0.volume, 0), 1) } ?? 1
    }

    /// The clip's level at `elapsed` seconds into it: its volume and fades times its track's volume.
    public func gain(_ clip: AudioTrack, at elapsed: Double) -> Double {
        clip.gain(at: elapsed) * trackVolume(clip.trackId)
    }

    /// The same mix without anything local: what the render does (shared mute and volume).
    public var render: TimelineMix { TimelineMix(tracks: Array(tracks.values)) }
}

/// The tracks soloed in the preview, kept on this Mac per project (never sent anywhere).
public enum TimelineSolo {
    public static func key(projectId: String) -> String { "timelineSolo.\(projectId)" }

    public static func load(projectId: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key(projectId: projectId)) ?? [])
    }

    public static func save(_ soloed: Set<String>, projectId: String, defaults: UserDefaults = .standard) {
        if soloed.isEmpty { defaults.removeObject(forKey: key(projectId: projectId)) }
        else { defaults.set(soloed.sorted(), forKey: key(projectId: projectId)) }
    }
}

// MARK: - Room in a track

/// Clips never overlap within a track. A clip dropped on another one goes to the nearest
/// free spot instead: the smallest extra shift (earlier or later) that leaves every moved
/// clip clear of the clips already in its target track, and nothing before 0.
public enum TrackPlacement {
    public struct Moving: Sendable, Equatable {
        public var id: String
        public var start: Double
        public var length: Double
        public var trackId: String
        public init(id: String, start: Double, length: Double, trackId: String) {
            self.id = id; self.start = start; self.length = length; self.trackId = trackId
        }
    }

    public struct Occupied: Sendable, Equatable {
        public var start: Double
        public var end: Double
        public var trackId: String
        public init(start: Double, end: Double, trackId: String) { self.start = start; self.end = end; self.trackId = trackId }
    }

    static let epsilon = 0.0001

    static func overlaps(_ a: (Double, Double), _ b: (Double, Double)) -> Bool {
        a.0 < b.1 - epsilon && b.0 < a.1 - epsilon
    }

    /// Whether the clips fit where they are.
    public static func fits(_ moving: [Moving], among others: [Occupied]) -> Bool {
        moving.allSatisfy { m in
            m.start >= -epsilon && !others.contains { $0.trackId == m.trackId && overlaps((m.start, m.start + m.length), ($0.start, $0.end)) }
        }
    }

    /// The extra shift (seconds) that puts the clips in the nearest free spot: 0 when they
    /// already fit. Prefers the smaller move; on a tie, later.
    public static func shift(_ moving: [Moving], among others: [Occupied]) -> Double {
        if fits(moving, among: others) { return 0 }
        var candidates: Set<Double> = []
        for m in moving {
            for o in others where o.trackId == m.trackId {
                candidates.insert(o.end - m.start)            // just after it
                candidates.insert(o.start - m.length - m.start) // just before it
            }
        }
        let sorted = candidates.sorted { abs($0) != abs($1) ? abs($0) < abs($1) : $0 > $1 }
        for d in sorted where fits(moving.map { var c = $0; c.start += d; return c }, among: others) { return d }
        // Always room after everything in the target tracks.
        let last = moving.map { m in (others.filter { $0.trackId == m.trackId }.map(\.end).max() ?? 0) - m.start }.max() ?? 0
        return max(0, last)
    }
}

// MARK: - API

public extension APIClient {
    /// The project's tracks in order. The server creates them the first time (from how the
    /// clips were laid out before tracks existed). A project without audio has none: its
    /// first clip brings "Ljud 1".
    func timelineTracks(projectId: String) async throws -> [TimelineTrack] {
        TimelineTrack.ordered(try await get("/api/projects/\(projectId)/timeline-tracks"))
    }

    /// Adds a track at the end.
    /// A new track at the end; `id` is the id to give it (a redo's, on servers with `ServerInfo.redoIds`).
    func addTimelineTrack(projectId: String, name: String? = nil, id: String? = nil) async throws -> TimelineTrack {
        struct Body: Encodable { let name: String?; let id: String? }
        return try await post("/api/projects/\(projectId)/timeline-tracks", Body(name: name, id: id))
    }

    func updateTimelineTrack(_ id: String, _ patch: TrackPatch) async throws -> TimelineTrack {
        try await self.patch("/api/timeline-tracks/\(id)", patch)
    }

    /// Removes a track. A track with clips needs `moveClipsTo` (the server never deletes clips).
    func deleteTimelineTrack(_ id: String, moveClipsTo: String? = nil) async throws {
        // A real query string (a "?" in the path would be percent-encoded into it).
        try await delete("/api/timeline-tracks/\(id)", query: moveClipsTo.map { ["moveClipsTo": $0] } ?? [:])
    }

    // Shot moves and scene order: LinkedAudio.swift (they carry the linked audio's tracks).

    /// Soft-deletes a shot: it can be restored, and audio linked to it is freed where it is.
    func deleteShot(_ id: String) async throws {
        try await delete("/api/shots/\(id)")
    }

    /// Brings a deleted shot back in its place, with its audio linked to it again.
    func restoreShot(_ id: String) async throws -> Shot {
        try await post("/api/shots/\(id)/restore")
    }
}

public extension APIError {
    /// The server refused because a track is locked (423 `track_locked`).
    var isTrackLocked: Bool {
        if case .server(let status, let message, let answer) = self { return status == 423 || answer?.code == "track_locked" || message == "track_locked" }
        return false
    }

    /// The server refused to remove a track that still has clips (409 `track_has_clips`).
    var isTrackWithClips: Bool {
        if case .server(let status, let message, let answer) = self { return status == 409 && (answer?.code == "track_has_clips" || message == "track_has_clips") }
        return false
    }
}

public extension TimelineTrack {
    /// What the timeline says when a locked track's clips can't be changed.
    static func lockedMessage(_ name: String?) -> String {
        name.map { L("track.locked.named", $0) } ?? L("track.locked")
    }
}

public extension APIClient {
    /// Moves an audio clip to another track without changing anything else.
    func setAudioTrack(_ id: String, projectId: String, trackId: String) async throws {
        struct Body: Encodable { let trackId: String }
        let _: JSONValue = try await patch("/api/projects/\(projectId)/audio/\(id)", Body(trackId: trackId))
    }
}
