import Foundation
import Testing
@testable import SparkKit

/// The English is on (the owner, 2026-12-02): the app follows the Mac's language, Swedish on a
/// Swedish Mac and English on any other, also one whose languages have neither. One switch; with it
/// off, an ordinary start would be Swedish on any Mac and a start that names its languages gets them.
@Suite struct LanguageGateTests {
    static let app = "/Applications/Flimmer.app/Contents/MacOS/Flimmer"

    // MARK: With the switch off (the rule until 2026-12-02)

    @Test func withTheSwitchOffAnOrdinaryStartIsSwedishWhateverTheMacsLanguage() {
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app], englishIsReady: false) == ["sv"])
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-uiTestServer", "http://x", "-ai.noKeychain", "YES"], englishIsReady: false) == ["sv"])
        // The region alone does not name a language: Swedish texts, the asked-for formats.
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-AppleLocale", "en_US"], englishIsReady: false) == ["sv"])
        #expect(LanguageGate.chosenLanguages(arguments: [], englishIsReady: false) == ["sv"])
    }

    @Test func withTheSwitchOffAStartThatNamesItsLanguagesGetsThem() {
        for asked in ["(en)", "(sv)", "(en, sv)"] {
            #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-AppleLanguages", asked], englishIsReady: false) == nil, "\(asked)")
        }
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-uiTestServer", "http://x", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"], englishIsReady: false) == nil)
        // Only the argument itself counts: not a look-alike, and not the program's own path.
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "AppleLanguages", "(en)"], englishIsReady: false) == ["sv"])
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-applelanguages", "(en)"], englishIsReady: false) == ["sv"])
        #expect(LanguageGate.chosenLanguages(arguments: ["-AppleLanguages"], englishIsReady: false) == ["sv"])
    }

    // MARK: With the switch on

    /// The system decides when the Mac's languages have Swedish or English: the first of them the
    /// app has. A Swedish Mac gets Swedish, an English one English, and the gate sets nothing.
    @Test func withTheEnglishOnTheMacsLanguageDecides() {
        for preferred in [["sv-SE"], ["sv"], ["en-US"], ["en-GB", "sv-SE"], ["sv-SE", "en-US"], ["de-DE", "sv-SE"], ["fr-FR", "en-US"]] {
            #expect(LanguageGate.chosenLanguages(arguments: [Self.app], preferred: preferred, englishIsReady: true) == nil, "\(preferred)")
        }
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-AppleLanguages", "(sv)"], preferred: ["sv"], englishIsReady: true) == nil)
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app, "-AppleLanguages", "(en)"], preferred: ["en"], englishIsReady: true) == nil)
    }

    /// A Mac with neither Swedish nor English gets English, not the bundle's development language
    /// (Swedish): its own languages first, English after them.
    @Test func withTheEnglishOnAMacWithNeitherLanguageGetsEnglish() {
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app], preferred: ["de-DE"], englishIsReady: true) == ["de-DE", "en"])
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app], preferred: ["nb-NO", "da-DK"], englishIsReady: true) == ["nb-NO", "da-DK", "en"])
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app], preferred: [], englishIsReady: true) == ["en"])
        // A look-alike is not Swedish or English ("sva", "eng-x" are not the app's languages).
        #expect(LanguageGate.chosenLanguages(arguments: [Self.app], preferred: ["sva"], englishIsReady: true) == ["sva", "en"])
    }

    /// What `apply` does to a process: the languages go into the volatile argument domain (where
    /// `-AppleLanguages` itself is read from), and nothing is saved. Tried on defaults of its own.
    @Test func applyingGivesTheProcessTheArgumentItWasNotStartedWithAndSavesNothing() throws {
        let name = "flimmer-language-gate-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let before = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        LanguageGate.apply(arguments: [Self.app, "-AppleLanguages", "(en)"], defaults: defaults)
        #expect(defaults.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"] as? [String] == before["AppleLanguages"] as? [String], "a start that names its languages is left alone")
        LanguageGate.apply(arguments: [Self.app], defaults: defaults)
        let expected = LanguageGate.chosenLanguages(arguments: [Self.app]) ?? before["AppleLanguages"] as? [String]
        #expect(defaults.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"] as? [String] == expected)
        #expect(defaults.persistentDomain(forName: name)?["AppleLanguages"] == nil, "nothing is written to the settings")
    }

    // MARK: The switch

    /// THE SWITCH IS ON, and stands in one place. The owner decided on 2026-12-02 (via the
    /// coordinator, block english) that the English is finished and the app follows the Mac's
    /// language. Turning it off again is the owner's decision too: it is made by changing
    /// `LanguageGate.englishIsReady` AND this test together, so that no build (a Release build
    /// least of all) changes the language rule by mistake.
    @Test func theSwitchIsOnSinceTheOwnersDecisionOf20261202() throws {
        #expect(LanguageGate.englishIsReady == true)
        let gate = try SourceCorpus.text("Packages/SparkKit/Sources/SparkKit/Support/LanguageGate.swift")
        #expect(gate.contains("public static let englishIsReady = true"), "a plain constant: not a build setting, a default or an environment variable")
        #expect(!gate.contains("#if") && !gate.contains("environment[") && !gate.contains("bool(forKey"))
        // One switch: nothing else in the app or SparkKit decides the language or sets the languages.
        var others: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources/SparkKit"] {
            for url in SourceCorpus.urls(under: folder) {
                guard url.pathExtension == "swift", url.lastPathComponent != "LanguageGate.swift" else { continue }
                // (Comments may name the argument; code may not touch it.)
                let code = try SourceCorpus.text(at: url).split(separator: "\n")
                    .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
                if code.contains("AppleLanguages") || code.contains("englishIsReady") { others.append(url.lastPathComponent) }
            }
        }
        #expect(others.isEmpty, "\(others)")
    }

    /// The gate runs first in the app's `main`, before SwiftUI starts: a bundle that has already
    /// been asked for its language keeps the answer.
    @Test func theGateRunsBeforeAnythingElseInTheApp() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: repo.appendingPathComponent("App/Sources/SparkApp.swift"), encoding: .utf8)
        #expect(app.components(separatedBy: "@main").count == 2, "one entry point")
        let main = try #require(app.range(of: "static func main() {"))
        let body = app[main.upperBound...].prefix(120).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        #expect(Array(body.prefix(2)) == ["LanguageGate.apply()", "SparkApp.main()"])
        #expect(!app.contains("@main\nstruct SparkApp"))
    }
}
