import Foundation
import Testing
@testable import SparkKit

/// The menu bar is built from the registry (posts 24, 25 and 33): its keys
/// are the registry's, and no item is off without saying why. Read from the app's source: the
/// app has no unit-test target.
@Suite struct CommandSurfaceTests {
    static let commandFiles = ["App/Sources/Workflow/SparkCommands.swift", "App/Sources/Workflow/CommandCenter.swift"]

    // 10
    @Test func theMenuBarTakesItsKeysFromTheRegistry() throws {
        for path in Self.commandFiles + ["App/Sources/Canvas/CanvasNavigation.swift", "App/Sources/Canvas/CanvasChrome.swift"] {
            let source = try AppSource.read(path)
            #expect(!source.contains(".keyboardShortcut(\""), "\(path): a shortcut outside the registry")
            #expect(!source.contains(".shortcut(of:"), "\(path)")
        }
        #expect(try !AppSource.read("App/Sources/Canvas/CanvasChrome.swift").contains("struct CanvasZoomCommands"), "zoom has one definition")
        #expect(try !AppSource.read("App/Sources/SparkApp.swift").contains(".keyboardShortcut(\"d\", modifiers: [.command, .option])"), "⌥⌘D is the Dock's")
        let menus = try AppSource.read("App/Sources/Workflow/SparkCommands.swift")
        #expect(menus.contains("CommandMenu(L(\"menu.timeline\"))"))
        // Tidslinje between Ordna and Format, as the plan has it.
        let arrange = try #require(menus.range(of: "CommandMenu(L(\"menu.arrange\"))"))
        let timeline = try #require(menus.range(of: "CommandMenu(L(\"menu.timeline\"))"))
        let format = try #require(menus.range(of: "CommandMenu(L(\"commandGroup.format\"))"))
        #expect(arrange.lowerBound < timeline.lowerBound && timeline.lowerBound < format.lowerBound)
        // ⌘B and ⇧⌘T have one owner: the menu, not the timeline's or the filmstrip's button.
        #expect(try !AppSource.read("App/Sources/Timeline/TimelineScreen.swift").contains(".keyboardShortcut(KeyboardShortcut(TimelineKeys.split))"))
        #expect(try !AppSource.read("App/Sources/Shots/ShotViews.swift").contains(".keyboardShortcut(\"t\", modifiers: [.command, .shift])"))
        // The item's key is the one where the keys are now (⌘3 is Karaktär in the script's text).
        let center = try AppSource.read("App/Sources/Workflow/CommandCenter.swift")
        #expect(center.contains("CommandRegistry.shortcut(for: id, in: keyContext)"))
        #expect(try AppSource.read("App/Sources/Screenplay/ScreenplayEditor.swift").contains("ScriptTextFocus.shared.isFocused = true"))
    }

    // 11
    @Test func noCommandIsOffWithoutAReason() throws {
        var bodies: [(String, String)] = []
        for path in Self.commandFiles { bodies.append((path, try AppSource.read(path))) }
        let navigation = try AppSource.read("App/Sources/Canvas/CanvasNavigation.swift")
        bodies.append(("CanvasArrangeCommands", try #require(AppSource.body(of: "struct CanvasArrangeCommands", in: navigation))))
        bodies.append(("MoveToCanvasMenu", try #require(AppSource.body(of: "struct MoveToCanvasMenu", in: navigation))))
        let menus = try AppSource.read("App/Sources/Workflow/SparkCommands.swift")
        bodies.append(("ProjectToolsMenuItems", try #require(AppSource.body(of: "struct ProjectToolsMenuItems", in: menus))))
        for (name, source) in bodies {
            for (i, line) in source.components(separatedBy: "\n").enumerated() where line.contains(".disabled(") && !line.contains(".disabled(reason:") {
                Issue.record("\(name):\(i + 1): off without a reason")
            }
        }
        // The one place a control is disabled gives the reason as its help.
        let center = try AppSource.read("App/Sources/Workflow/CommandCenter.swift")
        #expect(center.contains("disabled(reason != nil).help(reason?.text ?? \"\")"))
        // A command that went off since the menu was drawn asks again and says so with the system's sound.
        let perform = try #require(AppSource.body(of: "func perform(_ id: CommandID)", in: center))
        #expect(perform.contains("guard availability(id).isOn else { PlaybackMute.alert(); return }"))
    }
}
