import Foundation
import Testing
@testable import SparkKit

/// The animatic's and the timeline's viewers change picture
/// at most three times a second. The clock runs at true speed, shots that are due sooner than a
/// third of a second after the last change are skipped, and the end and the export are as before.
///
/// Against main the viewer showed `schedule.blend(at: time)` as it was: ten shots of 0.1 s were
/// ten changes in one second.
@Suite struct ViewerPaceTests {
    static func tenShots(_ seconds: Double = 0.1) -> [Animatic.Entry] {
        (0..<10).map { Animatic.Entry(shotId: "s\($0)", thumbnailUrl: "/uploads/\($0).png", duration: seconds) }
    }

    /// Plays the schedule from 0 at true speed (the wall clock is the clock), sampled every
    /// millisecond, and gives the moments the viewer's picture changed (its first picture too)
    /// and the time the playback ended.
    static func play(_ timeline: [Animatic.Entry], step: Double = 0.001) -> (changes: [(at: Double, shot: Int)], end: Double, marked: [Int?]) {
        let schedule = AnimaticSchedule(timeline)
        var viewer = AnimaticPacedViewer(schedule)
        var changes: [(at: Double, shot: Int)] = []
        var marked: [Int?] = []
        var shown: Int?
        var t = 0.0
        while true {
            let time = min(t, schedule.duration)
            let blend = viewer.blend(at: time, now: time)
            if let index = blend?.incoming.index, index != shown {
                changes.append((at: time, shot: index))
                shown = index
            }
            marked.append(viewer.shownIndex)
            if time >= schedule.duration { return (changes, time, marked) }
            t += step
        }
    }

    /// The most changes in any one second (a window that slides over every change).
    static func mostPerSecond(_ moments: [Double]) -> Int {
        moments.indices.map { i in moments[i...].prefix { $0 < moments[i] + 1 }.count }.max() ?? 0
    }

    @Test func tenShotsOfATenthOfASecondChangeThePictureAtMostThreeTimesASecond() {
        let (changes, end, _) = Self.play(Self.tenShots())
        let moments = changes.map(\.at)
        #expect(Self.mostPerSecond(moments) <= 3, "changes at \(moments)")
        #expect(changes.count < 10, "shorter shots are skipped: \(changes.map(\.shot))")
        // The gaps: never less than the hold.
        for (a, b) in zip(moments, moments.dropFirst()) { #expect(b - a >= ViewerPace<Int>.minimumHold - 1e-9) }
        // The clock is not slowed: the end is where it was, and the last shot is reached.
        #expect(abs(end - 1.0) < 1e-9)
        #expect(abs(AnimaticSchedule(Self.tenShots()).duration - 1.0) < 1e-9)
        #expect(changes.first?.shot == 0, "the first shot is shown at once")
    }

    @Test func theSameAtThirtyTicksASecondAsTheRealTimer() {
        let (changes, end, _) = Self.play(Self.tenShots(0.05), step: 1.0 / 30)
        #expect(Self.mostPerSecond(changes.map(\.at)) <= 3)
        #expect(abs(end - 0.5) < 1e-9)
    }

    @Test func theMarkedRowFollowsTheViewer() {
        let schedule = AnimaticSchedule(Self.tenShots())
        var viewer = AnimaticPacedViewer(schedule)
        var rowChanges: [Double] = []
        var row: Int?
        for k in 0...1000 {
            let t = Double(k) / 1000
            let shown = viewer.blend(at: t, now: t)?.incoming.index
            #expect(viewer.shownIndex == shown, "the row is the viewer's shot")
            if viewer.shownIndex != row { rowChanges.append(t); row = viewer.shownIndex }
        }
        #expect(Self.mostPerSecond(rowChanges) <= 3)
    }

    @Test func ordinaryShotsAreShownAsBeforeWithTheirDissolves() {
        var timeline = Self.tenShots(2)
        timeline[1].transition = "dissolve"
        let schedule = AnimaticSchedule(timeline)
        var viewer = AnimaticPacedViewer(schedule)
        for k in 0...4000 {
            let t = Double(k) / 1000
            #expect(viewer.blend(at: t, now: t) == schedule.blend(at: t), "at \(t)")
        }
    }

    @Test func aDissolveFadesOnlyFromAShotThatWasShown() {
        var timeline = Self.tenShots()
        for i in timeline.indices { timeline[i].transition = "dissolve" }
        let schedule = AnimaticSchedule(timeline)
        var viewer = AnimaticPacedViewer(schedule)
        var shown: Set<Int> = []
        for k in 0...1000 {
            let t = Double(k) / 1000
            guard let blend = viewer.blend(at: t, now: t) else { continue }
            if let outgoing = blend.outgoing { #expect(shown.contains(outgoing.index), "faded from \(outgoing.index), never shown") }
            if blend.opacity >= 1 { shown.insert(blend.incoming.index) }
        }
    }

    @Test func theExportIsNotChanged() {
        let schedule = AnimaticSchedule(Self.tenShots())
        let (frames, total) = schedule.videoFrames(fps: 30)
        #expect(Set(frames.map(\.shot)) == Set(0..<10), "every shot is in the export")
        #expect(total == 30)
    }

    @Test func aPausedViewerShowsTheDueShotWhenTheHoldIsOver() {
        var pace = ViewerPace<Int>()
        #expect(pace.show(0, at: 10) == 0)
        #expect(pace.show(5, at: 10.1) == 0, "too soon: held")
        #expect(abs(pace.wait(at: 10.1) - (ViewerPace<Int>.minimumHold - 0.1)) < 1e-9)
        #expect(pace.show(5, at: 10.0 + ViewerPace<Int>.minimumHold + 1e-6) == 5)
        #expect(pace.previous == 0)
        #expect(ViewerPace<Int>.mayBeSkipped(duration: 0.3) && !ViewerPace<Int>.mayBeSkipped(duration: 0.5))
    }
}
