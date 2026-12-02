import Foundation
import Testing
@testable import SparkKit

/// The @ list closes after a choice, so the next ⏎ sends instead of
/// turning `@Anna` into `@Anna (Regnjacka)`. Whoever types on gets the list again.
@Suite struct MentionCloseTests {
    let candidates = Mentions.candidates(from: [
        LibraryEntity(id: "c1", name: "Anna", referenceAssetIds: ["a1"],
                      states: [.init(id: "s1", label: "Regnjacka", description: nil, referenceAssetIds: ["a2"], sortOrder: 0)],
                      kind: .character),
        LibraryEntity(id: "c2", name: "Anna Karin", referenceAssetIds: ["a3"], kind: .character),
    ])

    // 11
    @Test func ettValStängerListanOchDenSomSkriverVidareFårDenIgen() throws {
        let anna = try #require(candidates.first { $0.name == "Anna" })
        let text = Mentions.complete("en bild på @An", with: anna)
        #expect(text == "en bild på @Anna ")
        #expect(Mentions.activeQuery(in: text, candidates: candidates) == nil, "listan öppnas inte igen, så nästa ⏎ skickar")
        #expect(Mentions.activeQuery(in: text + "(R", candidates: candidates) == "Anna (R", "den som skriver vidare får tillståndet")
        #expect(Mentions.activeQuery(in: "@Anna K", candidates: candidates) == "Anna K", "ett namn med mellanslag går att skriva")
        #expect(Mentions.activeQuery(in: "en bild på @an", candidates: candidates) == "an")
        // A whole state name and a space: closed too.
        #expect(Mentions.activeQuery(in: "@Anna (Regnjacka) ", candidates: candidates) == nil)
    }

    // 12
    @Test func promptradenOchBiblioteketStängerListanEfterValet() throws {
        let model = try AppSource.read("App/Sources/Generation/PromptBarModel.swift")
        #expect(model.contains("Mentions.activeQuery(in: prompt, candidates: mentionCandidates)"), "PromptBarModel.swift:189 frågar utan kandidater")
        let complete = try #require(AppSource.body(of: "func completeMention(", in: model))
        #expect(complete.contains("mentionsDismissedFor = prompt"), "completeMention sätter bara prompten (:472-474)")
        let insert = try #require(AppSource.body(of: "func insertMention(", in: model), "bibliotekets dubbelklick har ingen väg genom modellen")
        #expect(insert.contains("mentionsDismissedFor = prompt"))
        let library = try AppSource.read("App/Sources/Library/LibraryViews.swift")
        #expect(!library.contains("session.prompt.prompt = p +"), "dubbelklicket i biblioteket går förbi modellen (LibraryViews.swift:159)")
        #expect(library.contains("session.prompt.insertMention("))
    }
}
