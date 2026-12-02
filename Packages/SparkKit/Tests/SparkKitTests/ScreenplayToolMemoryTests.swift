import Foundation
import Testing
@testable import SparkKit

/// What was paid for in the screenplay tools stays as long as the
/// project window is open, also when the panel is switched in the middle of a run.
@MainActor
@Suite struct ScreenplayToolMemoryTests {
    // 22
    @Test func betaldaResultatFinnsKvarSåLängeManusetÄrÖppet() async throws {
        let shelf = ScreenplayToolShelf()
        let memory = shelf.memory(for: "manus-1")
        try await memory.run("overview") { "Akt två är lång" }
        memory.rewriteTurns = [RewriteChatTurn(role: .user, content: "Kortare"), RewriteChatTurn(role: .assistant, content: "Så här")]
        memory.rewritten = "INT. KÖK – NATT"
        // Versioner and back: the panel is built again and asks the shelf again.
        let again = shelf.memory(for: "manus-1")
        #expect(again === memory)
        #expect(again.result("overview", as: String.self) == "Akt två är lång")
        #expect(again.rewriteTurns.count == 2 && again.rewritten == "INT. KÖK – NATT")
        #expect(shelf.memory(for: "manus-2").result("overview", as: String.self) == nil, "ett annat manus har sina egna")
        again.clearRewriteChat()
        #expect(again.rewriteTurns.isEmpty && again.rewritten == "INT. KÖK – NATT", "Rensa samtal tömmer bara samtalet")
    }

    // 23
    @Test func ettResultatSomLandarEfterBytetHamnarÄndå() async throws {
        let shelf = ScreenplayToolShelf()
        let server = SlowServer<String>()
        let running = Task { try await shelf.memory(for: "manus-1").run("arcs") { try await server.receive("arcs"); return "Annas båge" } }
        await server.waitFor(1)
        #expect(shelf.memory(for: "manus-1").isRunning("arcs"), "en andra knapptryckning startar ingen andra betald analys")
        await #expect(throws: ScreenplayToolMemory.AlreadyRunning.self) {
            try await shelf.memory(for: "manus-1").run("arcs") { Issue.record("en andra betald analys"); return "två" }
        }
        server.answer()                                     // the panel is gone; the answer comes
        try await running.value
        #expect(shelf.memory(for: "manus-1").result("arcs", as: String.self) == "Annas båge")
        #expect(!shelf.memory(for: "manus-1").isRunning("arcs"))

        let dramaturg = try await AppSource.load("App/Sources/ScreenplayTools/DramaturgPanel.swift")
        #expect(!dramaturg.contains("@State private var overview"), "analyserna i vyns @State (DramaturgPanel.swift:53-60)")
        let rewrite = try await AppSource.load("App/Sources/ScreenplayTools/ScriptRewritePanel.swift")
        #expect(!rewrite.contains("@State private var turns") && !rewrite.contains("@State private var rewritten"), "ScriptRewritePanel.swift:26-27")
        let writer = try await AppSource.load("App/Sources/ScreenplayTools/ScriptChatPanel.swift")
        #expect(!writer.contains("@State private var model: ScriptChatModel?"), "skribenten byggs om vid varje byte (ScriptChatPanel.swift:183, :242-247)")
    }
}
