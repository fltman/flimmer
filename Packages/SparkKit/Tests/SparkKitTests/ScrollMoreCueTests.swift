import AppKit
import SwiftUI
import Testing
@testable import SparkKit

/// A scrolling view that goes on below its edge says so (`ScrollMoreCue`), and the layout
/// faults of the accessibility pass that can be read from the source stay corrected (the app
/// has no unit-test target).
@Suite @MainActor struct ScrollMoreCueTests {
    @Test func thereIsMoreBelowOnlyWhenContentIsHiddenUnderTheEdge() {
        // All of it fits.
        #expect(!ScrollMoreCue.hasMoreBelow(contentHeight: 300, offset: 0, visibleHeight: 400))
        #expect(!ScrollMoreCue.hasMoreBelow(contentHeight: 400, offset: 0, visibleHeight: 400))
        // Half a row is cut off: say so.
        #expect(ScrollMoreCue.hasMoreBelow(contentHeight: 422, offset: 0, visibleHeight: 400))
        // Scrolled to the end: nothing more.
        #expect(!ScrollMoreCue.hasMoreBelow(contentHeight: 900, offset: 500, visibleHeight: 400))
        #expect(ScrollMoreCue.hasMoreBelow(contentHeight: 900, offset: 480, visibleHeight: 400))
        // A pixel of padding is not "more"; nothing laid out yet is not either.
        #expect(!ScrollMoreCue.hasMoreBelow(contentHeight: 404, offset: 0, visibleHeight: 400))
        #expect(!ScrollMoreCue.hasMoreBelow(contentHeight: 0, offset: 0, visibleHeight: 0))
    }

    /// The modifier lays out off-screen and takes no room of its own.
    @Test func theCueTakesNoRoom() {
        let plain = NSHostingView(rootView: ScrollView { Color.red.frame(height: 900) }.frame(width: 300, height: 200))
        let cued = NSHostingView(rootView: ScrollView { Color.red.frame(height: 900) }.scrollMoreCue().frame(width: 300, height: 200))
        plain.layoutSubtreeIfNeeded(); cued.layoutSubtreeIfNeeded()
        #expect(cued.fittingSize == plain.fittingSize)
    }

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    nonisolated static func source(_ path: String) throws -> String { try SourceCorpus.text("App/Sources/\(path)") }

    @Test @concurrent nonisolated func theTallSheetsSayThatThereIsMore() async throws {
        for path in ["Timeline/TimelineRenderSheet.swift", "Support/ExportPreflightSheet.swift", "Workspace/WorkspaceAssetsView.swift"] {
            #expect(try Self.source(path).contains(".scrollMoreCue()"), "\(path)")
        }
    }

    /// Prompt history: the sheet was narrower than its filter row (a menu as wide as the
    /// longest model name), so the whole content was cut off on both sides.
    @Test @concurrent nonisolated func thePromptHistorysFilterRowCannotBeWiderThanItsSheet() async throws {
        let text = try Self.source("ProductionTools/PromptHistorySheet.swift")
        #expect(text.contains(#".toolSheet(L("promptHistory.title"), subtitle: L("promptHistory.subtitle"), size: .large)"#))
        let from = try #require(text.range(of: #"Picker(L("promptBar.model"), selection: $query.model)"#))
        let to = try #require(text.range(of: #"Picker(L("promptHistory.rating")"#, range: from.upperBound..<text.endIndex))
        let picker = String(text[from.lowerBound..<to.lowerBound])
        #expect(!picker.contains(".fixedSize()") && picker.contains("maxWidth:"), "the model menu is bounded: \(picker)")
    }

    /// The members' e-mail fields: a prompt that fits the field (the long one was cut off at
    /// its start when the field had the keyboard); what the field is for is its label and help.
    @Test @concurrent nonisolated func theMembersEmailPromptFitsItsField() async throws {
        let text = try Self.source("Settings/WorkspaceSettingsSheet.swift")
        #expect(!text.contains(#"prompt: Text("E-post till ett befintligt konto")"#))
        #expect(text.components(separatedBy: #"prompt: Text(L("members.email.prompt"))"#).count == 3)
        #expect(text.contains(#".help(L("members.email.help"))"#))
    }

    /// The project list: the name keeps its room beside the missing-files mark, is cut in the
    /// middle when it must be, and the whole name is the row's help.
    @Test @concurrent nonisolated func theProjectNameKeepsItsRoomBesideTheMark() async throws {
        let text = try Self.source("Projects/ProjectBrowserView.swift")
        let from = try #require(text.range(of: "private func row(_ project: Project) -> some View"))
        let row = String(text[from.lowerBound...].prefix(1900))
        #expect(row.contains("Text(project.name)") && row.contains(".truncationMode(.middle)") && row.contains(".layoutPriority(1)"))
        #expect(row.contains(".fixedSize()"), "the mark never gives way")
        #expect(row.contains(#": project.name)"#), "the whole name is the help text")
    }
}
