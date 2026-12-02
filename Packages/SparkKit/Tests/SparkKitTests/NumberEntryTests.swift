import Foundation
import Testing
@testable import SparkKit

/// A number field takes what is typed in the app's language and
/// the arrow keys (⇧ for ten steps), shows the value while it is typed, and saves once.
@MainActor
@Suite struct NumberEntryTests {
    nonisolated static let seconds = NumberEntry.seconds(step: 0.5, range: 0.1...600)   // read in bothLanguages' Sendable closure

    // 7
    @Test func typingReadsTheAppsLanguage() {
        let sv = Localization.$override.withValue(.swedish) {
            (Self.seconds.parse("4,5"), Self.seconds.parse("1,5 s"), Self.seconds.parse(" 6 "), Self.seconds.parse("abc"), Self.seconds.parse(""))
        }
        #expect(sv.0 == 4.5 && sv.1 == 1.5 && sv.2 == 6 && sv.3 == nil && sv.4 == nil)
        #expect(Localization.$override.withValue(.english) { Self.seconds.parse("4.5") } == 4.5)
        let percent = NumberEntry.percent()
        #expect(Localization.$override.withValue(.swedish) { percent.parse("80 %") } == 0.8, "the field shows 80 %, the slider's value is 0,8")
        #expect(Localization.$override.withValue(.swedish) { percent.parse("80\u{00A0}%") } == 0.8, "with the catalog's no-break space")
        #expect(Localization.$override.withValue(.swedish) { NumberEntry.aperture.parse("f/2,8") } == 2.8)
        #expect(Localization.$override.withValue(.english) { NumberEntry.aperture.parse("f/2.8") } == 2.8)
        #expect(bothLanguages { Self.seconds.text(4.5) } == ("4,5", "4.5"))
        #expect(bothLanguages { percent.text(0.8) } == bothLanguages { SpokenValue.percent(0.8) }, "the app's own percent")
    }

    // 8
    @Test func theArrowsStepAndShiftTakesTen() {
        #expect(Self.seconds.stepped(4.5, up: true, shift: false) == 5)
        #expect(Self.seconds.stepped(4.5, up: true, shift: true) == 9.5)
        #expect(Self.seconds.stepped(0.5, up: false, shift: true) == 0.1, "never below the range")
        #expect(Self.seconds.stepped(4.3, up: true, shift: false) == 4.5, "an odd value steps onto the grid")
        #expect(NumberEntry.whole(range: 16...8192).stepped(1920, up: true, shift: true) == 1930)
        #expect(NumberEntry.percent().stepped(0.99, up: true, shift: true) == 1, "100 % at most")
    }

    // 9
    @Test(.swedish) func aRunOfArrowsIsOneCommitAndEscLeavesNone() {
        var commits: [(Double?, Double?)] = []
        let field = NumberFieldState(entry: Self.seconds, value: 4) { before, after in commits.append((before, after)) }
        field.arrow(up: true, shift: false); field.arrow(up: true, shift: false); field.arrow(up: true, shift: false)
        #expect(field.live == 5.5 && field.text == "5,5" && commits.isEmpty, "each press shows; nothing is sent while the keys come")
        field.flush()
        #expect(commits.count == 1 && commits[0] == (4, 5.5), "three presses, one ⌘Z")
        field.typed("7")
        field.cancel()
        #expect(field.live == 5.5 && field.text == "5,5" && commits.count == 1, "Esc puts back what was there and sends nothing")
    }

    // 10
    @Test(.swedish) func typingIsLiveAndCommitsOnce() {
        var commits: [Double?] = []
        var live: [Double?] = []
        let field = NumberFieldState(entry: .shotLength, value: nil, onLive: { live.append($0) }) { _, after in commits.append(after) }
        field.typed("1"); field.typed("15"); field.typed("15,")
        #expect(live == [1, 15] && commits.isEmpty, "the sheet sees the value as it is typed; nothing is saved yet")
        field.submit()
        #expect(commits == [15] && field.text == "15", "Return saves once and shows the value again")
        field.typed("abc")
        #expect(field.isInvalid && field.live == 15)
        field.submit()
        #expect(commits == [15] && field.text == "15" && !field.isInvalid)
        field.typed(""); field.submit()
        #expect(commits == [15, nil], "an empty length is no length")
    }

    // 11
    @Test(.swedish) func theShotLengthTakesMinutesAsTheListDoes() {
        #expect(NumberEntry.shotLength.parse("1:30") == 90)
        #expect(NumberEntry.shotLength.parse("0") == nil && NumberEntry.shotLength.parse("-2") == nil)
        if case .seconds(let s) = ShotLengthText.parse("4,5") { #expect(NumberEntry.shotLength.parse("4,5") == s) }
        else { Issue.record("ShotLengthText reads 4,5") }
    }
}
