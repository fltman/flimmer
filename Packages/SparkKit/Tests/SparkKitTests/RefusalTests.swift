import Foundation
import Testing
@testable import SparkKit

/// A change the server refuses goes back with a word where it happened,
/// a length that is no length is not taken as saved, and what may not be done shows before
/// the attempt.
@MainActor
@Suite(.swedish) struct RefusalTests {
    // 24
    @Test func envägradÄndringBackarMedEttBeskedVidRaden() async {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        let store = ProjectStoreTests().make("k1c-refused", server)
        await store.load()
        server.failPatches = true
        await store.update("a", ShotPatch(status: .approved))
        #expect(store.shot("a")?.status == .inProgress, "kortet går tillbaka, som i dag")
        let message = store.refusals.message(for: "a") ?? ""
        #expect(message.hasPrefix("Ändringen sparades inte: ") && message.contains("boom"),
                "och säger varför vid kortet, inte bara i fönstrets undertitel (ProjectScreen.swift:332)")
        server.failPatches = false
        await store.update("a", ShotPatch(status: .approved))
        #expect(store.refusals.message(for: "a") == nil, "nästa ändring som går igenom tar bort beskedet")
        store.refusals.report("b", URLError(.timedOut))
        store.refusals.clear("b")
        #expect(store.refusals.message(for: "b") == nil, "Stäng tar bort beskedet")
    }

    // 25
    @Test func enFelskrivenLängdSparasInteOchSägerVarför() {
        #expect(ShotLengthText.parse("4,5") == .seconds(4.5))
        #expect(ShotLengthText.parse("4.5") == .seconds(4.5))
        #expect(ShotLengthText.parse(" 6 ") == .seconds(6))
        #expect(ShotLengthText.parse("1:30") == .seconds(90))
        #expect(ShotLengthText.parse("abc") == .invalid)
        #expect(ShotLengthText.parse("1:75") == .invalid)
        #expect(ShotLengthText.parse("0") == .invalid && ShotLengthText.parse("-2") == .invalid)
        #expect(ShotLengthText.parse("  ") == .empty)
        #expect(ShotLengthText.help == "Skriv längden i sekunder, till exempel 4,5 eller 1:30.")
        #expect(ShotLengthText.validate("abc") == ShotLengthText.help && ShotLengthText.validate("4,5") == nil && ShotLengthText.validate("") == nil)
    }

    // 26
    @Test @concurrent nonisolated func detSomServernVägrarSynsFöreFörsöket() async throws {
        let shots = try AppSource.read("App/Sources/Shots/ShotViews.swift")
        let cell = try #require(AppSource.body(of: "private func cell(_ shot: Shot, number: Int)", in: shots))
        #expect(cell.contains(".disabled(!session.canEdit)"), "granskaren kan välja status och Lägg till som take (ShotViews.swift:362-376)")
        #expect(cell.contains("refusals.message(for: shot.id)"))
        #expect(shots.contains("validate: { ShotLengthText"), "\"abc\" ser sparat ut (ShotViews.swift:986)")
        let inspector = try #require(AppSource.body(of: "struct ShotInspector: View", in: shots))
        let inspectorSave = try #require(AppSource.body(of: "private func save(leaving: Bool = true)", in: inspector))
        #expect(!inspectorSave.contains("if self.draft == draft, edited == draft { self.draft = nil }"),
                "utkastet släpps också när servern vägrade (ShotViews.swift:1473)")
        #expect(inspector.contains("refusals.message(for: shotId)"))
        let board = try AppSource.read("App/Sources/Shots/ShotBoardView.swift")
        #expect(board.contains("refusals.message(for:"))
        #expect(board.contains(".draggableWhen(session.canEdit"), "korten går att dra för en granskare (ShotBoardView.swift:127)")
        let story = try #require(AppSource.body(of: "struct StoryboardView", in: shots))
        #expect(story.contains("refusals.message(for:"))
    }
}
