import Foundation
import Testing
@testable import SparkKit

/// The language and region a test expects its texts and formats in. A test that compares against
/// Swedish says so (`@Suite(.swedish)` or `@Test(.swedish)`), instead of following the machine
/// it runs on; nothing in the code under test has a fixed language or region.
struct TestLanguage: SuiteTrait, TestTrait, TestScoping {
    let value: Localization.Override
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await Localization.$override.withValue(value) { try await function() }
    }
}

extension Trait where Self == TestLanguage {
    /// Swedish texts, Swedish region (sv_SE).
    static var swedish: Self { Self(value: .swedish) }
    /// English texts, US region (en_US).
    static var english: Self { Self(value: .english) }
}

/// The Swedish and the English text for a key in SparkKit's catalog, for tests that check both.
func bothLanguages(_ text: @Sendable () -> String) -> (sv: String, en: String) {
    (Localization.$override.withValue(.swedish) { text() }, Localization.$override.withValue(.english) { text() })
}
