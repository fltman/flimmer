import Foundation
import Testing
@testable import SparkKit

/// ⌘Q with a SwiftUI sheet open closes the sheet the way it closes and then terminates the usual
/// way (part 4
/// so the quit always ended in the last resort, exit(0) after 1.5 s).
@Suite struct QuitSheetsTests {
    let a = UUID(), b = UUID(), c = UUID()

    // MARK: The registry

    @MainActor @Test func theRegistryKeepsTheOrderAndClosesThroughTheSheetsOwnWay() {
        let registry = OpenSheetRegistry()
        var closed: [String] = []
        registry.opened(a) { closed.append("a") }
        registry.opened(b) { closed.append("b") }
        #expect(registry.order == [a, b])
        registry.close(b)
        #expect(closed == ["b"], "only the sheet asked is closed")
        #expect(registry.order == [a, b], "it leaves the list when it has disappeared, not when asked")
        registry.closed(b)
        #expect(registry.order == [a])
        registry.opened(a) { closed.append("a again") }   // shown again: the newest closer, still once
        #expect(registry.order == [a])
        registry.close(a)
        #expect(closed == ["b", "a again"])
        registry.closed(a)
        #expect(registry.isEmpty)
        registry.close(a)   // gone: nothing happens
        #expect(closed == ["b", "a again"])
    }

    // MARK: The steps

    /// One SwiftUI sheet: it is asked to close, the quit waits while it goes, and once no window
    /// has a sheet the app terminates. Nothing is ended with AppKit.
    @Test func oneSheetClosesAndTheAppTerminatesTheUsualWay() {
        var closer = QuitSheetCloser()
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: 0) == .close(a))
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: 0.1) == .wait)
        // SwiftUI has removed it; its window is still animating out.
        #expect(closer.step(swiftUISheets: [], windowSheets: 1, now: 0.25) == .wait)
        #expect(closer.step(swiftUISheets: [], windowSheets: 0, now: 0.35) == .terminate)
    }

    /// Stacked sheets: the innermost first, then the one under it.
    @Test func stackedSheetsCloseInnermostFirst() {
        var closer = QuitSheetCloser()
        #expect(closer.step(swiftUISheets: [a, b], windowSheets: 2, now: 0) == .close(b))
        #expect(closer.step(swiftUISheets: [a, b], windowSheets: 2, now: 0.2) == .wait)
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: 0.4) == .close(a))
        #expect(closer.step(swiftUISheets: [], windowSheets: 0, now: 0.7) == .terminate)
    }

    /// A sheet that does not close is left to AppKit after its time, and the quit goes on.
    @Test func aSheetThatDoesNotCloseIsEndedWithAppKit() {
        var closer = QuitSheetCloser()
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: 0) == .close(a))
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: QuitSheetCloser.waitPerSheet - 0.05) == .wait)
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: QuitSheetCloser.waitPerSheet) == .wait, "the settle after giving up")
        let later = QuitSheetCloser.waitPerSheet + QuitSheetCloser.settle
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: later) == .endRemainingSheets)
        #expect(closer.step(swiftUISheets: [a], windowSheets: 1, now: later + 0.05) == .terminate, "ended once, then terminate whatever is left")
    }

    /// An inner sheet that refuses: the one behind it is still asked.
    @Test func aRefusingInnerSheetDoesNotStopTheOuterOne() {
        var closer = QuitSheetCloser()
        #expect(closer.step(swiftUISheets: [a, b], windowSheets: 2, now: 0) == .close(b))
        #expect(closer.step(swiftUISheets: [a, b], windowSheets: 2, now: QuitSheetCloser.waitPerSheet) == .close(a))
    }

    /// A sheet that is not SwiftUI's (an alert, a panel): ended with AppKit after the settle.
    @Test func anAppKitSheetIsEndedWithEndSheet() {
        var closer = QuitSheetCloser()
        #expect(closer.step(swiftUISheets: [], windowSheets: 1, now: 0) == .wait)
        #expect(closer.step(swiftUISheets: [], windowSheets: 1, now: QuitSheetCloser.settle) == .endRemainingSheets)
        #expect(closer.step(swiftUISheets: [], windowSheets: 0, now: QuitSheetCloser.settle + 0.05) == .terminate)
    }

    @Test func withoutSheetsItTerminatesAtOnce() {
        var closer = QuitSheetCloser()
        #expect(closer.step(swiftUISheets: [], windowSheets: 0, now: 0) == .terminate)
    }

    // MARK: The watch gives the closing its time, and the last resort stays

    @Test func theWatchWaitsForTheSheetsToCloseAndNoLonger() {
        var progress = QuitProgress()
        progress.closeSheets(2)   // before the confirmation: nothing
        #expect(progress.closingSheets == 0)
        progress.confirm()
        progress.closeSheets(2)
        progress.closeSheets(5)   // once
        let deadline = QuitProgress.reachDelegateWithin + 2 * QuitSheetCloser.waitPerSheet + QuitSheetCloser.settle
        #expect(progress.reachDelegateDeadline == deadline)
        #expect(progress.step(elapsed: QuitProgress.reachDelegateWithin) == .wait)
        #expect(progress.step(elapsed: deadline - 0.01) == .wait)
        #expect(progress.step(elapsed: deadline) == .finishWithoutAppKit)
        progress.reachDelegate()
        #expect(progress.step(elapsed: deadline) == .wait)
    }

    // MARK: The app

    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Every sheet goes through `appSheet`, which registers its `dismiss`; the confirmed quit closes
    /// them through the registry before it terminates, and keeps the last resort.
    @Test func everySheetInTheAppCanBeClosedByAQuit() throws {
        var direct: [String] = []
        for url in SourceCorpus.urls(under: "App/Sources") where url.lastPathComponent != "AppSheet.swift" {
            let lines = try SourceCorpus.text(at: url).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() {
                let code = line.components(separatedBy: "//").first ?? line
                if code.contains(".sheet(") || code.range(of: #"^\s*sheet\((item|isPresented):"#, options: .regularExpression) != nil {
                    direct.append("\(url.lastPathComponent):\(n + 1)")
                }
            }
        }
        #expect(direct.isEmpty, "a sheet presented without appSheet cannot be closed by ⌘Q: \(direct)")
        let sheet = try SourceCorpus.text("App/Sources/Support/AppSheet.swift")
        #expect(sheet.contains("@Environment(\\.dismiss)") && sheet.contains("OpenSheetRegistry.shared.opened(id)")
                && sheet.contains("OpenSheetRegistry.shared.closed(id)"))
        let quit = try SourceCorpus.text("App/Sources/Support/QuitController.swift")
        let confirmed = try #require(quit.range(of: "static func quitConfirmed()")).lowerBound
        let closing = try #require(quit.range(of: "private static func closeSheetsThenTerminate()")).lowerBound
        #expect(confirmed < closing && quit[confirmed..<closing].contains("closeSheetsThenTerminate()"))
        let body = String(quit[closing...])
        #expect(body.contains("sheetCloser.step(swiftUISheets: registry.order") && body.contains("registry.close(id)")
                && body.contains("window.endSheet(sheet)") && body.contains("NSApp.terminate(nil)"))
        #expect(quit.contains("progress.closeSheets("))
        #expect(quit.contains("finishWithoutAppKit()") && quit.contains("exit(0)"), "the last resort stays")
    }
}
