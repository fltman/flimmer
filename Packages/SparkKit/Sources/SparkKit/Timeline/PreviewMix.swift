import Foundation

// MARK: - The preview's gain envelope, as the render's filter graph has it

/// A linear volume change over part of a clip: `start` and `duration` in seconds from the
/// start of the clip's audible part, `from` → `to` as linear gain.
public struct VolumeRamp: Equatable, Sendable {
    public var start: Double
    public var duration: Double
    public var from: Double
    public var to: Double
    public init(start: Double, duration: Double, from: Double, to: Double) {
        self.start = start; self.duration = duration; self.from = from; self.to = to
    }
    public var end: Double { start + duration }
}

public extension TimelineMix {
    /// The clip's level over its audible part as linear ramps, the shape the server's render
    /// gives it (`audioTrackFilters` in render-filters.ts: `atrim`, `afade=t=in:st=0:d=fadeIn`,
    /// `afade=t=out:st=length-fadeOut:d=fadeOut`, both with ffmpeg's default linear curve, then
    /// `volume=clipVolume×trackVolume`): up from 0, flat, down to 0, with the fades fitted into
    /// the clip as `AudioTrack.effectiveFades` fits them. The preview hands these to
    /// AVFoundation as volume ramps (`AVMutableAudioMixInputParameters`), so it plays the same
    /// envelope sample for sample instead of stepping the volume with its timer. Empty for a
    /// clip without length. Whether the clip plays at all (mute, solo) is `isAudible`.
    func ramps(for clip: AudioTrack) -> [VolumeRamp] {
        let length = clip.playLength
        guard length > 0 else { return [] }
        let level = renderVolume(clip)
        let (fadeIn, fadeOut) = clip.effectiveFades
        var ramps: [VolumeRamp] = []
        if fadeIn > 0 { ramps.append(VolumeRamp(start: 0, duration: fadeIn, from: 0, to: level)) }
        let flat = length - fadeIn - fadeOut
        if flat > 1e-9 { ramps.append(VolumeRamp(start: fadeIn, duration: flat, from: level, to: level)) }
        if fadeOut > 0 { ramps.append(VolumeRamp(start: length - fadeOut, duration: fadeOut, from: level, to: 0)) }
        return ramps
    }

    /// The clip's volume times its track's, rounded as the render rounds it (4 decimals).
    func renderVolume(_ clip: AudioTrack) -> Double {
        let v = min(max(clip.volume ?? 1, 0), 1) * trackVolume(clip.trackId)
        return (v * 10_000).rounded() / 10_000
    }
}

public extension Array where Element == VolumeRamp {
    /// The level at `elapsed` seconds into the clip (0 outside the ramps).
    func level(at elapsed: Double) -> Double {
        guard let ramp = first(where: { elapsed >= $0.start && elapsed < $0.end }) ?? (elapsed == last?.end ? last : nil) else { return 0 }
        guard ramp.duration > 0 else { return ramp.to }
        return ramp.from + (ramp.to - ramp.from) * (elapsed - ramp.start) / ramp.duration
    }
}

// MARK: - The render's mix, ported (for the parity tests)

/// The server render's audio mix (`mixClips`, `audioTrackFilters`, `audioOutputFilter` in
/// videoproducer's render-filters.ts), ported line for line so the tests can compare the
/// preview's envelope with what the render's filter graph does, and the filter strings with
/// the server's own (a fixture the server code wrote).
public enum RenderMix {
    public struct Clip: Equatable, Sendable {
        public var id: String
        public var startTime: Double
        public var endTime: Double
        public var timelineOffset: Double
        public var volume: Double
        public var fadeIn: Double
        public var fadeOut: Double
    }

    /// `sec()`: seconds with at most millisecond precision, as ffmpeg arguments.
    public static func sec(_ v: Double) -> String {
        let ms = (v * 1000).rounded() / 1000
        return ms == ms.rounded() ? String(Int(ms)) : String(ms)
    }

    /// What the render mixes, from what the app sends (`RenderRequest.audioTracks`): clips of
    /// a muted track and clips sent as muted are left out, a linked clip sits at its shot's
    /// start plus its offset (left out when the shot is not rendered), volume is the clip's
    /// times the track's.
    public static func clips(_ clips: [AudioTrack], tracks: [TimelineTrack], request: [RenderRequest.Track],
                             shotStarts: [String: Double]) -> [Clip] {
        let byTrack = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let sent = Dictionary(request.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return clips.compactMap { clip in
            let s = sent[clip.id]
            if s?.muted == true { return nil }
            let track = clip.trackId.flatMap { byTrack[$0] }
            if track?.muted == true { return nil }
            var offset = s?.timelineOffset ?? clip.timelineOffset
            if let linked = clip.linkedShotId {
                guard let start = shotStarts[linked] else { return nil }
                offset = start + (clip.clipRelativeOffset ?? 0)
            }
            let clipVolume = min(max(s?.volume ?? clip.volume ?? 1, 0), 1)
            let trackVolume = min(max(track?.volume ?? 1, 0), 1)
            return Clip(id: clip.id, startTime: clip.startTime, endTime: clip.endTime, timelineOffset: offset,
                        volume: (clipVolume * trackVolume * 10_000).rounded() / 10_000,
                        fadeIn: clip.fadeIn ?? 0, fadeOut: clip.fadeOut ?? 0)
        }
    }

    /// `audioTrackFilters`: trim, fades in clip time, delay to its place, volume.
    public static func filters(_ c: Clip) -> [String] {
        let trim = max(0, c.endTime - c.startTime)
        let delay = Int((c.timelineOffset * 1000).rounded())
        let fades = AudioTrack.fitFades(fadeIn: c.fadeIn, fadeOut: c.fadeOut, length: trim)
        var f = ["atrim=start=\(sec(c.startTime)):end=\(sec(c.endTime))", "asetpts=PTS-STARTPTS"]
        if fades.fadeIn > 0 { f.append("afade=t=in:st=0:d=\(sec(fades.fadeIn))") }
        if fades.fadeOut > 0 { f.append("afade=t=out:st=\(sec(max(0, trim - fades.fadeOut))):d=\(sec(fades.fadeOut))") }
        if delay > 0 { f.append("adelay=\(delay)|\(delay)") }
        f.append("volume=\(volumeArgument(c.volume))")
        return f
    }

    /// JavaScript's number formatting for the volume argument (`volume=1`, `volume=0.72`).
    static func volumeArgument(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    /// The gain the filter graph applies to the clip's source at `time` on the timeline (0
    /// before and after it): `afade`'s linear curve (`tri`) on the millisecond-rounded
    /// arguments, times the volume.
    public static func gain(_ c: Clip, at time: Double) -> Double {
        let delay = (c.timelineOffset * 1000).rounded() / 1000
        let trim = max(0, c.endTime - c.startTime)
        let t = time - delay
        guard t >= 0, t < trim else { return 0 }
        let fades = AudioTrack.fitFades(fadeIn: c.fadeIn, fadeOut: c.fadeOut, length: trim)
        var g = 1.0
        let fi = (fades.fadeIn * 1000).rounded() / 1000
        let fo = (fades.fadeOut * 1000).rounded() / 1000
        if fi > 0 { g *= min(1, max(0, t / fi)) }
        if fo > 0 {
            let st = (max(0, trim - fades.fadeOut) * 1000).rounded() / 1000
            g *= min(1, max(0, 1 - (t - st) / fo))
        }
        return g * c.volume
    }
}
