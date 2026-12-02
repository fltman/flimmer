import Foundation
import Testing
@testable import SparkKit

/// Block keyreload: in local mode a key added while a project was open reached the helper
/// (`PUT /local/keys`, no restart), but nothing read the helper's model lists again: the prompt
/// bar stayed at "ingen vald" with an empty menu until the project was opened again. The only
/// reloads sat on the canvas branch of ProjectScreen (the in-window settings sheet closing, a
/// helper restart), and Flimmer › Inställningar is a scene of its own. The signal's logic is
/// LocalAIKeysTests.aKeyTheHelperTookRaisesTheChangeSignalOnceAndNothingElseDoes; this holds the
/// places that raise it and the one that follows it. Read in the code tokens (`SwiftSource`): a
/// word in a comment or a string is no code.
@Suite struct KeyReloadSourceTests {
    static func code(_ path: String) throws -> SwiftSource { SwiftSource(try AppSource.read(path)) }

    /// A function's code, without spaces or comments.
    static func body(_ source: SwiftSource, _ name: String, firstParameter: String? = nil) throws -> String {
        let f = try #require(source.function(name, firstParameter: firstParameter), "func \(name)")
        return source.body(f).filter(\.isCode).map(\.text).joined()
    }

    /// Every open project follows the signal in its session, whatever mode its window shows: from
    /// the start of `run` (a change during the loads is not missed), and it reads the prompt
    /// bar's models and the prices again, the prices whatever their age.
    @Test func theSessionFollowsTheSignalAndReloadsTheModelsAndThePrices() throws {
        let session = try Self.code("App/Sources/Projects/ProjectSession.swift")
        let run = try Self.body(session, "run")
        let subscribe = try #require(run.range(of: "letkeyChanges=KeyChangeSignal.shared.changes()"), "run subscribes to the signal")
        let loads = try #require(run.range(of: "readiness.track(.catalog)"), "run's catalogue load")
        #expect(subscribe.lowerBound < loads.lowerBound, "subscribed before the loads")
        #expect(run.contains("forawaitchangeinkeyChanges{"), "run reads the changes")
        #expect(run.contains("ifchange.concerns(workspaceId:project.workspaceId){awaitreloadModelsAndPrices()}"),
                "a change for this workspace (or for every one, in local mode) reloads")
        #expect(run.contains("keyWatch?.cancel()"), "and stops following it when the project closes")
        let reload = try Self.body(session, "reloadModelsAndPrices")
        #expect(reload.contains("prompt.load(api:api,workspaceId:project.workspaceId,projectId:project.id)"))
        #expect(reload.contains("PriceBookStore.of(workspaceId:project.workspaceId).load(api:api,workspaceId:project.workspaceId,again:true)"))
    }

    /// The window's own reloads (the settings sheet closed, the helper back) are no longer on the
    /// canvas branch only: a change made while another mode showed left the models as they were.
    @Test func theWindowsReloadsAreNotOnTheCanvasBranchOnly() throws {
        let screen = try Self.code("App/Sources/Projects/ProjectScreen.swift")
        let content = try Self.body(screen, "content")
        #expect(!content.contains("prompt.load(") && !content.contains("reloadModelsAndPrices") && !content.contains("ModelReloadHooks")
                && !content.contains("showSettings??false"), "nothing on the mode switch reloads the models")
        // The two hooks, in `ModelReloadHooks`, applied outside `content` with what they watch.
        let outside = screen.tokens.filter(\.isCode).map(\.text).joined().replacingOccurrences(of: content, with: "")
        #expect(outside.contains(".modifier(ModelReloadHooks(session:session,settingsShowing:nav?.showSettings??false,localRestarting:app.localRestarting))"),
                "the hooks are applied to the whole project window")
        let declared = try #require(outside.range(of: "privatestructModelReloadHooks:ViewModifier{"), "ModelReloadHooks")
        let hooks = outside[declared.upperBound...]
        for (watched, closure) in [("settingsShowing", "{_,showingin"), ("localRestarting", "{_,restartingin")] {
            let start = try #require(hooks.range(of: closure), "the hook on \(watched)")
            #expect(hooks[..<start.lowerBound].hasSuffix(".onChange(of:\(watched))"), "\(closure) is the hook on \(watched)")
            #expect(hooks[start.upperBound...].prefix(80).contains("Task{awaitsession.reloadModelsAndPrices()}"), "the hook on \(watched) reloads")
        }
        // Nothing but the session loads the prompt bar's catalogue.
        for file in AppSource.swiftFiles(under: "App/Sources") where !file.hasSuffix("/ProjectSession.swift") {
            let text = try Self.code(file).tokens.filter(\.isCode).map(\.text).joined()
            #expect(!text.contains("prompt.load(api:"), "\(file) loads the prompt bar itself")
        }
    }

    /// Local mode: every hand-over of the settings goes through the signal, which raises it only
    /// when the helper took a change. Against a server: a workspace key saved or removed.
    @Test func everyKeyChangeRaisesTheSignal() throws {
        let app = try Self.code("App/Sources/Session/AppSession.swift")
        #expect(try Self.body(app, "applyLocalKeyChanges").contains("awaitKeyChangeSignal.shared.handOver(to:localServer)"))
        #expect(try Self.body(app, "localCustomModelAdded").contains("awaitKeyChangeSignal.shared.handOver(to:localServer)"))
        for file in AppSource.swiftFiles(under: "App/Sources") {
            let text = try Self.code(file).tokens.filter(\.isCode).map(\.text).joined()
            #expect(!text.contains(".handKeys()") && !text.contains(".handOverKeys()"), "\(file) hands the keys over without the signal")
        }
        let sheet = try Self.code("App/Sources/Settings/WorkspaceSettingsSheet.swift")
        let key = try Self.body(sheet, "key", firstParameter: "provider")
        let saved = try #require(key.range(of: "tryawaitapi.setAPIKey(workspace.id,provider:provider,key:key)"))
        let raised = try #require(key.range(of: "KeyChangeSignal.shared.workspaceKeysChanged(workspace.id)"))
        #expect(saved.upperBound <= raised.lowerBound, "raised once the key is saved")
        let remove = try Self.body(sheet, "remove", firstParameter: "provider")
        let removed = try #require(remove.range(of: "tryawaitapp.api.removeAPIKey(workspace.id,provider:provider)"))
        let raisedAfterRemoval = try #require(remove.range(of: "KeyChangeSignal.shared.workspaceKeysChanged(workspace.id)"))
        #expect(removed.upperBound <= raisedAfterRemoval.lowerBound, "raised once the key is removed")
    }
}
