import Foundation

/// Timecodes on the timeline.
public enum Timecode {
    /// `m:ss.t`, rounded to the nearest tenth (19.7 s is 0:19.7, never 0:19.6).
    public static func tenths(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }

    /// `m:ss:ff` at `rate`, for the frame the time falls in. Non-drop: frames are counted
    /// `rate.timebase` to the second (24 at 23.976, 30 at 29.97), so at those rates a second
    /// of timecode is 1.001 s and an hour of it is 3.6 s longer than an hour on the clock. The
    /// exports write the same timecode.
    public static func frames(_ seconds: Double, rate: FrameRate) -> String {
        let frame = rate.frameIndex(seconds)
        let base = max(1, rate.timebase)
        let secs = frame / base
        return String(format: "%d:%02d:%02d", secs / 60, secs % 60, frame % base)
    }

    /// The frame `seconds` falls in.
    public static func frameIndex(_ seconds: Double, rate: FrameRate) -> Int { rate.frameIndex(seconds) }

    /// The time of the frame `steps` frames from the one `seconds` falls in.
    public static func stepped(_ seconds: Double, frames steps: Int, rate: FrameRate) -> Double {
        rate.seconds(ofFrame: max(0, rate.frameIndex(seconds) + steps))
    }

    // A whole number of frames per second is that rate exactly.

    public static func frames(_ seconds: Double, fps: Int) -> String { frames(seconds, rate: FrameRate(num: fps)) }
    public static func frameIndex(_ seconds: Double, fps: Int) -> Int { frameIndex(seconds, rate: FrameRate(num: fps)) }
    public static func stepped(_ seconds: Double, frames steps: Int, fps: Int) -> Double {
        stepped(seconds, frames: steps, rate: FrameRate(num: fps))
    }
}
