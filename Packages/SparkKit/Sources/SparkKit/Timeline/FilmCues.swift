import Foundation

/// A stretch of the timeline whose picture is a film: which file, and where in it the stretch
/// begins. The preview's playback uses these to have the next film loaded before its cut.
public struct FilmCue: Sendable, Equatable {
    /// The stretch on the timeline, in seconds.
    public var start: Double
    public var end: Double
    public var url: URL
    /// Seconds into the film at `start` (the clip's slip offset).
    public var offset: Double

    public init(start: Double, end: Double, url: URL, offset: Double) {
        self.start = start; self.end = end; self.url = url; self.offset = offset
    }

    /// Where in the film the timeline's moment `time` is.
    public func filmTime(at time: Double) -> Double { offset + (time - start) }
}

public extension TimelineLayout {
    /// The path of the picture the preview shows for a clip of a shot: the clip's take (the
    /// film, or the still), and for a shot's first clip without a take the shot's own picture.
    static func picturePath(of segment: ClipSegment?, in shot: Shot) -> String? {
        let fallback = (segment?.index ?? 0) == 0 ? shot.thumbnailUrl : nil
        return segment?.take.flatMap { $0.asset?.url ?? $0.stillPath } ?? fallback
    }

    /// Every stretch of the timeline that shows a film, in order. `resolve` turns a stored
    /// path into the URL the player is given, and `isVideo` says whether that URL is a film
    /// (both the app's own: the same two the preview uses for the picture under the playhead).
    func filmCues(resolve: (String) -> URL?, isVideo: (URL) -> Bool) -> [FilmCue] {
        var cues: [FilmCue] = []
        for entry in shots {
            for segment in entry.segments where segment.duration > 0 {
                guard let path = Self.picturePath(of: segment, in: entry.shot), let url = resolve(path), isVideo(url) else { continue }
                cues.append(FilmCue(start: entry.start + segment.start, end: entry.start + segment.end, url: url, offset: segment.sourceOffset))
            }
        }
        return cues
    }
}

public extension Array where Element == FilmCue {
    /// The film under the playhead at `time`.
    func cue(at time: Double) -> FilmCue? { first { time >= $0.start && time < $0.end } }

    /// The next cut to another film after `time`: the first stretch that starts later and
    /// shows a different file than `showing`. (A stretch of the same file needs no new
    /// player: the film that is showing jumps within itself.)
    func next(after time: Double, showing: URL?) -> FilmCue? {
        first { $0.start > time && $0.url != showing }
    }
}
