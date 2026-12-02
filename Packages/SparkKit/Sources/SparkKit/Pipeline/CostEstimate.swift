import Foundation

/// The user's own ElevenLabs price (stored in `UserDefaults` under the key below); an estimate,
/// not billing data.
///
/// ElevenLabs' price is the server's register's since 2026-11-19 (its API page: "$0.08 per
/// 1,000 characters", in US dollars and not credits, the same under every plan), and goes with
/// the voice model (`ModelCatalog.voiceModels`). The user's own price is used only where the
/// server states none (a server from before); without either the price is unknown (the
/// series' shared rules). There is no default: it used to be an assumed 0.30 US$ per 1 000
/// characters, which nothing stated.
///
/// Every price is shown in US dollars, the provider's own figure (the owner's decision,
/// 2026-12-02): there is no exchange rate and no currency setting. The settings the app had for
/// them (`retiredDefaultsKeys`) are never read again and are removed at launch.
public struct CostRates: Sendable, Hashable {
    /// Rough text length of one LLM token.
    public static let charactersPerToken = 4.0

    public static let elevenLabsDefaultsKey = "cost.elevenLabsUSDPer1000Characters"
    /// What earlier versions stored: the dollar rate in kronor (`cost.usdToSEK`) and the currency
    /// prices were shown in (`cost.currency`, "sek" or "usd"). Nothing reads them.
    public static let retiredDefaultsKeys = ["cost.usdToSEK", "cost.currency"]

    /// The user's own ElevenLabs price in US dollars per 1 000 characters; nil until entered.
    public var elevenLabsUSDPer1000Characters: Double?

    public init(elevenLabsUSDPer1000Characters: Double? = nil) {
        self.elevenLabsUSDPer1000Characters = elevenLabsUSDPer1000Characters.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }

    /// The stored rate; a missing or non-positive ElevenLabs price is none.
    public init(defaults: UserDefaults) {
        let elevenLabs = defaults.double(forKey: Self.elevenLabsDefaultsKey)
        self.init(elevenLabsUSDPer1000Characters: elevenLabs > 0 ? elevenLabs : nil)
    }

    public func save(to defaults: UserDefaults) {
        if let elevenLabsUSDPer1000Characters { defaults.set(elevenLabsUSDPer1000Characters, forKey: Self.elevenLabsDefaultsKey) }
        else { defaults.removeObject(forKey: Self.elevenLabsDefaultsKey) }
    }

    /// Removes the retired dollar rate and currency setting (`retiredDefaultsKeys`), whatever
    /// they hold; the ElevenLabs price is kept.
    public static func forgetRetiredSettings(in defaults: UserDefaults) {
        for key in retiredDefaultsKeys { defaults.removeObject(forKey: key) }
    }
}

/// An estimated price of a paid run, in US dollars, or unknown when a price is missing.
public enum CostEstimate: Sendable, Hashable {
    case usd(Double)
    /// At most this many US dollars: the real price may be lower (a price per megapixel, whose
    /// megapixel fal does not define). Shown as "högst …" / "at most …";
    /// `unrounded`: what one call comes to without rounding, where the page says nothing of it
    /// (SD 3.5), shown beside the bound. A sum or a batch keeps the bound alone.
    case atMost(Double, unrounded: Double? = nil)
    case unknown

    /// A price of the register worked out for one call: `atMost` when that is an upper bound.
    public init(reckoned: ReckonedPrice) {
        self = reckoned.bound == .atMost ? .atMost(reckoned.usd, unrounded: reckoned.unrounded) : .usd(reckoned.usd)
    }

    /// True for an upper bound (`atMost`).
    public var isUpperBound: Bool {
        if case .atMost = self { return true }
        return false
    }

    public static let free = CostEstimate.usd(0)

    /// The amount in US dollars (an upper bound's too); nil when unknown.
    public var usd: Double? {
        switch self {
        case .usd(let value), .atMost(let value, _): return value
        case .unknown: return nil
        }
    }

    // MARK: Estimators

    /// ElevenLabs voices: billed per character, at the register's price for the voice model
    /// (`price`, per 1 000 characters); where the server states none, at the user's own price
    /// (`CostRates`); else unknown.
    /// `ownRate`: whether the user's own price may stand in when `price` is nil (false when the
    /// server states the voice model's price is unknown: `VoiceModels.ownPriceApplies`).
    public static func elevenLabs(characters: Int, price: ListedPrice? = nil, rates: CostRates = CostRates(), ownRate: Bool = true) -> CostEstimate {
        if let price {
            guard characters > 0 else { return .free }
            return price.reckon(PriceCall(characters: characters)).map(CostEstimate.init(reckoned:)) ?? .unknown
        }
        guard ownRate, let rate = rates.elevenLabsUSDPer1000Characters else { return .unknown }
        return .usd(Double(max(0, characters)) / 1000 * rate)
    }

    /// Rough token count of a text: characters / 4, rounded up.
    public static func tokens(forCharacters characters: Int) -> Int {
        Int((Double(max(0, characters)) / CostRates.charactersPerToken).rounded(.up))
    }

    /// Price in US dollars per token. Catalog prices are per token (OpenRouter, e.g. 3e-06);
    /// anything above one cent can only be a per-million-tokens price. Negative means "varies".
    static func perToken(_ price: Double?) -> Double? {
        guard let price, price >= 0 else { return nil }
        return price > 0.01 ? price / 1_000_000 : price
    }

    /// An LLM call that sends `inputCharacters` and is expected to answer with
    /// `outputCharacters`. Unknown without a prompt price; a missing completion price is
    /// taken to be the prompt price.
    public static func llm(inputCharacters: Int, outputCharacters: Int = 0, pricing: DiscoveredModel.Pricing?) -> CostEstimate {
        guard let input = perToken(pricing?.prompt) else { return .unknown }
        let output = perToken(pricing?.completion) ?? input
        return .usd(Double(tokens(forCharacters: inputCharacters)) * input + Double(tokens(forCharacters: outputCharacters)) * output)
    }

    /// Image generations. A model with a price in the series' shape is priced by it
    /// (`ListedPrice.reckon`): per picture, or per started megapixel of `width` × `height`, and
    /// only for the call with or without the `references` its page's endpoint is for; a size or
    /// a number of references it needs and is not given makes it unknown. Else, from a server
    /// from before, `costPerImage`: per-image prices under a tenth of a cent (other than 0) are
    /// really per-token prices of catalog models and count as unknown, as in the prompt bar.
    public static func image(_ model: ImageModel?, count: Int = 1, width: Int? = nil, height: Int? = nil, references: Int? = nil) -> CostEstimate {
        if let price = model?.price {
            guard count > 0 else { return .free }
            return price.reckon(PriceCall(images: count, width: width, height: height, referencePictures: references)).map(CostEstimate.init(reckoned:)) ?? .unknown
        }
        guard let unit = model?.costPerImage, unit == 0 || unit >= 0.001 else { return .unknown }
        return .usd(unit * Double(max(0, count)))
    }

    /// Video clips. A model with a price in the series' shape is priced by it for the length
    /// that will be asked for (`VideoModel.length`), with the sound and the resolution the server
    /// sends (`ListedPrice.call`). Else, from a server from before: a model billed by length
    /// (`costPerSecond`) costs that times `seconds`; without a length its price is unknown,
    /// never a guess at one. Else the model's price per clip; a model with neither has an
    /// unknown price.
    /// `width` × `height`: the size asked for, which a resolution can follow (Wan 2.5); `audio`:
    /// the sound asked for (Veo 3's choice; nil: what the server sends, sound on).
    public static func video(_ model: VideoModel?, count: Int = 1, seconds: Double? = nil, width: Int? = nil, height: Int? = nil,
                             audio: Bool? = nil) -> CostEstimate {
        if let model, let price = model.price {
            guard count > 0 else { return .free }
            let asked = seconds.map { model.length(for: $0) }
            return price.reckon(PriceCall(width: width, height: height, seconds: asked, audio: audio)).map { CostEstimate(reckoned: $0).times(count) } ?? .unknown
        }
        if let perSecond = model?.costPerSecond, perSecond >= 0 {
            // The length that is asked for: one the model takes (`VideoModel.length`).
            let seconds = seconds.flatMap { s in model.map { $0.length(for: s) } ?? s }
            guard let seconds, seconds > 0 else { return model?.costPerGeneration.flatMap { $0 >= 0 ? .usd($0 * Double(max(0, count))) : nil } ?? .unknown }
            return .usd(perSecond * seconds * Double(max(0, count)))
        }
        guard let unit = model?.costPerGeneration, unit >= 0 else { return .unknown }
        return .usd(unit * Double(max(0, count)))
    }

    // MARK: What the window shows

    /// IN THE WINDOW a price counts as known only when it has a real source and a date
    /// (`PriceOrigin.isSourced`; the series' shared rules: every price in a register has a
    /// source and a date). The server's fixed table has neither yet, and a server from before
    /// the fields says nothing at all: such a price is shown and asked about as UNKNOWN (the
    /// paid dialog, the marks in menus, the prompt bar), until the table has a real source.
    /// The agent API states the price as the server has it (`image`, `video` above).
    public static func shown(_ estimate: CostEstimate, origin: PriceOrigin?) -> CostEstimate {
        guard estimate != .unknown else { return .unknown }
        return origin?.isSourced == true ? estimate : .unknown
    }

    /// `image` as the window shows it.
    public static func shownImage(_ model: ImageModel?, count: Int = 1, width: Int? = nil, height: Int? = nil, references: Int? = nil) -> CostEstimate {
        shown(image(model, count: count, width: width, height: height, references: references), origin: model?.priceOrigin)
    }

    /// `video` as the window shows it.
    public static func shownVideo(_ model: VideoModel?, count: Int = 1, seconds: Double? = nil, width: Int? = nil, height: Int? = nil,
                                  audio: Bool? = nil) -> CostEstimate {
        shown(video(model, count: count, seconds: seconds, width: width, height: height, audio: audio), origin: model?.priceOrigin)
    }

    /// The sum; unknown if either part is, and at most (an upper bound) if either part is.
    public static func + (a: CostEstimate, b: CostEstimate) -> CostEstimate {
        guard let x = a.usd, let y = b.usd else { return .unknown }
        return a.isUpperBound || b.isUpperBound ? .atMost(x + y) : .usd(x + y)
    }

    public func times(_ count: Int) -> CostEstimate {
        guard let value = usd else { return .unknown }
        let total = value * Double(max(0, count))
        return isUpperBound ? .atMost(total) : .usd(total)
    }

    // MARK: Display
    //
    // Every amount is in US dollars, the provider's own price, with no exchange rate (the owner's
    // decision, 2026-12-02): "$" before a number written as the region writes numbers
    // ("$0,04" on a Swedish Mac, "$0.04" on an American one). Nothing here can write another
    // currency (`CostCurrencyTests`).

    /// The amount without rounding beside an upper bound (SD 3.5); nil for any other.
    public var unroundedUSD: Double? {
        guard case .atMost(_, let unrounded?) = self else { return nil }
        return unrounded
    }

    /// A small amount with three decimals under one ($0,068), else as `format`.
    public static func formatSmall(_ value: Double, locale: Locale = Localization.locale) -> String {
        format(value, locale: locale, fractionDigits: abs(value) < 1 ? 3 : nil)
    }

    /// "≈ $0,12", "< $0,01", "högst $0,52" (an upper bound), "Gratis" or "kostnad okänd".
    public func label(locale: Locale = Localization.locale) -> String {
        guard let value = usd else { return L("cost.unknown") }
        if value <= 0 { return L("cost.free") }
        if isUpperBound {
            let bound = Self.format(max(value, 0.01), locale: locale)
            if let unrounded = unroundedUSD {
                return L("cost.atMost.unrounded", bound, Self.formatSmall(unrounded, locale: locale))
            }
            return L("cost.atMost", bound)
        }
        if value < 0.005 { return "< \(Self.format(0.01, locale: locale))" }
        return "≈ \(Self.format(value, locale: locale))"
    }

    /// True when the run costs money or might (unknown price); false only when it is free.
    public var isPaid: Bool { usd.map { $0 > 0 } ?? true }

    /// Spoken form for VoiceOver: "kostar ungefär $0,42", "gratis" or "kostnaden är okänd".
    public func spokenLabel(locale: Locale = Localization.locale) -> String {
        guard let value = usd else { return L("cost.spoken.unknown") }
        if value <= 0 { return L("cost.free.lowercase") }
        if isUpperBound {
            let bound = Self.format(max(value, 0.01), locale: locale)
            if let unrounded = unroundedUSD {
                return L("cost.spoken.atMost.unrounded", bound, Self.formatSmall(unrounded, locale: locale))
            }
            return L("cost.spoken.atMost", bound)
        }
        if value < 0.005 { return L("cost.spoken.under", Self.format(0.01, locale: locale)) }
        return L("cost.spoken.about", Self.format(value, locale: locale))
    }

    /// Short marker for a menu item that costs money: "≈ $0,42", "Kostar" when the price
    /// is unknown, and nil when it is free.
    public func menuBadge(locale: Locale = Localization.locale) -> String? {
        guard let value = usd else { return L("cost.menuBadge.unknown") }
        return value <= 0 ? nil : label(locale: locale)
    }

    /// Price per unit for a model list: "≈ $0,42/bild", "gratis" or nil when unknown.
    public func unitLabel(per unit: String, locale: Locale = Localization.locale) -> String? {
        guard let value = usd else { return nil }
        return value <= 0 ? L("cost.free.lowercase") : "\(label(locale: locale))/\(unit)"
    }

    /// A plain amount in US dollars ("$12,40", "$1 240", "$0,04" on a Swedish Mac; "$12.40",
    /// "$1,240" on an American one): two decimals under 100, none above. `fractionDigits`:
    /// instead of the rule; `fractionRange`: at least and at most so many (a unit price).
    public static func format(_ value: Double, locale: Locale = Localization.locale, fractionDigits: Int? = nil,
                              fractionRange: ClosedRange<Int>? = nil) -> String {
        let digits = fractionDigits ?? (abs(value) >= 100 ? 0 : 2)
        let range = fractionRange ?? digits...digits
        let number = abs(value).formatted(.number.precision(.fractionLength(range)).locale(locale))
        return (value < 0 ? "-$" : "$") + number  // i18n:ok: the dollar sign, the one currency prices are in
    }
}

/// The prices the app already has for a workspace: the generation catalog (per image / per
/// video), the discovered text models (per token) and the workspace's default models.
public struct ModelPriceBook: Sendable, Hashable {
    public enum TextRole: String, Sendable, CaseIterable {
        /// Copilot and chat.
        case chat
        /// Screenplay tools (writer, dramaturg, rewrite, breakdown).
        case script
        case vision
        /// The continuity check (`default_continuity_model`).
        case continuity
    }

    public var catalog: ModelCatalog
    public var textModels: [DiscoveredModel]
    public var settings: WorkspaceSettings?
    /// What a message to each assistant is priced from, as the server's register says
    /// (`GET /workspaces/:id/text-costs`); nil from a server from before it.
    public var textCosts: TextCosts?

    public init(catalog: ModelCatalog = ModelCatalog(), textModels: [DiscoveredModel] = [], settings: WorkspaceSettings? = nil,
                textCosts: TextCosts? = nil) {
        self.catalog = catalog
        self.textModels = textModels
        self.settings = settings
        self.textCosts = textCosts
    }

    /// The workspace's default model id for a kind of LLM call, if one is set.
    public func modelId(for role: TextRole) -> String? {
        let id: String? = switch role {
        case .chat: settings?.defaultChatModel
        case .script: settings?.defaultScriptModel ?? settings?.defaultChatModel
        case .vision: settings?.defaultVisionModel
        case .continuity: settings?.defaultContinuityModel
        }
        return (id ?? "").isEmpty ? nil : id
    }

    public func textModel(for role: TextRole) -> DiscoveredModel? {
        guard let id = modelId(for: role) else { return nil }
        return textModels.first { $0.id == id }
    }

    /// Unknown unless the price of the model the role runs on is known. With a server that says
    /// (`textCosts`), that is the model the server will really run (the workspace's, else the
    /// server's own) at the register's price, which has a source and a date; else, as before,
    /// the workspace's default model's discovered price.
    public func llm(_ role: TextRole, inputCharacters: Int, outputCharacters: Int = 0) -> CostEstimate {
        if let basis = textCosts?.basis(role) { return basis.estimate(inputCharacters: inputCharacters, outputCharacters: outputCharacters) }
        return .llm(inputCharacters: inputCharacters, outputCharacters: outputCharacters, pricing: textModel(for: role)?.pricing)
    }

    /// A message to an assistant: the user's own characters plus what the server sends with
    /// every message. From a server that does not say, the old assumption on the role's model.
    public func assistant(_ purpose: TextCostPurpose, inputCharacters: Int, outputCharacters: Int) -> CostEstimate {
        if let basis = textCosts?.basis(purpose) {
            return basis.estimate(inputCharacters: inputCharacters + basis.fixedInputCharacters, outputCharacters: outputCharacters)
        }
        return llm(purpose.role, inputCharacters: inputCharacters + PaidAction.conversationContextCharacters, outputCharacters: outputCharacters)
    }

    // The book is what the WINDOW prices with (the paid dialog, the marks, the badges), so a
    // catalogue price without a real source and date is unknown here (`CostEstimate.shown`).

    /// `modelId` nil means the workspace's default image model.
    public func image(modelId: String? = nil, count: Int = 1) -> CostEstimate {
        let id = modelId ?? settings?.defaultModel
        return .shownImage(catalog.models.first { $0.id == id }, count: count)
    }

    /// The image model an estimate for `modelId` is made from (nil: the workspace's default).
    public func imageModel(_ modelId: String?) -> ImageModel? {
        let id = modelId ?? settings?.defaultModel
        return catalog.models.first { $0.id == id }
    }

    /// `modelId` nil means the workspace's default video model.
    public func video(modelId: String? = nil, count: Int = 1) -> CostEstimate {
        let id = modelId ?? settings?.defaultVideoModel
        return .shownVideo(catalog.videoModels.first { $0.id == id }, count: count)
    }
}

public extension APIClient {
    /// Free (settings and model lists only). Parts that fail to load are left empty, which
    /// turns the estimates that need them into "kostnad okänd".
    func priceBook(workspaceId: String) async -> ModelPriceBook {
        async let catalog = try? modelCatalog(workspaceId: workspaceId)
        async let settings = try? workspaceSettings(workspaceId)
        // Unfiltered: default text models may be listed as "multimodal".
        async let text = try? discoverModels(workspaceId)
        async let textCosts = try? self.textCosts(workspaceId: workspaceId)
        return await ModelPriceBook(catalog: catalog ?? ModelCatalog(), textModels: text ?? [], settings: settings, textCosts: textCosts)
    }
}


// MARK: - What a message to an assistant costs (the server's register)

/// Which assistant a message goes to: its system prompt and tool list are the server's.
public enum TextCostPurpose: String, Sendable, Hashable, CaseIterable {
    case chat, script, dramaturg
    /// The workspace model the purpose runs on.
    var role: ModelPriceBook.TextRole { self == .chat ? .chat : .script }
}

/// A text model's price per token as the server's register states it: known only with a source
/// and a day (`openrouter-api`: OpenRouter's own list), in US dollars.
public struct TextTokenPrice: Decodable, Sendable, Hashable {
    public var input: Double
    public var output: Double
    public var currency: String
    public var per: String
    public var source: String
    public var asOf: String

    public init(input: Double, output: Double, currency: String = "USD", per: String = "token", source: String, asOf: String) {
        self.input = input; self.output = output; self.currency = currency; self.per = per; self.source = source; self.asOf = asOf
    }

    /// Where the price is from, for the line under it in the paid dialog.
    public var origin: PriceOrigin? { PriceOrigin(source: source, asOf: asOf) }
}

/// What one assistant's message is priced from (`GET /workspaces/:id/text-costs`).
public struct TextCostBasis: Decodable, Sendable, Hashable {
    /// The service and model the message would run on; nil when it cannot run (no key).
    public var provider: String?
    public var model: String?
    /// Nil: the price is unknown (a service without a price list, or the list not read yet).
    public var price: TextTokenPrice?
    /// What the server sends with every message: its system prompt and its tool list.
    public var fixedInputCharacters: Int

    public init(provider: String?, model: String?, price: TextTokenPrice?, fixedInputCharacters: Int) {
        self.provider = provider; self.model = model; self.price = price; self.fixedInputCharacters = fixedInputCharacters
    }

    /// The estimate; unknown unless the price is known and in dollars (a figure without a
    /// currency, or in another one, is never read as a price).
    public func estimate(inputCharacters: Int, outputCharacters: Int) -> CostEstimate {
        guard let price, price.currency.uppercased() == "USD", price.per == "token", price.input >= 0, price.output >= 0 else { return .unknown }
        return .usd(Double(CostEstimate.tokens(forCharacters: inputCharacters)) * price.input
                    + Double(CostEstimate.tokens(forCharacters: outputCharacters)) * price.output)
    }
}

public struct TextCosts: Decodable, Sendable, Hashable {
    public var chat: TextCostBasis?
    public var script: TextCostBasis?
    public var dramaturg: TextCostBasis?

    public init(chat: TextCostBasis? = nil, script: TextCostBasis? = nil, dramaturg: TextCostBasis? = nil) {
        self.chat = chat; self.script = script; self.dramaturg = dramaturg
    }

    public func basis(_ purpose: TextCostPurpose) -> TextCostBasis? {
        switch purpose { case .chat: chat; case .script: script; case .dramaturg: dramaturg }
    }

    /// The basis of a workspace role: the Copilot's for chat, the writer's for the screenplay tools.
    public func basis(_ role: ModelPriceBook.TextRole) -> TextCostBasis? {
        switch role { case .chat: chat; case .script: script; case .vision, .continuity: nil }
    }
}

public extension APIClient {
    /// Free: names and figures only.
    func textCosts(workspaceId: String) async throws -> TextCosts {
        try await get("/api/workspaces/\(workspaceId)/text-costs")
    }
}
