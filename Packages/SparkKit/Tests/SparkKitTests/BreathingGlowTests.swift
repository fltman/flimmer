import Testing
import Foundation
@testable import SparkKit

@Suite struct BreathingGlowTests {
    static let seen = BreathingGlow.Conditions(reduceMotion: false, inWindow: true, windowVisible: true, appActive: true, sceneActive: true)

    @Test func itMovesOnlyWhenItIsSeenAndMotionIsNotReduced() {
        #expect(BreathingGlow.animates(Self.seen))
        // Each single reason is enough to stand still.
        var c = Self.seen; c.reduceMotion = true; #expect(!BreathingGlow.animates(c))
        c = Self.seen; c.inWindow = false; #expect(!BreathingGlow.animates(c))
        c = Self.seen; c.windowVisible = false; #expect(!BreathingGlow.animates(c), "hidden, minimised or covered")
        c = Self.seen; c.appActive = false; #expect(!BreathingGlow.animates(c))
        c = Self.seen; c.sceneActive = false; #expect(!BreathingGlow.animates(c))
        // Of all 32 combinations exactly one moves.
        var moving = 0
        for bits in 0..<32 {
            let c = BreathingGlow.Conditions(reduceMotion: bits & 1 != 0, inWindow: bits & 2 != 0, windowVisible: bits & 4 != 0,
                                             appActive: bits & 8 != 0, sceneActive: bits & 16 != 0)
            if BreathingGlow.animates(c) { moving += 1; #expect(c == Self.seen) }
        }
        #expect(moving == 1)
    }

    @Test func theBreathIsFourSecondsBetweenSixtyAndAHundredPercentAndRestsInside() {
        #expect(BreathingGlow.breath == 4)
        #expect(BreathingGlow.strength == 0.6...1.0)
        #expect(BreathingGlow.strength.contains(BreathingGlow.restStrength))
        for side in [64.0, 72.0] {
            let radius = BreathingGlow.radius(iconSide: side)
            #expect(radius.lowerBound > 0 && radius.upperBound < side / 2, "the radius breathes lightly: it stays well inside the icon's own size")
            #expect(radius.upperBound / radius.lowerBound < 1.6)
            #expect(radius.contains(BreathingGlow.restRadius(iconSide: side)))
        }
    }

    @Test func theColourIsTheIconsNeonOrangeOnOneLine() {
        #expect(BreathingGlow.colorHex == 0xFFA630)
        let rgb = BreathingGlow.rgb
        #expect(abs(rgb.red - 1) < 0.001 && abs(rgb.green - 166.0 / 255) < 0.001 && abs(rgb.blue - 48.0 / 255) < 0.001)
    }

    /// Nothing runs per frame in the app's process: the app's view is ONE Core Animation layer
    /// whose animation (a `CABasicAnimation` pair that reverses and repeats for ever) the
    /// window server runs, and it is removed when the rule says "not moving". By the source
    /// (the app has no unit-test target): no SwiftUI animation, timeline, timer or display
    /// link, and the rest strength (80 %, also with Reduce Motion) is the layer's own value.
    @Test func theAppsViewAnimatesInCoreAnimationOnlyAndRemovesItByTheRule() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let source = try? String(contentsOf: root.appendingPathComponent("App/Sources/Support/BreathingAppIcon.swift"), encoding: .utf8) else { return }
        let code = source.components(separatedBy: "\n").map { $0.components(separatedBy: "//")[0] }.joined(separator: "\n")
        for perFrame in ["TimelineView", "withAnimation", "\n            .animation(", "Animation.", "Timer", "CADisplayLink", "displayLink", "onReceive", "PhaseAnimator", "KeyframeAnimator", ".repeatForever", "DispatchSourceTimer", "Task.sleep"] {
            #expect(!code.contains(perFrame), "\(perFrame) would run in the app's process")
        }
        for needed in ["CABasicAnimation(keyPath:", "\"shadowOpacity\"", "\"shadowRadius\"", "autoreverses = true", "repeatCount = .infinity",
                       "removeAnimation(forKey:", "BreathingGlow.animates(", "glow.shadowOpacity = Float(BreathingGlow.restStrength)"] {
            #expect(code.contains(needed), "\(needed)")
        }
        #expect(BreathingGlow.restStrength == 0.8)
    }
}
