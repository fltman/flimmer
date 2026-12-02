import Foundation
import Testing

/// Small fixes, read in the app's source: none of them
/// can be seen without a GUI pass, so these hold the shape of each fix.
@Suite struct SmallFixesD4cTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func text(_ path: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    /// A narrow clip keeps the end of its name ("· take 4 av 4"), and the whole name is its help and its spoken label.
    @Test func aNarrowClipKeepsItsWholeNameWithinReach() throws {
        let timeline = try Self.text("App/Sources/Timeline/TimelineScreen.swift")
        #expect(timeline.contains(#".font(.caption2).lineLimit(1).truncationMode(.middle)"#))
        #expect(timeline.contains("let name = group?.label(for: track, collapsed: collapsed) ?? track.originalName"))
        #expect(timeline.contains(".help(Self.audioClipHelp(name, linked: linked, locked: locked))"))
        #expect(timeline.contains(".accessibilityLabel(group?.spoken(track) ?? track.originalName)"))
        let help = try #require(timeline.range(of: "static func audioClipHelp(_ name: String, linked: Bool, locked: Bool) -> String {")).lowerBound
        #expect(String(timeline[help...].prefix(500)).contains("case (false, false): name"), "the help starts with the whole name")
    }

    /// The mixer's popover has a real background, Apple's thick material, under its content.
    @Test func theMixersPopoverHasARealBackground() throws {
        let timeline = try Self.text("App/Sources/Timeline/TimelineScreen.swift")
        let editor = try #require(timeline.range(of: "audioEditor(entry.id, layout: layout)")).upperBound
        let after = String(timeline[editor...].prefix(160))
        #expect(after.contains(".background(.thickMaterial)") && after.contains(".presentationBackground(.thickMaterial)"))
    }

    /// The animatic's bar never shortens its titles: it is the bar with titles when it fits, else the
    /// same bar with the three tool buttons as symbols whose titles are their names.
    @Test func theAnimaticsBarFitsOrUsesSymbols() throws {
        let animatic = try Self.text("App/Sources/AudioTools/AnimaticScreen.swift")
        #expect(animatic.contains("ViewThatFits(in: .horizontal) {\n            bottomButtons(compact: false)\n            bottomButtons(compact: true)\n        }"))
        #expect(animatic.components(separatedBy: ".labelStyle(AnimaticBarLabelStyle(compact: compact))").count - 1 == 3,
                "Lägg till shot, Uppdatera bilder and Exportera video…")
        let style = try #require(animatic.range(of: "private struct AnimaticBarLabelStyle: LabelStyle {")).lowerBound
        #expect(String(animatic[style...].prefix(500)).contains(".labelStyle(.iconOnlyHitTarget)"), "a symbol keeps its title as its name")
    }

    /// Radera hörspel… is at the top of the play, with its facts, not below the sheet's visible part.
    @Test func deletingARadioPlayIsWithinTheSheet() throws {
        let sheet = try Self.text("App/Sources/AudioTools/RadioPlaySheet.swift")
        let detail = try #require(sheet.range(of: "private struct RadioPlayDetail: View {")).lowerBound
        let body = String(sheet[detail...])
        let delete = try #require(body.range(of: #"Button(L("radioPlaySheet.delete"), role: .destructive)"#)).lowerBound
        let cast = try #require(body.range(of: #"VoiceModelPicker(models: models, selection: $voiceModel)"#)).lowerBound
        let lines = try #require(body.range(of: #"Section(L("radioPlaySheet.linesHeader"))"#)).lowerBound
        #expect(delete < cast && delete < lines)
        #expect(body.components(separatedBy: "radioPlaySheet.delete\")").count - 1 == 1, "one delete button")
    }
}
