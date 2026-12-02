import Foundation
import Testing
@testable import SparkKit

/// One call at a time per target, the latest value wins, and a button
/// that waits on the server takes no second click.
@MainActor
@Suite struct ServerOrderTests {
    // 17
    @Test func snabbaKlickSkickarDenSenasteMängdenOchIOrdning() async {
        let server = SlowServer<Set<String>>()
        let queue = LatestValueQueue<String, Set<String>>(send: { _, value in try await server.receive(value) })
        queue.set("enabled", ["a"], confirmed: [])
        await server.waitFor(1)
        queue.set("enabled", ["a", "b"], confirmed: [])
        queue.set("enabled", ["a", "b", "c"], confirmed: [])
        #expect(queue.shown("enabled") == ["a", "b", "c"], "reglagen visar det senaste direkt")
        #expect(server.received.count == 1, "ett anrop i taget")
        #expect(queue.isSending("enabled"))
        server.answer()
        await server.waitFor(2)
        server.answer()
        await queue.idle()
        #expect(server.received == [["a"], ["a", "b", "c"]], "i den ordning de gjordes, och den mellersta skickas aldrig")
        #expect(queue.confirmed("enabled") == ["a", "b", "c"] && !queue.isSending("enabled"))
    }

    // 18
    @Test func ettMisslyckatAnropLäggerTillbakaReglagetOchSägerVarför() async throws {
        let server = SlowServer<Set<String>>()
        server.fails = true
        let queue = LatestValueQueue<String, Set<String>>(send: { _, value in try await server.receive(value) })
        queue.set("enabled", ["a", "b"], confirmed: ["a"])
        await server.waitFor(1)
        server.answer()
        await queue.idle()
        #expect(queue.shown("enabled") == ["a"], "reglaget går tillbaka till det servern har")
        #expect(queue.failure("enabled") != nil)
        // Two targets do not wait for each other.
        let other = SlowServer<Int>()
        let pair = LatestValueQueue<String, Int>(send: { key, value in if key == "x" { try await other.receive(value) } })
        pair.set("x", 1, confirmed: 0)
        pair.set("y", 2, confirmed: 0)
        await other.waitFor(1)
        // Waited for, not assumed after two yields (flake2).
        await TestWait.until { pair.confirmed("y") == 2 }
        #expect(pair.confirmed("y") == 2 && pair.isSending("x"), "ett annat mål väntar inte")
        other.answer()
        await pair.idle()

        let sheet = try await AppSource.load("App/Sources/Settings/WorkspaceSettingsSheet.swift")
        let toggle = try #require(AppSource.body(of: "private func toggle(_ id: String, _ on: Bool)", in: sheet))
        #expect(!toggle.contains("Task {"), "en Task per klick, och ett fel lämnar reglaget på (WorkspaceSettingsSheet.swift:637-645)")
        #expect(toggle.contains("queue.set("))
    }

    // 19
    @Test func ettAndraKlickMedanAnropetPågårGörIngenting() async throws {
        let server = SlowServer<String>()
        let work = InFlight<String>()
        let first = Task { await work.run("custom.add") { try? await server.receive("Min modell") } }
        await server.waitFor(1)
        #expect(work.isWorking("custom.add"))
        let second = await work.run("custom.add") { try? await server.receive("Min modell") }
        #expect(!second, "ett andra klick ger ingen andra egen modell")
        server.answer()
        #expect(await first.value)
        #expect(server.received == ["Min modell"] && !work.isWorking("custom.add"))

        let sheet = try await AppSource.load("App/Sources/Settings/WorkspaceSettingsSheet.swift")
        for signature in ["private func save(_ provider: APIProvider) async", "private struct CustomModelsPane", "private struct MembersPane",
                          "struct ProjectMembersSheet"] {
            let body = try #require(AppSource.body(of: signature, in: sheet))
            #expect(body.contains("work.run(") || body.contains("isWorking("), "\(signature) tar ett andra klick (:476-478, :1008-1010, :715)")
        }
        let versions = try await AppSource.load("App/Sources/Screenplay/ScriptVersionsPanel.swift")
        let save = try #require(AppSource.body(of: "private func save() async", in: versions))
        #expect(save.contains("work.run("), "Spara version tar ett andra klick under 2,5 s väntan (ScriptVersionsPanel.swift:148-157)")
        #expect(!save.contains("label = \"\"\n"), "etiketten töms bara om den står som när man tryckte")
    }
}
