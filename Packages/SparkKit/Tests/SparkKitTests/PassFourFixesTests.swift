import Foundation
import Testing
@testable import SparkKit

// Small faults of the fourth pass on screen (17 November 2026), held in place by reading the
// app's sources and the two catalogs (the app has no unit-test target).
@Suite @MainActor struct PassFourFixesTests {
    nonisolated private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    nonisolated private static func english(_ key: String, in catalog: String) throws -> String {
        let data = try Data(contentsOf: root.appendingPathComponent(catalog))
        let json = try JSONDecoder().decode(JSONValue.self, from: data)
        return try #require(json["strings"]?[key]?["localizations"]?["en"]?["stringUnit"]?["value"]?.stringValue, "\(key)")
    }

    @Test @concurrent nonisolated func theAccountMenusTrashItemCarriesItsIdentifierOnTheItemItself() async throws {
        let browser = try HitTargetTests.source("Projects/ProjectBrowserView.swift")
        let item = try HitTargetTests.part(of: browser, from: "private var workspaceTrashItem: some View {", to: "private func row(_ project: Project)")
        #expect(item.contains("Button(L(\"browser.trash\"), systemImage: \"trash\")"))
        #expect(item.contains(".accessibilityIdentifier(\"browser.workspaceTrash\")"))
        // The section is not disabled as a whole any more: each item is, and each has an identifier.
        let menu = try HitTargetTests.part(of: browser, from: "Section(workspace?.name ?? L(\"common.workspace\")) {", to: "if !session.isLocal {")
        #expect(menu.contains("workspaceTrashItem"))
        #expect(menu.components(separatedBy: ".disabled(workspaceId == nil)\n                            .accessibilityIdentifier(").count - 1 == 3)
        #expect(!menu.contains("}\n                        .disabled(workspaceId == nil)"), "the section is disabled as a whole again")
    }

    @Test @concurrent nonisolated func putInTheTrashIsWrittenTheSameOnTheButtonAndInTheMenu() async throws {
        let button = try Self.english("structureDelete.action.toTrash", in: "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings")
        let menu = try Self.english("browser.putInTrash", in: "App/Resources/Localizable.xcstrings")
        #expect(button == "Put in the Trash")
        #expect(menu == button + "…")
    }

    @Test @concurrent nonisolated func aMemberErrorIsShownInTheErrorColour() async throws {
        let settings = try HitTargetTests.source("Settings/WorkspaceSettingsSheet.swift")
        for id in ["wsSettings.members.error", "members.error"] {
            let at = try #require(settings.range(of: ".accessibilityIdentifier(\"\(id)\")"))
            let before = String(settings[..<at.lowerBound].suffix(260))
            // The error's own line: the octagon in the error colour, the words in the label colour
            // (it was the triangle, and before that secondary grey like a note).
            #expect(before.contains("StatusLabel(.error, message)"), "\(id)")
            #expect(!before.contains("exclamationmark.triangle") && !before.contains(".foregroundStyle(.red)"), "\(id)")
        }
    }

    // MARK: Logic decided on state, not on words (the comparisons Tools/check-strings.py found)

    @Test @concurrent nonisolated func whetherTheCardIsDoneAndWhetherThePictureChangedAreStates() async throws {
        #expect(SiblingCallStatus.allDone([.done, .done]) && !SiblingCallStatus.allDone([.done, .skipped]))
        #expect(SiblingCallStatus.allDone([]), "nothing ran yet: the card's own `done` decides")
        var a = CanvasNode(id: "n", type: .image, x: 0, y: 0, width: 10, height: 10)
        var b = a
        #expect(!NodeHistory.imageChanged(from: a, to: b))
        b.data["text"] = "hej"
        #expect(!NodeHistory.imageChanged(from: a, to: b), "another property is not the picture")
        a.data["url"] = "/uploads/a.png"; b.data["url"] = "/uploads/b.png"
        #expect(NodeHistory.imageChanged(from: a, to: b))
        let copilot = try HitTargetTests.source("Creative/CopilotPanel.swift")
        #expect(copilot.contains("SiblingCallStatus.allDone(") && !copilot.contains("title == "))
        let voices = try HitTargetTests.source("AudioTools/AudioToolsShared.swift")
        #expect(voices.contains("answer?.code == ServerErrorCode.missingKey.rawValue") && !voices.contains("text.contains("))
    }

    // MARK: "Redigera i Glimmer" after Glimmer was quit and started again

    @Test @concurrent nonisolated func theHandOverIsOfferedAlsoWhileThePictureIsLinked() async throws {
        #expect(LinkedEditMenu.items(isLinked: false, isAvailable: true) == [.edit])
        // The fault: a linked picture had only "Sluta redigera i Glimmer".
        #expect(LinkedEditMenu.items(isLinked: true, isAvailable: true) == [.edit, .stop])
        // The app is gone (uninstalled while linked): the link can still be ended.
        #expect(LinkedEditMenu.items(isLinked: true, isAvailable: false) == [.stop])
        #expect(LinkedEditMenu.items(isLinked: false, isAvailable: false) == [])
        // The picture's menu is built from that, and "edit" on a linked picture opens the SAME working copy again.
        let menu = try HitTargetTests.source("ProductionTools/ProductionToolsSupport.swift")
        #expect(menu.contains("LinkedEditMenu.items(isLinked: glimmer.isLinked(node.id), isAvailable: glimmer.isAvailable)"))
        #expect(!menu.contains("} else if glimmer.isAvailable {"))
        let controller = try HitTargetTests.source("ProductionTools/SiblingEditController.swift")
        let edit = try HitTargetTests.part(of: controller, from: "func edit(_ node: CanvasNode) {", to: "guard let appURL = appURLOrSay() else { return }")
        #expect(edit.contains("if let existing = links[node.id] {") && edit.contains("open(existing.file, nodeId: node.id)"))
        // The clip's menu in the timeline does the same for Jämmer.
        let timeline = try HitTargetTests.source("Timeline/TimelineScreen.swift")
        #expect(timeline.contains("LinkedEditMenu.items(isLinked: jammer.isLinked(clip.id), isAvailable: jammer.isAvailable) == [.edit, .stop]"))
    }
}
