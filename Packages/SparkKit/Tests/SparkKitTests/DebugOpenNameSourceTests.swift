import Foundation
import Testing

/// `-debugOpenName <name>` covers the AI writer's Bifoga fil… too (part 6
/// it uses SwiftUI's file importer, which the flag did not reach, so a GUI pass could not attach a
/// file without a real panel). Both of its buttons go through one function that asks
/// `DebugFilePanel` first, inside `#if DEBUG`, and only then shows the importer; the breakdown's
/// Importera does the same. In Release the code is compiled away, and the release guard
/// (`Tools/lib/release-guard.zsh`, `debug_save_switch_traces_in_app`) still looks for its names.
@Suite struct DebugOpenNameSourceTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func text(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func theAIWritersAttachmentAsksTheDebugFlagFirst() throws {
        let chat = try Self.text("App/Sources/ScreenplayTools/ScriptChatPanel.swift")
        // Every button that opens the importer goes through chooseAttachment.
        #expect(!chat.contains("{ importing = true }"), "a button sets importing directly and skips -debugOpenName")
        #expect(chat.components(separatedBy: "{ chooseAttachment() }").count - 1 == 2, "Bifoga fil… and Bifoga fler…")
        let start = try #require(chat.range(of: "private func chooseAttachment()")).lowerBound
        let body = String(chat[start...].prefix(400))
        let debug = try #require(body.range(of: "#if DEBUG")).lowerBound
        let choice = try #require(body.range(of: "DebugFilePanel.choice(open: true)")).lowerBound
        let endif = try #require(body.range(of: "#endif")).lowerBound
        let importer = try #require(body.range(of: "importing = true")).lowerBound
        #expect(debug < choice && choice < endif && endif < importer)
        // The file from the flag takes the same way as a file from the importer.
        #expect(body.contains("if let url = choice { attach(url) }"))
        #expect(chat.contains("guard case .success(let url) = result else { return }\n            attach(url)"))
    }

    @Test func theBreakdownsImportStillDoes() throws {
        let pane = try Self.text("App/Sources/ScreenplayTools/ScriptBreakdownPane.swift")
        let choice = try #require(pane.range(of: "DebugFilePanel.choice(open: true)")).lowerBound
        let importer = try #require(pane.range(of: "importing = true")).lowerBound
        #expect(choice < importer)
    }

    @Test func theReleaseGuardStillLooksForTheNames() throws {
        let guardScript = try Self.text("Tools/lib/release-guard.zsh")
        #expect(guardScript.contains("DEBUG_SAVE_SWITCH_PATTERN='debugSaveName|debugOpenName|DebugFileNames|DebugFilePanel|debug-save'"))
        let panel = try Self.text("App/Sources/Support/SavePanelChoice.swift")
        let enumStart = try #require(panel.range(of: "enum DebugFilePanel")).lowerBound
        let ifDebug = try #require(panel.range(of: "#if DEBUG\n/// The Debug-only side")).lowerBound
        #expect(ifDebug < enumStart, "DebugFilePanel is compiled only in Debug")
    }
}
