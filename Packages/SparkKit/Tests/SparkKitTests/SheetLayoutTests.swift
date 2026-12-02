import AppKit
import SwiftUI
import Testing
@testable import SparkKit

// LAYOUT, MEASURED WITHOUT A SCREEN: views hosted in an `NSHostingView` of a given size, and
// the room each part was really placed in read from inside the layout. No window is shown.
//
//  - A sheet's root with a MINIMUM width, in a sheet that is narrower: what `.frame(minWidth:)`
//    does (the content is laid out at the minimum and sticks out on both sides: the prompt
//    history's search field 18 points outside the sheet) and what `SqueezableFrame` does (the
//    content is laid out in the width the sheet has).
//  - The shot list's row: its cells fill the row's width exactly, at any width.
//  - A field whose text does not fit ends with "…".

/// Records the bounds a layout was placed in (and so the width its content really got).
@MainActor final class PlacedBounds {
    var all: [String: CGRect] = [:]
}

/// A layout that only reports where it was placed, then gives its one child all of it.
struct Recording: Layout {
    let key: String
    let into: PlacedBounds
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        MainActor.assumeIsolated { into.all[key] = bounds }
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

@Suite @MainActor struct SheetLayoutTests {
    /// Lays `view` out in a hosting view of `size` (as a sheet of that size would).
    static func host<V: View>(_ view: V, size: CGSize) -> NSHostingView<V> {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        return host
    }

    /// A sheet's content like the prompt history's: a filter row with padding, and a list.
    static func content(_ placed: PlacedBounds) -> some View {
        Recording(key: "content", into: placed) {
            VStack(spacing: 0) {
                Recording(key: "row", into: placed) {
                    HStack {
                        Color.red.frame(minWidth: 140, maxWidth: .infinity).frame(height: 22)
                        Color.blue.frame(width: 170, height: 22)
                        Color.green.frame(width: 24, height: 22)
                    }
                    .padding(10)
                }
                Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    static let minimum = CGSize(width: 800, height: 500), ideal = CGSize(width: 960, height: 620), maximum = CGSize(width: 1400, height: 900)

    @Test func aFrameWithAMinimumLaysItsContentOutWiderThanANarrowerSheet() throws {
        // The fault, reproduced: the sheet is 744 points wide, its root asks for at least 800.
        let placed = PlacedBounds()
        let view = Self.content(placed).frame(minWidth: Self.minimum.width, idealWidth: Self.ideal.width, maxWidth: Self.maximum.width,
                                              minHeight: Self.minimum.height, idealHeight: Self.ideal.height, maxHeight: Self.maximum.height)
        _ = Self.host(view, size: CGSize(width: 744, height: 560))
        let content = try #require(placed.all["content"])
        #expect(content.width == 800, "the content was laid out at the minimum, not in the sheet's width")
        // Centred: 28 points outside on each side. With the row's 10 points of padding its first
        // control starts 18 points outside the sheet: the number the pass read on screen.
        #expect(content.minX == -28 && content.maxX == 744 + 28)
        #expect(content.minX + 10 == -18)
    }

    @Test func aSqueezableFrameLaysItsContentOutInTheWidthTheSheetHas() throws {
        for width in [744.0, 600, 800, 960, 1200] {
            let placed = PlacedBounds()
            _ = Self.host(Self.content(placed).squeezableFrame(minimum: Self.minimum, ideal: Self.ideal, maximum: Self.maximum),
                          size: CGSize(width: width, height: 560))
            let content = try #require(placed.all["content"]), row = try #require(placed.all["row"])
            // Nothing is outside the sheet: the content and its filter row lie within 0…width.
            #expect(content.minX >= 0 && content.maxX <= width + 0.5, "width \(width): content \(content)")
            #expect(row.minX >= 0 && row.maxX <= width + 0.5, "width \(width): row \(row)")
            #expect(abs(content.width - width) < 0.5, "width \(width): content \(content) row \(row)")
        }
    }

    @Test func theSheetStillSaysWhatSizeItWantsAndWhatItsLimitsAre() {
        // What the system asks a sheet's root: its ideal size (no offer), its smallest (zero) and
        // its largest (infinity). The same answers as the frame it replaces.
        let frame = SqueezableFrame(minimum: Self.minimum, ideal: Self.ideal, maximum: Self.maximum)
        func size(_ w: CGFloat?, _ h: CGFloat?) -> CGSize {
            CGSize(width: SqueezableFrame.length(proposed: w, minimum: frame.minimum.width, ideal: frame.ideal.width, maximum: frame.maximum.width),
                   height: SqueezableFrame.length(proposed: h, minimum: frame.minimum.height, ideal: frame.ideal.height, maximum: frame.maximum.height))
        }
        #expect(size(nil, nil) == Self.ideal)
        #expect(size(0, 0) == Self.minimum)
        #expect(size(.infinity, .infinity) == Self.maximum)
        #expect(size(744, 560) == CGSize(width: 744, height: 560), "a real offer below the minimum is taken as it is")
        #expect(size(2000, 1000) == Self.maximum)
        // Hosted with no size given, the view's own fitting size is its ideal.
        let host = NSHostingView(rootView: Color.gray.squeezableFrame(minimum: Self.minimum, ideal: Self.ideal, maximum: Self.maximum))
        #expect(host.fittingSize == Self.ideal)
    }

    // MARK: The shot list's row

    @Test func theShotListsCellsFillTheRowExactlyAtAnyWidth() {
        for available in [ShotListColumns.minimumWidth, 760, 900, ShotListColumns.comfortableWidth, 1160, 1078, 1400, 2000] {
            let columns = ShotListColumnLayout.columns(available: available)
            let metrics = ShotListColumns.metrics(available: available)
            #expect(columns.count == 9)
            #expect(columns[0].x == metrics.edge)
            let last = columns[8]
            // The last column ends one edge before the row's end: no empty strip to the right.
            #expect(abs(last.x + last.width + metrics.edge - available) < 0.5, "available \(available): ends at \(last.x + last.width)")
            for (a, b) in zip(columns, columns.dropFirst()) { #expect(abs(a.x + a.width + metrics.spacing - b.x) < 0.01) }
            // With room, the short columns have their full widths; the name and the texts take the rest.
            if available >= ShotListColumns.comfortableWidth {
                #expect(columns[1].width == ShotListColumns.picture && columns[3].width == ShotListColumns.type && columns[6].width == ShotListColumns.deadline)
                #expect(metrics.edge == ShotListColumns.edge && metrics.spacing == ShotListColumns.spacing)
            }
        }
        // Narrower than the columns' smallest widths: the row keeps the narrowest width (the list then scrolls sideways).
        let narrowest = ShotListColumns.metrics(available: 600)
        #expect(ShotListColumnLayout.columns(available: 600).last.map { $0.x + $0.width + narrowest.edge } == ShotListColumns.minimumWidth)
    }

    /// Pass 6: in a 1000 pt window the list is about 760 pt wide, and Beskrivning (x 1022) and
    /// Dialog (x 1174) lay outside the window's edge (1040). The list now FITS: every column
    /// gives way down to its smallest width, and it scrolls sideways only below that.
    @Test func theShotListFitsA1000PointWindowAndScrollsSidewaysOnlyBelowItsSmallestWidths() {
        #expect(ShotListColumns.minimumWidth <= 760, "the list fits beside the sidebar in a 1000 pt window: \(ShotListColumns.minimumWidth)")
        let columns = ShotListColumnLayout.columns(available: 760)
        let description = columns[ShotListColumn.description.rawValue], dialogue = columns[ShotListColumn.dialogue.rawValue]
        #expect(description.x + description.width <= 760 && dialogue.x + dialogue.width <= 760, "both text columns end inside the list")
        #expect(description.width >= 70 && dialogue.width >= 70, "and are still wide enough to read a few words")
        // No column is ever under its smallest width, and none shrinks when the list gets wider.
        var before = ShotListColumns.metrics(available: ShotListColumns.minimumWidth)
        #expect(before.number >= 28 && before.type >= 96 && before.status >= 96 && before.length >= 48 && before.deadline >= 84 && before.name >= 90)
        #expect(before.picture == ShotListColumns.picture, "the thumbnail keeps its width")
        for available in stride(from: ShotListColumns.minimumWidth, through: 1500, by: 7) {
            let m = ShotListColumns.metrics(available: available)
            for column in ShotListColumn.allCases where column != .dialogue {
                #expect(m.width(of: column) >= before.width(of: column), "\(column) shrank at \(available)")
            }
            #expect(m.dialogue >= 70, "dialogue \(m.dialogue) at \(available)")
            #expect(abs(2 * m.edge + 8 * m.spacing + ShotListColumn.allCases.map(m.width(of:)).reduce(0, +) - available) < 0.5)
            before = m
        }
        // At the comfortable width the columns are what they were before the change.
        let comfortable = ShotListColumns.metrics(available: ShotListColumns.comfortableWidth)
        #expect(comfortable.type == 124 && comfortable.deadline == 110 && comfortable.name == 120 && comfortable.description >= 140)
        // A hosted list that is offered 760 points is 760 wide, not wider: it does not scroll sideways.
        #expect(NSHostingView(rootView: ShotListColumnLayout { Color.gray }.frame(width: 760)).fittingSize.width == 760)
    }

    @Test func aHostedRowIsAsWideAsItsPlaceAndItsLastCellEndsAtTheEdge() throws {
        for width in [760.0, 1160, 1400] {
            let placed = PlacedBounds()
            let row = ShotListCells { column in
                if column == .dialogue { Recording(key: "dialogue", into: placed) { Color.blue.frame(maxWidth: .infinity) } } else { Color.gray.frame(maxWidth: .infinity) }
            }
            _ = Self.host(Recording(key: "row", into: placed) { row }.frame(maxWidth: .infinity, alignment: .leading), size: CGSize(width: width, height: 44))
            let whole = try #require(placed.all["row"]), last = try #require(placed.all["dialogue"])
            #expect(abs(whole.width - width) < 0.5, "the row fills its place: \(whole) of \(width), last \(last)")
            #expect(abs(last.maxX - (width - ShotListColumns.metrics(available: width).edge)) < 0.5, "the last cell ends at \(last.maxX)")
        }
        // Asked what it would like, a row is the narrowest the columns can be (what `ViewThatFits` goes by).
        #expect(NSHostingView(rootView: ShotListColumnLayout { Color.gray }).fittingSize.width == ShotListColumns.minimumWidth)
    }

    // MARK: A field whose text does not fit

    @Test func aPlainFieldWithATruncationModeEndsATextThatDoesNotFitWithAnEllipsis() async throws {
        // The shot list's cells are plain text fields. Without a truncation mode AppKit clips the
        // text where the field ends, in the middle of a letter; with `.truncationMode(.tail)`
        // the field's cell truncates with "…".
        func lineBreak(_ field: some View) -> NSLineBreakMode? {
            let host = Self.host(field.frame(width: 80), size: CGSize(width: 80, height: 22))
            func find(_ view: NSView) -> NSTextField? {
                if let field = view as? NSTextField { return field }
                for child in view.subviews { if let found = find(child) { return found } }
                return nil
            }
            return find(host)?.cell?.lineBreakMode
        }
        let text = "Top-down aerial view of the entire lab at night"
        let truncating = lineBreak(TextField("Beskrivning", text: .constant(text)).textFieldStyle(.plain).lineLimit(1).truncationMode(.tail))
        // Without a window AppKit may not have made the field yet: then there is nothing to read
        // here, and the source check below is what holds the modifier in place.
        if let truncating { #expect(truncating == .byTruncatingTail, "line break mode \(truncating.rawValue)") }
        let source = try await HitTargetTests.load("Shots/ShotViews.swift")
        let field = try HitTargetTests.part(of: source, from: "private var field: some View {", to: "private func save()")
        #expect(field.contains(".lineLimit(1)") && field.contains(".truncationMode(.tail)"))
    }

    // MARK: The app's sources (it has no unit-test target)

    @Test @concurrent nonisolated func everyToolSheetUsesTheSqueezableFrameAndThePromptHistorysRowCanBreak() async throws {
        let sheet = try HitTargetTests.source("Support/ToolSheet.swift")
        #expect(sheet.contains(".squeezableFrame(minimum: size.min, ideal: size.ideal, maximum: size.max)"))
        #expect(!sheet.contains(".frame(minWidth: size.min.width"))
        let history = try HitTargetTests.source("ProductionTools/PromptHistorySheet.swift")
        let row = try HitTargetTests.part(of: history, from: "private var history: some View {", to: "List {")
        #expect(row.contains("ViewThatFits(in: .horizontal) {"))
        for id in ["promptHistory.search", "promptHistory.model", "promptHistory.rating", "promptHistory.sort", "promptHistory.favoritesOnly", "promptHistory.clearUnfavorited"] {
            #expect(history.contains("\"\(id)\""), "\(id)")
        }
    }

    @Test @concurrent nonisolated func theShotListPlacesItsHeaderAndRowsWithTheSameColumnsAndMeasuresNothing() async throws {
        let source = try HitTargetTests.source("Shots/ShotViews.swift")
        let table = try HitTargetTests.part(of: source, from: "private func table(_ groups: [Group]) -> some View {", to: "private func header()")
        #expect(!table.contains("GeometryReader"))
        #expect(table.contains("ViewThatFits(in: .horizontal) {"))
        // The header and the row are both `ShotListCells` over the one list of columns, and
        // neither lays cells out in a row by hand (that is how they drifted apart).
        #expect(source.contains("ShotListCells(height: 26) { column in") && source.contains("ShotListCells { column in cell(column) }"))
        #expect(!source.contains("ShotListColumnLayout"), "cells placed by position again")
        #expect(!source.contains("widths.total") && !source.contains("widths.description") && !source.contains("widths.name"))
        // Every column has a header and a cell: both switches name all nine.
        let header = try HitTargetTests.part(of: source, from: "private func header() -> some View {", to: "private func headerCell(")
        let cell = try HitTargetTests.part(of: source, from: "private func cell(_ column: ShotListColumn) -> some View {", to: "struct EditableText: View")
        for column in ShotListColumn.allCases {
            #expect(header.contains("case .\(column):"), "no header for \(column)")
            #expect(cell.contains("case .\(column):"), "no cell for \(column)")
        }
        // The text cells hug their text, so the rest of the column is the row (double click: detail).
        #expect(cell.components(separatedBy: "HugsItsText").count - 1 == 4)
        #expect(!cell.contains(".frame(maxWidth: .infinity"))
    }

    // MARK: Every cell under its header

    /// A header row and a shot's row as the app builds them: `ShotListCells` with a cell per
    /// column. `empty` are columns whose cell makes NO view (the deadline of a shot without one).
    private static func cells(_ prefix: String, into placed: PlacedBounds, empty: Set<ShotListColumn> = [], height: CGFloat) -> some View {
        Recording(key: prefix, into: placed) {
            ShotListCells(height: height) { column in
                if !empty.contains(column) {
                    Recording(key: "\(prefix).\(column)", into: placed) { Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
        }
    }

    @Test func everyCellHasItsHeadersPositionAndWidthAlsoWhenACellIsMissing() throws {
        for width in [600.0, 760, 1000, 1400] {
            for empty: Set<ShotListColumn> in [[], [.deadline], [.picture, .deadline, .description]] {
                let placed = PlacedBounds()
                let table = VStack(alignment: .leading, spacing: 0) {
                    Self.cells("header", into: placed, height: 26)
                    Self.cells("row", into: placed, empty: empty, height: ShotListColumns.rowHeight)
                }
                _ = Self.host(table.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading), size: CGSize(width: width, height: 200))
                let header = try #require(placed.all["header"]), row = try #require(placed.all["row"])
                // Below the narrowest the columns can be, the row keeps that width (the list scrolls sideways).
                let expected = max(width, ShotListColumns.minimumWidth)
                #expect(abs(header.width - expected) < 0.5 && abs(row.width - expected) < 0.5, "\(width): header \(header), row \(row)")
                let columns = ShotListColumnLayout.columns(available: expected)
                for column in ShotListColumn.allCases {
                    let title = try #require(placed.all["header.\(column)"], "no header cell for \(column)")
                    #expect(abs(title.minX - header.minX - columns[column.rawValue].x) < 0.5, "\(width) \(column): header at \(title.minX)")
                    #expect(abs(title.width - columns[column.rawValue].width) < 0.5, "\(width) \(column): header width \(title.width)")
                    guard !empty.contains(column) else { #expect(placed.all["row.\(column)"] == nil); continue }
                    let cell = try #require(placed.all["row.\(column)"], "no cell for \(column)")
                    #expect(abs(cell.minX - title.minX) < 0.5, "\(width) \(column) without \(empty): cell at \(cell.minX), header at \(title.minX)")
                    #expect(abs(cell.width - title.width) < 0.5, "\(width) \(column) without \(empty): cell \(cell.width) wide, header \(title.width)")
                }
                // The description takes its share of what is left: wider in a wider row, never the deadline's 110.
                let description = try #require(placed.all["header.description"])
                #expect(description.width >= (width < ShotListColumns.comfortableWidth ? 70 : 140) && (width < 1400 || description.width > 250), "\(width): description \(description.width)")
            }
        }
    }

    @Test func cellsPlacedByPositionDriftWhenOneIsMissingWhichIsTheFaultThatWasOnScreen() throws {
        // What the row did before: nine views in a row, placed by index. Without the deadline's
        // view the description lands in the deadline's column, 110 points wide.
        let placed = PlacedBounds()
        let row = ShotListColumnLayout {
            ForEach(ShotListColumn.allCases, id: \.self) { column in
                if column != .deadline { Recording(key: "\(column)", into: placed) { Color.gray.frame(maxWidth: .infinity) } }
            }
        }
        _ = Self.host(row.frame(maxWidth: .infinity, alignment: .leading), size: CGSize(width: 1400, height: 44))
        let columns = ShotListColumnLayout.columns(available: 1400)
        let description = try #require(placed.all["description"])
        #expect(abs(description.minX - columns[ShotListColumn.deadline.rawValue].x) < 0.5 && abs(description.width - ShotListColumns.deadline) < 0.5)
    }

    // MARK: A text cell leaves the rest of its column to the row

    @Test func aTextCellIsAsWideAsItsTextNeverWiderThanItsColumnNeverNarrowerThanItsMinimum() throws {
        #expect(HugsItsText.width(ideal: 30, minimum: 72, offered: 300) == 72)
        #expect(HugsItsText.width(ideal: 180.2, minimum: 72, offered: 300) == 181)
        #expect(HugsItsText.width(ideal: 900, minimum: 72, offered: 300) == 300)
        #expect(HugsItsText.width(ideal: .infinity, minimum: 72, offered: 300) == 72)
        #expect(HugsItsText.width(ideal: 30, minimum: 72, offered: 40) == 40)
        #expect(HugsItsText.width(ideal: 180, minimum: 72, offered: nil) == 180)
        // Hosted in a column 400 wide: a short text's field ends long before the column does, a
        // long text's field is the column, an empty field is its minimum.
        func fieldWidth(_ text: String) throws -> CGFloat {
            let placed = PlacedBounds()
            let cell = HStack(spacing: 0) {
                HugsItsText { Recording(key: "field", into: placed) { TextField("", text: .constant(text)).textFieldStyle(.plain).lineLimit(1) } }
                Spacer(minLength: 0)
            }
            _ = Self.host(cell.frame(width: 400, alignment: .leading), size: CGSize(width: 400, height: 44))
            return try #require(placed.all["field"]).width
        }
        let short = try fieldWidth("Shot 1B"), long = try fieldWidth(String(repeating: "Extrem närbild av handen ", count: 12)), empty = try fieldWidth("")
        #expect(empty == 72, "empty \(empty)")
        #expect(short >= 72 && short < 200, "short \(short)")
        #expect(long == 400, "long \(long)")
    }
}

/// A new story or scene comes with a name to accept: "Story 2", "Scen 5".
@Suite @MainActor struct SuggestedNameTests {
    @Test func theNextNumberAfterTheHighestInUseAndNeverANameThatExists() {
        #expect(SuggestedName.next("Story", among: []) == "Story 1")
        #expect(SuggestedName.next("Story", among: ["Story 1"]) == "Story 2")
        #expect(SuggestedName.next("Scen", among: ["Scen 1", "Scen 2", "Scen 3", "Scen 4"]) == "Scen 5")
        // Renamed ones still count as there, and a gap is not filled with a name that would look older.
        #expect(SuggestedName.next("Story", among: ["Intro", "Story 1"]) == "Story 3")
        #expect(SuggestedName.next("Scen", among: ["Scen 7", "Hamnen"]) == "Scen 8")
        #expect(SuggestedName.next("Scen", among: ["scen 2 ", "SCEN 3"]) == "Scen 4")
        // Names that only look alike are not numbers of this kind.
        #expect(SuggestedName.next("Scen", among: ["Scenen 9", "Scen 2b", "Scen"]) == "Scen 4")
        let existing = ["Story 1", "Story 2", "Story 5"]
        #expect(!existing.contains(SuggestedName.next("Story", among: existing)))
    }

    @Test @concurrent nonisolated func theSheetsAreMadeWithTheSuggestedNameAndSayWhatTheFieldIsFor() async throws {
        let source = try HitTargetTests.source("Shots/ShotViews.swift")
        // Ny scen… and Ny story… are the registry's commands: the request and its
        // sheet sit beside the scene menu, and the project window shows it for every way in.
        let picker = try HitTargetTests.part(of: source, from: "struct StructureNameRequest: Identifiable {", to: "struct ScenePicker: View {")
        // The request carries the name: no state that is set beside the one that opens the sheet.
        let screen = try HitTargetTests.source("Projects/ProjectScreen.swift")
        #expect(screen.contains(".appSheet(item: $structureNaming) { StructureNameSheet(request: $0, store: session.store) }"))
        #expect(!picker.contains("showNewStory") && !picker.contains("@State private var name"))
        #expect(picker.contains("SuggestedName.next(L(\"shots.defaultName.story\"), among: stories.map(\\.name))"))
        #expect(picker.contains("SuggestedName.next(L(\"shots.defaultName.scene\"), among: story.sortedScenes.map(\\.name))"))
        #expect(picker.contains("prompt: L(\"shots.storyName\")") && picker.contains("prompt: L(\"shots.sceneName\")"))
        // The name sheet shows the initial name from its first frame, and a suggested name may be confirmed as it is.
        let browser = try HitTargetTests.source("Projects/ProjectBrowserView.swift")
        let sheet = try HitTargetTests.part(of: browser, from: "struct NameSheet: View {", to: "private struct NewProjectSheet")
        #expect(sheet.contains("private var name: String { typed ?? initialName }"))
        #expect(!sheet.contains("name = initialName"))
        #expect(sheet.contains("(acceptsInitialName || trimmedName != initialName)"))
    }
}

/// Small things the pass found.
@Suite @MainActor struct PassSmallFixesTests {
    @Test func aSiblingsNameIsNotAddedToANameThatAlreadyEndsWithIt() {
        #expect(SiblingRoundTrip.marked("tone", from: .jammer) == "tone (Jämmer)")
        #expect(SiblingRoundTrip.marked("tone (Jämmer)", from: .jammer) == "tone (Jämmer)")
        #expect(SiblingRoundTrip.marked("tone (jämmer) ", from: .jammer) == "tone (jämmer)")
        // Another sibling's mark is not this one's, and the mark in the middle is not at the end.
        #expect(SiblingRoundTrip.marked("omslag (Jämmer)", from: .glimmer) == "omslag (Jämmer) (Glimmer)")
        #expect(SiblingRoundTrip.marked("tone (Jämmer) v2", from: .jammer) == "tone (Jämmer) v2 (Jämmer)")
    }

    /// Every ⌘S home is a new take; the name says which save it is (the first without a number).
    @Test func aTakesNameSaysWhichSaveItIs() {
        let app = Sibling.jammer.displayName
        #expect(SiblingRoundTrip.marked("tone", by: app, save: 1) == "tone (Jämmer)")
        #expect(SiblingRoundTrip.marked("tone", by: app, save: 2) == "tone (Jämmer 2)")
        #expect(SiblingRoundTrip.marked("tone", by: app, save: 3) == "tone (Jämmer 3)")
        // A name that already has the mark gets the number in its place, never a second mark.
        #expect(SiblingRoundTrip.marked("tone (Jämmer)", by: app, save: 2) == "tone (Jämmer 2)")
        #expect(SiblingRoundTrip.marked("tone (Jämmer 2)", by: app, save: 3) == "tone (Jämmer 3)")
        #expect(SiblingRoundTrip.unmarked("tone (Jämmer 3)", by: app) == ("tone", 3))
        #expect(SiblingRoundTrip.unmarked("tone (Jämmer)", by: app) == ("tone", 1))
        #expect(SiblingRoundTrip.unmarked("tone (take 2)", by: app) == ("tone (take 2)", nil))
        #expect(SiblingRoundTrip.unmarked("tone (Jämmer 1)", by: app).save == nil, "the first save has no number")
        #expect(SiblingRoundTrip.unmarked("tone (Jämmerdal)", by: app).save == nil)
        // The next number: one more than the highest on the timeline and than the link has given.
        #expect(SiblingRoundTrip.nextSave(of: "tone", by: app, among: []) == 1)
        #expect(SiblingRoundTrip.nextSave(of: "tone", by: app, among: ["tone", "tone (Jämmer)", "other (Jämmer 7)"]) == 2)
        #expect(SiblingRoundTrip.nextSave(of: "tone", by: app, among: ["tone (Jämmer)", "tone (Jämmer 4)"]) == 5)
        #expect(SiblingRoundTrip.nextSave(of: "tone", by: app, among: ["tone (Jämmer)"], given: 3) == 4, "an undone save's number is not given again")
        // A take made from a take: the original is "tone (Jämmer)", so its first save is number 2.
        #expect(SiblingRoundTrip.nextSave(of: "tone (Jämmer)", by: app, among: ["tone", "tone (Jämmer)"]) == 2)
        // Pictures: the version's own name.
        #expect(SiblingRoundTrip.versionName(app: "Glimmer", save: 1) == "Glimmer")
        #expect(SiblingRoundTrip.versionName(app: "Glimmer", save: 2) == "Glimmer 2")
    }

    @Test @concurrent nonisolated func theRevokeQuestionIsTheAppsOwnSheetWithIdentifiers() async throws {
        let settings = try HitTargetTests.source("Settings/WorkspaceSettingsSheet.swift")
        #expect(settings.contains(".appSheet(isPresented: $asking) {"))
        #expect(settings.contains("identifier: \"share.revokeAll\""))
        #expect(!settings.contains(".confirmDelete($asking"))
        let sheet = try HitTargetTests.source("Support/ToolSheet.swift")
        let confirm = try HitTargetTests.part(of: sheet, from: "struct ConfirmSheet: View {", to: "enum ConfirmText {")
        for part in ["title", "message", "cancel", "confirm"] { #expect(confirm.contains("\"\\(identifier).\(part)\""), "\(part)") }
        // Return does not confirm something that cannot be undone.
        #expect(!confirm.contains(".keyboardShortcut(.defaultAction)"))
    }

    @Test @concurrent nonisolated func aLaunchThatNamesAServerButNoAccountShowsTheSignInCardWithThatAddress() async throws {
        let session = try HitTargetTests.source("Session/AppSession.swift")
        let start = try HitTargetTests.part(of: session, from: "    init() {", to: "let stored = UserDefaults.standard.string(forKey: Self.serverKey)")
        // Decided before the first-start question (`ModeSelection`), in memory, as the server mode.
        let block = try HitTargetTests.part(of: start, from: "if let server = UITestLaunch.server {", to: "#endif")
        #expect(block.contains("serverURLString = server.absoluteString"))
        #expect(block.contains("tokenStore: UITestLaunch.MemoryTokens()"))
        #expect(block.contains("mode = .server") && block.contains("phase = .signedOut"))
        #expect(!start.contains("phase = .choosingMode"))
        // Only in a Debug build.
        let debug = try #require(session.range(of: "#if DEBUG\n/// Test-only login"))
        #expect(try #require(session.range(of: "static let server: URL? = {")).lowerBound > debug.lowerBound)
    }
}
