import SwiftUI

// THE NOTICES ABOVE A PROJECT TAKE A BOUNDED ROOM, WHATEVER THEY SAY.
//
// The refusal notice for uploads showed every reason in full with `fixedSize(vertical:)`. When
// the window asked the content for its SMALLEST size (a proposal of no width), that text was
// one letter wide and thousands of points high: the window's content became higher than the
// window, and all of it (the sidebar, the canvas, the notice itself) was laid out far above the
// window's top. The notice was at y −1425 and never seen. The unreturned-edits notice next to
// it has one-line rows and never did this.
//
// Now both notices sit in ONE container with one rule: the area's height never exceeds
// `NoticeAreaMetrics.maxHeight`, for any proposal, and a text of many lines scrolls inside
// `NoticeLines` instead of growing. The room comes from the project's content, never from the
// window. This is SwiftUI in SparkKit (the only such file) so that the layout has a test:
// `NoticeAreaLayoutTests` lays it out off-screen at a fixed size.

public enum NoticeAreaMetrics {
    /// The most the whole notice area takes, however many notices and lines.
    public static let maxHeight: CGFloat = 200
    /// The most the lines of one notice take before they scroll.
    public static let maxLinesHeight: CGFloat = 96
    /// The smallest side of what a pointer can press in a notice or a sheet (a close cross).
    public static let minimumHitSide: CGFloat = 24
}

/// Never higher than `limit`, for any proposal (also "no proposal", where a plain
/// `frame(maxHeight:)` lets the content have its ideal height).
public struct CappedHeightLayout: Layout {
    public var limit: CGFloat
    public init(limit: CGFloat) { self.limit = limit }

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width, height: proposal.height.map { min($0, limit) })
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(capped(proposal))
        return CGSize(width: size.width, height: min(size.height, limit))
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// As high as its first subview (the lines themselves, measured but not shown) up to `limit`;
/// the second subview (the same lines in a scroll view) gets exactly that room.
struct MeasuredScrollLayout: Layout {
    var limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let measure = subviews.first else { return .zero }
        let size = measure.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let room = ProposedViewSize(width: bounds.width, height: bounds.height)
        for subview in subviews { subview.place(at: bounds.origin, anchor: .topLeading, proposal: room) }
    }
}

/// Lines of text shown in full and selectable: as high as they need up to
/// `NoticeAreaMetrics.maxLinesHeight`, scrolling inside that when they need more.
public struct NoticeLines: View {
    let lines: [String]
    public init(_ lines: [String]) { self.lines = lines }

    public var body: some View {
        MeasuredScrollLayout(limit: NoticeAreaMetrics.maxLinesHeight) {
            rows(selectable: false).hidden().accessibilityHidden(true).allowsHitTesting(false)
            ScrollView { rows(selectable: true) }
        }
        .clipped()
    }

    @ViewBuilder
    private func rows(selectable: Bool) -> some View {
        let stack = VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if selectable { stack.textSelection(.enabled) } else { stack }
    }
}

public extension View {
    /// Puts `notices` above this content, in the one container every project notice uses.
    /// While `active`, the content gives up the room (it may be cut off at the bottom); the
    /// notices never take more than `NoticeAreaMetrics.maxHeight`.
    func noticeArea<Notices: View>(active: Bool, @ViewBuilder notices: () -> Notices) -> some View {
        self
            .frame(minHeight: active ? 0 : nil, maxHeight: .infinity, alignment: .top)
            .safeAreaInset(edge: .top, spacing: 0) {
                NoticeStack(notices: notices)
            }
    }
}

/// The one container the notices above a project sit in: stacked, and never higher than
/// `NoticeAreaMetrics.maxHeight` for any proposed size.
public struct NoticeStack<Notices: View>: View {
    let notices: Notices
    public init(@ViewBuilder notices: () -> Notices) { self.notices = notices() }

    public var body: some View {
        CappedHeightLayout(limit: NoticeAreaMetrics.maxHeight) {
            VStack(spacing: 0) { notices }
        }
        .clipped()
    }
}

/// THE close cross of a notice (and any other small symbol-only button in a notice or a sheet).
/// A borderless icon button at `.controlSize(.small)` was 9×9 pt, and a pointer click at its
/// centre did not always land (the look pass of 16 November 2026). This one takes a click
/// anywhere in a square of at least `NoticeAreaMetrics.minimumHitSide` (24 pt): the label is
/// that large and all of it is the button's shape. `NoticeAreaLayoutTests` measures it.
public struct NoticeCloseButton: View {
    let title: String
    let systemImage: String
    let help: String
    let spoken: String
    let hint: String?
    let identifier: String
    let action: () -> Void

    /// `title` names the button for assistive apps unless `spoken` says more; `identifier` is
    /// what a script presses it by (titles change when texts are improved, identifiers do not).
    public init(_ title: String = CommonText.close, systemImage: String = "xmark", help: String, spoken: String? = nil, hint: String? = nil,
                identifier: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.help = help
        self.spoken = spoken ?? title
        self.hint = hint
        self.identifier = identifier
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: NoticeAreaMetrics.minimumHitSide, height: NoticeAreaMetrics.minimumHitSide)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .frame(minWidth: NoticeAreaMetrics.minimumHitSide, minHeight: NoticeAreaMetrics.minimumHitSide)
        .contentShape(.rect)
        .help(help)
        .accessibilityLabel(spoken)
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(identifier)
    }
}
