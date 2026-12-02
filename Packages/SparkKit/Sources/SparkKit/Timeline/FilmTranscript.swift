import Foundation

// A FILM'S OWN SOUND HAS A TRANSCRIPT TOO (the rest of v1).
//
// Its words belong to the take's ASSET (videoproducer `GET/PUT/DELETE …/assets/:assetId/
// transcript`), with times in the film's own file, as a clip's belong to the clip. The same
// form, the same checks, the same undo step; the agent API's `assets.getTranscript`,
// `assets.setTranscript` and `assets.deleteTranscript` are `audio.*Transcript` for an asset.
// The project's transcripts are searched on the server (`GET …/transcripts/search`), and a
// story's subtitles are built here from the clips and the films on its timeline.

/// Whose words: an audio clip's file, or a film's (the take's asset).
public enum TranscriptTarget: Sendable, Hashable {
    case clip(String)
    case asset(String)

    public var isClip: Bool { if case .clip = self { true } else { false } }

    /// The clip's or the asset's id: what `TranscriptChanges` and the undo step key on.
    public var id: String {
        switch self { case .clip(let id), .asset(let id): id }
    }

    func path(projectId: String) -> String {
        switch self {
        case .clip(let id): "/api/projects/\(projectId)/audio/\(id)/transcript"
        case .asset(let id): "/api/projects/\(projectId)/assets/\(id)/transcript"
        }
    }
}

public extension APIClient {
    /// The transcript of a clip or a film, or nil when it has none.
    func transcript(_ target: TranscriptTarget, projectId: String) async throws -> AudioTranscript? {
        do { return try await get(target.path(projectId: projectId)) }
        catch APIError.server(let status, _, _) where status == 404 { return nil }
    }

    func putTranscript(_ target: TranscriptTarget, projectId: String, _ body: AudioTranscriptBody) async throws -> TranscriptStored {
        try await put(target.path(projectId: projectId), body)
    }

    func deleteTranscript(_ target: TranscriptTarget, projectId: String) async throws {
        do { try await delete(target.path(projectId: projectId)) }
        catch APIError.server(let status, _, _) where status == 404 {}
    }

    /// The project's transcripts that say `query` (2–200 characters), matched on the server
    /// in its own database: nothing is sent to any service.
    func searchTranscripts(projectId: String, query: String) async throws -> [TranscriptSearchResult] {
        try await get("/api/projects/\(projectId)/transcripts/search", query: ["q": query])
    }
}

/// One transcript that says what was searched for, and where (`GET …/transcripts/search`).
public struct TranscriptSearchResult: Decodable, Sendable, Equatable, Identifiable {
    public struct Hit: Decodable, Sendable, Equatable {
        /// The word's index in the transcript.
        public var word: Int
        /// Seconds in the clip's or the film's own file.
        public var start: Double
        public var end: Double
    }
    public var transcriptId: String
    public var clipId: String?
    public var assetId: String?
    public var language: String?
    public var hits: [Hit]
    public var id: String { transcriptId }

    public var target: TranscriptTarget? {
        if let clipId { return .clip(clipId) }
        if let assetId { return .asset(assetId) }
        return nil
    }
}

// MARK: - Where a word is on the timeline

/// A word of a clip or a film placed on the story's timeline, for a search hit to jump to.
public enum TranscriptPlace {
    /// The timeline time of `seconds` in the file of `target`, where the timeline shows it: a
    /// clip by its entry (its part `startTime…endTime`), a film by each segment whose take is
    /// that asset (its part `sourceOffset…sourceOffset + duration`). Nil when that moment is
    /// not on the timeline (trimmed away, or the clip or film is not in this story).
    public static func time(of seconds: Double, in target: TranscriptTarget, layout: TimelineLayout) -> Double? {
        switch target {
        case .clip(let id):
            guard let entry = layout.audio.first(where: { $0.id == id }) else { return nil }
            let track = entry.track
            guard seconds >= track.startTime - 1e-6, seconds <= track.endTime + 1e-6 else { return nil }
            return entry.start + (seconds - track.startTime)
        case .asset(let id):
            for shot in layout.shots {
                for segment in shot.segments where segment.take?.isVideo == true && segment.take?.asset?.id == id {
                    let from = segment.sourceOffset
                    guard seconds >= from - 1e-6, seconds < from + segment.duration else { continue }
                    return shot.start + segment.start + (seconds - from)
                }
            }
            return nil
        }
    }
}

// MARK: - A story's subtitles

/// The subtitles of a whole story: every clip that is heard in the
/// film and every film's own sound, each with the words of its own part, in the STORY's
/// timeline time, in one SRT or WebVTT file. Cues follow `TranscriptSubtitles`' rule within each
/// clip; cues of different clips may overlap (two people at once) and are sorted by start.
public enum StorySubtitles {
    public struct Part: Sendable, Equatable {
        public var transcript: AudioTranscript
        public var placement: TranscriptSubtitles.Placement
        public init(transcript: AudioTranscript, placement: TranscriptSubtitles.Placement) {
            self.transcript = transcript; self.placement = placement
        }
    }

    /// The parts of `layout` that have a transcript. A clip counts when `heard` says it is in
    /// the film (not in a muted track, not muted itself) and its transcript still fits its file;
    /// a film counts for each segment whose take is that film.
    public static func parts(layout: TimelineLayout, heard: (AudioTrack) -> Bool,
                             clips: [String: AudioTranscript], films: [String: AudioTranscript]) -> [Part] {
        var out: [Part] = []
        for shot in layout.shots {
            for segment in shot.segments {
                guard let take = segment.take, take.isVideo, let id = take.asset?.id, let transcript = films[id] else { continue }
                let from = segment.sourceOffset
                out.append(Part(transcript: transcript, placement: .init(startTime: from, endTime: from + segment.duration,
                                                                         timelineOffset: shot.start + segment.start)))
            }
        }
        for entry in layout.audio {
            guard heard(entry.track), let transcript = clips[entry.id], !transcript.isStale(for: entry.track) else { continue }
            out.append(Part(transcript: transcript, placement: .init(startTime: entry.track.startTime, endTime: entry.track.endTime,
                                                                     timelineOffset: entry.start)))
        }
        return out
    }

    public static func cues(_ parts: [Part]) -> [TranscriptSubtitles.Cue] {
        parts.flatMap { TranscriptSubtitles.cues($0.transcript, placement: $0.placement) }
            .enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
    }

    /// The file, or nil when no part has a word on the timeline.
    public static func file(_ parts: [Part], format: TranscriptSubtitles.Format) -> String? {
        let list = cues(parts)
        return list.isEmpty ? nil : TranscriptSubtitles.render(list, format: format)
    }

    /// Fetches the transcripts the story's clips and films have, and builds its parts.
    public static func load(api: APIClient, projectId: String, layout: TimelineLayout, heard: @Sendable (AudioTrack) -> Bool) async -> [Part] {
        var clips: [String: AudioTranscript] = [:]
        var films: [String: AudioTranscript] = [:]
        for entry in layout.audio where heard(entry.track) {
            if let t = try? await api.transcript(.clip(entry.id), projectId: projectId) { clips[entry.id] = t }
        }
        let filmIds = Set(layout.shots.flatMap { $0.segments.compactMap { $0.take?.isVideo == true ? $0.take?.asset?.id : nil } })
        for id in filmIds.sorted() {
            if let t = try? await api.transcript(.asset(id), projectId: projectId) { films[id] = t }
        }
        return parts(layout: layout, heard: heard, clips: clips, films: films)
    }
}

// MARK: - A take without the words its original has

public enum TranscriptOrigin {
    /// "transkript saknas (originalet har ett)": the clip is a new take of another clip
    /// (`sourceTrackId`), it has no transcript, and its original has one. Nothing is copied:
    /// the take may be cut differently.
    public static func originalHasOne(clip: AudioTrack, own: AudioTranscript?, original: AudioTranscript?) -> Bool {
        clip.sourceTrackId != nil && own == nil && original != nil
    }
}

// MARK: - The agent API's `assets.setTranscript`

public extension AgentTranscript {
    static let assetFields = ["assetId", "projectId", "language", "timeBase", "words", "speakers", "text", "source", "media", "edited", "replaceEdited"]

    /// `assets.setTranscript`'s body, checked against the film before anything is stored: the
    /// same table as a clip's, with `unknown_asset` for an asset that is not a film of the open
    /// project and `no_video_audio` for a film without sound. `duration` is the film's own
    /// length (nil when there is no such film).
    static func checkFilm(_ params: [String: JSONValue], openProjectId: String, duration: Double?, hasSound: Bool,
                          existing: AudioTranscript?) throws(AgentAPIError) -> AudioTranscriptBody {
        let assetId = params["assetId"]?.stringValue ?? ""
        if let p = params["projectId"]?.stringValue, p != openProjectId {
            throw refuse("wrong_project", "The transcript is for project \(p), but the project open in Flimmer is \(openProjectId).")
        }
        guard let duration else { throw refuse("unknown_asset", "There is no film \(assetId) among the takes of the open project.") }
        guard hasSound else { throw refuse("no_video_audio", "The film \(assetId) has no sound.") }
        // The rest is a clip's check, against a stand-in clip as long as the film.
        var standIn = params
        standIn["clipId"] = .string(assetId)
        let clip = AudioTrack(id: assetId, projectId: openProjectId, url: "", duration: duration, startTime: 0, endTime: duration)
        do { return try check(standIn, openProjectId: openProjectId, clip: clip, clipDeleted: false, existing: existing) }
        catch {
            var e = error
            e.message = e.message.replacingOccurrences(of: "Flimmer's file for the clip", with: "Flimmer's film")
                .replacingOccurrences(of: "in the clip's file", with: "in the film's file")
            throw e
        }
    }
}
