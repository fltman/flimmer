import AppKit
import SwiftUI
import Testing
@testable import SparkKit

// BLOCK LAYOUTFIX, MEASURED WITHOUT A SCREEN. The project window's inspector is a column of the
// window's split view; AppKit learns how small the column can be from SwiftUI's answer to a
// proposal of 0 × 0. In the app (a probe around the inspector's content, 2026-12-01) Breakdown
// answered 217.5 × 1 116, Scene Overview with "Save the Cat!" 217.5 × 1 058 and the writer
// 284 × 1 200, in a window with 808 points under its toolbar, and the whole window's content
// slid up under the title bar by the difference. The cause is a text fixed to its height
// (`TextPriceLine`, the template line): asked at zero width it answers with its height at zero
// width. These tests ask the same question of a panel built the same way.

/// Asks its one child what AppKit asks a split view's column (how small can you be: 0 × 0),
/// records the answer, then lays the child out in all the room it got.
struct MinimumQuestion: Layout {
    let into: PlacedBounds
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let minimum = child.sizeThatFits(.zero)
        MainActor.assumeIsolated { into.all["minimum"] = CGRect(origin: .zero, size: minimum) }
        return child.sizeThatFits(proposal)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

@Suite @MainActor struct InspectorColumnFrameTests {
    /// The window of the film pass: 860 points, 52 of them the toolbar.
    static let column = CGSize(width: 340, height: 808)
    /// The app's smallest window (620 points, `SparkApp`) under the same toolbar.
    static let smallestColumn = CGSize(width: 340, height: 568)
    static let priceLine = "The price of this AI model is not known. What it costs is shown in the service's own billing."

    /// A screenplay panel as the inspector shows it: a header, the price line fixed to its
    /// height (as `TextPriceLine` is), and a part that takes the rest (its list).
    static func panel(_ placed: PlacedBounds) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.secondary.frame(height: 44)
            Recording(key: "priceLine", into: placed) {
                Text(priceLine).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func host<V: View>(_ view: V, size: CGSize) -> NSHostingView<V> {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        return host
    }

    @Test func theOldRootAnswersTallerThanTheWindowForAFixedText() throws {
        // The fault, reproduced: the root the inspector had (`.frame(maxHeight: .infinity, alignment: .top)`)
        // passes the zero width on, and the fixed text answers with its height at zero width.
        let placed = PlacedBounds()
        _ = Self.host(MinimumQuestion(into: placed) { Self.panel(placed).frame(maxHeight: .infinity, alignment: .top) }, size: Self.column)
        let minimum = try #require(placed.all["minimum"])
        #expect(minimum.height > Self.column.height, "the column's minimum (\(minimum.height)) is taller than the window's \(Self.column.height)")
    }

    @Test func theInspectorColumnFrameAnswersZero() throws {
        let placed = PlacedBounds()
        _ = Self.host(MinimumQuestion(into: placed) { Self.panel(placed).inspectorColumnFrame() }, size: Self.column)
        let minimum = try #require(placed.all["minimum"])
        #expect(minimum.height == 0, "the column can be as low as the window lets it be")
    }

    @Test func theContentIsLaidOutInTheColumnFromTheTopAndTheTextAtItsRealWidth() throws {
        for column in [Self.column, Self.smallestColumn] {
            let placed = PlacedBounds()
            _ = Self.host(Recording(key: "panel", into: placed) { Self.panel(placed).inspectorColumnFrame() }, size: column)
            let panel = try #require(placed.all["panel"])
            #expect(panel == CGRect(origin: .zero, size: column), "the panel fills the column exactly, nothing outside it")
            let line = try #require(placed.all["priceLine"])
            // At the column's width (less the padding) the line takes a few lines, from the top.
            #expect(line.width > (column.width - 20) / 2 && line.width <= column.width - 20, "the line's width is \(line)")
            #expect(line.minY >= 44 && line.minY <= 44 + 10, "the line's top is \(line)")
            #expect(line.height > 0 && line.height < 80, "the price line is \(line.height) points: a few lines, not one letter per line")
            #expect(line.maxY < column.height)
        }
    }
}

/// The project window's one inspector uses the frame, where the old root was.
@Suite struct InspectorColumnFrameSourceTests {
    @Test func theProjectInspectorsRootIsTheInspectorColumnFrame() throws {
        let tokens = SwiftSource(try AppSource.read("App/Sources/Projects/ProjectScreen.swift")).tokens.filter(\.isCode).map(\.text)
        let code = tokens.joined()
        let start = try #require(code.range(of: ".inspector(isPresented:"), "ProjectScreen has the inspector")
        let width = try #require(code.range(of: ".inspectorColumnWidth(", range: start.upperBound..<code.endIndex), "and its column width")
        let inspector = code[start.upperBound..<width.lowerBound]
        #expect(inspector.hasSuffix(".inspectorColumnFrame().background(Color(nsColor:.windowBackgroundColor))"),
                "the content's root is the inspector column frame, right before its background and width")
        #expect(!inspector.contains(".frame(maxHeight:.infinity,alignment:.top).background"), "not the old frame that passed the minimum on")
        // One inspector in the app: a second one would need the same frame.
        var count = 0
        for file in AppSource.swiftFiles(under: "App/Sources") {
            let text = SwiftSource(try AppSource.read(file)).tokens.filter(\.isCode).map(\.text).joined()
            count += text.components(separatedBy: ".inspector(isPresented:").count - 1
        }
        #expect(count == 1, "App/Sources has \(count) inspectors; each needs .inspectorColumnFrame() on its content")
    }
}
