import AppKit
import SwiftUI
import Testing
@testable import SparkKit

// BLOCK FIXES-B, I17, MEASURED WITHOUT A SCREEN. The screenplay editor's bar steps down as its
// column narrows (`ScreenplayScreen.bar`, a ViewThatFits): the element picker from segments to a
// pop-up, then the menus and panel switches to their icons. In the smallest window (1000 points)
// with the inspector open the column was narrower than the narrowest of those, and ViewThatFits
// then shows the last one anyway, wider than its room and centred: the bar was cut off on the
// left (the element picker showed as "…ling"). A fourth step puts the two menus and the two
// panel switches in one More menu. These tests build the bar's steps out of the same controls,
// with the app's own words in both languages, and ask how wide each one is.

/// The bar's steps as the app builds them (the same kinds of control, the same words and
/// symbols, the same `fixedSize`), without the app's actions.
struct BarStandIn: View {
    enum Step { case segmented, menu, compact, overflow }
    let step: Step
    let words: [String: String]
    
    @State private var element = ScreenplayElement.parenthetical

    private func label(_ key: String, _ symbol: String, iconOnly: Bool) -> some View {
        Group {
            if iconOnly { Label(words[key] ?? key, systemImage: symbol).labelStyle(.iconOnly) } else { Label(words[key] ?? key, systemImage: symbol) }
        }
    }

    private var picker: some View {
        Picker("", selection: $element) {
            ForEach(ScreenplayElement.allCases) { Text(words["screenplay.element.\($0.rawValue)"] ?? $0.rawValue).tag($0) }
        }
    }

    var body: some View {
        HStack {
            Group {
                if step == .segmented { picker.pickerStyle(.segmented) } else { picker.pickerStyle(.menu) }
            }
            .fixedSize().labelsHidden()
            Spacer(minLength: 8)
            let compact = step == .compact || step == .overflow
            if step == .overflow {
                Menu { Text(verbatim: "") } label: { label("screenplay.more", "ellipsis.circle", iconOnly: true) }.fixedSize()
            } else {
                Menu { Text(verbatim: "") } label: { label("screenplay.fileMenu", "doc.text", iconOnly: compact) }.fixedSize()
                Menu { Text(verbatim: "") } label: { label("screenplay.tools", "wand.and.sparkles", iconOnly: compact) }.fixedSize()
                Toggle(isOn: .constant(false)) { label("screenplay.comments", "text.bubble", iconOnly: compact) }.toggleStyle(.button).fixedSize()
                Toggle(isOn: .constant(false)) { label("screenplay.versions", "clock.arrow.circlepath", iconOnly: compact) }.toggleStyle(.button).fixedSize()
            }
            Circle().frame(width: 8, height: 8)
            if !compact { Text(words["screenplay.status.connecting"] ?? "").font(.callout).lineLimit(1).fixedSize() }
        }
        .padding(8)
    }
}

@Suite struct ScreenplayBarWidthTests {
    /// The editor's column in the smallest window with the inspector open: the inspector's
    /// narrowest (340) and widest (520) column for a screenplay panel (`ProjectScreen`).
    nonisolated static let smallestWindow: CGFloat = 1000
    nonisolated static let columns: [CGFloat] = [smallestWindow - 340, smallestWindow - 520]

    nonisolated static func barWords(_ language: String) throws -> [String: String] {
        let strings = try FolderLanguageTests.catalog(.app).strings
        var words: [String: String] = [:]
        for (key, entry) in strings where key.hasPrefix("screenplay.") {
            words[key] = FolderLanguageTests.variants(entry.localizations[language])[""]
        }
        let kit = try FolderLanguageTests.catalog(.kit).strings
        for element in ScreenplayElement.allCases {
            let key = "screenplay.element.\(element.rawValue)"
            words[key] = FolderLanguageTests.variants(kit[key]?.localizations[language])[""]
        }
        return words
    }

    @MainActor static func barWidth(_ step: BarStandIn.Step, _ words: [String: String]) -> CGFloat {
        let host = NSHostingView(rootView: BarStandIn(step: step, words: words))
        return host.fittingSize.width
    }

    @Test(arguments: ["sv", "en"]) @concurrent nonisolated func theNarrowestStepFitsTheSmallestColumn(_ language: String) async throws {
        let words = try Self.barWords(language)
        #expect(words["screenplay.more"] != nil && words["screenplay.element.parenthetical"] != nil)
        let widths = await MainActor.run { [BarStandIn.Step.segmented, .menu, .compact, .overflow].map { Self.barWidth($0, words) } }
        // Each step is narrower than the one before.
        #expect(widths == widths.sorted(by: >), "\(language): \(widths)")
        let narrowest = try #require(Self.columns.min())
        #expect(widths[3] <= narrowest, "\(language): the narrowest step is \(widths[3]) points, the column \(narrowest)")
        // With room to spare: the step before it measured about 400 points here and was still cut
        // off in the app, so the last one is well under that.
        #expect(widths[3] <= 300, "\(language): the narrowest step is \(widths[3]) points")
    }

    /// In the column, ViewThatFits with the four steps places the element picker inside it.
    @Test(arguments: ["sv", "en"]) @concurrent nonisolated func nothingIsCutOffOnTheLeft(_ language: String) async throws {
        let words = try Self.barWords(language)
        for column in Self.columns { await MainActor.run {
            let bar = ViewThatFits(in: .horizontal) {
                BarStandIn(step: .segmented, words: words)
                BarStandIn(step: .menu, words: words)
                BarStandIn(step: .compact, words: words)
                BarStandIn(step: .overflow, words: words)
            }
            let host = NSHostingView(rootView: bar.frame(width: column))
            host.frame = CGRect(x: 0, y: 0, width: column, height: 60)
            host.layoutSubtreeIfNeeded()
            let fitting = host.fittingSize.width
            #expect(fitting <= column, "\(language), column \(column): the bar is \(fitting) points")
        } }
    }
}

/// The app's bar has the fourth step, last, and it is the More menu without the avatars and the switches.
@Suite struct ScreenplayBarSourceTests {
    @Test func theBarStepsDownToOneMenu() throws {
        let screen = try LanguageBoundaryTests.appSource("Screenplay/ScreenplayScreen.swift")
        let fits = try #require(screen.range(of: "ViewThatFits(in: .horizontal) {"))
        let steps = screen[fits.upperBound...].prefix(400)
        #expect(steps.contains("""
                bar(segmented: true, compact: false)
                bar(segmented: false, compact: false)
                bar(segmented: false, compact: true)
                bar(segmented: false, compact: true, overflow: true)
            }
"""))
        #expect(screen.contains("} else if session != nil, overflow {\n                moreMenu"))
        #expect(screen.contains("if let session, !overflow {\n                ScreenplayCollaboratorAvatars"))
        let more = try #require(screen.range(of: "private var moreMenu: some View {"))
        let menu = screen[more.upperBound...].prefix(1800)
        #expect(menu.contains("{ fileMenuItems }") && menu.contains("{ toolsMenuItems }") && menu.contains("ForEach([ScreenplayPanel.comments, .versions])"))
    }
}
