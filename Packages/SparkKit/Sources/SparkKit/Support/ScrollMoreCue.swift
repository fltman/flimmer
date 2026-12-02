import SwiftUI

// A LIST THAT GOES ON BELOW ITS EDGE SAYS SO.
//
// A sheet that is higher than its room cut its last row in half with nothing to say there was
// more (the render sheet at "Ljudkodek", the export question's list of scenes, the asset
// grid): with the system's "show scroll bars automatically" there is no scroll bar until one
// scrolls. `scrollMoreCue()` on the scrolling view asks for the scroll bar to be shown and
// flashes it when the view appears, and, whatever the system's setting, draws a small mark at
// the bottom edge for as long as there is more below. `ScrollMoreCueTests` has the decision.
public enum ScrollMoreCue {
    /// Less than this hidden below the edge is not worth a mark (a pixel of padding).
    public static let threshold: CGFloat = 8

    /// True when the content goes on below what is visible.
    public static func hasMoreBelow(contentHeight: CGFloat, offset: CGFloat, visibleHeight: CGFloat) -> Bool {
        guard contentHeight > 0, visibleHeight > 0 else { return false }
        return contentHeight - (offset + visibleHeight) > threshold
    }
}

private struct ScrollMoreCueModifier: ViewModifier {
    @State private var more = false

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                ScrollMoreCue.hasMoreBelow(contentHeight: geometry.contentSize.height,
                                           offset: geometry.contentOffset.y + geometry.contentInsets.top,
                                           visibleHeight: geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom)
            } action: { _, new in more = new }
            .overlay(alignment: .bottom) {
                if more {
                    Image(systemName: "chevron.compact.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 2)
                        .background(.regularMaterial, in: .capsule)
                        .padding(.bottom, 4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: more)
    }
}

public extension View {
    /// On a `ScrollView`, `List` or `Form`: the scroll bar is asked for and flashed, and a mark
    /// at the bottom edge shows while the content goes on below.
    func scrollMoreCue() -> some View { modifier(ScrollMoreCueModifier()) }
}
