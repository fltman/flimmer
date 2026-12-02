import Foundation
import Testing
@testable import SparkKit

/// The catalog as the built package reads it: every key gives its Swedish text under `.swedish`
/// and its English text under `.english`, values go in by position, and a count picks the plural.
@Suite struct LocalizationTests {
    struct Catalog: Decodable {
        struct Entry: Decodable { var localizations: [String: Localized] }
        struct Localized: Decodable {
            struct Unit: Decodable { var value: String }
            struct Variations: Decodable { var plural: [String: Variant] }
            struct Variant: Decodable { var stringUnit: Unit }
            var stringUnit: Unit?
            var variations: Variations?
        }
        var sourceLanguage: String
        var strings: [String: Entry]
    }

    static func catalog() throws -> Catalog {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SparkKit/Resources/Localizable.xcstrings")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    static func lookUp(_ key: String, count: Int? = nil, _ values: [String] = []) -> String {
        Localization.string(key, count: count, values, bundle: Localization.bundle)
    }

    @Test func everyTextWithoutValuesIsFoundInBothLanguages() throws {
        let catalog = try Self.catalog()
        #expect(catalog.sourceLanguage == "sv")
        var plain = 0
        for (key, entry) in catalog.strings {
            for (language, override) in [("sv", Localization.Override.swedish), ("en", .english)] {
                guard let text = entry.localizations[language]?.stringUnit?.value, !text.contains("%") else { continue }
                plain += 1
                let found = Localization.$override.withValue(override) { Self.lookUp(key) }
                #expect(found == text, "\(key) in \(language)")
            }
        }
        #expect(plain > 0)
    }

    /// A text with values or plural variants: every "%@" gets its value, in both languages, and
    /// nothing of the format is left in the result.
    @Test func textsWithValuesTakeThemInBothLanguages() throws {
        for (key, entry) in try Self.catalog().strings {
            for (language, override) in [("sv", Localization.Override.swedish), ("en", .english)] {
                guard let localized = entry.localizations[language] else { continue }
                let variants = localized.stringUnit.map { [$0.value] } ?? (localized.variations?.plural.values.map(\.stringUnit.value) ?? [])
                let used = variants.flatMap(Self.placeholders)
                let counted = used.contains { $0.type == "lld" }
                let values = Set(used.filter { $0.type == "@" }.map(\.position)).count
                guard counted || values > 0 else { continue }
                for count in counted ? [1, 2] : [0] {
                    let marks = (0..<values).map { "«\($0)»" }
                    let found = Localization.$override.withValue(override) { Self.lookUp(key, count: counted ? count : nil, marks) }
                    #expect(Self.placeholders(found).isEmpty, "\(key) in \(language): \(found)")
                    #expect(marks.allSatisfy { found.contains($0) }, "\(key) in \(language) leaves out a value: \(found)")
                    #expect(found != key, "\(key) in \(language) is not found")
                }
            }
        }
    }

    /// The placeholders a text uses, with their argument positions: "%@ … %lld" is 1 and 2;
    /// "%2$@ … %1$lld" is 2 and 1. ("%%" is a percent sign, not a placeholder.)
    static func placeholders(_ text: String) -> [(position: Int, type: String)] {
        var result: [(position: Int, type: String)] = [], next = 0
        for match in text.replacingOccurrences(of: "%%", with: "").matches(of: /%(?:(\d+)\$)?(@|lld)/) {
            if let number = match.1.flatMap({ Int($0) }) { result.append((number, String(match.2))) } else { next += 1; result.append((next, String(match.2))) }
        }
        return result
    }

    /// The app's own catalog, read as a file (the app has no unit tests of its own): the count of
    /// unread messages has its singular in both languages.
    @Test func theAppsCatalogHasTheSingularOfUnreadMessages() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Resources/Localizable.xcstrings")
        let entry = try #require(try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).strings["projects.unreadInTeamChat"])
        let swedish = try #require(entry.localizations["sv"]?.variations?.plural), english = try #require(entry.localizations["en"]?.variations?.plural)
        #expect(swedish["one"]?.stringUnit.value.contains("oläst i teamchatten") == true)
        #expect(swedish["other"]?.stringUnit.value.contains("olästa i teamchatten") == true)
        #expect(english["one"]?.stringUnit.value.contains("unread message in") == true)
        #expect(english["other"]?.stringUnit.value.contains("unread messages in") == true)
    }

    @Test func numbersAndListsFollowTheChosenRegionAndLanguage() {
        Localization.$override.withValue(.swedish) {
            #expect(Localization.number(2.5) == "2,5")
            #expect(Localization.list(["a", "b", "c"]) == "a, b och c")
            #expect(Localization.language == "sv")
        }
        Localization.$override.withValue(.english) {
            #expect(Localization.number(2.5) == "2.5")
            #expect(Localization.list(["a", "b", "c"]) == "a, b, and c")
            #expect(Localization.language == "en")
        }
        #expect(["sv", "en"].contains(Localization.language))
    }
}
