import Foundation
@testable import SparkKit

extension SiblingDirectory {
    /// The directory every test uses against a fake sibling: 20 s for the first port and for each
    /// port of the range, where the app has 1 s and 300 ms.
    ///
    /// Under the whole suite (2000 tests, with a sibling building beside it) a fake sibling's
    /// status answer, made in Swift's cooperative pool, has come after more than a second, and
    /// `SiblingDirectory()` then answered `.notRunning` (SiblingTurnRejectionTests, 2026-11-26).
    /// The fake answers in milliseconds when nothing holds it up, so the long limit costs nothing.
    /// Only the tests of the timeouts themselves state other values (SiblingTestIsolationTests
    /// keeps it that way).
    static func forTests(caller: Sibling = .me, kind: SiblingKind = .current, session: URLSession? = nil,
                         privacy: SiblingPrivacy = .shared) -> SiblingDirectory {
        SiblingDirectory(caller: caller, firstPortTimeout: testTimeout, probeTimeout: testTimeout, kind: kind,
                         session: session, privacy: privacy)
    }

    /// The limit of `forTests()`.
    static let testTimeout: TimeInterval = 20
}

extension Sibling {
    /// Every port a real sibling app may listen on (the family's first ports and reserve ranges).
    /// A fake sibling never takes one of them.
    static var realPorts: Set<Int> { Set(all.flatMap(\.ports)) }
}
