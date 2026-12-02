import Foundation

/// One clip's part of a shot on the timeline: when it plays within the shot and which media.
public struct ClipSegment: Sendable, Identifiable, Hashable {
    /// Nil for a shot that has no clips at all (older shots); the shot's own take plays.
    public var clip: Clip?
    public var index: Int
    /// Seconds from the shot's start.
    public var start: Double
    public var duration: Double
    /// The take that plays: the clip's selected take (or its first).
    public var take: Take?

    public var id: String { clip?.id ?? "shot-\(index)" }
    public var end: Double { start + duration }

    /// Seconds into the source video where the segment starts (slip edit); 0 for stills.
    public var sourceOffset: Double { take?.isVideo == true ? max(0, clip?.clipStartOffset ?? 0) : 0 }

    public var label: String {
        let name = clip?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? L("clip.defaultLabel", Localization.number(Double(index + 1))) : name
    }
}

public extension Take {
    var isVideo: Bool {
        guard let asset else { return false }
        if asset.type == "video" || asset.mimeType?.hasPrefix("video/") == true { return true }
        return APIClient.isFilmFile(asset.url)
    }

    /// The take's picture is an animated GIF or PNG. A shot's picture is a still, so the film
    /// shows its first frame (videoproducer `server/src/services/still-frame.ts`). The server
    /// marks the asset when it is uploaded (`metadata.animated`); a GIF from before that is
    /// taken as animated by its type.
    var isAnimatedStill: Bool {
        guard let asset, !isVideo else { return false }
        if asset.metadata?["animated"]?.boolValue == true { return true }
        return asset.mimeType == "image/gif" || asset.url.lowercased().split(separator: "?").first?.hasSuffix(".gif") == true
    }

    /// The take's film is HLG or PQ: by what the server read at upload (`metadata.hdr`), else by
    /// what the app has read from the file (`HDRVideo.knownKind`, resolved with `resolveURL`).
    func hdrKind(resolveURL: (String) -> URL?) -> HDRKind? {
        guard isVideo, let asset else { return nil }
        if let said = HDRKind(metadata: asset.metadata) { return said }
        return resolveURL(asset.url).flatMap { HDRVideo.knownKind(of: $0) } ?? nil
    }

    /// A still to show for the take: its thumbnail, or the media itself when that is an image.
    var stillPath: String? { asset?.thumbnailUrl ?? (isVideo ? nil : asset?.url) }
}

public extension Shot {
    var sortedClips: [Clip] { (clips ?? []).sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) } }

    /// True when the shot is cut into more than one clip.
    var hasMultipleClips: Bool { (clips?.count ?? 0) > 1 }

    /// The takes that belong to a clip. Takes without a clip (older shots) count for the
    /// shot's only clip.
    func takes(for clip: Clip) -> [Take] {
        let own = clip.takes ?? []
        if !own.isEmpty { return own.sorted { $0.version < $1.version } }
        // Its own first, as the render: the shot's loose takes (no clip id, from before the shot
        // had clips) only stand in for the only clip of a shot that has none of its own.
        let mine = (takes ?? []).filter { $0.clipId == clip.id }
        let single = (clips?.count ?? 0) <= 1
        return (mine.isEmpty && single ? (takes ?? []).filter { $0.clipId == nil } : mine)
            .sorted { $0.version < $1.version }
    }
}

/// How a shot's clips share its duration. Mirrors the server's render
/// (`POST /projects/:id/render`), so the preview shows what the finished film will show:
/// a clip without a duration gets an even share, and the last clip absorbs any difference
/// so the clips always fill the shot exactly.
public enum ClipLayout {
    /// Shortest clip the editing gestures leave (the web's `MIN_CLIP_DURATION`).
    public static let minimumClipDuration = 0.5
    /// Closest a split may be to either end of a clip (the server's limit).
    public static let minimumSplitMargin = 0.2

    public static func durations(of clips: [Clip], shotDuration: Double) -> [Double] {
        guard !clips.isEmpty else { return [] }
        let share = shotDuration / Double(clips.count)
        var result = clips.map { ($0.duration ?? 0) > 0 ? $0.duration! : share }
        let sum = result.reduce(0, +)
        if abs(sum - shotDuration) > 0.001 {
            result[result.count - 1] = max(0.05, result[result.count - 1] + shotDuration - sum)
        }
        return result
    }

    public static func segments(for shot: Shot, shotDuration: Double) -> [ClipSegment] {
        let clips = shot.sortedClips
        guard !clips.isEmpty else {
            return [ClipSegment(clip: nil, index: 0, start: 0, duration: shotDuration, take: shot.selectedTake)]
        }
        let lengths = durations(of: clips, shotDuration: shotDuration)
        var start = 0.0
        return clips.enumerated().map { index, clip in
            let takes = shot.takes(for: clip)
            var take = Take.shown(among: takes)
            // A single clip whose takes are not loaded with it: the shot's selected take.
            if take == nil, clips.count == 1 { take = shot.selectedTake }
            defer { start += lengths[index] }
            return ClipSegment(clip: clip, index: index, start: start, duration: lengths[index], take: take)
        }
    }

    /// The segment playing `elapsed` seconds into the shot (the last one at or past the end).
    public static func segment(at elapsed: Double, in segments: [ClipSegment]) -> ClipSegment? {
        segments.first { elapsed >= $0.start && elapsed < $0.end } ?? (elapsed < 0 ? segments.first : segments.last)
    }

    /// `count` equal clips rounded to tenths, the last one taking the rounding error (as the web does).
    public static func evenDurations(count: Int, shotDuration: Double) -> [Double] {
        guard count > 0 else { return [] }
        let each = (shotDuration / Double(count) * 10).rounded() / 10
        var result = Array(repeating: each, count: count)
        result[count - 1] = ((shotDuration - each * Double(count - 1)) * 1000).rounded() / 1000
        return result
    }

    /// Moves the border between clip `index` and the next by `delta` seconds: one grows,
    /// the other shrinks, neither below the minimum. Tenths of a second, like the web.
    public static func movingDivider(after index: Int, by delta: Double, in durations: [Double],
                                     minimum: Double = minimumClipDuration) -> [Double] {
        guard index >= 0, index + 1 < durations.count else { return durations }
        let total = durations[index] + durations[index + 1]
        guard total >= minimum * 2 else { return durations }
        let left = min(max(durations[index] + delta, minimum), total - minimum)
        var result = durations
        result[index] = (left * 10).rounded() / 10
        result[index + 1] = ((total - result[index]) * 1000).rounded() / 1000
        return result
    }

    /// New source in-point after slipping by `delta` seconds, kept inside the source video
    /// when its length is known.
    public static func slipOffset(from original: Double, by delta: Double, clipDuration: Double,
                                  mediaDuration: Double?) -> Double {
        let upper = mediaDuration.map { max(0, $0 - clipDuration) } ?? .greatestFiniteMagnitude
        return (min(max(0, original + delta), upper) * 100).rounded() / 100
    }

    /// What it takes to cut a shot `elapsed` seconds after its start.
    public struct SplitPlan: Sendable, Equatable {
        /// The clip to split; nil when the shot has no clip yet and one must be created first
        /// (with `clipDuration`).
        public var clipId: String?
        /// The duration the clip must be given before the split, when the stored one is
        /// missing or differs (the server splits by the stored duration).
        public var clipDuration: Double?
        /// Seconds after the clip's start.
        public var splitTime: Double
    }

    /// Nil when the position is too close to a clip's edge (or outside the shot).
    public static func splitPlan(for shot: Shot, shotDuration: Double, at elapsed: Double) -> SplitPlan? {
        let all = segments(for: shot, shotDuration: shotDuration)
        guard elapsed > 0, elapsed < shotDuration,
              let segment = all.first(where: { elapsed >= $0.start && elapsed < $0.end }) else { return nil }
        let time = ((elapsed - segment.start) * 1000).rounded() / 1000
        guard time >= minimumSplitMargin, time <= segment.duration - minimumSplitMargin else { return nil }
        guard let clip = segment.clip else {
            return SplitPlan(clipId: nil, clipDuration: shotDuration, splitTime: time)
        }
        let stored = clip.duration ?? 0
        let needsDuration = abs(stored - segment.duration) > 0.001
        return SplitPlan(clipId: clip.id, clipDuration: needsDuration ? segment.duration : nil, splitTime: time)
    }
}
