import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

// Nothing here calls the network: prices come from hand-made price books.

@Suite struct PaidActionPolicyTests {
    @Test func theUserIsAskedBeforeEveryPaidActionThatIsNotText() {
        for kind in PaidActionKind.allCases where !kind.isTextRequest {
            #expect(PaidActionPolicy.decide(kind, origin: .user) == .confirm, "\(kind)")
        }
    }

    /// the owner's decision of 2026-11-25: the requests whose answer is only text, and nothing else.
    @Test func theTextRequestsAreTheOnesThatOnlyGiveText() {
        let text = Set(PaidActionKind.allCases.filter(\.isTextRequest))
        #expect(text == [.copilotMessage, .scriptChatMessage, .rewriteChatMessage, .rewrite, .sceneOrder, .analysis])
        // A text request with nothing known about it is asked about like anything else.
        #expect(PaidActionPolicy.decide(.copilotMessage, origin: .user) == .confirm)
    }

    @Test func allowPaidIsTheAgentsConfirmation() {
        let told = TextRequestGate(service: .provider(.openrouter), noticeShown: true, unknownPriceAccepted: true)
        for kind in PaidActionKind.allCases {
            #expect(PaidActionPolicy.decide(kind, origin: .agent(allowPaid: true)) == .run)
            // The user's notice and tick are no agent's confirmation.
            guard case .refuse(let reason) = PaidActionPolicy.decide(kind, origin: .agent(allowPaid: false), text: told)
            else { Issue.record("an agent without allowPaid must be refused (\(kind))"); continue }
            #expect(reason.contains("\"allowPaid\": true"))
        }
    }

    /// Decided 2026-11-19: the price on the prompt bar's send button is no
    /// confirmation; pressing send asks like everything else (`PromptBarPaidConfirmationTests`).
    @Test func thePromptBarsPricedButtonAsksToo() {
        #expect(PaidActionPolicy.decide(.generation, origin: .user) == .confirm)
    }
}

@Suite struct PaidPriceTextTests {
    @Test(.swedish) func amountsInDollars() {
        #expect(PaidPriceText.amount(.usd(0.04)) == "ca $0,04")
        #expect(PaidPriceText.amount(.usd(0.0001)) == "under $0,01")
        #expect(PaidPriceText.amount(.free) == "gratis")
        #expect(PaidPriceText.amount(.unknown) == nil)
        #expect(PaidPriceText.amount(.usd(200)) == "ca $200")
    }

    @Test(.swedish) func confirmingButton() {
        #expect(PaidPriceText.button(.usd(0.04)) == "Kör (kostar ca $0,04)")
        #expect(PaidPriceText.button(.usd(0.04), verb: "Skicka") == "Skicka (kostar ca $0,04)")
        #expect(PaidPriceText.button(.usd(0.0001)) == "Kör (kostar under $0,01)")
        #expect(PaidPriceText.button(.unknown) == "Kör (priset är okänt)")
        #expect(PaidPriceText.button(.free) == "Kör (gratis)")
        #expect(PaidPriceText.button(nil) == "Kör")
    }

    @Test(.swedish) func priceLine() {
        #expect(PaidPriceText.summary(.usd(0.04)) == "Uppskattat pris: ca $0,04.")
        #expect(PaidPriceText.summary(.unknown) == PaidPriceText.unknown)
        #expect(PaidPriceText.summary(nil) == PaidPriceText.loading)
        #expect(PaidPriceText.summary(.free) == "Gratis enligt prislistan.")
    }
}

@Suite struct PaidPriceEstimateTests {
    private let rates = CostRates(elevenLabsUSDPer1000Characters: 0.30)

    private func discovered(_ id: String, prompt: Double? = nil, completion: Double? = nil, image: Double? = nil,
                            unitPrice: Double? = nil, unit: String? = nil) -> DiscoveredModel {
        DiscoveredModel(id: id, name: id, provider: "fal", description: nil, type: "video",
                        pricing: .init(prompt: prompt, completion: completion, image: image, unitPrice: unitPrice, unit: unit))
    }

    private func settings(chat: String? = nil, script: String? = nil, vision: String? = nil, image: String? = nil) -> WorkspaceSettings {
        WorkspaceSettings(defaultModel: image, defaultChatModel: chat, defaultScriptModel: script, defaultVisionModel: vision)
    }

    @Test func fixedAndElevenLabsNeedNoPriceBook() {
        #expect(!PaidPrice.fixed(.unknown).needsPriceBook)
        #expect(PaidPrice.fixed(.unknown).estimate(book: nil) == .unknown)
        #expect(abs((PaidPrice.elevenLabs(characters: 2_000).estimate(book: nil, rates: rates)?.usd ?? 0) - 0.6) < 1e-9)
        #expect(PaidPrice.llm(.chat, inputCharacters: 10, outputCharacters: 10).needsPriceBook)
    }

    @Test func nilWhileThePriceBookLoads() {
        #expect(PaidPrice.llm(.script, inputCharacters: 100, outputCharacters: 100).estimate(book: nil) == nil)
        #expect(PaidPrice.images(modelId: "x", count: 2).estimate(book: nil) == nil)
        #expect(PaidPrice.providerModel(modelId: "x", seconds: 3).estimate(book: nil) == nil)
        #expect(PaidPrice.vision(images: 1, outputCharacters: 100).estimate(book: nil) == nil)
    }

    @Test func llmOnTheWorkspacesDefaultModel() {
        let book = ModelPriceBook(textModels: [discovered("m", prompt: 0.000001, completion: 0.000002)], settings: settings(chat: "m"))
        // 4000 characters in = 1000 tokens, 2000 out = 500 tokens.
        let estimate = PaidPrice.llm(.chat, inputCharacters: 4_000, outputCharacters: 2_000).estimate(book: book)
        #expect(abs((estimate?.usd ?? 0) - 0.002) < 1e-9)
        // No default model for the role: unknown, not hidden.
        #expect(PaidPrice.llm(.vision, inputCharacters: 4_000, outputCharacters: 0).estimate(book: book) == .unknown)
    }

    @Test func quickActionIsSixImagesOnTheChosenModel() {
        // Prices with a source and a date: the window (the book) counts only those as known.
        var flux = ImageModel(id: WorkflowType.serverDefaultModel, name: "Flux", provider: "fal", costPerImage: 0.025, dimensions: [])
        flux.priceSource = "table"; flux.priceAsOf = "2026-11-17"
        var other = ImageModel(id: "other", name: "Other", provider: "fal", costPerImage: 0.04, dimensions: [])
        other.priceSource = "fal"; other.priceFetchedAt = "2026-11-17T03:00:00.000Z"
        let book = ModelPriceBook(catalog: ModelCatalog(models: [flux, other]))
        let chosen = PaidAction.quickAction(.sceneCoverage, modelId: "other", workspaceId: "w")
        #expect(chosen.kind == .quickAction)
        #expect(abs((chosen.price.estimate(book: book)?.usd ?? 0) - 0.24) < 1e-9)
        // No model chosen: the server's own default, not the workspace's.
        let fallback = PaidAction.quickAction(.storyBeats, modelId: nil, workspaceId: "w")
        #expect(fallback.price == .images(modelId: WorkflowType.serverDefaultModel, count: WorkflowType.imagesPerRun))
        #expect(abs((fallback.price.estimate(book: book)?.usd ?? 0) - 0.15) < 1e-9)
        #expect(PaidAction.quickAction(.storyBeats, modelId: "", workspaceId: "w").price == fallback.price)
    }

    @Test func lipsyncIsPricedFromTheProviderModel() {
        let perSecond = discovered("fal-ai/sync-lipsync", unitPrice: 0.05, unit: "second")
        let perVideo = discovered("fal-ai/latentsync", unitPrice: 0.2, unit: "video")
        let odd = discovered("fal-ai/odd", unitPrice: 0.01, unit: "megapixels")
        let book = ModelPriceBook(textModels: [perSecond, perVideo, odd])
        let action = PaidAction.lipsync(shotName: "Shot 1", audioName: "dialog.wav", modelId: "fal-ai/sync-lipsync", seconds: 4, workspaceId: "w", uploadAccess: .restricted)
        #expect(action.kind == .lipsync)
        #expect(abs((action.price.estimate(book: book)?.usd ?? 0) - 0.2) < 1e-9)
        #expect(book.providerModel("fal-ai/latentsync", seconds: 4) == .usd(0.2))
        #expect(book.providerModel("fal-ai/odd", seconds: 4) == .unknown)
        #expect(book.providerModel("fal-ai/sync-lipsync", seconds: nil) == .unknown)
        #expect(book.providerModel("not-listed", seconds: 4) == .unknown)
        #expect(PaidPrice.providerModel(modelId: nil, seconds: 4).estimate(book: book) == .unknown)
        // A catalog video model's price comes first.
        var sync = VideoModel(id: "fal-ai/sync-lipsync", name: "Sync", provider: "fal", costPerGeneration: 0.5, dimensions: [])
        sync.priceSource = "environment"   // the operator's own entry: a source in itself
        #expect(ModelPriceBook(catalog: ModelCatalog(videoModels: [sync]), textModels: [perSecond]).providerModel("fal-ai/sync-lipsync", seconds: 4) == .usd(0.5))
        // The same price from the fixed table without a date is unknown in the window, and it is
        // not replaced by the discovered price either: the catalogue's entry stands.
        sync.priceSource = "table"
        #expect(ModelPriceBook(catalog: ModelCatalog(videoModels: [sync]), textModels: [perSecond]).providerModel("fal-ai/sync-lipsync", seconds: 4) == .unknown)
    }

    @Test func unknownPricesSayTheProviderBills() {
        let order = PaidAction.sceneOrder(day: 2, sceneCount: 5)
        #expect(order.kind == .sceneOrder)
        #expect(order.price.estimate(book: nil) == .unknown)
        #expect(PaidPriceText.summary(order.price.estimate(book: nil)) == PaidPriceText.unknown)
        let upscale = PaidAction.upscale(scale: 2, workspaceId: "w")
        #expect(upscale.price.estimate(book: ModelPriceBook()) == .unknown)
        let esrgan = discovered(UpscaleModel.id, unitPrice: 0.002, unit: "image")
        #expect(upscale.price.estimate(book: ModelPriceBook(textModels: [esrgan])) == .usd(0.002))
    }

    @Test func visionNeedsAPerImagePrice() {
        let priced = discovered("v", prompt: 0.000001, completion: 0.000001, image: 0.001)
        let book = ModelPriceBook(textModels: [priced], settings: settings(vision: "v"))
        let estimate = PaidPrice.vision(images: 2, outputCharacters: 400).estimate(book: book)
        // 2 × 0.001 + (125 + 100 tokens) × 1e-6
        #expect(abs((estimate?.usd ?? 0) - 0.002225) < 1e-9)
        let unpriced = ModelPriceBook(textModels: [discovered("v", prompt: 0.000001)], settings: settings(vision: "v"))
        #expect(PaidPrice.vision(images: 1, outputCharacters: 400).estimate(book: unpriced) == .unknown)
    }

    @Test(.swedish) func conversationsAskWithTheirOwnKindAndVerb() {
        let copilot = PaidAction.copilotMessage(characters: 100, historyCharacters: 400, workspaceId: "w")
        let writer = PaidAction.scriptChatMessage(characters: 100, historyCharacters: 0, workspaceId: "w")
        let dramaturg = PaidAction.rewriteChatMessage(characters: 100, scriptCharacters: 20_000, historyCharacters: 0, workspaceId: "w")
        #expect([copilot.kind, writer.kind, dramaturg.kind] == [.copilotMessage, .scriptChatMessage, .rewriteChatMessage])
        #expect([copilot.verb, writer.verb, dramaturg.verb].allSatisfy { $0 == "Skicka" })
        #expect(copilot.price == .assistant(.chat, inputCharacters: 500, outputCharacters: 1_500))
        #expect(writer.price == .assistant(.script, inputCharacters: 100, outputCharacters: 2_000))
        guard case .assistant(.dramaturg, let input, _) = dramaturg.price else { Issue.record("rewrite chat is priced as the dramaturg"); return }
        #expect(input > 20_000)  // the whole script goes with every message
        #expect(PaidAction.rewrite(characters: 800, instructionCharacters: 40, workspaceId: "w").kind == .rewrite)
    }

    @Test func continuityHasItsOwnModel() {
        let book = ModelPriceBook(textModels: [discovered("c", prompt: 0.000001)],
                                  settings: WorkspaceSettings(defaultContinuityModel: "c"))
        #expect(book.modelId(for: .continuity) == "c")
        #expect(abs((book.llm(.continuity, inputCharacters: 4_000).usd ?? 0) - 0.001) < 1e-12)
    }

    /// The text price comes from the server's register (`GET /workspaces/:id/text-costs`): the
    /// model the message really runs on, its price with a source and a day, and what the server
    /// sends with every message (its prompt and tools), not an assumed 3 000 characters.
    @Test func anAssistantsMessageIsPricedFromTheRegisterWithWhatTheServerSends() throws {
        let price = TextTokenPrice(input: 0.000001, output: 0.000002, source: "openrouter-api", asOf: "2026-11-17")
        let costs = TextCosts(chat: TextCostBasis(provider: "openrouter", model: "google/gemini-2.5-flash", price: price, fixedInputCharacters: 7_320),
                              script: TextCostBasis(provider: "anthropic", model: "not-a-model", price: nil, fixedInputCharacters: 12_754),
                              dramaturg: TextCostBasis(provider: nil, model: nil, price: nil, fixedInputCharacters: 1_400))
        let book = ModelPriceBook(textCosts: costs)
        // (500 + 7 320) characters ≈ 1 955 tokens in, 1 500 ≈ 375 out.
        let estimate = try #require(PaidAction.copilotMessage(characters: 100, historyCharacters: 400, workspaceId: "w").price.estimate(book: book))
        #expect(abs((estimate.usd ?? -1) - (1_955 * 0.000001 + 375 * 0.000002)) < 1e-12)
        #expect(PaidAction.copilotMessage(characters: 100, historyCharacters: 400, workspaceId: "w").price.origin(book: book)?.source == "openrouter-api")
        // A service without a price list, and one that cannot run: unknown, never a stand-in.
        #expect(PaidAction.scriptChatMessage(characters: 100, historyCharacters: 0, workspaceId: "w").price.estimate(book: book) == .unknown)
        #expect(PaidAction.rewriteChatMessage(characters: 1, scriptCharacters: 10, historyCharacters: 0, workspaceId: "w").price.estimate(book: book) == .unknown)
        // An analysis on the writer's model is priced the same way.
        #expect(book.llm(.script, inputCharacters: 4_000) == .unknown)
        // A price in another currency is not read as dollars.
        let euros = TextCostBasis(provider: "berget", model: "m", price: TextTokenPrice(input: 0.1, output: 0.1, currency: "EUR", source: "x", asOf: "2026-11-17"), fixedInputCharacters: 0)
        #expect(euros.estimate(inputCharacters: 100, outputCharacters: 100) == .unknown)
        // A server from before the list: the old assumption on the workspace's model.
        let old = ModelPriceBook(textModels: [discovered("c", prompt: 0.000001)], settings: WorkspaceSettings(defaultChatModel: "c"))
        #expect(PaidAction.copilotMessage(characters: 1_000, historyCharacters: 0, workspaceId: "w").price.estimate(book: old)
                == old.llm(.chat, inputCharacters: 1_000 + PaidAction.conversationContextCharacters, outputCharacters: 1_500))
    }

    @Test func theTextCostListDecodesAsTheServerSendsIt() throws {
        let json = #"{"chat":{"provider":"openrouter","model":"google/gemini-2.5-flash","price":{"input":1e-6,"output":2e-6,"currency":"USD","per":"token","source":"openrouter-api","asOf":"2026-11-17"},"fixedInputCharacters":7320},"script":{"provider":null,"model":null,"price":null,"fixedInputCharacters":12754,"reason":"missing_key"},"dramaturg":{"provider":"openrouter","model":"m","price":null,"fixedInputCharacters":1400}}"#
        let costs = try JSONDecoder().decode(TextCosts.self, from: Data(json.utf8))
        #expect(costs.chat?.price?.source == "openrouter-api" && costs.chat?.fixedInputCharacters == 7_320)
        #expect(costs.script?.provider == nil && costs.script?.price == nil)
    }
}
