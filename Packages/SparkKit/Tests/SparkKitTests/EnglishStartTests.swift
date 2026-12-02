import Foundation
import Testing
@testable import SparkKit

/// An English start shows no Swedish (the owner's decision of 2026-12-02 to turn
/// the English on). Every text the app shows comes from one of the two string catalogs
/// (`Tools/check-strings.py` rule 5, and no file is left on `Tools/i18n-pending.txt`), so the
/// catalogs' English decides: no å, ä or ö outside a name, no Swedish word, and no English text
/// that is the Swedish one unless every word in it is one the two languages share. The word lists
/// are the ones `Tools/check-strings.py` reads (rules 5 and 10): `Tools/swedish-words.txt`,
/// `Tools/english-words.txt` (names that may keep å, ä, ö: Jämmer) and `Tools/same-in-both-languages.txt`.
@Suite struct EnglishStartTests {
    static let catalogs = ["App/Resources/Localizable.xcstrings", "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings"]

    /// One of the word lists, by its path from the repository's root.
    static func words(_ path: String) throws -> Set<String> {
        Set(try SourceCorpus.text(path).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }.map { $0.lowercased() })
    }

    /// The words of a text, without its placeholders and escapes.
    static func tokens(_ text: String) -> [String] {
        text.replacing(/%(?:\d+\$)?(?:@|lld)/, with: " ").replacing(/\\[nt]/, with: " ")
            .split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// What in an English text is Swedish, or nil. `swedish` is the text's Swedish in the same variant.
    static func swedishIn(_ english: String, swedish: String?, stopWords: Set<String>, names: Set<String>, shared: Set<String>) -> String? {
        let tokens = tokens(english)
        if let word = tokens.first(where: { $0.contains(where: { "åäöÅÄÖ".contains($0) }) && !names.contains($0.lowercased()) }) {
            return "\"\(word)\" has å, ä or ö"
        }
        if let word = tokens.first(where: { stopWords.contains($0.lowercased()) && ($0 == $0.lowercased() || $0 == $0.capitalized) }) {
            return "\"\(word)\" is a Swedish word"
        }
        if english == swedish, !tokens.allSatisfy({ shared.contains($0.lowercased()) || $0.allSatisfy(\.isNumber) }) {
            return "the English is the Swedish text"
        }
        return nil
    }

    @Test func noEnglishCatalogTextIsSwedish() throws {
        let stopWords = try Self.words("Tools/swedish-words.txt"), names = try Self.words("Tools/english-words.txt")
        let shared = try Self.words("Tools/same-in-both-languages.txt")
        #expect(stopWords.count > 100 && stopWords.contains("och") && stopWords.contains("inte"))
        var found: [String] = [], checked = 0
        for path in Self.catalogs {
            let catalog = try JSONDecoder().decode(LocalizationTests.Catalog.self, from: Data(SourceCorpus.text(path).utf8))
            for (key, entry) in catalog.strings {
                let english = FolderLanguageTests.variants(entry.localizations["en"]), swedish = FolderLanguageTests.variants(entry.localizations["sv"])
                if english.isEmpty || english.values.contains(where: \.isEmpty) { found.append("\(key): no English"); continue }
                for (variant, text) in english {
                    checked += 1
                    if let why = Self.swedishIn(text, swedish: swedish[variant], stopWords: stopWords, names: names, shared: shared) {
                        found.append("\(key)\(variant.isEmpty ? "" : " " + variant): \(why): \(text)")
                    }
                }
            }
        }
        #expect(checked > 5000, "both catalogs read")
        #expect(found.isEmpty, "\(found.count) English text(s) an English start would show in Swedish: \(found.sorted().prefix(20))")
    }

    /// The detector itself, on texts it must and must not find.
    @Test func theDetectorFindsSwedishAndLetsSharedWordsAndNamesThrough() {
        let stop: Set = ["och", "inte", "bild"], names: Set = ["jämmer"], shared: Set = ["shot", "take", "ok", "s"]
        func find(_ en: String, _ sv: String? = nil) -> String? { Self.swedishIn(en, swedish: sv, stopWords: stop, names: names, shared: shared) }
        #expect(find("Ändra") != nil)
        #expect(find("Open the bild") != nil)
        #expect(find("Och more") != nil)
        #expect(find("Fetstil", "Fetstil") != nil, "the same text, a word the languages do not share")
        #expect(find("Take from Jämmer") == nil, "a name")
        #expect(find("Shot %@", "Shot %@") == nil)
        #expect(find("%lld s", "%lld s") == nil)
        #expect(find("OK", "OK") == nil)
        #expect(find("%1$@ · %2$@", "%1$@ · %2$@") == nil, "nothing to translate")
        #expect(find("OCH") == nil, "an acronym, not the word")
    }

    /// Every file's texts are in the catalogs: the list of files that still have text in the code is empty.
    @Test func noFileHasTextInTheCode() throws {
        let pending = try SourceCorpus.text("Tools/i18n-pending.txt").split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
        #expect(pending.isEmpty, "\(pending)")
    }

    /// The gate no longer makes a start Swedish: an English Mac gets English, a Swedish Mac Swedish
    /// (the system's choice, the gate sets nothing), and a Mac with neither gets English.
    @Test func theGateNoLongerForcesSwedish() {
        #expect(LanguageGate.englishIsReady)
        let app = "/Applications/Flimmer.app/Contents/MacOS/Flimmer"
        #expect(LanguageGate.chosenLanguages(arguments: [app], preferred: ["en-US"]) == nil)
        #expect(LanguageGate.chosenLanguages(arguments: [app], preferred: ["sv-SE"]) == nil)
        #expect(LanguageGate.chosenLanguages(arguments: [app], preferred: ["de-DE"])?.last == "en")
        #expect(LanguageGate.chosenLanguages(arguments: [app, "-AppleLocale", "en_US"], preferred: ["en-US"]) != ["sv"])
    }

    /// The texts SparkKit looks up in English, as the built package reads them, have no Swedish letter outside a name.
    @Test(.english) func sparkKitLooksUpEnglish() throws {
        let names = try Self.words("Tools/english-words.txt")
        #expect(L("common.cancel") == "Cancel")
        #expect(L("quit.question") == "Quit Flimmer?")
        #expect(L("screenplay.scene.opening") == "Opening")
        #expect(Localization.language == "en")
        let catalog = try JSONDecoder().decode(LocalizationTests.Catalog.self, from: Data(SourceCorpus.text(Self.catalogs[1]).utf8))
        var swedish: [String] = []
        for key in catalog.strings.keys where catalog.strings[key]?.localizations["en"]?.stringUnit.map({ !$0.value.contains("%") }) == true {
            let text = Localization.string(key, [], bundle: Localization.bundle)
            if Self.tokens(text).contains(where: { $0.contains(where: { "åäöÅÄÖ".contains($0) }) && !names.contains($0.lowercased()) }) { swedish.append(key) }
        }
        #expect(swedish.isEmpty, "\(swedish.sorted())")
    }
}
