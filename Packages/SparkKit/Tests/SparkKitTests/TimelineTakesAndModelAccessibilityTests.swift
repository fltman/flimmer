import Foundation
import Testing
@testable import SparkKit

/// What VoiceOver and an AX tool reach (part 4, findings 1 and 2), read in the
/// app's source (the app has no unit-test target):
/// - a timeline clip offers no AXShowMenu, so the context menu's Takes ▸ opened only with a
///   ctrl-click; every member of a take group now has the AX action "Takes…", which opens a
///   chooser of the same takes, and a clip that can collect its takes has "Samla takes";
/// - the prompt bar's model picker ("Bildmodell"/"Image Model") was not found by AX while the
///   bar was slim: the slim bar's summary is now the model menu itself, with the same label,
///   value and an identifier, as the full bar's.
@Suite struct TimelineTakesAndModelAccessibilityTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func text(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    /// The source between `start` and `end`.
    static func part(_ source: String, from start: String, to end: String) throws -> String {
        let a = try #require(source.range(of: start), "\(start)")
        let b = try #require(source.range(of: end, range: a.upperBound..<source.endIndex), "\(end)")
        return String(source[a.lowerBound..<b.lowerBound])
    }

    @Test func everyTakeGroupMemberHasATakesActionThatOpensTheChooser() throws {
        let timeline = try Self.text("App/Sources/Timeline/TimelineScreen.swift")
        let ax = try Self.part(timeline, from: "private struct TakeGroupAccessibility", to: "\n}\n")
        // On every member (common), beside Next/Previous, Expand/Collapse and Ungroup.
        let common = try Self.part(ax, from: "private func common(", to: "\n    }")
        #expect(common.contains(#".accessibilityAction(named: Text(L("takeGroups.action.chooseTake"))) { chooseTakes(group) }"#))
        for other in ["takeGroups.action.next", "takeGroups.action.previous", "timeline.takes.ungroup"] {
            #expect(common.contains(other), "\(other)")
        }
        // A clip without a group that can collect its takes: "Samla takes".
        #expect(ax.contains(#"content.accessibilityAction(named: Text(L("timeline.takes.collect"))) { if canEdit { collect() } }"#))
        // The clip opens its chooser with the action, and the chooser has the same choice as Takes ▸.
        let clip = try Self.part(timeline, from: ".modifier(TakeGroupAccessibility(", to: #".accessibilityIdentifier("timeline.audio."#)
        #expect(clip.contains("chooseTakes: { _ in choosingTakes = entry.id }"))
        #expect(clip.contains("choosingTakes == entry.id && group != nil"))
        #expect(clip.contains("takesChooser(group)"))
        let chooser = try Self.part(timeline, from: "private func takesChooser(", to: "/// The user and Mac the collapsed groups are kept for.")
        #expect(chooser.contains("TakeGroups.menuChoice(chosen, in: group)"), "the same choice as Takes ▸")
        #expect(chooser.contains("activateTake(id, in: group)"), "an undo step as there")
        #expect(chooser.contains(".pickerStyle(.radioGroup)"), "radio buttons: VoiceOver reads which take is active")
        #expect(chooser.contains("ForEach(group.members)"))
        #expect(chooser.contains(".disabled(!session.canEdit)"))
        let menu = try Self.part(timeline, from: "private func takesMenu(", to: "/// What the clip's AX action")
        #expect(menu.contains("TakeGroups.menuChoice(chosen, in: group)") && menu.contains("group.label(for: member, collapsed: false)"))
        #expect(chooser.contains("group.label(for: member, collapsed: false)"), "the same words as the menu")
    }

    @Test func theTakesActionIsInTheCatalogInBothLanguages() throws {
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.repo.appendingPathComponent("App/Resources/Localizable.xcstrings"))) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: Any])
        let entry = try #require(strings["takeGroups.action.chooseTake"] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: Any])
        for language in ["sv", "en"] {
            let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
            #expect((unit?["value"] as? String)?.hasSuffix("…") == true, "\(language)")
        }
    }

    @Test func theModelPickerIsReachableWithItsLabelAndValueInBothFormsOfTheBar() throws {
        let bar = try Self.text("App/Sources/Generation/PromptBar.swift")
        // The slim bar: the summary is the model menu, not a text.
        let slim = try Self.part(bar, from: "if !expanded {\n                    references(compact: true)", to: "sendButton")
        #expect(slim.contains("compactModelMenu"))
        #expect(!slim.contains("Text(compactSummary)"), "a plain text cannot be opened")
        let compact = try Self.part(bar, from: "private var compactModelMenu: some View", to: "private var currentModel:")
        #expect(compact.contains("Menu { modelPicker }"))
        #expect(compact.contains(#"identifier: "promptBar.model.compact""#))
        let full = try Self.part(bar, from: "private var modelMenu: some View", to: "private var compactModelMenu")
        #expect(full.contains("Menu { modelPicker }") && full.contains(#"identifier: "promptBar.model""#))
        // One modifier gives both their label ("Bildmodell"/"Videomodell"), value and identifier.
        let ax = try Self.part(bar, from: "private struct ModelMenuAccessibility", to: "private struct DynamicLabelStyle")
        #expect(ax.contains(#".accessibilityLabel(image ? L("promptBar.imageModel") : L("promptBar.videoModel"))"#))
        #expect(ax.contains(#".accessibilityValue(current?.name ?? L("promptBar.model.none"))"#))
        #expect(ax.contains(".accessibilityIdentifier(identifier)"))
        // Both pick from the same list (the image and the video models).
        let picker = try Self.part(bar, from: "private var modelPicker: some View", to: "// (`GenerationCoordinator.Status.isFailure`")
        #expect(picker.contains("selection: $model.imageModelID") && picker.contains("selection: $model.videoModelID"))
    }
}
