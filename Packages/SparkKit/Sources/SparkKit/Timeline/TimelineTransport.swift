import Foundation
import Observation

/// The timeline's playhead and whether it plays, in the project's session: the
/// timeline view reads and moves it, and an agent moves it with `timeline.seek`. It lives
/// between mode switches, and an agent can place it without a click.
///
/// The series' shared rules: an agent never moves the playhead while the timeline plays ("gå till" during a
/// performance needs the user's switch, which Flimmer does not have), and nothing here starts
/// playback.
@MainActor @Observable
public final class TimelineTransport {
    /// Who moves the playhead: the user's click may move it during playback, an agent may not.
    public enum Mover: Sendable { case user, agent }

    public enum SeekResult: Equatable, Sendable {
        case moved(Double)
        case refused(UnavailableReason)
    }

    public var playhead: Double = 0
    public var isPlaying = false
    /// The timeline's length, kept by the timeline view (and worked out by the session for an
    /// agent when the view has not been shown).
    public var duration: Double = 0
    public var rate: FrameRate

    /// The timeline view while it is shown: a move restarts its players from the new place
    /// when it plays, and `reveal` scrolls the playhead into view.
    @ObservationIgnored public var onMove: ((_ seconds: Double, _ reveal: Bool) -> Void)?

    public init(rate: FrameRate = .fps24) {
        self.rate = rate
    }

    /// Moves the playhead to the nearest whole frame of `seconds`, within 0 … the length.
    @discardableResult
    public func seek(to seconds: Double, by mover: Mover, reveal: Bool = false) -> SeekResult {
        if mover == .agent, isPlaying { return .refused(.playing) }
        let clamped = min(max(0, seconds.isFinite ? seconds : 0), max(0, duration))
        var snapped = rate.seconds(ofFrame: rate.nearestFrame(clamped))
        if snapped > duration { snapped = rate.seconds(ofFrame: rate.frameIndex(duration)) }
        playhead = max(0, snapped)
        onMove?(playhead, reveal)
        return .moved(playhead)
    }

    @discardableResult
    public func seek(frame: Int, by mover: Mover, reveal: Bool = false) -> SeekResult {
        seek(to: rate.seconds(ofFrame: max(0, frame)), by: mover, reveal: reveal)
    }

    /// `HH:MM:SS:FF` (or the window's `M:SS:FF`) in the project's frame rate, non-drop: nil when
    /// it is not a timecode at that rate.
    public func seek(timecode: String, by mover: Mover, reveal: Bool = false) -> SeekResult? {
        guard let frame = Self.frame(of: timecode, rate: rate) else { return nil }
        return seek(frame: frame, by: mover, reveal: reveal)
    }

    /// The frame a timecode names, nil when it is not one at `rate`.
    public static func frame(of timecode: String, rate: FrameRate) -> Int? {
        let parts = timecode.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3 || parts.count == 4, parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        let values = parts.compactMap { $0 }
        let base = max(1, rate.timebase)
        let (h, m, s, f) = values.count == 4 ? (values[0], values[1], values[2], values[3]) : (0, values[0], values[1], values[2])
        guard f < base, s < 60, values.count == 3 || m < 60 else { return nil }
        return ((h * 60 + m) * 60 + s) * base + f
    }

    /// `HH:MM:SS:FF` for an agent, non-drop, at `rate`.
    public static func timecode(_ seconds: Double, rate: FrameRate) -> String {
        let frame = rate.frameIndex(seconds)
        let base = max(1, rate.timebase)
        let secs = frame / base
        return String(format: "%02d:%02d:%02d:%02d", secs / 3600, (secs / 60) % 60, secs % 60, frame % base)
    }

    /// What `status.get` and `timeline.seek` answer.
    public var agentFields: [String: JSONValue] {
        ["playhead": .number(playhead), "frame": .number(Double(rate.frameIndex(playhead))),
         "timecode": .string(Self.timecode(playhead, rate: rate)), "playing": .bool(isPlaying)]
    }
}
