import Foundation

public struct AudioTrack: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var sceneId: String?
    public var linkedShotId: String?
    public var clipRelativeOffset: Double?
    public var filename: String
    public var originalName: String
    public var url: String
    public var duration: Double
    public var waveform: [Double]
    public var startTime: Double
    public var endTime: Double
    public var timelineOffset: Double
    public var volume: Double?
    /// Seconds of fade at the clip's start and end (applied by the render and the player).
    public var fadeIn: Double?
    public var fadeOut: Double?
    /// The track this one was made from: a new take from a sibling app (Jämmer), which keeps
    /// the original next to it.
    public var sourceTrackId: String?
    /// When the clip was added (ISO 8601); keeps each clip in its lane on the timeline.
    public var createdAt: String?
    /// The timeline track (row) the clip sits in; nil from servers without tracks.
    public var trackId: String?
    /// Muted with the clip's own shared flag (the original of a take from a sibling app): silent
    /// for everyone and in the render, with its volume, fades and trim kept. Nil from a server
    /// without the flag (`ServerInfo.audioClipMute`).
    public var muted: Bool?
    /// The take group the clip is in (collapsed takes, `TakeGroups`), nil when in none or from a
    /// server without groups (`ServerInfo.takeGroups`).
    public var takeGroupId: String?
    /// It is its group's active take (the one a collapsed group shows). Never decides what is
    /// heard: that is `muted` alone.
    public var takeActive: Bool?
    /// Made with a cloned voice (the series' provider rules): the voice, nil when not or from
    /// a server without the mark (`ServerInfo.clonedVoice`). Set once, never taken away.
    public var clonedVoice: ClonedVoiceMark?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decode(String.self, forKey: .projectId)
        sceneId = try c.decodeIfPresent(String.self, forKey: .sceneId)
        linkedShotId = try c.decodeIfPresent(String.self, forKey: .linkedShotId)
        clipRelativeOffset = try c.decodeIfPresent(Double.self, forKey: .clipRelativeOffset)
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? ""
        originalName = try c.decodeIfPresent(String.self, forKey: .originalName) ?? filename
        url = try c.decode(String.self, forKey: .url)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        // Waveform peaks may be stored as numbers or {min,max} pairs; keep a flat amplitude list.
        if let flat = try? c.decodeIfPresent([Double].self, forKey: .waveform) {
            waveform = flat
        } else if let pairs = try? c.decodeIfPresent([[String: Double]].self, forKey: .waveform) {
            waveform = pairs.map { max(abs($0["min"] ?? 0), abs($0["max"] ?? 0)) }
        } else {
            waveform = []
        }
        startTime = try c.decodeIfPresent(Double.self, forKey: .startTime) ?? 0
        endTime = try c.decodeIfPresent(Double.self, forKey: .endTime) ?? 0
        timelineOffset = try c.decodeIfPresent(Double.self, forKey: .timelineOffset) ?? 0
        volume = try c.decodeIfPresent(Double.self, forKey: .volume)
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn)
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut)
        sourceTrackId = try c.decodeIfPresent(String.self, forKey: .sourceTrackId)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        trackId = try c.decodeIfPresent(String.self, forKey: .trackId)
        muted = try? c.decodeIfPresent(Bool.self, forKey: .muted)
        takeGroupId = try? c.decodeIfPresent(String.self, forKey: .takeGroupId)
        takeActive = try? c.decodeIfPresent(Bool.self, forKey: .takeActive)
        clonedVoice = try? c.decodeIfPresent(ClonedVoiceMark.self, forKey: .clonedVoice)
    }

    /// Muted with the clip's own flag.
    public var isMutedForAll: Bool { muted == true }

    public init(id: String, projectId: String = "p", url: String = "/a.mp3", duration: Double, startTime: Double = 0,
                endTime: Double = 0, timelineOffset: Double = 0, linkedShotId: String? = nil, clipRelativeOffset: Double? = nil,
                sceneId: String? = nil, waveform: [Double] = [], trackId: String? = nil, createdAt: String? = nil) {
        self.id = id
        self.projectId = projectId
        self.url = url
        self.filename = url
        self.originalName = url
        self.duration = duration
        self.startTime = startTime
        self.endTime = endTime
        self.timelineOffset = timelineOffset
        self.linkedShotId = linkedShotId
        self.clipRelativeOffset = clipRelativeOffset
        self.sceneId = sceneId
        self.waveform = waveform
        self.trackId = trackId
        self.createdAt = createdAt
    }

    /// Audible length after trimming (`endTime` 0 means untrimmed).
    public var playLength: Double { max(0, (endTime > startTime ? endTime : duration) - startTime) }

    /// Where the audible part ends within the file (`endTime` 0 means the file's end).
    public var trimEnd: Double { endTime > startTime ? endTime : duration }

    /// Volume 0…1 at `elapsed` seconds into the audible part: the track's volume shaped by its
    /// fades (linear ramps, like ffmpeg's `afade`), as `effectiveFades` fit them into the clip.
    public func gain(at elapsed: Double) -> Double {
        let base = min(max(volume ?? 1, 0), 1)
        let length = playLength
        guard length > 0 else { return base }
        let fades = effectiveFades
        var factor = 1.0
        if fades.fadeIn > 0, elapsed < fades.fadeIn { factor *= max(0, elapsed / fades.fadeIn) }
        if fades.fadeOut > 0, elapsed > length - fades.fadeOut { factor *= max(0, (length - elapsed) / fades.fadeOut) }
        return base * min(factor, 1)
    }

    /// Trim points kept inside the file and at least `minimum` seconds apart.
    public static func clampedTrim(start: Double, end: Double, duration: Double, minimum: Double = 0.1) -> (start: Double, end: Double) {
        guard duration > minimum else { return (0, max(duration, 0)) }
        let s = min(max(0, start), duration - minimum)
        let e = min(max(end, s + minimum), duration)
        return ((s * 100).rounded() / 100, (e * 100).rounded() / 100)
    }
}

/// Fields an audio track PATCH may change. Only non-nil fields are sent.
public struct AudioPatch: Encodable, Sendable, Equatable {
    public var volume: Double?
    public var fadeIn: Double?
    public var fadeOut: Double?
    /// The clip's own shared mute (servers with `ServerInfo.audioClipMute`).
    public var muted: Bool?
    public var clipRelativeOffset: Double?
    /// Marks the clip as made with a cloned voice (servers with `ServerInfo.clonedVoice`). Only
    /// ever set: the server refuses to take the mark away.
    public var clonedVoice: ClonedVoiceMark?

    public init(volume: Double? = nil, fadeIn: Double? = nil, fadeOut: Double? = nil, muted: Bool? = nil, clipRelativeOffset: Double? = nil,
                clonedVoice: ClonedVoiceMark? = nil) {
        self.volume = volume.map { min(max($0, 0), 1) }
        self.fadeIn = fadeIn.map { max($0, 0) }
        self.fadeOut = fadeOut.map { max($0, 0) }
        self.muted = muted
        self.clipRelativeOffset = clipRelativeOffset.map { (max($0, 0) * 1000).rounded() / 1000 }
        self.clonedVoice = clonedVoice
    }
}

/// Positions of shots and audio clips on one timeline (seconds).
public struct TimelineLayout: Sendable {
    public struct ShotEntry: Sendable, Identifiable {
        public var shot: Shot
        public var start: Double
        public var duration: Double
        /// The shot's clips, in order, filling its duration.
        public var segments: [ClipSegment]
        public var id: String { shot.id }
        public var end: Double { start + duration }

        public init(shot: Shot, start: Double, duration: Double) {
            self.shot = shot
            self.start = start
            self.duration = duration
            segments = ClipLayout.segments(for: shot, shotDuration: duration)
        }

        /// The clip playing at `time` on the timeline.
        public func segment(at time: Double) -> ClipSegment? {
            ClipLayout.segment(at: time - start, in: segments)
        }
    }
    /// A run of consecutive shots from the same scene.
    public struct SceneSpan: Sendable, Identifiable, Equatable {
        public var sceneId: String
        public var start: Double
        public var duration: Double
        public var shotCount: Int
        public var id: String { "\(sceneId)@\(start)" }
        public var end: Double { start + duration }
    }
    public struct AudioEntry: Sendable, Identifiable {
        public var track: AudioTrack
        public var start: Double
        public var duration: Double
        /// The row: the index of the clip's track among `lanes`, or a packed row without tracks.
        public var lane: Int
        /// The row within its track: 0 for a plain clip and a collapsed group; a member of an
        /// expanded take group has its own (`TimelineLayout.init(…expanded:)`).
        public var subRow: Int = 0
        public var id: String { track.id }
        public var end: Double { start + duration }

        public init(track: AudioTrack, start: Double, duration: Double, lane: Int, subRow: Int = 0) {
            self.track = track
            self.start = start
            self.duration = duration
            self.lane = lane
            self.subRow = subRow
        }
    }

    public static let defaultShotDuration = 3.0   // matches the server's FCPXML export

    public let shots: [ShotEntry]
    public let scenes: [SceneSpan]
    public let audio: [AudioEntry]
    public let laneCount: Int
    /// How many rows each track has (at least one): more than one where an expanded take group
    /// gives each of its members a row of its own. Without tracks, one per packed row.
    public let laneRows: [Int]
    /// Every row of every track: the height of the audio area in rows.
    public var rowCount: Int { laneRows.reduce(0, +) }
    public let duration: Double
    /// The timeline's tracks in order, one row each. Empty for a server without tracks: then
    /// the clips are packed into rows as before tracks existed.
    public let lanes: [TimelineTrack]

    /// The clips a story's timeline shows: clips of its scenes, clips without a scene, and
    /// clips linked to a shot (they show where their shot is, if it is on this timeline).
    public static func visibleClips(_ clips: [AudioTrack], sceneIds: Set<String>) -> [AudioTrack] {
        clips.filter { $0.sceneId == nil || sceneIds.contains($0.sceneId!) || $0.linkedShotId != nil }
    }

    /// `lanes`: the project's timeline tracks. A clip goes in its track's row; a clip whose
    /// track is unknown (just added, not reloaded yet) goes in the first row.
    ///
    /// `expanded`: the take groups shown expanded. Each member of one gets a row of its own
    /// within its track, in the group's order (oldest on top), so the members never lie on top
    /// of each other and nothing moves when the active take changes (`ExpandedTakeRows`). Empty
    /// (the default, and what an export or a render uses): one row per track, as before.
    public init(shots ordered: [Shot], tracks: [AudioTrack], lanes trackRows: [TimelineTrack] = [], expanded: [TakeGroup] = []) {
        lanes = TimelineTrack.ordered(trackRows)
        var t = 0.0
        var entries: [ShotEntry] = []
        for shot in ordered {
            let d = (shot.duration ?? 0) > 0 ? shot.duration! : Self.defaultShotDuration
            entries.append(ShotEntry(shot: shot, start: t, duration: d))
            t += d
        }
        shots = entries
        var spans: [SceneSpan] = []
        for entry in entries {
            if let last = spans.last, last.sceneId == entry.shot.sceneId {
                spans[spans.count - 1].duration += entry.duration
                spans[spans.count - 1].shotCount += 1
            } else {
                spans.append(SceneSpan(sceneId: entry.shot.sceneId, start: entry.start, duration: entry.duration, shotCount: 1))
            }
        }
        scenes = spans
        let starts = Dictionary(entries.map { ($0.shot.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        // Linked clips follow their shot; unlinked ones sit at their own offset.
        let placed = tracks.compactMap { track -> (AudioTrack, Double)? in
            if let linked = track.linkedShotId {
                guard let s = starts[linked] else { return nil }   // shot not on this timeline
                return (track, s + (track.clipRelativeOffset ?? 0))
            }
            return (track, track.timelineOffset)
        }.sorted { $0.1 < $1.1 }
        if !lanes.isEmpty {
            let row = Dictionary(lanes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            var entries = placed.map { track, start in
                AudioEntry(track: track, start: start, duration: track.playLength, lane: track.trackId.flatMap { row[$0] } ?? 0)
            }
            let rows = ExpandedTakeRows.assign(&entries, groups: expanded, laneCount: lanes.count)
            audio = entries.sorted { ($0.start, $0.lane, $0.subRow) < ($1.start, $1.lane, $1.subRow) }
            laneCount = lanes.count
            laneRows = rows
            duration = max(t, entries.map(\.end).max() ?? 0)
            return
        }
        // Without tracks (an older server): overlapping clips get separate rows. Clips are
        // given lanes in the order they were added (not by position), so moving one clip never
        // shuffles the others between rows. The server's first tracks are made the same way.
        let packing = placed.enumerated().sorted { a, b in
            (a.element.0.createdAt ?? "", a.offset) < (b.element.0.createdAt ?? "", b.offset)
        }.map(\.element)
        var lanes: [[(start: Double, end: Double)]] = []
        var audioEntries: [AudioEntry] = []
        for (track, start) in packing {
            let length = track.playLength
            let end = start + length
            let lane = lanes.firstIndex { taken in
                !taken.contains { $0.start < end - 0.0001 && start < $0.end - 0.0001 }
            } ?? lanes.count
            if lane == lanes.count { lanes.append([]) }
            lanes[lane].append((start, end))
            audioEntries.append(AudioEntry(track: track, start: start, duration: length, lane: lane))
        }
        audio = audioEntries.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
        laneCount = max(1, lanes.count)
        laneRows = Array(repeating: 1, count: laneCount)
        duration = max(t, audioEntries.map(\.end).max() ?? 0)
    }

    /// The track of a row (nil without tracks).
    public func lane(_ index: Int) -> TimelineTrack? { lanes.indices.contains(index) ? lanes[index] : nil }

    /// The first row of track `lane` among all rows (the rows of the tracks above it).
    public func firstRow(ofLane lane: Int) -> Int { laneRows.prefix(max(0, min(lane, laneRows.count))).reduce(0, +) }

    /// The row an entry is drawn in, counted over every track: its track's first row plus its
    /// row within the track.
    public func row(of entry: AudioEntry) -> Int { firstRow(ofLane: entry.lane) + entry.subRow }

    /// The track that row `row` (counted over every track) belongs to, kept within the tracks:
    /// a row above the first is the first track, one below the last the last.
    public func lane(atRow row: Int) -> Int {
        guard !laneRows.isEmpty else { return 0 }
        var top = 0
        for (index, rows) in laneRows.enumerated() {
            if row < top + rows { return index }
            top += rows
        }
        return laneRows.count - 1
    }

    /// The clip drawn at `time` in row `row` (a click there selects it): with expanded take
    /// groups each member is found in its own row.
    public func audio(atRow row: Int, time: Double) -> AudioEntry? {
        audio.first { self.row(of: $0) == row && time >= $0.start && time < $0.end }
    }

    /// What is in each track: the occupied spans, for finding room (`TrackPlacement`).
    public func occupied(excluding ids: Set<String> = []) -> [TrackPlacement.Occupied] {
        audio.filter { !ids.contains($0.id) }.compactMap { entry in
            lane(entry.lane).map { TrackPlacement.Occupied(start: entry.start, end: entry.end, trackId: $0.id) }
        }
    }

    public func shot(at time: Double) -> ShotEntry? {
        shots.first { time >= $0.start && time < $0.end } ?? (time >= duration && time > 0 ? shots.last : nil)
    }

    /// Scroll offset that keeps the playhead in view: unchanged while the playhead is inside
    /// the visible range, otherwise a page turn that puts it a little in from the left edge.
    public static func followOffset(playheadX: Double, currentOffset: Double, viewportWidth: Double,
                                    contentWidth: Double) -> Double {
        guard viewportWidth > 0 else { return currentOffset }
        let margin = min(60, viewportWidth / 4)
        if playheadX >= currentOffset + margin / 2, playheadX <= currentOffset + viewportWidth - margin { return currentOffset }
        return min(max(0, playheadX - margin), max(0, contentWidth - viewportWidth))
    }

    /// The timeline's starting zoom, which VoiceOver reads as "100 %" (`spokenZoom`).
    public static let defaultPixelsPerSecond: Double = 60
    /// The zoom slider's value for VoiceOver: relative to the starting zoom, 120 px/s → "200 %".
    public static func spokenZoom(_ pixelsPerSecond: Double) -> String {
        SpokenValue.percent(pixelsPerSecond / defaultPixelsPerSecond)
    }

    /// Zoom step for scroll-wheel and pinch zooming, kept inside the slider's range.
    public static let zoomRange: ClosedRange<Double> = 10...240
    public static func zoomed(_ pixelsPerSecond: Double, by factor: Double) -> Double {
        min(max(pixelsPerSecond * factor, zoomRange.lowerBound), zoomRange.upperBound)
    }
}

public enum TimelineExportFormat: String, Sendable, CaseIterable, Identifiable {
    case fcpxml, edl, davinci
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .fcpxml: "Final Cut Pro / Premiere (FCPXML)"
        case .edl: "EDL (CMX 3600)"
        case .davinci: "DaVinci Resolve (XML)"
        }
    }
    public var fileExtension: String {
        switch self {
        case .fcpxml: "fcpxml"
        case .edl: "edl"
        case .davinci: "xml"
        }
    }

    /// What the save panel says about the file's media, or nil when the file names none (an
    /// EDL has file names only).
    ///
    /// Against a server the file names its media `media/<file>`, relative to itself and exactly
    /// as the Final Cut package does (the server's own folders are never written into a file
    /// the user takes away): it expects them in a folder `media` beside it, and the package is
    /// the same file with that folder filled. On this Mac (local mode) the media are in
    /// Flimmer's own library here, and the file points straight at them.
    public func mediaNote(local: Bool) -> String? {
        switch self {
        case .edl: nil
        case .fcpxml, .davinci:
            local ? Self.localMediaNote : Self.serverMediaNote
        }
    }

    public static var serverMediaNote: String { L("timelineExport.mediaNote.server") }
    public static var localMediaNote: String { L("timelineExport.mediaNote.local") }
}

public extension APIClient {
    func audioTracks(projectId: String) async throws -> [AudioTrack] { try await get("/api/projects/\(projectId)/audio") }

    /// `sourceTrackId`: the track this file is a new take of (kept as a link on the server).
    func uploadAudio(_ file: URL, projectId: String, sceneId: String?, sourceTrackId: String? = nil) async throws -> AudioTrack {
        try await uploadAudio(file, projectId: projectId, sceneId: sceneId, sourceTrackId: sourceTrackId, timelineOffset: nil)
    }

    /// `timelineOffset` and `trackId` place it (servers with tracks): without a track the server
    /// puts it in the first track with room at that time.
    func uploadAudio(_ file: URL, projectId: String, sceneId: String?, sourceTrackId: String? = nil,
                     timelineOffset: Double?, trackId: String? = nil) async throws -> AudioTrack {
        var fields: [String: String] = [:]
        if let sceneId { fields["sceneId"] = sceneId }
        if let sourceTrackId { fields["sourceTrackId"] = sourceTrackId }
        if let timelineOffset, timelineOffset > 0 { fields["timelineOffset"] = String(timelineOffset) }
        if let trackId { fields["trackId"] = trackId }
        // Said as sound, with the sound formats: the general refusal lists the picture formats.
        guard Self.audioTypes[file.pathExtension.lowercased()] != nil else { throw UploadError.unsupportedSound(file.lastPathComponent) }
        // Local mode without ffmpeg (a development build that was not staged with it): the app
        // converts to WAV itself; the helper then reads the exact length and the waveform from
        // the file, as a server does. With ffmpeg the helper converts, Ogg included.
        var upload = file
        var temporary: URL?
        if isLocal, !LocalAudioConversion.isWAV(file), await !localHelperConvertsAudio() {
            upload = try LocalAudioConversion.wavCopy(of: file)
            temporary = upload.deletingLastPathComponent()
        }
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        return try await uploadMultipart(path: "/api/projects/\(projectId)/audio/upload", fileField: "file",
                                         files: [upload], fields: fields, allowedTypes: Self.audioTypes)
    }

    /// Whether the local helper has ffmpeg (`GET /local/status`). False when it cannot be asked.
    private func localHelperConvertsAudio() async -> Bool {
        (try? await localStatus().ffmpeg.available) ?? false
    }

    static let audioTypes: [String: String] = [
        "mp3": "audio/mpeg", "wav": "audio/wav", "m4a": "audio/mp4", "aac": "audio/aac",
        "ogg": "audio/ogg", "flac": "audio/flac", "aif": "audio/aiff", "aiff": "audio/aiff",
    ]

    func moveAudio(_ id: String, projectId: String, timelineOffset: Double? = nil, clipRelativeOffset: Double? = nil) async throws {
        struct Body: Encodable { let timelineOffset: Double?; let clipRelativeOffset: Double? }
        let _: JSONValue = try await patch("/api/projects/\(projectId)/audio/\(id)",
                                           Body(timelineOffset: timelineOffset, clipRelativeOffset: clipRelativeOffset))
    }

    func updateAudio(_ id: String, projectId: String, _ patch: AudioPatch) async throws {
        let _: JSONValue = try await self.patch("/api/projects/\(projectId)/audio/\(id)", patch)
    }

    /// Sets which part of the file is audible. The server refuses an end past the file's length.
    func trimAudio(_ id: String, projectId: String, startTime: Double, endTime: Double) async throws {
        struct Body: Encodable { let startTime: Double; let endTime: Double }
        let _: JSONValue = try await post("/api/projects/\(projectId)/audio/\(id)/trim", Body(startTime: startTime, endTime: endTime))
    }

    func deleteAudio(_ id: String, projectId: String) async throws {
        try await delete("/api/projects/\(projectId)/audio/\(id)")
        // A sibling that sends a take of it later is told it was removed (`clip_deleted`).
        DeletedAudioClips.shared.record(id, projectId: projectId)
    }

    /// An undo's delete on a server with `ServerInfo.redoKeepsFiles`: the clip goes and the
    /// server keeps its file for the redo (`restoreKeptAudio`). True when it kept it.
    func deleteAudioKeepingFile(_ id: String, projectId: String) async throws -> Bool {
        struct Answer: Decodable { let kept: Bool? }
        let answer: Answer = try await deleteAnswering("/api/projects/\(projectId)/audio/\(id)", query: ["keepFile": "true"])
        DeletedAudioClips.shared.record(id, projectId: projectId)
        return answer.kept == true
    }

    /// A redo: the clip `deleteAudioKeepingFile` took away, back with its id from the file the
    /// server kept (`POST …/audio/:id/restore-kept`), placed as `uploadWAV` places it.
    /// `APIError.server` 410 (`kept_file_gone`) when the server no longer keeps it.
    func restoreKeptAudio(_ id: String, projectId: String, name: String, sceneId: String?, sourceTrackId: String?,
                          trackId: String?, timelineOffset: Double?) async throws -> AudioTrack {
        struct Body: Encodable {
            let name: String; let sceneId: String?; let sourceTrackId: String?; let trackId: String?; let timelineOffset: Double?
        }
        return try await post("/api/projects/\(projectId)/audio/\(id)/restore-kept",
                              Body(name: name, sceneId: sceneId, sourceTrackId: sourceTrackId, trackId: trackId,
                                   timelineOffset: timelineOffset.map { max(0, $0) }))
    }

    /// The undo step that kept the clip's file is gone: the server deletes the file.
    func discardKeptAudio(_ id: String, projectId: String) async throws {
        try await delete("/api/projects/\(projectId)/audio/\(id)/kept")
    }

    /// Uploads a WAV file as the body, streamed from disk (`POST …/audio/upload-wav`, servers
    /// with `ServerInfo.audioWavUpload`): kept as it is, up to 2 GB. `name` is the clip's file
    /// name; `sourceTrackId` the clip it is a new take of; without `timelineOffset` a take is
    /// placed where its original is.
    func uploadWAV(_ file: URL, projectId: String, name: String, sceneId: String? = nil, sourceTrackId: String? = nil,
                   trackId: String? = nil, timelineOffset: Double? = nil, id: String? = nil,
                   progress: @escaping @Sendable (_ sent: Int64, _ total: Int64) -> Void = { _, _ in }) async throws -> AudioTrack {
        var query: [String: String] = ["name": name]
        // The id to give the clip (a redo's, on servers with `ServerInfo.redoIds`).
        if let id { query["id"] = id }
        if let sceneId { query["sceneId"] = sceneId }
        if let sourceTrackId { query["sourceTrackId"] = sourceTrackId }
        if let trackId { query["trackId"] = trackId }
        if let timelineOffset { query["timelineOffset"] = String(max(0, timelineOffset)) }
        let data = try await uploadFileRaw("POST", "/api/projects/\(projectId)/audio/upload-wav", query: query, file: file,
                                           contentType: "audio/wav", progress: progress)
        struct Envelope: Decodable { let data: AudioTrack }
        return try Self.decoder.decode(Envelope.self, from: data).data
    }

    /// Timeline export as a file (XML/EDL text) for the given scenes (all if nil), with how many
    /// media files the server left out of it (`SkippedMedia`).
    func exportTimeline(_ format: TimelineExportFormat, projectId: String, sceneIds: [String]?) async throws -> TimelineFileExport {
        struct Body: Encodable { let projectId: String; let sceneIds: [String]? }
        let body = try APIClient.encoder.encode(Body(projectId: projectId, sceneIds: sceneIds))
        let (data, response) = try await sendRawDataAnswering("POST", "/api/export/\(format.rawValue)", body: body, contentType: "application/json")
        return TimelineFileExport(data: data, skippedMedia: SkippedMedia.count(in: response))
    }
}

/// The rows of expanded take groups within their tracks (`TimelineLayout.init(…expanded:)`).
///
/// Each expanded group gets, in each track it has members in, a block of rows: as many as it
/// has members there, one per member in the group's order (oldest on top). Groups are placed by
/// their start (then id) at the lowest block that shares no row with a group already placed in
/// the same track that overlaps it in time; groups that do not overlap in time share rows. A plain
/// clip and a collapsed group stay in row 0. Which take is active plays no part, so switching it
/// moves nothing; a member moved to another track is alone there and lands in that track's row 0.
public enum ExpandedTakeRows {
    /// Sets `subRow` of every member of an expanded group in `entries`; returns the rows of each
    /// of `laneCount` tracks (at least one).
    static func assign(_ entries: inout [TimelineLayout.AudioEntry], groups: [TakeGroup], laneCount: Int) -> [Int] {
        var rows = Array(repeating: 1, count: max(1, laneCount))
        guard !groups.isEmpty else { return rows }
        let index = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        struct Block { let group: String; let lane: Int; let start: Double; let end: Double; let members: [Int] }
        var blocks: [Block] = []
        for group in groups {
            // The group's members on this timeline, in the group's order, by track.
            var byLane: [Int: [Int]] = [:]
            for member in group.members { if let i = index[member.id] { byLane[entries[i].lane, default: []].append(i) } }
            for (lane, members) in byLane {
                let start = members.map { entries[$0].start }.min() ?? 0
                let end = members.map { entries[$0].end }.max() ?? start
                blocks.append(Block(group: group.id, lane: lane, start: start, end: end, members: members))
            }
        }
        blocks.sort { ($0.lane, $0.start, $0.group) < ($1.lane, $1.start, $1.group) }
        var placed: [(block: Block, first: Int)] = []
        for block in blocks {
            let size = block.members.count
            let taken = placed.filter { other in
                other.block.lane == block.lane
                    && other.block.start < block.end - 0.0001 && block.start < other.block.end - 0.0001
            }
            var first = 0
            while taken.contains(where: { first < $0.first + $0.block.members.count && $0.first < first + size }) { first += 1 }
            placed.append((block, first))
            for (offset, i) in block.members.enumerated() { entries[i].subRow = first + offset }
            if rows.indices.contains(block.lane) { rows[block.lane] = max(rows[block.lane], first + size) }
        }
        return rows
    }
}
