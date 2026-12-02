import Foundation

/// Everything about an audio clip that the timeline edits: where it sits, what part of the
/// file plays, how loud, the fades and the shot it follows. Saved in one PATCH, so every
/// edit and its undo is a single request.
public struct AudioClipState: Equatable, Sendable, Encodable {
    public var timelineOffset: Double
    public var clipRelativeOffset: Double
    public var linkedShotId: String?
    public var startTime: Double
    public var endTime: Double
    public var volume: Double
    public var fadeIn: Double
    public var fadeOut: Double
    /// The timeline track it sits in (sent only when known; servers without tracks ignore it).
    public var trackId: String?
    /// The clip's own shared mute (sent only when known: a server without the flag refuses it).
    public var muted: Bool?

    public init(timelineOffset: Double, clipRelativeOffset: Double = 0, linkedShotId: String? = nil, startTime: Double,
                endTime: Double, volume: Double = 1, fadeIn: Double = 0, fadeOut: Double = 0, trackId: String? = nil, muted: Bool? = nil) {
        self.timelineOffset = timelineOffset
        self.clipRelativeOffset = clipRelativeOffset
        self.linkedShotId = linkedShotId
        self.startTime = startTime
        self.endTime = endTime
        self.volume = volume
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.trackId = trackId
        self.muted = muted
    }

    enum CodingKeys: String, CodingKey {
        case timelineOffset, clipRelativeOffset, linkedShotId, startTime, endTime, volume, fadeIn, fadeOut, trackId, muted
    }

    /// Values the server accepts (`min(0)`, volume 0…1), rounded to milliseconds; the link is
    /// always sent so `nil` unlinks.
    public func encode(to encoder: Encoder) throws {
        func ms(_ v: Double) -> Double { (max(0, v) * 1000).rounded() / 1000 }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ms(timelineOffset), forKey: .timelineOffset)
        try c.encode(ms(clipRelativeOffset), forKey: .clipRelativeOffset)
        try c.encode(linkedShotId, forKey: .linkedShotId)
        try c.encode(ms(startTime), forKey: .startTime)
        try c.encode(ms(endTime), forKey: .endTime)
        try c.encode(min(max(volume, 0), 1), forKey: .volume)
        try c.encode(ms(fadeIn), forKey: .fadeIn)
        try c.encode(ms(fadeOut), forKey: .fadeOut)
        try c.encodeIfPresent(trackId, forKey: .trackId)
        try c.encodeIfPresent(muted, forKey: .muted)
    }
}

public extension AudioTrack {
    var clipState: AudioClipState {
        AudioClipState(timelineOffset: timelineOffset, clipRelativeOffset: clipRelativeOffset ?? 0, linkedShotId: linkedShotId,
                       startTime: startTime, endTime: trimEnd, volume: volume ?? 1, fadeIn: fadeIn ?? 0, fadeOut: fadeOut ?? 0,
                       trackId: trackId, muted: muted)
    }

    mutating func apply(_ state: AudioClipState) {
        timelineOffset = max(0, state.timelineOffset)
        clipRelativeOffset = max(0, state.clipRelativeOffset)
        linkedShotId = state.linkedShotId
        startTime = state.startTime
        endTime = state.endTime
        volume = state.volume
        fadeIn = state.fadeIn
        fadeOut = state.fadeOut
        if let id = state.trackId { trackId = id }
        if let flag = state.muted { muted = flag }
    }

    func applying(_ state: AudioClipState) -> AudioTrack {
        var copy = self
        copy.apply(state)
        return copy
    }

    /// The state after moving the clip to start at `start` on the timeline. A linked clip
    /// keeps its shot and stores the offset from the shot's start (`shotStart`); it can't
    /// start before its shot, as the server stores no negative offsets.
    func moved(to start: Double, shotStart: Double?) -> AudioClipState {
        var s = clipState
        if s.linkedShotId != nil, let shotStart {
            s.clipRelativeOffset = max(0, start - shotStart)
        } else {
            s.linkedShotId = nil
            s.timelineOffset = max(0, start)
        }
        return s
    }

    /// The state after trimming to `start`…`end` within the file. The sound stays where it
    /// was in time: cutting the start moves the clip's start along with the cut.
    func trimmed(start: Double, end: Double) -> AudioClipState {
        var s = clipState
        let delta = start - startTime
        if linkedShotId != nil { s.clipRelativeOffset = max(0, (clipRelativeOffset ?? 0) + delta) }
        else { s.timelineOffset = max(0, timelineOffset + delta) }
        s.startTime = start
        s.endTime = end
        return s
    }

    /// The earliest the start can be trimmed to without moving the sound: a clip at the very
    /// start of the timeline (or of its shot) can't be extended to the left.
    var earliestTrimStart: Double {
        let room = linkedShotId != nil ? (clipRelativeOffset ?? 0) : timelineOffset
        return max(0, startTime - max(0, room))
    }

    /// Trim points for an edge drag: inside the file, at least `minimum` apart, and the start
    /// no earlier than `earliestTrimStart`.
    func trimForDrag(start: Double, end: Double, minimum: Double = 0.1) -> (start: Double, end: Double) {
        let t = Self.clampedTrim(start: max(start, earliestTrimStart), end: end, duration: duration, minimum: minimum)
        return t
    }
}

public extension APIClient {
    /// Saves an audio clip's whole timeline state in one request.
    func setAudioState(_ id: String, projectId: String, _ state: AudioClipState) async throws {
        let _: JSONValue = try await patch("/api/projects/\(projectId)/audio/\(id)", state)
    }
}
