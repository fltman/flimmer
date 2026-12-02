import Foundation
import Testing
@testable import SparkKit

/// The prompt bar's send button sent a paid generation at once,
/// without the dialog, whenever the price was known; the canvas quick action asked every time.
/// Decided 2026-11-19: nothing paid is charged without a question in the window, also when the
/// price is known. The send button now asks with the same dialog as the quick action, with the
/// price the button shows, how it was worked out, the provider's rule and where it is from.
@Suite(.swedish) struct PromptBarPaidConfirmationTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func text(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    /// FLUX Kontext Pro as the register states it (read 2026-11-19): per image, on fal's page.
    static let kontextPage = "https://fal.ai/models/fal-ai/flux-pro/kontext"
    static let kontextRule = "Fixed $0.04 cost per image edit"
    static var kontext: ImageModel {
        var price = ListedPrice(amount: 0.04, per: "image", source: kontextPage, asOf: "2026-11-19")
        price.rule = kontextRule
        return ImageModel(id: "fal-ai/flux-pro/kontext", name: "FLUX Kontext Pro", provider: "fal", dimensions: [], price: price)
    }

    /// The fault itself: the user pressed send on a model with a known price, and it ran.
    @MainActor @Test func aKnownPriceOnTheSendButtonIsNoConfirmation() {
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: true) == .confirm)
        // Nothing the user has been told or ticked for text skips it either.
        let told = TextRequestGate(service: .provider(.fal), noticeShown: true, unknownPriceAccepted: true)
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: true, text: told) == .confirm)
    }

    /// The kinds whose answer is only text (the owner's decision of 2026-11-25), written out here and not read
    /// from `isTextRequest`: a kind moved to text by mistake fails this test.
    static let textKinds: Set<PaidActionKind> = [.copilotMessage, .scriptChatMessage, .rewriteChatMessage, .rewrite, .sceneOrder, .analysis]

    /// Every paid action the user starts asks first, known price or not, unless it is a text
    /// request: that shows the notice for its service the first time (again when pictures go
    /// for the first time), then runs at a known price, and at an unknown price only with the
    /// tick for its service. Nothing else gets past the dialog: "Fråga inte igen i den här
    /// sessionen" is gone.
    @Test func noPaidActionOfTheUserRunsWithoutAQuestion() {
        let service = PaidService.provider(.openrouter)
        // Every combination of what can be known about a request.
        let gates: [TextRequestGate?] = [nil] + [true, false].flatMap { shown in [true, false].flatMap { ticked in
            [nil, TextRequestPictures.selected].map { TextRequestGate(service: service, pictures: $0, noticeShown: shown, unknownPriceAccepted: ticked) }
        } }
        for kind in PaidActionKind.allCases {
            #expect(kind.isTextRequest == Self.textKinds.contains(kind), "\(kind) is \(kind.isTextRequest ? "" : "not ")counted as text")
            if !Self.textKinds.contains(kind) {
                // Not text: the dialog, every time, at a known and at an unknown price, whatever was shown or ticked.
                for gate in gates {
                    for known in [true, false] {
                        #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: known, text: gate) == .confirm,
                                "\(kind) ran without a question (priceKnown \(known), \(String(describing: gate)))")
                    }
                }
                continue
            }
            // Text, before the notice: the notice for the service, with what is sent.
            for known in [true, false] {
                #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: known,
                                                text: TextRequestGate(service: service, noticeShown: false, unknownPriceAccepted: true)) == .notice(service, sendsImages: nil))
                #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: known,
                                                text: TextRequestGate(service: service, pictures: .moodBoard, noticeShown: false, unknownPriceAccepted: false))
                        == .notice(service, sendsImages: .moodBoard))
            }
            // After the notice, at a known price: runs.
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: true,
                                            text: TextRequestGate(service: service, noticeShown: true, unknownPriceAccepted: false)) == .run)
            // At an unknown price: only with the tick for the service.
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: false,
                                            text: TextRequestGate(service: service, noticeShown: true, unknownPriceAccepted: false)) == .confirm)
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: false,
                                            text: TextRequestGate(service: service, noticeShown: true, unknownPriceAccepted: true)) == .run)
            // A model on a local model server (Ollama): nothing billed, no notice.
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: false,
                                            text: TextRequestGate(service: nil, noticeShown: false, unknownPriceAccepted: false)) == .run)
            // Nothing known about it: asked about like anything else.
            #expect(PaidActionPolicy.decide(kind, origin: .user, priceKnown: true) == .confirm)
        }
        // An agent is not shown a dialog it cannot answer: `allowPaid` decides, as before.
        #expect(PaidActionPolicy.decide(.generation, origin: .agent(allowPaid: true), priceKnown: true) == .run)
        if case .refuse = PaidActionPolicy.decide(.generation, origin: .agent(allowPaid: false), priceKnown: true) {} else {
            Issue.record("an agent without allowPaid must be refused")
        }
        if case .refuse = PaidActionPolicy.decide(.copilotMessage, origin: .agent(allowPaid: false), priceKnown: true,
                                                  text: TextRequestGate(service: service, noticeShown: true, unknownPriceAccepted: true)) {} else {
            Issue.record("an agent without allowPaid must be refused, also for text the user has been told about")
        }
    }

    /// The dialog of the send button: the price the button shows for exactly what is sent, how
    /// it was worked out, the provider's rule and where it is from, as the quick action's does.
    @Test func theSendButtonsDialogShowsThePriceTheButtonShows() throws {
        let model = Self.kontext
        let action = PaidAction.imageGeneration(model: model, count: 2, width: 1024, height: 1024, references: 0, workspaceId: "ws")
        #expect(action.kind == .generation)
        #expect(action.title == L("paid.generation.title.image", "FLUX Kontext Pro"))
        #expect(action.detail == L("paid.generation.detail.known", "FLUX Kontext Pro"))
        #expect(action.verb == PaidPriceText.generate)
        #expect(action.workspaceId == "ws" && action.modelId == model.id && action.modelProvider == "fal")
        #expect(action.needs == .model(model.id, catalogProvider: "fal"))
        // The same estimate as the button's, and known without the workspace's price book.
        #expect(!action.price.needsPriceBook)
        let estimate = try #require(action.price.estimate(book: nil))
        #expect(estimate == CostEstimate.shownImage(model, count: 2, width: 1024, height: 1024, references: 0))
        #expect(estimate == .usd(0.08))
        let amount = CostEstimate.format(0.08, locale: Localization.locale)
        #expect(amount.contains("0,08") && amount.hasPrefix("$"))
        #expect(PaidPriceText.button(estimate, verb: action.verb) == L("paid.button.about", PaidPriceText.generate, amount))
        // The lines under the price.
        let origin = try #require(action.price.origin(book: nil))
        #expect(origin.source == Self.kontextPage && origin.isSourced)
        #expect(PaidPriceText.origin(origin).contains("fal.ai/models/fal-ai/flux-pro/kontext"))
        let reckoned = try #require(action.price.reckoning(book: nil))
        #expect(reckoned.rule == Self.kontextRule)
        #expect(reckoned.usd == 0.08)
        #expect(PaidPriceText.calculation(reckoned).contains("2"))
    }

    @Test func aVideoWithAKnownPriceAsksWithItsLengthAndSound() throws {
        var price = ListedPrice(amount: 0.1, per: "second", source: "https://fal.ai/models/fal-ai/kling-video", asOf: "2026-11-19")
        price.rule = "$0.10 per second"
        let clip = VideoModel(id: "fal-ai/kling-video", name: "Kling", provider: "fal", costPerGeneration: nil, dimensions: [], price: price)
        let action = PaidAction.videoGeneration(model: clip, seconds: 5, width: 1280, height: 720, audio: nil, workspaceId: "ws")
        #expect(action.kind == .generation)
        #expect(action.title == L("paid.generation.title.video", "Kling"))
        let estimate = try #require(action.price.estimate(book: nil))
        #expect(estimate == CostEstimate.shownVideo(clip, seconds: 5, width: 1280, height: 720, audio: nil))
        #expect(estimate == .usd(0.5))
        #expect(action.price.reckoning(book: nil)?.rule == "$0.10 per second")
        #expect(action.price.origin(book: nil)?.source == "https://fal.ai/models/fal-ai/kling-video")
    }

    /// An unknown price is asked about as before: the dialog says so, and why.
    @Test func anUnknownPriceStillSaysSo() {
        let none = ImageModel(id: "x/none", name: "No price", provider: "fal", dimensions: [])
        let unknown = PaidAction.imageGeneration(model: none, count: 1, width: 1024, height: 1024, references: 0, workspaceId: "ws")
        #expect(unknown.kind == .generation && unknown.price.estimate(book: nil) == .unknown)
        #expect(unknown.detail == L("paid.generation.detail", "No price"))
        // The server's fixed table without a date: a price, but the window counts it as unknown.
        var table = ImageModel(id: "x/table", name: "Table", provider: "fal", costPerImage: 0.04, dimensions: [])
        table.priceSource = "table"
        let unsourced = PaidAction.imageGeneration(model: table, count: 1, width: 1024, height: 1024, references: 0, workspaceId: "ws")
        #expect(unsourced.price.estimate(book: nil) == .unknown)
        #expect(unsourced.detail == L("paid.generation.detail.unsourced", "Table"))
        let video = PaidAction.videoGeneration(model: nil, seconds: 5, width: nil, height: nil, audio: nil, workspaceId: "ws")
        #expect(video.price.estimate(book: nil) == .unknown)
        #expect(video.title == L("paid.generation.title.video", L("paid.generation.selectedModel")))
    }

    /// Nano Banana's price is for its page's endpoint, which takes no reference pictures (block
    /// mediacred). With a selected canvas picture going along as a reference its price is
    /// unknown, and the dialog says it is known without reference pictures and not with them,
    /// not that the server has no price; without the reference it is the known price. A model
    /// with no price at all keeps the old line, also with a reference.
    @Test func aPriceOnlyWithoutReferencesSaysSoWhenOneGoesAlong() {
        var price = ListedPrice(amount: 0.0398, per: "image", source: "https://fal.ai/models/fal-ai/nano-banana", asOf: "2026-11-19")
        price.referencePictures = false
        let banana = ImageModel(id: "fal-ai/nano-banana", name: "Nano Banana", provider: "fal", dimensions: [], price: price)
        let withReference = PaidAction.imageGeneration(model: banana, count: 1, width: 1024, height: 1024, references: 1, workspaceId: "ws")
        #expect(withReference.price.estimate(book: nil) == .unknown)
        #expect(withReference.detail == L("paid.generation.detail.onlyWithoutReferences", "Nano Banana"))
        #expect(withReference.detail.hasPrefix("Flimmer känner priset för Nano Banana utan referensbilder, men inte när referensbilder går med"))
        #expect(!withReference.detail.contains("Servern har inget pris"))
        let without = PaidAction.imageGeneration(model: banana, count: 1, width: 1024, height: 1024, references: 0, workspaceId: "ws")
        #expect(without.price.estimate(book: nil) == .usd(0.0398))
        #expect(without.detail == L("paid.generation.detail.known", "Nano Banana"))
        let none = ImageModel(id: "x/none", name: "No price", provider: "fal", dimensions: [])
        let noPrice = PaidAction.imageGeneration(model: none, count: 1, width: 1024, height: 1024, references: 1, workspaceId: "ws")
        #expect(noPrice.price.estimate(book: nil) == .unknown)
        #expect(noPrice.detail == L("paid.generation.detail", "No price"))
        #expect(noPrice.detail.hasPrefix("Servern har inget pris för No price."))
    }

    /// Read in the app's source: pressing send always goes through the paid question, and the
    /// old "the button is the confirmation" path is gone.
    @Test func theSendButtonAlwaysAsks() throws {
        let session = try Self.text("App/Sources/Projects/ProjectSession.swift")
        let start = try #require(session.range(of: "func submitPrompt()"))
        let end = try #require(session.range(of: "func runWorkflow(", range: start.upperBound..<session.endIndex))
        let body = String(session[start.upperBound..<end.lowerBound])
        #expect(body.contains("paid.ask(prompt.paidAction(workspaceId: project.workspaceId), run: send)"))
        #expect(!body.contains("shownCostEstimate"), "the send path must not decide by the price whether to ask")
        // `send` is reached only from the question.
        #expect(body.components(separatedBy: "send()").count == 1)
        let bar = try Self.text("App/Sources/Generation/PromptBarModel.swift")
        #expect(bar.contains(".imageGeneration(model: imageModel, count: numImages, width: dimension?.width, height: dimension?.height,"))
        #expect(bar.contains(".videoGeneration(model: videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height,"))
        let dialog = try Self.text("App/Sources/Support/PaidActionConfirmation.swift")
        #expect(!dialog.contains("pressing it is the confirmation"))
    }
}
