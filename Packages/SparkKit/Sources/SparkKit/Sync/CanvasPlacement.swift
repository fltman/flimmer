import CoreGraphics
import Foundation

/// WHERE A NEW NODE GOES WHEN NOBODY SAID WHERE.
///
/// A note added without a position (Verktyg > Ny lapp, and `POST /api/v1/canvas/notes` without
/// `x` and `y`) used to land in the middle of the view, 24 points from the previous one: on top
/// of it, and on top of whatever node was there (seen in the look run: three notes on each
/// other and on a sound node). The rule now, in one place and pure: the spot NEAREST the
/// preferred one where the new node covers no existing node, with `gap` points of air.
public enum CanvasPlacement {
    /// The distance between the spots that are tried, in canvas points.
    public static let step: CGFloat = 40
    /// How far from the preferred spot the search goes (in steps) before the node is put
    /// beside everything instead.
    public static let reach = 60

    /// The top-left corner for a node of `size`: `preferred` when it is free, else the nearest
    /// spot on a grid of `step` points around it that is. Ties go right, then down, then left,
    /// then up, so notes added one after another fill in the same order every time. When
    /// nothing within `reach` steps is free, the node goes to the right of everything.
    public static func freeOrigin(for size: CGSize, preferred: CGPoint, occupied: [CGRect], gap: CGFloat = 20) -> CGPoint {
        let obstacles = occupied.filter { $0.width > 0 && $0.height > 0 }
        func isFree(_ origin: CGPoint) -> Bool {
            let wanted = CGRect(origin: origin, size: size).insetBy(dx: -gap, dy: -gap)
            return !obstacles.contains { $0.intersects(wanted) }
        }
        if isFree(preferred) { return preferred }
        for (dx, dy) in offsets {
            let origin = CGPoint(x: preferred.x + CGFloat(dx) * step, y: preferred.y + CGFloat(dy) * step)
            if isFree(origin) { return origin }
        }
        let right = obstacles.map(\.maxX).max() ?? preferred.x
        return CGPoint(x: right + gap, y: preferred.y)
    }

    /// Every grid offset within `reach`, nearest first; ties: right, down, left, up.
    private static let offsets: [(Int, Int)] = {
        var all: [(Int, Int)] = []
        for dx in -reach...reach { for dy in -reach...reach where (dx, dy) != (0, 0) { all.append((dx, dy)) } }
        func rank(_ o: (Int, Int)) -> Int {
            // The direction's order among equally near spots.
            if o.0 > 0 && abs(o.0) >= abs(o.1) { return 0 }
            if o.1 > 0 && abs(o.1) >= abs(o.0) { return 1 }
            if o.0 < 0 && abs(o.0) >= abs(o.1) { return 2 }
            return 3
        }
        return all.sorted { a, b in
            let da = a.0 * a.0 + a.1 * a.1, db = b.0 * b.0 + b.1 * b.1
            if da != db { return da < db }
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            return a.0 != b.0 ? a.0 < b.0 : a.1 < b.1
        }
    }()
}
