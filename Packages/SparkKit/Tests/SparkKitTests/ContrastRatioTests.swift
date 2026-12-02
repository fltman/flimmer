import AppKit
import Foundation
import Testing
@testable import SparkKit

@Suite struct ContrastRatioTests {
    @Test func theExtremesAndTheOrder() throws {
        #expect(abs(ContrastRatio(.white, .black).value - 21) < 0.000_1)
        #expect(ContrastRatio(.white, .white).value == 1)
        let grey = try #require(SRGBColor(hex: "#767676"))
        #expect(ContrastRatio(grey, .white) == ContrastRatio(.white, grey))
        // The textbook pair: #767676 is the lightest grey that passes AA on white.
        #expect(abs(ContrastRatio(grey, .white).value - 4.54) < 0.01)
        #expect(ContrastRatio(grey, .white).meetsText)
        let lighter = try #require(SRGBColor(hex: "777777"))
        #expect(!ContrastRatio(lighter, .white).meetsText)
    }

    @Test func luminanceFollowsWCAG() throws {
        #expect(SRGBColor.black.relativeLuminance == 0)
        #expect(abs(SRGBColor.white.relativeLuminance - 1) < 0.000_1)
        // Pure green carries most of the luminance, blue the least.
        let green = try #require(SRGBColor(hex: "00FF00")), blue = try #require(SRGBColor(hex: "0000FF"))
        #expect(abs(green.relativeLuminance - 0.7152) < 0.000_1)
        #expect(abs(blue.relativeLuminance - 0.0722) < 0.000_1)
    }

    @Test func hexAndCompositing() {
        #expect(SRGBColor(hex: "#4F46E5") == SRGBColor(red8: 0x4F, green8: 0x46, blue8: 0xE5))
        #expect(SRGBColor(hex: "4f46e5")?.description == "#4F46E5")
        #expect(SRGBColor(hex: "#4F46") == nil)
        #expect(SRGBColor(hex: "#GG0000") == nil)
        #expect(SRGBColor.white.over(.black, alpha: 0.5).description == "#808080")
        #expect(SRGBColor.white.over(.black, alpha: 1) == .white)
    }
}

/// Flimmer's orange tokens (`SparkTheme` in the app) against WCAG 2.x, read from the asset
/// catalogue itself so a changed colour is checked as it ships. Flimmer is always dark (block
/// dark, 2026-12-02), so only the dark values are seen and only they are checked; the light ones
/// stay in the catalogue (as Jämmer keeps its) and nothing asks for them. The window colours are
/// the system's own, resolved in the dark appearance; the canvas is `CanvasBackground`.
///
/// Every role the accent has is a pair here: 4.5:1 where something is read, 3:1 where it is a
/// component's edge or surface.
///
/// - `accent` (AccentText, #FFA630): text, links and icons on a background, 4.5:1, also on the
///   wash a selected row puts behind them; selection frames and outlines, 3:1. It is also every
///   window root's tint, so it is the label of every tinted push button, borderless or bordered
///   button, menu button and form picker value, 4.5:1 on the window and on the button's own wash.
/// - `accentFill` (AccentFill, #AE5C00): the surfaces macOS and Flimmer fill with WHITE on them
///   (prominent and default buttons, the selected segment), 4.5:1 for the white, and 3:1 against
///   what is around it, as a component (also as the focus ring).
/// - The washes (the accent at 8 to 18 %) behind ordinary text: the text stays 4.5:1.
/// - A portal's fixed colour: 3:1 on the board, and the board's text on its tint 4.5:1.
@Suite struct AccentTokenContrastTests {
    struct Theme {
        let accent: SRGBColor
        let accentFill: SRGBColor
        let window: SRGBColor
        let underPage: SRGBColor
        let canvas: SRGBColor
        let field: SRGBColor
    }

    static let assets = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../App/Resources/Assets.xcassets").standardized

    /// (light, dark) from a colorset's Contents.json.
    static func colorset(_ name: String) throws -> (light: SRGBColor, dark: SRGBColor) {
        struct File: Decodable {
            struct Entry: Decodable {
                struct Appearance: Decodable { let value: String }
                struct Color: Decodable {
                    struct Components: Decodable { let red: String, green: String, blue: String }
                    let components: Components
                }
                let appearances: [Appearance]?
                let color: Color
            }
            let colors: [Entry]
        }
        let data = try Data(contentsOf: assets.appending(path: "\(name).colorset/Contents.json"))
        let file = try JSONDecoder().decode(File.self, from: data)
        func value(_ entry: File.Entry) throws -> SRGBColor {
            func component(_ s: String) throws -> Int {
                let hex = s.lowercased().hasPrefix("0x") ? String(s.dropFirst(2)) : nil
                guard let v = hex.flatMap({ Int($0, radix: 16) }) ?? Double(s).map({ Int(($0 * 255).rounded()) }) else {
                    throw CocoaError(.coderInvalidValue)
                }
                return v
            }
            let c = entry.color.components
            return SRGBColor(red8: try component(c.red), green8: try component(c.green), blue8: try component(c.blue))
        }
        let isDark = { (e: File.Entry) in e.appearances?.contains { $0.value == "dark" } == true }
        guard let light = file.colors.first(where: { !isDark($0) }), let dark = file.colors.first(where: isDark) else {
            throw CocoaError(.coderValueNotFound)
        }
        return (try value(light), try value(dark))
    }

    static func system(_ color: NSColor) -> SRGBColor {
        var result = SRGBColor.black
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            let c = color.usingColorSpace(.sRGB)!
            result = SRGBColor(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent))
        }
        return result
    }

    /// The one theme there is: the dark one.
    static func theme() throws -> Theme {
        Theme(accent: try colorset("AccentText").dark, accentFill: try colorset("AccentFill").dark,
              window: system(.windowBackgroundColor), underPage: system(.underPageBackgroundColor),
              canvas: try colorset("CanvasBackground").dark, field: system(.textBackgroundColor))
    }

    /// The greys a label stands on in a dark window: the window, a text field, a grouped form's
    /// box (#2A2A2A) and a form row as macOS 27 draws it (#2E2C2B, measured in block dark).
    static func labelBackgrounds(_ theme: Theme) throws -> [(String, SRGBColor)] {
        [("window", theme.window), ("field", theme.field), ("grouped form", try #require(SRGBColor(hex: "#2A2A2A"))),
         ("form row", try #require(SRGBColor(hex: "#2E2C2B")))]
    }

    @Test func theTokensAreTheDecidedColours() throws {
        let accent = try Self.colorset("AccentText"), fill = try Self.colorset("AccentFill")
        // The icon's orange, #FFA630, is the accent wherever it is read on the dark background.
        #expect(accent.dark.description == "#FFA630")
        // Under white text it is too light (1.95:1), so the fill is a darker orange of the same
        // family: #AE5C00 carries white at 4.85:1 (4.61:1 on the selected segment, which macOS
        // draws a little lighter) and stands 3:1 from the dark under-page grey (3.04:1).
        #expect(fill.dark.description == "#AE5C00")
    }

    @Test func whiteTextOnTheFillPassesAA() throws {
        let ratio = ContrastRatio(.white, try Self.theme().accentFill)
        #expect(ratio.meetsText, "white on accentFill: \(ratio)")
    }

    /// macOS draws the selected segment of a segmented picker a little lighter than the tint it
    /// is given (#AE5C00 came out #B06105: +2, +5, +5; measured in an active window, block dark).
    /// White on that is still 4.5:1. (With the old fill, #B35F00, it came out #B56405, 4.38:1.)
    @Test func whiteTextOnTheSelectedSegmentPassesAA() throws {
        let fill = try Self.theme().accentFill
        let segment = SRGBColor(red: fill.red + 2 / 255, green: fill.green + 5 / 255, blue: fill.blue + 5 / 255)
        let ratio = ContrastRatio(.white, segment)
        #expect(ratio.meetsText, "white on the selected segment \(segment): \(ratio)")
        let old = try #require(SRGBColor(hex: "#B56405"))
        #expect(!ContrastRatio(.white, old).meetsText)
    }

    @Test func theTextAccentWasTooLightForWhiteText() throws {
        // Why there are two tokens: white on the text accent, the icon's orange, is 1.95:1.
        let accent = try Self.theme().accent
        #expect(!ContrastRatio(.white, accent).meetsText)
        #expect(!ContrastRatio(.white, accent).meetsNonText)
        // Dark text on it would pass (10.75:1), but the system draws white on its accent.
        #expect(ContrastRatio(.black, accent).meetsText)
    }

    @Test func accentTextPassesAAOnTheBackgroundsItIsReadOn() throws {
        let theme = try Self.theme()
        for (name, background) in try Self.labelBackgrounds(theme) + [("canvas", theme.canvas), ("under-page", theme.underPage)] {
            let ratio = ContrastRatio(theme.accent, background)
            #expect(ratio.meetsText, "accent on \(name) (\(background)): \(ratio)")
        }
    }

    @Test func theFillStandsOutFromItsSurroundings() throws {
        let theme = try Self.theme()
        for (name, background) in [("window", theme.window), ("canvas", theme.canvas),
                                   ("under-page", theme.underPage), ("field", theme.field)] {
            let ratio = ContrastRatio(theme.accentFill, background)
            #expect(ratio.meetsNonText, "accentFill on \(name) (\(background)): \(ratio)")
        }
    }

    // MARK: Accent text on a selected row's wash

    /// The selected scene in the shot strip: its name is accent-coloured text on the fill as a
    /// wash (`sparkAccentFill.opacity(0.10)`). That pair has a text colour of its own,
    /// `AccentOnWash`, because the indigo accent failed there in dark mode (4.14:1). With the
    /// orange accent it is the accent itself (7.8:1); the token and its test stay so that a
    /// changed accent is checked on its wash too.
    @Test func accentTextOnTheSelectedScenesWashPassesAA() throws {
        let onWash = try Self.colorset("AccentOnWash").dark, theme = try Self.theme()
        let wash = theme.accentFill.over(theme.window, alpha: 0.10)
        let ratio = ContrastRatio(onWash, wash)
        #expect(ratio.meetsText, "accent text on the selected scene's wash (\(wash)): \(ratio)")
        #expect(onWash.description == "#FFA630")
    }

    @Test func theOnePlaceThatDrawsAccentTextOnTheWashUsesThePairsColour() throws {
        let source = try String(contentsOf: Self.assets.appending(path: "../../Sources/Shots/ShotViews.swift").standardized, encoding: .utf8)
        #expect(source.contains("selected ? AnyShapeStyle(Color.sparkAccentOnWash) : AnyShapeStyle(.secondary)"))
        #expect(source.contains(".background(selected ? AnyShapeStyle(Color.sparkAccentFill.opacity(0.10)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))"))
    }

    // MARK: The roles, pair by pair

    /// The system's label colour over `background`: white at 85 %.
    static func label(on background: SRGBColor) -> SRGBColor { SRGBColor.white.over(background, alpha: 0.85) }

    /// A selected row or chip: the accent as a wash behind the text (`sparkAccent.opacity(…)`,
    /// `sparkAccentFill.opacity(0.18)`, `sparkAccentFill.opacity(0.10)`: 8 to 18 % in the app's sources).
    /// The ordinary text on it stays readable.
    @Test func ordinaryTextOnASelectedRowsWashPassesAA() throws {
        let theme = try Self.theme()
        for (token, colour) in [("accent", theme.accent), ("accentFill", theme.accentFill)] {
            for alpha in [0.08, 0.10, 0.12, 0.14, 0.15, 0.18] {
                let wash = colour.over(theme.window, alpha: alpha)
                let ratio = ContrastRatio(Self.label(on: wash), wash)
                #expect(ratio.meetsText, "label on \(token) wash \(alpha): \(ratio)")
            }
        }
    }

    /// A selected row whose title is itself accent-coloured (the scene rows of the shot list:
    /// `sparkAccent` text on `sparkAccentFill.opacity(0.10)`).
    @Test func accentTextOnTheSelectedRowsWashPassesAA() throws {
        let theme = try Self.theme()
        let wash = theme.accentFill.over(theme.window, alpha: 0.10)
        let ratio = ContrastRatio(theme.accent, wash)
        #expect(ratio.meetsText, "accent text on the selected row's wash (\(wash)): \(ratio)")
    }

    /// The frame round a selected node, the marquee and a group's frame: the accent as a line on
    /// the board. A component, 3:1.
    @Test func theSelectionFrameStandsOutOnTheBoard() throws {
        let theme = try Self.theme()
        let ratio = ContrastRatio(theme.accent, theme.canvas)
        #expect(ratio.meetsNonText, "selection frame on the canvas: \(ratio)")
    }

    /// A resize handle: an accent rim round an inside that is the board's own colour
    /// (`CanvasPalette.handleFill`).
    @Test func aResizeHandlesRimStandsOutFromItsInside() throws {
        let theme = try Self.theme()
        #expect(ContrastRatio(theme.accent, theme.canvas).meetsNonText)
        // Why the inside is not white: the icon's orange against white is 1.95:1.
        #expect(!ContrastRatio(theme.accent, .white).meetsNonText)
        let palette = try String(contentsOf: Self.assets.appending(path: "../../Sources/Canvas/CanvasPalette.swift").standardized, encoding: .utf8)
        #expect(palette.contains("handleFill = isDark ? background.cgColor : CGColor(gray: 1, alpha: 1)"))
    }

    // MARK: The controls' accent (option B; block dark)

    /// The root tint is the text orange: macOS draws the label of a tinted push button, a
    /// bordered or borderless button, a menu button, a button-style toggle and a form picker's
    /// value in the tint, on the window or on the faint wash the button has of it (6 % for a push
    /// button, 17 % for a toggle button that is on; measured in block dark). Every one is 4.5:1
    /// with `sparkAccent` (with the fill they were 2.9–3.4:1).
    @Test func aTintedLabelPassesAAOnTheWindowAndOnItsButtonsWash() throws {
        let theme = try Self.theme()
        for (name, background) in try Self.labelBackgrounds(theme) {
            let ratio = ContrastRatio(theme.accent, background)
            #expect(ratio.meetsText, "a tinted label on the \(name): \(ratio)")
            for alpha in [0.06, 0.17] {
                let wash = theme.accent.over(background, alpha: alpha)
                let onWash = ContrastRatio(theme.accent, wash)
                #expect(onWash.meetsText, "a tinted label on its \(alpha) wash over the \(name) (\(wash)): \(onWash)")
            }
            // What the fill gave the same label: under 4.5:1.
            #expect(!ContrastRatio(theme.accentFill, background).meetsText, "the fill as a label on the \(name)")
        }
        let app = try SourceCorpus.text("App/Sources/SparkApp.swift")
        #expect(app.contains(".tint(Color.sparkAccent)\n") && !app.contains(".tint(Color.sparkAccentFill)"))
    }

    /// The controls macOS FILLS with the tint and writes white on (a prominent or default button,
    /// the selected segment) ask for the fill (`sparkProminentButton`, `sparkDefaultAction`,
    /// `sparkSegmented`), and so does AppKit through the global accent (an alert's default
    /// button): white on it 4.5:1.
    @Test func whiteTextOnTheControlsFillPassesAA() throws {
        let fill = try Self.theme().accentFill
        let project = try SourceCorpus.text("project.yml")
        #expect(project.contains("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentFill\n"))
        let ratio = ContrastRatio(.white, fill)
        #expect(ratio.meetsText, "white text on the controls' fill: \(ratio)")
        let theme = try SourceCorpus.text("App/Sources/Support/SparkTheme.swift")
        for helper in ["func sparkProminentButton() -> some View { buttonStyle(.borderedProminent).tint(Color.sparkAccentFill) }",
                       "func sparkDefaultAction() -> some View { keyboardShortcut(.defaultAction).tint(Color.sparkAccentFill) }",
                       "func sparkSegmented() -> some View { pickerStyle(.segmented).tint(Color.sparkAccentFill) }"] {
            #expect(theme.contains(helper), "\(helper)")
        }
    }

    /// Why there are two oranges, also in a world that is only dark: no colour can carry white
    /// text at 4.5:1 and also stand 4.5:1 on the dark window (#1E1E1E). The two ratios pull
    /// opposite ways; the best any colour does is about 4.09:1 for both. So the fill keeps white
    /// text (4.85:1) and is a label only at 3:1, and the tint, the text orange, is the label
    /// (8.53:1) and never a fill with white on it (1.95:1).
    @Test func noOrangeCarriesWhiteTextAndStandsOnTheDarkWindowAtFourAndAHalf() throws {
        let window = try #require(SRGBColor(hex: "#1E1E1E"))
        // Every luminance from 0 to 1: the better of the two ratios never reaches 4.5 for both.
        var best = 0.0
        for step in 0...1000 {
            let luminance = Double(step) / 1000
            let onWhite = 1.05 / (luminance + 0.05), onWindow = (luminance + 0.05) / (window.relativeLuminance + 0.05)
            best = max(best, min(onWhite, onWindow))
        }
        #expect(best < 4.5 && best > 4.0, "best for both: \(best)")
        let theme = try Self.theme()
        #expect(ContrastRatio(.white, theme.accentFill).meetsText)
        let fillAsLabel = ContrastRatio(theme.accentFill, window)
        #expect(fillAsLabel.meetsNonText && !fillAsLabel.meetsText, "the fill as a label on the dark window: \(fillAsLabel)")
        #expect(ContrastRatio(theme.accent, window).meetsText && !ContrastRatio(.white, theme.accent).meetsNonText)
    }

    /// The icon's orange, `AccentColor`, is #FFA630 and is never a control's fill: white on it
    /// would be 1.95:1. It is for the icon, the tabs and decorative accents.
    @Test func theIconOrangeIsNotTheControlsFill() throws {
        let orange = try Self.colorset("AccentColor")
        #expect(!ContrastRatio(.white, orange.dark).meetsText)
        let app = try SourceCorpus.text("App/Sources/SparkApp.swift")
        #expect(!app.contains(".tint(Color.sparkOrange)"))
    }

    /// The focus ring and text selection are the system's own and keep the user's colour when
    /// they picked one (accessibility; the series' guidance of 2026-12-01): Flimmer overrides
    /// neither. While the user's accent is "Flerfärgad" the ring is made from the global accent,
    /// the fill, which stands out 3:1 from the window and from a text field.
    @Test func theFocusRingStandsOutFromTheWindowAndTheField() throws {
        let theme = try Self.theme()
        for (name, background) in [("window", theme.window), ("field", theme.field)] {
            let ratio = ContrastRatio(theme.accentFill, background)
            #expect(ratio.meetsNonText, "focus ring on \(name): \(ratio)")
        }
        let source = try SourceCorpus.text("App/Sources/Support/SparkTheme.swift")
        #expect(!source.contains("selectedTextAttributes"), "text selection keeps the user's highlight colour")
    }

    /// A portal's colour is fixed (it is stored in the node): it has to stand out from the board,
    /// and the board's own text has to be readable on its tint (25 %, 50 % while it is a drop target).
    @Test func thePortalsColourStandsOutOnTheBoardAndItsLabelIsReadable() throws {
        let portal = try #require(SRGBColor(hex: CanvasNode.defaultPortalColor))
        #expect(portal.description == "#C76800")
        let theme = try Self.theme()
        let ratio = ContrastRatio(portal, theme.canvas)
        #expect(ratio.meetsNonText, "portal on the canvas: \(ratio)")
        for alpha in [0.25, 0.5] {
            // `CanvasPalette.text`: white on the dark board.
            let tint = portal.over(theme.canvas, alpha: alpha)
            let label = ContrastRatio(.white, tint)
            #expect(label.meetsText, "portal label on its \(alpha) tint: \(label)")
        }
        // The board draws it from the same constant.
        let layers = try String(contentsOf: Self.assets.appending(path: "../../Sources/Canvas/CanvasLayers.swift").standardized, encoding: .utf8)
        #expect(layers.contains("NSColor(hex: CanvasNode.defaultPortalColor)") && !layers.contains("#6366f1"))
    }
}

/// The five status colours (`StatusKind`; the series' shared rules) against
/// WCAG 2.x, read from the asset catalogue as they ship. The colour is on the SYMBOL (3:1); the
/// text is in the label colour (4.5:1 on whatever the state puts behind it). Every colour is
/// also dark or light enough to be read as text on a window and on the canvas (4.5:1), so a
/// mark's word or a counter can never fall under the bar by being given the colour.
@Suite struct StatusContrastTests {
    struct Surface { let name: String; let colour: SRGBColor }
    struct Appearance {
        let name: String
        let isDark: Bool
        /// Where a state's text can stand: windows, sheets and the canvas.
        let textSurfaces: [Surface]
        /// Where only its symbol stands beside label-coloured text: the sidebar too.
        let symbolSurfaces: [Surface]
        let accentFill: SRGBColor
        let band: StatusKind.Band
    }

    static func hex(_ value: String) throws -> SRGBColor { try #require(SRGBColor(hex: value)) }

    /// Flimmer is always dark: the windows are the system's two dark greys (a window
    /// and a sheet or a grouped form on it) and the canvas is `CanvasBackground`'s dark value.
    static func appearances() throws -> [Appearance] {
        let canvas = try AccentTokenContrastTests.colorset("CanvasBackground")
        let fill = try AccentTokenContrastTests.colorset("AccentFill")
        let dark = try [Surface(name: "window #1E1E1E", colour: hex("#1E1E1E")), Surface(name: "window #2A2A2A", colour: hex("#2A2A2A")),
                    Surface(name: "canvas", colour: canvas.dark)]
        return [Appearance(name: "dark", isDark: true, textSurfaces: dark, symbolSurfaces: dark,
                           accentFill: fill.dark, band: StatusKind.darkBand)]
    }

    static func colour(_ kind: StatusKind, _ appearance: Appearance) throws -> SRGBColor {
        let set = try AccentTokenContrastTests.colorset(kind.colorAssetName)
        return appearance.isDark ? set.dark : set.light
    }

    /// The system's label colour over `background`: black or white at 85 %.
    static func label(_ appearance: Appearance, on background: SRGBColor) -> SRGBColor {
        (appearance.isDark ? SRGBColor.white : .black).over(background, alpha: 0.85)
    }

    static func bandColour(_ kind: StatusKind, _ appearance: Appearance) throws -> SRGBColor {
        try colour(kind, appearance).over(hex(appearance.band.baseHex), alpha: appearance.band.alpha)
    }

    @Test func theTokensAreTheDecidedColours() throws {
        let decided: [StatusKind: String] = [
            .error: "#FF6961", .warning: "#FFD60A", .info: "#98989D", .success: "#32D74B", .progress: "#409CFF"]
        #expect(decided.count == StatusKind.allCases.count)
        for kind in StatusKind.allCases {
            let set = try AccentTokenContrastTests.colorset(kind.colorAssetName)
            #expect(set.dark.description == decided[kind], "\(kind)")
        }
    }

    @Test func aSymbolStandsOutFromEverySurfaceItIsShownOn() throws {
        for appearance in try Self.appearances() {
            for kind in StatusKind.allCases {
                let colour = try Self.colour(kind, appearance)
                for surface in appearance.symbolSurfaces {
                    let ratio = ContrastRatio(colour, surface.colour)
                    #expect(ratio.meetsNonText, "\(kind) symbol on \(surface.name) (\(appearance.name)): \(ratio)")
                }
            }
        }
    }

    @Test func theColourItselfIsReadableAsTextOnWindowsAndTheCanvas() throws {
        for appearance in try Self.appearances() {
            for kind in StatusKind.allCases {
                let colour = try Self.colour(kind, appearance)
                for surface in appearance.textSurfaces {
                    let ratio = ContrastRatio(colour, surface.colour)
                    #expect(ratio.meetsText, "\(kind) as text on \(surface.name) (\(appearance.name)): \(ratio)")
                }
            }
        }
    }

    /// A band (`StatusBanner`, the notice over the prompt field, the server-version band): the
    /// state's tint over a fixed base. The symbol 3:1, the label-coloured text 4.5:1, and the
    /// filled accent button 3:1 against the band (it was 2.77:1 on the orange wash).
    @Test func onABandTheSymbolTheTextAndTheAccentButtonAllPass() throws {
        for appearance in try Self.appearances() {
            for kind in StatusKind.allCases {
                let band = try Self.bandColour(kind, appearance)
                let symbol = ContrastRatio(try Self.colour(kind, appearance), band)
                #expect(symbol.meetsNonText, "\(kind) symbol on its band (\(appearance.name), \(band)): \(symbol)")
                let text = ContrastRatio(Self.label(appearance, on: band), band)
                #expect(text.meetsText, "label on the \(kind) band (\(appearance.name), \(band)): \(text)")
                let button = ContrastRatio(appearance.accentFill, band)
                #expect(button.meetsNonText, "accent button on the \(kind) band (\(appearance.name), \(band)): \(button)")
                // A subject symbol in the accent's own colour is never on a band, but a link is:
                // the band must not be mistaken for the accent either, so it stays a faint tint.
                #expect(appearance.band.alpha <= 0.12)
            }
        }
    }

    @Test func whyTheDarkBandIsDarkerThanTheWindow() throws {
        // The accent button against the plain dark window is 3.44:1; a warning wash of 14 %
        // over that window, as the notice had, takes it under 3:1.
        let dark = try Self.appearances()[0]
        let window = try Self.hex("#1E1E1E")
        let old = try Self.colour(.warning, dark).over(window, alpha: 0.14)
        #expect(!ContrastRatio(dark.accentFill, old).meetsNonText)
        let band = try #require(SRGBColor(hex: StatusKind.darkBand.baseHex))
        #expect(band.relativeLuminance < window.relativeLuminance)
    }

    /// A mark (`StatusChip`) and a row in a state (`wash`): the tint at `chipAlpha` over the
    /// surface, label-coloured text on it, and the symbol in the state's colour.
    @Test func onAMarkTheWordAndTheSymbolPass() throws {
        for appearance in try Self.appearances() {
            for kind in StatusKind.allCases {
                let colour = try Self.colour(kind, appearance)
                for surface in appearance.symbolSurfaces {
                    let wash = colour.over(surface.colour, alpha: StatusKind.chipAlpha)
                    let word = ContrastRatio(Self.label(appearance, on: wash), wash)
                    #expect(word.meetsText, "\(kind) mark's word on \(surface.name) (\(appearance.name), \(wash)): \(word)")
                    let symbol = ContrastRatio(colour, wash)
                    #expect(symbol.meetsNonText, "\(kind) mark's symbol on \(surface.name) (\(appearance.name), \(wash)): \(symbol)")
                }
            }
        }
    }

    /// A mark on a picture: white text and the DARK variant of the colour on a black plate at
    /// `chipOnImageBlackAlpha`, over the lightest picture there is and the darkest.
    @Test func aMarkOnAPictureIsReadableWhateverThePictureIs() throws {
        let dark = try Self.appearances()[0]
        for picture in [SRGBColor.white, .black] {
            let plate = SRGBColor.black.over(picture, alpha: StatusKind.chipOnImageBlackAlpha)
            #expect(ContrastRatio(.white, plate).meetsText, "white on the plate over \(picture)")
            for kind in StatusKind.allCases {
                let ratio = ContrastRatio(try Self.colour(kind, dark), plate)
                #expect(ratio.meetsNonText, "\(kind) symbol on the plate over \(picture): \(ratio)")
            }
        }
    }

    /// White text on a status colour, as the old mark had, fails for every state: why the word
    /// is label-coloured on a tint.
    @Test func whiteTextOnAStatusColourWasNeverEnough() throws {
        for kind in StatusKind.allCases {
            let set = try AccentTokenContrastTests.colorset(kind.colorAssetName)
            #expect(!ContrastRatio(.white, set.dark).meetsText, "\(kind)")
        }
    }

    /// No state can be taken for the accent: against the accent itself each state's colour
    /// differs in hue or lightness, and the two warm ones (error, warning) are told from it by
    /// form: this only holds the values apart so that a later change is seen.
    @Test func noStatusColourIsTheAccent() throws {
        let accent = try AccentTokenContrastTests.colorset("AccentText"), fill = try AccentTokenContrastTests.colorset("AccentFill")
        let orange = try AccentTokenContrastTests.colorset("AccentColor")
        for kind in StatusKind.allCases {
            let set = try AccentTokenContrastTests.colorset(kind.colorAssetName)
            #expect(set.dark != accent.dark && set.dark != fill.dark && set.dark != orange.dark)
        }
        // The old warning, the system's orange (#FF9F0A), was 1.05:1 from the accent.
        let systemOrange = try #require(SRGBColor(hex: "#FF9F0A"))
        #expect(ContrastRatio(systemOrange, accent.dark).value < 1.1)
        // The warning now: a yellow, clearly lighter than the accent's orange.
        let warning = try AccentTokenContrastTests.colorset("StatusWarning")
        #expect(ContrastRatio(warning.dark, accent.dark).value > 1.3)
    }

    @Test func theViewsTakeTheirBandAndMarkFromTheType() throws {
        let views = try String(contentsOf: AccentTokenContrastTests.assets.appending(path: "../../Sources/Support/StatusViews.swift").standardized, encoding: .utf8)
        #expect(views.contains("let band = dark ? StatusKind.darkBand : StatusKind.lightBand"))
        #expect(views.contains("base.blended(withFraction: band.alpha, of:"))
        #expect(views.contains("var wash: Color { color.opacity(StatusKind.chipAlpha) }"))
        #expect(views.contains(".black.opacity(StatusKind.chipOnImageBlackAlpha)"))
        #expect(views.contains("var color: Color { Color(colorAssetName) }"))
    }
}
