import CoreGraphics
import Foundation
import Testing
@testable import SparkKit

/// The shot list's board (pass 7): at 1 440 points the fifth column, "Done", lay partly outside
/// the window, because every column was 250 points. The columns share the board's width, down
/// to a narrowest column, and only below that does the board scroll sideways.
@Suite struct ShotBoardColumnsTests {
    let columns = ShotStatus.allCases.count

    @Test func fiveColumnsFitBesideTheSidebarOfA1440PointWindow() {
        #expect(columns == 5)
        // The board beside the sidebar in the pass's picture: about 1 200 points.
        let board: CGFloat = 1_440 - 241
        #expect(250 * 5 + 12 * 4 + 32 > board, "the old fixed width did not fit")
        let width = ShotBoardColumns.width(available: board, columns: columns)
        #expect(width >= ShotBoardColumns.minimumWidth)
        #expect(ShotBoardColumns.contentWidth(available: board, columns: columns) <= board)
        #expect(!ShotBoardColumns.scrolls(available: board, columns: columns))
    }

    @Test func theColumnsShareTheWidthDownToTheNarrowestThenTheBoardScrolls() {
        for board in stride(from: CGFloat(600), through: 2_600, by: 37) {
            let width = ShotBoardColumns.width(available: board, columns: columns)
            #expect(width >= ShotBoardColumns.minimumWidth && width <= ShotBoardColumns.maximumWidth, "\(board)")
            let content = ShotBoardColumns.contentWidth(available: board, columns: columns)
            if width > ShotBoardColumns.minimumWidth {
                // Above the narrowest the board fits, whatever the window.
                #expect(content <= board, "\(board)")
                #expect(!ShotBoardColumns.scrolls(available: board, columns: columns))
            } else {
                #expect(ShotBoardColumns.scrolls(available: board, columns: columns) == (content > board), "\(board)")
            }
            if width < ShotBoardColumns.maximumWidth, width > ShotBoardColumns.minimumWidth {
                // Shared: less than one point of each column's share is left over.
                #expect(board - content < CGFloat(columns), "\(board)")
            }
        }
        // Narrow: the narrowest column, and the board scrolls.
        #expect(ShotBoardColumns.width(available: 700, columns: columns) == ShotBoardColumns.minimumWidth)
        #expect(ShotBoardColumns.scrolls(available: 700, columns: columns))
        // Nothing to measure yet (zero, or infinite in a scroll view): the narrowest.
        #expect(ShotBoardColumns.width(available: 0, columns: columns) == ShotBoardColumns.minimumWidth)
        #expect(ShotBoardColumns.width(available: .infinity, columns: columns) == ShotBoardColumns.minimumWidth)
    }

    /// The view by its source (the app target has no unit tests): the width comes from the
    /// board's own size, and no column has a fixed width.
    @Test func theBoardTakesItsColumnsWidthFromItsOwnSize() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let board = try String(contentsOf: root.appendingPathComponent("App/Sources/Shots/ShotBoardView.swift"), encoding: .utf8)
        #expect(board.contains("GeometryReader { proxy in") && board.contains("ShotBoardColumns.width(available: proxy.size.width, columns: ShotStatus.allCases.count)"))
        #expect(board.contains(".frame(width: width)") && !board.contains(".frame(width: 250)"))
    }
}
