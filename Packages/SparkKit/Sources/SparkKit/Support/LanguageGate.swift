import Foundation

// THE ENGLISH IS ON (the owner, 2026-12-02): the app follows the Mac's
// language. Swedish on a Mac that puts Swedish before English, English on every other Mac.
//
// Until then the app was wholly Swedish: Flimmer's texts were moved to the string catalogs folder
// by folder (docs/DEVELOPMENT.md, "Språk"), the bundle had an English localization from the first
// moved text on, and a Mac whose first language was English would have picked a mixed app (the
// moved texts and the system's own in English, everything else in Swedish). So every start
// without `-AppleLanguages` was given `AppleLanguages = (sv)`. Block english (2026-12-02) moved
// the last texts, proved that an English start shows no Swedish (`EnglishStartTests`,
// `Tools/check-strings.py` rule 10, a scripted sweep of the windows) and turned the switch on.
//
// The rule, now that `englishIsReady` is true:
//   - the system chooses, from the Mac's languages (or the app's own choice in System Settings,
//     or `-AppleLanguages` on the command line): the first of them the app has, sv or en;
//   - a Mac whose languages have neither Swedish nor English (only German, say) gets English, not
//     the bundle's development language, which is Swedish: the process gives itself the Mac's
//     languages with English after them.
// With `englishIsReady` false the old rule would come back: Swedish unless `-AppleLanguages` is given.
//
// How: before anything has asked a bundle for its language, the process is given the languages
// in the volatile argument domain of its defaults. That is where `-AppleLanguages` itself is read
// from, so the app's own bundle, SparkKit's and the system frameworks all follow it, and nothing
// is written to the app's settings.
public enum LanguageGate {
    /// THE SWITCH, in one place: on since the owner's decision of 2026-12-02. `LanguageGateTests`
    /// holds it on, so turning it off again is a deliberate change of that test too.
    public static let englishIsReady = true

    /// The system's own launch argument for the languages.
    public static let launchArgument = "-AppleLanguages"

    /// The languages the app has, in the string catalogs.
    public static let languages = ["sv", "en"]

    /// The languages the process gives itself at start, or nil when it leaves the system's choice
    /// alone. `preferred` is the system's list (the Mac's languages, or what the start names).
    public static func chosenLanguages(arguments: [String], preferred: [String] = Locale.preferredLanguages,
                                       englishIsReady: Bool = LanguageGate.englishIsReady) -> [String]? {
        guard englishIsReady else {
            return arguments.dropFirst().contains(launchArgument) ? nil : ["sv"]
        }
        // A language the app has is in the list: the system picks the first such.
        if preferred.contains(where: { language in languages.contains { language == $0 || language.hasPrefix($0 + "-") } }) { return nil }
        // None of them: English, not the development language (Swedish), after the Mac's own.
        return preferred + ["en"]
    }

    /// Called first in the app's `main`, before any bundle is asked for a text.
    public static func apply(arguments: [String] = ProcessInfo.processInfo.arguments, defaults: UserDefaults = .standard) {
        guard let languages = chosenLanguages(arguments: arguments) else { return }
        var domain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        domain["AppleLanguages"] = languages
        defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }
}
