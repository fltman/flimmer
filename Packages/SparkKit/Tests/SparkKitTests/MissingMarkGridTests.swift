import Foundation
import Testing
@testable import SparkKit

/// Cards side by side say that their file is gone in the same form (`MissingPanelMark.gridForms`),
/// and the workspace's asset grid says it in its cells (read from the source: the app has no
/// unit-test target).
@Suite struct MissingMarkGridTests {
    /// Only the thumbnail is left.
    static let left = MediaAvailability.originalMissing(thumbnail: "/uploads/thumbs/a.webp")

    /// The pass saw it at 212 and 218 pt: by its own size one card has the words, the other
    /// the sign.
    @Test func cardsOfNearlyTheSameWidthDifferWhenEachDecidesForItself() {
        let widths = stride(from: 150.0, through: 320.0, by: 1.0)
        let forms = widths.map { MissingPanelMark.choose(Self.left, size: CGSize(width: $0, height: $0 * 9 / 16)).form }
        // Somewhere in that range the words begin to fit: two neighbours on either side of it differ.
        #expect(forms.first == .symbol && forms.last == .words)
        #expect(zip(forms, forms.dropFirst()).contains { $0 != $1 })
    }

    @Test func aGridDecidesOnceForAllItsCells() {
        // A board 700 pt wide with three columns: cells of about 222 pt, some a few points less.
        let forms = MissingPanelMark.gridForms(width: 700, columns: 3, spacing: 16)
        let cell = ((700.0 - 32) / 3).rounded(.down) - 8
        #expect(forms.thumbnailOnly == MissingPanelMark.choose(Self.left, size: CGSize(width: cell, height: cell * 9 / 16)).form)
        #expect(forms.gone == MissingPanelMark.choose(.missing, size: CGSize(width: cell, height: cell * 9 / 16)).form)
        #expect(forms.form(for: Self.left) == forms.thumbnailOnly && forms.form(for: .missing) == forms.gone)
        // Wide cards have the words, narrow ones the sign: for every card alike.
        #expect(MissingPanelMark.gridForms(width: 1400, columns: 3, spacing: 16).thumbnailOnly == .words)
        #expect(MissingPanelMark.gridForms(width: 700, columns: 4, spacing: 16).thumbnailOnly == .symbol)
        // The words are promised only when the NARROWEST cell has room: a cell a few points
        // under the even share must not get words that do not fit.
        for width in stride(from: 400.0, through: 1600.0, by: 7.0) {
            for columns in 1...6 {
                let forms = MissingPanelMark.gridForms(width: width, columns: columns, spacing: 16)
                let share = (width - 16 * Double(columns - 1)) / Double(columns)
                for narrower in [0.0, 3.0, 6.0] where forms.thumbnailOnly == .words {
                    let size = CGSize(width: share - narrower, height: (share - narrower) * 9 / 16)
                    #expect(MissingPanelMark.choose(Self.left, size: size).form == .words, "\(width) \(columns) \(narrower)")
                }
            }
        }
        // Nothing sensible to lay out: the sign.
        #expect(MissingPanelMark.gridForms(width: 0, columns: 3, spacing: 16).thumbnailOnly == .symbol)
        #expect(MissingPanelMark.gridForms(width: 300, columns: 0, spacing: 16).thumbnailOnly == MissingPanelMark.gridForms(width: 300, columns: 1, spacing: 16).thumbnailOnly)
    }

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func theStoryboardGivesEveryCardTheGridsForm() throws {
        let text = try String(contentsOf: Self.root.appendingPathComponent("App/Sources/Shots/ShotViews.swift"), encoding: .utf8)
        #expect(text.contains("MissingPanelMark.gridForms(width: boardWidth - 2 * Self.boardPadding, columns: shownColumns, spacing: 16)"))
        #expect(text.contains("ShotThumbnail(shot: shot, missing: session.missingMedia, markForms: markForms,"))
        #expect(text.contains("MissingMediaTile(form: markForms?.gone)"))
        #expect(text.contains("compact: markForms.map { $0.thumbnailOnly == .symbol }"))
    }

    /// The asset grid: the cell is one element with the asset's own identifier, and a file
    /// that is gone is said after the name in the words every other surface uses.
    @Test(.swedish) func theAssetGridsCellsSayThatTheFileIsGone() throws {
        let text = try String(contentsOf: Self.root.appendingPathComponent("App/Sources/Workspace/WorkspaceAssetsView.swift"), encoding: .utf8)
        let from = try #require(text.range(of: "private func cell(_ asset: WorkspaceAsset) -> some View"))
        let to = try #require(text.range(of: "private func moveMenu", range: from.upperBound..<text.endIndex))
        let cell = String(text[from.lowerBound..<to.lowerBound])
        #expect(cell.contains(#".accessibilityLabel(asset.availability.map { "\(asset.title), \($0.spoken)" } ?? asset.title)"#))
        #expect(cell.contains(#".accessibilityIdentifier("assets.cell.\(asset.id)")"#))
        #expect(cell.contains(".accessibilityElement(children: .ignore)"))
        #expect(MediaAvailability.missing.spoken == "filen finns inte kvar på servern")
        #expect(Self.left.spoken.hasPrefix("originalet finns inte kvar på servern"))
    }
}
