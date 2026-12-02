import Foundation
import Testing
@testable import SparkKit

/// The register's prices (videoproducer `server/src/lib/model-registry.json`, read 2026-11-19) as
/// the app works them out: the same rules and the same amounts as the server's
/// `test/register-prices.test.ts`, from the server's own register when there is a checkout (`VP`),
/// and from the answer of `GET /api/ai/models` as the app decodes it; the paid dialog's lines
/// (the price, the provider's rule, the page and its day); and that an unknown price stays
/// unknown.
@Suite struct RegisterPriceTests {
    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The server's register, or nil when there is no checkout with one (as `ServiceRegistryTests`).
    private static func serverModels() throws -> [[String: Any]]? {
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          repo.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        guard let checkout = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server/package.json").path) }),
              let data = try? Data(contentsOf: checkout.appendingPathComponent("server/src/lib/model-registry.json")) else { return nil }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["models"] as? [[String: Any]]
    }

    /// A register price as `GET /api/ai/models` states it (the server's `apiPrice`): the page's
    /// address as `source`, its day as `asOf`, the quote beside them.
    private static func listed(_ registerPrice: [String: Any]) throws -> ListedPrice {
        var price = registerPrice
        let source = try #require(price["source"] as? [String: Any])
        price["source"] = source["url"]; price["asOf"] = source["date"]; price["quote"] = source["quote"]
        price["note"] = nil
        return try JSONDecoder().decode(ListedPrice.self, from: JSONSerialization.data(withJSONObject: price))
    }

    /// The calls and what they cost, as the server's tests have them.
    private static let cases: [(id: String, call: PriceCall, usd: Double?)] = [
        ("fal-ai/veo3/image-to-video", PriceCall(seconds: 8, audio: false), 1.6),
        ("fal-ai/veo3/image-to-video", PriceCall(seconds: 8, audio: true), 3.2),
        ("fal-ai/veo3/image-to-video", PriceCall(seconds: 8), 3.2),
        ("fal-ai/veo3/image-to-video", PriceCall(seconds: 5, audio: true), 2),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(seconds: 5, resolution: "480p"), 0.25),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(seconds: 10, resolution: "720p"), 1),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(seconds: 10), 1.5),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(seconds: 5, resolution: "4K"), nil),
        // Wan 2.5 at the size asked for: 1280 × 720 is 720p, 1024 × 1024 1080p.
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(width: 1280, height: 720, seconds: 10), 1),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(width: 720, height: 1280, seconds: 10), 1),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(width: 1024, height: 1024, seconds: 5), 0.75),
        ("fal-ai/wan-25-preview/text-to-video", PriceCall(width: 640, height: 360, seconds: 10), 0.5),
        ("hedra-character-3", PriceCall(width: 1920, height: 1080, seconds: 12), 0.6),
        ("fal-ai/latentsync", PriceCall(seconds: 12), 0.2),
        ("fal-ai/latentsync", PriceCall(seconds: 40), 0.2),
        ("fal-ai/latentsync", PriceCall(seconds: 41), 0.205),
        ("fal-ai/latentsync", PriceCall(seconds: 120), 0.6),
        ("fal-ai/latentsync", PriceCall(), nil),
        ("fal-ai/sync-lipsync/v2", PriceCall(seconds: 30), 1.5),
        ("fal-ai/sync-lipsync", PriceCall(seconds: 60), 0.7),
        ("fal-ai/flux/dev", PriceCall(images: 1, width: 1024, height: 1024, referencePictures: 0), 0.05),
        ("fal-ai/flux/dev", PriceCall(images: 3, width: 1000, height: 1000, referencePictures: 0), 0.075),
        ("fal-ai/flux/dev", PriceCall(images: 1, width: 1024, height: 1024, referencePictures: 1), nil),
        ("fal-ai/flux/dev", PriceCall(images: 1, referencePictures: 0), nil),
        ("fal-ai/flux/schnell", PriceCall(images: 1, width: 1344, height: 768), 0.006),
        ("fal-ai/flux-pro/v1.1", PriceCall(images: 2, width: 768, height: 1344), 0.16),
        ("fal-ai/qwen-image", PriceCall(images: 1, width: 1024, height: 1024), 0.04),
        ("fal-ai/stable-diffusion-v35-large", PriceCall(images: 1, width: 1024, height: 1024), 0.13),
        ("fal-ai/flux-pro/kontext", PriceCall(images: 1, referencePictures: 1), 0.04),
        ("fal-ai/flux-pro/kontext", PriceCall(images: 1, referencePictures: 0), nil),
        ("fal-ai/nano-banana", PriceCall(images: 2, referencePictures: 0), 0.0796),
        ("fal-ai/bytedance/seedream/v4/text-to-image", PriceCall(images: 3), 0.09),
        ("fal-ai/kling-video/v2/master/image-to-video", PriceCall(seconds: 5), 1.4),
        ("fal-ai/kling-video/v2/master/image-to-video", PriceCall(seconds: 10), 2.8),
        ("fal-ai/kling-video/v2.5-turbo/pro/image-to-video", PriceCall(seconds: 10), 0.7),
        ("fal-ai/kling-video/v1/standard/image-to-video", PriceCall(seconds: 10), 0.45),
        ("fal-ai/ovi/image-to-video", PriceCall(seconds: 3), 0.2),
        ("hedra-character-3", PriceCall(seconds: 12), 0.6),
        ("hedra-character-3", PriceCall(seconds: 12, resolution: "1080p"), 0.75),
        ("hedra-character-3", PriceCall(seconds: 12, resolution: "540p"), 0.3),
        ("eleven_multilingual_v2", PriceCall(characters: 2_500), 0.2),
        ("eleven_multilingual_v2", PriceCall(), nil),
    ]

    @Test func theAppWorksOutTheServersRegisterTheWayTheServerDoes() throws {
        guard let models = try Self.serverModels() else { return }
        let prices = try Dictionary(uniqueKeysWithValues: models.compactMap { model -> (String, ListedPrice)? in
            guard let id = model["id"] as? String, let price = model["price"] as? [String: Any] else { return nil }
            return (id, try Self.listed(price))
        })
        #expect(prices.count == 19, "19 known prices in the register")
        #expect(models.count - prices.count == 11, "and 11 unknown")
        // Eleven v4 goes through Text to Dialogue, which has no listed price.
        #expect(prices["eleven_v4"] == nil)
        #expect(prices["eleven_multilingual_v2"] != nil)
        for (id, call, usd) in Self.cases {
            let price = try #require(prices[id], "\(id) has a price")
            let reckoned = price.reckon(call)
            #expect(reckoned?.usd == usd, "\(id) \(call)")
            // A price per megapixel is at most, as the server's `bound`; no other is.
            if let reckoned { #expect((reckoned.bound == .atMost) == (price.per == "megapixel"), "\(id): bound") }
            if reckoned != nil { #expect(reckoned?.rule == price.rule && price.rule?.isEmpty == false, "\(id): the provider's rule goes with it") }
        }
        // The unknown ones are unknown in the app too: no price, whatever the call.
        for model in models where model["price"] is NSNull {
            #expect(model["priceUnknown"] is [String: Any], "\(model["id"] ?? ""): says why")
        }
    }

    // MARK: From the server's answer

    /// What `GET /api/ai/models` answers for a few models (server `apiPrice`, `priceFields`).
    private static let answer = #"""
    {"models":[
      {"id":"fal-ai/flux/dev","name":"FLUX Dev","provider":"fal","referenceImages":1,"dimensions":[{"label":"1:1","width":1024,"height":1024},{"label":"16:9","width":1344,"height":768}],
       "price":{"amount":0.025,"currency":"USD","per":"megapixel","rule":"Your request will cost $0.025 per megapixel. Images are billed by rounding up to the nearest megapixel.","roundUp":true,"referencePictures":false,"source":"https://fal.ai/models/fal-ai/flux/dev","asOf":"2026-11-19","quote":"Your request will cost $0.025 per megapixel. Images are billed by rounding up to the nearest megapixel."},
       "priceSource":"https://fal.ai/models/fal-ai/flux/dev","priceAsOf":"2026-11-19"},
      {"id":"gpt-image-2.6-flare","name":"GPT Image 2.6 Flare","provider":"openai","referenceImages":8,"dimensions":[],"price":null,
       "priceUnknown":{"why":"tokens","source":{"url":"https://developers.openai.com/api/docs/pricing","date":"2026-11-19","quote":"q"}}}],
     "videoModels":[
      {"id":"fal-ai/veo3/image-to-video","name":"Google Veo 3","provider":"fal","maxDuration":8,"defaultDuration":8,"durations":[4,6,8],"imageRequired":true,"audioChoice":true,"supportsImageToVideo":true,"dimensions":[],
       "price":{"amount":0.4,"currency":"USD","per":"second","rule":"For every second of video you generated, you will be charged $0.20 (audio off) or $0.40 (audio on).","byAudio":{"off":0.2,"on":0.4},"call":{"audio":true},"source":"https://fal.ai/models/fal-ai/veo3/image-to-video","asOf":"2026-11-19","quote":"…"},
       "priceSource":"https://fal.ai/models/fal-ai/veo3/image-to-video","priceAsOf":"2026-11-19"},
      {"id":"fal-ai/kling-video/v2/master/image-to-video","name":"Kling Video 2 Master","provider":"fal","maxDuration":10,"defaultDuration":5,"durations":[5,10],"imageRequired":true,"dimensions":[],
       "price":{"amount":1.4,"currency":"USD","per":"clip","rule":"For 5s video your request will cost $1.40. For every aditional second you will be charged $0.28.","includedSeconds":5,"extraPerSecond":0.28,"source":"https://fal.ai/models/fal-ai/kling-video/v2/master/image-to-video","asOf":"2026-11-19","quote":"…"},
       "priceSource":"https://fal.ai/models/fal-ai/kling-video/v2/master/image-to-video","priceAsOf":"2026-11-19"},
      {"id":"gemini-omni-1.2-flash","name":"Gemini Omni Flash","provider":"google","maxDuration":15,"minDuration":3,"dimensions":[],"price":null},
      {"id":"fal-ai/wan-25-preview/text-to-video","name":"Wan 2.5","provider":"fal","maxDuration":10,"defaultDuration":5,"durations":[5,10],"supportsImageToVideo":false,
       "dimensions":[{"label":"16:9","width":1280,"height":720},{"label":"9:16","width":720,"height":1280},{"label":"1:1","width":1024,"height":1024}],
       "price":{"amount":0.15,"currency":"USD","per":"second","rule":"Your request will cost $0.05 per second for 480p, $0.10 per second for 720p, $0.15 per second for 1080p.","byResolution":{"480p":0.05,"720p":0.1,"1080p":0.15},"resolutionFromSize":true,"call":{"resolution":"1080p"},"source":"https://fal.ai/models/fal-ai/wan-25-preview/text-to-video","asOf":"2026-11-19","quote":"…"}}],
     "voiceModels":[{"id":"eleven_multilingual_v2","name":"Eleven Multilingual v2","provider":"elevenlabs","tried":false,
       "price":{"amount":0.08,"currency":"USD","per":"1000 characters","rule":"Text to Speech $0.08 per 1,000 characters (multilingual models)","endpoint":"text-to-speech","source":"https://elevenlabs.io/pricing/api","asOf":"2026-11-19","quote":"…"}},
      {"id":"eleven_v4","name":"Eleven v4","provider":"elevenlabs","tried":false,"price":null,
       "priceUnknown":{"why":"billed through Text to Dialogue, which has no listed price: …","source":{"url":"https://elevenlabs.io/pricing/api","date":"2026-11-19","quote":"…"}}}],
     "portraitModels":[{"id":"hedra-character-3","name":"Hedra Character 3","provider":"hedra","tried":false,"maxDuration":600,
       "price":{"amount":0.05,"currency":"USD","per":"second","rule":"540p 2.5¢/second, 720p 5¢/second, 1080p 6.25¢/second.","byResolution":{"540p":0.025,"720p":0.05,"1080p":0.0625},"call":{"resolution":"720p"},"source":"https://www.hedra.com/develop/models/video/hedra-character-3","asOf":"2026-11-19","quote":"…"}}],
     "lipsyncModels":[{"id":"fal-ai/latentsync","name":"LatentSync","provider":"fal","tried":false,
       "price":{"amount":0.2,"currency":"USD","per":"clip","rule":"Your request will cost $0.20 for videos up to 40 seconds. For longer videos, you will be charged $0.005 per second of output video.","upToSeconds":40,"thenPerSecond":0.005,"source":"https://fal.ai/models/fal-ai/latentsync","asOf":"2026-11-19","quote":"…"}}]}
    """#

    private static func catalog() throws -> ModelCatalog { try APIClient.decoder.decode(ModelCatalog.self, from: Data(answer.utf8)) }

    @Test func theWindowPricesAPictureAtItsSizeAndWithItsReferences() throws {
        let catalog = try Self.catalog()
        let dev = try #require(catalog.models.first)
        #expect(CostEstimate.shownImage(dev, count: 2, width: 1344, height: 768, references: 0) == .atMost(0.1), "two started megapixels each, at most")
        #expect(CostEstimate.shownImage(dev, count: 1, width: 1024, height: 1024, references: 1) == .unknown, "with a reference it goes to another endpoint")
        #expect(CostEstimate.shownImage(dev) == .unknown, "a price per megapixel without the size")
        #expect(CostEstimate.shownImage(catalog.models[1], width: 1024, height: 1024, references: 0) == .unknown, "GPT Image: by tokens")
    }

    @Test(.swedish) func theWindowPricesAClipAtTheLengthAskedForWithWhatTheServerSends() throws {
        let catalog = try Self.catalog()
        let veo = catalog.videoModels[0], kling = catalog.videoModels[1], omni = catalog.videoModels[2]
        #expect(CostEstimate.shownVideo(veo, seconds: 8) == .usd(3.2), "sound on, as the server sends it")
        #expect(CostEstimate.shownVideo(veo, seconds: 5) == .usd(1.6), "5 s is asked for as 4")
        #expect(veo.price?.perSecondAtCall == 0.4)
        #expect(CostEstimate.shownVideo(kling, seconds: 10) == .usd(2.8))
        #expect(CostEstimate.shownVideo(kling, seconds: 7) == .usd(1.4), "7 s is asked for as 5")
        #expect(kling.price?.perSecondAtCall == nil, "a price per clip")
        #expect(CostEstimate.shownVideo(omni, seconds: 8) == .unknown)
        // The calculation says the rule's parameters, in the app's language.
        let reckoned = try #require(veo.price?.reckon(PriceCall(seconds: 8)))
        #expect(reckoned.calculation.hasPrefix("8 s à $0,40") && reckoned.calculation.hasSuffix("per sekund (ljud på)"), "\(reckoned.calculation)")
        #expect(reckoned.parameters["audio"] == .bool(true) && reckoned.parameters["seconds"] == .number(8) && reckoned.parameters["unitPrice"] == .number(0.4))
        let off = try #require(veo.price?.reckon(PriceCall(seconds: 8, audio: false)))
        #expect(off.usd == 1.6 && off.calculation.hasSuffix("(ljud av)"))
        let klingTen = try #require(kling.price?.reckon(PriceCall(seconds: 10)))
        #expect(klingTen.quantity == nil, "no unit price times a number: the first 5 s and then per second")
        #expect(klingTen.calculation.contains("för de första 5 s och 5 s till à $0,28"), "\(klingTen.calculation)")
    }

    @Test(.swedish) func theDialogSaysThePriceTheProvidersRuleAndThePageWithItsDay() throws {
        let catalog = try Self.catalog()
        let book = ModelPriceBook(catalog: catalog)
        // A talking portrait: Hedra's price at 720p for the shot's length.
        let portrait = PaidAction.talkingPortrait(shotName: "Shot 1", audioName: "Replik", modelName: "Hedra Character 3", seconds: 12,
                                                  workspaceId: "w", price: catalog.portraitModels?.first?.price)
        #expect(portrait.price.estimate(book: nil) == .usd(0.6))
        let origin = try #require(portrait.price.origin(book: nil))
        let line = PaidPriceText.origin(origin)
        #expect(line.hasPrefix("Priset står på hedra.com/develop/models/video/hedra-character-3, läst "), "\(line)")
        #expect(line.contains("2026"))
        let reckoned = try #require(portrait.price.reckoning(book: nil))
        #expect(PaidPriceText.rule(try #require(reckoned.rule)) == "Leverantörens regel: ”540p 2.5¢/second, 720p 5¢/second, 1080p 6.25¢/second.”")
        #expect(PaidPriceText.calculation(reckoned).hasPrefix("Uträkning: 12 s à $0,05") && PaidPriceText.calculation(reckoned).hasSuffix("(720p)."))
        // Without a price from the server: unknown, as before.
        let unpriced = PaidAction.talkingPortrait(shotName: "Shot 1", audioName: "Replik", modelName: "Hedra", seconds: 12, workspaceId: "w")
        #expect(unpriced.price.estimate(book: nil) == .unknown)
        // Lip sync on the register's model: LatentSync for a 60 s shot.
        let lipsync = PaidAction.lipsync(shotName: "Shot 1", audioName: "Replik", modelId: "fal-ai/latentsync", seconds: 60, workspaceId: "w", uploadAccess: .restricted)
        #expect(lipsync.price.estimate(book: book) == .usd(0.3))
        #expect(lipsync.price.origin(book: book)?.source == "https://fal.ai/models/fal-ai/latentsync")
        #expect(lipsync.price.reckoning(book: book)?.calculation.contains("längre än 40 s") == true)
        // Voices at the register's price, whatever the user entered; the user's own only without one.
        let price = VoiceModels.price(nil, in: catalog)
        let voices = PaidAction.voices(title: "Generera voice-over?", detail: "", characters: 2_500, price: price)
        #expect(voices.price.estimate(book: nil, rates: CostRates(elevenLabsUSDPer1000Characters: 0.3)) == .usd(0.2))
        #expect(voices.price.origin(book: nil)?.source == "https://elevenlabs.io/pricing/api")
        let older = PaidAction.voices(title: "Generera voice-over?", detail: "", characters: 2_500)
        #expect(older.price.estimate(book: nil, rates: CostRates(elevenLabsUSDPer1000Characters: 0.3)) == .usd(0.75))
        #expect(older.price.estimate(book: nil) == .unknown)
        #expect(VoiceModels.ownPriceApplies(nil, in: catalog) && VoiceModels.statedUnknown(nil, in: catalog) == nil)
        // Eleven v4: the server states its price is unknown (Text to Dialogue has no listed price), and the user's own does not stand in.
        #expect(VoiceModels.price("eleven_v4", in: catalog) == nil)
        #expect(!VoiceModels.ownPriceApplies("eleven_v4", in: catalog))
        #expect(VoiceModels.statedUnknown("eleven_v4", in: catalog) == "Eleven v4")
        let v4 = PaidAction.voices(title: "Generera voice-over?", detail: "", characters: 2_500, price: VoiceModels.price("eleven_v4", in: catalog),
                                   ownRate: VoiceModels.ownPriceApplies("eleven_v4", in: catalog))
        #expect(v4.price.estimate(book: nil, rates: CostRates(elevenLabsUSDPer1000Characters: 0.3)) == .unknown)
        #expect(v4.price.origin(book: nil) == nil && v4.price.reckoning(book: nil) == nil)
        #expect(CostEstimate.elevenLabs(characters: 2_500, rates: CostRates(elevenLabsUSDPer1000Characters: 0.3), ownRate: false) == .unknown)
    }

    @Test func anUnknownPriceStillGivesTheDialogWithoutTheSkipAndABatchIsStillRefusedWhole() {
        // The decision is the same as before for an unknown price: always the dialog.
        #expect(PaidActionPolicy.decide(.voice, origin: .user, priceKnown: false) == .confirm)
        #expect(PaidActionPolicy.decide(.generation, origin: .user, priceKnown: false) == .confirm)
        // An agent's step on a model whose price is unknown is refused, before anything runs
        // (`UnknownPriceDecisionsTests.aBatchWithAStepOfUnknownPriceIsRefusedWholeBeforeItsFirstStep`).
        let refusal = UnknownPriceRule.agentRefusal(operation: "generate.queue", priceKnown: false, allowUnknownPrice: false, what: "the model gpt-image-2.6-flare")
        #expect(refusal?.status == 422)
        #expect(UnknownPriceRule.agentRefusal(operation: "generate.queue", priceKnown: true, allowUnknownPrice: false, what: "x") == nil)
    }

    @Test(.swedish) @concurrent nonisolated func aPricePerMegapixelIsAtMostAndSoIsASumWithIt() async throws {
        let catalog = try Self.catalog()
        let dev = try #require(catalog.models.first)
        let estimate = CostEstimate.shownImage(dev, count: 2, width: 1344, height: 768, references: 0)
        #expect(estimate.isUpperBound && estimate.usd == 0.1)
        #expect(estimate.label() == "högst $0,10")
        #expect(estimate.spokenLabel() == "kostar högst $0,10")
        #expect(estimate.menuBadge() == "högst $0,10")
        #expect(PaidPriceText.summary(estimate) == "Uppskattat pris: högst $0,10.")
        #expect(PaidPriceText.button(estimate, verb: "Kör") == "Kör (kostar högst $0,10)")
        #expect(PaidPriceText.amount(estimate) == "högst $0,10")
        #expect(PaidPriceText.atMostNote.hasPrefix("fal anger inte vad en megapixel är. Flimmer räknar en miljon (10⁶) pixlar")
                && PaidPriceText.atMostNote.hasSuffix("så det verkliga priset kan bli lägre."))
        // A sum with an upper bound in it is one too; one without is not.
        let veo = try #require(catalog.videoModels.first)
        let clip = CostEstimate.shownVideo(veo, seconds: 8)
        #expect(clip == .usd(3.2) && !clip.isUpperBound)
        let near: (CostEstimate, Double) -> Bool = { e, x in abs((e.usd ?? .nan) - x) < 1e-9 }
        #expect((estimate + clip).isUpperBound && near(estimate + clip, 3.3))
        #expect((clip + estimate).isUpperBound && near(clip + estimate, 3.3))
        #expect(clip + clip == .usd(6.4))
        #expect(estimate.times(3).isUpperBound && near(estimate.times(3), 0.3))
        #expect(estimate + .unknown == .unknown)
        #expect(PaidPriceText.summary(clip + estimate) == "Uppskattat pris: högst $3,30.")
        // The calculation and the parameters: every started megapixel, as the server counts it.
        let reckoned = try #require(dev.price?.reckon(PriceCall(images: 1, width: 1024, height: 1024, referencePictures: 0)))
        #expect(reckoned.bound == .atMost && reckoned.parameters["billedMegapixels"] == .number(2) && reckoned.usd == 0.05)
        #expect(reckoned.calculation.contains("räknat som 2 påbörjade"), "\(reckoned.calculation)")
        // A price per megapixel without "roundUp" on its page (SD 3.5) is counted the same way.
        var sd = try #require(dev.price); sd.roundUp = nil; sd.amount = 0.065; sd.referencePictures = nil
        #expect(sd.reckon(PriceCall(images: 1, width: 1024, height: 1024))?.usd == 0.13)
        #expect(sd.reckon(PriceCall(images: 1, width: 1000, height: 1000))?.usd == 0.065, "exactly one megapixel")
        // Its page says nothing of rounding: the amount without it beside the bound, in the field, the dialog and the agent's reckoning.
        let sdReckoned = try #require(sd.reckon(PriceCall(images: 1, width: 1024, height: 1024)))
        #expect(sdReckoned.unrounded == 0.06815744 && reckoned.unrounded == nil, "FLUX Dev's page rounds up: none")
        let sdEstimate = CostEstimate(reckoned: sdReckoned)
        #expect(sdEstimate == .atMost(0.13, unrounded: 0.06815744))
        #expect(sdEstimate.label() == "högst $0,13 (utan avrundning $0,068)")
        #expect(sdEstimate.spokenLabel() == "kostar högst $0,13, utan avrundning $0,068")
        #expect(PaidPriceText.summary(sdEstimate) == "Uppskattat pris: högst $0,13 (räknat utan avrundning: $0,068).")
        #expect(PaidPriceText.atMostNote(sdEstimate).hasPrefix("fal anger inte hur en megapixel räknas eller avrundas."))
        #expect(PaidPriceText.atMostNote(estimate) == PaidPriceText.atMostNote, "a page that says it rounds up: the first note")
        // A sum or a batch uses the bound alone.
        #expect((sdEstimate + clip).isUpperBound && (sdEstimate + clip).unroundedUSD == nil && near(sdEstimate + clip, 3.33))
        #expect(sdEstimate.times(2).unroundedUSD == nil && near(sdEstimate.times(2), 0.26))
        #expect(PaidPriceText.summary(sdEstimate.times(2)) == "Uppskattat pris: högst $0,26.")
        #expect(try HitTargetTests.source("Agent/AgentController.swift").contains(#"if let unrounded = reckoned.unrounded { reckoning["unrounded"] = .number(unrounded) }"#))
        // The agent API says the bound in `total` and in `reckoning` (AgentController.swift, GenerationQuote.answerFields).
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(agent.contains(#"if estimate.isUpperBound { totalFields["bound"] = .string(PriceBound.atMost.rawValue) }"#))
        #expect(agent.contains(#"if let bound = reckoned.bound { reckoning["bound"] = .string(bound.rawValue) }"#))
        // The dialog shows the note under an upper bound (PaidActionConfirmation.swift).
        let dialog = try HitTargetTests.source("Support/PaidActionConfirmation.swift")
        #expect(dialog.contains("if let estimate, estimate.isUpperBound {") && dialog.contains("Text(PaidPriceText.atMostNote(estimate))"))
    }

    @Test(.swedish) @concurrent nonisolated func wanIsPricedAtTheResolutionOfTheSizeAskedFor() async throws {
        let catalog = try Self.catalog()
        let wan = try #require(catalog.videoModels.first { $0.id == "fal-ai/wan-25-preview/text-to-video" })
        #expect(wan.price?.resolutionFromSize == true)
        #expect(CostEstimate.shownVideo(wan, seconds: 10, width: 1280, height: 720) == .usd(1), "720p, as the server sends it; before, 1080p at 1.50")
        #expect(CostEstimate.shownVideo(wan, seconds: 10, width: 720, height: 1280) == .usd(1))
        #expect(CostEstimate.shownVideo(wan, seconds: 5, width: 1024, height: 1024) == .usd(0.75))
        #expect(CostEstimate.shownVideo(wan, seconds: 10) == .usd(1.5), "without a size, fal's default")
        #expect(wan.price?.perSecond(width: 1280, height: 720) == 0.1 && wan.price?.perSecond(width: 1024, height: 1024) == 0.15)
        let reckoned = try #require(wan.price?.reckon(PriceCall(width: 1280, height: 720, seconds: 10)))
        #expect(reckoned.parameters["resolution"] == .string("720p") && reckoned.parameters["unitPrice"] == .number(0.1))
        #expect(reckoned.calculation.hasSuffix("(720p)"), "\(reckoned.calculation)")
        #expect(ListedPrice.resolution(for: ["480p", "720p", "1080p"], width: 3840, height: 2160) == "1080p")
        #expect(ListedPrice.resolution(for: ["1080p", "480p", "720p"], width: 854, height: 480) == "480p")
        #expect(ListedPrice.resolution(for: ["480p", "720p"], width: nil, height: 720) == nil)
        // The rule is in the notice: chosen from the size, said; asked for or without a size, not.
        #expect(reckoned.resolutionFromSize)
        #expect(wan.price?.reckon(PriceCall(seconds: 10, resolution: "480p"))?.resolutionFromSize == false)
        #expect(wan.price?.reckon(PriceCall(seconds: 10))?.resolutionFromSize == false)
        #expect(PaidPriceText.resolutionNote == "Upplösningen följer storleken: vi väljer det minsta steget som är minst lika stort som den kortare sidan; fal anger inte regeln.")
        let dialog = try HitTargetTests.source("Support/PaidActionConfirmation.swift")
        #expect(dialog.contains("if reckoned?.resolutionFromSize == true {") && dialog.contains("Text(PaidPriceText.resolutionNote)"))
        let barModel = try HitTargetTests.source("Generation/PromptBarModel.swift")
        #expect(barModel.contains("return PaidPriceText.resolutionNote"))
        // The prompt bar, its model menu and the agent price it at the bar's size (the app has no unit-test target: its sources).
        let model = try HitTargetTests.source("Generation/PromptBarModel.swift")
        #expect(model.contains("case .video: .shownVideo(videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height"))
        #expect(model.contains("model.price?.perSecond(width: size?.width, height: size?.height"))
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(agent.contains("price.reckon(PriceCall(width: size?.width, height: size?.height, seconds: seconds"))
    }

    @Test(.swedish) @concurrent nonisolated func veoWithOrWithoutSoundIsPricedByTheChoiceAndSentWithIt() async throws {
        let catalog = try Self.catalog()
        let veo = catalog.videoModels[0], kling = catalog.videoModels[1]
        #expect(veo.audioChoice == true && kling.audioChoice == nil)
        #expect(CostEstimate.shownVideo(veo, seconds: 8, audio: true) == .usd(3.2))
        #expect(CostEstimate.shownVideo(veo, seconds: 8, audio: false) == .usd(1.6))
        #expect(CostEstimate.shownVideo(veo, seconds: 8) == .usd(3.2), "nothing chosen: on, as the server")
        #expect(veo.price?.perSecond(width: nil, height: nil, audio: false) == 0.2 && veo.price?.perSecond(width: nil, height: nil, audio: true) == 0.4)
        // What the send button says follows the choice.
        #expect(PaidPriceText.button(CostEstimate.shownVideo(veo, seconds: 8, audio: false), verb: "Generera") == "Generera (kostar ca $1,60)")
        // The request: generateAudio only when given (a model with the choice), omitted otherwise.
        let on = VideoGenerationRequest(prompt: "x", model: veo.id, sourceImageUrl: nil, width: 1280, height: 720, duration: 8, generateAudio: false, workspaceId: "w")
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(on)) as? [String: Any])
        #expect(sent["generateAudio"] as? Bool == false)
        let none = VideoGenerationRequest(prompt: "x", model: kling.id, sourceImageUrl: nil, width: 1280, height: 720, duration: 5, workspaceId: "w")
        let plain = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(none)) as? [String: Any])
        #expect(plain["generateAudio"] == nil)
        // The prompt bar (the app has no unit-test target: its sources): the toggle for a model with the choice, on by default, sent and priced.
        let model = try HitTargetTests.source("Generation/PromptBarModel.swift")
        #expect(model.contains("var generateAudio = true"))
        #expect(model.contains("func audioAsked(for model: VideoModel?) -> Bool? { model?.audioChoice == true ? generateAudio : nil }"))
        #expect(model.contains("generateAudio: audioAsked(for: model),"))
        #expect(model.contains("case .video: .shownVideo(videoModel, seconds: askedLength, width: dimension?.width, height: dimension?.height, audio: audioAsked(for: videoModel))"))
        let bar = try HitTargetTests.source("Generation/PromptBar.swift")
        #expect(bar.contains("if model.videoModel?.audioChoice == true {") && bar.contains("Toggle(L(\"promptBar.audio\"), isOn: $model.generateAudio)"))
        // The agent API: generate.queue's generateAudio, priced with it, refused for a model without the choice.
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(agent.contains("let sound = clip?.audioChoice == true ? (audio ?? bar.generateAudio) : nil"))
        #expect(agent.contains("guard bar.mode == .video, bar.videoModel?.audioChoice == true else {"))
        #expect(agent.contains("GenerationQuote(bar: session.prompt, model: params[\"model\"]?.stringValue, audio: params[\"generateAudio\"]?.boolValue)"))
        let queue = try #require(AgentOperations.all.first { $0.name == "generate.queue" })
        #expect(queue.params.contains { $0.name == "generateAudio" && !$0.required })
    }

    @Test(.english) func atMostInEnglish() throws {
        let estimate = CostEstimate.atMost(0.1)
        #expect(estimate.label().hasPrefix("at most $"))
        #expect(PaidPriceText.summary(estimate).hasPrefix("Estimated price: at most $"))
        #expect(PaidPriceText.button(estimate, verb: "Run").hasPrefix("Run (costs at most $"))
        #expect(PaidPriceText.resolutionNote == "The resolution follows the size: we choose the smallest step that is at least as large as the shorter side; fal doesn’t state the rule.")
        #expect(PaidPriceText.atMostNote == "fal doesn’t define a megapixel. Flimmer counts a million (10⁶) pixels as one and rounds up to whole megapixels, so the real price may be lower.")
        let sd = CostEstimate.atMost(0.13, unrounded: 0.06815744)
        #expect(sd.label() == "at most $0.13 ($0.068 without rounding)")
        #expect(PaidPriceText.summary(sd) == "Estimated price: at most $0.13 (calculated without rounding: $0.068).")
        #expect(PaidPriceText.atMostNote(sd).hasPrefix("fal doesn’t say how a megapixel is counted or rounded."))
    }

    @Test(.english) func theLinesInEnglish() throws {
        let catalog = try Self.catalog()
        let reckoned = try #require(catalog.videoModels[0].price?.reckon(PriceCall(seconds: 8, audio: false)))
        #expect(reckoned.calculation.hasPrefix("8 s at $0.20") && reckoned.calculation.hasSuffix("per second (sound off)"), "\(reckoned.calculation)")
        #expect(PaidPriceText.rule("x") == "The provider’s rule: “x”")
        #expect(PaidPriceText.origin(PriceOrigin(source: "https://www.hedra.com/x", asOf: "2026-11-19")).hasPrefix("The price is on hedra.com/x, read "))
    }
}

/// A logged cost that is Flimmer's upper bound says "högst" in the statistics:
/// the server's `costBound: "atMost"` on a sum or a row, as the app decodes and shows it.
@Suite struct LoggedCostBoundTests {
    @Test(.swedish) func aSumWithAnUpperBoundInItSaysAtMost() throws {
        let decoder = APIClient.decoder
        let overview = try decoder.decode(AnalyticsOverview.self, from: Data(#"""
        {"totalAssets":1,"totalGenerations":4,"totalCost":0.1898,"generationsThisWeek":4,"unpricedGenerations":1,"costBound":"atMost","atMostGenerations":2}
        """#.utf8))
        #expect(overview.costBound == .atMost)
        #expect(AnalyticsOverview.costText(known: LoggedCost.text("$0,19", bound: overview.costBound), unpriced: overview.unpricedGenerations)
                == L("analytics.cost.unpriced", count: 1, "högst $0,19"))
        let plain = try decoder.decode(AnalyticsOverview.self, from: Data(#"{"totalAssets":1,"totalGenerations":1,"totalCost":0.04,"generationsThisWeek":1}"#.utf8))
        #expect(plain.costBound == nil && LoggedCost.text("$0,04", bound: plain.costBound) == "$0,04")
        let models = try decoder.decode([ModelUsage].self, from: Data(#"[{"model":"fal-ai/flux/dev","count":2,"totalCost":0.15,"costBound":"atMost"},{"model":"fal-ai/nano-banana","count":1,"totalCost":0.0398}]"#.utf8))
        #expect(models.map(\.costBound) == [.atMost, nil])
        let costs = try decoder.decode(UserCostBreakdown.self, from: Data(#"""
        {"users":[{"userId":"a","userName":"Anna","totalCost":0.15,"totalGenerations":2,"costBound":"atMost","models":[{"model":"fal-ai/flux/dev","cost":0.15,"count":2,"costBound":"atMost"}]},
                  {"userId":"b","userName":"Bo","totalCost":0.04,"totalGenerations":1,"models":[]}]}
        """#.utf8))
        #expect(costs.totalBound == .atMost && costs.users[1].costBound == nil && costs.users[0].models[0].costBound == .atMost)
        let credits = try decoder.decode(WorkspaceCredits.self, from: Data(#"{"balance":10,"used":0.19,"costBound":"atMost","dailyUsage":[{"date":"2026-11-19","cost":0.19,"count":4,"costBound":"atMost"}]}"#.utf8))
        #expect(credits.costBound == .atMost && credits.dailyUsage[0].costBound == .atMost)
        #expect(LoggedCost.atMostNote.hasPrefix("”Högst” betyder att kostnaden är Flimmers övre gräns"))
    }

    @Test func theProjectsCostsAndTheLineageSayItFromTheLoggedRows() throws {
        let rows = try APIClient.decoder.decode([GenerationLogEntry].self, from: Data(#"""
        [{"id":"1","provider":"fal","model":"fal-ai/flux/dev","cost":0.05,"status":"completed","projectId":"p","createdAt":"2026-11-19T08:00:00.000Z","metadata":{"costBound":"atMost"}},
         {"id":"2","provider":"fal","model":"fal-ai/nano-banana","cost":0.0398,"status":"completed","projectId":"p","createdAt":"2026-11-19T09:00:00.000Z","metadata":{"other":true}},
         {"id":"3","provider":"fal","model":"fal-ai/flux/dev","cost":null,"status":"completed","projectId":"p","createdAt":"2026-11-19T09:00:00.000Z","metadata":{"costBound":"atMost"}}]
        """#.utf8))
        #expect(rows.map(\.costBound) == [.atMost, nil, nil], "a row without a cost has no bound")
        let summary = ProjectCostSummary(entries: rows, projectId: "p")
        #expect(summary.costBound == .atMost)
        #expect(summary.models.first { $0.model == "fal-ai/flux/dev" }?.costBound == .atMost)
        #expect(summary.models.first { $0.model == "fal-ai/nano-banana" }?.costBound == nil)
        #expect(ProjectCostSummary(entries: [rows[1]], projectId: "p").costBound == nil)
        let nodes = try APIClient.decoder.decode([ProvenanceNode].self, from: Data(#"[{"id":"g","type":"generation","cost":0.05,"costBound":"atMost"},{"id":"u","type":"upscale","cost":0.01}]"#.utf8))
        let chain = ProvenanceChain(nodes)
        #expect(chain.current?.costBound == .atMost && chain.totalBound == .atMost)
        #expect(ProvenanceChain([nodes[1]]).totalBound == nil)
    }

    @Test @concurrent nonisolated func theViewsShowIt() async throws {
        let analytics = try HitTargetTests.source("Workspace/AnalyticsView.swift")
        #expect(analytics.contains("bound: $0.costBound), unpriced: $0.unpricedGenerations)") && analytics.contains("bound: credits.costBound)")
                && analytics.contains("bound: m.costBound))") && analytics.contains("bound: u.costBound))") && analytics.contains("Text(LoggedCost.atMostNote)"))
        let sheet = try HitTargetTests.source("Pipeline/ProjectCostSheet.swift")
        #expect(sheet.contains("LoggedCost.text(money(s.totalCost), bound: s.costBound)") && sheet.contains("StatusLabel(.info, LoggedCost.atMostNote, prominent: false)"))
        let info = try HitTargetTests.source("Canvas/PromptInfoPanel.swift")
        #expect(info.contains("bound: chain.totalBound)") && info.contains("bound: chain?.current?.costBound)"))
    }

    @Test(.english) func inEnglish() {
        #expect(LoggedCost.text("$0.19", bound: .atMost) == "at most $0.19")
        #expect(LoggedCost.atMostNote.hasPrefix("“At most” means that the cost is Flimmer’s upper limit"))
    }
}
