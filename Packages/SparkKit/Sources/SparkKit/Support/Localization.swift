import Foundation

/// Texts in the user's language, from a string catalog (`Localizable.xcstrings`, Swedish source,
/// English beside it). One catalog for SparkKit (in this bundle) and one for the app.
///
/// The one lookup form in the whole app is `L("area.name", …)`: a stable, named key, an optional
/// `count:` that picks the plural variant, and values that are already texts. See
/// docs/DEVELOPMENT.md, "Språk". `Tools/check-strings.py` reads the calls and the catalogs.
public enum Localization {
    /// A language and a region chosen for the current task instead of the system's: for tests,
    /// which say what they expect ("sv" with "sv_SE") instead of following the machine they run on.
    public struct Override: Sendable {
        public var language: String
        public var locale: Locale
        public init(language: String, locale: Locale) { self.language = language; self.locale = locale }
        public static let swedish = Override(language: "sv", locale: Locale(identifier: "sv_SE"))
        public static let english = Override(language: "en", locale: Locale(identifier: "en_US"))
    }

    @TaskLocal public static var override: Override?

    /// The region numbers, amounts, dates and lists are formatted for: the user's, unless a test chose one.
    public static var locale: Locale { override?.locale ?? .autoupdatingCurrent }

    /// The language the texts are in ("sv" or "en"): what the app tells the server (`?lang=`)
    /// and its helper (`FLIMMER_LANG`). Follows the app's language, so also `-AppleLanguages`.
    public static var language: String {
        if let override { return override.language }
        let first = Bundle.main.preferredLocalizations.first ?? bundle.preferredLocalizations.first ?? "sv"
        return first.hasPrefix("en") ? "en" : "sv"
    }

    /// SparkKit's own bundle: the package's resource bundle under SwiftPM, the framework in the app.
    public static let bundle: Bundle = {
        #if SWIFT_PACKAGE
        return Bundle.module
        #else
        return Bundle(for: BundleAnchor.self)
        #endif
    }()

    /// The text for `key` in `bundle`'s catalog. `count` is the first value of the text (`%lld`)
    /// and picks its plural variant; `values` fill the `%@` after it, in order.
    public static func string(_ key: String, count: Int? = nil, _ values: [String], bundle: Bundle) -> String {
        let source = override.map { languageBundle($0.language, in: bundle) } ?? bundle
        let format = source.localizedString(forKey: key, value: nil, table: nil)
        // A text without values is stored as it reads ("50 %"); one with values is a format ("%%").
        if count == nil && values.isEmpty { return format }
        if let count, count.magnitude >= 1000 { return grouped(format, count: count, values) }
        var arguments: [any CVarArg] = []
        if let count { arguments.append(count) }
        arguments.append(contentsOf: values)
        return String(format: format, locale: locale, arguments: arguments)
    }

    /// A count of four digits or more with the region's thousands separator ("12 345 ord",
    /// "12,345 words"): `%lld` writes the digits alone, so the plural variant is picked and
    /// formatted as usual (the values held back as markers, so that no value's own digits are
    /// touched), and the count's digits in the text are then written as the region writes the number.
    static func grouped(_ format: String, count: Int, _ values: [String]) -> String {
        let markers = values.indices.map { "\u{E000}\($0)\u{E001}" }
        var arguments: [any CVarArg] = [count]
        arguments.append(contentsOf: markers)
        var text = String(format: format, locale: locale, arguments: arguments)
        let digits = String(count)
        var search = text.startIndex..<text.endIndex
        while let found = text.range(of: digits, range: search) {
            let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
            if before?.isNumber != true, after?.isNumber != true {
                text.replaceSubrange(found, with: count.formatted(.number.locale(locale)))
                break
            }
            search = found.upperBound..<text.endIndex
        }
        for (marker, value) in zip(markers, values) { text = text.replacingOccurrences(of: marker, with: value) }
        return text
    }

    /// A text that has inline Markdown (bold, links, code) in the catalog.
    public static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    /// A number in the user's region, with at most `fractionDigits` decimals (2,5 in Swedish, 2.5 in English).
    public static func number(_ value: Double, fractionDigits: ClosedRange<Int> = 0...2) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)).grouping(.never).locale(locale))
    }

    /// "a, b och c" / "a, b, and c" in the texts' language; `.or` gives "a, b eller c" / "a, b, or c".
    public static func list(_ items: [String], type: ListFormatStyle<StringStyle, [String]>.ListType = .and) -> String {
        items.formatted(.list(type: type).locale(Locale(identifier: language)))
    }

    private static let cache = LanguageBundles()

    private static func languageBundle(_ language: String, in bundle: Bundle) -> Bundle {
        cache.bundle(language, in: bundle)
    }

    private final class LanguageBundles: @unchecked Sendable {
        private let lock = NSLock()
        private var found: [String: Bundle] = [:]
        func bundle(_ language: String, in bundle: Bundle) -> Bundle {
            let id = bundle.bundlePath + "\n" + language
            lock.lock(); defer { lock.unlock() }
            if let hit = found[id] { return hit }
            let result = bundle.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? bundle
            found[id] = result
            return result
        }
    }
}

private final class BundleAnchor {}

/// A text said twice when it is made: in the app's language (`shown`, for the window) and in
/// English (`english`, for the agent API, whose words never follow the app's language).
public struct SaidText: Sendable, Equatable {
    public var shown: String
    public var english: String
    public init(shown: String, english: String) { self.shown = shown; self.english = english }
    /// Runs `text` now in the app's language and again in English (texts and numbers both).
    public init(_ text: () -> String) {
        shown = text()
        english = Localization.$override.withValue(.english) { text() }
    }
}

/// Words that are the default of a public initialiser (which cannot call the internal `L`).
public enum CommonText {
    public static var close: String { L("common.close") }
}

/// The text for a key in SparkKit's catalog. The app has its own `L` for its own catalog.
func L(_ key: String, count: Int? = nil, _ values: String...) -> String {
    Localization.string(key, count: count, values, bundle: Localization.bundle)
}
