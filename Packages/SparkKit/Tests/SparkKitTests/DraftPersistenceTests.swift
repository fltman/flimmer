import Foundation
import Testing
@testable import SparkKit

/// What is written in the project window is saved on this Mac, per user,
/// workspace and project, and is there again when the project opens. A sent draft goes from the
/// file, an empty one is never written, no key or password is in it, and signing out never
/// removes it without the user's choice (Behåll is the default and Esc).
@MainActor
@Suite(.swedish, .temporaryFolders) struct DraftPersistenceTests {
    static let anna = DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p-1")

    /// A store of its own on a folder of its own: a new store on the same folder is the app
    /// started again.
    static func store(_ root: URL, quiet: Duration = .milliseconds(40)) -> ProjectDraftStore {
        ProjectDraftStore(archive: DraftArchive(root: root), quiet: quiet)
    }

    @Test func ettUtkastFinnsKvarEfterAttProjektetStängtsOchÖppnatsIgen() async throws {
        let root = TestTemp.folder("drafts")
        let drafts = Self.store(root).drafts(for: Self.anna)
        drafts.book[.copilot] = "Gör tre varianter"
        drafts.book[.comment(targetType: "shot", targetId: "s1")] = "Ljuset är för hårt"
        drafts.book[.teamChat] = "Möte kl 14?"
        drafts.book.flags[.teamChat] = true
        drafts.flush()                                   // the window closes

        let again = Self.store(root).drafts(for: Self.anna)   // Flimmer started again, the project opened
        #expect(again.book[.copilot] == "Gör tre varianter")
        #expect(again.book[.comment(targetType: "shot", targetId: "s1")] == "Ljuset är för hårt")
        #expect(again.book[.teamChat] == "Möte kl 14?" && again.book.flags[.teamChat] == true)

        // Written once the text has been quiet, without a close.
        again.book[.scriptWriter(scriptId: "p-1")] = "Skriv en ny öppning"
        // The quiet pause is 40 ms here; a busy test run gets up to 10 s for its timer.
        let archive = DraftArchive(root: root)
        for _ in 0..<200 where archive.read(Self.anna)?.drafts.contains(where: { $0.target == .scriptWriter(scriptId: "p-1") }) != true {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(Self.store(root).drafts(for: Self.anna).book[.scriptWriter(scriptId: "p-1")] == "Skriv en ny öppning",
                "skrivet när texten slutat ändras")

        // The same process: the project opened again is the same book.
        let store = Self.store(root)
        #expect(store.drafts(for: Self.anna) === store.drafts(for: Self.anna))
    }

    @Test func ettSkickatOchBekräftatUtkastÄrBortaUrFilen() throws {
        let root = TestTemp.folder("drafts")
        let archive = DraftArchive(root: root)
        let drafts = Self.store(root).drafts(for: Self.anna)
        drafts.book[.copilot] = "Gör tre varianter"
        drafts.book[.teamChat] = "   \n"                 // nothing but space: never written
        drafts.flush()
        #expect(try #require(archive.read(Self.anna)).drafts.map(\.target) == [.copilot])

        let send = try #require(drafts.book.beginSend(.copilot))
        drafts.flush()
        #expect(archive.read(Self.anna)?.drafts.first?.text == "Gör tre varianter", "texten står kvar tills mottagaren tagit den")
        drafts.book.confirm(send)
        drafts.flush()
        #expect(archive.read(Self.anna) == nil, "skickat och bekräftat: borta, och en tom fil skrivs inte")
        #expect(!FileManager.default.fileExists(atPath: archive.url(for: Self.anna).path))
    }

    @Test func utloggningFrågarBehållEllerTaBortNärDetFinnsUtkast() async throws {
        let root = TestTemp.folder("drafts")
        let store = Self.store(root)
        #expect(SignOutDrafts.question(store, userId: "user-anna") == nil, "inga utkast: ingen fråga")
        store.drafts(for: Self.anna).book[.copilot] = "Gör tre varianter"
        store.drafts(for: DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p-2")).book[.teamChat] = "Hej"
        store.drafts(for: DraftOwner(userId: "user-bo", workspaceId: "ws-1", projectId: "p-1")).book[.teamChat] = "Bos"
        // Not flushed yet: the question flushes first and counts this user's projects only.
        #expect(SignOutDrafts.question(store, userId: "user-anna") == 2)
        #expect(SignOutDrafts.title(count: 2) == "Det finns osparade utkast i 2 projekt.")
        #expect(SignOutDrafts.defaultAnswer == .keep && SignOutDrafts.escapeAnswer == .keep, "Behåll är standard och Esc")

        SignOutDrafts.answer(.keep, store: store, userId: "user-anna")
        #expect(DraftArchive(root: root).read(Self.anna)?.drafts.first?.text == "Gör tre varianter", "Behåll: filen står kvar")
        #expect(SignOutDrafts.question(Self.store(root), userId: "user-anna") == 2)

        // A paid run still on its way when the user chooses Ta bort does not write it back.
        let server = SlowServer<String>()
        let memory = store.drafts(for: Self.anna).tools.memory(for: "manus-1")
        let running = Task { try await memory.run("overview") { try await server.receive("overview"); return "Akt två är lång" } }
        await server.waitFor(1)
        SignOutDrafts.answer(.remove, store: store, userId: "user-anna")
        server.answer()
        _ = try? await running.value
        store.flushAll()
        #expect(SignOutDrafts.question(Self.store(root), userId: "user-anna") == nil, "Ta bort: borta, också det som landade efteråt")
        #expect(store.drafts(for: Self.anna).book[.copilot] == "", "och inte kvar i det öppna fönstret")
        #expect(DraftArchive(root: root).read(DraftOwner(userId: "user-bo", workspaceId: "ws-1", projectId: "p-1")) != nil,
                "en annan användares utkast rörs inte")
    }

    @Test func enAnnanAnvändareOchEnAnnanArbetsytaSerInteUtkastet() throws {
        let root = TestTemp.folder("drafts")
        let drafts = Self.store(root).drafts(for: Self.anna)
        drafts.book[.copilot] = "Annas fråga"
        drafts.tools.memory(for: "manus-1").whatIfScenario = "Om Anna aldrig kom hem"
        drafts.flush()

        let reopened = Self.store(root)
        let bo = reopened.drafts(for: DraftOwner(userId: "user-bo", workspaceId: "ws-1", projectId: "p-1"))
        #expect(bo.book[.copilot] == "" && bo.tools.memory(for: "manus-1").whatIfScenario == "", "en annan användare på samma Mac")
        let otherWorkspace = reopened.drafts(for: DraftOwner(userId: "user-anna", workspaceId: "ws-2", projectId: "p-1"))
        #expect(otherWorkspace.book[.copilot] == "", "en annan arbetsyta")

        // An id never reaches outside the user's own folder.
        let archive = DraftArchive(root: root)
        let odd = archive.url(for: DraftOwner(userId: "../user-anna", workspaceId: "ws/1", projectId: ".."))
        #expect(odd.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/"))
        #expect(!odd.path.contains("/../") && odd.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent != "user-anna")
    }

    @Test func ettBetaltDramaturgResultatFinnsKvarEfterUtloggningMedBehåll() async throws {
        let root = TestTemp.folder("drafts")
        let store = Self.store(root)
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"structure":{"climax":"Bron","acts":[]},"characters":[],"pacing":[]}"#.utf8))
        try await store.drafts(for: Self.anna).tools.memory(for: "manus-1").run("overview") { ScreenplayStructureAnalysis(loose: json) }
        #expect(SignOutDrafts.question(store, userId: "user-anna") == 1, "ett verktygsresultat räknas som osparat")
        SignOutDrafts.answer(.keep, store: store, userId: "user-anna")

        let memory = Self.store(root).drafts(for: Self.anna).tools.memory(for: "manus-1")
        #expect(memory.result("overview", as: ScreenplayStructureAnalysis.self)?.climax == "Bron")
    }

    @Test func ingenNyckelHamnarIFilen() throws {
        let root = TestTemp.folder("drafts")
        let key = "sk-or-v1-0123456789abcdef0123456789abcdef"
        // Keys typed elsewhere live only in memory, beside the drafts.
        let settings = WorkspaceSettingsDraft()
        settings.keys[.openrouter] = key
        settings.custom.apiKey = key
        let drafts = Self.store(root).drafts(for: Self.anna)
        drafts.book[.copilot] = "Gör tre varianter"
        drafts.book[.reply(commentId: "c1")] = "Håller med"
        let memory = drafts.tools.memory(for: "manus-1")
        memory.rewriteTurns = [RewriteChatTurn(role: .user, content: "Kortare"),
                               RewriteChatTurn(role: .assistant, content: "Så här", checked: AnswerChecked(numbers: 1))]
        memory.genre = "noir"
        drafts.flush()

        let url = DraftArchive(root: root).url(for: Self.anna)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains(key) && !text.contains("sk-or-"))
        func names(_ value: JSONValue) -> [String] {
            switch value {
            case .object(let o): o.keys.map { $0.lowercased() } + o.values.flatMap(names)
            case .array(let a): a.flatMap(names)
            default: []
            }
        }
        let fields = names(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
        for secret in ["key", "apikey", "password", "token", "secret", "keys"] {
            #expect(!fields.contains(secret), "ett fält för hemligheter: \(secret)")
        }
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600, "bara användaren själv läser filen")
    }

    /// Nothing removes the drafts but Ta bort in the question at sign-out: every removal of a
    /// file or a folder under Drafts is in DraftArchive, and its one caller is the user's answer.
    @Test @concurrent nonisolated func ingenVägTarBortFilenTyst() async throws {
        let kit = "Packages/SparkKit/Sources/SparkKit"
        let archive = try AppSource.read("\(kit)/Support/DraftArchive.swift")
        #expect(archive.components(separatedBy: "removeItem(").count - 1 == 2, "bara den tomma filen och användarens val")
        let write = try #require(AppSource.body(of: "public func write(_ file: DraftFile, for owner: DraftOwner)", in: archive))
        #expect(write.contains("if file.isEmpty {\n            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }"),
                "write tar bara bort projektets egen fil, och bara när den inte har något kvar")
        let removeAll = try #require(AppSource.body(of: "public func removeAll(userId: String)", in: archive))
        #expect(removeAll.contains("removeItem(at: folder)"))
        let answer = try #require(AppSource.body(of: "public static func answer(_ answer: Answer", in: archive))
        #expect(answer.contains("case .remove: store.removeAll(userId: userId)") && answer.contains("case .keep: store.flushAll()"))
        #expect(archive.components(separatedBy: ".removeAll(userId:").count - 1 == 2, "arkivets och svarets, inget annat anrop")

        // Nowhere else in SparkKit or the app.
        for file in AppSource.swiftFiles(under: kit) + AppSource.swiftFiles(under: "App/Sources") where !file.hasSuffix("Support/DraftArchive.swift") {
            let source = try AppSource.read(file)
            #expect(!source.contains("removeAll(userId:"), "\(file): tar bort utkasten")
            #expect(!source.contains("\"Drafts\"") && !source.contains("Flimmer/Drafts"), "\(file): rör mappen Drafts")
        }
        // The app's one answer: Behåll for Esc and the default, Ta bort only in its destructive button.
        let question = try AppSource.read("App/Sources/Support/SignOutQuestion.swift")
        #expect(question.components(separatedBy: "flow.answer(").count - 1 == 2)
        #expect(question.contains("Button(SignOutDrafts.remove, role: .destructive) { flow.answer(.remove, session: session) }"))
        #expect(question.contains("Button(SignOutDrafts.keep, role: .cancel) { flow.answer(SignOutDrafts.escapeAnswer, session: session) }\n                .keyboardShortcut(.defaultAction)"))
        let session = try AppSource.read("App/Sources/Session/AppSession.swift")
        let signOut = try #require(AppSource.body(of: "func signOut() async", in: session))
        #expect(!signOut.contains("Draft"), "utloggningen själv rör inte utkasten")
        // Every way of signing out asks first.
        for file in ["Settings/AppSettingsView.swift", "Projects/ProjectBrowserView.swift", "Session/InviteLinkViews.swift"] {
            let source = try AppSource.read("App/Sources/\(file)")
            #expect(!source.contains("await session.signOut()"), "\(file): loggar ut utan frågan")
            #expect(source.contains("signOut.start(session") && source.contains(".signOutDraftsQuestion(signOut, session: session)"), "\(file)")
        }
        // The project window takes its drafts from the store, writes them when it closes, and so does a quit.
        let project = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(project.contains("ProjectDraftStore.shared.drafts(for: DraftOwner(userId: userId, workspaceId: project.workspaceId, projectId: project.id))"))
        #expect(!project.contains("let drafts = DraftBook()"))
        #expect(project.contains("savedDrafts?.flush()\n        Task { @MainActor in\n            await saveCanvas()"))
        let quit = try AppSource.read("App/Sources/Support/QuitController.swift")
        #expect(quit.contains("ProjectDraftStore.shared.flushAll()"))
        let inspector = try AppSource.read("App/Sources/Projects/ContextInspector.swift")
        #expect(!inspector.contains("ScreenplayToolShelf()"), "verktygens minne följer fönstret, inte projektet")
    }
}
