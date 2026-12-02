import CoreGraphics
import Testing
@testable import SparkKit

// A NEW NOTE WITHOUT A POSITION COVERS NOTHING (Sources/SparkKit/Sync/CanvasPlacement.swift).
@Suite struct CanvasPlacementTests {
    private let note = CGSize(width: 200, height: 150)

    @Test func aFreeSpotIsKept() {
        let preferred = CGPoint(x: 300, y: 200)
        #expect(CanvasPlacement.freeOrigin(for: note, preferred: preferred, occupied: []) == preferred)
        let far = CGRect(x: 2000, y: 2000, width: 400, height: 300)
        #expect(CanvasPlacement.freeOrigin(for: note, preferred: preferred, occupied: [far]) == preferred)
    }

    /// What the look run did: three notes through the agent API, none with a position, with a
    /// sound node in the middle of the view. None covers another or the sound node.
    @Test func notesAddedOneAfterAnotherNeverCoverEachOtherOrAnExistingNode() {
        let preferred = CGPoint(x: 400, y: 300)
        var occupied = [CGRect(x: 380, y: 320, width: 280, height: 64)]   // the sound node
        for _ in 0..<12 {
            let origin = CanvasPlacement.freeOrigin(for: note, preferred: preferred, occupied: occupied)
            let frame = CGRect(origin: origin, size: note)
            for other in occupied {
                #expect(!frame.insetBy(dx: -19.5, dy: -19.5).intersects(other), "\(frame) is on or too near \(other)")
            }
            occupied.append(frame)
        }
        // They stay near where they were asked for: the twelve are within a few notes' distance.
        let farthest = occupied.dropFirst().map { hypot($0.minX - preferred.x, $0.minY - preferred.y) }.max() ?? 0
        #expect(farthest < 1000)
    }

    @Test func theNearestFreeSpotIsTakenAndTiesGoRightThenDown() {
        let preferred = CGPoint(x: 0, y: 0)
        // A node exactly where the note would go: the note moves the shortest way that clears it.
        let inTheWay = CGRect(x: 0, y: 0, width: 200, height: 150)
        let origin = CanvasPlacement.freeOrigin(for: note, preferred: preferred, occupied: [inTheWay])
        // Down (150 + 20 → 200 on the grid) is nearer than right (200 + 20 → 240).
        #expect(origin == CGPoint(x: 0, y: 200))
        // A square in the way: right and down are equally near, and right wins.
        let square = CGSize(width: 100, height: 100)
        let same = CanvasPlacement.freeOrigin(for: square, preferred: preferred, occupied: [CGRect(origin: .zero, size: square)])
        #expect(same == CGPoint(x: 120, y: 0))
        // The same input gives the same answer.
        #expect(CanvasPlacement.freeOrigin(for: note, preferred: preferred, occupied: [inTheWay]) == origin)
    }

    @Test func whenNothingNearIsFreeTheNodeGoesBesideEverything() {
        let wall = CGRect(x: -10_000, y: -10_000, width: 20_000, height: 20_000)
        let origin = CanvasPlacement.freeOrigin(for: note, preferred: .zero, occupied: [wall])
        #expect(origin == CGPoint(x: 10_020, y: 0))
        // Nodes without a size (a line being drawn) are not in the way.
        #expect(CanvasPlacement.freeOrigin(for: note, preferred: .zero, occupied: [CGRect(x: 0, y: 0, width: 0, height: 0)]) == .zero)
    }
}
