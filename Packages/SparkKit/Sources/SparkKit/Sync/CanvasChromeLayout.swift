import CoreGraphics
import Foundation

/// WHERE THE CANVAS'S FLOATING CONTROLS ARE, AND THE ROOM THEY LEAVE FOR A FIT.
///
/// One description for both: the insets a fit keeps clear (`insets`) and the frame of the zoom
/// control (`zoomControlFrame`) come from the same numbers, so a fit can never put a node under
/// the control. They did not: the insets counted the prompt bar as its collapsed 52 points,
/// while the zoom control sits above the bar's REAL height, and a bar that cannot send shows a
/// notice above its field ("Inga modeller är tillgängliga…") for as long as that is so. The
/// control then lay about 45 points inside the room the fit used, over the lowest node.
/// `promptExtra` is that standing part of the bar. What comes and goes while the user types
/// (the expanded field, references, the @-list) is deliberately not counted: a fit must not
/// jump when the bar opens.
public struct CanvasChromeLayout: Sendable, Hashable {
    public static let stripTopPadding: CGFloat = 10
    public static let edge: CGFloat = 12
    public static let bottomPadding: CGFloat = 16
    public static let zoomHeight: CGFloat = 34
    /// Height of the collapsed prompt bar.
    public static let promptCompactHeight: CGFloat = 52
    /// Widest the expanded prompt bar gets, and the room the zoom control needs beside it.
    public static let promptMaxWidth: CGFloat = 760
    public static let zoomReserve: CGFloat = 236

    /// The user can edit: the prompt bar is shown.
    public var canEdit: Bool
    /// Width of the canvas view.
    public var viewWidth: CGFloat
    /// Height of the timeline strip at the top (collapsed or not).
    public var stripHeight: CGFloat
    /// What the bar shows above its field while it is at rest (its notice when it cannot send),
    /// with the spacing to the field. 0 when there is none.
    public var promptExtra: CGFloat
    /// The minimap is shown (top trailing corner); nil when it is not.
    public var minimapSize: CGSize?
    public var paletteWidth: CGFloat

    public init(canEdit: Bool, viewWidth: CGFloat, stripHeight: CGFloat, promptExtra: CGFloat = 0, minimapSize: CGSize? = nil, paletteWidth: CGFloat = 44) {
        self.canEdit = canEdit
        self.viewWidth = viewWidth
        self.stripHeight = stripHeight
        self.promptExtra = max(0, promptExtra)
        self.minimapSize = minimapSize
        self.paletteWidth = paletteWidth
    }

    /// Wide enough for the zoom control to sit beside the (expanded) prompt bar. Otherwise it
    /// moves above the bar, so the bar never covers it, also with the inspector open.
    public var zoomBesidePrompt: Bool { !canEdit || viewWidth >= Self.promptMaxWidth + 2 * Self.zoomReserve }

    /// The bar's height at rest: collapsed, with what it shows standing above its field.
    public var restingPromptHeight: CGFloat { Self.promptCompactHeight + promptExtra }

    /// What a fit keeps clear.
    public var insets: CanvasFit.Insets {
        let top = Self.stripTopPadding + stripHeight + 8
        var bottom = Self.bottomPadding + Self.zoomHeight + 8
        if canEdit {
            bottom = Self.bottomPadding + restingPromptHeight + 8 + (zoomBesidePrompt ? 0 : Self.zoomHeight + 8)
        }
        // The minimap floats in the top right corner, 6 pt under the top inset: fitted content
        // is put beside or below it, never under it.
        return CanvasFit.Insets(top: top, leading: Self.edge + paletteWidth + 8, bottom: bottom, trailing: 0,
                                cornerWidth: minimapSize.map { Self.edge + $0.width + 8 } ?? 0,
                                cornerHeight: minimapSize.map { 6 + $0.height + 8 } ?? 0)
    }

    /// How far above the view's bottom padding the zoom control is lifted, and how far in from
    /// the leading edge, when the prompt bar is `promptHeight` high right now.
    public func zoomControlLift(promptHeight: CGFloat) -> CGFloat { zoomBesidePrompt ? 0 : promptHeight + 8 }
    public var zoomControlIndent: CGFloat { zoomBesidePrompt ? 0 : paletteWidth + 8 }

    /// The zoom control's frame in a view of `viewSize` (top-left origin), `width` wide, with
    /// the prompt bar `promptHeight` high right now (nil: at rest).
    public func zoomControlFrame(viewSize: CGSize, promptHeight: CGFloat? = nil, width: CGFloat = 200) -> CGRect {
        let lift = canEdit ? zoomControlLift(promptHeight: promptHeight ?? restingPromptHeight) : 0
        return CGRect(x: Self.edge + zoomControlIndent, y: viewSize.height - Self.bottomPadding - lift - Self.zoomHeight,
                      width: width, height: Self.zoomHeight)
    }
}
