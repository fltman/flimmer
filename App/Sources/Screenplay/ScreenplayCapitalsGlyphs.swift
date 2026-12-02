import AppKit
import CoreText
import SparkKit

/// Draws scene headings, character cues and transitions in capitals without changing the text.
///
/// The text keeps what was typed (see `ScreenplayCapitals` for why): only the glyphs are
/// swapped while the layout manager generates them, one capital glyph for one letter, so
/// selection, the caret, comments and every offset still line up with the stored text.
/// Letters whose capital is longer (ß) and ligatures are drawn as they are.
final class ScreenplayCapitalsGlyphs: NSObject, NSLayoutManagerDelegate {
    static let shared = ScreenplayCapitalsGlyphs()

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>, font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard let storage = layoutManager.textStorage, glyphRange.length > 0 else { return 0 }
        let text = storage.string as NSString
        let font = aFont as CTFont
        var replaced: [CGGlyph]?
        var capsRange = NSRange(location: NSNotFound, length: 0)
        var inCaps = false
        for i in 0..<glyphRange.length {
            let index = charIndexes[i]
            guard index < text.length, props[i].intersection([.null, .controlCharacter, .elastic]).isEmpty else { continue }
            if !NSLocationInRange(index, capsRange) {
                let raw = storage.attribute(.screenplayElement, at: index, effectiveRange: &capsRange) as? String
                inCaps = raw.flatMap(ScreenplayElement.init).map(ScreenplayCapitals.displaysInCapitals) ?? false
            }
            guard inCaps else { continue }
            var unit = text.character(at: index)
            guard let capital = ScreenplayCapitals.capital(of: unit) else { continue }
            // Only a glyph that is exactly this letter (not a ligature or a composed sequence).
            var plain: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(font, &unit, &plain, 1), plain == glyphs[i] else { continue }
            var upper = capital
            var glyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(font, &upper, &glyph, 1) else { continue }
            if replaced == nil { replaced = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length)) }
            replaced?[i] = glyph
        }
        guard let replaced else { return 0 }
        layoutManager.setGlyphs(replaced, properties: props, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        return glyphRange.length
    }
}
