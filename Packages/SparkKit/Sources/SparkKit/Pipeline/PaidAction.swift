import Foundation

// The one decision path for "this costs money": what a paid action is, what it is estimated to
// cost, whether the user must confirm it first, and the words the confirmation uses. The app's
// `PaidActionConfirmation` (App/Sources/Support) shows it; everything that decides is here.

/// The kinds of paid action. A kind is what decides whether the user is asked every time
/// (`isTextRequest`).
public enum PaidActionKind: String, Sendable, CaseIterable {
    /// An image or video from the prompt bar. Pressing send asks like every other paid action,
    /// also when the send button shows the price (decided 2026-11-19: nothing paid is charged
    /// without a question in the window); agents send `allowPaid` (`generate.queue`).
    case generation
    /// Canvas "Snabbåtgärder" (multi-image workflows).
    case quickAction
    case upscale
    case lipsync
    /// A talking portrait from a shot's still and the sound under it (Hedra).
    case talkingPortrait
    /// "Föreslå scenordning (AI)" on a shoot day.
    case sceneOrder
    /// "Skriv om" (one scene or the marked passage).
    case rewrite
    /// A text or image analysis by a model (Dramaturg, storyklocka, kontinuitet, breakdown…).
    case analysis
    /// ElevenLabs voices (voice-over, hörspel).
    case voice
    /// One message in a conversation with a model.
    case copilotMessage
    case scriptChatMessage
    case rewriteChatMessage
    /// An operation a sibling app (Jämmer, Glimmer) lists as paid; its own pricing applies.
    case siblingOperation
    /// The Copilot's listening (`analyze_audio`): a segment of a clip's sound sent to a model. Asked
    /// about before every call, though the answer is text: sound of people's voices is closer to
    /// a transcription, and its price is not in the message's estimate (2026-11-25).
    case audioAnalysis

    /// The provider key every action of the kind needs, from what the server calls for it
    /// (videoproducer `docs/STANDALONE.md`, "AI providers"). Kinds whose provider depends on a
    /// model (`generation`, `quickAction`) say it per action.
    public var defaultNeed: ProviderKeyNeed {
        switch self {
        // fal.ai's upscaler and lip-sync models (`routes/upscale.ts`, `routes/generation/lipsync.ts`).
        case .upscale, .lipsync: .provider(.fal)
        // Hedra (`routes/generation/portrait.ts`).
        case .talkingPortrait: .provider(.hedra)
        // ElevenLabs (`routes/voiceover.ts`, `routes/radio-play.ts`).
        case .voice: .provider(.elevenlabs)
        // A language model (`services/llm.ts`).
        case .sceneOrder, .rewrite, .analysis, .copilotMessage, .scriptChatMessage, .rewriteChatMessage: .text
        // The server computes the point cloud itself; a sibling uses its own service.
        // The listening runs on the key the server checked before asking (its own, or on this Mac the user's).
        case .siblingOperation, .audioAnalysis: .none
        case .generation, .quickAction: .none
        }
    }

    /// A request whose answer is only text: messages to the Copilot, the AI writer and the
    /// rewrite conversation, Skriv om, Föreslå scenordning and the analyses, also those that send
    /// pictures (the picture analysis in Promptinfo, the mood board's and the AI writer's
    /// attached picture), since what comes back is text. the series' shared rules, "Betalt kräver alltid en
    /// fråga", the exception for text requests (the owner's decision of 2026-11-25): these do not ask every time.
    /// They show the notice once per service (`TextServiceNotice`) and, for an unknown price,
    /// need the tick once per service (`UnknownPriceConsent`).
    /// Everything else asks before every run: pictures, video, voices, lip-sync, talking
    /// portraits, upscaling, quick actions, a sibling's paid operation (it can be a
    /// voice or a picture), and the Copilot's listening to a clip (`audioAnalysis`). No `default`:
    /// a new kind has to be decided here.
    public var isTextRequest: Bool {
        switch self {
        case .copilotMessage, .scriptChatMessage, .rewriteChatMessage, .rewrite, .sceneOrder, .analysis: true
        case .generation, .quickAction, .upscale, .lipsync, .talkingPortrait, .voice, .siblingOperation, .audioAnalysis: false
        }
    }
}

/// Who started a paid action.
public enum PaidActionOrigin: Sendable, Equatable {
    /// A click or key press in the app.
    case user
    /// The local agent API. `allowPaid` is the `"allowPaid": true` of the request, which is
    /// the confirmation: an agent is never shown a dialog it cannot answer.
    case agent(allowPaid: Bool)

    /// The origin of what an agent's request does: `allowPaid` only when the request's
    /// parameters have `"allowPaid": true` (a batch's is at its top and is handed to the steps
    /// that take it). Anything else, `"true"` and `1` included, is not a confirmation.
    public static func agent(request params: [String: JSONValue]) -> PaidActionOrigin {
        .agent(allowPaid: params["allowPaid"] == .bool(true))
    }
}

/// What to do with a paid action before it runs.
public enum PaidActionDecision: Sendable, Equatable {
    /// Show the confirmation: the price (or that it is unknown), the rule and the source.
    case confirm
    /// A text request to a service the user has not been told about yet: the notice "Skicka
    /// till <tjänst>?", which says what is sent (`TextServiceNotice`). `sendsImages`: the
    /// pictures that go with the text this time, nil when only text goes.
    case notice(PaidService, sendsImages: TextRequestPictures?)
    /// Run without asking (the agent sent `allowPaid`, or a text request the user has been told about).
    case run
    /// Don't run (an agent without `allowPaid`).
    case refuse(String)
}

/// What is known about a text request before it goes (`PaidActionPolicy.decide`).
public struct TextRequestGate: Sendable, Equatable {
    /// Where it goes; nil for a model on a local model server (Ollama), which bills nothing and
    /// gets no notice.
    public var service: PaidService?
    /// The pictures that go with the text, if any.
    public var pictures: TextRequestPictures?
    /// The notice for `service` has been shown and answered Skicka, with pictures when `pictures` is set.
    public var noticeShown: Bool
    /// The user has ticked "Priset är okänt – jag vill fortsätta ändå" for `service`.
    public var unknownPriceAccepted: Bool

    public init(service: PaidService?, pictures: TextRequestPictures? = nil, noticeShown: Bool, unknownPriceAccepted: Bool) {
        self.service = service
        self.pictures = pictures
        self.noticeShown = noticeShown
        self.unknownPriceAccepted = unknownPriceAccepted
    }
}

public enum PaidActionPolicy {
    /// `priceKnown`: false when the app cannot say what the action costs (no price for the
    /// model, or the prices are not read yet). An unknown price is never passed as if it were known.
    ///
    /// THE USER IS ASKED BEFORE EVERY PAID ACTION THAT IS NOT A TEXT REQUEST, ALSO WHEN THE
    /// PRICE IS KNOWN (decided 2026-11-19): a price shown on the control that starts it (the
    /// prompt bar's send button, "≈ $0,42") is not a confirmation. Nothing skips it.
    ///
    /// A TEXT REQUEST (`PaidActionKind.isTextRequest`, the owner's decision of 2026-11-25) does not ask every
    /// time. `text` is what is known about it:
    /// - a model on a local model server (`service` nil): runs, nothing is billed;
    /// - before the notice for its service is shown (or, when pictures go, before a notice that
    ///   said pictures go): `.notice`;
    /// - after it, at a known price: `.run`;
    /// - after it, at an unknown price: `.run` only when the tick for an unknown price is made
    /// for the service, else the dialog with the box (the series' shared rules). The line
    ///   that says the price is unknown is then shown by the send button and in the tool's pane.
    /// A text request without `text` is asked about like anything else.
    ///
    /// An agent is never shown anything: `allowPaid` decides, as before, and `allowUnknownPrice`
    /// is checked where the price is known (`UnknownPriceRule.agentRefusal`).
    public static func decide(_ kind: PaidActionKind, origin: PaidActionOrigin, priceKnown: Bool = true,
                              text: TextRequestGate? = nil) -> PaidActionDecision {
        switch origin {
        case .agent(let allowPaid):
            return allowPaid ? .run : .refuse("costs money and needs \"allowPaid\": true.")
        case .user:
            guard kind.isTextRequest, let text else { return .confirm }
            guard let service = text.service else { return .run }
            guard text.noticeShown else { return .notice(service, sendsImages: text.pictures) }
            return priceKnown || text.unknownPriceAccepted ? .run : .confirm
        }
    }
}

/// How the price of a paid action is worked out, from what the app knows before it runs.
public enum PaidPrice: Sendable, Hashable {
    /// Already known (or known to be unknown).
    case fixed(CostEstimate)
    /// Worked out by the caller for exactly what it sends (the prompt bar: its model, size,
    /// count, length, sound and reference pictures), with where the price is from and, for a
    /// price of the register, how it was worked out: the dialog shows the same lines as for any
    /// other price of the register.
    case quoted(CostEstimate, origin: PriceOrigin?, reckoned: ReckonedPrice?)
    /// ElevenLabs voices: at the register's price for the voice model (`price`, from
    /// `ModelCatalog.voiceModels`), else at the user's own price per 1 000 characters, unless the
    /// server states the model's price is unknown (`ownRate` false: Eleven v4, Text to Dialogue).
    case elevenLabs(characters: Int, price: ListedPrice? = nil, ownRate: Bool = true)
    /// A price in the series' shape for one call (a talking portrait: Hedra's per second at the
    /// resolution the server asks for); nil: unknown.
    case listed(ListedPrice?, PriceCall)
    /// An LLM call on the workspace's default model for `role`.
    case llm(ModelPriceBook.TextRole, inputCharacters: Int, outputCharacters: Int)
    /// A message to an assistant (the Copilot, the AI writer, the dramaturg): `inputCharacters`
    /// of the user's own (the message, the history, a screenplay), to which the server adds its
    /// system prompt and tool list (`TextCostBasis.fixedInputCharacters`), at the price the
    /// server's register knows for the model the message runs on. Unknown is unknown.
    case assistant(TextCostPurpose, inputCharacters: Int, outputCharacters: Int)
    /// `count` images on `modelId` (nil: the workspace's default image model).
    case images(modelId: String?, count: Int)
    /// The workspace's vision model looking at `images` pictures and answering with
    /// `outputCharacters`: the model's price per image plus the answer. Unknown without a
    /// per-image price (the image's share can't be guessed from text).
    case vision(images: Int, outputCharacters: Int)
    /// A provider model priced per run or per second of output (lip-sync, upscale): the
    /// generation catalog's price, or the discovered price per unit (`DiscoveredModel.Pricing`).
    case providerModel(modelId: String?, seconds: Double?)

    /// True when the estimate needs the workspace's `ModelPriceBook`.
    public var needsPriceBook: Bool {
        switch self {
        case .fixed, .quoted, .elevenLabs, .listed: false
        case .llm, .assistant, .images, .vision, .providerModel: true
        }
    }

    /// Where the price comes from and its date, when it is one model's listed price and the
    /// server says (`ImageModel.priceOrigin`). Nil for everything else and while the book loads.
    public func origin(book: ModelPriceBook?) -> PriceOrigin? {
        switch self {
        case .elevenLabs(_, let price?, _): return price.origin
        case .listed(let price?, _): return price.origin
        case .quoted(_, let origin, _): return origin
        default: break
        }
        guard let book else { return nil }
        switch self {
        case .images(let modelId, _):
            return book.imageModel(modelId)?.priceOrigin
        case .providerModel(let modelId?, _):
            return book.catalog.lipsyncModels?.first { $0.id == modelId }?.price?.origin
                ?? book.catalog.videoModels.first { $0.id == modelId }?.priceOrigin ?? book.catalog.models.first { $0.id == modelId }?.priceOrigin
        case .assistant(let purpose, _, _):
            return book.textCosts?.basis(purpose)?.price?.origin
        default:
            return nil
        }
    }

    /// How a price of the register was worked out for this action: the provider's rule and the
    /// parameters (`ReckonedPrice`), for the lines under the price in the dialog. Nil for a
    /// price from a list or the user's own, an unknown one, and while the book loads.
    public func reckoning(book: ModelPriceBook?) -> ReckonedPrice? {
        switch self {
        case .elevenLabs(let characters, let price?, _): return price.reckon(PriceCall(characters: characters))
        case .listed(let price?, let call): return price.reckon(call)
        case .quoted(_, _, let reckoned): return reckoned
        case .images(let modelId, let count): return book?.imageModel(modelId)?.price?.reckon(PriceCall(images: count))
        case .providerModel(let modelId?, let seconds):
            guard let book else { return nil }
            if let price = book.catalog.lipsyncModels?.first(where: { $0.id == modelId })?.price { return price.reckon(PriceCall(seconds: seconds)) }
            if let video = book.catalog.videoModels.first(where: { $0.id == modelId }), let price = video.price {
                return price.reckon(PriceCall(seconds: seconds.map { video.length(for: $0) }))
            }
            return book.catalog.models.first { $0.id == modelId }?.price?.reckon(PriceCall(images: 1))
        default: return nil
        }
    }

    /// The estimate, or nil while a needed price book is still loading.
    public func estimate(book: ModelPriceBook?, rates: CostRates = CostRates()) -> CostEstimate? {
        switch self {
        case .fixed(let estimate): return estimate
        case .quoted(let estimate, _, _): return estimate
        case .elevenLabs(let characters, let price, let ownRate): return .elevenLabs(characters: characters, price: price, rates: rates, ownRate: ownRate)
        case .listed(let price, let call):
            guard let price else { return .unknown }
            return CostEstimate.shown(price.reckon(call).map(CostEstimate.init(reckoned:)) ?? .unknown, origin: price.origin)
        case .llm(let role, let input, let output):
            return book?.llm(role, inputCharacters: input, outputCharacters: output)
        case .assistant(let purpose, let input, let output):
            return book?.assistant(purpose, inputCharacters: input, outputCharacters: output)
        case .images(let modelId, let count):
            return book?.image(modelId: modelId, count: count)
        case .vision(let images, let output):
            guard let book else { return nil }
            guard let pricing = book.textModel(for: .vision)?.pricing, let perImage = pricing.image, perImage >= 0 else { return .unknown }
            return .usd(perImage * Double(max(0, images))) + .llm(inputCharacters: 500, outputCharacters: output, pricing: pricing)
        case .providerModel(let modelId, let seconds):
            guard let book else { return nil }
            guard let modelId, !modelId.isEmpty else { return .unknown }
            return book.providerModel(modelId, seconds: seconds)
        }
    }
}

/// One paid action as the confirmation shows it.
public struct PaidAction: Sendable, Identifiable {
    public let id = UUID()
    public var kind: PaidActionKind
    /// The question, e.g. "Skala upp bilden 2×?".
    public var title: String
    /// What will run and where it is sent.
    public var detail: String
    public var price: PaidPrice
    /// For prices that need the workspace's price book.
    public var workspaceId: String?
    /// The verb on the confirming button ("Kör", "Skicka", "Generera").
    public var verb: String
    /// The provider key it cannot run without. Asked about before the confirmation
    /// (`ProviderKeyGate`): a missing key is said at once, with where to add it.
    public var needs: ProviderKeyNeed
    /// The model it runs on, when the caller knows it.
    public var modelId: String?
    /// The provider the catalogue lists `modelId` under, when the caller knows it.
    public var modelProvider: String?
    /// Who is paid, when it is not what `service` works out (a sibling app).
    public var explicitService: PaidService?
    /// The pictures a text request sends with the text (an analysis of pictures); nil for text alone.
    public var pictures: TextRequestPictures?

    /// The service the action pays: what "Priset är okänt – jag vill fortsätta ändå" is ticked
    /// for, once (`UnknownPriceConsent`). The model's provider when the caller knows it, else
    /// the first provider whose key would do, else the Flimmer server's own work.
    public var service: PaidService? {
        if let explicitService { return explicitService }
        if let modelProvider, !modelProvider.isEmpty { return .catalogProvider(modelProvider) }
        if case .anyOf(let providers) = needs, let first = providers.first { return .provider(first) }
        return .server
    }

    /// The service the user is asked about: for a text request, the service it goes to
    /// (`textService(book:)`), so that the notice and the tick for an unknown price are for the
    /// same service; for anything else `service`.
    public func service(book: ModelPriceBook?) -> PaidService? {
        guard kind.isTextRequest, explicitService == nil, (modelProvider ?? "").isEmpty else { return service }
        return textService(book: book) ?? service
    }

    /// Where a text request goes, for its notice: the service of the text model the workspace
    /// has chosen for the action's role (`needs(book:)`, `ProviderKeyNeed.text(model:)`);
    /// OpenRouter for pictures, which the vision calls always use. When the workspace names no
    /// model of another service, the server's own word on where it runs (`TextCosts`), else the
    /// first service whose key would do (OpenRouter). Nil for a model on a local model server
    /// (Ollama): nothing goes to a paid service, and nothing is billed.
    public func textService(book: ModelPriceBook?) -> PaidService? {
        if case .vision = price { return .provider(.openrouter) }
        if let role = textRole, ProviderKeyNeed.isLocalTextModel(book?.modelId(for: role)) { return nil }
        let need = needs(book: book)
        guard case .anyOf(let providers) = need, let first = providers.first else { return .server }
        if need == .text, let role = textRole, let said = book?.textCosts?.basis(role)?.provider, !said.isEmpty {
            return said.lowercased() == ProviderKeyNeed.localTextService ? nil : .catalogProvider(said)
        }
        return .provider(first)
    }

    /// The workspace's text model the action runs on, when it is text by a language model.
    public var textRole: ModelPriceBook.TextRole? {
        switch price {
        case .llm(let role, _, _): role
        case .assistant(let purpose, _, _): purpose.role
        default: nil
        }
    }

    /// `needs`, with the text model the workspace has chosen for the action's role: a model of
    /// another service needs that service's key (`ProviderKeyNeed.text(model:)`). Without the
    /// workspace's settings, or for anything but text, `needs` as it is.
    public func needs(book: ModelPriceBook?) -> ProviderKeyNeed {
        guard needs == .text, let role = textRole, let book else { return needs }
        return .text(model: book.modelId(for: role))
    }

    /// `needs`: by default what the kind always needs (`PaidActionKind.defaultNeed`).
    public init(_ kind: PaidActionKind, title: String, detail: String, price: PaidPrice,
                workspaceId: String? = nil, verb: String = PaidPriceText.run, needs: ProviderKeyNeed? = nil,
                modelId: String? = nil, modelProvider: String? = nil, service: PaidService? = nil,
                pictures: TextRequestPictures? = nil) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.price = price
        self.workspaceId = workspaceId
        self.verb = verb
        self.needs = needs ?? kind.defaultNeed
        self.modelId = modelId
        self.modelProvider = modelProvider
        self.explicitService = service
        self.pictures = pictures
    }
}

/// The words of the confirmation: "Kör (kostar ca $0,42)" and the price line.
public enum PaidPriceText {
    /// Shown whenever the app can't estimate the price. It starts with the words the user then
    /// has to accept (`unknownAcceptance`) before the action can run.
    public static var unknown: String { L("paid.price.unknown") }
    /// The box that must be ticked before an action with an unknown price can be confirmed.
    public static var unknownAcceptance: String { L("paid.price.unknownAcceptance") }
    public static var loading: String { L("paid.price.loading") }
    /// The confirming button's verb when the action names none ("Kör"), and the two other common ones.
    public static var run: String { L("paid.verb.run") }
    public static var generate: String { L("paid.verb.generate") }
    public static var send: String { L("paid.verb.send") }

    /// What an estimate comes to, for the texts below: free, under the smallest amount shown, or about an amount.
    private enum Amount {
        case free, under(String), about(String), atMost(String)
    }

    private static func value(_ estimate: CostEstimate, locale: Locale) -> Amount? {
        guard let value = estimate.usd else { return nil }
        if value <= 0 { return .free }
        if estimate.isUpperBound { return .atMost(CostEstimate.format(max(value, 0.01), locale: locale)) }
        if value < 0.005 { return .under(CostEstimate.format(0.01, locale: locale)) }
        return .about(CostEstimate.format(value, locale: locale))
    }

    /// The amount alone, in US dollars: "ca $0,42", "under $0,01", "gratis", or nil when unknown.
    public static func amount(_ estimate: CostEstimate, locale: Locale = Localization.locale) -> String? {
        switch value(estimate, locale: locale) {
        case nil: nil
        case .free: L("cost.free.lowercase")
        case .under(let amount): L("paid.amount.under", amount)
        case .about(let amount): L("paid.amount.about", amount)
        case .atMost(let amount): L("paid.amount.atMost", amount)
        }
    }

    /// Under an upper bound (`CostEstimate.atMost`, a price per megapixel): why it is one; for a
    /// bound with an amount without rounding beside it (SD 3.5), that fal says nothing of rounding.
    public static var atMostNote: String { L("price.atMost.note") }
    /// Under a price whose resolution was chosen from the size (Wan 2.5): Flimmer's rule, which fal does not state.
    public static var resolutionNote: String { L("price.resolutionFromSize.note") }
    public static func atMostNote(_ estimate: CostEstimate) -> String {
        estimate.unroundedUSD != nil ? L("price.atMost.note.unrounded") : atMostNote
    }

    /// The confirming button: "Kör (kostar ca $0,42)", "Kör (gratis)", "Kör (priset är okänt)",
    /// or just "Kör" while the price is loading (nil).
    public static func button(_ estimate: CostEstimate?, verb: String = PaidPriceText.run, locale: Locale = Localization.locale) -> String {
        guard let estimate else { return verb }
        switch value(estimate, locale: locale) {
        case nil: return L("paid.button.unknown", verb)
        case .free: return L("paid.button.free", verb)
        case .under(let amount): return L("paid.button.under", verb, amount)
        case .about(let amount): return L("paid.button.about", verb, amount)
        case .atMost(let amount): return L("paid.button.atMost", verb, amount)
        }
    }

    /// The line under a known price: where it comes from and how old it is.
    public static func origin(_ origin: PriceOrigin, locale: Locale = Localization.locale) -> String {
        let date = origin.date.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)) }
        if origin.isTable {
            guard let date else { return L("paid.origin.table") }
            return L("paid.origin.table.dated", date)
        }
        if origin.isOperator { return L("paid.origin.environment") }
        if let page = origin.pageURL {
            // The provider's own price page, as the register read it: its address without "www.", and the day.
            let host = (page.host ?? page.absoluteString).replacingOccurrences(of: "www.", with: "")
            let place = host + page.path
            guard let date else { return L("paid.origin.page", place) }
            return L("paid.origin.page.dated", place, date)
        }
        let name = ProviderName.keyProvider(for: origin.source)?.title ?? origin.source
        guard let date else { return L("paid.origin.provider", name) }
        return L("paid.origin.provider.dated", name, date)
    }

    /// The provider's rule under a price of the register: "Leverantörens regel: ”…”".
    public static func rule(_ rule: String) -> String { L("price.rule", rule) }

    /// How the price was worked out: "Räknat: 8 s à 0,40 US$ per sekund (ljud på)."
    public static func calculation(_ reckoned: ReckonedPrice) -> String { L("price.calculation", reckoned.calculation) }

    /// The caption under the box: what ticking it means for `service` from now on.
    public static func unknownRememberNote(_ service: PaidService) -> String { L("paid.unknown.rememberNote", service.displayName) }
    /// Shown in place of the box when the tick is already made for `service`.
    public static func unknownAcceptedNote(_ service: PaidService) -> String { L("paid.unknown.acceptedNote", service.displayName) }

    /// Whether the dialog may be confirmed: never while the price is being read, and for an
    /// unknown price only after the user ticked `unknownAcceptance`.
    public static func canConfirm(_ estimate: CostEstimate?, acceptedUnknown: Bool) -> Bool {
        guard let estimate else { return false }
        return estimate != .unknown || acceptedUnknown
    }

    /// The price line: "Uppskattat pris: ca $0,42.", the unknown text, or the loading text.
    public static func summary(_ estimate: CostEstimate?, locale: Locale = Localization.locale) -> String {
        guard let estimate else { return loading }
        switch value(estimate, locale: locale) {
        case nil: return unknown
        case .free: return L("paid.summary.free")
        case .under(let amount): return L("paid.summary.under", amount)
        case .about(let amount): return L("paid.summary.about", amount)
        case .atMost(let amount):
            if let unrounded = estimate.unroundedUSD {
                return L("paid.summary.atMost.unrounded", amount, CostEstimate.formatSmall(unrounded, locale: locale))
            }
            return L("paid.summary.atMost", amount)
        }
    }
}

// MARK: - What the server runs (for the estimates)

public extension WorkflowType {
    /// A quick action makes this many images (`numVariants` defaults to 6 on the server, and
    /// every workflow has at least six variants; `server/src/services/workflows/engine.ts`).
    static let imagesPerRun = 6
    /// The model the server uses when the request names none (`server/src/routes/workflows.ts`).
    static let serverDefaultModel = "fal-ai/flux/dev"
}

public enum UpscaleModel {
    /// What `POST /api/ai/upscale` runs (`server/src/routes/upscale.ts`).
    public static let id = "fal-ai/esrgan"
}

public extension ModelPriceBook {
    /// A provider model priced like the server records it (`calculateFalCost` in
    /// `server/src/services/ai/fal-pricing.ts`): a video or image model's catalog price, else
    /// the discovered price per unit — per second times `seconds`, per video/image/request once.
    /// Unknown when no price is listed or the unit isn't one of those.
    func providerModel(_ modelId: String, seconds: Double?) -> CostEstimate {
        // A lip-sync model of the register: fal's price per minute, or up to 40 s and then per second.
        if let lipsync = catalog.lipsyncModels?.first(where: { $0.id == modelId }), let price = lipsync.price {
            return .shown(price.reckon(PriceCall(seconds: seconds)).map(CostEstimate.init(reckoned:)) ?? .unknown, origin: price.origin)
        }
        if let video = catalog.videoModels.first(where: { $0.id == modelId }), video.price != nil || video.costPerGeneration != nil || video.costPerSecond != nil {
            return .shownVideo(video, seconds: seconds)
        }
        if let image = catalog.models.first(where: { $0.id == modelId }), image.price != nil || image.costPerImage != nil {
            return .shownImage(image)
        }
        guard let pricing = textModels.first(where: { $0.id == modelId })?.pricing,
              let unitPrice = pricing.unitPrice, unitPrice >= 0 else { return .unknown }
        switch pricing.unit?.lowercased() {
        case "second", "seconds", "sec", "s":
            guard let seconds, seconds > 0 else { return .unknown }
            return .usd(unitPrice * seconds)
        case "video", "image", "generation", "request", "run":
            return .usd(unitPrice)
        default:
            return .unknown
        }
    }
}

// MARK: - The paid actions

public extension PaidAction {
    /// Extra input a server from before the text-cost list adds around a conversation message
    /// (system prompt, project context), in characters: the old assumption, used only when the
    /// server does not say (`TextCostBasis.fixedInputCharacters`).
    static let conversationContextCharacters = 3_000

    /// An image or video from the prompt bar whose price the app cannot say: the send button
    /// shows no price then, and the dialog says the price is unknown.
    /// `unsourced`: the server does list a price for the model, but one without a source and a
    /// date (its fixed table), which the window treats as unknown: the dialog says that, not
    /// that the server has no price.
    /// `onlyWithoutReferences`: the model's price is for a call without reference pictures (its
    /// page's endpoint takes none: Nano Banana, FLUX Dev) and is known then, and this call sends
    /// some (a selected canvas picture goes along as a reference): the dialog says the price is
    /// known without them and not with them, not that the server has no price.
    static func generationWithoutPrice(modelName: String, modelId: String?, modelProvider: String? = nil, isVideo: Bool, workspaceId: String,
                                       unsourced: Bool = false, onlyWithoutReferences: Bool = false) -> PaidAction {
        let detail = onlyWithoutReferences ? L("paid.generation.detail.onlyWithoutReferences", modelName)
            : unsourced ? L("paid.generation.detail.unsourced", modelName) : L("paid.generation.detail", modelName)
        return PaidAction(.generation, title: isVideo ? L("paid.generation.title.video", modelName) : L("paid.generation.title.image", modelName),
                          detail: detail,
                          price: .fixed(.unknown), workspaceId: workspaceId, verb: PaidPriceText.generate,
                          needs: modelId.map { .model($0, catalogProvider: modelProvider) }, modelId: modelId, modelProvider: modelProvider)
    }

    /// Images from the prompt bar on `model`, at the price the send button shows for exactly
    /// what is sent (`CostEstimate.shownImage`): asked about like every other paid action, with
    /// the price, how it was worked out, the provider's rule and where it is from. A price the
    /// window counts as unknown gives `generationWithoutPrice`.
    static func imageGeneration(model: ImageModel?, count: Int, width: Int?, height: Int?, references: Int,
                                workspaceId: String) -> PaidAction {
        let name = model?.name ?? L("paid.generation.selectedModel")
        let shown = CostEstimate.shownImage(model, count: count, width: width, height: height, references: references)
        guard shown != .unknown else {
            let listed = CostEstimate.image(model, count: count, width: width, height: height, references: references)
            // Priced only without reference pictures, and known that way, while this sends some.
            let onlyWithout = references > 0 && model?.price?.referencePictures == false
                && CostEstimate.shownImage(model, count: count, width: width, height: height, references: 0) != .unknown
            return generationWithoutPrice(modelName: name, modelId: model?.id, modelProvider: model?.provider, isVideo: false,
                                          workspaceId: workspaceId, unsourced: listed != .unknown, onlyWithoutReferences: onlyWithout)
        }
        let reckoned = model?.price?.reckon(PriceCall(images: count, width: width, height: height, referencePictures: references))
        return generation(name: name, model: model?.id, provider: model?.provider, isVideo: false, workspaceId: workspaceId,
                          price: .quoted(shown, origin: model?.priceOrigin, reckoned: reckoned))
    }

    /// A video from the prompt bar on `model`, `seconds` long (the length asked for), at the
    /// price the send button shows (`CostEstimate.shownVideo`); as `imageGeneration`.
    static func videoGeneration(model: VideoModel?, seconds: Double, width: Int?, height: Int?, audio: Bool?,
                                workspaceId: String) -> PaidAction {
        let name = model?.name ?? L("paid.generation.selectedModel")
        let shown = CostEstimate.shownVideo(model, seconds: seconds, width: width, height: height, audio: audio)
        guard shown != .unknown else {
            let listed = CostEstimate.video(model, seconds: seconds, width: width, height: height, audio: audio)
            return generationWithoutPrice(modelName: name, modelId: model?.id, modelProvider: model?.provider, isVideo: true,
                                          workspaceId: workspaceId, unsourced: listed != .unknown)
        }
        let asked = model.map { $0.length(for: seconds) } ?? seconds
        let reckoned = model?.price?.reckon(PriceCall(width: width, height: height, seconds: asked, audio: audio))
        return generation(name: name, model: model?.id, provider: model?.provider, isVideo: true, workspaceId: workspaceId,
                          price: .quoted(shown, origin: model?.priceOrigin, reckoned: reckoned))
    }

    private static func generation(name: String, model: String?, provider: String?, isVideo: Bool, workspaceId: String,
                                   price: PaidPrice) -> PaidAction {
        PaidAction(.generation, title: isVideo ? L("paid.generation.title.video", name) : L("paid.generation.title.image", name),
                   detail: L("paid.generation.detail.known", name), price: price, workspaceId: workspaceId, verb: PaidPriceText.generate,
                   needs: model.map { .model($0, catalogProvider: provider) }, modelId: model, modelProvider: provider)
    }

    /// A canvas quick action: `WorkflowType.imagesPerRun` images on `modelId` (nil: the
    /// server's own default, `WorkflowType.serverDefaultModel`).
    static func quickAction(_ type: WorkflowType, modelId: String?, workspaceId: String, modelProvider: String? = nil) -> PaidAction {
        let model = (modelId ?? "").isEmpty ? WorkflowType.serverDefaultModel : modelId!
        return PaidAction(.quickAction, title: L("paid.quickAction.title", type.title),
                          detail: L("paid.quickAction.detail", count: WorkflowType.imagesPerRun, model),
                          price: .images(modelId: model, count: WorkflowType.imagesPerRun), workspaceId: workspaceId,
                          needs: .model(model), modelId: model, modelProvider: modelProvider)
    }

    static func upscale(scale: Int, workspaceId: String) -> PaidAction {
        PaidAction(.upscale, title: L("paid.upscale.title", String(scale)),
                   detail: L("paid.upscale.detail", UpscaleModel.id),
                   price: .providerModel(modelId: UpscaleModel.id, seconds: nil), workspaceId: workspaceId)
    }

    /// `modelId`: the workspace's default lip-sync model; `seconds`: the shot's length, which
    /// per-second models are billed by. `uploadAccess`: how the workspace has the server upload
    /// the two files (`FalUploadAccess`). The dialog says, every time and so also the first,
    /// where the video and the sound go and what becomes of them there (`FalPrivacyText`).
    static func lipsync(shotName: String, audioName: String, modelId: String, seconds: Double, workspaceId: String,
                        uploadAccess: FalUploadAccess) -> PaidAction {
        PaidAction(.lipsync, title: L("paid.lipsync.title", shotName),
                   // Three whole sentences, one after the other.
                   detail: [L("paid.lipsync.detail.upload", audioName, String(Int(seconds.rounded())), modelId),
                            FalPrivacyText.lipsyncNotice(uploadAccess), L("paid.lipsync.detail.newTake")].joined(separator: " "),
                   price: .providerModel(modelId: modelId, seconds: seconds), workspaceId: workspaceId,
                   modelId: modelId)
    }

    /// A talking portrait, at the register's price for the model (`price`: Hedra's page, per second
    /// at the resolution the server asks for) for the shot's length; nil: unknown, and the dialog
    /// says so. The dialog says, every time, what is uploaded to Hedra and what Hedra's rules
    /// allow (rule 7 and 8).
    static func talkingPortrait(shotName: String, audioName: String, modelName: String, seconds: Double, workspaceId: String,
                                price: ListedPrice? = nil) -> PaidAction {
        PaidAction(.talkingPortrait, title: L("paid.portrait.title", shotName),
                   detail: [L("paid.portrait.detail.upload", audioName, String(Int(seconds.rounded())), modelName),
                            L("hedra.keyNote"), L("paid.lipsync.detail.newTake")].joined(separator: " "),
                   price: price.map { .listed($0, PriceCall(seconds: seconds)) } ?? .fixed(.unknown), workspaceId: workspaceId)
    }

    /// The server runs this on its own default text model, which the app can't see, so the
    /// price is unknown (`server/src/routes/schedule.ts`, `callLLM` without a model).
    static func sceneOrder(day: Int, sceneCount: Int) -> PaidAction {
        PaidAction(.sceneOrder, title: L("paid.sceneOrder.title", String(day)),
                   detail: L("paid.sceneOrder.detail", count: sceneCount),
                   price: .fixed(.unknown))
    }

    static func rewrite(characters: Int, instructionCharacters: Int, workspaceId: String) -> PaidAction {
        PaidAction(.rewrite, title: L("paid.rewrite.title"),
                   detail: L("paid.rewrite.detail", characters.formatted(.number.locale(Localization.locale))),
                   price: .llm(.script, inputCharacters: characters + instructionCharacters + 1_000, outputCharacters: max(characters, 500)),
                   workspaceId: workspaceId)
    }

    static func copilotMessage(characters: Int, historyCharacters: Int, workspaceId: String) -> PaidAction {
        PaidAction(.copilotMessage, title: L("paid.copilot.title"),
                   detail: L("paid.copilot.detail"),
                   price: .assistant(.chat, inputCharacters: characters + historyCharacters, outputCharacters: 1_500),
                   workspaceId: workspaceId, verb: PaidPriceText.send)
    }

    /// Sibling operations the sibling marks as paid. The sibling's own pricing applies
    /// (the series' shared rules), and `allowPaid` is only sent after this confirmation. `price`: the sum
    /// of what the sibling's operation list states for them (US$), or unknown when any of them
    /// has no known price there (`SiblingOperation.priceKnown`); then `allowUnknownPrice` goes
    /// with the request only once the user has ticked the box for THAT sibling.
    static func siblingOperation(_ sibling: Sibling, operations: [String], price: CostEstimate = .unknown) -> PaidAction {
        PaidAction(.siblingOperation, title: L("paid.sibling.title", operations.joined(separator: ", "), sibling.displayName),
                   // The number is not written out, so the two forms are two keys.
                   detail: operations.count == 1 ? L("paid.sibling.detail.one", sibling.displayName) : L("paid.sibling.detail.many", sibling.displayName),
                   price: .fixed(price), service: .sibling(sibling))
    }

    /// The Copilot's listening to one segment of a clip (`AudioAnalysisRequest`): the clip by name,
    /// the segment's length, where the sound goes and who pays, and the price with its source, or
    /// that it is not known in advance. Avbryt lets the Copilot go on without it.
    static func audioAnalysis(_ request: AudioAnalysisRequest) -> PaidAction {
        let seconds = Localization.number(request.seconds, fractionDigits: 0...1)
        let paidBy = request.paidBy == "own_key" ? audioAnalysisOwnKey(request.service) : L("paid.audioAnalysis.paidBy.server")
        return PaidAction(.audioAnalysis, title: L("paid.audioAnalysis.title", request.clipName),
                          detail: [L("paid.audioAnalysis.detail", seconds, request.clipName,
                                     Localization.number(request.startTime, fractionDigits: 0...1), Localization.number(request.endTime, fractionDigits: 0...1),
                                     request.service, request.modelProvider, request.model),
                                   paidBy, L("paid.audioAnalysis.cancel")].joined(separator: " "),
                          price: request.price.map { .listed($0, PriceCall(seconds: request.seconds)) } ?? .fixed(.unknown),
                          verb: L("paid.audioAnalysis.verb"), modelId: request.model,
                          service: .catalogProvider(request.service))
    }

    /// Whose key pays for the listening in local mode: the user's own key for the service the
    /// request names, by the register's name for it ("OpenRouter", "fal.ai"), or the name as the
    /// request gives it for a service the register does not know; "your own key" when it names none.
    static func audioAnalysisOwnKey(_ service: String) -> String {
        let said = service.trimmingCharacters(in: .whitespaces)
        guard !said.isEmpty else { return L("paid.audioAnalysis.paidBy.ownKey") }
        return L("paid.audioAnalysis.paidBy.ownKeyNamed", ProviderName.keyProvider(for: said)?.title ?? said)
    }

    static func scriptChatMessage(characters: Int, historyCharacters: Int, workspaceId: String) -> PaidAction {
        PaidAction(.scriptChatMessage, title: L("paid.scriptChat.title"),
                   detail: L("paid.scriptChat.detail"),
                   price: .assistant(.script, inputCharacters: characters + historyCharacters, outputCharacters: 2_000),
                   workspaceId: workspaceId, verb: PaidPriceText.send)
    }

    static func rewriteChatMessage(characters: Int, scriptCharacters: Int, historyCharacters: Int, workspaceId: String) -> PaidAction {
        PaidAction(.rewriteChatMessage, title: L("paid.rewriteChat.title"),
                   detail: L("paid.rewriteChat.detail", scriptCharacters.formatted(.number.locale(Localization.locale))),
                   price: .assistant(.dramaturg, inputCharacters: characters + scriptCharacters + historyCharacters, outputCharacters: 2_000),
                   workspaceId: workspaceId, verb: PaidPriceText.send)
    }

    /// An analysis that sends `characters` of text to the workspace's model for `role`.
    static func analysis(title: String, detail: String, role: ModelPriceBook.TextRole = .script, characters: Int,
                         answerCharacters: Int = 3_000, workspaceId: String) -> PaidAction {
        PaidAction(.analysis, title: title, detail: detail,
                   price: .llm(role, inputCharacters: characters + 1_000, outputCharacters: answerCharacters), workspaceId: workspaceId)
    }

    /// The workspace's vision model describing `images` pictures: a text request that sends
    /// pictures (`pictures`: which, for the notice).
    /// `needs`: OpenRouter, which the vision calls always use; `.none` where the picture is
    /// taken without a description when there is no key (an attachment in the script chat).
    static func imageAnalysis(title: String, detail: String, images: Int = 1, pictures: TextRequestPictures, workspaceId: String,
                              needs: ProviderKeyNeed = .vision) -> PaidAction {
        PaidAction(.analysis, title: title, detail: detail, price: .vision(images: images, outputCharacters: 1_500), workspaceId: workspaceId,
                   needs: needs, pictures: pictures)
    }

    /// ElevenLabs voices for `characters` of text, at the voice model's price (`price`, the
    /// register's; nil: the user's own where `ownRate`, else unknown).
    static func voices(title: String, detail: String, characters: Int, price: ListedPrice? = nil, ownRate: Bool = true,
                       verb: String = PaidPriceText.generate) -> PaidAction {
        PaidAction(.voice, title: title, detail: detail, price: .elevenLabs(characters: characters, price: price, ownRate: ownRate), verb: verb)
    }
}
