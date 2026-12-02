import Foundation
import Testing
@testable import SparkKit

@Suite struct TimecodeTests {
    @Test func tenthsRoundInsteadOfTruncating() {
        // 3 + 2.5 + 4 + 2 + 3 + 3.5 + 1.7 is 19.699999… in binary: it used to read 0:19.6.
        let total = [3, 2.5, 4, 2, 3, 3.5, 1.7].reduce(0, +)
        #expect(Timecode.tenths(total) == "0:19.7")
        #expect(Timecode.tenths(0) == "0:00.0" && Timecode.tenths(59.96) == "1:00.0" && Timecode.tenths(61.25) == "1:01.3")
        #expect(Timecode.tenths(-1) == "0:00.0")
    }

    @Test func framesAtTheProjectRate() {
        #expect(Timecode.frames(19.7, fps: 24) == "0:19:16")
        #expect(Timecode.frames(0.5, fps: 24) == "0:00:12", "exact frame boundaries are not lost to rounding")
        #expect(Timecode.frames(62.04, fps: 25) == "1:02:01")
        #expect(Timecode.frameIndex(1.0 / 3.0, fps: 30) == 10)
    }

    @Test func steppingMovesOneFrame() {
        #expect(Timecode.stepped(1.0, frames: 1, fps: 24) == 25.0 / 24)
        #expect(Timecode.stepped(1.01, frames: -1, fps: 24) == 23.0 / 24, "from inside frame 24 back to frame 23")
        #expect(Timecode.stepped(0, frames: -1, fps: 24) == 0)
    }
}

@Suite struct TimelineSnapTests {
    @Test func nearestEdgeSnapsWithinTolerance() {
        #expect(TimelineSnap.adjustment(edges: [4.9], targets: [5, 10], tolerance: 0.2) == 5 - 4.9)
        #expect(TimelineSnap.adjustment(edges: [4.5], targets: [5, 10], tolerance: 0.2) == 0, "too far: no snap")
        // Of a clip's two edges, the closer one wins.
        let d = TimelineSnap.adjustment(edges: [2.95, 6.15], targets: [3, 6], tolerance: 0.2)
        #expect(abs(d - 0.05) < 1e-9)
        #expect(TimelineSnap.snapped(9.93, targets: [10], tolerance: 0.1) == 10)
    }

    @Test func targetsAreCutsPlayheadAndOtherClips() {
        var a = Shot(id: "a", sceneId: "s", name: "a"); a.duration = 3
        var b = Shot(id: "b", sceneId: "s", name: "b"); b.duration = 2
        let layout = TimelineLayout(shots: [a, b], tracks: [AudioTrack(id: "m", duration: 4, timelineOffset: 1),
                                                           AudioTrack(id: "x", duration: 1, timelineOffset: 7)])
        let t = Set(TimelineSnap.targets(in: layout, playhead: 2.5, excluding: ["x"]))
        #expect(t == [0, 2.5, 3, 5, 1])
    }
}

@Suite struct WaveformScaleTests {
    @Test func aSingleSpikeDoesNotFlattenTheWaveform() {
        // What the server sent for every WAV with a LIST chunk: one full-scale header peak.
        let peaks = [1.0] + Array(repeating: 0.11, count: 599)
        #expect(WaveformScale.reference(peaks) == 0.11)
        #expect(WaveformScale.reference([0.2, 0.5, 0.9]) == 0.5)
        #expect(WaveformScale.reference([]) == 1 && WaveformScale.reference([0, 0]) == 1)
    }
}
