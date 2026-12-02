import SwiftUI
import AppKit

/// Flimmer's identity colour, the orange of the app icon (#FFA630), as three tokens from the
/// asset catalogue. Flimmer is always dark (2026-12-02), so the dark value of each is
/// the one that is seen; the light ones stay in the catalogue, as Jämmer keeps its, and nothing
/// asks for them. `ContrastRatioTests` (SparkKit) checks every pair below against WCAG 2.x;
/// `AccentColourTests` checks the assets, the global accent and the window roots' tint.
///
/// - `sparkAccent` (`AccentText`, #FFA630 in dark): orange *on* a background. Text, links, icons,
///   selection frames, outlines, drop targets and translucent washes behind ordinary text: 8.53:1
///   on the window, 9.18:1 on the canvas. It is also every window root's `.tint`
///   (`sparkWindowStyle`), because macOS draws the label of a tinted push button, a borderless
///   or bordered button, a menu button and a form's picker value in the tint: 7–8:1 on the window
///   and on the faint wash a tinted button has (measured, block dark).
/// - `sparkAccentFill` (`AccentFill`, #AE5C00 in dark): the controls macOS draws as a FILL with
///   WHITE on it, through `sparkProminentButton()`, `sparkDefaultAction()` and `sparkSegmented()`
///   below (white on it 4.85:1, and 4.61:1 on the selected segment, which macOS draws a little
///   lighter), and the surfaces Flimmer draws itself with white on them (selected tools and chips,
///   the send button, comment pins, the start page's main tile). It is the global accent
///   (project.yml), for what AppKit draws itself: an alert's default button, the open and save
///   panels, and the focus ring while the user's accent is "Flerfärgad". White on the icon's
///   orange would be 1.95:1, and no single orange carries white text at 4.5:1 and also stands
///   4.5:1 on the dark window (the best is 4.09:1 for both; `ContrastRatioTests`): hence two.
/// - `sparkOrange` (`AccentColor`, #FFA630): the icon's orange, for the icon, the tabs and
///   decorative accents, and where Flimmer draws on a fixed dark backing (the timeline's slip
///   badge). Never a control's fill with white text on it.
///
/// A checkbox, a radio button and a switch take the root tint: their box, dot and track are the
/// icon's orange (8.5:1 on the window, so the state shows), with the system's white mark in them.
///
/// The system uses the app's accent only while the user's own accent (System Settings ›
/// Appearance) is "Flerfärgad", the default. With an accent of their own, AppKit and SwiftUI's
/// standard controls take theirs (`controlAccentColor` and `Color.accentColor` resolve to it;
/// measured, block accent). So every window root sets `.tint(sparkAccent)` (`sparkWindowStyle`),
/// which SwiftUI's controls follow; the focus ring and text selection keep the user's colour on
/// purpose (accessibility), and AppKit's own menus, alerts and the Settings window's tab
/// selection take the system's. What Flimmer draws itself never asks for `Color.accentColor`,
/// `.tint` as a colour or `controlAccentColor`, but for a token by name, so it stays orange
/// whatever the system's accent is; and the system's link colour, which is blue under every
/// accent, is replaced in links (`SparkLink`, `sparkLinkButton`, `sparkMarkdownLinks`,
/// `NSColor.applySparkLinks`). `Tools/check-strings.py` rule 9 keeps system blue and the
/// system's accent out of the code. `StatusProgress` (the series' shared status blue) is a
/// state's colour, for status badges and labels through `StatusKind` only.
extension Color {
    static let sparkAccent = Color("AccentText")
    /// The icon's orange, for the icon, tabs and decorative accents (see above).
    static let sparkOrange = Color("AccentColor")
    /// Accent-coloured TEXT on the wash a selected row puts behind it (the fill at 10 %).
    /// A token of its own because the pair has its own test: with the orange accent it is the
    /// accent itself (7.8:1 in dark); the indigo one failed in dark.
    static let sparkAccentOnWash = Color("AccentOnWash")
    static let sparkAccentFill = Color("AccentFill")

    /// Around the picture in a viewer (Tidslinje, animatic): black (Flimmer is always dark; the
    /// light grey is what a light appearance would give). Only the picture or video itself stays
    /// as it is.
    static let viewerBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : NSColor(white: 0.9, alpha: 1)
    })

    /// A window or panel's own background (the system's dark window grey).
    static let sparkWindowBackground = Color(nsColor: .windowBackgroundColor)
    /// Behind read-only text that is meant to be selected and copied, like a text field's.
    static let sparkFieldBackground = Color(nsColor: .textBackgroundColor)
    static let sparkFieldBorder = Color(nsColor: .separatorColor)
    // No warning or error colour here: a state's colour and symbol are `StatusKind`'s
    // (Support/StatusViews.swift), and none of them is the accent's orange.
}

extension View {
    /// A button in the link style, in Flimmer's orange (`sparkAccent`, readable on every
    /// background). SwiftUI's `Link`, `.buttonStyle(.link)` and a Markdown link in a `Text` are
    /// drawn in the system's link colour, which is blue whatever the accent is
    /// (`NSColor.linkColor`, #0068DA / #419CFF; a `.tint` does not reach the first two; measured,
    /// block accent), so they ask for the colour by name. `Tools/check-strings.py` (rule 9)
    /// refuses a bare `.buttonStyle(.link)` or `Link(…, destination:)` outside this file.
    func sparkLinkButton() -> some View { buttonStyle(.link).foregroundStyle(Color.sparkAccent) }

    /// A `Text` with Markdown links (`Localization.markdown`): its links in Flimmer's orange.
    func sparkMarkdownLinks() -> some View { tint(Color.sparkAccent) }

    /// A prominent button (SwiftUI's `.borderedProminent`): macOS fills it with the tint and
    /// writes WHITE on it, so it takes the readable fill, not the root's text orange (white on
    /// #AE5C00 4.85:1; on the icon's orange it would be 1.95:1). `AccentColourTests` refuses a
    /// bare `.buttonStyle(.borderedProminent)` outside this file.
    func sparkProminentButton() -> some View { buttonStyle(.borderedProminent).tint(Color.sparkAccentFill) }

    /// The default button (Return): macOS draws it filled with the tint and white text, so it
    /// takes the readable fill (see `sparkProminentButton`). A bare
    /// `.keyboardShortcut(.defaultAction)` is refused outside this file; a shortcut that is the
    /// default only sometimes says `sparkAccentFill` on its own line.
    func sparkDefaultAction() -> some View { keyboardShortcut(.defaultAction).tint(Color.sparkAccentFill) }

    /// A segmented picker: macOS fills the selected segment with the tint (a little lighter) and
    /// writes white on it, so it takes the readable fill (4.61:1 measured on the segment).
    func sparkSegmented() -> some View { pickerStyle(.segmented).tint(Color.sparkAccentFill) }
}

/// SwiftUI's `Link` in Flimmer's orange (see `sparkLinkButton`).
struct SparkLink: View {
    let title: String
    let destination: URL

    init(_ title: String, destination: URL) {
        self.title = title
        self.destination = destination
    }

    var body: some View {
        Link(title, destination: destination).foregroundStyle(Color.sparkAccent)
    }
}

nonisolated extension NSColor {
    // The fallbacks are the icon's orange: never the system's accent.
    static let sparkAccent = NSColor(named: "AccentText") ?? NSColor(srgbRed: 1, green: 0xA6 / 255, blue: 0x30 / 255, alpha: 1)
    static let sparkAccentFill = NSColor(named: "AccentFill") ?? NSColor(srgbRed: 0xAE / 255, green: 0x5C / 255, blue: 0, alpha: 1)

    /// For an `NSTextView` of Flimmer's own: links in Flimmer's orange, not the system's blue
    /// link colour. The selection is left alone: it keeps the user's own highlight colour
    /// (accessibility; the series' guidance of 2026-12-01), as the focus ring does.
    @MainActor static func applySparkLinks(to view: NSTextView) {
        view.linkTextAttributes = [.foregroundColor: sparkAccent, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                   .cursor: NSCursor.pointingHand]
    }

    /// The colour this dynamic colour has in `appearance`, as a fixed colour (for `CGColor`).
    func resolved(for appearance: NSAppearance?) -> NSColor {
        guard let appearance else { return self }
        var result = self
        appearance.performAsCurrentDrawingAppearance {
            result = NSColor(cgColor: self.cgColor) ?? self
        }
        return result
    }
}
