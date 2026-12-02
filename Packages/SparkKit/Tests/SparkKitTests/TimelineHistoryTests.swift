import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite struct EditHistoryTests {
    // 15
    @Test func tvåHistorikerDelarKönMenRensasVarFörSig() async {
        let m = manager()
        let queue = EditQueue()
        let timeline = EditHistory(queue: queue), shots = EditHistory(queue: queue)
        var order: [String] = []
        step(m) {
            shots.perform("Flytta shot", undoManager: m,
                          perform: { try? await Task.sleep(for: .milliseconds(30)); order.append("flytt") }, undo: {})
        }
        step(m) { timeline.perform("Flytta ljudklipp", undoManager: m, perform: { order.append("ljud") }, undo: {}) }
        await queue.idle()
        #expect(order == ["flytt", "ljud"], "serveranropen i den ordning de gjordes, över båda historikerna")
        timeline.clear(m)
        #expect(m.canUndo && m.undoActionName == "Flytta shot", "tidslinjens steg går när den stängs, shotens står kvar")
    }

    /// An undo manager that groups by hand, as the run loop does in the app.
    private func manager() -> UndoManager {
        let m = UndoManager()
        m.groupsByEvent = false
        return m
    }

    private func step(_ m: UndoManager, _ body: () -> Void) {
        m.beginUndoGrouping(); body(); m.endUndoGrouping()
    }

    @Test func eachEditIsOneUndoStepAndRedoRepeatsIt() async {
        let m = manager()
        let history = EditHistory()
        var value = 0
        var calls: [String] = []
        step(m) {
            history.perform("Flytta ljudklipp", undoManager: m,
                            perform: { value = 5; calls.append("do") }, undo: { value = 0; calls.append("undo") })
        }
        await history.idle()
        #expect(value == 5 && m.canUndo && m.undoActionName == "Flytta ljudklipp")
        m.undo()
        await history.idle()
        #expect(value == 0 && !m.canUndo && m.canRedo && m.redoActionName == "Flytta ljudklipp")
        m.redo()
        await history.idle()
        #expect(value == 5 && m.canUndo && !m.canRedo)
        #expect(calls == ["do", "undo", "do"])
    }

    @Test func undoWaitsForTheEditsOwnSave() async {
        let m = manager()
        let history = EditHistory()
        var log: [String] = []
        step(m) {
            history.perform("Trimma", undoManager: m, perform: {
                try? await Task.sleep(for: .milliseconds(50))
                log.append("saved")
            }, undo: { log.append("undone") })
        }
        m.undo()            // right away, before the save has finished
        #expect(history.pending == 2)
        await history.idle()
        #expect(log == ["saved", "undone"])
        #expect(history.pending == 0)
    }

    @Test func recordedStepsAndClearing() async {
        let m = manager()
        let history = EditHistory()
        var value = 1
        step(m) { history.record("Volym", undoManager: m, undo: { value = 1 }, redo: { value = 2 }) }
        value = 2
        step(m) { history.record("Volym", undoManager: m, undo: { value = 2 }, redo: { value = 3 }) }
        value = 3
        m.undo(); await history.idle()
        #expect(value == 2)
        m.undo(); await history.idle()
        #expect(value == 1 && !m.canUndo)
        m.redo(); await history.idle()
        #expect(value == 2)
        history.clear(m)
        #expect(!m.canUndo && !m.canRedo)
    }

    @Test func worksWithoutAnUndoManager() async {
        let history = EditHistory()
        var done = false
        history.perform("x", undoManager: nil, perform: { done = true }, undo: {})
        await history.idle()
        #expect(done)
    }
}

@Suite struct AudioClipStateTests {
    @Test func stateRoundTripsAndEncodesForThePatch() throws {
        var t = AudioTrack(id: "a", duration: 6, startTime: 1, endTime: 0, timelineOffset: 2.12345)
        t.volume = 0.5; t.fadeIn = 0.25
        let s = t.clipState
        #expect(s.endTime == 6, "untrimmed end is the file's end")
        #expect(t.applying(s).clipState == s)
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(s)) as? [String: Any])
        #expect(json["timelineOffset"] as? Double == 2.123 && json["volume"] as? Double == 0.5)
        #expect(json.keys.contains("linkedShotId") && json["linkedShotId"] is NSNull, "nil is sent so it unlinks")
        #expect(Set(json.keys) == ["timelineOffset", "clipRelativeOffset", "linkedShotId", "startTime", "endTime", "volume", "fadeIn", "fadeOut"])
    }

    @Test func movingKeepsTheLinkAndTheShotOffset() {
        let linked = AudioTrack(id: "a", duration: 4, timelineOffset: 0, linkedShotId: "s1", clipRelativeOffset: 1)
        let moved = linked.moved(to: 7.5, shotStart: 6)
        #expect(moved.linkedShotId == "s1" && moved.clipRelativeOffset == 1.5)
        #expect(linked.moved(to: 5, shotStart: 6).clipRelativeOffset == 0, "never before its shot")
        let free = AudioTrack(id: "b", duration: 4, timelineOffset: 3)
        #expect(free.moved(to: -2, shotStart: nil).timelineOffset == 0)
        #expect(free.moved(to: 9, shotStart: nil).timelineOffset == 9)
    }

    @Test func trimmingTheStartKeepsTheSoundInPlace() {
        let t = AudioTrack(id: "a", duration: 10, startTime: 2, endTime: 8, timelineOffset: 5)
        let s = t.trimmed(start: 3, end: 8)
        #expect(s.timelineOffset == 6 && s.startTime == 3 && s.endTime == 8)
        // File second 4 plays at timeline second 7 before and after.
        #expect(t.timelineOffset + (4 - t.startTime) == s.timelineOffset + (4 - s.startTime))
    }

    @Test func aClipAtTheStartCannotBeExtendedLeftwards() {
        // Linked at its shot's very start: extending the start would move the sound.
        let linked = AudioTrack(id: "a", duration: 10, startTime: 3, endTime: 8, linkedShotId: "s", clipRelativeOffset: 0)
        #expect(linked.earliestTrimStart == 3)
        #expect(linked.trimForDrag(start: 1, end: 8) == (3, 8))
        let free = AudioTrack(id: "b", duration: 10, startTime: 3, endTime: 8, timelineOffset: 1)
        #expect(free.earliestTrimStart == 2)
        let trim = free.trimForDrag(start: 0, end: 8)
        #expect(trim == (2, 8))
        #expect(free.trimmed(start: trim.start, end: trim.end).timelineOffset == 0)
    }
}
