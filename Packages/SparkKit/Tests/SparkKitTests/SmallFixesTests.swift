import Foundation
import Testing
@testable import SparkKit

/// Three small fixes: the takes chooser and
/// the mixer open at their clip, a button that closes its sheet answers the AX press first, and
/// the "no models" banner can be hidden.
@MainActor
@Suite(.swedish) struct SmallFixesTests {
    // 20
    @Test @concurrent nonisolated func theTakesChooserStandsAtItsClip() async throws {
        let ts = try AppSource.read("App/Sources/Timeline/TimelineScreen.swift")
        let block = try #require(AppSource.body(of: "private func audioBlock", in: ts))
        let offset = try #require(block.range(of: ".offset(x: entry.start * pixelsPerSecond"))
        for anchor in ["Color.clear.popover(", ".popover(isPresented: Binding(get: { editingAudio"] {
            let r = try #require(block.range(of: anchor), "\(anchor)")
            #expect(r.lowerBound < offset.lowerBound, "\(anchor) after .offset stands at the clip's place before the offset: x = 0")
        }
    }

    // 22
    @Test @concurrent nonisolated func aButtonThatClosesItsSheetAnswersTheAXCallFirst() async throws {
        let button = try AppSource.read("App/Sources/Support/TitledButton.swift")
        let fire = try #require(AppSource.body(of: "@objc func fire", in: button))
        #expect(fire.contains("DispatchQueue.main.async"), "dismiss() inside AXPress: kAXErrorCannotComplete (−25200)")
        #expect(button.contains("var dismisses"))
        let sheet = try AppSource.read("App/Sources/Support/ToolSheet.swift")
        #expect(sheet.contains("identifier: \"toolSheet.done\", dismisses: true"))
        for (path, id) in [("App/Sources/Timeline/PackageExportJob.swift", "packageExport.close"), ("App/Sources/Projects/ProjectPackageViews.swift", "projectPackage.close")] {
            let source = try AppSource.read(path)
            #expect(!source.contains("identifier: \"\(id)\") {"), "\(path): a button that closes its sheet answers first")
        }
    }

    // 24
    @Test @concurrent nonisolated func theNoModelsNoticeCanBeHiddenAndSendStillSaysWhy() async throws {
        var notice = PromptBlockedNotice()
        notice.update(.noModels)
        #expect(notice.isShown && notice.canHide, "a banner that cannot be closed takes the board's room for good")
        notice.hide()
        #expect(!notice.isShown)
        #expect(notice.sendHelp == GenerationAvailability.noModels.message, "the send button is off with the reason")
        notice.update(.noModels)
        #expect(!notice.isShown, "the same reason again stays hidden")
        notice.update(.noKeys)
        #expect(notice.isShown, "another block shows it")
        notice.hide(); notice.update(.ready); notice.update(.noKeys)
        #expect(notice.isShown, "after a time without a block it shows again")
        notice.hide(); notice.show()
        #expect(notice.isShown, "the key button shows it again")
        // The bar shows it from the notice, has the hide button, and the way back beside Skicka.
        let bar = try AppSource.read("App/Sources/Generation/PromptBar.swift")
        #expect(bar.contains("if model.isBlocked, blockedNotice.isShown { keyNotice }"))
        #expect(bar.contains("blockedNotice.hide()") && bar.contains("blockedNotice.show()"))
    }
}
