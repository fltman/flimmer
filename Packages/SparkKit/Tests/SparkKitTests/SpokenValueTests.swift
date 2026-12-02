import Testing
@testable import SparkKit

/// The Swedish forms, with the Swedish region said here (not fixed in the code).
@Suite(.swedish) struct SpokenValueTests {
    @Test func percentRoundsToWholeNumbers() {
        #expect(SpokenValue.percent(0.8) == "80 %")
        #expect(SpokenValue.percent(0) == "0 %")
        #expect(SpokenValue.percent(1) == "100 %")
        #expect(SpokenValue.percent(0.123) == "12 %")
        #expect(SpokenValue.percent(0.995) == "100 %")
        #expect(SpokenValue.percent(1.5) == "150 %")
    }

    @Test func secondsUseADecimalCommaAndSingular() {
        #expect(SpokenValue.seconds(1.5) == L("spoken.seconds.other", "1,5"))
        #expect(SpokenValue.seconds(1) == L("spoken.seconds.one", "1"))
        #expect(SpokenValue.seconds(0.96) == L("spoken.seconds.one", "1"))
        #expect(SpokenValue.seconds(0) == L("spoken.seconds.other", "0"))
        #expect(SpokenValue.seconds(12.34) == L("spoken.seconds.other", "12,3"))
        #expect(SpokenValue.seconds(1.5).hasPrefix("1,5 "))
    }

    @Test func countsTakeTheRightNoun() {
        #expect(SpokenValue.count(1, "gemensam scen", "gemensamma scener") == "1 gemensam scen")
        #expect(SpokenValue.count(3, "gemensam scen", "gemensamma scener") == "3 gemensamma scener")
        #expect(SpokenValue.count(0, "scen", "scener") == "0 scener")
    }

    @Test func timelineZoomIsRelativeToTheStartingZoom() {
        #expect(TimelineLayout.spokenZoom(TimelineLayout.defaultPixelsPerSecond) == "100 %")
        #expect(TimelineLayout.spokenZoom(120) == "200 %")
        #expect(TimelineLayout.spokenZoom(TimelineLayout.zoomRange.lowerBound) == "17 %")
    }

    @Test func onOff() {
        #expect(SpokenValue.onOff(true) == L("spoken.on"))
        #expect(SpokenValue.onOff(false) == L("spoken.off"))
        #expect(SpokenValue.onOff(true) != SpokenValue.onOff(false))
    }

    /// The same values in English with the US region: the decimal point, no space before the
    /// percent sign, and English words.
    @Test(.english) func theSameValuesInEnglish() {
        #expect(SpokenValue.percent(0.8) == "80%")
        #expect(SpokenValue.seconds(1.5) == "1.5 seconds")
        #expect(SpokenValue.seconds(1) == "1 second")
        #expect(SpokenValue.onOff(true) == "on" && SpokenValue.onOff(false) == "off")
    }
}
