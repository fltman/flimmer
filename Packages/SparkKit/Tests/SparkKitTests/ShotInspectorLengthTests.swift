import Foundation
import Testing
@testable import SparkKit

/// The shot inspector's Length field keeps its focus while it is typed in.
///
/// It was a number field bound to the inspector's draft: every keystroke that read as a number
/// changed the draft, the autosave stored the shot 0,7 s later, and the stored shot redrew the
/// field mid-typing and took its focus. Now what is typed stays in the field (`EditableText`)
/// and goes into the draft only when editing ends (⏎, Tab, the focus leaving), or when the
/// inspector is left mid-edit; the autosave never saves a length that is still being typed.
@Suite struct ShotInspectorLengthTests {
    private let shot = Shot(id: "s", sceneId: "sc", name: "S", duration: 4)

    @Test func theFieldShowsTheStoredLengthTheRegionsWay() {
        #expect(ShotLengthText.text(4.5, locale: Locale(identifier: "sv_SE")) == "4,5")
        #expect(ShotLengthText.text(4.5, locale: Locale(identifier: "en_US")) == "4.5")
        #expect(ShotLengthText.text(4, locale: Locale(identifier: "sv_SE")) == "4")
        #expect(ShotLengthText.text(1234.567, locale: Locale(identifier: "en_US")) == "1234.57", "no grouping in a field")
        #expect(ShotLengthText.text(nil) == "")
    }

    /// What a committed (or left) text does to the shot: a length sets it, anything else leaves it.
    @Test func aCommittedTextSetsTheLengthAndNothingElse() {
        #expect(ShotLengthText.applying("4,5", to: shot).duration == 4.5)
        #expect(ShotLengthText.applying("1:30", to: shot).duration == 90)
        #expect(ShotLengthText.applying("4", to: shot) == shot, "the same length: no change, so nothing is saved")
        for text in ["", "abc", "0", "-2", nil] as [String?] {
            #expect(ShotLengthText.applying(text, to: shot) == shot, "\(String(describing: text))")
        }
        var named = shot; named.name = "Ny"
        #expect(ShotLengthText.applying("6", to: named).name == "Ny" && ShotLengthText.applying("6", to: named).duration == 6,
                "the rest of the draft is kept")
    }

    /// The inspector (the app has no unit-test target: its source).
    @Test func theInspectorCommitsTheLengthWhenEditingEnds() throws {
        let source = try LanguageBoundaryTests.appSource("Shots/ShotViews.swift")
        let inspector = try #require(source.range(of: "struct ShotInspector: View"))
        let body = source[inspector.lowerBound...]
        // Not a number field bound to the draft: that changed the draft on every keystroke.
        #expect(!body.contains("FormNumberField(L(\"promptInfo.length\"), value: binding.duration"))
        #expect(!body.contains("value: binding.duration"))
        // The field: the shot list's cell, committing into the draft only when editing ends.
        let field = try #require(body.range(of: "private func lengthField(_ binding: Binding<Shot>) -> some View {"))
        let fieldBody = body[field.upperBound...].prefix(1200)
        #expect(fieldBody.contains("EditableText(text: ShotLengthText.text(binding.wrappedValue.duration)"))
        #expect(fieldBody.contains("validate: { ShotLengthText.validate($0) }, onType: { typedLength = $0 }) { value in"))
        #expect(fieldBody.contains("binding.wrappedValue = ShotLengthText.applying(value, to: binding.wrappedValue)"))
        #expect(body.contains("// action: shotInspector.langd\n                            lengthField(binding)"))
        // What is typed is not the draft, so the autosave (which runs on the draft) never sees it…
        #expect(body.contains("@State private var typedLength: String?"))
        let autosave = try #require(body.range(of: ".task(id: draft) {"))
        #expect(body[autosave.upperBound...].prefix(400).contains("if !Task.isCancelled { save(leaving: false) }"))
        // …and leaving the inspector mid-edit saves it with the shot.
        #expect(body.contains(".onDisappear { save() }"))
        let save = try #require(body.range(of: "private func save(leaving: Bool = true) {"))
        #expect(body[save.upperBound...].prefix(400).contains("if leaving, let typed = typedLength"))
        // The cell tells what is typed, before it is committed, and commits on ⏎ and the focus leaving.
        let cell = try #require(source.range(of: "struct EditableText: View {"))
        let cellBody = source[cell.upperBound...].prefix(3000)
        #expect(cellBody.contains(".onChange(of: draft) { _, new in onType?(new.isEditing ? new.text : nil) }"))
        #expect(cellBody.contains(".onSubmit(save)") && cellBody.contains(".onChange(of: focused) { _, isFocused in if !isFocused { save() } }"))
        // A change from the server reaches the field only while nobody types in it.
        #expect(cellBody.contains(".onChange(of: text) { _, new in draft.follow(new, focused: focused) }"))
    }
}
