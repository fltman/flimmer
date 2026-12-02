import Foundation
import Testing
@testable import SparkKit

// A sibling's paid step without a known price (the series' shared rules): Glimmer
// and Jämmer refuse it with 422, reason `unknown_price`, unless the body has
// `"allowUnknownPrice": true`. Flimmer sends that field ONLY after the user has said yes to an
// unknown price for that sibling, and never otherwise.
//
// The sibling is the fake Jämmer of `SiblingTests` on a loopback port in this process. This is
// the one place where a test sends `"allowPaid": true`: to that fake, which calls nothing.

@Suite(.serialized) struct SiblingUnknownPriceTests {
    private let paid = [SiblingCall(id: "p", tool: "jammer_cloud_master")]

    @Test func theSiblingsListSaysWhetherThePriceIsKnown() throws {
        func op(_ json: String) throws -> SiblingOperation { try JSONDecoder().decode(SiblingOperation.self, from: Data(json.utf8)) }
        // Glimmer's shape: a paid operation with `price: null`, `priceKnown: false`.
        let glimmer = try op(#"{"name":"generate_layer","description":"","paid":true,"price":null,"priceKnown":false}"#)
        #expect(glimmer.priceKnown == false && glimmer.price == nil && glimmer.hasUnknownPrice)
        // A sibling from before the fields says nothing: nothing is known.
        #expect(try op(#"{"name":"cloud.master","description":"","paid":true}"#).hasUnknownPrice)
        // "Known" without a price is not a price.
        #expect(try op(#"{"name":"x","description":"","paid":true,"priceKnown":true}"#).hasUnknownPrice)
        // A price is an amount AND its currency (the series' shared rules).
        let known = try op(#"{"name":"x","description":"","paid":true,"price":{"amount":0.5,"currency":"USD","per":"request","source":"openrouter","asOf":"2026-11-17"},"priceKnown":true}"#)
        #expect(!known.hasUnknownPrice && known.price == 0.5)
        #expect(known.statedPrice == AgentPrice(amount: 0.5, currency: "USD", per: "request", source: "openrouter", asOf: "2026-11-17"))
        // A NUMBER WITHOUT A CURRENCY IS NEVER READ AS A PRICE, whatever `priceKnown` says.
        let bare = try op(#"{"name":"x","description":"","paid":true,"price":0.5,"priceKnown":true}"#)
        #expect(bare.hasUnknownPrice && bare.price == nil && bare.statedPrice == nil)
        #expect(try op(#"{"name":"x","description":"","paid":true,"price":"0.5 USD","priceKnown":true}"#).hasUnknownPrice)
        // An object without a currency, with an empty one, or without an amount: not a price.
        for price in [#"{"amount":0.5}"#, #"{"amount":0.5,"currency":""}"#, #"{"currency":"USD"}"#, #"{"amount":"0.5","currency":"USD"}"#, #"{"amount":-1,"currency":"USD"}"#] {
            #expect(try op(#"{"name":"x","description":"","paid":true,"price":\#(price),"priceKnown":true}"#).hasUnknownPrice, "\(price)")
        }
        // A price in another currency is a price, but not one Flimmer can add up: unknown to it, never read as dollars.
        let sek = try op(#"{"name":"x","description":"","paid":true,"price":{"amount":5,"currency":"SEK"},"priceKnown":true}"#)
        #expect(sek.hasUnknownPrice && sek.price == nil && sek.statedPrice?.currency == "SEK")
        // A price object beside `priceKnown: false` (or without it) is not known either.
        #expect(try op(#"{"name":"x","description":"","paid":true,"price":{"amount":0.5,"currency":"USD"},"priceKnown":false}"#).hasUnknownPrice)
        #expect(try op(#"{"name":"x","description":"","paid":true,"price":{"amount":0.5,"currency":"USD"}}"#).hasUnknownPrice)
        // An operation that is not paid has no price to be unknown.
        #expect(try !op(#"{"name":"gain","description":"","paid":false,"price":null,"priceKnown":false}"#).hasUnknownPrice)
    }

    /// The test the rule asks for: a request with `allowUnknownPrice` and no yes from the user
    /// must not exist. `allowPaid` alone (the cost confirmed) is not that yes.
    @Test func withoutTheUsersYesForTheSiblingNothingIsSentAndNoRequestCarriesAllowUnknownPrice() async throws {
        let tests = SiblingRoundTripTests()
        let (fake, state, directory, tools, _) = try await tests.setUp()
        defer { fake.stop() }
        #expect(tools.entry(forTool: "jammer_cloud_master")?.operation.hasUnknownPrice == true)
        let masterSibling = try #require(tools.entry(forTool: "jammer_cloud_master")).sibling
        let before = await fake.log.requests.count
        let timeline = FakeTimeline()
        for accepted: Set<String> in [[], ["glimmer"]] {   // another sibling's yes is not this one's
            let outcome = await SiblingRoundTrip(editing: timeline, projectId: "p1", directory: directory) { _ in throw SiblingError.noClip }
                .run(paid + [SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 1])], tools: tools, clip: original(),
                     allowPaid: true, unknownPriceAccepted: accepted)
            #expect(outcome.results.allSatisfy { $0.result["status"] == "failed" })
            #expect(outcome.results.first?.result["error"]
                    == .string(SiblingError.unknownPriceNotAccepted(operation: "cloud.master", sibling: masterSibling).localizedDescription))
        }
        #expect(await fake.log.requests.count == before, "not a single request")
        #expect(await state.opened.isEmpty)
        for request in await fake.log.requests {
            #expect(!String(decoding: request.body, as: UTF8.self).contains("allowUnknownPrice"), "\(request.path)")
        }
    }

    @Test func afterTheUsersYesTheFieldGoesWithTheRequestThatNeedsItAndOnlyThatOne() async throws {
        let tests = SiblingRoundTripTests()
        let (fake, state, directory, tools, _) = try await tests.setUp()
        defer { fake.stop() }
        let source = try sineWAV()
        defer { try? FileManager.default.removeItem(at: source) }
        // Two requests: the restore job splits the steps into [gain] and [cloud.master].
        let calls = [SiblingCall(id: "g", tool: "jammer_gain", args: ["db": 1]),
                     SiblingCall(id: "r", tool: "jammer_restore", args: ["id": "selected-clip", "kind": "dehum"])] + paid
        _ = await tests.roundTrip(directory, FakeTimeline(), source: source)
            .run(calls, tools: tools, clip: original(), allowPaid: true, unknownPriceAccepted: ["jammer"])
        let bodies = await state.stepBodies
        try #require(bodies.count == 2)
        // The steps without a paid, unpriced operation: the field is not in the body at all.
        #expect(bodies[0]["allowUnknownPrice"] == nil && bodies[0]["allowPaid"] == true)
        #expect(bodies[1]["allowUnknownPrice"] == true && bodies[1]["allowPaid"] == true)
        // And nowhere else: not in the document's upload, the job or the export.
        for request in await fake.log.requests where !request.path.hasSuffix("/steps") {
            #expect(!String(decoding: request.body, as: UTF8.self).contains("allowUnknownPrice"), "\(request.path)")
        }
    }

    @Test func theClientNeverSendsTheFieldWithoutAllowPaidOrForAPriceThatIsKnown() async throws {
        let tests = SiblingRoundTripTests()
        let (fake, state, directory, _, sibling) = try await tests.setUp()
        defer { fake.stop() }
        let client = try await directory.client(for: sibling)
        _ = try? await client.runSteps(documentId: "doc-1", [SiblingStep(op: "gain", params: ["db": 1])], allowPaid: false, allowUnknownPrice: true)
        let bodies = await state.stepBodies
        #expect(bodies.last?["allowUnknownPrice"] == nil && bodies.last?["allowPaid"] == false)
        // An operation with an endpoint of its own whose price the sibling states: no field, whatever the caller says.
        let known = SiblingOperation(name: "master", description: "", paid: true, price: 0.5, priceKnown: true,
                                     call: .init(method: "POST", path: "/api/v1/master"))
        _ = try? await client.call(known, args: [:], allowPaid: true, allowUnknownPrice: true)
        let unknown = SiblingOperation(name: "master2", description: "", paid: true, call: .init(method: "POST", path: "/api/v1/master2"))
        _ = try? await client.call(unknown, args: [:], allowPaid: true, allowUnknownPrice: true)
        _ = try? await client.call(unknown, args: [:], allowPaid: true, allowUnknownPrice: false)
        let sent = await fake.log.requests.filter { $0.path.hasPrefix("/api/v1/master") }
            .map { (try? JSONDecoder().decode(JSONValue.self, from: $0.body)) ?? .null }
        try #require(sent.count == 3)
        #expect(sent[0]["allowUnknownPrice"] == nil && sent[0]["allowPaid"] == true)
        #expect(sent[1]["allowUnknownPrice"] == true && sent[1]["allowPaid"] == true)
        #expect(sent[2]["allowUnknownPrice"] == nil && sent[2]["allowPaid"] == true)
    }

    @Test(.swedish) func aSiblingsUnknownPriceRefusalIsSaidWithItsReason() throws {
        let body = Data(#"{"error":{"code":"unprocessable","reason":"unknown_price","message":"generate_layer has no known price."}}"#.utf8)
        let refusal = SiblingClient.refusal(status: 422, body: body)
        #expect(refusal == .unknownPriceRefused(message: "generate_layer has no known price."))
        let text = try #require(refusal.errorDescription)
        // The reason itself is in the text the card shows, with the sibling's own words after it.
        #expect(text.contains("unknown_price") && text.hasSuffix("generate_layer has no known price."))
        #expect(text == L("error.sibling.unknownPriceRefused", "generate_layer has no known price."))
        // What the card's row shows for the failed call is that text.
        let call = SiblingCall(id: "c", tool: "glimmer_generate_layer")
        #expect(SiblingToolResult.failure(call, refusal).result["error"] == .string(text))
        // Any other 422 is the plain refusal, as before.
        let other = Data(#"{"error":{"code":"unprocessable","reason":"over_byte_limit","message":"Too big."}}"#.utf8)
        #expect(SiblingClient.refusal(status: 422, body: other) == .refused(status: 422, code: "unprocessable", message: "Too big."))
    }

    @Test func thePaidQuestionForASiblingIsUnknownUnlessEveryPaidOperationStatesAPrice() {
        let unknown = PaidAction.siblingOperation(.glimmer, operations: ["generate_layer"])
        #expect(unknown.price == .fixed(.unknown) && unknown.service == .sibling(.glimmer))
        let known = PaidAction.siblingOperation(.glimmer, operations: ["generate_layer"], price: .usd(0.5))
        #expect(known.price == .fixed(.usd(0.5)))
        // The plan's own sum: unknown as soon as one paid operation has no stated price.
        let a = SiblingOperation(name: "a", description: "", paid: true, price: 0.5, priceKnown: true)
        let b = SiblingOperation(name: "b", description: "", paid: true)
        var plan = SiblingCallPlan(sibling: .glimmer)
        plan.append(.init(call: SiblingCall(id: "1", tool: "glimmer_a"), operation: a))
        #expect(plan.paidPrice == .usd(0.5) && plan.unknownPriceOperations.isEmpty)
        plan.append(.init(call: SiblingCall(id: "2", tool: "glimmer_b"), operation: b))
        #expect(plan.paidPrice == .unknown && plan.unknownPriceOperations == ["b"])
    }
}
