import SwiftUI

// WHAT A POINTER PRESSES IS AT LEAST 24×24 pt.
//
// A borderless button is as large as its label, and a symbol alone is 9 to 17 pt: the
// lightbox's close cross was 10×10, the timeline's play button 9×11, the shot inspector's
// arrows 11×6 (the accessibility pass of 16 November 2026, which reads the frame a pointer and
// VoiceOver get). The notices' close cross already had the cure (`NoticeCloseButton`); these
// are the same measure for every other small control: the LABEL gets the room, and all of
// it is the button's shape, so the symbol looks as before and only the space around it grows.
// `HitTargetTests` measures them.
public enum HitTarget {
    /// The smallest side, the same as the notices' close cross.
    public static let minimumSide: CGFloat = NoticeAreaMetrics.minimumHitSide

    /// `rect` grown about its centre to at least the minimum each way (for what is drawn by
    /// hand: the play button on a canvas sound, in view coordinates).
    public static func expanded(_ rect: CGRect, minimum: CGFloat = minimumSide) -> CGRect {
        rect.insetBy(dx: min(0, (rect.width - minimum) / 2), dy: min(0, (rect.height - minimum) / 2))
    }
}

/// `.labelStyle(.iconOnlyHitTarget)`: the symbol alone, as `.iconOnly`, in a square of at least
/// 24 pt that is all the button's. The title stays the accessibility label.
public struct IconOnlyHitTargetLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: { configuration.icon }
            .labelStyle(.iconOnly)
            .minimumHitTarget()
    }
}

public extension LabelStyle where Self == IconOnlyHitTargetLabelStyle {
    static var iconOnlyHitTarget: IconOnlyHitTargetLabelStyle { IconOnlyHitTargetLabelStyle() }
}

public extension View {
    /// For the LABEL of a borderless or plain button (a symbol, a short word, a letter): at
    /// least 24×24 pt, all of it pressable.
    func minimumHitTarget() -> some View {
        frame(minWidth: HitTarget.minimumSide, minHeight: HitTarget.minimumSide).contentShape(.rect)
    }
}
