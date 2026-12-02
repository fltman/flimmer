import CoreGraphics
import Foundation
import Testing
@testable import SparkKit

/// The expanded mode of take groups: each member of an
/// expanded group has a row of its own within its track, in the group's order, so Jämmer's takes
/// (all at the same place) no longer lie on top of each other. The timeline draws a clip at
/// `audioTop + row(of:) × 48` and a track `laneRows[i] × 48` high; these tests use the same sums.
@Suite(.swedish) struct ExpandedTakeRowsTests {
    static let rowHeight: CGFloat = 48   // laneHeight 44 + 4, as in TimelineScreen
    static let pixelsPerSecond: CGFloat = 60
    static let lanes = [TimelineTrack(id: "t1", name: "Dialog", position: 0), TimelineTrack(id: "t2", name: "Musik", position: 1)]

    /// A clip in track `track` at `at` seconds on the timeline, added at second `n` (its createdAt orders the takes).
    static func clip(_ id: String, track: String = "t1", at start: Double = 1, length: Double = 2, group: String? = nil,
                     active: Bool = false, added n: Int) -> AudioTrack {
        var c = AudioTrack(id: id, duration: length, timelineOffset: start, trackId: track, createdAt: String(format: "2026-11-19T10:00:%02dZ", n))
        c.originalName = id
        c.takeGroupId = group
        c.takeActive = active
        c.muted = group != nil && !active
        return c
    }

    /// Four takes of one line, all at the same place in the same track, the newest active.
    static let fourTakes: [AudioTrack] = (1...4).map { clip("take\($0)", group: "g", active: $0 == 4, added: $0) }

    static func layout(_ clips: [AudioTrack], expanded: Bool = true) -> TimelineLayout {
        TimelineLayout(shots: [], tracks: clips, lanes: lanes, expanded: expanded ? TakeGroups.groups(in: clips) : [])
    }

    /// The frame the timeline gives an entry.
    static func frame(_ entry: TimelineLayout.AudioEntry, in layout: TimelineLayout) -> CGRect {
        CGRect(x: entry.start * pixelsPerSecond, y: CGFloat(layout.row(of: entry)) * rowHeight,
               width: entry.duration * pixelsPerSecond, height: rowHeight - 4)
    }

    static func subRows(_ layout: TimelineLayout) -> [String: Int] {
        Dictionary(layout.audio.map { ($0.id, $0.subRow) }, uniquingKeysWith: { a, _ in a })
    }

    @Test func fourMembersAtOnePlaceGetFourRowsWhoseFramesDoNotOverlap() {
        let layout = Self.layout(Self.fourTakes)
        #expect(Self.subRows(layout) == ["take1": 0, "take2": 1, "take3": 2, "take4": 3], "oldest on top, in the group's order")
        #expect(layout.laneRows == [4, 1])
        #expect(layout.rowCount == 5)
        let frames = layout.audio.map { Self.frame($0, in: layout) }
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] { #expect(!a.intersects(b), "\(a) and \(b) overlap") }
        }
        // The audio is listed by (start, track, row).
        #expect(layout.audio.map(\.id) == ["take1", "take2", "take3", "take4"])
    }

    @Test func collapsedIsAsBefore() {
        let collapsed = Self.layout(Self.fourTakes, expanded: false)
        let before = TimelineLayout(shots: [], tracks: Self.fourTakes, lanes: Self.lanes)
        #expect(collapsed.laneRows == [1, 1])
        #expect(collapsed.audio.allSatisfy { $0.subRow == 0 })
        #expect(collapsed.audio.map(\.id) == before.audio.map(\.id))
        #expect(collapsed.audio.map { collapsed.row(of: $0) } == before.audio.map(\.lane))
        #expect(collapsed.audio.map { Self.frame($0, in: collapsed) } == before.audio.map { Self.frame($0, in: before) })
        // Without tracks (an older server): one row per packed row, nothing expanded.
        let packed = TimelineLayout(shots: [], tracks: Self.fourTakes.map { var c = $0; c.trackId = nil; return c },
                                    expanded: TakeGroups.groups(in: Self.fourTakes))
        #expect(packed.laneRows == Array(repeating: 1, count: packed.laneCount))
        #expect(packed.audio.allSatisfy { $0.subRow == 0 })
    }

    @Test func twoGroupsThatOverlapInTimeGetSeparateBlocksAndOnesThatDoNotShareRows() {
        let clips = [
            Self.clip("a1", at: 1, group: "A", active: true, added: 1), Self.clip("a2", at: 1, group: "A", added: 2),
            Self.clip("b1", at: 2, group: "B", added: 3), Self.clip("b2", at: 2, group: "B", active: true, added: 4),
            // Later, overlapping neither: shares the first rows.
            Self.clip("c1", at: 10, group: "C", added: 5), Self.clip("c2", at: 10, group: "C", active: true, added: 6),
        ]
        let layout = Self.layout(clips)
        let rows = Self.subRows(layout)
        #expect([rows["a1"], rows["a2"]] == [0, 1], "A starts first: the first block")
        #expect([rows["b1"], rows["b2"]] == [2, 3], "B overlaps A in time: the block after it, not row 0")
        #expect([rows["c1"], rows["c2"]] == [0, 1], "C overlaps neither: back in the first rows")
        #expect(layout.laneRows == [4, 1])
        let frames = layout.audio.map { Self.frame($0, in: layout) }
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] { #expect(!a.intersects(b)) }
        }
    }

    @Test func theTrackBelowGetsTheRightRowAndARowFindsItsTrack() throws {
        let clips = Self.fourTakes + [Self.clip("musik", track: "t2", at: 0, length: 5, added: 9)]
        let layout = Self.layout(clips)
        let music = try #require(layout.audio.first { $0.id == "musik" })
        #expect(layout.row(of: music) == 4, "below the four rows of the expanded group")
        #expect(Self.frame(music, in: layout).minY == 4 * Self.rowHeight)
        #expect(layout.firstRow(ofLane: 1) == 4)
        #expect((0...5).map { layout.lane(atRow: $0) } == [0, 0, 0, 0, 1, 1], "row 5 is past the last track: the last track")
        #expect(layout.lane(atRow: -1) == 0)
        // A track header dragged one row down from the first track's top stays in the first track
        // (its own rows); dragged four rows down it reaches the second.
        #expect(layout.lane(atRow: layout.firstRow(ofLane: 0) + 1) == 0)
        #expect(layout.lane(atRow: layout.firstRow(ofLane: 0) + 4) == 1)
        // A member dragged within its track's rows stays in the track (only its time changes).
        let take2 = try #require(layout.audio.first { $0.id == "take2" })
        #expect(layout.lane(atRow: layout.row(of: take2) + 2) == take2.lane)
    }

    @Test func switchingTheActiveTakeMovesNothingAndAMovedMemberLandsInRowZero() throws {
        let before = Self.subRows(Self.layout(Self.fourTakes))
        // take1 becomes active: the same rows.
        let switched = Self.fourTakes.map { c -> AudioTrack in var c = c; c.takeActive = c.id == "take1"; c.muted = c.id != "take1"; return c }
        #expect(Self.subRows(Self.layout(switched)) == before)
        // take3 moved to the second track: alone of its group there, in its first row; the
        // others close up in the first track, in their order.
        let moved = Self.fourTakes.map { c -> AudioTrack in var c = c; if c.id == "take3" { c.trackId = "t2" }; return c }
        let layout = Self.layout(moved)
        let rows = Self.subRows(layout)
        #expect(rows["take3"] == 0)
        #expect([rows["take1"], rows["take2"], rows["take4"]] == [0, 1, 2])
        #expect(layout.laneRows == [3, 1])
        let take3 = try #require(layout.audio.first { $0.id == "take3" })
        #expect(take3.lane == 1 && layout.row(of: take3) == 3)
        // Moved in time within its track: only its time changes, never its row.
        let later = Self.fourTakes.map { c -> AudioTrack in var c = c; if c.id == "take2" { c.timelineOffset = 1.5 }; return c }
        #expect(Self.subRows(Self.layout(later)) == before)
    }

    @Test func aClickInAMembersRowFindsThatMember() {
        let clips = Self.fourTakes + [Self.clip("musik", track: "t2", at: 0, length: 5, added: 9)]
        let layout = Self.layout(clips)
        for entry in layout.audio {
            let hit = layout.audio(atRow: layout.row(of: entry), time: entry.start + entry.duration / 2)
            #expect(hit?.id == entry.id, "a click in \(entry.id)'s row")
        }
        // Outside the clips, or in a row with nothing at that time: nothing.
        #expect(layout.audio(atRow: 2, time: 0.5) == nil)
        #expect(layout.audio(atRow: 9, time: 1.5) == nil)
    }
}
