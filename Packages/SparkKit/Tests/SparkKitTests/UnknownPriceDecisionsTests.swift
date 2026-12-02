import Foundation
import Testing
@testable import SparkKit

/// The decisions of 2026-11-17 about an unknown price (the series' shared rules):
/// (a) a batch with a paid step of unknown price is refused WHOLE, before its first step;
/// (b) a price is `{"amount", "currency", "per", "source", "asOf"}` with `priceKnown: true`, or
///     `null` with `priceKnown: false`, and a number without a currency is never a price;
/// (c) an unknown price always gives the dialog (`UnknownPriceTests.anUnknownPriceIsNeverRunWithoutTheTick`);
/// (d) in the window, a price without a real source and a date is unknown.
@Suite struct UnknownPriceDecisionsTests {
    // MARK: (a) A batch is refused before it starts

    private actor Ran {
        var operations: [String] = []
        func add(_ name: String) { operations.append(name) }
    }

    /// The dispatcher with the app's two sides: `preflight` knows no price for the model
    /// "unpriced", and `perform` records what really ran.
    private static func api(_ ran: Ran) -> AgentAPI {
        AgentAPI(port: 9002, perform: { op, _ in
            await ran.add(op.name)
            return .object(["ok": true])
        }, preflight: { op, params in
            guard op.name == "generate.queue", params["model"]?.stringValue == "unpriced" else { return nil }
            var refusal = UnknownPriceRule.agentRefusal(operation: op.name, priceKnown: false,
                                                        allowUnknownPrice: params[AgentAPI.allowUnknownPrice] == .bool(true), what: "the model unpriced")
            refusal?.extra["model"] = "unpriced"
            return refusal
        })
    }

    private static func post(_ path: String, _ body: String) -> AgentHTTPRequest {
        AgentHTTPRequest(method: "POST", target: path, path: path, query: [:],
                         headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1"], body: Data(body.utf8))
    }

    private static func json(_ response: AgentHTTPResponse) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: response.body) }

    @Test func aBatchWithAStepOfUnknownPriceIsRefusedWholeBeforeItsFirstStep() async throws {
        let ran = Ran()
        let api = Self.api(ran)
        // Two free steps that change things, then the paid step without a known price, LAST.
        let steps = #""steps":[{"op":"mode.set","params":{"mode":"canvas"}},{"op":"canvas.addNote","params":{"text":"a","x":0,"y":0}},{"op":"generate.queue","params":{"prompt":"a harbour","model":"unpriced"}}]"#
        let refused = await api.handle(Self.post("/api/v1/batch", "{\(steps),\"allowPaid\":true}"))
        #expect(refused.status == 422)
        let body = try Self.json(refused)
        // The error found before running: `unprocessable` with the reason, never `step_failed`.
        #expect(body["error"]?["code"] == "unprocessable")
        #expect(body["error"]?["reason"] == "unknown_price")
        #expect(body["error"]?["step"] == 2)
        #expect(body["completed"] == .array([]))
        #expect(body["model"] == "unpriced")
        let message = body["error"]?["message"]?.stringValue ?? ""
        #expect(message.contains("Nothing was run"))
        // NOT ONE step ran: not the two free ones before it either.
        #expect(await ran.operations.isEmpty)

        // With the batch's own yes the same batch runs, all of it, in order.
        let ok = await api.handle(Self.post("/api/v1/batch", "{\(steps),\"allowPaid\":true,\"allowUnknownPrice\":true}"))
        #expect(ok.status == 200)
        #expect(await ran.operations == ["mode.set", "canvas.addNote", "generate.queue"])
    }

    @Test func aBatchWhosePaidStepsAllHaveAPriceIsNotHeldUp() async throws {
        let ran = Ran()
        let api = Self.api(ran)
        let steps = #""steps":[{"op":"mode.set","params":{"mode":"canvas"}},{"op":"generate.queue","params":{"prompt":"a","model":"priced"}}]"#
        let ok = await api.handle(Self.post("/api/v1/batch", "{\(steps),\"allowPaid\":true}"))
        #expect(ok.status == 200)
        #expect(await ran.operations == ["mode.set", "generate.queue"])
    }

    @Test func thePricesAreAskedOnlyOnceEveryStepIsWellFormedAndPaidFor() async throws {
        let ran = Ran()
        let api = Self.api(ran)
        // No `allowPaid`: 402 comes first, as before; a malformed step: 400, as before.
        let unpaid = await api.handle(Self.post("/api/v1/batch", #"{"steps":[{"op":"generate.queue","params":{"prompt":"a","model":"unpriced"}}]}"#))
        #expect(unpaid.status == 402)
        let malformed = await api.handle(Self.post("/api/v1/batch", #"{"steps":[{"op":"generate.queue","params":{"prompt":"a","model":"unpriced"}},{"op":"no.such"}],"allowPaid":true}"#))
        #expect(malformed.status == 400)
        #expect(await ran.operations.isEmpty)
    }

    @Test @concurrent nonisolated func theAppAnswersTheBatchBeforeAnyStepWithTheSameRuleAsTheStepItself() async throws {
        let source = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(source.contains("preflight: { operation, params in await AgentController.shared.preflight(operation, params) }"))
        let preflight = try HitTargetTests.part(of: source, from: "func preflight(_ operation: AgentOperation", to: "private static func iso(")
        // It reads, and sets nothing on the prompt bar.
        #expect(preflight.contains("GenerationQuote(bar: session.prompt, model: params[\"model\"]?.stringValue, audio: params[\"generateAudio\"]?.boolValue)"))
        #expect(!preflight.contains("bar.prompt =") && !preflight.contains(".imageModelID =") && !preflight.contains(".mode ="))
        // One rule for both: the step itself asks the same quote.
        let generate = try HitTargetTests.part(of: source, from: "private func generate(_ params:", to: "func preflight(_ operation: AgentOperation")
        #expect(generate.contains("quote.refusal(allowUnknownPrice: params[AgentAPI.allowUnknownPrice] == .bool(true))"))
        #expect(generate.contains("answer.merge(quote.answerFields)"))
    }

    // MARK: (b) The price's shape

    @Test func aKnownPriceIsAnObjectWithItsCurrencyAndAnUnknownOneIsNull() {
        let known = AgentPrice(amount: 0.04, per: "image", origin: PriceOrigin(source: "fal", fetchedAt: "2026-11-17T03:00:00.000Z"))
        #expect(known.json == .object(["amount": 0.04, "currency": "USD", "per": "image", "source": "fal", "asOf": "2026-11-17"]))
        #expect(AgentPrice.fields(known) == ["price": known.json, "priceKnown": true])
        #expect(AgentPrice.fields(nil) == ["price": .null, "priceKnown": false])
        // The table as it is in the API: stated as it is, source "table" and no date.
        let table = AgentPrice(amount: 0.025, per: "image", origin: PriceOrigin(source: "table"))
        #expect(table.json["source"] == "table" && table.json["asOf"] == .null && table.json["currency"] == "USD")
        // Every field is always there.
        #expect(AgentPrice(amount: 1).json == .object(["amount": 1, "currency": "USD", "per": .null, "source": .null, "asOf": .null]))
    }

    @Test func aNumberWithoutACurrencyIsNeverReadAsAPrice() {
        #expect(AgentPrice(json: .number(0.5)) == nil)
        #expect(AgentPrice(json: .string("0.5")) == nil)
        #expect(AgentPrice(json: .null) == nil)
        #expect(AgentPrice(json: nil) == nil)
        #expect(AgentPrice(json: .object(["amount": 0.5])) == nil)
        #expect(AgentPrice(json: .object(["amount": 0.5, "currency": ""])) == nil)
        #expect(AgentPrice(json: .object(["amount": 0.5, "currency": .number(1)])) == nil)
        #expect(AgentPrice(json: .object(["currency": "USD"])) == nil)
        #expect(AgentPrice(json: .object(["amount": -0.5, "currency": "USD"])) == nil)
        let read = AgentPrice(json: .object(["amount": 0.5, "currency": "usd", "per": "request"]))
        #expect(read?.usdAmount == 0.5 && read?.currency == "USD" && read?.per == "request")
        // Another currency is a price, but never dollars.
        #expect(AgentPrice(json: .object(["amount": 5, "currency": "SEK"]))?.usdAmount == nil)
    }

    @Test func thePaidOperationsInFlimmersOwnListAreInTheSameShape() {
        for op in AgentOperations.all where op.paid {
            // No one price in the list (it depends on the model): the unknown form, never a bare number.
            #expect(op.json["price"] == .null && op.json["priceKnown"] == .bool(false), "\(op.name)")
        }
        let example = AgentOperations.all.first { $0.name == "generate.queue" }?.example.response ?? ""
        #expect(example.contains(#""price":{"amount":0.025,"currency":"USD","per":"image","source":"table","asOf":null},"priceKnown":true"#))
        #expect(!example.contains("priceSource") && !example.contains(#""price":0"#))
    }

    // MARK: (d) The window: no source and date, no price

    @Test func inTheWindowAPriceWithoutSourceAndDateIsUnknown() {
        func image(source: String?, asOf: String? = nil, fetchedAt: String? = nil, price: Double? = 0.04) -> ImageModel {
            var model = ImageModel(id: "m", name: "M", provider: "fal", costPerImage: price, dimensions: [])
            model.priceSource = source; model.priceAsOf = asOf; model.priceFetchedAt = fetchedAt
            return model
        }
        // The server's fixed table today: `priceSource: "table"`, `priceAsOf: null`.
        let table = image(source: "table")
        #expect(CostEstimate.image(table) == .usd(0.04), "the API states it as it is")
        #expect(CostEstimate.shownImage(table) == .unknown, "the window does not")
        // A server from before the fields says nothing about where a price is from.
        #expect(CostEstimate.shownImage(image(source: nil)) == .unknown)
        // A table price that claims to be free has no more of a source than one that does not.
        #expect(CostEstimate.shownImage(image(source: "table", price: 0)) == .unknown)
        // Known: a table row with its date, the operator's own entry, the provider's own list with its fetch date.
        #expect(CostEstimate.shownImage(image(source: "table", asOf: "2026-11-17"), count: 2) == .usd(0.08))
        #expect(CostEstimate.shownImage(image(source: "environment")) == .usd(0.04))
        #expect(CostEstimate.shownImage(image(source: "fal", fetchedAt: "2026-11-17T03:00:00.000Z")) == .usd(0.04))
        // A provider's list without a date is not dated either.
        #expect(CostEstimate.shownImage(image(source: "fal")) == .unknown)
        #expect(CostEstimate.shownImage(nil) == .unknown)

        var clip = VideoModel(id: "v", name: "V", provider: "fal", costPerGeneration: nil, dimensions: [])
        clip.costPerSecond = 0.07; clip.priceSource = "table"
        #expect(abs((CostEstimate.video(clip, seconds: 5).usd ?? 0) - 0.35) < 1e-9 && CostEstimate.shownVideo(clip, seconds: 5) == .unknown)
        clip.priceAsOf = "2026-11-17"
        #expect(abs((CostEstimate.shownVideo(clip, seconds: 5).usd ?? 0) - 0.35) < 1e-9)

        #expect(PriceOrigin(source: "table").isSourced == false)
        #expect(PriceOrigin(source: "table", asOf: "not a day").isSourced == false)
        #expect(PriceOrigin(source: "table", asOf: "2026-11-17").isSourced)
    }

    @Test func thePriceBookTheDialogAndTheMenusUseTreatsTheUndatedTableAsUnknown() {
        var table = ImageModel(id: "img", name: "I", provider: "fal", costPerImage: 0.04, dimensions: [])
        table.priceSource = "table"
        var clip = VideoModel(id: "vid", name: "V", provider: "fal", costPerGeneration: 0.5, dimensions: [])
        clip.priceSource = "table"
        let book = ModelPriceBook(catalog: ModelCatalog(models: [table], videoModels: [clip]))
        #expect(book.image(modelId: "img") == .unknown)
        #expect(book.video(modelId: "vid") == .unknown)
        #expect(book.providerModel("vid", seconds: 4) == .unknown && book.providerModel("img", seconds: nil) == .unknown)
        // So the paid dialog asks, in so many words, and the marks say "cost unknown".
        #expect(PaidPrice.images(modelId: "img", count: 6).estimate(book: book) == .unknown)
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: false) == .confirm)
    }

    @Test(.swedish) func theDialogSaysThatThePriceHasNoSourceRatherThanThatThereIsNone() {
        let plain = PaidAction.generationWithoutPrice(modelName: "Flux", modelId: "fal-ai/flux/dev", isVideo: false, workspaceId: "w")
        let unsourced = PaidAction.generationWithoutPrice(modelName: "Flux", modelId: "fal-ai/flux/dev", isVideo: false, workspaceId: "w", unsourced: true)
        #expect(plain.detail == L("paid.generation.detail", "Flux"))
        #expect(unsourced.detail == L("paid.generation.detail.unsourced", "Flux"))
        #expect(unsourced.detail.contains("varken källa eller datum"))
        #expect(unsourced.price.estimate(book: nil) == .unknown)
    }

    // The app has no unit-test target: these read its sources.
    @Test @concurrent nonisolated func thePromptBarShowsAndAsksWithTheWindowsPriceAndTheAgentWithTheServers() async throws {
        let model = try HitTargetTests.source("Generation/PromptBarModel.swift")
        // At the size asked for and with the reference pictures that go (a price per megapixel, a price for one endpoint).
        #expect(model.contains("case .image: .shownImage(imageModel, count: numImages, width: dimension?.width, height: dimension?.height, references: references(for: imageModel))"))
        // The send button's question: the window's price for what is sent, unknown or "without a source" said by
        // `PaidAction.imageGeneration`/`videoGeneration` (`PromptBarPaidConfirmationTests`).
        #expect(model.contains(".imageGeneration(model: imageModel, count: numImages, width: dimension?.width, height: dimension?.height,"))
        let bar = try HitTargetTests.source("Generation/PromptBar.swift")
        #expect(bar.contains("CostBadge(model.shownCostEstimate, icon: true, note: model.priceNote)"))
        #expect(bar.contains("model.shownCostEstimate.spokenLabel("))
        // The model menu's rows: the window's price of each model (`PromptBarModel.menuEstimate`).
        #expect(bar.contains("rowTitle(m.name, price: model.menuEstimate(m), unit:") && bar.contains("let row = model.menuEstimate(m)"))
        #expect(model.contains("return .shownImage(model, width: size?.width, height: size?.height, references: references(for: model))"))
        #expect(model.contains("return (.shown(.usd(perSecond), origin: model.priceOrigin), true)") && model.contains("return (.shownVideo(model, seconds: model.length(for: videoDuration), width: size?.width, height: size?.height, audio: audioAsked(for: model)), false)"))
        #expect(!bar.contains("model.costEstimate") && !bar.contains("CostEstimate.image(m)") && !bar.contains("CostEstimate.video(m)"))
        let session = try HitTargetTests.source("Projects/ProjectSession.swift")
        #expect(session.contains("paid.ask(prompt.paidAction(workspaceId: project.workspaceId), run: send)"))
        // The agent API states the price as the server has it.
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(agent.contains("estimate = .image(image, count: bar.numImages, width: size?.width, height: size?.height, references: references)")
                && agent.contains("estimate = .video(clip, seconds: seconds, width: size?.width, height: size?.height, audio: sound)"))
        #expect(!agent.contains("shownCostEstimate") && !agent.contains(".shownImage("))
    }

    #if DEBUG
    @Test func theDebugSampleHasADatedTablePriceAndAnUndatedOne() {
        let sample = DebugModelCatalog.sample
        func shown(_ id: String) -> CostEstimate { CostEstimate.shownImage(sample.models.first { $0.id == id }) }
        #expect(shown("debug/image-known-price") == .usd(0.04))
        #expect(shown("debug/image-table-undated") == .unknown)
        #expect(CostEstimate.image(sample.models.first { $0.id == "debug/image-table-undated" }) == .usd(0.04))
        #expect(shown("debug/image-unknown-price") == .unknown)
        #expect(shown("debug/image-listed-price") == .usd(0.03))
        let perSecond = sample.videoModels.first { $0.id == "debug/video-per-second" }
        #expect(abs((CostEstimate.shownVideo(perSecond, seconds: 5).usd ?? 0) - 0.35) < 1e-9)
    }
    #endif
}
