import Foundation

/// An opaque colour in sRGB, each component 0...1. What `ContrastRatio` measures.
public struct SRGBColor: Hashable, Sendable, CustomStringConvertible {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// From 8-bit components, as an asset catalogue or a designer writes them.
    public init(red8: Int, green8: Int, blue8: Int) {
        self.init(red: Double(red8) / 255, green: Double(green8) / 255, blue: Double(blue8) / 255)
    }

    /// `"#5E5CE6"` or `"5E5CE6"`; nil for anything else.
    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        self.init(red8: (value >> 16) & 0xFF, green8: (value >> 8) & 0xFF, blue8: value & 0xFF)
    }

    public static let white = SRGBColor(red: 1, green: 1, blue: 1)
    public static let black = SRGBColor(red: 0, green: 0, blue: 0)

    /// WCAG 2.x relative luminance: 0 for black, 1 for white.
    public var relativeLuminance: Double {
        // The sRGB transfer function. WCAG 2.0 printed 0.03928 as the threshold; 0.04045 is the
        // sRGB standard's own and what WCAG 2.2 notes. No 8-bit value lies between the two.
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// `self` drawn at `alpha` over `background` (a translucent fill or overlay).
    public func over(_ background: SRGBColor, alpha: Double) -> SRGBColor {
        SRGBColor(red: red * alpha + background.red * (1 - alpha),
                  green: green * alpha + background.green * (1 - alpha),
                  blue: blue * alpha + background.blue * (1 - alpha))
    }

    public var description: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}

/// The WCAG 2.x contrast ratio between two colours, from 1 (the same) to 21 (black on white).
///
/// What Flimmer's colour tokens are checked against (`SparkTheme`): text and icons that carry
/// meaning need `text` (4.5:1, success criterion 1.4.3), and a component's own shape (a filled
/// button against the window, a selection frame, a focus ring) needs `nonText` (3:1, 1.4.11).
public struct ContrastRatio: Comparable, Sendable, CustomStringConvertible {
    public let value: Double

    /// The order does not matter: the lighter colour is always on top of the fraction.
    public init(_ a: SRGBColor, _ b: SRGBColor) {
        let la = a.relativeLuminance, lb = b.relativeLuminance
        value = (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Normal-size text (AA).
    public static let text = 4.5
    /// User-interface components and graphical objects, and large text (AA).
    public static let nonText = 3.0

    public var meetsText: Bool { value >= Self.text }
    public var meetsNonText: Bool { value >= Self.nonText }

    public static func < (lhs: ContrastRatio, rhs: ContrastRatio) -> Bool { lhs.value < rhs.value }

    public var description: String { String(format: "%.2f:1", value) }
}
