import Foundation

/// The app's own source, for tests that read it (the app has no unit-test target). Read through
/// `SourceCorpus`: once per process, and never on the main thread.
enum AppSource {
    static let repo = SourceCorpus.repo

    static func read(_ path: String) throws -> String { defaultKeysSpelledOut(try SourceCorpus.text(path)) }

    /// `read`, off the main actor: for a test that stays on it for the rest of its work.
    @concurrent static func load(_ path: String) async throws -> String { defaultKeysSpelledOut(try SourceCorpus.text(path)) }

    /// `text` with every `.sparkDefaultAction()` written as the `.keyboardShortcut(.defaultAction)` it is
    /// (SparkTheme: the default button, with the readable fill; block dark). The tests that find a default
    /// button by its key (ReturnNeverConfirmsTests and the questions' own tests) read the app through
    /// `read`, `load`, `HitTargetTests.source` and `ReturnNeverConfirmsTests.files`, so they see every
    /// default button whichever way it is written. A bare `.keyboardShortcut(.defaultAction)` in the app
    /// is refused by `AccentColourTests`, which reads the code as it is (`SourceCorpus`).
    nonisolated static func defaultKeysSpelledOut(_ text: String) -> String {
        text.replacingOccurrences(of: ".sparkDefaultAction()", with: ".keyboardShortcut(.defaultAction)")
    }

    static func swiftFiles(under dir: String) -> [String] { SourceCorpus.files(under: dir) }

    /// The declaration that starts with `signature`, to its closing brace.
    static func body(of signature: String, in source: String) -> String? {
        guard let start = source.range(of: signature),
              let open = source[start.upperBound...].firstIndex(of: "{") else { return nil }
        var depth = 0, i = open
        while i < source.endIndex {
            if source[i] == "{" { depth += 1 }
            if source[i] == "}" { depth -= 1; if depth == 0 { return String(source[start.lowerBound...i]) } }
            i = source.index(after: i)
        }
        return nil
    }
}
