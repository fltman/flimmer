import Foundation
import Testing
@testable import SparkKit

/// The Debug read-out's notes about a held main thread (`PlaybackTickWatch`), with every
/// time handed in: no clock, no players.
@Suite struct PlaybackTickWatchTests {
    /// Firings 1/30 s apart from `from`, each done 2 ms after it began; the notes they gave.
    private static func run(_ watch: inout PlaybackTickWatch, from: Double, count: Int, clockStarted: Bool = true) -> [String] {
        var notes: [String] = []
        for i in 0..<count {
            let at = from + Double(i) / 30
            if let note = watch.fired(at: at, playhead: 5, clockStarted: clockStarted) { notes.append(note) }
            if let note = watch.done(at: at + 0.002, began: at, playhead: 5) { notes.append(note) }
        }
        return notes
    }

    @Test func aRunWhoseTimerFiresOnTimeLeavesNoNote() {
        var watch = PlaybackTickWatch()
        watch.play(at: 100)
        #expect(Self.run(&watch, from: 100.033, count: 8, clockStarted: false).isEmpty, "waiting for the clock is not a gap")
        #expect(Self.run(&watch, from: 100.033 + 8.0 / 30, count: 90).isEmpty)
    }

    /// The blind spot: the main thread held from the Play command, so that the run's first
    /// tick is also the first thing to compare with.
    @Test func aHoldBeforeTheFirstTickIsNotedFromThePlayCommand() {
        var watch = PlaybackTickWatch()
        watch.play(at: 100)
        let note = watch.fired(at: 100.866, playhead: 66.7, clockStarted: true)
        #expect(note == "tick 866 ms after the Play command, the run's first, at 66.7")
        #expect(watch.done(at: 100.868, began: 100.866, playhead: 66.7) == nil)
        // From there on each tick is compared with the one before it.
        #expect(Self.run(&watch, from: 100.9, count: 10).isEmpty)
    }

    /// The clock starts inside a firing of another timer and its start holds the main thread
    /// (the film's start, 774 ms when measured): the firings before the clock count as the
    /// ones before.
    @Test func aHoldAtTheClocksStartIsNotedAgainstTheLastFiringBeforeIt() {
        var watch = PlaybackTickWatch()
        watch.play(at: 200)
        #expect(Self.run(&watch, from: 200.033, count: 2, clockStarted: false).isEmpty)
        // Done at 200.068; the main thread is held until 200.843.
        let note = watch.fired(at: 200.843, playhead: 66.74, clockStarted: true)
        #expect(note == "tick 775 ms after the last one, at 66.74")
    }

    @Test func aHoldWhileTheClockStillWaitsSaysSo() {
        var watch = PlaybackTickWatch()
        watch.play(at: 300)
        #expect(watch.fired(at: 300.25, playhead: 10, clockStarted: false) == "tick 250 ms after the Play command, the run's first, at 10.0 (the clock had not started)")
        _ = watch.done(at: 300.251, began: 300.25, playhead: 10)
        #expect(watch.fired(at: 300.5, playhead: 10, clockStarted: false) == "tick 249 ms after the last one, at 10.0 (the clock had not started)")
    }

    @Test func theLimitIsATenthOfASecondAndIsNotItselfAGap() {
        var watch = PlaybackTickWatch()
        watch.play(at: 0)
        #expect(watch.fired(at: PlaybackTickWatch.gapLimit, playhead: 0, clockStarted: true) == nil)
        _ = watch.done(at: 0.1, began: 0.1, playhead: 0)
        #expect(watch.fired(at: 0.202, playhead: 0, clockStarted: true) == "tick 102 ms after the last one, at 0.0")
    }

    /// A gap is counted from the end of the tick before it: a long tick is its own note, and
    /// the tick after it is not blamed for it.
    @Test func aLongTickIsNotedOnceAsTheTickThatTookLong() {
        var watch = PlaybackTickWatch()
        watch.play(at: 0)
        #expect(watch.fired(at: 0.03, playhead: 1, clockStarted: true) == nil)
        #expect(watch.done(at: 0.21, began: 0.03, playhead: 1) == "tick took 180 ms, at 1.0")
        #expect(watch.fired(at: 0.24, playhead: 1.2, clockStarted: true) == nil)
        #expect(watch.done(at: 0.28, began: 0.24, playhead: 1.2) == nil)
    }

    @Test func nothingIsNotedWithoutARunAndANewRunStartsAfresh() {
        var watch = PlaybackTickWatch()
        #expect(watch.fired(at: 50, playhead: 0, clockStarted: false) == nil)
        #expect(watch.done(at: 51, began: 50, playhead: 0) == nil)
        watch.play(at: 60)
        #expect(Self.run(&watch, from: 60.03, count: 3).isEmpty)
        watch.stop()
        // A firing that was already on its way when the run stopped.
        #expect(watch.fired(at: 75, playhead: 0, clockStarted: false) == nil)
        // Paused for a minute, then Play: the pause is not a gap, a hold after the command is.
        watch.play(at: 120)
        #expect(watch.fired(at: 120.03, playhead: 3, clockStarted: false) == nil)
        _ = watch.done(at: 120.031, began: 120.03, playhead: 3)
        watch.stop()
        watch.play(at: 130)
        #expect(watch.fired(at: 130.4, playhead: 3, clockStarted: true) == "tick 400 ms after the Play command, the run's first, at 3.0")
    }
}
