import Foundation
import Testing
@testable import SparkKit

/// The shot views' commands of the registry and the script's tools, run from the menu bar, ⌘K,
/// commands.run and the views' own buttons along one path (25, 36).
/// The app has no unit-test target: where the path goes is read from its source, and what it
/// ends in is run here against a fake server.
@MainActor
@Suite(.swedish) struct ShotCommandTests {
    func store(_ host: String, _ server: FakeShotServer) async -> (ProjectStore, ShotEditor) {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        return (store, ShotEditor(store: store, api: api))
    }

    // Ny shot goes in the button's scene, else the selected one, else the first; Ny scen… in the
    // section's story, else the selected scene's, else the first.
    @Test func newShotGoesInTheButtonsSceneElseTheSelectedOne() async throws {
        let server = FakeShotServer()
        let (store, editor) = await store("shot-command", server)
        #expect(store.scenes.map(\.id) == ["sc1", "sc2"])
        store.selectedSceneId = nil
        #expect(ShotCommandTarget.scene(nil, in: store) == "sc1", "the first scene")
        store.selectedSceneId = "sc2"
        #expect(ShotCommandTarget.scene(nil, in: store) == "sc2", "the menu: the selected scene")
        #expect(ShotCommandTarget.scene("sc1", in: store) == "sc1", "the storyboard's button: its own scene")
        #expect(ShotCommandTarget.scene("gone", in: store) == "sc2", "a scene that is gone: the selected one")
        #expect(ShotCommandTarget.story(nil, in: store)?.id == "st1" && ShotCommandTarget.story("st1", in: store)?.id == "st1")
        // The path's end, as `ProjectSession.newShotCommand` runs it: one new shot in that scene.
        let target = try #require(ShotCommandTarget.scene(nil, in: store))
        let undo = UndoManager()
        undo.groupsByEvent = false
        let shot = try #require(await editor.create(in: target, undoManager: undo))
        #expect(shot.sceneId == "sc2" && store.shots(in: "sc2").map(\.id) == [shot.id] && server.shots.count == 1)
    }

    // The buttons, the menu bar, ⌘K and commands.run meet in `ProjectScreen.run`, and there
    // Ny shot is `newShotCommand`, which picks the scene with `ShotCommandTarget`.
    @Test @concurrent nonisolated func everyWayRunsTheSameCommand() async throws {
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        let run = try #require(AppSource.body(of: "private func run(_ command: WorkflowCommand, _ session: ProjectSession, on subject: CommandSubject", in: screen))
        // Its work is returned: the menu bar starts it, commands.run awaits it.
        #expect(run.contains("return { await session.newShotCommand(in: subject.scene) }"))
        #expect(run.contains("structureNaming = .scene(in: story)") && run.contains("ShotCommandTarget.story(subject.story, in: session.store)"))
        #expect(run.contains("structureNaming = .story(among: session.store.stories)"))
        #expect(run.contains("if subject.toggles, inspector.screenplayPanel == panel { inspector.close() } else { inspector.show(panel) }"))
        // The menu bar and the buttons: CommandTarget.perform, which asks the registry again.
        let center = try AppSource.read("App/Sources/Workflow/CommandCenter.swift")
        let perform = try #require(AppSource.body(of: "func perform(_ id: CommandID)", in: center))
        #expect(perform.contains("project?.runOn(id, subject)"))
        #expect(screen.contains("runOn: { start(run($0, session, on: $1)) }"))
        // commands.run: the registry's availability again, then the same `run`.
        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let runCommand = try #require(AppSource.body(of: "private func runCommand(_ name: String)", in: agent))
        #expect(runCommand.contains("CommandRegistry.availability(command, in: commandState())") && runCommand.contains("await project.run(command)"))
        #expect(screen.contains("mode: { mode }, hasScript: { inspector.screenplayTarget != nil },"))
        #expect(agent.contains("hasScript: project?.hasScript() == true"))
        // Ny shot itself: the scene of the button, else the selected one, else the first made.
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        let newShot = try #require(AppSource.body(of: "func newShotCommand(in requested: String?)", in: session))
        #expect(newShot.contains("ShotCommandTarget.scene(requested, in: store)") && newShot.contains("await ensureFirstScene()")
                && newShot.contains("return await newShot(in: scene)"))
        // What commands.run offers: the script's tools, Ny shot and the trash; Ny scen… and Ny story… are gaps.
        let offered = Set(CommandRegistry.all.filter { $0.agent == .command }.map(\.id))
        #expect(offered.isSuperset(of: CommandRegistry.screenplayPanels + [.newShot, .projectTrash]))
        #expect(CommandRegistry.knownGaps["scenes.create"]?.contains("newScene") == true && CommandRegistry.knownGaps["stories.create"]?.contains("newStory") == true)
    }
}
