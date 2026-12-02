import AppKit
import SparkKit

/// The colours of the canvas board in one appearance.
///
/// Flimmer is always dark, so the board is the dark one; the light palette is what
/// a light window would give and is never asked for. Its layers take `CGColor`s, which do not
/// follow the appearance by themselves, so `CanvasNSView` builds the palette from its effective
/// appearance (and again if that ever changes).
nonisolated struct CanvasPalette {
    let isDark: Bool
    /// The board itself (`CanvasBackground` in the asset catalogue).
    let background: NSColor
    /// The dot grid.
    let grid: CGColor
    /// Selection frames, the marquee, resize handles' rims and group frames: orange lines and
    /// faint washes on the board, so the text token (`sparkAccent`, 9.18:1 on the dark board,
    /// 4.91:1 on the light one). The board draws no solid orange with white on it; anything that
    /// does (a selected tool, a comment pin) uses `sparkAccentFill` (`SparkTheme`).
    let accent: NSColor
    /// Text drawn straight on the board: text labels, frame titles, wormholes, audio.
    let text: NSColor
    /// Behind an image or video until it has loaded.
    let mediaPlaceholder: CGColor
    /// Inside a resize handle, with an `accent` rim. White on a light board (the rim is 5.44:1
    /// against it). On a dark board the rim is the icon's orange, which white does not set off
    /// (1.95:1), so the inside is the board's own dark colour there (9.18:1): a component's
    /// edge needs 3:1.
    let handleFill: CGColor

    init(appearance: NSAppearance) {
        isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        background = (NSColor(named: "CanvasBackground") ?? .windowBackgroundColor).resolved(for: appearance)
        accent = NSColor.sparkAccent.resolved(for: appearance)
        grid = CGColor(gray: isDark ? 1 : 0, alpha: isDark ? 0.08 : 0.2)
        text = isDark ? .white : NSColor(white: 0.11, alpha: 1)
        mediaPlaceholder = CGColor(gray: isDark ? 0.16 : 0.86, alpha: 1)
        handleFill = isDark ? background.cgColor : CGColor(gray: 1, alpha: 1)
    }

    /// A colour somebody picked for a text or a line, unless it disappears into this board
    /// (white text made on a dark board, seen on a light one): then the board's own text colour.
    func legible(_ color: NSColor) -> NSColor {
        guard color.alphaComponent > 0.05, let a = Self.srgb(color), let b = Self.srgb(background) else { return color }
        return ContrastRatio(a, b).value < 1.5 ? text : color
    }

    private static func srgb(_ color: NSColor) -> SRGBColor? {
        color.usingColorSpace(.sRGB).map {
            SRGBColor(red: Double($0.redComponent), green: Double($0.greenComponent), blue: Double($0.blueComponent))
        }
    }
}
