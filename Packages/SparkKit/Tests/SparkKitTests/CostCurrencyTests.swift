import Foundation
import Testing
@testable import SparkKit

/// Every price is the provider's own, in US dollars (the owner's decision, 2026-12-02, block
/// fixes-b, I1). Before, prices were shown in kronor at a fixed 10.5 kr per dollar unless the
/// user chose dollars in the cost sheet, so a stranger in the US saw "ca 0,42 kr" on every paid
/// dialog. There is no exchange rate and no currency setting now: one formatter
/// (`CostEstimate.format`) writes "$" before a number in the region's own way ("$0,04" on a
/// Swedish Mac, "$0.04" on an American one), and nothing the app can show carries another currency.
@Suite struct CostCurrencyTests {
    private static let sv = Locale(identifier: "sv_SE"), en = Locale(identifier: "en_US")

    /// Another currency in a text: kronor, the Swedish krona's codes, euros or pounds, or an
    /// exchange rate. ("US$" is dollars: a label may say it, "ElevenLabs, US$ per 1,000 characters".)
    static func otherCurrency(_ text: String) -> String? {
        let patterns = [#"\bkr\b"#, #"\bSEK\b"#, #"kronor"#, #"€"#, #"\bEUR\b"#, #"£"#, #"\bGBP\b"#,
                        #"(?i)dollarkurs"#, #"(?i)exchange rate"#, #"(?i)\bper dollar\b"#, #"(?i)\bper US-?dollar\b"#]
        return patterns.first { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// Every way the app writes an amount, for a spread of estimates: the badge, its spoken form,
    /// the canvas menu's mark, the prompt bar's model list, the paid dialog's line and button,
    /// the automatic analysis's price, the register's unit price and the plain amount.
    static func everyPriceText(locale: Locale) -> [String] {
        let estimates: [CostEstimate] = [.usd(0.0001), .usd(0.04), .usd(0.42), .usd(12.4), .usd(1240), .atMost(0.52),
                                         .atMost(0.13, unrounded: 0.068), .free, .unknown]
        var texts: [String] = []
        for estimate in estimates {
            texts += [estimate.label(locale: locale), estimate.spokenLabel(locale: locale),
                      PaidPriceText.summary(estimate, locale: locale), PaidPriceText.button(estimate, locale: locale)]
            texts += [estimate.menuBadge(locale: locale), estimate.unitLabel(per: "x", locale: locale),
                      PaidPriceText.amount(estimate, locale: locale)].compactMap { $0 }
        }
        let analysis = AutoAnalyzeService(service: "OpenRouter", modelName: "m",
                                          price: ListedPrice(amount: 0.003, per: "image", source: "openrouter", asOf: "2026-12-01"))
        texts.append(AutoAnalyzeNotice.priceText(analysis, locale: locale))
        texts += [CostEstimate.format(0.04, locale: locale), CostEstimate.format(1240, locale: locale),
                  CostEstimate.formatSmall(0.068, locale: locale), ListedPrice.unit(0.025, locale: locale)]
        return texts
    }

    /// The formatter: "$" and the region's own number, in both languages and both regions.
    @Test func theFormatterWritesDollarsInTheRegionsOwnWay() {
        #expect(CostEstimate.format(0.04, locale: Self.sv) == "$0,04")
        #expect(CostEstimate.format(0.04, locale: Self.en) == "$0.04")
        #expect(CostEstimate.format(12.4, locale: Self.sv) == "$12,40")
        #expect(CostEstimate.format(1240, locale: Self.sv) == "$1\u{00A0}240")
        #expect(CostEstimate.format(1240, locale: Self.en) == "$1,240")
        #expect(CostEstimate.format(0.0042, locale: Self.sv, fractionDigits: 4) == "$0,0042")
        #expect(ListedPrice.unit(0.025, locale: Self.sv) == "$0,025" && ListedPrice.unit(0.4, locale: Self.en) == "$0.40")
    }

    /// What a paid dialog and the badge say, in Swedish and in English.
    @Test func theDialogAndTheBadgeSayDollarsInBothLanguages() {
        let estimate = CostEstimate.usd(0.42)
        let sv = Localization.$override.withValue(.swedish) {
            (PaidPriceText.summary(estimate), PaidPriceText.button(estimate), estimate.label(), estimate.spokenLabel())
        }
        #expect(sv.0 == "Uppskattat pris: ca $0,42." && sv.1 == "Kör (kostar ca $0,42)" && sv.2 == "≈ $0,42" && sv.3.contains("$0,42"))
        let en = Localization.$override.withValue(.english) {
            (PaidPriceText.summary(estimate), PaidPriceText.button(estimate), estimate.label(), estimate.spokenLabel())
        }
        #expect(en.0 == "Estimated price: about $0.42." && en.1.contains("$0.42") && en.2 == "≈ $0.42" && en.3.contains("$0.42"))
    }

    /// No price text the app can make has another currency than dollars, in either language,
    /// and every amount in them is in dollars.
    @Test func noPriceTextHasAnotherCurrency() {
        for (override, locale) in [(Localization.Override.swedish, Self.sv), (.english, Self.en),
                                   (.english, Self.sv), (.swedish, Self.en)] {
            let texts = Localization.$override.withValue(override) { Self.everyPriceText(locale: locale) }
            #expect(texts.count > 40)
            for text in texts {
                #expect(Self.otherCurrency(text) == nil, "\(locale.identifier): \(text)")
                // One way to write dollars: "$", never the system's Swedish "0,04 US$".
                #expect(!text.contains("US$") && !text.contains("USD"), "\(locale.identifier): \(text)")
                // A text with a digit is an amount, and an amount is in dollars.
                if text.contains(where: \.isNumber) { #expect(text.contains("$"), "\(locale.identifier): \(text)") }
            }
        }
    }

    /// The catalogs: no text in either language names another currency or an exchange rate, with
    /// no exception. The crew's day rate, the one amount that is not a provider's price, is in the
    /// locale's currency, and its symbol comes from the region, not from a catalog
    /// (`theCrewRateIsInTheLocalesCurrency`).
    @Test func noCatalogTextNamesAnotherCurrency() throws {
        var priceKeys = 0
        for which in [FolderLanguageTests.Which.app, .kit] {
            for (key, entry) in try FolderLanguageTests.catalog(which).strings {
                if ["cost.", "costRates.", "paid.", "paidUI.", "price.", "projectCostSheet.", "analytics.", "autoAnalyze."]
                    .contains(where: key.hasPrefix) { priceKeys += 1 }
                for language in ["sv", "en"] {
                    for text in FolderLanguageTests.variants(entry.localizations[language]).values {
                        #expect(Self.otherCurrency(text) == nil, "\(which) \(key) (\(language)): \(text)")
                    }
                }
            }
        }
        #expect(priceKeys > 100, "the price keys were read")
    }

    /// The crew's day rate is the user's own figure for their own crew, so it is in the locale's
    /// currency, as the region writes it: kronor on a Swedish Mac, dollars on an American one. The
    /// rate is stored without a currency and shown as it is, never converted, and no currency is
    /// written in the code that shows it or in a catalog (before, it was always "kr"/"SEK").
    @Test func theCrewRateIsInTheLocalesCurrency() throws {
        #expect(CrewRate.currencyCode(locale: Self.sv) == "SEK" && CrewRate.currencyCode(locale: Self.en) == "USD")
        #expect(CrewRate.format(1500, locale: Self.sv) == "1\u{00A0}500\u{00A0}kr")
        #expect(CrewRate.format(1500, locale: Self.en) == "$1,500")
        #expect(CrewRate.format(1500.4, locale: Self.en) == "$1,500", "whole units, the number as stored")
        #expect(CrewRate.symbol(locale: Self.sv) == "kr" && CrewRate.symbol(locale: Self.en) == "$")
        #expect(!CrewRate.symbolLeads(locale: Self.sv) && CrewRate.symbolLeads(locale: Self.en))
        // The same figure in another region is the same number in that region's currency: no conversion.
        #expect(CrewRate.format(800, locale: Locale(identifier: "de_DE")) == "800\u{00A0}€")
        // A locale without a region has no currency: the number alone.
        #expect(CrewRate.format(1500, locale: Locale(identifier: "en")) == "1,500" && CrewRate.symbol(locale: Locale(identifier: "en")) == nil)
        // The app's region decides (`Localization.locale`), as for every number.
        #expect(Localization.$override.withValue(.swedish) { CrewRate.format(250) } == "250\u{00A0}kr")
        #expect(Localization.$override.withValue(.english) { CrewRate.format(250) } == "$250")
        // Nothing hard-coded: no currency code or symbol where the rate is shown or formatted.
        let screen = try LanguageBoundaryTests.appSource("Production/ProductionScreen.swift")
        #expect(screen.contains("CrewRate.format(rate)") && screen.contains("CrewRate.format(total)") && screen.contains("CrewRate.symbol()"))
        let kit = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SparkKit/Production/CrewRate.swift"), encoding: .utf8)
        let code = { (text: String) in text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n") }
        for text in [code(screen), code(kit)] {
            #expect(!text.contains(".currency(code: \""), "a currency code written in the code")
            for currency in ["\"SEK\"", "\"kr\"", "\"USD\"", "\"$\"", "dailyRate.unit"] { #expect(!text.contains(currency), "\(currency)") }
        }
    }

    /// The settings of before (the dollar rate and the currency) are removed at launch, whatever
    /// they hold, and change nothing while they are there; the ElevenLabs price is kept.
    @Test func theRetiredSettingsAreRemovedAndNeverRead() throws {
        let name = "flimmer-cost-retired-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(CostRates.retiredDefaultsKeys == ["cost.usdToSEK", "cost.currency"])
        defaults.set(9.4, forKey: "cost.usdToSEK")
        defaults.set("sek", forKey: "cost.currency")
        defaults.set(0.18, forKey: CostRates.elevenLabsDefaultsKey)
        #expect(CostRates(defaults: defaults) == CostRates(elevenLabsUSDPer1000Characters: 0.18))
        defaults.set(Data([1, 2, 3]), forKey: "cost.currency")  // not even a string
        #expect(CostRates(defaults: defaults) == CostRates(elevenLabsUSDPer1000Characters: 0.18))
        CostRates.forgetRetiredSettings(in: defaults)
        #expect(defaults.object(forKey: "cost.usdToSEK") == nil && defaults.object(forKey: "cost.currency") == nil)
        #expect(defaults.double(forKey: CostRates.elevenLabsDefaultsKey) == 0.18)
        let app = try LanguageBoundaryTests.appSource("SparkApp.swift")
        let launch = try #require(app.range(of: "func applicationDidFinishLaunching"))
        #expect(app[launch.upperBound...].prefix(1500).contains("CostRates.forgetRetiredSettings(in: .standard)"))
    }

    /// The app's views: no currency picker, no dollar rate, no formatter of their own for an amount
    /// (every amount goes through `CostEstimate.format`), and no other currency code.
    @Test func theAppHasNoCurrencySettingAndOneFormatter() throws {
        let sheet = try LanguageBoundaryTests.appSource("Pipeline/ProjectCostSheet.swift")
        #expect(!sheet.contains("Picker(L(\"projectCostSheet.currency\")") && !sheet.contains("currencyRaw"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var read = 0
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL } ?? []
            for file in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                read += 1
                for retired in ["usdToSEK", "\"cost.currency\"", "Currency.sek", "defaultUSDToSEK"] where file.lastPathComponent != "CostEstimate.swift" {
                    #expect(!text.contains(retired), "\(file.lastPathComponent): \(retired)")
                }
                // The one exception: the crew's day rate in the production plan, the user's own figure
                // for their own crew, not a provider's price, so it is in the locale's currency (`CrewRate`).
                guard file.lastPathComponent != "CrewRate.swift" else { continue }
                #expect(!text.contains(".currency(code:"), "\(file.lastPathComponent) formats an amount itself; use CostEstimate.format")
            }
        }
        #expect(read > 400)
    }
}
