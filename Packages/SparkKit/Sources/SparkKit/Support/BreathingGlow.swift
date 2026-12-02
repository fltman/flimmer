import Foundation

// THE APP ICON'S GLOW THAT BREATHES (shared by Flimmer, Glimmer and Jämmer).
//
// Where the app shows its own icon (the welcome page, the login card, the local-mode cards) the
// icon stands still and a glow behind it breathes: its strength goes softly between 60 % and
// 100 % and its radius follows a little, one whole breath in about four seconds.
//
// It must cost nothing when nobody sees it. So the numbers and the ONE decision "is it moving
// right now" are here, pure and tested; the app's view (`BreathingAppIcon`) only draws them, as
// a Core Animation layer whose animation is added and removed. Nothing runs per frame in the
// app's process, and nothing at all when the rule below says no.
public enum BreathingGlow {
    /// The glow's colour, sRGB: the icon's neon orange (#ffa630). Change it on this one line.
    public static let colorHex: UInt32 = 0xFFA630

    /// One whole breath, in and out, in seconds.
    public static let breath: TimeInterval = 4
    /// The glow's strength (its opacity) over a breath.
    public static let strength: ClosedRange<Double> = 0.6...1.0
    /// The strength when nothing moves (Reduce Motion, or not seen): the normal one.
    public static let restStrength = 0.8

    /// The glow's blur radius over a breath, for an icon of this side.
    public static func radius(iconSide: Double) -> ClosedRange<Double> { (iconSide * 0.13)...(iconSide * 0.19) }
    /// The radius when nothing moves.
    public static func restRadius(iconSide: Double) -> Double { iconSide * 0.16 }

    /// The colour's parts, 0...1.
    public static var rgb: (red: Double, green: Double, blue: Double) {
        (Double((colorHex >> 16) & 0xFF) / 255, Double((colorHex >> 8) & 0xFF) / 255, Double(colorHex & 0xFF) / 255)
    }

    /// What decides whether the glow moves.
    public struct Conditions: Equatable, Sendable {
        /// The system's Reduce Motion.
        public var reduceMotion: Bool
        /// The view is in a window at all.
        public var inWindow: Bool
        /// The window is on screen and not wholly covered (`NSWindow.occlusionState` has `.visible`):
        /// false for a hidden, minimised or covered window.
        public var windowVisible: Bool
        /// The app is the active one.
        public var appActive: Bool
        /// The SwiftUI scene is active (`scenePhase == .active`).
        public var sceneActive: Bool

        public init(reduceMotion: Bool, inWindow: Bool, windowVisible: Bool, appActive: Bool, sceneActive: Bool) {
            self.reduceMotion = reduceMotion; self.inWindow = inWindow; self.windowVisible = windowVisible
            self.appActive = appActive; self.sceneActive = sceneActive
        }
    }

    /// Whether the glow moves: only when someone can see it move and has not asked for less
    /// motion. In every other case it stands still at `restStrength`, with no animation at all.
    public static func animates(_ c: Conditions) -> Bool {
        !c.reduceMotion && c.inWindow && c.windowVisible && c.appActive && c.sceneActive
    }
}
