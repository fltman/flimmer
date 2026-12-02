import Foundation

// THE PRICE'S SHAPE IN THE APP FAMILY'S APIs (the series' shared rules).
//
//   known:    "price": {"amount": 0.04, "currency": "USD", "per": "image", "source": "…", "asOf": "2026-11-17"},
//             "priceKnown": true
//   unknown:  "price": null, "priceKnown": false
//
// A NUMBER WITHOUT A CURRENCY IS NEVER READ AS A PRICE. `"price": 0.5` says nothing about what
// 0.5 is (dollars, kronor, credits), so it is treated as no price at all, also beside
// `"priceKnown": true`. Flimmer writes this shape in its own answers and reads only this
// shape from a sibling's `GET /api/v1/operations`.

/// A price as the APIs state it.
public struct AgentPrice: Sendable, Hashable {
    /// The only currency Flimmer's own prices are in, and the only one it adds up.
    public static let usd = "USD"

    public var amount: Double
    public var currency: String
    /// What the amount is for: `image`, `second`, `clip`, `request` …; nil when not stated.
    public var per: String?
    /// Where the price comes from, as its register says (`table`, `environment`, a provider's
    /// name); nil when it states none.
    public var source: String?
    /// The day the price was read at its source (YYYY-MM-DD); nil when the register has no date.
    public var asOf: String?

    public init(amount: Double, currency: String = AgentPrice.usd, per: String? = nil, source: String? = nil, asOf: String? = nil) {
        self.amount = amount; self.currency = currency; self.per = per; self.source = source; self.asOf = asOf
    }

    /// A model's price with its origin as the server states it: the provider's fetch date
    /// counts as the day it was read (its first ten characters, the day).
    public init(amount: Double, per: String, origin: PriceOrigin?) {
        self.init(amount: amount, per: per, source: origin?.source,
                  asOf: origin?.asOf ?? origin?.fetchedAt.map { String($0.prefix(10)) })
    }

    /// `{"amount", "currency", "per", "source", "asOf"}`: every field is there, null when not stated.
    public var json: JSONValue {
        .object(["amount": .number(amount), "currency": .string(currency),
                 "per": per.map(JSONValue.string) ?? .null,
                 "source": source.map(JSONValue.string) ?? .null,
                 "asOf": asOf.map(JSONValue.string) ?? .null])
    }

    /// The two fields of an answer or a list entry: the price object and `priceKnown: true`,
    /// or `"price": null, "priceKnown": false`.
    public static func fields(_ price: AgentPrice?) -> [String: JSONValue] {
        guard let price else { return ["price": .null, "priceKnown": .bool(false)] }
        return ["price": price.json, "priceKnown": .bool(true)]
    }

    /// Reads a `price` value. Only an object with a finite, non-negative `amount` AND a
    /// `currency` is a price; a bare number, a string, null and an object without a currency
    /// are not.
    public init?(json: JSONValue?) {
        guard case .object(let object)? = json,
              case .number(let amount)? = object["amount"], amount.isFinite, amount >= 0,
              let currency = object["currency"]?.stringValue?.trimmingCharacters(in: .whitespaces), !currency.isEmpty else { return nil }
        self.init(amount: amount, currency: currency.uppercased(), per: object["per"]?.stringValue,
                  source: object["source"]?.stringValue, asOf: object["asOf"]?.stringValue)
    }

    /// The amount in US$, when that is the price's currency. Flimmer adds prices up and shows
    /// them through its own dollar rate, so a price in another currency is not one it can use:
    /// it counts as unknown rather than being read as dollars.
    public var usdAmount: Double? { currency == Self.usd ? amount : nil }
}
