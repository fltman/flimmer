import Foundation
import Testing
@testable import SparkKit

/// "Requested by Jämmer": one notice for every change a sibling app asks for
/// (Agent/SiblingRequestNotice.swift), decided where the agent API runs an operation.
@MainActor
@Suite struct SiblingRequestNoticeTests {
    static func request(_ method: String, _ target: String, sibling: String? = nil, body: String? = nil) -> AgentHTTPRequest {
        var headers = ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1"]
        if let sibling { headers["X-Sibling"] = sibling }
        if body != nil { headers["Content-Type"] = "application/json" }
        return AgentHTTPRequest(method: method, target: target, path: String(target.split(separator: "?")[0]), query: [:], headers: headers,
                                body: Data((body ?? "").utf8))
    }

    /// The agent API as the app builds it: every operation "works", and what a sibling asked
    /// for goes to the notice's model, described by `SiblingRequestText`.
    static func api(_ notices: SiblingRequestNotices) -> AgentAPI {
        AgentAPI(port: 9002, perform: { op, _ in .object(["ok": true, "op": .string(op.name)]) },
                 requested: { op, params, result, sibling in
                     await notices.add(SiblingRequest(sibling: sibling, operation: op.name, text: SiblingRequestText.describe(op.name, params: params, result: result)))
                 })
    }

    @Test(.swedish) func aChangingOperationWithTheHeaderShowsWhatWasDoneAndByWhom() async throws {
        let notices = SiblingRequestNotices()
        #expect(notices.content == nil && notices.isEmpty)
        let response = await Self.api(notices).handle(Self.request("POST", "/api/v1/canvas/notes", sibling: "jammer", body: #"{"text":"Hej"}"#))
        #expect(response.status == 200)
        let content = try #require(notices.content)
        #expect(content.headline == "En lapp lades till på canvasen." && content.caption == L("siblingRequest.requestedBy", "Jämmer"))
        #expect(content.lines.isEmpty && content.more == 0)
        #expect(content.spoken == "En lapp lades till på canvasen. \(L("siblingRequest.requestedBy", "Jämmer")).")
        #expect(notices.requests.map(\.operation) == ["canvas.addNote"] && notices.requests[0].sibling == "jammer")
        // Closed by the user: nothing is left.
        notices.dismiss()
        #expect(notices.content == nil && notices.total == 0)
    }

    @Test(.swedish) func aReadNeverShowsItAndWithoutTheHeaderNothingDoes() async throws {
        let notices = SiblingRequestNotices()
        let api = Self.api(notices)
        // Reads, with the header.
        for path in ["/api/v1/canvas", "/api/v1/shots", "/api/v1/status", "/api/v1/operations", "/api/v1/trash", "/api/v1/projects/current/media/missing"] {
            #expect(await api.handle(Self.request("GET", path, sibling: "jammer")).status == 200, "\(path)")
        }
        #expect(notices.content == nil, "a read is never shown")
        // Changes, without the header: a plain agent.
        #expect(await api.handle(Self.request("POST", "/api/v1/canvas/notes", body: #"{"text":"Hej"}"#)).status == 200)
        #expect(await api.handle(Self.request("DELETE", "/api/v1/canvas/nodes/n1")).status == 200)
        #expect(notices.content == nil, "no header, no notice")
        // Not reads, but they change nothing in the project: where the app looks, a job stopped.
        #expect(await api.handle(Self.request("POST", "/api/v1/mode", sibling: "jammer", body: #"{"mode":"storyboard"}"#)).status == 200)
        #expect(await api.handle(Self.request("POST", "/api/v1/projects/p1/open", sibling: "jammer")).status == 200)
        #expect(notices.content == nil)
        // A command that only shows something (a view, a panel, a sheet) changes nothing either.
        for command in ["zoomToFit", "modeTimeline", "panelLibrary", "projectSettings", "share", "noSuchCommand"] {
            #expect(await api.handle(Self.request("POST", "/api/v1/commands/\(command)", sibling: "jammer")).status == 200, "\(command)")
        }
        #expect(notices.content == nil, "a command that changes nothing is not shown")
        // The one command that changes the project by itself is shown, in the words of the change.
        #expect(await api.handle(Self.request("POST", "/api/v1/commands/newStickyNote", sibling: "jammer")).status == 200)
        #expect(notices.content?.headline == "En lapp lades till på canvasen." && notices.content?.caption == L("siblingRequest.requestedBy", "Jämmer"))
        #expect(notices.requests.map(\.operation) == ["commands.run"])
        notices.dismiss()
        // A refused or failed operation changed nothing: nothing is shown.
        let failing = AgentAPI(port: 9002, perform: { _, _ in throw AgentAPIError(.notFound, "No node.") },
                               requested: { op, _, _, sibling in await notices.add(SiblingRequest(sibling: sibling, operation: op.name, text: "x")) })
        #expect(await failing.handle(Self.request("DELETE", "/api/v1/canvas/nodes/n1", sibling: "jammer")).status == 404)
        #expect(notices.content == nil)
        // The header, not the surrounding task, says who asks.
        _ = await AgentCaller.$sibling.withValue("glimmer") { await api.handle(Self.request("DELETE", "/api/v1/canvas/nodes/n1")) }
        #expect(notices.content == nil)
    }

    @Test(.swedish) func everyOperationIsEitherAReadOrNamedAsChangingOrNot() {
        let changing = Set(AgentOperations.all.filter(\.changesData).map(\.name))
        #expect(changing == ["canvas.addNote", "canvas.updateNode", "canvas.deleteNode", "shots.update", "shots.move", "shots.delete", "shots.restore",
                             "stories.restore", "scenes.restore", "scenes.reorder", "tracks.add", "tracks.update", "tracks.delete", "audio.move",
                             "assets.delete", "assets.restore", "commands.run", "generate.queue", "share.revoke",
                             "project.exportPackage", "project.importPackage", "audio.applySiblingPlan",
                             "audio.setTranscript", "audio.deleteTranscript", "assets.setTranscript", "assets.deleteTranscript",
                             "scripts.saveAsBranch", "scripts.saveAsNewScript"])
        #expect(AgentOperations.all.filter { $0.method == .GET }.allSatisfy { !$0.changesData })
        // Each has words of its own (never the fallback), and the fallback names the operation.
        for name in changing { #expect(!SiblingRequestText.describe(name).hasPrefix("Åtgärden "), "\(name)") }
        #expect(SiblingRequestText.describe("future.thing") == "Åtgärden future.thing utfördes.")
        #expect(SiblingRequestText.describe("scenes.restore", name: "Köket") == "Scenen ”Köket” återställdes ur papperskorgen.")
        #expect(SiblingRequestText.describe("scenes.restore") == "En scen återställdes ur papperskorgen.")
        #expect(SiblingRequestText.describe("shots.update", name: "1A") == "Shot ”1A” ändrades.")
        // `commands.run` is a change only for a command that changes data itself.
        let run = AgentOperations.all.first { $0.name == "commands.run" }!
        #expect(run.changesData(with: ["name": "newStickyNote"]) && !run.changesData(with: ["name": "zoomToFit"]) && !run.changesData(with: [:]))
        #expect(AgentOperation.changingCommands == ["newStickyNote", "newShot"])
        // Ny shot makes a shot by itself: a sibling's request for it is said.
        #expect(run.changesData(with: ["name": "newShot"]) && !run.changesData(with: ["name": "screenplayDramaturg"]))
        #expect(SiblingRequestText.describe("commands.run", params: ["name": "newShot"]) == "Ett shot lades till.")
        let note = AgentOperations.all.first { $0.name == "canvas.addNote" }!, get = AgentOperations.all.first { $0.name == "canvas.get" }!
        #expect(note.changesData(with: [:]) && !get.changesData(with: ["name": "newStickyNote"]))
        #expect(SiblingRequestText.describe("commands.run", params: ["name": "newStickyNote"]) == "En lapp lades till på canvasen.")
        #expect(SiblingRequestText.describe("commands.run", params: ["name": "exportFinalCutPackage"]) == "Kommandot ”exportFinalCutPackage” kördes.")
    }

    @Test(.swedish) func severalChangesCoalesceIntoOneNoticeThatNeverStacks() async throws {
        let notices = SiblingRequestNotices()
        let api = Self.api(notices)
        _ = await api.handle(Self.request("POST", "/api/v1/canvas/notes", sibling: "jammer", body: #"{"text":"Ett"}"#))
        _ = await api.handle(Self.request("DELETE", "/api/v1/canvas/nodes/n1", sibling: "jammer"))
        _ = await api.handle(Self.request("POST", "/api/v1/scenes/sc1/restore", sibling: "jammer"))
        var content = try #require(notices.content)
        #expect(content.headline == "3 ändringar begärda av Jämmer" && content.caption == nil)
        #expect(content.lines == ["En lapp lades till på canvasen.", "En nod togs bort från canvasen.", "En scen återställdes ur papperskorgen."])
        #expect(content.more == 0)
        #expect(content.spoken == "3 ändringar begärda av Jämmer: En lapp lades till på canvasen. En nod togs bort från canvasen. En scen återställdes ur papperskorgen.")
        // A batch is its steps: each change is counted, the batch itself is not.
        let batch = #"{"steps":[{"op":"canvas.addNote","params":{"text":"A"}},{"op":"canvas.get"},{"op":"canvas.addNote","params":{"text":"B"}}]}"#
        #expect(await api.handle(Self.request("POST", "/api/v1/batch", sibling: "jammer", body: batch)).status == 200)
        content = try #require(notices.content)
        #expect(notices.total == 5 && content.headline == "5 ändringar begärda av Jämmer")
        // Only the latest few are listed; the rest are counted.
        #expect(content.lines.count == SiblingRequestNotices.listed && content.more == 1)
        #expect(content.lines.last == "En lapp lades till på canvasen." && content.spoken.hasSuffix("och 1 till"))
        // Two siblings: both are named, and each line says whose it is.
        _ = await api.handle(Self.request("DELETE", "/api/v1/canvas/nodes/n2", sibling: "glimmer"))
        content = try #require(notices.content)
        #expect(content.headline == "6 ändringar begärda av Jämmer och Glimmer")
        #expect(content.lines.last == "En nod togs bort från canvasen. (Glimmer)" && content.lines.first?.hasSuffix("(Jämmer)") == true)
        // However many: one notice, a bounded list, a bounded memory.
        for _ in 0..<100 { _ = await api.handle(Self.request("DELETE", "/api/v1/canvas/nodes/n3", sibling: "jammer")) }
        content = try #require(notices.content)
        #expect(notices.total == 106 && notices.requests.count == SiblingRequestNotices.kept)
        #expect(content.lines.count == SiblingRequestNotices.listed && content.more == 102)
        // Only Jämmer is among the remembered ones now.
        #expect(content.headline == "106 ändringar begärda av Jämmer")
        notices.dismiss()
        #expect(notices.content == nil)
    }

    @Test func theSiblingsNameIsItsSlugCleaned() {
        #expect(SiblingRequestText.requestedBy("jammer") == L("siblingRequest.requestedBy", "Jämmer"))
        #expect(SiblingRequestText.requestedBy("Glimmer") == L("siblingRequest.requestedBy", "Glimmer"))
        #expect(SiblingRequestText.requestedBy("klimmer") == L("siblingRequest.requestedBy", "klimmer"))
        #expect(SiblingRequestText.requestedBy("<b>x</b>\n" + String(repeating: "a", count: 100)).count == L("siblingRequest.requestedBy", "").count + 40)
        #expect(SiblingRequestText.requestedBy("  ") == L("siblingRequest.requestedBy", L("siblingRequest.anotherApp")))
        // The trash's own helper is the same words.
        #expect(StructureTrashEditor.requestedBy("jammer") == SiblingRequestText.requestedBy("jammer"))
    }

    /// The app's side, by the source (the app target has no unit tests): the one place, the
    /// one notice in the shared container, closable, with identifiers.
    @Test @concurrent nonisolated func theAppSetsItInOnePlaceAndShowsItInTheSharedNoticeContainer() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent("App/Sources/\(path)"), encoding: .utf8) }
        guard let controller = source("Agent/AgentController.swift"), let screen = source("Projects/ProjectScreen.swift"),
              let view = source("Agent/SiblingRequestNoticeView.swift"), let trashNotice = source("Shots/StructureTrashNotice.swift") else { return }
        #expect(controller.components(separatedBy: "siblingRequests.add(").count - 1 == 1, "set in one place")
        #expect(controller.contains("requested: { operation, params, result, sibling in"))
        #expect(screen.contains("SiblingRequestNoticeView(notices: AgentController.shared.siblingRequests.notices(for: project.id))"))
        #expect(view.contains("NoticeCloseButton(") && view.contains("identifier: \"siblingRequest.dismiss\""))
        for id in ["siblingRequest.notice", "siblingRequest.text"] { #expect(view.contains(".accessibilityIdentifier(\"\(id)\")"), "\(id)") }
        // The trash's notice no longer says who asked: that is the one notice's.
        #expect(!trashNotice.contains("requestedBy"))
        // No operation sets it itself.
        let kit = root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit")
        for file in ["Agent/AgentTrashOperations.swift", "Projects/StructureTrashEditor.swift"] {
            let text = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            #expect(!text.contains("requestedBy: AgentCaller.sibling") && !text.contains("Notice(text: Self.restoredText(item, name: name), requestedBy"), "\(file)")
        }
    }

    // MARK: Kept between runs, without window restoration

    @Test @MainActor func theNoticeIsStillThereAfterFlimmerIsStartedAgainAndGoneOnceItWasClosed() throws {
        let folder = TestTemp.folder("sibling-requests")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("SiblingRequests.json")
        // Nothing saved yet: empty, and no file is made by looking.
        #expect(SiblingRequestNotices(file: file).isEmpty && !FileManager.default.fileExists(atPath: file.path))

        let first = SiblingRequestNotices(file: file)
        for n in 1...(SiblingRequestNotices.kept + 3) {
            first.add(SiblingRequest(sibling: "jammer", operation: "canvas.addNote", text: "Change \(n)."))
        }
        // "Flimmer is started again": another object over the same file, nothing else shared.
        let second = SiblingRequestNotices(file: file)
        #expect(second.total == SiblingRequestNotices.kept + 3)
        #expect(second.requests == first.requests && second.requests.count == SiblingRequestNotices.kept)
        #expect(second.content == first.content && second.content != nil)

        // Closed: gone for good, also after the next start.
        second.dismiss()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(SiblingRequestNotices(file: file).isEmpty)

        // A file that is not the notice's (damaged) is nothing, not a crash.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: file)
        #expect(SiblingRequestNotices(file: file).isEmpty)
        // Without a file (the default): memory only, as before.
        let plain = SiblingRequestNotices()
        plain.add(SiblingRequest(sibling: "glimmer", operation: "canvas.addNote", text: "x"))
        #expect(!plain.isEmpty)
    }

    @Test @MainActor func nothingOfTheLinkedEditsOrTheNoticeIsKeptInTheWindowsSavedState() async throws {
        // The app keeps the notice in its data folder, beside the linked edits' own folder.
        #expect(SiblingRequestNotices.standardFile.lastPathComponent == "SiblingRequests.json")
        #expect(SiblingRequestNotices.standardFile.deletingLastPathComponent() == LinkedEditStore.standard.root.deletingLastPathComponent())
        let agent = try await HitTargetTests.load("Agent/AgentController.swift")
        #expect(agent.contains("SiblingRequestBook(file: SiblingRequestBook.standardFile, legacyFile: SiblingRequestNotices.standardFile)"))
        #expect(SiblingRequestBook.standardFile.lastPathComponent == "SiblingRequestsByProject.json")
        #expect(SiblingRequestBook.standardFile.deletingLastPathComponent() == LinkedEditStore.standard.root.deletingLastPathComponent())
        // Window restoration (`@SceneStorage`, restorable state) holds only where a panel was
        // open: never a working copy, a link or a request.
        for name in ["ProductionTools/UnreturnedEdits.swift", "ProductionTools/SiblingEditController.swift", "Timeline/JammerEditController.swift",
                     "Agent/AgentController.swift", "Agent/SiblingRequestNoticeView.swift"] {
            let source = try await HitTargetTests.load(name)
            for word in ["SceneStorage", "encodeRestorableState", "restoreState", "NSWindowRestoration", "isRestorable"] {
                #expect(!source.contains(word), "\(name) uses \(word)")
            }
        }
    }
}
