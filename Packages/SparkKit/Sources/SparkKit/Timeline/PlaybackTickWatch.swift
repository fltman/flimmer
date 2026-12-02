import Foundation

/// Watches the main thread over a run of the timeline preview, from the times its timer
/// fires: the notes about gaps in the Debug read-out (`TimelinePlayback.debugState`).
///
/// The run's timer fires 30 times a second on the main thread, from the Play command on
/// (before the clock has started it has nothing to do, but it fires). A main thread that
/// was held shows as a firing that comes late. The watch is given every firing, with the
/// host time, and answers with a note when one came more than `gapLimit` after the one
/// before it, or, for the run's first, after the Play command.
///
/// The first firing counts from the Play command because there is nothing before it to
/// compare with: until 2026-11-16 the note compared each tick with the previous one and
/// began at the first tick after the clock's start, so a main thread held between Play and
/// that tick (774 ms in one measured start, inside the film's start) left no gap note.
///
/// It holds no clock of its own: every time is handed in, so its logic is tested without one.
struct PlaybackTickWatch {
    /// A firing later than this after the one before it is noted.
    static let gapLimit = 0.1
    /// A tick whose own work took longer than this is noted.
    static let tickLimit = 0.05

    /// When the main thread was last known to be free: the Play command, then the end of
    /// each firing. Nil when no run is on.
    private var last: Double?
    private var firings = 0

    /// The Play command, at `host`: taken first thing in `play`, before anything is loaded.
    mutating func play(at host: Double) {
        last = host
        firings = 0
    }

    mutating func stop() { last = nil }

    /// The timer fired at `host`, with the playhead at `playhead`; `clockStarted` is whether
    /// the playhead moves yet. Returns the note for a gap, if there was one.
    mutating func fired(at host: Double, playhead: Double, clockStarted: Bool) -> String? {
        guard let last else { return nil }
        firings += 1
        let gap = host - last
        guard gap > Self.gapLimit else { return nil }
        let ms = Int((gap * 1000).rounded())
        let waiting = clockStarted ? "" : " (the clock had not started)"
        return firings == 1 ? "tick \(ms) ms after the Play command, the run's first, at \(playhead)\(waiting)"
                            : "tick \(ms) ms after the last one, at \(playhead)\(waiting)"
    }

    /// The firing that began at `began` was done at `host`. Returns the note for a tick that
    /// itself took long.
    mutating func done(at host: Double, began: Double, playhead: Double) -> String? {
        guard last != nil else { return nil }
        last = host
        let took = host - began
        return took > Self.tickLimit ? "tick took \(Int((took * 1000).rounded())) ms, at \(playhead)" : nil
    }
}
