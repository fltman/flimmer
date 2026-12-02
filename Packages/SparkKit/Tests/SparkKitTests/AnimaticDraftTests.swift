import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite(.swedish) struct AnimaticDraftTests {
    static func entries() -> [Animatic.Entry] { (1...3).map { Animatic.Entry(shotId: "s\($0)", duration: 6) } }
    func draft(now: @escaping () -> Date = { .now }) -> AnimaticDraft {
        AnimaticDraft(saved: .init(name: "Probe K1", timeline: Self.entries(), fps: 24, radioPlayId: nil), now: now)
    }

    // 27
    @Test func varjeÄndringÄrEttNamngivetStegIArketsEgenHistorik() {
        let d = draft(), m = d.undoManager
        d.remove(at: [1])
        #expect(m.undoActionName == "Ta bort shot" && d.state.timeline.map(\.shotId) == ["s1", "s3"] && d.isDirty)
        d.move(from: [1], to: 0)
        #expect(m.undoActionName == "Ändra ordning")
        d.setTransition(row: 0, "dissolve")
        #expect(m.undoActionName == "Ändra övergång")
        m.undo(); m.undo(); m.undo()
        #expect(d.state.timeline == Self.entries() && !d.isDirty, "tre ⌘Z: tillbaka till det sparade")
        #expect(!m.canUndo)
    }

    // 28
    @Test func femKlickPåStegarenÄrEttSteg() {
        var t = Date(timeIntervalSince1970: 0)
        let d = draft(now: { t })
        for _ in 0..<5 { d.setDuration(row: 0, d.state.timeline[0].duration + 0.5); t += 0.3 }
        #expect(d.state.timeline[0].duration == 8.5)
        #expect(d.undoManager.undoActionName == "Ändra längd")
        d.undoManager.undo()
        #expect(d.state.timeline[0].duration == 6, "ett ⌘Z tar hela serien (proven A2: 6,0 → 6,5)")
        #expect(!d.undoManager.canUndo)
        d.setDuration(row: 0, 6.5); t += 5; d.setDuration(row: 0, 7)
        d.undoManager.undo()
        #expect(d.state.timeline[0].duration == 6.5, "en paus avslutar serien")
    }

    // 29
    @Test func klarMedOsparatFrågarOchSparaGörArketRent() async throws {
        let d = draft()
        #expect(d.closeDecision == .close)
        d.setDuration(row: 0, 6.5)
        #expect(d.closeDecision == .ask)
        try await d.save { $0 }                                // servern svarar med det den fick
        #expect(!d.isDirty && d.closeDecision == .close)
        #expect(d.undoManager.canUndo, "spara tömmer inte historiken")
        d.undoManager.undo()
        #expect(d.isDirty, "ett ⌘Z efter Spara gör utkastet osparat igen")

        let sheet = try await AppSource.load("App/Sources/Support/ToolSheet.swift")
        #expect(sheet.contains("closeGuard"), "Klar och Esc frågar när något är osparat")
        let close = try #require(AppSource.body(of: "private func close()", in: sheet))
        #expect(close.contains("closeGuard.attempt"), "Klar och Esc går genom frågan")
        #expect(sheet.contains(".interactiveDismissDisabled(closeGuard?.isDirty == true)"))
        // Klar has Esc (unless a field with changed text has it first) and goes through close().
        #expect(sheet.contains("TitledButton(L(\"common.done\"), kind: .prominent, key: FieldEditing.shared.active ? .none : .cancelAction,\n                                 identifier: \"toolSheet.done\", dismisses: true) { close() }"))
        let animatic = try await AppSource.load("App/Sources/AudioTools/AnimaticScreen.swift")
        #expect(animatic.contains("AnimaticDraft(") && animatic.contains("closeGuard:"))
        #expect(animatic.contains("UndoScopeRouter.register("), "arkets ⌘Z når utkastet")
        #expect(!animatic.contains("@State private var draft: [Animatic.Entry]"))
    }
}
