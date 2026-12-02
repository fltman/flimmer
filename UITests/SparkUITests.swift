import XCTest

/// End-to-end UI tests. They register a throwaway account (`native-e2e-ui-<random>@spark.test`)
/// on `SPARK_UITEST_URL` (default http://localhost:3998, the test server), seed a project through free endpoints
/// and drive the app through the DEBUG-only `-uiTestServer` login. Skipped when no server answers.
///
/// RULE: these tests never click anything that costs money. Paid buttons (Generera, Analysera,
/// Skriv om, Kör kontroll, Skanna, the prompt bar's send button, uploads) are only asserted to
/// exist; `click(_:)` refuses to press them.
@MainActor
final class SparkUITests: XCTestCase {
    private static var fixtureResult: Result<Fixture, Error>?
    private var fixture: Fixture!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        if Self.fixtureResult == nil {
            do { Self.fixtureResult = .success(try await Fixture.make()) } catch { Self.fixtureResult = .failure(error) }
        }
        fixture = try Self.fixtureResult!.get()   // rethrows XCTSkip when the server is down

        app = XCUIApplication()
        // `-ai.noKeychain YES`: the app under test never touches the Keychain (a copy signed otherwise
        // than the one that saved an item makes macOS ask for the keychain's password).
        // `-AppleLanguages (sv)`: these tests find controls by their Swedish titles, on any machine.
        app.launchArguments = ["-uiTestServer", fixture.server.base.absoluteString, "-ApplePersistenceIgnoreState", "YES", "-ai.noKeychain", "YES",
                               "-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        app.launchEnvironment = ["SPARK_UITEST_EMAIL": fixture.email, "SPARK_UITEST_PASSWORD": fixture.password]
        app.launch()
        XCTAssertTrue(sidebarProject(fixture.projectName).waitForExistence(timeout: 20),
                      "Appen loggade inte in via -uiTestServer eller så saknas projektet i listan")
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    // The account and its projects are removed by Tools/check.sh (or Tools/cleanup-test-users.sh).

    // MARK: - Tests

    func testProjectListShowsAndOpensProject() throws {
        try openProject()
        XCTAssertTrue(app.windows.firstMatch.exists)
        XCTAssertTrue(toolbarControl("Verktyg").exists, "Verktyg-menyn saknas i projektets verktygsfält")
    }

    /// With no project open the detail column is the start page; a project card opens the project,
    /// and "Start" in the sidebar comes back.
    func testStartPageShowsRecentProjectsAndOpensOne() throws {
        // Earlier tests may have left the project open (the app reopens the last one).
        let start = app.outlines.descendants(matching: .any).matching(identifier: "browser.start").firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Sidofältet saknar Start")
        click(start)
        let card = app.buttons.matching(NSPredicate(format: "identifier == %@", "start.project.\(fixture.projectId)")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Startsidan visar inget kort för projektet")
        XCTAssertFalse(toolbarControl("Verktyg").exists, "Ett projekt är fortfarande öppet bakom startsidan")
        for id in ["start.newProject", "start.fromTemplate"] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@", id)).firstMatch.exists, "Startsidan saknar \(id)")
        }
        XCTAssertTrue(card.label.contains(fixture.projectName), "Kortet heter ”\(card.label)”")

        click(card)
        XCTAssertTrue(toolbarControl("Verktyg").waitForExistence(timeout: 15), "Kortet på startsidan öppnade inte projektet")
        XCTAssertFalse(card.exists, "Startsidan ligger kvar efter att projektet öppnats")

        click(start)
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Start i sidofältet visade inte startsidan igen")
    }

    /// ⌘K opens the command palette; typing finds a command and Return runs it.
    func testCommandPaletteRunsACommand() throws {
        try openProject()
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Kommandopaletten öppnades inte med ⌘K")
        app.typeText("horspel")
        XCTAssertTrue(anyText(containing: "Hörspel").waitForExistence(timeout: 5), "Paletten hittade inte Hörspel för ”horspel”")
        app.typeKey(.return, modifierFlags: [])
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 8), "Return i paletten öppnade inte Hörspel-bladet")
        XCTAssertTrue(anyText(containing: "hörspel").waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
    }

    /// The guided script-to-animatic flow opens from the palette and shows its first step (nothing is created).
    func testScriptToAnimaticFlowOpens() throws {
        try openProject()
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        app.typeText("manus till animatic")
        XCTAssertTrue(anyText(containing: "Från manus till animatic").waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 8), "Flödet Från manus till animatic öppnades inte")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// An expanded take group: four takes at the same place
    /// are four elements with four frames that do not overlap, each "…, take n av 4". Built in
    /// this and not run there (UI tests run only with the owner at the Mac).
    func testExpandedTakeGroupShowsEachMemberInItsOwnRow() async throws {
        _ = try await fixture.server.seedTakeGroup(projectId: fixture.projectId, count: 4, name: "Utfälld")
        try openProject()
        let timeline = modeButton("Tidslinje", index: 3)
        XCTAssertTrue(timeline.waitForExistence(timeout: 5), "Lägesknappen Tidslinje saknas")
        click(timeline)
        let members = (1...4).map { n in
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Utfälld \(n).wav, take \(n) av 4")).firstMatch
        }
        for (n, member) in members.enumerated() {
            XCTAssertTrue(member.waitForExistence(timeout: 15), "Take \(n + 1) av 4 syns inte som ett eget element")
        }
        let frames = members.map(\.frame)
        for i in frames.indices {
            for j in frames.indices where j > i {
                XCTAssertFalse(frames[i].intersects(frames[j]), "Take \(i + 1) och take \(j + 1) ligger på varandra: \(frames[i]) \(frames[j])")
            }
        }
        XCTAssertEqual(Set(frames.map(\.minY)).count, 4, "De fyra takes ska ligga på var sin rad")
    }

    func testEveryModeSwitch() throws {
        try openProject()
        let modes = ["Canvas", "Storyboard", "Shot list", "Tidslinje", "Manus", "Produktion"]
        for (index, title) in modes.enumerated().reversed() {   // ends on Canvas
            let button = modeButton(title, index: index)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Lägesknappen \(title) saknas")
            click(button)
            XCTAssertTrue(waitUntil { self.isSelected(button) }, "Läget \(title) blev inte valt")
            switch title {
            case "Manus":
                XCTAssertTrue(app.buttons["screenplay.new"].waitForExistence(timeout: 8), "Manusläget visar inte Nytt manus")
            case "Shot list", "Storyboard":
                XCTAssertTrue(anyText(containing: fixture.shotNames[0]).waitForExistence(timeout: 8),
                              "\(title) visar inte det seedade shotet")
            default: break
            }
        }
    }

    func testEveryVerktygItemOpensASheetThatCloses() throws {
        try openProject()
        continueAfterFailure = true
        let menuButton = toolbarControl("Verktyg")
        click(menuButton)
        // "Alla kommandon…" opens the command palette (an overlay, not a sheet); it has its own test.
        let leaves = try menuLeaves(of: menuButton).filter { $0.title.hasSuffix("…") && $0.title != "Alla kommandon…" }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertGreaterThanOrEqual(leaves.count, 8, "Hittade för få poster i Verktyg: \(leaves.map(\.title))")
        // A few stable titles must be somewhere in the menu, whatever the grouping.
        for expected in ["Snapshots och sparade canvasar…", "Voice-over…", "Animatics…", "Projektmedlemmar…"] {
            XCTAssertTrue(leaves.contains { $0.title == expected }, "Verktyg saknar \(expected)")
        }

        var paidButtonsSeen = 0
        for leaf in leaves where leaf.enabled {
            click(menuButton)
            for parent in leaf.path {
                let item = menuButton.menuItems[parent].firstMatch
                guard item.waitForExistence(timeout: 3) else { break }
                item.hover()
                item.click()
            }
            let item = menuButton.menuItems[leaf.title].firstMatch
            guard item.waitForExistence(timeout: 3) else {
                XCTFail("Menyposten \(leaf.title) hittades inte")
                app.typeKey(.escape, modifierFlags: [])
                continue
            }
            let windowsBefore = app.windows.count
            item.click()
            if leaf.title == "Final Cut-paket…" {
                // Not a sheet: the system's save panel, a window of its own. It opens, and Esc
                // (Avbryt) closes it without saving anything. Left open it would block every
                // menu after it.
                let opened = waitUntil(timeout: 8) { self.app.dialogs.count > 0 || self.app.windows.count > windowsBefore }
                XCTAssertTrue(opened, "Final Cut-paket… öppnade ingen spara-dialog")
                app.typeKey(.escape, modifierFlags: [])
                XCTAssertTrue(waitUntil(timeout: 8) { self.app.dialogs.count == 0 && self.app.windows.count <= windowsBefore },
                              "Spara-dialogen för Final Cut-paket stängdes inte med Esc")
                continue
            }
            let sheet = app.sheets.firstMatch
            guard sheet.waitForExistence(timeout: 6) else {
                XCTFail("\(leaf.title) öppnade inget blad")
                continue
            }
            paidButtonsSeen += paidButtons(in: sheet).count
            closeSheet(sheet, opened: leaf.title)
        }
        XCTAssertGreaterThan(paidButtonsSeen, 0, "Inga betalknappar (Generera/Analysera/Skanna …) syntes i något verktygsblad")
    }

    func testCanvasCommentPin() throws {
        try openProject()
        click(modeButton("Canvas", index: 0))
        XCTAssertTrue(app.descendants(matching: .any)["canvas.connection.live"].waitForExistence(timeout: 15), "Canvasen anslöt inte")
        // The prompt bar's send button is paid: it must be there, and is never pressed.
        XCTAssertTrue(promptBarField().waitForExistence(timeout: 5), "Promptfältet saknas på canvasen")

        // Empty canvas area, right of the sidebar and clear of the timeline strip and prompt bar.
        let spot = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.5))
        spot.rightClick()
        let comment = app.menuItems["Kommentera här"].firstMatch
        XCTAssertTrue(comment.waitForExistence(timeout: 5), "Högerklicksmenyn saknar Kommentera här")
        comment.click()

        // By identifier, not by the words (they follow the app's language).
        let send = app.buttons["commentPins.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 8), "Kommentarsrutan öppnades inte")
        let field = app.descendants(matching: .any)["commentPins.text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), "Kommentarsfältet saknas")
        field.click()
        field.typeText("UI-testets kommentar")
        click(send)   // free: POST /api/comments
        let pin = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "1 kommentar")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10), "Ingen kommentarsnål syntes efter Skicka")
    }

    func testScreenplayCreateTypeAndTools() throws {
        try openProject()
        click(modeButton("Manus", index: 4))
        // By identifier (the app's language decides the titles); a title in either language when
        // AppKit does not carry SwiftUI's identifier (an alert's buttons, a menu's items).
        let newScript = app.buttons["screenplay.new"].firstMatch
        XCTAssertTrue(newScript.waitForExistence(timeout: 8))
        XCTAssertTrue(anyText(containing: fixture.scriptName).waitForExistence(timeout: 8), "Det seedade manuset syns inte")
        click(newScript)
        let create = byIdentifier(app.buttons, "screenplay.new.create", or: ["Skapa", "Create"])
        XCTAssertTrue(create.waitForExistence(timeout: 5), "Dialogen Nytt manus öppnades inte")
        click(create)
        XCTAssertTrue(waitUntil(timeout: 8) { self.anyText(containing: "Manus 2").exists || self.anyText(containing: "Screenplay 2").exists },
                      "Det nya manuset syns inte i listan")

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "Manuseditorn laddade inte")
        editor.click()
        editor.typeText("Anna walks in")
        XCTAssertTrue(waitUntil { ((editor.value as? String) ?? "").localizedCaseInsensitiveContains("Anna walks in") },
                      "Texten hamnade inte i editorn: \(String(describing: editor.value))")

        let tools = app.descendants(matching: .any)
            .matching(NSPredicate(format: "(elementType == %d OR elementType == %d OR elementType == %d) AND identifier == %@",
                                  XCUIElement.ElementType.menuButton.rawValue, XCUIElement.ElementType.popUpButton.rawValue,
                                  XCUIElement.ElementType.button.rawValue, "screenplay.toolsMenu")).firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 5), "Manusverktyg-menyn saknas")
        click(tools)
        let first = byIdentifier(app.menuItems, "screenplay.tool.writer", or: ["AI-skribent", "AI Writer"])
        XCTAssertTrue(first.waitForExistence(timeout: 3), "Manusverktyg saknar AI-skribent")
        first.click()

        // The tools open in the inspector beside the script, not in a sheet over it.
        let close = inspectorCloseButton()
        XCTAssertTrue(close.waitForExistence(timeout: 6), "AI-skribenten öppnades inte i sidopanelen")
        XCTAssertFalse(app.sheets.firstMatch.exists, "Manusverktyget öppnades som ett blad")
        XCTAssertTrue(editor.isHittable, "Manuset syns inte bredvid verktyget")

        continueAfterFailure = true
        let picker = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", "inspector.screenplayPanel")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Sidopanelen saknar verktygsväljaren")
        // Tool (its identifier, its title in Swedish and English) → the identifier of a button that must
        // exist there (the paid ones are never clicked).
        let panels: [(String, [String], String)] = [("dramaturg", ["Dramaturg"], "dramaturg.analyze"),
                                                    ("rewrite", ["Omskrivning", "Rewrite"], "scriptRewrite.rewrite"),
                                                    ("breakdown", ["Breakdown"], "breakdown.new"),
                                                    ("branches", ["Grenar", "Branches"], "scriptBranches.new"),
                                                    ("versions", ["Versioner", "Versions"], "scriptVersions.save")]
        for (panel, titles, expected) in panels {
            let title = titles[0]
            click(picker)
            let item = byIdentifier(picker.menuItems, "screenplayPanel.\(panel)", or: titles)
            guard item.waitForExistence(timeout: 3) else {
                XCTFail("Verktygsväljaren saknar \(title)")
                app.typeKey(.escape, modifierFlags: [])
                continue
            }
            item.click()
            let button = app.buttons[expected].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(title) saknar knappen \(expected)")
            XCTAssertTrue(close.exists, "Sidopanelen stängdes vid byte till \(title)")
            XCTAssertFalse(app.sheets.firstMatch.exists, "\(title) öppnades som ett blad")
        }
        XCTAssertTrue(editor.isHittable, "Manuset syns inte bredvid verktyget")
        click(close)
        XCTAssertTrue(waitUntil { !close.exists }, "Sidopanelen gick inte att stänga")

        // Kontinuitet is a wide two-column tool and stays a sheet.
        click(tools)
        let continuity = byIdentifier(app.menuItems, "screenplay.tool.continuity", or: ["Kontinuitet…", "Continuity…"])
        XCTAssertTrue(continuity.waitForExistence(timeout: 3), "Manusverktyg saknar Kontinuitet…")
        continuity.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 6), "Kontinuitet öppnades inte")
        let check = sheet.buttons["continuity.run"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 5), "Kontinuitet saknar knappen Kör kontroll")
        closeSheet(sheet, opened: "Kontinuitet")
    }

    /// A shot's detail opens in the inspector beside the storyboard: another card switches it
    /// without closing, edits are saved when you move on, and Esc or the close button dismisses it.
    func testShotDetailInInspectorFromStoryboard() throws {
        try openProject()
        click(modeButton("Storyboard", index: 1))
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "storyboard.shot."))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10), "Storyboarden visar inga shots")
        XCTAssertGreaterThanOrEqual(cards.count, 2, "Testet behöver två seedade shots")
        let firstName = fixture.shotNames[0], secondName = fixture.shotNames[1]
        func card(_ name: String) -> XCUIElement {
            cards.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        }
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", "inspector.title")).firstMatch
        func titleText() -> String { title.exists ? (title.label.isEmpty ? (title.value as? String ?? "") : title.label) : "" }
        let close = inspectorCloseButton()

        click(card(firstName))
        XCTAssertTrue(close.waitForExistence(timeout: 6), "Shotens detaljer öppnades inte i sidopanelen")
        XCTAssertFalse(app.sheets.firstMatch.exists, "Shotens detaljer öppnades som ett blad")
        XCTAssertTrue(waitUntil { titleText() == firstName }, "Sidopanelen visar inte \(firstName): \(titleText())")
        XCTAssertTrue(waitUntil { card(firstName).isSelected }, "Det öppnade shotet är inte markerat i storyboarden")

        // Edit the name, then move on without saving by hand (free: PATCH /api/shots/:id).
        let nameField = app.textFields.matching(NSPredicate(format: "value == %@", firstName)).firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "Namnfältet saknas i sidopanelen")
        nameField.click()
        nameField.typeKey(.rightArrow, modifierFlags: .command)
        nameField.typeText(" två")
        let renamed = firstName + " två"

        // The board stays clickable: another card switches the inspector, it does not close.
        click(card(secondName))
        XCTAssertTrue(waitUntil { titleText() == secondName }, "Sidopanelen bytte inte till \(secondName): \(titleText())")
        XCTAssertTrue(close.exists, "Sidopanelen stängdes vid byte av shot")
        XCTAssertTrue(waitUntil { card(secondName).isSelected && !card(renamed).isSelected }, "Markeringen följde inte med till \(secondName)")
        XCTAssertTrue(card(renamed).waitForExistence(timeout: 8), "Namnändringen sparades inte när ett annat shot valdes")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitUntil { !close.exists }, "Esc stängde inte sidopanelen")

        click(card(renamed))
        XCTAssertTrue(close.waitForExistence(timeout: 6), "Sidopanelen öppnades inte igen")
        XCTAssertTrue(waitUntil { titleText() == renamed }, "Sidopanelen visar inte det nya namnet: \(titleText())")
        click(close)
        XCTAssertTrue(waitUntil { !close.exists }, "Stängknappen stängde inte sidopanelen")
    }

    func testNewProjectFromTemplate() throws {
        // The "Nytt projekt" menu (`browser.newProject`) has a primary action, so SwiftUI may expose
        // it as a pop-up with an unlabelled menu button. Try the identified control first, then open
        // the toolbar's menus one by one until one offers "Från mall…"; this also survives the
        // button moving or being regrouped. (The menu bar's item is "Nytt projekt från mall…", so
        // the exact title below only matches the toolbar menu.)
        let fromTemplate = app.menuItems.matching(identifier: "browser.newProject.fromTemplate").firstMatch
        let toolbar = app.toolbars.firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 5))
        var candidates = [toolbarControl("Nytt projekt")]
        candidates += toolbar.popUpButtons.menuButtons.allElementsBoundByIndex
        candidates += toolbar.menuButtons.allElementsBoundByIndex
        for candidate in candidates where candidate.exists && candidate.isHittable {
            candidate.click()
            if fromTemplate.waitForExistence(timeout: 1.5) { break }
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertTrue(fromTemplate.waitForExistence(timeout: 3),
                      "Hittade ingen meny med Från mall… i verktygsfältet\n\(toolbar.debugDescription)")
        fromTemplate.click()

        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 6), "Mallgalleriet öppnades inte")
        // By identifier: the sheet's buttons follow the app's language.
        let create = sheet.buttons["toolSheet.confirm"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        // Template cards are the remaining buttons in the sheet.
        let card = sheet.buttons.matching(NSPredicate(format: "NOT (identifier IN %@)", ["toolSheet.cancel", "toolSheet.confirm"])).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Inga mallar listades")
        click(card)
        let name = "Mallprojekt \(UUID().uuidString.prefix(6))"
        let field = sheet.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Namnfältet saknas i mallgalleriet")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(name)
        XCTAssertTrue(waitUntil { create.isEnabled }, "Skapa projekt blev aldrig aktiv")
        click(create)   // free: POST /api/templates/:id/apply
        XCTAssertTrue(sidebarProject(name).waitForExistence(timeout: 15), "Mallprojektet syns inte i projektlistan")
    }

    // MARK: - Helpers

    /// In both languages: a run started in English must refuse the same buttons.
    private static let paidPrefixes = ["Generera", "Analysera", "Skriv om", "Kör kontroll", "Kör igen", "Relationstyper", "Skanna",
                                       "Gör breakdown", "Ny breakdown", "Ladda upp", "Skala upp", "Skapa 3D-värld",
                                       "Generate", "Analyze", "Rewrite", "Run Check", "Run Again", "Relationship Types",
                                       "New Breakdown", "Upscale", "Create 3D World"]

    private func isPaid(_ text: String) -> Bool { Self.paidPrefixes.contains { text.hasPrefix($0) } }

    /// The only way these tests press things: refuses anything that looks like a paid action.
    private func click(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let names = [element.label, element.title]
        if names.contains(where: isPaid) {
            XCTFail("Testet försökte klicka på en betalknapp: \(names)", file: file, line: line)
            return
        }
        element.click()
    }

    private func paidButtons(in container: XCUIElement) -> [String] {
        container.buttons.allElementsBoundByIndex.map { $0.label.isEmpty ? $0.title : $0.label }.filter(isPaid)
    }

    /// The close button of contextual inspector content (shot detail, screenplay tool, versions).
    private func inspectorCloseButton() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@", "inspector.close")).firstMatch
    }

    private func sidebarProject(_ name: String) -> XCUIElement {
        app.outlines.staticTexts[name].firstMatch
    }

    private func openProject() throws {
        let row = sidebarProject(fixture.projectName)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        XCTAssertTrue(toolbarControl("Verktyg").waitForExistence(timeout: 15), "Projektet öppnades inte")
    }

    /// Stable identifiers of the toolbar controls the tests look for by label.
    private static let toolbarIdentifiers = ["Verktyg": "project.toolsMenu", "Nytt projekt": "browser.newProject"]
    /// Mode titles in toolbar order → the raw value used in `project.mode.<raw>`.
    private static let modeIdentifiers = ["Canvas": "canvas", "Storyboard": "storyboard", "Shot list": "shotList",
                                          "Tidslinje": "timeline", "Manus": "screenplay", "Produktion": "production"]

    /// A toolbar control by its identifier (or, failing that, its label), whether SwiftUI exposes
    /// it as a menu button, pop-up or button.
    private func toolbarControl(_ label: String) -> XCUIElement {
        let types: [XCUIElement.ElementType] = [.menuButton, .popUpButton, .button]
        let typeClause = types.map { "elementType == \($0.rawValue)" }.joined(separator: " OR ")
        let identifier = Self.toolbarIdentifiers[label] ?? "\u{1}"
        return app.toolbars.descendants(matching: .any)
            .matching(NSPredicate(format: "(\(typeClause)) AND (identifier == %@ OR label == %@ OR title == %@)",
                                  identifier, label, label)).firstMatch
    }

    /// A button of the toolbar's mode switcher (`project.mode.<mode>`). It shows icon and title
    /// when the window is wide and only the icon otherwise, so the identifier is the stable handle;
    /// the label and the position are fallbacks.
    private func modeButton(_ title: String, index: Int) -> XCUIElement {
        if let raw = Self.modeIdentifiers[title] {
            let byIdentifier = app.toolbars.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier == %@", "project.mode.\(raw)")).firstMatch
            if byIdentifier.waitForExistence(timeout: 3) { return byIdentifier }
        }
        let byTitle = app.toolbars.buttons[title].firstMatch
        if byTitle.waitForExistence(timeout: 2) { return byTitle }
        let radio = app.toolbars.radioButtons[title].firstMatch
        if radio.exists { return radio }
        return app.toolbars.radioGroups.firstMatch.radioButtons.element(boundBy: index)
    }

    private func isSelected(_ element: XCUIElement) -> Bool {
        if element.isSelected { return true }
        if let number = element.value as? NSNumber { return number.boolValue }
        // The mode switcher's buttons report "vald" as their value when current.
        if let string = element.value as? String { return string == "1" || string == "vald" }
        return false
    }

    /// The element with `identifier` in `query`, or failing that (AppKit does not carry SwiftUI's
    /// identifier onto an alert's buttons or every menu item) the one titled one of `titles`.
    private func byIdentifier(_ query: XCUIElementQuery, _ identifier: String, or titles: [String]) -> XCUIElement {
        query.matching(NSPredicate(format: "identifier == %@ OR title IN %@ OR label IN %@", identifier, titles, titles)).firstMatch
    }

    private func anyText(containing text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR title CONTAINS %@", text, text, text)).firstMatch
    }

    private func promptBarField() -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "(elementType == %d OR elementType == %d) AND placeholderValue != nil AND placeholderValue != ''",
                                  XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return condition()
    }

    private func closeSheet(_ sheet: XCUIElement, opened title: String) {
        for name in ["Klar", "Stäng", "Avbryt"] {
            let button = sheet.buttons[name].firstMatch
            if button.exists, button.isHittable { button.click(); break }
        }
        if !waitUntil(timeout: 3, { !sheet.exists }) {
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertTrue(waitUntil(timeout: 5) { !sheet.exists }, "Bladet från \(title) gick inte att stänga")
    }

    private struct MenuLeaf { let title: String; let path: [String]; let enabled: Bool }

    /// Every menu item without a submenu under `element`, with the titles of the submenus that
    /// lead to it, so the test survives regrouping of the menu.
    private func menuLeaves(of element: XCUIElement) throws -> [MenuLeaf] {
        XCTAssertTrue(element.menuItems.firstMatch.waitForExistence(timeout: 5), "Menyn öppnades inte")
        var leaves: [MenuLeaf] = []
        func walk(_ node: XCUIElementSnapshot, path: [String]) {
            var path = path
            if node.elementType == .menuItem {
                let title = node.title.isEmpty ? node.label : node.title
                let hasSubmenu = node.children.contains { $0.elementType == .menu }
                if !hasSubmenu {
                    if !title.isEmpty { leaves.append(MenuLeaf(title: title, path: path, enabled: node.isEnabled)) }
                    return
                }
                path.append(title)
            }
            for child in node.children { walk(child, path: path) }
        }
        walk(try element.snapshot(), path: [])
        return leaves
    }
}
