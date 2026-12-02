import Foundation
import Testing
@testable import SparkKit

/// Esc in a field gives back what was there and saves nothing; Return,
/// ⌘Return or a click outside save. The field takes Esc first, the panel the next.
@Suite struct FieldEscapeTests {
    // 20
    @Test func escLämnarFältetSomDetVarOchFokusförlustenSpararInget() {
        var field = FieldDraft(original: "Scen 4, natt")
        #expect(field.commitValue == nil && !field.isEditing)
        field.text = "Scen 4, natt – regn"
        #expect(field.isEditing)
        field.cancel()
        #expect(field.text == "Scen 4, natt")
        #expect(field.commitValue == nil, "fokus som lämnar fältet efter Esc sparar inget")
        field.text = "  Scen 4, dag "
        #expect(field.commitValue == "Scen 4, dag")
        field.follow("Scen 4, gryning", focused: true)
        #expect(field.text == "  Scen 4, dag ", "en ändring från servern skriver inte över medan man skriver")
        field.follow("Scen 4, gryning", focused: false)
        #expect(field.text == "Scen 4, gryning" && field.original == "Scen 4, gryning")
        field.text = "Ny"
        field.committed()
        #expect(field.original == "Ny" && field.commitValue == nil, "det som sparats är det nya originalet")
    }

    // 21
    @Test func lappenCellernaOchKontinuitetenAvbryterMedEsc() throws {
        let canvas = try AppSource.read("App/Sources/Canvas/CanvasNSView.swift")
        let command = try #require(AppSource.body(of: "func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool", in: canvas))
        let esc = try #require(command.components(separatedBy: "insertNewline").first)
        #expect(esc.contains("cancelEditing()") && !esc.contains("endEditing()"), "Esc sparar lappen (CanvasNSView.swift:878-880)")
        let cancel = try #require(AppSource.body(of: "func cancelEditing()", in: canvas))
        #expect(!cancel.contains("commitText"))
        let shots = try AppSource.read("App/Sources/Shots/ShotViews.swift")
        let cell = try #require(AppSource.body(of: "struct EditableText: View", in: shots))
        #expect(cell.contains(".onExitCommand") && cell.contains("FieldDraft("), "ShotViews.swift:1010-1050")
        let continuity = try AppSource.read("App/Sources/ScreenplayTools/ContinuityPane.swift")
        let commitField = try #require(AppSource.body(of: "private struct CommitField: View", in: continuity))
        #expect(commitField.contains(".onExitCommand") && commitField.contains("FieldDraft("), "ContinuityPane.swift:419-451")
        let inspector = try AppSource.read("App/Sources/Projects/ContextInspector.swift")
        #expect(inspector.contains("!FieldEditing.shared.active"), "inspektorns dolda Esc tar tangenten före fältet (ContextInspector.swift:90-93)")
        let sheet = try AppSource.read("App/Sources/Support/ToolSheet.swift")
        #expect(sheet.contains("FieldEditing.shared.active ? .none : .cancelAction"), "arkets Klar tar Esc före ett fält med ändrad text")
        #expect(cell.contains(".reportsFieldEditing(") && commitField.contains(".reportsFieldEditing("))
    }
}
