import Foundation

/// Snapping for timeline drags: edges jump to the playhead, shot and scene cuts and the
/// edges of other clips when they come within a few pixels.
public enum TimelineSnap {
    /// The shift (seconds) that puts the nearest of `edges` exactly on a target within
    /// `tolerance`, or 0 when none is that close.
    public static func adjustment(edges: [Double], targets: [Double], tolerance: Double) -> Double {
        var best: Double?
        for edge in edges {
            for target in targets {
                let d = target - edge
                if abs(d) <= tolerance, abs(d) < abs(best ?? .infinity) { best = d }
            }
        }
        return best ?? 0
    }

    /// `time` on the nearest target within `tolerance`, else unchanged.
    public static func snapped(_ time: Double, targets: [Double], tolerance: Double) -> Double {
        time + adjustment(edges: [time], targets: targets, tolerance: tolerance)
    }

    /// Where things start and end on `layout`: 0, every shot cut and the audio clips' edges
    /// (except `excluding`), plus `playhead`.
    public static func targets(in layout: TimelineLayout, playhead: Double, excluding: Set<String> = []) -> [Double] {
        var t: [Double] = [0, playhead]
        for shot in layout.shots { t.append(shot.start); t.append(shot.end) }
        for audio in layout.audio where !excluding.contains(audio.id) { t.append(audio.start); t.append(audio.end) }
        return t
    }

    /// The previous or next cut from `playhead` (Tidslinje › Föregående och Nästa klippgräns):
    /// the nearest start or end of a shot or a sound clip, or the timeline's start and end; nil
    /// when there is none on that side.
    public static func edit(from playhead: Double, in layout: TimelineLayout, forward: Bool) -> Double? {
        let edges = targets(in: layout, playhead: playhead).dropFirst(2) + [0, layout.duration]
        let frame = 1e-6
        return forward ? edges.filter { $0 > playhead + frame }.min() : edges.filter { $0 < playhead - frame }.max()
    }
}
