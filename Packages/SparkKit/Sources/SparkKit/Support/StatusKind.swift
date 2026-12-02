import Foundation

/// The five states a window can tell the user about, and what each looks and sounds like
/// (the series' shared rules).
///
/// Form and words carry the meaning; colour only reinforces it. A symbol has ONE meaning in the
/// whole app: the octagon is an error and never anything else, the triangle is a warning and
/// never an error. The colour goes on the symbol (3:1 against what is behind it) and the text
/// stays in the label colour. The colours are five assets in the app (`colorAssetName`), none
/// of which can be taken for the orange accent; `StatusContrastTests` reads them and checks
/// every pair. The views are the app's (`StatusLabel`, `StatusBanner`, `StatusChip`,
/// `StatusSymbol`, `StatusDot` in App/Sources/Support/StatusViews.swift): no view picks a
/// colour or a symbol of its own for a state (`Tools/check-strings.py`, rule 8).
public enum StatusKind: String, Sendable, Hashable, CaseIterable {
    /// Something could not be done. The text says what ("Kunde inte…", "Couldn't…").
    case error
    /// Something will have a consequence, or is missing. The text says the consequence.
    case warning
    /// Something worth knowing. Always neutral in colour.
    case info
    /// Something was done.
    case success
    /// Something is going on: a progress indicator and the word, never a symbol alone.
    case progress

    /// The colour asset in the app's catalogue (light and dark variants).
    public var colorAssetName: String {
        switch self {
        case .error: "StatusError"
        case .warning: "StatusWarning"
        case .info: "StatusInfo"
        case .success: "StatusSuccess"
        case .progress: "StatusProgress"
        }
    }

    /// The four symbols by name, for the places that take a symbol's name and not a view (an
    /// empty state, a menu item, a tile). The octagon is an error and nothing else; the triangle
    /// is a warning and nothing else.
    // A square, not a round plate: with red–green colour blindness an error and a success are the
    // same colour, and an octagon cannot be told from a circle at these sizes. Square, circle and
    // triangle can, at every size (the series' shared rules).
    public static let errorSymbol = "xmark.square.fill"
    public static let warningSymbol = "exclamationmark.triangle.fill"
    public static let infoSymbol = "info.circle"
    public static let successSymbol = "checkmark.circle.fill"

    /// The SF Symbol. Nil for `progress`, which is a progress indicator.
    public var symbolName: String? {
        switch self {
        case .error: Self.errorSymbol
        case .warning: Self.warningSymbol
        case .info: Self.infoSymbol
        case .success: Self.successSymbol
        case .progress: nil
        }
    }

    /// The state as one word ("Fel", "Varning"): what a mark without other words says.
    public var word: String {
        switch self {
        case .error: L("statusKind.word.error")
        case .warning: L("statusKind.word.warning")
        case .info: L("statusKind.word.info")
        case .success: L("statusKind.word.success")
        case .progress: L("statusKind.word.progress")
        }
    }

    /// What a screen reader says for `text` in this state: the state as a word first ("Fel: …",
    /// "Varning: …"), because the symbol and the colour are not heard. A text that already
    /// opens with the state ("Kunde inte spara", "Misslyckades", "Varning: …") is said as it is.
    public func spoken(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return word }
        if alreadySays(trimmed) { return trimmed }
        return switch self {
        case .error: L("statusKind.spoken.error", trimmed)
        case .warning: L("statusKind.spoken.warning", trimmed)
        case .info: L("statusKind.spoken.info", trimmed)
        case .success: L("statusKind.spoken.success", trimmed)
        case .progress: L("statusKind.spoken.progress", trimmed)
        }
    }

    /// Whether `text` opens with words that say this state, in the app's language or in English
    /// (a server's or a provider's own words are English whatever the app's language is).
    /// Only for what is SPOKEN; nothing is decided on it.
    public func alreadySays(_ text: String) -> Bool {
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (openings + Self.englishOpenings(self)).contains { opening in
            guard start.hasPrefix(opening) else { return false }
            // A whole word: "Fel" opens "Fel: …" and "Fel i planen", not "Felicia".
            guard let next = start.dropFirst(opening.count).first else { return true }
            return !next.isLetter
        }
    }

    /// The openings in the app's language, from the catalogue: one text, the openings separated by "|".
    var openings: [String] {
        let list = switch self {
        case .error: L("statusKind.openings.error")
        case .warning: L("statusKind.openings.warning")
        case .info: L("statusKind.openings.info")
        case .success: L("statusKind.openings.success")
        case .progress: L("statusKind.openings.progress")
        }
        return Self.split(list)
    }

    /// The same in English, always: what a server or a provider writes. Not shown to anyone.
    static func englishOpenings(_ kind: StatusKind) -> [String] {
        switch kind {
        case .error: ["couldn't", "couldn’t", "could not", "can't", "can’t", "cannot", "failed", "error", "unable to"]
        case .warning: ["warning"]
        case .info: ["note", "info"]
        case .success: ["done", "saved", "resolved"]
        case .progress: ["in progress", "waiting"]
        }
    }

    static func split(_ list: String) -> [String] {
        list.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    // MARK: The band

    /// A band's background (offline, a missing key, unsaved changes): the state's colour as a
    /// tint over a FIXED base, opaque, so that what stands on the band has a known contrast
    /// whatever the band lies on. Flimmer is always dark, so the dark band is the one seen: 8 %
    /// over a grey darker than the window, because the filled accent button (#AE5C00) is only
    /// 3.44:1 against the dark window itself, and any band lighter than that takes it under 3:1.
    /// (Light: 12 % over white, kept with the light colours the catalogue still has.)
    public struct Band: Sendable, Hashable {
        public let baseHex: String
        public let alpha: Double
    }

    public static let lightBand = Band(baseHex: "#FFFFFF", alpha: 0.12)
    public static let darkBand = Band(baseHex: "#141414", alpha: 0.08)

    /// A mark (`StatusChip`): the state's colour at this alpha behind label-coloured text.
    public static let chipAlpha = 0.16
    /// A mark on top of a picture: white text and the dark variant of the colour on black at
    /// this alpha, whatever the picture is.
    public static let chipOnImageBlackAlpha = 0.78
}
