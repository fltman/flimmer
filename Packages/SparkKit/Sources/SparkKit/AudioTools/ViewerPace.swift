import Foundation

/// At most three changes of picture per second in Flimmer's own viewers (WCAG 2.3.1, the flash
/// rule). An animatic's shots can be a tenth of a second
/// long, and the timeline's can be as short, so the viewer would cut up to ten times a second.
///
/// The clock is never slowed: time, sound and the end are as before. What the viewer SHOWS
/// changes at most once per `minimumHold` of the wall clock: a shot that is due sooner than that
/// after the last change is skipped, and the viewer goes straight to the shot that is due when
/// the hold is over. The same with and without Reduce Motion (a cut is not motion). The marked row
/// of the current shot follows the viewer. An export is the user's own material and is not
/// changed (`AnimaticSchedule.videoFrames`).
public struct ViewerPace<Key: Hashable & Sendable>: Sendable {
    /// The shortest time a picture is shown: a little over a third of a second, so that no
    /// second (any second, not only whole ones) has more than three changes.
    public static var minimumHold: Double { 0.334 }

    /// What is shown now (nil before anything was).
    public private(set) var shown: Key?
    /// What was shown before `shown` (for a dissolve, which may only fade from what was seen).
    public private(set) var previous: Key?
    /// When `shown` began, on the wall clock (seconds).
    public private(set) var shownAt: Double = -.infinity

    public init() {}

    /// What to show when `due` is due and the wall clock says `now`: `due` when the last change
    /// is at least `minimumHold` ago (or nothing is shown yet), else what is shown now.
    public mutating func show(_ due: Key?, at now: Double) -> Key? {
        guard due != shown else { return shown }
        // (A clock that went back is a new start: a test's, or the system's after sleep.)
        if shown == nil || now - shownAt >= Self.minimumHold || now < shownAt {
            previous = shown
            shown = due
            shownAt = now
        }
        return shown
    }

    /// How long until what is due may be shown (0: now). A viewer that is not ticking (paused,
    /// a seek) asks again after this.
    public func wait(at now: Double) -> Double {
        max(0, shownAt + Self.minimumHold - now)
    }

    /// Whether a shot of this length can be skipped by the viewer: the list warns of it.
    public static func mayBeSkipped(duration seconds: Double) -> Bool { seconds < minimumHold }
}

/// The animatic's viewer under the flash rule: which shot it shows at the clock's `time`.
public struct AnimaticPacedViewer: Sendable {
    public let schedule: AnimaticSchedule
    private var pace = ViewerPace<Int>()

    public init(_ schedule: AnimaticSchedule) { self.schedule = schedule }

    /// The shot shown now (its index), for the list's marked row.
    public var shownIndex: Int? { pace.shown }

    /// How long until the due shot may be shown (`ViewerPace.wait`).
    public func wait(at now: Double) -> Double { pace.wait(at: now) }

    /// What the viewer draws at the clock's `time` (true speed) when the wall clock says `now`:
    /// the due shot, with its dissolve as the export has it, once the hold allows it; otherwise
    /// the shot that is shown, still. A dissolve fades only from the shot that was shown.
    public mutating func blend(at time: Double, now: Double) -> AnimaticSchedule.Blend? {
        guard let due = schedule.item(at: time) else { return nil }
        guard let index = pace.show(due.index, at: now), schedule.items.indices.contains(index) else { return nil }
        if index == due.index, let blend = schedule.blend(at: time), blend.outgoing == nil || blend.outgoing?.index == pace.previous {
            return blend
        }
        return AnimaticSchedule.Blend(incoming: schedule.items[index], outgoing: nil, opacity: 1)
    }
}

public extension TimelineLayout {
    /// What the timeline's viewer shows at `time`, as one key for `ViewerPace`: the shot and its
    /// clip (nil where there is no shot).
    func viewerKey(at time: Double) -> String? {
        shot(at: time).map { entry in "\(entry.id)/\(entry.segment(at: time)?.id ?? "-")" }
    }
}
