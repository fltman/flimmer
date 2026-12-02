import Foundation

// HOW A PRICE OF THE REGISTER IS WORKED OUT FOR ONE CALL, the same as the server does it
// (videoproducer `server/src/lib/model-registry.ts`, `reckon`). A price is known only when it
// is the provider's own unit price, word for word, times a quantity the call itself fixes:
// seconds, a resolution's step, megapixels, characters, or one picture or clip. Whoever works it
// out can say which rule and which parameters were used: `ReckonedPrice.calculation`, shown
// in the paid dialog under the provider's rule.

/// What one call is, as far as its price goes. Nil: the call does not say, and a price that
/// needs it is unknown.
public struct PriceCall: Sendable, Hashable {
    public var images: Int?
    public var width: Int?
    public var height: Int?
    public var seconds: Double?
    public var characters: Int?
    /// Whether sound is made; nil: what the server sends when the app names nothing (`ListedPrice.call`).
    public var audio: Bool?
    /// The resolution; nil: the server's own (`ListedPrice.call`).
    public var resolution: String?
    /// How many reference pictures go with the call; nil: not known.
    public var referencePictures: Int?

    public init(images: Int? = nil, width: Int? = nil, height: Int? = nil, seconds: Double? = nil, characters: Int? = nil,
                audio: Bool? = nil, resolution: String? = nil, referencePictures: Int? = nil) {
        self.images = images; self.width = width; self.height = height; self.seconds = seconds; self.characters = characters
        self.audio = audio; self.resolution = resolution; self.referencePictures = referencePictures
    }
}

/// A price worked out for one call.
public struct ReckonedPrice: Sendable, Hashable {
    /// The whole price, in US$.
    public var usd: Double
    /// The unit price used (the one at the call's sound or resolution).
    public var unitPrice: Double
    /// How many units, when the price is the unit price times them; nil for a clip with a first
    /// part (Kling) or up to a length (LatentSync).
    public var quantity: Double?
    /// The provider's own words for how it bills; nil for a price from a list.
    public var rule: String?
    /// How it was worked out, in the app's language: "8 s à 0,40 US$ per sekund (ljud på)".
    public var calculation: String
    /// The parameters it was worked out from, by the server's names (`unitPrice`, `seconds`,
    /// `audio`, `megapixels`, `billedMegapixels` …), for the agent API.
    public var parameters: [String: JSONValue] = [:]
    /// `atMost`: `usd` is the most the call can cost, and the real price may be lower (a price
    /// per megapixel; the server's `bound`). Nil: `usd` is the price.
    public var bound: PriceBound? = nil
    /// A price per megapixel whose page says nothing of rounding (no `roundUp`: SD 3.5): what the
    /// call comes to without rounding, shown beside the bound (the server's `unrounded`); nil otherwise.
    public var unrounded: Double? = nil
    /// The resolution was chosen from the size asked for (Wan 2.5: `resolutionFromSize`), by
    /// Flimmer's rule, which fal does not state: the notice says it (`PaidPriceText.resolutionNote`).
    public var resolutionFromSize = false
}

/// How an amount stands to the real price: `atMost`, an upper bound (the server's `PriceBound`).
public enum PriceBound: String, Sendable, Hashable, Codable {
    case atMost
}

/// A megapixel is counted as a million (10⁶) pixels, as the server counts it
/// (`PIXELS_PER_MEGAPIXEL`), and every started one counts: fal does not define a megapixel, so
/// this is the reading that costs the most, and a price per megapixel is "at most".
public let pixelsPerMegapixel = 1_000_000.0

public extension ListedPrice {
    /// A unit price as the calculation writes it: "$0,025", at least two decimals and at most four.
    static func unit(_ usd: Double, locale: Locale = Localization.locale) -> String {
        CostEstimate.format(usd, locale: locale, fractionRange: 2...4)
    }

    private static func number(_ value: Double, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).locale(locale))
    }

    /// The price per second at what the call sends (a model billed by length, for the model menu); nil otherwise.
    var perSecondAtCall: Double? { perSecond(width: nil, height: nil) }

    /// The price per second at what a call of `width` × `height` sends (the resolution follows
    /// the size where `resolutionFromSize`: Wan 2.5), with the sound `audio` (nil: what the
    /// server sends, `call.audio`); nil for a price that is not per second.
    func perSecond(width: Int?, height: Int?, audio: Bool? = nil) -> Double? {
        guard per == "second" else { return nil }
        if let byAudio { return (audio ?? call?.audio).map { $0 ? byAudio.on : byAudio.off } }
        if let byResolution {
            let fromSize = resolutionFromSize == true ? Self.resolution(for: Array(byResolution.keys), width: width, height: height) : nil
            return (fromSize ?? call?.resolution).flatMap { byResolution[$0] }
        }
        return amount
    }

    /// The step of `steps` (`480p`, `720p`, `1080p`: fal's schema for Wan 2.5) a size is asked
    /// for at, as the server says it (`resolutionForSize`): the smallest at least the size's
    /// shorter side, else the largest; nil without a size. 1280 × 720 is 720p, 1024 × 1024 1080p.
    static func resolution(for steps: [String], width: Int?, height: Int?) -> String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        let lines = steps.compactMap { step -> (String, Int)? in
            guard step.hasSuffix("p"), let n = Int(step.dropLast()), n > 0 else { return nil }
            return (step, n)
        }.sorted { $0.1 < $1.1 }
        let shorter = min(width, height)
        return (lines.first { $0.1 >= shorter } ?? lines.last)?.0
    }

    /// The price of `call`, with the rule and how it was worked out; nil when it cannot be said:
    /// not in dollars, a quantity the price needs that the call does not state, or a call the
    /// price is not for (a sound or resolution without a price, reference pictures where the
    /// page's endpoint takes none, or none where it needs them).
    func reckon(_ call: PriceCall, locale: Locale = Localization.locale) -> ReckonedPrice? {
        guard currency.uppercased() == "USD", amount.isFinite, amount >= 0 else { return nil }
        if let referencePictures {
            guard let sent = call.referencePictures, (sent > 0) == referencePictures else { return nil }
        }
        var unitPrice = amount
        var note: String?
        var chosenFromSize = false
        var parameters: [String: JSONValue] = [:]
        if referencePictures != nil { parameters["referencePictures"] = .number(Double(call.referencePictures ?? 0)) }
        if let byAudio {
            guard let audio = call.audio ?? self.call?.audio else { return nil }
            unitPrice = audio ? byAudio.on : byAudio.off
            note = audio ? L("price.calc.audio.on") : L("price.calc.audio.off")
            parameters["audio"] = .bool(audio)
        } else if let byResolution {
            let fromSize = resolutionFromSize == true ? Self.resolution(for: Array(byResolution.keys), width: call.width, height: call.height) : nil
            guard let resolution = call.resolution ?? fromSize ?? self.call?.resolution, let atIt = byResolution[resolution] else { return nil }
            chosenFromSize = call.resolution == nil && fromSize != nil
            unitPrice = atIt
            note = resolution
            parameters["resolution"] = .string(resolution)
        }
        let positive: (Double?) -> Double? = { value in value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        let unit = Self.unit(unitPrice, locale: locale)
        let exact: (Double) -> Double = { ($0 * 1e9).rounded() / 1e9 }
        parameters["unitPrice"] = .number(unitPrice)
        func done(_ usd: Double, quantity: Double?, _ text: String, _ more: [String: Double] = [:], bound: PriceBound? = nil) -> ReckonedPrice {
            let text = note.map { L("price.calc.withNote", text, $0) } ?? text
            var all = parameters
            for (key, value) in more { all[key] = .number(exact(value)) }
            return ReckonedPrice(usd: exact(usd), unitPrice: unitPrice, quantity: quantity.map(exact), rule: rule, calculation: text, parameters: all, bound: bound,
                                 resolutionFromSize: chosenFromSize)
        }
        switch per {
        case "image":
            guard let n = call.images, n > 0 else { return nil }
            return done(unitPrice * Double(n), quantity: Double(n), L("price.calc.image", unit, String(n)), ["images": Double(n)])
        case "megapixel":
            guard let n = call.images, n > 0, let w = call.width, let h = call.height, w > 0, h > 0 else { return nil }
            // Every started megapixel counts, whether the page says so (FLUX, Qwen: `roundUp`) or
            // not (SD 3.5): the amount is the most the call can cost.
            let megapixels = Double(w) * Double(h) / pixelsPerMegapixel
            let billed = exact(megapixels).rounded(.up)
            let size = "\(w) × \(h)"
            let text = L("price.calc.megapixel.started", size, Self.number(megapixels, locale: locale), Self.number(billed, locale: locale), unit, String(n))
            var reckoned = done(unitPrice * billed * Double(n), quantity: billed * Double(n), text,
                                ["images": Double(n), "width": Double(w), "height": Double(h), "megapixels": megapixels, "billedMegapixels": billed], bound: .atMost)
            // The page says nothing of rounding: the amount without it, beside the bound.
            if roundUp != true { reckoned.unrounded = exact(unitPrice * exact(megapixels) * Double(n)) }
            return reckoned
        case "second":
            guard let s = positive(call.seconds) else { return nil }
            return done(unitPrice * s, quantity: s, L("price.calc.second", Self.number(s, locale: locale), unit), ["seconds": s])
        case "minute":
            guard let s = positive(call.seconds) else { return nil }
            return done(unitPrice * s / 60, quantity: s / 60, L("price.calc.minute", Self.number(s, locale: locale), unit), ["seconds": s])
        case "clip", "request":
            if let included = includedSeconds, let extra = extraPerSecond {
                guard let s = positive(call.seconds) else { return nil }
                let over = max(0, s - included)
                return done(unitPrice + over * extra, quantity: nil,
                            L("price.calc.clip.extra", unit, Self.number(included, locale: locale), Self.number(over, locale: locale), Self.unit(extra, locale: locale)),
                            ["seconds": s, "includedSeconds": included, "extraSeconds": over, "extraPerSecond": extra])
            }
            if let upTo = upToSeconds, let then = thenPerSecond {
                guard let s = positive(call.seconds) else { return nil }
                if s <= upTo {
                    return done(unitPrice, quantity: nil, L("price.calc.clip.upTo", Self.number(s, locale: locale), unit, Self.number(upTo, locale: locale)),
                                ["seconds": s, "upToSeconds": upTo])
                }
                return done(s * then, quantity: nil, L("price.calc.clip.beyond", Self.number(s, locale: locale), Self.unit(then, locale: locale), Self.number(upTo, locale: locale)),
                            ["seconds": s, "upToSeconds": upTo, "thenPerSecond": then])
            }
            return done(unitPrice, quantity: 1, L("price.calc.clip", unit))
        case "1000 characters":
            guard let c = call.characters, c > 0 else { return nil }
            return done(unitPrice * Double(c) / 1000, quantity: Double(c) / 1000,
                        L("price.calc.characters", c.formatted(.number.locale(locale)), unit), ["characters": Double(c)])
        default:
            return nil
        }
    }
}
