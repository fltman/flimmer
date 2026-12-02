import SwiftUI

/// A SHEET'S SIZE LIMITS THAT GIVE WAY WHEN THE SHEET IS GIVEN LESS.
///
/// `.frame(minWidth: 800, idealWidth: 960, maxWidth: 1400)` on a sheet's root says what the sheet
/// would like. But a frame with a minimum never lays its content out narrower than that minimum:
/// when the system gives the sheet LESS (a sheet is not made wider than what presents it lets
/// it be), the frame still hands its content the minimum and centres it, and half of the
/// difference sticks out on each side, where the sheet clips it. Seen on screen: the prompt
/// history's search field began 18 points outside the sheet and the last button of its filter
/// row was cut in half. The numbers fit exactly: the sheet's root asked for at least 800 points,
/// the sheet was 744 points wide, so 28 points stuck out on each side (18 after the row's own
/// 10 points of padding). Narrowing the row (which an earlier fix did) cannot cure it, because
/// the row is not what is too wide: the frame around the whole sheet is.
///
/// This layout reports the same minimum, ideal and maximum to whoever asks what the content
/// would like (so the sheet opens at its ideal size and can be resized between the limits), but
/// when it is PLACED in less room than its minimum it lays its content out in the room it got.
/// The content then has to cope with being narrower, which is what its own flexible parts are for.
public struct SqueezableFrame: Layout {
    public var minimum: CGSize
    public var ideal: CGSize
    public var maximum: CGSize

    public init(minimum: CGSize, ideal: CGSize, maximum: CGSize) {
        self.minimum = minimum
        self.ideal = ideal
        self.maximum = maximum
    }

    /// One dimension: what is reported for a proposal. Nil (what would you like?) is the ideal;
    /// zero (how small can you be?) is the minimum; infinity is the maximum; and a real offer is
    /// taken as it is, up to the maximum, ALSO when it is below the minimum.
    static func length(proposed: CGFloat?, minimum: CGFloat, ideal: CGFloat, maximum: CGFloat) -> CGFloat {
        guard let proposed else { return ideal }
        if proposed <= 0 { return minimum }
        if proposed.isInfinite { return maximum }
        return min(proposed, maximum)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: Self.length(proposed: proposal.width, minimum: minimum.width, ideal: ideal.width, maximum: maximum.width),
               height: Self.length(proposed: proposal.height, minimum: minimum.height, ideal: ideal.height, maximum: maximum.height))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The content gets exactly the room there is: never more than the bounds.
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

public extension View {
    /// The size limits of a sheet's root (see `SqueezableFrame`): like
    /// `frame(minWidth:idealWidth:maxWidth:minHeight:idealHeight:maxHeight:)`, except that the
    /// content is never laid out wider or taller than the room the sheet really has.
    func squeezableFrame(minimum: CGSize, ideal: CGSize, maximum: CGSize) -> some View {
        SqueezableFrame(minimum: minimum, ideal: ideal, maximum: maximum) { self }
    }
}
