import Foundation
import Testing
@testable import SparkKit

/// The flash rule (WCAG 2.3.1), forward: nothing in
/// Flimmer may flash more than three times a second. This reads App/Sources and SparkKit's
/// sources and fails on what could, unless it is a known place that has been checked:
///
///  - an animation that repeats on its own (`repeatForever`, `repeatCount = .infinity`,
///    `TimelineView(.animation`, `phaseAnimator`, a repeating `symbolEffect`): the one allowed
///    today is the app icon's glow (BreathingAppIcon.swift), whose period is at least 1/3 s and
///    which stands still with Reduce Motion;
///  - a repeating timer (`repeats: true`, `DispatchSource.makeTimerSource`): each file with one is
///    listed below with what it drives, and the two viewers that change picture from a timer go
///    through the flash rule's pace (`ViewerPace`).
///
/// A new one fails here until it is checked and listed.
@Suite struct FlashRuleTests {
    static func sources() -> [(file: String, text: String)] {
        (AppSource.swiftFiles(under: "App/Sources") + AppSource.swiftFiles(under: "Packages/SparkKit/Sources"))
            .compactMap { file in (try? AppSource.read(file)).map { (file, $0) } }
    }

    /// The lines of `text` that are code (a line comment is not), with their numbers.
    static func codeLines(_ text: String) -> [(number: Int, line: String)] {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { i, raw in
            let line = String(raw)
            let code = line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
            return code.trimmingCharacters(in: .whitespaces).isEmpty ? nil : (i + 1, code)
        }
    }

    /// Animations that repeat by themselves.
    static let repeating = ["repeatForever", "repeatCount = .infinity", "repeatCount = .greatestFiniteMagnitude", "repeatCount = Float.infinity",
                            "TimelineView(.animation", "TimelineView(.periodic", "phaseAnimator", ".symbolEffect(.pulse", ".symbolEffect(.variableColor",
                            ".symbolEffect(.breathe", ".symbolEffect(.wiggle", ".symbolEffect(.rotate"]

    /// The checked places of a repeating animation: the file, and why it keeps the rule.
    static let allowedRepeating: [String: String] = [
        "App/Sources/Support/BreathingAppIcon.swift": "the icon's glow: BreathingGlow.breath (4 s, half of it each way), stands still with Reduce Motion, unseen or inactive",
    ]

    /// The files with a repeating timer, and what it drives.
    static let allowedTimers: [String: String] = [
        "App/Sources/AudioTools/AnimaticPlayback.swift": "the animatic's clock (30 Hz); the picture goes through AnimaticPacedViewer",
        "Packages/SparkKit/Sources/SparkKit/Timeline/TimelinePlayback.swift": "the timeline's clock and the clips' start; the viewer goes through ViewerPace (TimelineScreen)",
        "App/Sources/Support/QuitController.swift": "waits for the quit's cleanup and its progress: no picture changes from it",
        "Packages/SparkKit/Sources/SparkKit/Support/AXValueFollower.swift": "reads an accessibility value: nothing is drawn from it",
    ]

    @Test func nothingRepeatsOnItsOwnButTheCheckedGlow() {
        var found: [String] = []
        for (file, text) in Self.sources() where !file.hasSuffix("FlashRuleTests.swift") {
            for (number, line) in Self.codeLines(text) where Self.repeating.contains(where: { line.contains($0) }) {
                if Self.allowedRepeating[file] == nil { found.append("\(file):\(number): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        #expect(found.isEmpty, "an animation that repeats by itself, not checked against the flash rule: \(found)")
    }

    @Test func theCheckedGlowBreathesSlowlyAndHonoursReduceMotion() throws {
        let icon = try AppSource.read("App/Sources/Support/BreathingAppIcon.swift")
        #expect(icon.contains("group.duration = BreathingGlow.breath / 2"), "the glow's period is BreathingGlow.breath")
        #expect(icon.contains("group.autoreverses = true"))
        // One whole breath (in and out) is the period: at most one change of direction per 1/3 s.
        #expect(BreathingGlow.breath / 2 >= 1.0 / 3)
        #expect(icon.contains("accessibilityReduceMotion") && icon.contains("ShouldReduceMotion"), "the glow reads Reduce Motion")
        #expect(!BreathingGlow.animates(.init(reduceMotion: true, inWindow: true, windowVisible: true, appActive: true, sceneActive: true)))
    }

    @Test func everyRepeatingTimerIsKnown() {
        var found: [String] = []
        for (file, text) in Self.sources() {
            for (number, line) in Self.codeLines(text) where line.contains("repeats: true") || line.contains("makeTimerSource(") || line.contains(".publish(every:") {
                if Self.allowedTimers[file] == nil { found.append("\(file):\(number): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        #expect(found.isEmpty, "a repeating timer that the flash rule has not checked (what does it change on screen?): \(found)")
    }

    @Test func theViewersThatTickGoThroughThePace() throws {
        let animatic = try AppSource.read("App/Sources/AudioTools/AnimaticPlayback.swift")
        #expect(animatic.contains("AnimaticPacedViewer"))
        let screen = try AppSource.read("App/Sources/AudioTools/AnimaticScreen.swift")
        #expect(screen.contains("if let blend = playback.shown"), "the viewer draws the paced picture")
        #expect(!screen.contains("schedule.blend(at: playback.time)"), "never the unpaced one")
        #expect(screen.contains("isCurrent: playback.shownIndex == i"), "the marked row follows the viewer")
        let timeline = try AppSource.read("App/Sources/Timeline/TimelineScreen.swift")
        #expect(timeline.contains("ViewerPace<String>()") && timeline.contains("viewerHeld ?? self.playhead"))
    }
}
