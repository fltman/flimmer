import Foundation
import Testing
@testable import SparkKit

// The series' rule for an unknown price (the series' shared rules), without a window
// and without a network: once per service, kept, taken back in the settings; the line shown
// every time; an agent carries `allowUnknownPrice` itself, every time.

@Suite @MainActor struct UnknownPriceConsentTests {
    private static func defaults() -> UserDefaults {
        let name = "flimmer.test.unknownPrice.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func theTickIsMadeOncePerServiceAndIsKept() {
        let d = Self.defaults()
        let consent = UnknownPriceConsent(defaults: d)
        let fal = PaidService.provider(.fal), glimmer = PaidService.sibling(.glimmer)
        #expect(!consent.isAccepted(fal) && !consent.isAccepted(glimmer) && !consent.isAccepted(nil))
        consent.accept(fal)
        // One service's yes is not another's.
        #expect(consent.isAccepted(fal) && !consent.isAccepted(glimmer) && !consent.isAccepted(.provider(.openai)))
        // Kept: another object over the same defaults (the app after a restart) has it.
        #expect(UnknownPriceConsent(defaults: d).isAccepted(fal))
        #expect(d.stringArray(forKey: UnknownPriceConsent.defaultsKey) == ["provider.fal"])
        consent.accept(fal)
        #expect(consent.accepted == ["provider.fal"], "accepted twice is stored once")
    }

    @Test func itCanBeTakenBackAndThenTheBoxIsAskedForAgain() {
        let d = Self.defaults()
        let consent = UnknownPriceConsent(defaults: d)
        let fal = PaidService.provider(.fal)
        consent.accept(fal); consent.accept(.sibling(.glimmer))
        #expect(consent.services.map(\.displayName) == ["fal.ai", "Glimmer"])
        consent.revoke(fal)
        #expect(!consent.isAccepted(fal) && consent.isAccepted(.sibling(.glimmer)))
        #expect(!UnknownPriceConsent(defaults: d).isAccepted(fal))
        let dialog = UnknownPriceRule.dialog(.unknown, service: fal, acceptedForService: consent.isAccepted(fal))
        #expect(dialog.showsAcceptanceBox && !dialog.showsAcceptedNote)
        #expect(!UnknownPriceRule.canConfirm(.unknown, service: fal, acceptedForService: consent.isAccepted(fal), tickedNow: false))
    }

    @Test func theLineAboutTheUnknownPriceIsShownEveryTimeAlsoWhenTheTickIsAlreadyMade() {
        let fal = PaidService.provider(.fal)
        let first = UnknownPriceRule.dialog(.unknown, service: fal, acceptedForService: false)
        #expect(first == .init(showsUnknownLine: true, showsAcceptanceBox: true, showsAcceptedNote: false))
        let later = UnknownPriceRule.dialog(.unknown, service: fal, acceptedForService: true)
        #expect(later == .init(showsUnknownLine: true, showsAcceptanceBox: false, showsAcceptedNote: true))
        // A known price, and a price still being read: neither the line nor the box.
        for estimate in [CostEstimate.usd(0.4), .free, nil] {
            #expect(UnknownPriceRule.dialog(estimate, service: fal, acceptedForService: true)
                    == .init(showsUnknownLine: false, showsAcceptanceBox: false, showsAcceptedNote: false))
        }
        // The summary line itself is the unknown text whenever the estimate is unknown.
        #expect(PaidPriceText.summary(.unknown) == PaidPriceText.unknown)
        // And the question is asked every time: an unknown price is never run without the dialog.
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: false) == .confirm)
        #expect(PaidActionPolicy.decide(.siblingOperation, origin: .user, priceKnown: false) == .confirm)
        // A text request with the tick made for its service runs: the line is by the send button
        // and in the tool's pane instead (`TextPriceLine`); without the tick it is the dialog.
        let told = TextRequestGate(service: fal, noticeShown: true, unknownPriceAccepted: true)
        #expect(PaidActionPolicy.decide(.copilotMessage, origin: .user, priceKnown: false, text: told) == .run)
        let untold = TextRequestGate(service: fal, noticeShown: true, unknownPriceAccepted: false)
        #expect(PaidActionPolicy.decide(.copilotMessage, origin: .user, priceKnown: false, text: untold) == .confirm)
    }

    @Test func confirmingNeedsTheTickNowOrOnceBeforeForTheSameService() {
        let fal = PaidService.provider(.fal)
        #expect(!UnknownPriceRule.canConfirm(nil, service: fal, acceptedForService: true, tickedNow: true), "never while the price is read")
        #expect(UnknownPriceRule.canConfirm(.usd(1), service: fal, acceptedForService: false, tickedNow: false))
        #expect(!UnknownPriceRule.canConfirm(.unknown, service: fal, acceptedForService: false, tickedNow: false))
        #expect(UnknownPriceRule.canConfirm(.unknown, service: fal, acceptedForService: false, tickedNow: true))
        #expect(UnknownPriceRule.canConfirm(.unknown, service: fal, acceptedForService: true, tickedNow: false))
        // An action whose service the app cannot name: the tick every time, and nothing is remembered.
        #expect(!UnknownPriceRule.canConfirm(.unknown, service: nil, acceptedForService: true, tickedNow: false))
        #expect(UnknownPriceRule.dialog(.unknown, service: nil, acceptedForService: true).showsAcceptanceBox)
        #expect(UnknownPriceRule.serviceToRemember(.unknown, service: nil, tickedNow: true) == nil)
        // What is kept on confirm: the service, only when the box was ticked for an unknown price.
        #expect(UnknownPriceRule.serviceToRemember(.unknown, service: fal, tickedNow: true) == fal)
        #expect(UnknownPriceRule.serviceToRemember(.unknown, service: fal, tickedNow: false) == nil)
        #expect(UnknownPriceRule.serviceToRemember(.usd(1), service: fal, tickedNow: true) == nil)
    }

    @Test func aPaidActionsServiceIsItsProviderItsSiblingOrTheServer() {
        #expect(PaidAction.upscale(scale: 2, workspaceId: "w").service == .provider(.fal))
        #expect(PaidAction.voices(title: "t", detail: "d", characters: 10).service == .provider(.elevenlabs))
        #expect(PaidAction.siblingOperation(.glimmer, operations: ["generate_layer"], price: .unknown).service == .sibling(.glimmer))
        #expect(PaidAction.generationWithoutPrice(modelName: "X", modelId: "fal-ai/x", modelProvider: "fal", isVideo: false, workspaceId: "w").service == .provider(.fal))
        #expect(PaidAction.generationWithoutPrice(modelName: "X", modelId: "my-model", modelProvider: "custom", isVideo: false, workspaceId: "w").service
                == PaidService(id: "provider.custom"))
        #expect(PaidService.catalogProvider("fal-ai") == .provider(.fal))
        #expect(PaidService.server.displayName == L("paid.service.server"))
    }

    // MARK: An agent

    @Test func anAgentsAllowPaidDoesNotMeanWhateverItCosts() throws {
        // Known price: nothing more is needed.
        #expect(UnknownPriceRule.agentRefusal(operation: "generate.queue", priceKnown: true, allowUnknownPrice: false, what: "m") == nil)
        // Unknown price: 422 `unprocessable`, reason `unknown_price`, unless the request itself says so.
        let refusal = try #require(UnknownPriceRule.agentRefusal(operation: "generate.queue", priceKnown: false, allowUnknownPrice: false, what: "the model x"))
        #expect(refusal.status == 422 && refusal.code == .unprocessable && refusal.reason == "unknown_price")
        #expect(refusal.message.contains("allowUnknownPrice") && refusal.message.contains("Nothing was sent"))
        #expect(refusal.json["error"]?["reason"] == "unknown_price" && refusal.json["error"]?["code"] == "unprocessable")
        #expect(UnknownPriceRule.agentRefusal(operation: "generate.queue", priceKnown: false, allowUnknownPrice: true, what: "m") == nil)
    }

    // MARK: A sibling

    @Test func allowUnknownPriceGoesToASiblingOnlyAfterTheUsersYesForThatSibling() {
        #expect(UnknownPriceRule.sibling(needed: false, allowPaid: true, acceptedForSibling: false) == .send(allowUnknownPrice: false))
        #expect(UnknownPriceRule.sibling(needed: false, allowPaid: true, acceptedForSibling: true) == .send(allowUnknownPrice: false), "never sent when no price is unknown")
        #expect(UnknownPriceRule.sibling(needed: true, allowPaid: true, acceptedForSibling: false) == .refuse)
        #expect(UnknownPriceRule.sibling(needed: true, allowPaid: false, acceptedForSibling: true) == .refuse)
        #expect(UnknownPriceRule.sibling(needed: true, allowPaid: true, acceptedForSibling: true) == .send(allowUnknownPrice: true))
    }

    // MARK: The agent API's dispatcher (a fake `perform` that prices nothing)

    private actor Seen {
        var params: [[String: JSONValue]] = []
        func add(_ p: [String: JSONValue]) { params.append(p) }
    }

    /// The dispatcher with the app's side played by the rule itself, for a model without a price.
    private static func api(_ seen: Seen) -> AgentAPI {
        AgentAPI(port: 9002) { op, params in
            await seen.add(params)
            if op.paid, let refusal = UnknownPriceRule.agentRefusal(operation: op.name, priceKnown: false,
                                                                    allowUnknownPrice: params[AgentAPI.allowUnknownPrice] == .bool(true), what: "the model x") {
                throw refusal
            }
            return .object(["ok": true])
        }
    }

    private static func post(_ path: String, _ body: String) -> AgentHTTPRequest {
        AgentHTTPRequest(method: "POST", target: path, path: path, query: [:],
                         headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1"], body: Data(body.utf8))
    }

    private static func json(_ response: AgentHTTPResponse) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: response.body) }

    @Test func aPaidRequestWithoutAKnownPriceIs422UnknownPriceUnlessItSaysAllowUnknownPriceItself() async throws {
        let seen = Seen()
        let api = Self.api(seen)
        let refused = await api.handle(Self.post("/api/v1/generate", #"{"prompt":"a harbour","allowPaid":true}"#))
        #expect(refused.status == 422)
        #expect(try Self.json(refused)["error"]?["code"] == "unprocessable")
        #expect(try Self.json(refused)["error"]?["reason"] == "unknown_price")
        // Only the boolean true is a yes.
        for value in [#""true""#, "1", "false"] {
            let r = await api.handle(Self.post("/api/v1/generate", #"{"prompt":"a","allowPaid":true,"allowUnknownPrice":\#(value)}"#))
            #expect(r.status == 422 || r.status == 400, "allowUnknownPrice \(value): \(r.status)")
        }
        let ok = await api.handle(Self.post("/api/v1/generate", #"{"prompt":"a harbour","allowPaid":true,"allowUnknownPrice":true}"#))
        #expect(ok.status == 202)
        // Every time: the request after an accepted one is refused again. Nothing is remembered.
        let again = await api.handle(Self.post("/api/v1/generate", #"{"prompt":"a harbour","allowPaid":true}"#))
        #expect(again.status == 422)
        #expect(try Self.json(again)["error"]?["reason"] == "unknown_price")
        // `allowUnknownPrice` without `allowPaid` is still not paid for.
        let unpaid = await api.handle(Self.post("/api/v1/generate", #"{"prompt":"a","allowUnknownPrice":true}"#))
        #expect(unpaid.status == 402)
    }

    @Test func inABatchTheFieldIsSaidAtTheTopAndReachesOnlyThePaidStep() async throws {
        let seen = Seen()
        let api = Self.api(seen)
        let steps = #""steps":[{"op":"status.get"},{"op":"generate.queue","params":{"prompt":"a harbour"}}]"#
        let refused = await api.handle(Self.post("/api/v1/batch", "{\(steps),\"allowPaid\":true}"))
        #expect(refused.status == 422)
        let failure = try Self.json(refused)
        #expect(failure["error"]?["code"] == "step_failed" && failure["error"]?["step"] == 1)
        #expect(failure["failed"]?["error"]?["reason"] == "unknown_price" && failure["failed"]?["status"] == 422)
        let ok = await api.handle(Self.post("/api/v1/batch", "{\(steps),\"allowPaid\":true,\"allowUnknownPrice\":true}"))
        #expect(ok.status == 200)
        let last = await seen.params.suffix(2)
        #expect(last.first?[AgentAPI.allowUnknownPrice] == nil, "status.get does not get the field")
        #expect(last.last?[AgentAPI.allowUnknownPrice] == .bool(true) && last.last?["allowPaid"] == .bool(true))
        // In a step it is refused before anything runs, like `allowPaid`.
        let before = await seen.params.count
        let inStep = #"{"steps":[{"op":"generate.queue","params":{"prompt":"a","allowUnknownPrice":true}}],"allowPaid":true}"#
        let r = await api.handle(Self.post("/api/v1/batch", inStep))
        #expect(r.status == 400)
        #expect(try (Self.json(r)["error"]?["message"]?.stringValue ?? "").contains("top of the batch"))
        #expect(await seen.params.count == before)
    }

    @Test func paidOperationsInTheListCarryPriceAndPriceKnownAndTheOthersDoNot() throws {
        let paid = AgentOperations.all.filter(\.paid)
        #expect(paid.map(\.name) == ["generate.queue"])
        for op in AgentOperations.all {
            let json = op.json
            if op.paid {
                #expect(json["price"] == .null && json["priceKnown"] == .bool(false), "\(op.name)")
                // And it takes the field, in a closed schema.
                #expect(op.param(AgentAPI.allowUnknownPrice)?.kind == .boolean, "\(op.name)")
                #expect(json["params"]?["properties"]?[AgentAPI.allowUnknownPrice] != nil && json["params"]?["additionalProperties"] == .bool(false))
            } else {
                #expect(json["price"] == nil && json["priceKnown"] == nil, "\(op.name)")
            }
        }
        #expect(AgentOperations.all.first { $0.name == "batch.run" }?.param(AgentAPI.allowUnknownPrice) != nil)
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", operations: AgentOperations.all)
        #expect(guide.contains("`unknown_price`") && guide.contains("\"allowUnknownPrice\": true"))
    }

    // MARK: The app's sources (it has no unit-test target)

    @Test @concurrent nonisolated func theDialogGoesByTheRuleAndAnAgentNeverByTheUsersTick() async throws {
        let dialog = try HitTargetTests.source("Support/PaidActionConfirmation.swift")
        #expect(dialog.contains("UnknownPriceRule.dialog(estimate, service: service, acceptedForService: presenter.unknownPrice.isAccepted(service))"))
        #expect(dialog.contains("UnknownPriceRule.canConfirm(estimate, service: service"))
        #expect(dialog.contains("UnknownPriceRule.serviceToRemember(estimate, service: service, tickedNow: acceptedUnknown)"))
        // The line is the summary, shown whatever the box's state; the yes is stored before the action runs.
        #expect(dialog.contains("Text(PaidPriceText.summary(estimate))"))
        let confirm = try HitTargetTests.part(of: dialog, from: "func confirm(rememberUnknownPriceFor service: PaidService?", to: "func cancel()")
        let accept = try #require(confirm.range(of: "unknownPrice.accept(service)")), run = try #require(confirm.range(of: "pending.run()"))
        #expect(accept.lowerBound < run.lowerBound)
        // The agent's generation: refused by the rule before the prompt bar sends, from the
        // request's own field. The user's stored yes is never read on that path.
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        let generate = try HitTargetTests.part(of: agent, from: "private func generate(_ params: [String: JSONValue]) async throws -> JSONValue {", to: "private static func iso(")
        let refusal = try #require(generate.range(of: "quote.refusal(allowUnknownPrice:")), submit = try #require(generate.range(of: "bar.submit("))
        #expect(refusal.lowerBound < submit.lowerBound)
        // (The quote is the rule itself, shared with the batch's check before any step runs.)
        let quote = try HitTargetTests.part(of: agent, from: "struct GenerationQuote {", to: "var answerFields: [String: JSONValue] {")
        #expect(quote.contains("UnknownPriceRule.agentRefusal(operation: \"generate.queue\", priceKnown: unit != nil, allowUnknownPrice: allowUnknownPrice,"))
        #expect(generate.contains("params[AgentAPI.allowUnknownPrice] == .bool(true)"))
        #expect(!agent.contains("UnknownPriceConsent") && !agent.contains("unknownPriceAccepted"), "an agent's call must not use the user's tick")
        // The Copilot's sibling calls: the accepted siblings are read only for a confirmed paid run.
        let copilot = try HitTargetTests.source("Creative/CopilotPanel.swift")
        #expect(copilot.contains("unknownPriceAccepted: allowPaid ? SiblingAssistant.unknownPriceAccepted() : []"))
        // And the settings list them, with a way back.
        let settings = try HitTargetTests.source("Settings/AISettingsPane.swift")
        #expect(settings.contains("UnknownPriceSection()") && settings.contains("consent.revoke(service)"))
        #expect(try HitTargetTests.source("Settings/AppSettingsView.swift").contains("AISettingsPane()"))
    }
}
