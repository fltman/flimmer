import Foundation

/// The crew's day rate in the production plan: the user's own figure for their own crew, not a
/// provider's price, so it is in the currency of the user's region (`Localization.locale`):
/// "1 500 kr" on a Swedish Mac, "$1,500" on an American one. The rate is stored as a bare number,
/// without a currency, and is shown as it is: never converted. Every other amount in the app is a
/// provider's price in US dollars (`CostEstimate.format`, `CostCurrencyTests`).
public enum CrewRate {
    /// The region's currency ("SEK" for sv_SE, "USD" for en_US), or nil for a locale without a region.
    public static func currencyCode(locale: Locale = Localization.locale) -> String? {
        locale.currency?.identifier
    }

    /// A rate or a day's total in the region's currency, whole units, written as the region writes
    /// it. A locale without a currency gets the number alone.
    public static func format(_ amount: Double, locale: Locale = Localization.locale) -> String {
        guard let code = currencyCode(locale: locale) else {
            return amount.formatted(.number.precision(.fractionLength(0)).locale(locale))
        }
        return amount.formatted(.currency(code: code).precision(.fractionLength(0)).locale(locale))
    }

    /// The region's currency symbol for the rate field ("kr" for sv_SE, "$" for en_US), or nil
    /// for a locale without a currency.
    public static func symbol(locale: Locale = Localization.locale) -> String? {
        guard currencyCode(locale: locale) != nil else { return nil }
        return locale.currencySymbol
    }

    /// Whether the region writes the symbol before the number ("$1,500") rather than after it
    /// ("1 500 kr"), so that the rate field's symbol stands on the same side.
    public static func symbolLeads(locale: Locale = Localization.locale) -> Bool {
        guard let symbol = symbol(locale: locale) else { return false }
        return format(1, locale: locale).hasPrefix(symbol)
    }
}
