import Foundation
import Testing
@testable import SparkKit

/// Nothing fills the prompt bar over what the user typed without a way
/// back, and a job that failed leaves what was typed.
@MainActor
@Suite(.swedish) struct PromptPlacementTests {
    // 7
    @Test func enTomRadFyllsUtanNågotAttTaTillbaka() {
        let placed = PromptPlacement.offer("En katt i regn", into: "  ", from: .copilot)
        #expect(placed.text == "En katt i regn" && placed.takeBack == nil)
    }

    // 8
    @Test func enRadMedTextErsättsMedEnVägTillbaka() throws {
        let placed = PromptPlacement.offer("En katt i regn", into: "min halvskrivna prompt", from: .history)
        #expect(placed.text == "En katt i regn")
        let back = try #require(placed.takeBack)
        #expect(back.previous == "min halvskrivna prompt")
        #expect(back.line == "Prompten från historiken ersatte det du skrev.")
        #expect(PromptPlacement.offer("samma", into: "samma", from: .copilot).takeBack == nil)
        // An edit after the replacement ends the way back: it would throw away what was typed since.
        #expect(back.isValid(forCurrent: "En katt i regn"))
        #expect(!back.isValid(forCurrent: "En katt i regn, natt"))
        for source in PromptSource.allCases { #expect(!PromptTakeBack(previous: "a", placed: "b", source: source).line.isEmpty) }
    }

    // 9
    @Test func ettMisslyckatJobbBehållerDetSomSkrevsIRaden() async throws {
        StubProtocol.setHandler({ _ in (400, #"{"error":"Unknown model: m"}"#) }, host: "k1c-prompt-fail")
        let api = APIClient(baseURL: URL(string: "http://k1c-prompt-fail")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let coordinator = GenerationCoordinator(api: api, canvas: CanvasModel(), events: nil)
        let request = ImageGenerationRequest(prompt: "en katt i regn, filmisk stil", model: "m", width: 1024, height: 1024, workspaceId: "w")
        await coordinator.generateImage(request, anchor: .zero, typed: "en katt i regn")
        let job = try #require(coordinator.jobs.first)
        #expect(job.status == .failed("Unknown model: m"))
        #expect(job.typedPrompt == "en katt i regn", "det användaren skrev, inte stilens tillägg")
        #expect(PromptPlacement.refill(after: job, current: "") == "en katt i regn", "en tom rad fylls i igen")
        #expect(PromptPlacement.refill(after: job, current: "nästa idé") == nil,
                "en rad med ny text skrivs inte över: kortet har Lägg tillbaka prompten")
    }

    // 10
    @Test @concurrent nonisolated func allaSomFyllerRadenGårGenomOffer() async throws {
        var direct: [String] = []
        for file in AppSource.swiftFiles(under: "App/Sources") where file != "App/Sources/Generation/PromptBarModel.swift" {
            for (i, line) in try AppSource.read(file).components(separatedBy: "\n").enumerated()
            where line.contains("prompt.prompt = ") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                && !line.trimmingCharacters(in: .whitespaces).hasPrefix("///") {
                direct.append("\(file):\(i + 1)")
            }
        }
        #expect(direct.isEmpty, "skriver i raden utan väg tillbaka: \(direct)")
        let model = try AppSource.read("App/Sources/Generation/PromptBarModel.swift")
        let offer = try #require(AppSource.body(of: "func offer(", in: model))
        #expect(offer.contains("PromptPlacement.offer(") && offer.contains("requestFocus()"))
        let bar = try AppSource.read("App/Sources/Generation/PromptBar.swift")
        #expect(bar.contains(".putPromptBack("), "jobbkortet har bara Stäng (PromptBar.swift:604-609)")
        #expect(bar.contains("PromptPlacement.refill(after:"))
        #expect(bar.contains("promptBar.takeBack"), "raden med Ta tillbaka")
        // No new paid path: putting a prompt back only fills the bar.
        let back = try #require(AppSource.body(of: "func putPromptBack(", in: model))
        #expect(!back.contains("submit(") && !back.contains("generateImage") && !back.contains("generateVideo"))
    }
}
