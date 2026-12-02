import Foundation
import Testing
@testable import SparkKit

/// An unknown price all the way: null from the server is read as unknown, a video model billed
/// by length costs its price per second times the length, and the paid dialog never passes an
/// unknown price as if it were known. (The server side: videoproducer `test/unknown-price.test.ts`.)
@MainActor
struct UnknownPriceTests {
    private func catalog(_ json: String) throws -> ModelCatalog {
        try JSONDecoder().decode(ModelCatalog.self, from: Data(json.utf8))
    }

    @Test func nullFromTheServerIsUnknownNotZero() throws {
        let catalog = try catalog(#"""
        {"models":[{"id":"a","name":"A","provider":"fal","costPerImage":null,"dimensions":[]},
                   {"id":"free","name":"F","provider":"fal","costPerImage":0,"dimensions":[]}],
         "videoModels":[{"id":"v","name":"V","provider":"fal","costPerGeneration":null,"costPerSecond":null,"dimensions":[]},
                        {"id":"s","name":"S","provider":"fal","costPerGeneration":null,"costPerSecond":0.4,"maxDuration":10,"dimensions":[]},
                        {"id":"old","name":"O","provider":"fal","costPerGeneration":0.1,"dimensions":[]}]}
        """#)
        #expect(CostEstimate.image(catalog.models[0], count: 4) == .unknown)
        #expect(CostEstimate.image(catalog.models[1], count: 4) == .free)
        #expect(CostEstimate.video(catalog.videoModels[0], seconds: 5) == .unknown)
        // A server from before `costPerSecond`: the field is absent, the price per clip stands.
        #expect(catalog.videoModels[2].costPerSecond == nil)
        #expect(CostEstimate.video(catalog.videoModels[2], seconds: 5) == .usd(0.1))
        // The answer to a started generation: `estimatedCost: null` is no estimate.
        let started = try JSONDecoder().decode(GenerationStarted.self, from: Data(#"{"generationId":"g","status":"processing","estimatedCost":null}"#.utf8))
        #expect(started.estimatedCost == nil)
        #expect(try JSONDecoder().decode(GenerationStarted.self, from: Data(#"{"generationId":"g","status":"processing","estimatedCost":0}"#.utf8)).estimatedCost == 0)
    }

    @Test func aVideoModelBilledByLengthCostsItsPricePerSecondTimesTheLength() {
        let perSecond = VideoModel(id: "s", name: "S", provider: "fal", costPerGeneration: nil, costPerSecond: 0.4, dimensions: [])
        #expect(CostEstimate.video(perSecond, seconds: 5) == .usd(2))
        #expect(CostEstimate.video(perSecond, seconds: 8).usd.map { ($0 * 100).rounded() } == 320)
        #expect(CostEstimate.video(perSecond, count: 2, seconds: 5) == .usd(4))
        // Without a length there is nothing to multiply with: unknown, not a guess at a length.
        #expect(CostEstimate.video(perSecond) == .unknown)
        #expect(CostEstimate.video(perSecond, seconds: 0) == .unknown)
        // Both stated: by length when the length is known, else the price per clip.
        let both = VideoModel(id: "b", name: "B", provider: "fal", costPerGeneration: 1.5, costPerSecond: 0.4, dimensions: [])
        #expect(CostEstimate.video(both, seconds: 5) == .usd(2))
        #expect(CostEstimate.video(both) == .usd(1.5))
        #expect(CostEstimate.video(nil, seconds: 5) == .unknown)
        #expect(CostEstimate.video(VideoModel(id: "n", name: "N", provider: "fal", costPerGeneration: nil, dimensions: []), seconds: 5) == .unknown)
    }

    @Test func anUnknownPriceIsAlwaysAskedAboutAlsoWhereTheControlShowsThePrice() {
        // The prompt bar: the dialog with a price on the button and without one.
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: true) == .confirm)
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: false) == .confirm)
        #expect(PaidActionPolicy.decide(.upscale, origin: .user, priceKnown: false) == .confirm)
        // An agent is not asked on screen: `allowPaid` decides, as before.
        #expect(PaidActionPolicy.decide(.generation, origin: .agent(allowPaid: true), priceKnown: false) == .run)
        if case .refuse = PaidActionPolicy.decide(.generation, origin: .agent(allowPaid: false), priceKnown: false) {} else { Issue.record("an agent without allowPaid") }
    }

    /// Decided 2026-11-17, and kept for text requests (2026-11-25): an unknown price never runs
    /// without the tick for its service, however often the user has been told about the
    /// service, and a tick for one service is not another's. "Fråga inte igen i den här
    /// sessionen" is gone; nothing else skips the dialog.
    @MainActor @Test func anUnknownPriceIsNeverRunWithoutTheTick() {
        let openRouter = PaidService.provider(.openrouter)
        for kind in PaidActionKind.allCases where kind.isTextRequest {
            let told = TextRequestGate(service: openRouter, noticeShown: true, unknownPriceAccepted: false)
            for _ in 0..<3 {
                #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: false, text: told) == .confirm, "\(kind)")
            }
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: true, text: told) == .run, "\(kind)")
            let ticked = TextRequestGate(service: openRouter, noticeShown: true, unknownPriceAccepted: true)
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: false, text: ticked) == .run, "\(kind)")
        }
        // The tick is per service: UnknownPriceConsent answers for the service the request goes to.
        let d = UserDefaults(suiteName: "flimmer.test.unknownTick.\(UUID().uuidString)")!
        let consent = UnknownPriceConsent(defaults: d), notice = TextServiceNotice(defaults: d)
        consent.accept(openRouter)
        notice.record(openRouter, pictures: false); notice.record(.provider(.anthropic), pictures: false)
        #expect(notice.gate(service: openRouter, pictures: nil, unknownPrice: consent).unknownPriceAccepted)
        let other = notice.gate(service: .provider(.anthropic), pictures: nil, unknownPrice: consent)
        #expect(PaidActionPolicy.decide(.copilotMessage, origin: .user, priceKnown: false, text: other) == .confirm)
        // Not a text request: the dialog, also with the tick and the notice.
        for kind in [PaidActionKind.generation, .upscale, .voice, .siblingOperation] {
            let ticked = TextRequestGate(service: openRouter, noticeShown: true, unknownPriceAccepted: true)
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: false, text: ticked) == .confirm, "\(kind)")
        }
    }

    @Test(.swedish) func theDialogSaysThatThePriceIsUnknownAndCannotBeConfirmedUntilThatIsAccepted() {
        #expect(PaidPriceText.summary(.unknown).hasPrefix("Priset är okänt."))
        #expect(PaidPriceText.unknownAcceptance == "Priset är okänt – jag vill fortsätta ändå")
        #expect(PaidPriceText.button(.unknown, verb: "Generera") == "Generera (priset är okänt)")
        #expect(!PaidPriceText.canConfirm(.unknown, acceptedUnknown: false))
        #expect(PaidPriceText.canConfirm(.unknown, acceptedUnknown: true))
        #expect(PaidPriceText.canConfirm(.usd(0.04), acceptedUnknown: false))
        #expect(PaidPriceText.canConfirm(.free, acceptedUnknown: false))
        // While the price is being read nothing can be confirmed, whatever was ticked.
        #expect(!PaidPriceText.canConfirm(nil, acceptedUnknown: true))

        let action = PaidAction.generationWithoutPrice(modelName: "Ny modell", modelId: "new/model", isVideo: true, workspaceId: "w1")
        #expect(action.kind == .generation && action.verb == "Generera" && action.modelId == "new/model")
        #expect(action.price.estimate(book: nil) == .unknown)
        #expect(action.title == "Generera videon med Ny modell?")
    }

    @Test func aProviderModelBilledByLengthIsPricedByTheLengthGiven() throws {
        let catalog = try catalog(#"{"models":[],"videoModels":[{"id":"s","name":"S","provider":"fal","costPerGeneration":null,"costPerSecond":0.5,"priceSource":"table","priceAsOf":"2026-11-17","dimensions":[]}]}"#)
        let book = ModelPriceBook(catalog: catalog)
        #expect(book.providerModel("s", seconds: 4) == .usd(2))
        #expect(book.providerModel("s", seconds: nil) == .unknown)
        #expect(book.providerModel("nobody/knows", seconds: 4) == .unknown)
    }

    @Test func theAnalyticsSayHowManyGenerationsHaveNoKnownPrice() throws {
        let overview = try JSONDecoder().decode(AnalyticsOverview.self, from: Data(#"{"totalAssets":3,"totalGenerations":6,"totalCost":0.75,"generationsThisWeek":6,"unpricedGenerations":2}"#.utf8))
        #expect(overview.unpricedGenerations == 2)
        #expect(AnalyticsOverview.costText(known: "$0,75", unpriced: overview.unpricedGenerations) == L("analytics.cost.unpriced", count: 2, "$0,75"))
        #expect(AnalyticsOverview.costText(known: "$0,75", unpriced: 0) == "$0,75")
        // A server from before the field.
        let old = try JSONDecoder().decode(AnalyticsOverview.self, from: Data(#"{"totalAssets":3,"totalGenerations":6,"totalCost":0.75,"generationsThisWeek":6}"#.utf8))
        #expect(old.unpricedGenerations == nil && AnalyticsOverview.costText(known: "x", unpriced: nil) == "x")
    }

    // The app has no unit-test target: these read its sources.
    @Test @concurrent nonisolated func theAppAsksBeforeAGenerationWithoutAPriceAndTheSheetHasTheBox() async throws {
        let session = try HitTargetTests.source("Projects/ProjectSession.swift")
        let submit = try HitTargetTests.part(of: session, from: "func submitPrompt() {", to: "func runWorkflow(")
        // Always asked, at the window's price: an unknown one, also one without a real
        // source and a date, gives `generationWithoutPrice` (`PaidAction.imageGeneration`).
        #expect(!submit.contains("prompt.costEstimate"))
        #expect(submit.contains("paid.ask(prompt.paidAction(workspaceId: project.workspaceId), run: send)"))
        let dialog = try HitTargetTests.source("Support/PaidActionConfirmation.swift")
        #expect(dialog.contains("PaidActionPolicy.decide(action.kind, origin: origin, priceKnown: priceKnown(action), text: gate)"))
        #expect(dialog.contains(".accessibilityIdentifier(\"paid.unknownPrice.accept\")"))
        // Grey until the box is ticked, now or once before for the same service (`UnknownPriceRule`).
        #expect(dialog.contains(".disabled(!UnknownPriceRule.canConfirm(estimate, service: service, acceptedForService: presenter.unknownPrice.isAccepted(service),"))
        #expect(!dialog.contains("skipForSession") && !dialog.contains("dontAskAgain"), "\"Fråga inte igen i den här sessionen\" is gone")
        let bar = try HitTargetTests.source("Generation/PromptBarModel.swift")
        // The length that will be asked for: one the model takes (`VideoModel.length(for:)`).
        #expect(bar.contains(".video(videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height"))
        #expect(bar.contains("var askedLength: Double { videoModel?.length(for: videoDuration) ?? videoDuration }"))
    }
}
