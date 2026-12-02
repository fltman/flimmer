import Foundation
import Testing
@testable import SparkKit

/// Takes ▸ shows the active take with the menu's own check (the
/// checkmark image of a Label is never drawn in a macOS menu). The menu is an inline Picker bound
/// to the active take, so AppKit sets NSMenuItem.state .on on its item and VoiceOver reads it as
/// checked. A menu cannot be opened in a unit test, so this checks what choosing does
/// (`TakeGroups.menuChoice`) and the structure of the view in TimelineScreen.swift.
@Suite(.swedish) struct TakesMenuTests {
    static let group = TakeGroup(id: "g", members: [
        TakeGroupTests.clip("Repliken", muted: true, group: "g", at: 1),
        TakeGroupTests.clip("Repliken (Jämmer)", group: "g", active: true, at: 2),
        TakeGroupTests.clip("Repliken (Jämmer 2)", muted: true, group: "g", at: 3),
    ])

    @Test func choosingAnotherTakeMakesItActiveAndTheActiveOneOrNothingDoesNothing() {
        #expect(TakeGroups.menuChoice("Repliken (Jämmer 2)", in: Self.group) == "Repliken (Jämmer 2)")
        #expect(TakeGroups.menuChoice("Repliken (Jämmer)", in: Self.group) == nil, "the active take again: no step")
        #expect(TakeGroups.menuChoice(nil, in: Self.group) == nil)
        #expect(TakeGroups.menuChoice("Annat", in: Self.group) == nil, "not a member")
        // The picker's selection is the active take; a group without one has no check.
        let none = TakeGroup(id: "g", members: Self.group.members.map { var c = $0; c.takeActive = false; return c })
        #expect(none.activeId == nil)
        #expect(TakeGroups.menuChoice("Repliken", in: none) == "Repliken")
    }

    static let screen = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()  // Tests/SparkKitTests → SparkKit
        .deletingLastPathComponent().deletingLastPathComponent()                               // Packages → repo
        .appendingPathComponent("App/Sources/Timeline/TimelineScreen.swift")

    /// The body of `takesMenu` as written in the app.
    static func takesMenuSource() throws -> String {
        let source = try String(contentsOf: screen, encoding: .utf8)
        let start = try #require(source.range(of: "private func takesMenu("))
        let end = try #require(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex))
        return String(source[start.lowerBound..<end.upperBound])
    }

    @Test func takesIsAnInlinePickerBoundToTheActiveTakeWithoutACheckmarkImage() throws {
        let menu = try Self.takesMenuSource()
        #expect(menu.contains("Menu(L(\"timeline.takes.menu\")"))
        #expect(menu.contains("Picker("), "the takes are a Picker, so the menu item carries the check")
        #expect(menu.contains("selection: Binding<String?>("))
        #expect(menu.contains("get: { group.activeId }"), "bound to the active take")
        #expect(menu.contains("TakeGroups.menuChoice("))
        #expect(menu.contains(".tag(Optional(member.id))"))
        #expect(menu.contains(".pickerStyle(.inline)") && menu.contains(".labelsHidden()"))
        #expect(!menu.contains("\"checkmark\""), "no checkmark image in a label: a macOS menu does not draw it")
        #expect(!menu.contains("Toggle("), "a Toggle could be turned off")
    }
}
