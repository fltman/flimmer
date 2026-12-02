import Foundation
import Testing
@testable import SparkKit

/// The rest of transcripts v1: a film's own sound has a transcript (the take's asset), a word
/// found in the project's transcripts is placed on the story's timeline, a story's subtitles
/// come from all its clips and films, and a take whose original has words says so.
@Suite struct FilmTranscriptTests {
    static func asset(_ id: String, video: Bool) -> Asset {
        Asset(id: id, type: video ? "video" : "image", url: "/uploads/\(id).\(video ? "mp4" : "png")",
              thumbnailUrl: nil, filename: nil, mimeType: nil, width: nil, height: nil)
    }

    static func take(_ id: String, shot: String, clip: String? = nil, video: Bool) -> Take {
        Take(id: id, shotId: shot, clipId: clip, assetId: "a-\(id)", version: 1, isSelected: true, notes: nil, asset: asset("a-\(id)", video: video))
    }

    static func shot(_ id: String, duration: Double, clips: [Clip]? = nil, takes: [Take]? = nil) -> Shot {
        var s = Shot(id: id, sceneId: "sc", name: id)
        s.duration = duration
        s.clips = clips
        s.takes = takes
        return s
    }

    static func words(_ list: [(String, Double, Double)], duration: Double, speaker: String? = nil) -> AudioTranscript {
        AudioTranscript(words: list.map { AudioTranscript.Word(text: $0.0, start: $0.1, end: $0.2, speaker: speaker) },
                        source: .init(local: true), media: .init(duration: duration))
    }

    /// Shot "still" (0–3), shot "film" (3–8, the film a-f from its start), shot "multi" (8–14:
    /// a 2 s clip, then 4 s of the film a-m2 from 1.25 s in), and an audio clip trimmed to
    /// 1…5 s of its file, at 2 s on the timeline.
    static func layout() -> TimelineLayout {
        let clips = [
            Clip(id: "c1", shotId: "multi", duration: 2, sortOrder: 0, takes: [take("m1", shot: "multi", clip: "c1", video: false)]),
            Clip(id: "c2", shotId: "multi", duration: 4, clipStartOffset: 1.25, sortOrder: 1, takes: [take("m2", shot: "multi", clip: "c2", video: true)]),
        ]
        let shots = [
            shot("still", duration: 3, takes: [take("s", shot: "still", video: false)]),
            shot("film", duration: 5, takes: [take("f", shot: "film", video: true)]),
            shot("multi", duration: 6, clips: clips, takes: clips.flatMap { $0.takes ?? [] }),
        ]
        let voice = AudioTrack(id: "voice", duration: 10, startTime: 1, endTime: 5, timelineOffset: 2)
        let muted = AudioTrack(id: "muted", duration: 4, startTime: 0, endTime: 4, timelineOffset: 0, trackId: "silent")
        return TimelineLayout(shots: shots, tracks: [voice, muted], lanes: [])
    }

    // MARK: The server's addresses and answers

    @Test func aClipsWordsAndAFilmsWordsHaveTheirOwnAddress() throws {
        #expect(TranscriptTarget.clip("c").path(projectId: "p") == "/api/projects/p/audio/c/transcript")
        #expect(TranscriptTarget.asset("a").path(projectId: "p") == "/api/projects/p/assets/a/transcript")
        #expect(TranscriptTarget.asset("a").id == "a" && TranscriptTarget.clip("c").isClip && !TranscriptTarget.asset("a").isClip)
        let results = try JSONDecoder().decode([TranscriptSearchResult].self, from: Data(#"""
            [{"transcriptId":"t1","clipId":"c","assetId":null,"language":"sv-SE","hits":[{"word":3,"start":1.5,"end":1.9}]},
             {"transcriptId":"t2","clipId":null,"assetId":"a","language":null,"hits":[{"word":0,"start":0.2,"end":0.4},{"word":7,"start":3,"end":3.3}]}]
            """#.utf8))
        #expect(results.map(\.target) == [.clip("c"), .asset("a")])
        #expect(results[1].hits.map(\.start) == [0.2, 3])
    }

    // MARK: Where a word is

    @Test func aWordIsPlacedWhereTheTimelineShowsItsFile() {
        let layout = Self.layout()
        // The clip: its file's second 3 is 2 s into its part, which starts at 2.
        #expect(TranscriptPlace.time(of: 3, in: .clip("voice"), layout: layout) == 4)
        #expect(TranscriptPlace.time(of: 0.5, in: .clip("voice"), layout: layout) == nil, "trimmed away")
        #expect(TranscriptPlace.time(of: 6, in: .clip("voice"), layout: layout) == nil)
        #expect(TranscriptPlace.time(of: 1, in: .clip("nowhere"), layout: layout) == nil)
        // A film: its second 2 is 2 s into shot "film", which starts at 3.
        #expect(TranscriptPlace.time(of: 2, in: .asset("a-f"), layout: layout) == 5)
        // A slipped film: 2.25 s in its file is 1 s into its segment (from 1.25), at 8 + 2 + 1.
        #expect(TranscriptPlace.time(of: 2.25, in: .asset("a-m2"), layout: layout) == 11)
        #expect(TranscriptPlace.time(of: 0.5, in: .asset("a-m2"), layout: layout) == nil, "before the slip")
        #expect(TranscriptPlace.time(of: 1, in: .asset("a-s"), layout: layout) == nil, "a picture has no sound")
    }

    // MARK: A story's subtitles

    @Test func aStorysSubtitlesComeFromEveryHeardClipAndEveryFilmInTheStorysTime() throws {
        let layout = Self.layout()
        let voice = Self.words([("För", 0.5, 0.8), ("tidigt", 1.2, 1.6), ("God", 2.0, 2.3), ("morgon.", 2.4, 2.9)], duration: 10, speaker: "s1")
        let film = Self.words([("Vi", 0.5, 0.7), ("går.", 0.8, 1.1)], duration: 5)
        let slipped = Self.words([("Bortklippt", 0.2, 0.9), ("Nu", 1.5, 1.7), ("då.", 1.8, 2.1)], duration: 6)
        let mutedWords = Self.words([("Tyst", 0.1, 0.3)], duration: 4)
        let parts = StorySubtitles.parts(layout: layout, heard: { $0.trackId != "silent" },
                                         clips: ["voice": voice, "muted": mutedWords], films: ["a-f": film, "a-m2": slipped])
        #expect(parts.count == 3, "the muted clip is not in the film")
        let srt = try #require(StorySubtitles.file(parts, format: .srt))
        #expect(srt == """
            1
            00:00:02,200 --> 00:00:03,900
            tidigt God morgon.

            2
            00:00:03,500 --> 00:00:04,100
            Vi går.

            3
            00:00:10,250 --> 00:00:10,850
            Nu då.

            """, "\(srt)")
        // "För" lies before the clip's part (trimmed away); the pause before "God" is under 0.6 s: one cue.
        // The film's words come in between, by time; the slipped film's first word is cut off.
        let vtt = try #require(StorySubtitles.file(parts, format: .vtt))
        #expect(vtt.hasPrefix("WEBVTT\n\n00:00:02.200 --> 00:00:03.900\ntidigt God morgon.\n"))
        // A transcript that no longer fits its clip's file is left out; nothing at all is nil.
        let stale = Self.words([("Fel", 1.5, 1.8)], duration: 3)
        #expect(StorySubtitles.parts(layout: layout, heard: { _ in true }, clips: ["voice": stale], films: [:]).isEmpty)
        #expect(StorySubtitles.file([], format: .srt) == nil)
    }

    // MARK: A take without its original's words

    @Test func aTakeSaysThatItsOriginalHasATranscript() {
        var take = AudioTrack(id: "take", duration: 3)
        let original = Self.words([("Hej", 0, 0.3)], duration: 3)
        #expect(!TranscriptOrigin.originalHasOne(clip: take, own: nil, original: original), "not a take of anything")
        take.sourceTrackId = "orig"
        #expect(TranscriptOrigin.originalHasOne(clip: take, own: nil, original: original))
        #expect(!TranscriptOrigin.originalHasOne(clip: take, own: original, original: original), "it has its own")
        #expect(!TranscriptOrigin.originalHasOne(clip: take, own: nil, original: nil), "the original has none either")
    }

    @Test(.swedish) func theTextsInSwedish() {
        #expect(SiblingRequestText.describe("assets.setTranscript") == "En films ljud fick ett transkript.")
        #expect(SiblingRequestText.describe("assets.deleteTranscript") == "Transkriptet av en films ljud togs bort.")
    }

    // MARK: The agent API's `assets.setTranscript`

    static let body: [String: JSONValue] = [
        "assetId": "a-f", "timeBase": "file", "words": .array([.object(["text": "Vi", "start": 0.5, "end": 0.7])]),
        "source": .object(["local": true, "engine": "whisper"]), "media": .object(["duration": 5]),
    ]

    @Test func aFilmsTranscriptIsCheckedAsAClipsAgainstTheFilm() throws {
        let stored = try AgentTranscript.checkFilm(Self.body, openProjectId: "p", duration: 5.02, hasSound: true, existing: nil)
        #expect(stored.words.count == 1 && stored.media.duration == 5 && stored.timeBase == "file")
        func reason(_ params: [String: JSONValue], duration: Double? = 5, sound: Bool = true, existing: AudioTranscript? = nil) -> String? {
            do { _ = try AgentTranscript.checkFilm(params, openProjectId: "p", duration: duration, hasSound: sound, existing: existing); return nil }
            catch { return error.reason ?? error.code.rawValue }
        }
        #expect(reason(Self.body, duration: nil) == "unknown_asset")
        #expect(reason(Self.body, sound: false) == "no_video_audio")
        #expect(reason(Self.body.merging(["projectId": "other"]) { $1 }) == "wrong_project")
        #expect(reason(Self.body.merging(["timeBase": "timeline"]) { $1 }) == "wrong_time_base")
        #expect(reason(Self.body.merging(["media": .object(["duration": 7])]) { $1 }) == "duration_mismatch")
        #expect(reason(Self.body.merging(["words": .array([.object(["text": "x", "start": 6, "end": 6.2])])]) { $1 }) == "words_out_of_range")
        var corrected = Self.words([("Vi", 0.5, 0.7)], duration: 5)
        corrected.edited = true
        #expect(reason(Self.body, existing: corrected) == "edited_exists")
        do { _ = try AgentTranscript.checkFilm(Self.body.merging(["media": .object(["duration": 7])]) { $1 }, openProjectId: "p", duration: 5, hasSound: true, existing: nil) }
        catch {
            #expect(error.message.contains("Flimmer's film") && error.fields["expected"] == .number(5), "\(error.message)")
        }
    }

    @Test func theOperationsArePublishedBesideTheClipsOnes() throws {
        for (name, method) in [("assets.getTranscript", "GET"), ("assets.setTranscript", "PUT"), ("assets.deleteTranscript", "DELETE")] {
            let op = try #require(AgentOperations.all.first { $0.name == name }, "\(name)")
            #expect(op.method.rawValue == method && op.path == "/api/v1/assets/{assetId}/transcript", "\(name)")
        }
        #expect(AgentOperations.all.first { $0.name == "assets.setTranscript" }?.undoable == true)
    }
}
