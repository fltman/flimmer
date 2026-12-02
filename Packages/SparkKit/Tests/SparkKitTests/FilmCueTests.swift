import Foundation
import Testing
@testable import SparkKit

/// The films of a timeline, as the preview's playback is told about them, and which one it
/// prepares next.
@Suite struct FilmCueTests {
    private static func asset(_ id: String, video: Bool) -> Asset {
        Asset(id: id, type: video ? "video" : "image", url: "/uploads/\(id).\(video ? "mp4" : "png")",
              thumbnailUrl: video ? "/uploads/\(id).jpg" : nil, filename: nil, mimeType: nil, width: nil, height: nil)
    }

    private static func take(_ id: String, shot: String, clip: String? = nil, video: Bool) -> Take {
        Take(id: id, shotId: shot, clipId: clip, assetId: "a-\(id)", version: 1, isSelected: true, notes: nil, asset: asset("a-\(id)", video: video))
    }

    private static func shot(_ id: String, duration: Double, clips: [Clip]? = nil, takes: [Take]? = nil, thumbnail: String? = nil) -> Shot {
        var s = Shot(id: id, sceneId: "sc", name: id)
        s.duration = duration
        s.clips = clips
        s.takes = takes
        s.thumbnailUrl = thumbnail
        return s
    }

    private static let resolve: @Sendable (String) -> URL? = { URL(string: "http://server.test\($0)") }
    private static let isVideo: @Sendable (URL) -> Bool = { ["mp4", "mov"].contains($0.pathExtension) }

    @Test func everyStretchThatShowsAFilmIsACueWithItsPlaceAndItsSlip() throws {
        let clips = [
            Clip(id: "c1", shotId: "multi", duration: 2, sortOrder: 0, takes: [Self.take("m1", shot: "multi", clip: "c1", video: true)]),
            Clip(id: "c2", shotId: "multi", duration: 4, clipStartOffset: 1.25, sortOrder: 1, takes: [Self.take("m2", shot: "multi", clip: "c2", video: true)]),
        ]
        let shots = [
            Self.shot("still", duration: 3, takes: [Self.take("s", shot: "still", video: false)]),
            Self.shot("film", duration: 5, takes: [Self.take("f", shot: "film", video: true)]),
            Self.shot("multi", duration: 6, clips: clips, takes: clips.flatMap { $0.takes ?? [] }),
            Self.shot("empty", duration: 2),
            Self.shot("poster", duration: 2, thumbnail: "/uploads/poster.png"),
        ]
        let layout = TimelineLayout(shots: shots, tracks: [], lanes: [])
        let cues = layout.filmCues(resolve: Self.resolve, isVideo: Self.isVideo)
        #expect(cues == [
            FilmCue(start: 3, end: 8, url: URL(string: "http://server.test/uploads/a-f.mp4")!, offset: 0),
            FilmCue(start: 8, end: 10, url: URL(string: "http://server.test/uploads/a-m1.mp4")!, offset: 0),
            FilmCue(start: 10, end: 14, url: URL(string: "http://server.test/uploads/a-m2.mp4")!, offset: 1.25),
        ], "stills, shots without a take and shots with only a poster are no films")
        // Where in the film a moment of the timeline is: the slip plus the time into the stretch.
        #expect(cues[2].filmTime(at: 11.5) == 2.75)
        // The same rule as the picture under the playhead.
        for cue in cues {
            let entry = try #require(layout.shot(at: cue.start))
            let path = TimelineLayout.picturePath(of: entry.segment(at: cue.start), in: entry.shot)
            #expect(path.flatMap(Self.resolve) == cue.url)
        }
        // A path that cannot be resolved is no cue.
        #expect(layout.filmCues(resolve: { _ in nil }, isVideo: Self.isVideo).isEmpty)
    }

    @Test func theFilmUnderThePlayheadAndTheNextCutToAnotherFilm() {
        let (a, b) = (URL(string: "http://s/a.mp4")!, URL(string: "http://s/b.mp4")!)
        let cues = [FilmCue(start: 0, end: 2, url: a, offset: 0), FilmCue(start: 2, end: 4, url: a, offset: 2),
                    FilmCue(start: 6, end: 8, url: b, offset: 0), FilmCue(start: 8, end: 9, url: a, offset: 0)]
        #expect(cues.cue(at: 1.99)?.start == 0)
        #expect(cues.cue(at: 2)?.start == 2, "a stretch begins on its start and ends before its end")
        #expect(cues.cue(at: 5) == nil, "a still, or nothing")
        #expect(cues.cue(at: 9) == nil)
        // The same file in the next stretch needs no new player: the next cut is to `b`.
        #expect(cues.next(after: 0.5, showing: a)?.start == 6)
        #expect(cues.next(after: 5, showing: nil)?.start == 6)
        #expect(cues.next(after: 6.5, showing: b)?.start == 8)
        #expect(cues.next(after: 8.5, showing: a) == nil)
    }
}
