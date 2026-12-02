import Foundation
import Testing
@testable import SparkKit

/// The workspace settings' key rows say what a workspace's key really covers on the server.
/// The table below is derived from the server's code (`services/workspace-keys.ts`, its callers
/// and the provider files); with a server checkout at hand the same files are read, so the
/// table, the pane and the server cannot part unnoticed.
@Suite struct WorkspaceKeyCoverageTests {
    /// Provider → what its workspace key is used for, and the server source that proves it:
    /// (file under server/src, a text that file must contain).
    static let table: [(provider: APIProvider, uses: [WorkspaceKeyUse], proof: [(file: String, contains: String)])] = [
        (.fal, [.image, .video, .upscale, .lipsync], [
            ("services/ai/fal-provider.ts", "readonly name = 'fal'"),
            ("services/ai/video-providers.ts", "readonly name = 'fal'"),
            ("routes/upscale.ts", "providerKey(params.workspaceId, 'fal')"),
            ("routes/generation/lipsync.ts", "requireProviderKey(params.workspaceId, 'fal')"),
        ]),
        // OpenAI's current picture models (GPT Image 2.6, 2026-11-17) and text; Sora was removed.
        (.openai, [.image, .text], [("services/ai/openai-provider.ts", "readonly name = 'openai'"),
                                   ("services/text/providers.ts", "id: 'openai', title: 'OpenAI'")]),
        (.openrouter, [.image, .text], [("services/ai/openrouter-provider.ts", "readonly name = 'openrouter'"),
                                       ("services/text/providers.ts", "id: 'openrouter', title: 'OpenRouter'")]),
        (.elevenlabs, [.voices], [
            ("routes/voiceover.ts", "requireProviderKey(workspaceId, 'elevenlabs')"),
            ("routes/radio-play.ts", "requireProviderKey(workspaceId, 'elevenlabs')"),
        ]),
        (.googleAI, [.image, .video, .text], [("services/ai/google-provider.ts", "readonly name = 'google'"),
                                              ("services/ai/google-video-provider.ts", "readonly name = 'google'"),
                                              ("services/text/providers.ts", "id: 'google', title: 'Google'")]),
        (.anthropic, [.text], [("services/text/providers.ts", "id: 'anthropic', title: 'Anthropic'")]),
        (.xai, [.text], [("services/text/providers.ts", "id: 'xai', title: 'xAI'")]),
        (.berget, [.text], [("services/text/providers.ts", "id: 'berget', title: 'Berget'")]),
        (.grunden, [.text], [("services/text/providers.ts", "id: 'grunden', title: 'Grunden'")]),
        (.hedra, [.portrait], [("routes/generation/portrait.ts", "requireProviderKey(params.workspaceId, 'hedra')")]),
    ]

    /// Since the common text interface (2026-11-17) text runs on the workspace's key: the one
    /// door (`services/llm.ts`) asks `providerKey` for the request's workspace.
    static let textDoor = "services/llm.ts"

    @Test(.swedish) func thePaneSaysWhatTheTableSays() {
        #expect(Set(Self.table.map(\.provider)) == Set(APIProvider.allCases), "every row of the pane is in the table")
        for row in Self.table {
            #expect(row.provider.workspaceKeyUses == row.uses, "\(row.provider.rawValue)")
        }
        // The words of each row follow its uses: a kind that is not covered is not promised.
        let words: [(WorkspaceKeyUse, String)] = [(.image, "bild"), (.video, "video"), (.upscale, "uppskalning"), (.voices, "röst")]
        for provider in APIProvider.allCases {
            // What the row affirms: the text before a sentence that begins "Inte".
            let affirmed = provider.usedFor.components(separatedBy: "Inte ").first ?? ""
            // At the start of a word: a portrait's "stillbild" is not a promise of images.
            func mentions(_ word: String) -> Bool { affirmed.range(of: "\\b" + word, options: [.regularExpression, .caseInsensitive]) != nil }
            for (use, word) in words {
                #expect(mentions(word) == provider.workspaceKeyUses.contains(use),
                        "\(provider.rawValue): ”\(provider.usedFor)” and \(use.rawValue)")
            }
            #expect(affirmed.localizedCaseInsensitiveContains("läppsynk") == provider.workspaceKeyUses.contains(.lipsync))
            #expect(affirmed.localizedCaseInsensitiveContains("text") == provider.workspaceKeyUses.contains(.text), "\(provider.rawValue): text")
        }
        #expect(APIProvider.openrouter.usedFor == L("provider.usedFor.openrouter.text"))
        #expect(APIProvider.googleAI.usedFor == L("provider.usedFor.google"))
        #expect(APIProvider.anthropic.usedFor == L("provider.usedFor.text"))
        #expect(WorkspaceSettingsText.keysFooter.contains("Text, Copilot och manusverktyg använder nyckeln för den tjänst där arbetsytans modell finns"))
    }

    /// With a server checkout at hand (found as `Tools/check.sh` finds it), its code says the same.
    @Test func theServersCodeSaysTheSame() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          repo.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        guard let checkout = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server/package.json").path) }) else { return }
        let src = checkout.appendingPathComponent("server/src")
        // A checkout from before the one place for keys existed: nothing to compare with.
        guard FileManager.default.fileExists(atPath: src.appendingPathComponent("services/workspace-keys.ts").path) else { return }
        let read: (String) throws -> String = { try String(contentsOf: src.appendingPathComponent($0), encoding: .utf8) }

        for row in Self.table {
            for proof in row.proof {
                #expect(try read(proof.file).contains(proof.contains), "\(row.provider.rawValue): \(proof.file) no longer has ”\(proof.contains)”")
            }
        }
        // Image and video models get their key through the one resolver, per provider.
        #expect(try read("routes/generation/image.ts").contains("resolveImageCall(params.workspaceId"))
        #expect(try read("routes/generation/video.ts").contains("resolveVideoCall(params.workspaceId"))
        // The video provider is fal's only (Sora was removed), named "fal" like its image provider.
        let video = try read("services/ai/video-providers.ts")
        let names = video.components(separatedBy: "readonly name = '").dropFirst().compactMap { $0.components(separatedBy: "'").first }
        #expect(Set(names) == ["fal"], "video providers: \(names)")
        #expect(!FileManager.default.fileExists(atPath: src.appendingPathComponent("services/ai/replicate-provider.ts").path))
        // Text runs on the workspace's key, through the one door.
        let door = try read(Self.textDoor)
        #expect(door.contains("workspace-keys.js") && door.contains("providerKey(workspaceId, keyed)"), "services/llm.ts asks for the workspace's key")
    }
}
