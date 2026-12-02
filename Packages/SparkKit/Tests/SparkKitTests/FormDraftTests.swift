import Foundation
import Testing
@testable import SparkKit

/// Unsaved forms outlive a tab switch and a
/// change of selection, and Klar and Esc ask Spara / Släng / Avbryt.
@MainActor
@Suite(.swedish) struct FormDraftTests {
    // 13
    @Test func ettUtkastFöljerServernTillsNågonSkriverOchStårSedanKvar() {
        var name = FormDraft(saved: "Studio Nord")
        #expect(!name.isDirty)
        name.value = "Studio Nord AB"
        #expect(name.isDirty)
        name.adoptSaved("Studio Nord (ändrad av en annan)")      // a reload after Spara in another tab
        #expect(name.value == "Studio Nord AB", "omladdningen skriver inte över det man skrivit")
        #expect(name.saved == "Studio Nord (ändrad av en annan)")
        name.revert()
        #expect(name.value == "Studio Nord (ändrad av en annan)" && !name.isDirty)
        name.adoptSaved("Studio Syd")
        #expect(name.value == "Studio Syd", "ett rent fält följer servern")
        name.value = "Studio Väst"
        name.markSaved("Studio Väst")
        #expect(!name.isDirty && name.saved == "Studio Väst")
    }

    // 14
    @Test func inställningarnasUtkastLiggerOvanförFlikarnaOchKlarFrågar() async throws {
        let drafts = WorkspaceSettingsDraft()
        #expect(drafts.closeDecision == .close)
        drafts.general.value.name = "Nya ytan"
        drafts.keys[.openrouter] = "sk-or-1234567890"
        drafts.custom.name = "Min modell"
        #expect(drafts.unsavedParts == [.general, .keys, .custom])
        #expect(drafts.closeDecision == .ask)
        #expect(drafts.unsavedList == "Allmänt, API-nycklar och Egna modeller")
        drafts.discardAll()
        #expect(drafts.closeDecision == .close)
        #expect(drafts.keys.isEmpty, "Släng tar också bort den inklistrade nyckeln ur minnet")
        #expect(drafts.custom == CustomModelDraft())

        let sheet = try await AppSource.load("App/Sources/Settings/WorkspaceSettingsSheet.swift")
        #expect(sheet.contains("@State private var drafts = WorkspaceSettingsDraft()"))
        #expect(!sheet.contains("@State private var values = Values()"), "Allmänt glöms vid byte av flik (WorkspaceSettingsSheet.swift:145)")
        #expect(!sheet.contains("@State private var drafts: [APIProvider: String]"), "en inklistrad nyckel glöms vid byte av flik (:415)")
        #expect(!sheet.contains("@State private var name = \"\"\n    @State private var modelId"), "en halvskriven egen modell glöms (:960-963)")
        #expect(sheet.contains("closeGuard:"), "Klar och Esc stänger utan att fråga (ToolSheet.swift:92)")
        let mode = try await AppSource.load("App/Sources/Settings/ModeSettingsPane.swift")
        #expect(!mode.contains("@State private var drafts: [LocalAIKeys.Provider: String]"), "ModeSettingsPane.swift:253")
    }

    // 15
    @Test @concurrent nonisolated func bytAvHörspelMedOsparatFrågarFörst() async throws {
        var choice = SelectionGuard<String>(current: "p1")
        let moved = choice.request("p2", dirty: false)
        #expect(moved && choice.current == "p2")
        let asked = !choice.request("p3", dirty: true)
        #expect(asked, "osparade roller: frågan först")
        #expect(choice.current == "p2" && choice.pending == "p3")
        choice.resolve(.cancel)
        #expect(choice.current == "p2" && choice.pending == nil, "Avbryt: kvar, med utkastet")
        _ = choice.request("p3", dirty: true)
        choice.resolve(.discard)
        #expect(choice.current == "p3")
        _ = choice.request("p1", dirty: true)
        choice.resolve(.save)
        #expect(choice.current == "p1", "Spara (som lyckades): vidare till det valda")

        var cast = FormDraft(saved: ["Anna": "röst-1"])
        cast.value["Anna"] = "röst-2"
        #expect(cast.isDirty)

        let sheet = try AppSource.read("App/Sources/AudioTools/RadioPlaySheet.swift")
        #expect(sheet.contains("SelectionGuard") && sheet.contains("closeGuard:"))
        #expect(!sheet.contains("@State private var cast: [String: String]"), "rollerna glöms vid byte av hörspel (RadioPlaySheet.swift:161 med .id(play.id) :55)")
        #expect(sheet.contains(".onChange(of: nameFocused)"), "namnet sparas också när fältet tappar fokus, inte bara med Return")
    }

    // 16
    @Test func redigeringsbladetStängsFörstNärSparningenLyckats() async throws {
        StubProtocol.setHandler({ r in
            switch (r.httpMethod!, r.url!.path) {
            case ("GET", "/api/projects/p/characters"):
                return (200, #"{"data":[{"id":"c","projectId":"p","name":"Anna","referenceAssetIds":[],"states":[]}]}"#)
            case ("GET", _): return (200, #"{"data":[]}"#)
            case ("PATCH", let path) where path.hasSuffix("/c"): return (500, #"{"error":"boom"}"#)
            default: return (404, "{}")
            }
        }, host: "k1c-entity")
        let api = APIClient(baseURL: URL(string: "http://k1c-entity")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let store = LibraryStore(api: api, projectId: "p")
        await store.load()
        let saved: Bool = await store.update("c", name: "Anna B", description: nil)
        #expect(!saved && store.entities.first?.name == "Anna")
        let library = try await AppSource.load("App/Sources/Library/LibraryViews.swift")
        let edit = try #require(AppSource.body(of: "struct EditEntitySheet", in: library))
        #expect(edit.contains("if await session.libraryEditor.update("), "bladet stängs innan det har sparat (LibraryViews.swift:230)")
        #expect(edit.contains("defaultFocus"), "första fältet har fokus (mönster 27)")
    }
}
