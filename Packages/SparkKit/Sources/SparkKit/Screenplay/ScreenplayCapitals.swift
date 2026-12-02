import Foundation

/// Scene headings, character cues and transitions are shown in capitals, as on a printed page.
///
/// Only the display changes: the text is stored as it was typed, like the web editor (whose
/// stylesheet set `text-transform: uppercase` on the same three elements) and the server's
/// stored document. Everything that produces a page already capitalises on the way out:
/// Fountain, FDX and PDF export (`ScreenplayExport`, `ScreenplayText.plainText`) and the
/// version diff (`ScriptLineDiff.lines`).
public enum ScreenplayCapitals {
    public static func displaysInCapitals(_ element: ScreenplayElement) -> Bool {
        switch element {
        case .sceneHeading, .character, .transition: true
        case .action, .dialogue, .parenthetical: false
        }
    }

    /// The capital to draw for one UTF-16 unit, or `nil` when it is drawn as it is: already a
    /// capital, not a letter, or a letter whose capital is longer (ß → SS), which would no
    /// longer line up with the text underneath.
    public static func capital(of unit: unichar) -> unichar? {
        guard let scalar = Unicode.Scalar(unit), scalar.properties.changesWhenUppercased else { return nil }
        let upper = Array(String(Character(scalar)).uppercased().utf16)
        return upper.count == 1 && upper[0] != unit ? upper[0] : nil
    }
}
