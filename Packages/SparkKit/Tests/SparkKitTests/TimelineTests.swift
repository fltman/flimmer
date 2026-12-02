import Foundation
import Testing
@testable import SparkKit

@Suite struct TimelineLayoutTests {
    func shot(_ id: String, _ d: Double?) -> Shot {
        var s = Shot(id: id, sceneId: "sc", name: id)
        s.duration = d
        return s
    }

    @Test func shotsGetDefaultDurationAndConsecutiveStarts() {
        let layout = TimelineLayout(shots: [shot("a", 2), shot("b", nil), shot("c", 0), shot("d", 1.5)], tracks: [])
        #expect(layout.shots.map(\.start) == [0, 2, 5, 8])
        #expect(layout.duration == 9.5)
        #expect(layout.shot(at: 4.9)?.id == "b" && layout.shot(at: 5)?.id == "c")
        #expect(layout.shot(at: 99)?.id == "d")
    }

    @Test func movingAClipLeavesTheOthersInTheirLanes() {
        func clip(_ id: String, at offset: Double, _ length: Double, added: String) -> AudioTrack {
            var t = AudioTrack(id: id, duration: length, timelineOffset: offset)
            t.createdAt = added
            return t
        }
        let a = clip("a", at: 0, 6, added: "2026-01-01T00:00:01Z")
        let b = clip("b", at: 0, 2.5, added: "2026-01-01T00:00:02Z")
        let c = clip("c", at: 9, 4, added: "2026-01-01T00:00:03Z")
        func lanes(_ tracks: [AudioTrack]) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: TimelineLayout(shots: [], tracks: tracks).audio.map { ($0.id, $0.lane) })
        }
        #expect(lanes([c, b, a]) == ["a": 0, "b": 1, "c": 0])
        // Moving a later: sorted by position it would swap rows with b; it keeps its lane.
        var moved = a; moved.timelineOffset = 1
        #expect(lanes([b, c, moved]) == ["a": 0, "b": 1, "c": 0])
        // Clips still never overlap in a lane: a over c pushes c down (b now fits beside a).
        moved.timelineOffset = 8
        #expect(lanes([b, c, moved]) == ["a": 0, "b": 0, "c": 1])
    }

    @Test func linkedAudioFollowsShotAndOverlapsGetLanes() {
        let tracks = [
            AudioTrack(id: "music", duration: 30, timelineOffset: 0),
            AudioTrack(id: "line", duration: 10, startTime: 1, endTime: 3, linkedShotId: "b", clipRelativeOffset: 0.5),
            AudioTrack(id: "sfx", duration: 1, timelineOffset: 40),
            AudioTrack(id: "orphan", duration: 1, linkedShotId: "gone"),
        ]
        let layout = TimelineLayout(shots: [shot("a", 2), shot("b", 3)], tracks: tracks)
        let byId = Dictionary(uniqueKeysWithValues: layout.audio.map { ($0.id, $0) })
        #expect(byId["line"]?.start == 2.5 && byId["line"]?.duration == 2)
        #expect(byId["music"]?.lane == 0 && byId["line"]?.lane == 1, "overlap goes to a second lane")
        #expect(byId["sfx"]?.lane == 0, "lane reused after music ends")
        #expect(byId["orphan"] == nil, "clips linked to shots elsewhere are hidden")
        #expect(layout.laneCount == 2 && layout.duration == 41)
    }

    @Test func decodesWaveformInBothShapes() throws {
        let flat = ##"{"id":"1","projectId":"p","filename":"f","originalName":"o.mp3","url":"/u","duration":4,"waveform":[0.1,0.5],"startTime":0,"endTime":4,"timelineOffset":2}"##
        let pairs = ##"{"id":"2","projectId":"p","url":"/u","duration":4,"waveform":[{"min":-0.3,"max":0.2},{"min":-0.1,"max":0.9}],"startTime":0,"endTime":0,"timelineOffset":0}"##
        let a = try JSONDecoder().decode(AudioTrack.self, from: Data(flat.utf8))
        let b = try JSONDecoder().decode(AudioTrack.self, from: Data(pairs.utf8))
        #expect(a.waveform == [0.1, 0.5] && a.playLength == 4)
        #expect(b.waveform == [0.3, 0.9] && b.playLength == 4)
    }
}
