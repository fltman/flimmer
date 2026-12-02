import Foundation

public extension Shot {
    /// The order of a scene's shots. ONE rule, the same as the server's `lib/shot-order.ts`
    /// (which the render, every export, track planning and shot moves use), so the timeline,
    /// the storyboard and the shot list show what the film plays:
    ///
    ///   1. `sortOrder`
    ///   2. the name, composed (NFC), by Unicode scalar: "Shot 10" before "Shot 2", "B" before
    ///      "a", "Z" before "Å". No locale: a collation would differ between app and server.
    ///   3. the id
    ///
    /// Shots normally have distinct sortOrders (a move renumbers its scene), so 2 and 3 only
    /// decide for shots created with the same number.
    static func timelineOrder(_ a: Shot, _ b: Shot) -> Bool {
        ShotOrder.precedes(sortOrder: a.sortOrder, name: a.name, id: a.id, sortOrder: b.sortOrder, name: b.name, id: b.id)
    }
}

/// The rule itself, on bare values (tests, and rows that are not `Shot`s).
public enum ShotOrder {
    public static func precedes(sortOrder a: Int, name an: String, id ai: String,
                                sortOrder b: Int, name bn: String, id bi: String) -> Bool {
        if a != b { return a < b }
        let byName = compareScalars(an.precomposedStringWithCanonicalMapping, bn.precomposedStringWithCanonicalMapping)
        if byName != 0 { return byName < 0 }
        return compareScalars(ai, bi) < 0
    }

    /// Scalar by scalar (code point order), shorter first.
    static func compareScalars(_ a: String, _ b: String) -> Int {
        var x = a.unicodeScalars.makeIterator()
        var y = b.unicodeScalars.makeIterator()
        while true {
            switch (x.next(), y.next()) {
            case (nil, nil): return 0
            case (nil, _): return -1
            case (_, nil): return 1
            case let (p?, q?):
                if p.value != q.value { return p.value < q.value ? -1 : 1 }
            }
        }
    }
}
