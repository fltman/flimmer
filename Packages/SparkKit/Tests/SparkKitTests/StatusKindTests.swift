import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SparkKit

/// `StatusKind`: one symbol per state, and the state as a word for a screen reader, once.
@Suite struct StatusKindTests {
    @Test func everyStateHasItsOwnSymbolAndTheTriangleIsNeverAnError() {
        #expect(StatusKind.error.symbolName == "xmark.square.fill")
        #expect(StatusKind.warning.symbolName == "exclamationmark.triangle.fill")
        #expect(StatusKind.info.symbolName == "info.circle")
        #expect(StatusKind.success.symbolName == "checkmark.circle.fill")
        #expect(StatusKind.progress.symbolName == nil, "going on is a progress indicator and the word")
        let symbols = StatusKind.allCases.compactMap(\.symbolName)
        #expect(Set(symbols).count == symbols.count)
        #expect(!symbols.contains { $0.hasPrefix("xmark.circle") }, "xmark.circle means clear or remove")
        #expect(Set(StatusKind.allCases.map(\.colorAssetName)).count == 5)
    }

    @Test(.swedish) func aScreenReaderGetsTheStateAsAWordInSwedish() {
        #expect(StatusKind.error.spoken("Servern svarar inte.") == "Fel: Servern svarar inte.")
        #expect(StatusKind.warning.spoken("Originalet finns inte kvar") == "Varning: Originalet finns inte kvar")
        #expect(StatusKind.info.spoken("Priset är ungefärligt.") == "Upplysning: Priset är ungefärligt.")
        #expect(StatusKind.success.spoken("Filmen är exporterad") == "Klart: Filmen är exporterad")
        #expect(StatusKind.progress.spoken("Renderar") == "Pågår: Renderar")
        #expect(StatusKind.error.spoken("  ") == "Fel")
        #expect(StatusKind.allCases.map(\.word) == ["Fel", "Varning", "Upplysning", "Klart", "Pågår"])
    }

    @Test(.english) func andInEnglish() {
        #expect(StatusKind.error.spoken("The server does not answer.") == "Error: The server does not answer.")
        #expect(StatusKind.warning.spoken("The original is gone") == "Warning: The original is gone")
        #expect(StatusKind.info.spoken("The price is approximate.") == "Note: The price is approximate.")
        #expect(StatusKind.success.spoken("The movie is exported") == "Done: The movie is exported")
        #expect(StatusKind.progress.spoken("Rendering") == "In progress: Rendering")
        #expect(StatusKind.allCases.map(\.word) == ["Error", "Warning", "Note", "Done", "In progress"])
    }

    /// Not twice: a text that already opens with the state is said as it is.
    @Test(.swedish) func aTextThatAlreadySaysTheStateIsNotPrefixedInSwedish() {
        for text in ["Kunde inte spara projektet.", "Misslyckades", "Misslyckades: timeout", "Det gick inte att öppna filen", "Fel i planen", "Fel: okänt"] {
            #expect(StatusKind.error.spoken(text) == text, "\(text)")
        }
        #expect(StatusKind.warning.spoken("Varning: disken är nästan full") == "Varning: disken är nästan full")
        #expect(StatusKind.success.spoken("Klart") == "Klart")
        #expect(StatusKind.success.spoken("Sparat i projektet") == "Sparat i projektet")
        #expect(StatusKind.progress.spoken("Väntar på servern") == "Väntar på servern")
        // A server's or a provider's own English words, in a Swedish app.
        #expect(StatusKind.error.spoken("Failed to fetch") == "Failed to fetch")
        #expect(StatusKind.error.spoken("Could not connect") == "Could not connect")
        // Whole words only, and only the state's own words.
        #expect(StatusKind.error.spoken("Felicia saknar röst") == "Fel: Felicia saknar röst")
        #expect(StatusKind.error.spoken("Varning: x") == "Fel: Varning: x")
        #expect(StatusKind.warning.spoken("Kunde inte läsa två filer") == "Varning: Kunde inte läsa två filer")
        // Case and leading space do not matter.
        #expect(StatusKind.error.spoken(" kunde inte spara") == "kunde inte spara")
    }

    @Test(.english) func aTextThatAlreadySaysTheStateIsNotPrefixedInEnglish() {
        for text in ["Couldn't save the project.", "Couldn’t save the project.", "Could not open the file", "Failed", "Error: unknown", "Can't reach the server"] {
            #expect(StatusKind.error.spoken(text) == text, "\(text)")
        }
        #expect(StatusKind.warning.spoken("Warning: the disk is almost full") == "Warning: the disk is almost full")
        #expect(StatusKind.success.spoken("Saved") == "Saved")
        #expect(StatusKind.error.spoken("Errors are rare") == "Error: Errors are rare")
    }

    @Test func theOpeningsComeFromTheCatalogInBothLanguages() {
        for kind in StatusKind.allCases {
            Localization.$override.withValue(.swedish) { #expect(!kind.openings.isEmpty, "\(kind) sv") }
            Localization.$override.withValue(.english) { #expect(!kind.openings.isEmpty, "\(kind) en") }
            #expect(!StatusKind.englishOpenings(kind).isEmpty)
        }
        #expect(StatusKind.split(" Kunde inte | Fel||") == ["kunde inte", "fel"])
    }

    /// What used to say a state with a symbol of its own now says it with the state's.
    @Test func theSharedPlacesUseTheStatesSymbols() {
        #expect(MissingPanelMark.symbolName == StatusKind.warningSymbol)
        #expect(SiblingCallStatus.failed.systemImage == StatusKind.errorSymbol)
        #expect(SiblingCallStatus.invalid.systemImage == StatusKind.errorSymbol)
        #expect(SiblingCallStatus.done.systemImage == StatusKind.successSymbol)
        #expect(SiblingCallStatus.failed.kind == .error && SiblingCallStatus.invalid.kind == .error && SiblingCallStatus.done.kind == .success)
        #expect(SiblingCallStatus.skipped.kind == nil && SiblingCallStatus.cancelled.kind == nil && SiblingCallStatus.reverted.kind == nil)
    }

    // MARK: The Debug-only gallery (`-debugStatusGallery YES`)

    static let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized

    static func text(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }

    @Test func theGalleryIsDebugOnlyReadFromTheArgumentDomainAndRefusedInARelease() throws {
        let gallery = try Self.text("App/Sources/Support/DebugStatusGallery.swift")
        #expect(gallery.hasPrefix("#if DEBUG\n") && gallery.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("#endif"))
        #expect(!gallery.contains("\n#if ") && !gallery.contains("#else"), "one #if, around the whole file")
        #expect(gallery.contains("UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[argument]"))
        #expect(!gallery.contains("UserDefaults.standard.bool(") && !gallery.contains("ProcessInfo.processInfo.environment"))
        #expect(gallery.contains("static let argument = \"debugStatusGallery\""))
        let app = try Self.text("App/Sources/SparkApp.swift")
        #expect(app.contains("#if DEBUG\n        // `-debugStatusGallery YES` (Debug only)"))
        #expect(app.contains("if DebugStatusGallery.isRequested { DebugStatusGalleryView() } else { content }\n        #else\n        content\n        #endif"))
        #expect(app.components(separatedBy: "DebugStatusGallery").count == 3, "named only inside that block")
        let guards = try Self.text("Tools/lib/release-guard.zsh")
        #expect(guards.contains("STATUS_GALLERY_SWITCH_PATTERN='debugStatusGallery|DebugStatusGallery|the status gallery is shown in this run'"))
        #expect(guards.contains("status_gallery_switch_traces_in_app \"statusgalleriet (-debugStatusGallery)\""))
        #expect(gallery.contains("the status gallery is shown in this run"))
    }

    /// Every state is in the gallery as a row, a band and a mark, with an identifier a pass can find.
    @Test func theGalleryShowsEveryStateAsARowABandAndAMark() throws {
        let gallery = try Self.text("App/Sources/Support/DebugStatusGallery.swift")
        for id in ["statusGallery.row.\\(kind.rawValue)", "statusGallery.band.\\(kind.rawValue)", "statusGallery.mark.\\(kind.rawValue)",
                   "statusGallery.band.button.\\(kind.rawValue)", "statusGallery.marksOnPicture", "statusGallery.accentButton"] {
            #expect(gallery.contains(id), "\(id)")
        }
        #expect(gallery.components(separatedBy: "ForEach(StatusKind.allCases").count >= 5)
    }

    // MARK: The app's views (read as source: the app target has no unit tests)

    @Test func theColourIsOnTheSymbolAndTheTextInTheLabelColour() throws {
        let views = try Self.text("App/Sources/Support/StatusViews.swift")
        // A row: the symbol in the state's colour, the words primary (or secondary for a detail).
        #expect(views.contains("Image(systemName: symbol).foregroundStyle(kind.color)"))
        #expect(views.contains("Text(verbatim: text).foregroundStyle(prominent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))"))
        // No text is ever given the state's colour, and going on is a progress indicator.
        #expect(!views.contains("Text(verbatim: text).foregroundStyle(kind.color)") && !views.contains("Text(text).foregroundStyle(kind"))
        #expect(views.contains("ProgressView().controlSize(.small)"))
        // The state as a word, through the type, for a row, a band, a mark and a lone symbol.
        #expect(views.components(separatedBy: "kind.spoken(").count >= 4 && views.contains("kind?.spoken(text)"))
        // A lone symbol with words beside it is decoration; with a label it says the state.
        #expect(views.contains("content.accessibilityHidden(true)") && views.contains(".accessibilityLabel(kind.spoken(label))"))
    }

    /// Pass 6: the marks on a picture were broken letter by letter ("F/el", "Va/rn/in/g").
    @MainActor @Test func aMarkOfferedLessThanItsWordNeedsKeepsItsWidthAndIsOneLine() async throws {
        // A mark as the app draws it: a symbol and a word in a capsule.
        func mark(kept: Bool) -> some View {
            let content = HStack(spacing: 3) { Image(systemName: "xmark.square.fill").imageScale(.small); Text(verbatim: "Upplysning") }
                .font(.caption2.weight(.semibold))
            return Group { if kept { content.keepsItsWidth() } else { content } }.padding(.horizontal, 7).padding(.vertical, 2.5)
        }
        let ideal = NSHostingView(rootView: mark(kept: true)).fittingSize
        #expect(ideal.width > 50 && ideal.height < 24, "one line: \(ideal)")
        // Offered a third of what it needs (five marks in a third of a row):
        let squeezed = NSHostingController(rootView: mark(kept: false)).sizeThatFits(in: CGSize(width: ideal.width / 3, height: 10_000))
        #expect(squeezed.height > ideal.height * 1.5, "without the rule the word breaks into lines: \(squeezed)")
        let kept = NSHostingController(rootView: mark(kept: true)).sizeThatFits(in: CGSize(width: ideal.width / 3, height: 10_000))
        #expect(abs(kept.width - ideal.width) < 0.5 && abs(kept.height - ideal.height) < 0.5, "with it the mark is as wide and as high as its word: \(kept) against \(ideal)")
        // The shared mark uses the rule, and the gallery shows one picture per row.
        let views = try await AppSource.load("App/Sources/Support/StatusViews.swift")
        let chip = try #require(views.range(of: "struct StatusChip: View").map { String(views[$0.lowerBound...].prefix(2200)) })
        #expect(chip.contains(".keepsItsWidth()"))
        let gallery = try await AppSource.load("App/Sources/Support/DebugStatusGallery.swift")
        #expect(!gallery.contains("HStack(spacing: 0) {\n                        ForEach([Color.white, Color.gray, Color.black]"))
    }

    /// High priority can stand on every card of the board: it is a neutral mark (a filled flag
    /// and the word in the label colour), not a warning, so real warnings do not drown.
    @Test func highPriorityIsANeutralMarkAndNotAWarning() throws {
        let board = try Self.text("App/Sources/Shots/ShotBoardView.swift")
        let mark = try #require(board.range(of: "struct PriorityMark: View").map { String(board[$0.lowerBound...]) })
        #expect(mark.contains(#"Image(systemName: high ? "flag.fill" : "flag")"#))
        #expect(mark.contains(".foregroundStyle(high ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))"))
        #expect(!mark.contains("StatusKind") && !mark.contains("StatusChip"), "no state colour and no state mark for a priority")
        // No priority anywhere in the shot views is drawn in the warning's colour.
        for file in ["App/Sources/Shots/ShotBoardView.swift", "App/Sources/Shots/ShotViews.swift"] {
            for line in try Self.text(file).split(separator: "\n") where line.contains("priority") {
                #expect(!line.contains("StatusKind.warning"), "\(file): \(line)")
            }
        }
    }

    /// The accent is the icon's orange, so no CATEGORY is orange either: a prop, act 3, the
    /// "AI-modell" step, the day-out-of-days code WF, the relation "family", the closeness
    /// "intimate", a medium consequence, the goldenrod revision, and the palettes that give a
    /// person, a co-writer or a part of the structure a colour.
    @Test func noCategoryColourIsOrange() throws {
        for file in ["App/Sources/ScreenplayTools/ScreenplayCastViews.swift", "App/Sources/ScreenplayTools/DramaturgPanel.swift",
                     "App/Sources/ScreenplayTools/StoryClockPane.swift", "App/Sources/Canvas/PromptInfoPanel.swift",
                     "App/Sources/Production/ProductionScreen.swift", "App/Sources/Screenplay/ScriptVersionsPanel.swift",
                     "App/Sources/Screenplay/ScreenplayPresence.swift", "App/Sources/Screenplay/ScriptStructurePanel.swift",
                     "App/Sources/Projects/ProjectScreen.swift"] {
            for line in try Self.text(file).split(separator: "\n") {
                let code = line.components(separatedBy: "//").first ?? ""
                #expect(!code.contains(".orange") && !code.contains("systemOrange") && !code.contains("Color.orange"), "\(file): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    /// The mark of a missing file has ONE identifier wherever it is drawn: in the panels and,
    /// as an element of its own, on a canvas node (pass 6 found no such id on the canvas).
    @Test func theMissingMarkHasItsIdentifierOnTheCanvasToo() throws {
        let views = try Self.text("App/Sources/Support/MissingMediaViews.swift")
        #expect(views.contains(#"static let mark = "media.missingMark""#))
        #expect(views.contains(".accessibilityIdentifier(MissingMediaMarkIdentifier.mark)"))
        let canvas = try Self.text("App/Sources/Canvas/CanvasAccessibility.swift")
        #expect(canvas.contains("mark.setAccessibilityIdentifier(MissingMediaMarkIdentifier.mark)"))
        #expect(canvas.contains("missingMarkElement(for: node, in: element)"))
        // The two looks are the two states, and nothing else decides between them.
        let layers = try Self.text("App/Sources/Canvas/CanvasLayers.swift")
        #expect(layers.contains("if state == .missing, kind != .audio { contents = nil }"), "gone: the plate, no picture under the words")
        #expect(layers.contains("guard let path = missing?.thumbnail ?? node.thumbnailUrl ?? node.url"), "thumbnailOnly: the thumbnail, with the strip")
    }

    /// "Radera shot" is in every menu of a shot and "Radera scen…" in a scene's own menu, with
    /// the trash and the question the scene menu has.
    @Test func deleteShotAndDeleteSceneAreInTheirContextMenus() throws {
        let views = try Self.text("App/Sources/Shots/ShotViews.swift"), board = try Self.text("App/Sources/Shots/ShotBoardView.swift")
        #expect(views.components(separatedBy: "DeleteShotButton(session: session, shotId:").count - 1 == 3, "the strip, the storyboard card and the shot list's row")
        #expect(board.components(separatedBy: "DeleteShotButton(session: session, shotId:").count - 1 == 1, "the board's card")
        #expect(views.components(separatedBy: "DeleteSceneButton(session: session, scene:").count - 1 == 2, "the storyboard's and the shot list's scene header")
        #expect(board.contains("session.structureTrash.delete(.shot(shotId), undoManager: session.undo.shots)"), "the trash, as one undo step")
        // One question for a story or a scene, used by the scene menu and the headers alike.
        #expect(views.components(separatedBy: ".structureDeleteDialog(session: session, request:").count - 1 == 3)
        #expect(!views.contains("@State private var pendingDelete: PendingDelete?"), "the scene menu has no dialog of its own any more")
    }

    @Test func theShotStatusMarkIsNotWhiteTextOnTheStatusColour() throws {
        let style = try Self.text("App/Sources/Support/StatusStyle.swift")
        #expect(style.contains("StatusChip(status.kind, status.title, onImage: onImage, spoken: L(\"status.spoken\", status.title))"))
        #expect(!style.contains("AnyShapeStyle(.white)") && !style.contains("status.color.opacity(onImage ? 0.9"))
        #expect(style.contains("case .inProgress: .progress") && style.contains("case .needsReview: .warning") && style.contains("case .approved, .done: .success"))
        let views = try Self.text("App/Sources/Support/StatusViews.swift")
        #expect(views.contains("Text(verbatim: text).foregroundStyle(onImage ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))"))
        #expect(views.contains(".environment(\\.colorScheme, onImage ? .dark : scheme)"), "on a picture the symbol is the dark variant")
    }

    @Test func theOldWarningTokenIsGoneAndTheSharedErrorRowIsAnError() throws {
        let theme = try Self.text("App/Sources/Support/SparkTheme.swift")
        #expect(!theme.contains("static let sparkWarning"))
        let tools = try Self.text("App/Sources/ScreenplayTools/ScreenplayTools.swift")
        #expect(tools.contains("StatusLabel(.error, message).font(.caption)"))
        let login = try Self.text("App/Sources/Session/LoginView.swift")
        #expect(login.contains("StatusLabel(.error, error)") && login.contains("StatusLabel(.success, notice)"))
        // The bands are the shared one.
        #expect(try Self.text("App/Sources/Generation/PromptBar.swift").contains("StatusBanner(.warning, model.blockedMessage ?? \"\", cornerRadius: 10, subjectSymbol: \"key.slash\", textIdentifier: \"prompt.keyNotice\")"))
        #expect(try Self.text("App/Sources/Projects/StartPage.swift").contains("StatusBanner(.warning, text, subjectSymbol: \"wifi.slash\", fillsWidth: false)"))
        #expect(try Self.text("App/Sources/SparkApp.swift").contains("StatusBanner(.warning, message, cornerRadius: 0)"))
        // An unknown price is a warning in the paid dialog.
        #expect(try Self.text("App/Sources/Support/PaidActionConfirmation.swift").contains("if estimate == .unknown { StatusSymbol(.warning) }"))
    }
}
