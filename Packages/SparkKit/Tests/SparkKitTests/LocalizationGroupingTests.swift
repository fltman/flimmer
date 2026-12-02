import Foundation
import Testing
@testable import SparkKit

/// A count in a plural text has the region's thousands separator ("12 345 tecken", "12,345
/// characters"); D1 found "12345 ord" because `%lld` writes the digits alone. A value's own digits
/// are left as they are, and a count under 1 000 is written as before.
@Suite struct LocalizationGroupingTests {
    @Test func aCountOfFourDigitsOrMoreIsGroupedInBothLanguages() {
        let (sv, en) = bothLanguages { L("account.password.tooShort", count: 12_345) }
        let svNumber = Localization.$override.withValue(.swedish) { 12_345.formatted(.number.locale(Localization.locale)) }
        #expect(svNumber != "12345" && svNumber.hasPrefix("12") && svNumber.hasSuffix("345"), "Swedish has a separator: \(svNumber)")
        #expect(sv == "Lösenordet måste ha minst \(svNumber) tecken.")
        #expect(en == "The password must have at least 12,345 characters.")
        let small = bothLanguages { L("account.password.tooShort", count: 999) }
        #expect(small.sv == "Lösenordet måste ha minst 999 tecken." && small.en == "The password must have at least 999 characters.")
        let million = bothLanguages { L("account.password.tooShort", count: 1_234_567) }
        #expect(million.en == "The password must have at least 1,234,567 characters.")
    }

    @Test(.english) func aValuesOwnDigitsAreNotTouchedAndTheCountMayComeLast() {
        #expect(Localization.grouped("%2$@ · %1$lld words", count: 12_345, ["Version 12345"]) == "Version 12345 · 12,345 words")
        #expect(Localization.grouped("%1$lld words in %2$@ and %3$@", count: 4_096, ["4096.txt", "b"]) == "4,096 words in 4096.txt and b")
        #expect(Localization.grouped("%lld words", count: -12_345, []) == "-12,345 words")
    }

    @Test(.swedish) func aSaidTextIsTheAppsLanguageAndEnglish() {
        let said = SaidText { L("account.password.tooShort", count: 12_345) }
        #expect(said.shown.hasPrefix("Lösenordet måste ha minst"))
        #expect(said.english == "The password must have at least 12,345 characters.", "the agent API's words, numbers included")
    }
}
