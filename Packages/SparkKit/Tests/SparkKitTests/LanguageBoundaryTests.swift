import Foundation
import Testing
@testable import SparkKit

/// What does not follow the app's language: the agent API's words are English whatever the app
/// runs in, and what a model wrote is shown as it is, never looked up as a catalog key.
@Suite struct LanguageBoundaryTests {
    static func appSource(_ relative: String) throws -> String {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repo.appendingPathComponent("App/Sources/\(relative)"), encoding: .utf8)
    }

    /// `commands.list` answers with the commands' fixed English names, not the menu texts.
    @Test func commandsListAnswersWithTheFixedEnglishNames() throws {
        let controller = try Self.appSource("Agent/AgentController.swift")
        #expect(controller.contains(#""title": .string(command.apiTitle), "group": .string(command.apiGroup)"#))
        #expect(!controller.contains(".string(command.title)") && !controller.contains(".string(command.group)"))
        // The names are the registry's (SparkKit CommandRegistry), never catalog texts.
        let commands = try Self.appSource("Workflow/WorkflowCommands.swift")
        #expect(commands.contains("var apiTitle: String { spec.apiTitle }"))
        #expect(CommandRegistry.spec(.zoomToFit).apiTitle == "Zoom to Fit")
        let registry = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SparkKit/Workflow/CommandRegistry.swift"), encoding: .utf8)
        #expect(!registry.contains("s.apiTitle = L("), "the API names are not catalog texts")
        for spec in CommandRegistry.all {
            #expect((spec.apiTitle + spec.apiGroup).rangeOfCharacter(from: CharacterSet(charactersIn: "åäöÅÄÖ")) == nil,
                    "Swedish in the agent API's command names: \(spec.id)")
        }
    }

    /// An agent's error is English in Swedish and in English: the place to add a key, and the
    /// message while the project list loads.
    @Test func agentErrorsAreTheSameInBothLanguages() {
        let texts = bothLanguages { AgentAPIError.missingKey(MissingProviderKey([.fal]), operation: "generate.queue").message }
        #expect(texts.sv == texts.en)
        #expect(texts.en.contains("Workspace Settings → API Keys") || texts.en.contains("Settings › Way of Working › AI Keys"))
        let loading = bothLanguages { AgentAPIError.projectLookup(id: "p", known: [], listLoaded: false)?.message ?? "" }
        #expect(loading.sv == loading.en && loading.en.hasPrefix("The project list is loading"))
        let controller = try? Self.appSource("Agent/AgentController.swift")
        #expect(controller?.contains("UserFacingError.message(for:") == false, "an agent error built from a text in the user's language")
    }

    /// What an agent is told about an upload, a refused model, a prompt bar that cannot send and a
    /// new track's name is English in Swedish and in English: none of it is the user's text.
    @Test func whatAnAgentIsToldAboutUploadsAndThePromptBarIsEnglishInBothLanguages() throws {
        let answers = bothLanguages {
            var list = UploadFailureList()
            list.add(fileName: "a.bmp", UploadError.unsupportedType("a.bmp").localizedDescription, agent: "The file type is not supported.")
            list.add(fileName: nil, RenderFailureText.generic)
            let model = GLTFFile.agentRefusalMessage([(name: "scene.gltf", error: .separateFiles(["a.bin"])), (name: "b.gltf", error: .notGLTF)]) ?? ""
            return [list.items.map(\.agentReason).joined(separator: "|"), list.agentStatus(uploading: false) ?? "", list.agentLine ?? "", model].joined(separator: "\n")
        }
        #expect(answers.sv == answers.en)
        #expect(answers.en.contains("The file type is not supported.|The file was not added."))
        #expect(answers.en.contains("2 files were not added; see refused."))
        #expect(answers.en.contains("The upload failed: a.bmp: The file type is not supported. · The file was not added."))
        #expect(answers.en.contains("scene.gltf: The model refers to separate files (a.bin) and cannot be shown."))
        #expect(answers.en.rangeOfCharacter(from: CharacterSet(charactersIn: "åäöÅÄÖ")) == nil)
        #expect(UploadFailureList().agentStatus(uploading: false) == nil && UploadFailureList().agentLine == nil)
        #expect(UploadFailureList().agentStatus(uploading: true) == "Flimmer is still working on the upload.")
        // The user's own text is still the user's: it differs between the languages.
        let shown = bothLanguages { GLTFFile.refusalMessage([(name: "b.gltf", error: .notGLTF)]) ?? "" }
        #expect(shown.sv != shown.en)

        // The agent controller answers with those, never with the texts the user reads.
        let controller = try Self.appSource("Agent/AgentController.swift")
        for userText in ["bar.disabledReason", "session.uploadStatus ??", "uploadFailures.oneLine", "session.modelRefusal.map", ".string($0.message)"] {
            #expect(!controller.contains(userText), "\(userText) reaches an agent")
        }
        for agentText in ["bar.agentDisabledReason", "$0.agentReason", "agentStatus(uploading:", "session.agentModelRefusal.map", "uploadFailures.agentLine"] {
            #expect(controller.contains(agentText), "\(agentText)")
        }
        let bar = try Self.appSource("Generation/PromptBarModel.swift")
        let start = try #require(bar.range(of: "var agentDisabledReason: String? {"))
        let reason = String(bar[start.lowerBound...].prefix(700))
        #expect(!reason.contains("L(") && !reason.contains("blockedMessage") && reason.contains("The prompt is empty."))
        #expect(reason.rangeOfCharacter(from: CharacterSet(charactersIn: "åäöÅÄÖ")) == nil)

        // `tracks.add` does not quote a name in one language as the default.
        let add = try #require(AgentOperations.all.first { $0.name == "tracks.add" })
        let name = try #require(add.params.first { $0.name == "name" })
        #expect(!name.description.contains("Ljud") && name.description.contains("in the language the user runs Flimmer in"))
    }

    /// The three chat panels show a model's answer as Markdown text, never as a `LocalizedStringKey`
    /// (which would look the answer up in the catalog).
    @Test func modelAnswersAreNeverLookedUpAsKeys() throws {
        for file in ["Creative/CopilotPanel.swift", "ScreenplayTools/ScriptChatPanel.swift", "ScreenplayTools/ScriptRewritePanel.swift"] {
            let source = try Self.appSource(file)
            #expect(!source.contains("LocalizedStringKey("), "\(file)")
            #expect(source.contains("Text(Localization.markdown("), "\(file)")
        }
        let answer = Localization.markdown("**login.title** and %@ stay as written")
        #expect(String(answer.characters) == "login.title and %@ stay as written")
    }

    /// An amount (always in US dollars, `CostCurrencyTests`) has its number written as the region writes it.
    @Test func amountsFollowTheRegion() {
        let swedish = Locale(identifier: "sv_SE"), american = Locale(identifier: "en_US")
        #expect(CostEstimate.format(12.4, locale: swedish) == "$12,40")
        #expect(CostEstimate.format(0.04, locale: swedish) == "$0,04")
        #expect(CostEstimate.format(1240, locale: swedish) == "$1\u{00A0}240")
        #expect(CostEstimate.format(0.04, locale: american) == "$0.04")
        #expect(CostEstimate.format(12.4, locale: american) == "$12.40")
        #expect(CostEstimate.format(0.0042, locale: swedish, fractionDigits: 4) == "$0,0042")
    }

    /// Nothing in the app reads the system's language list itself or has a fixed region:
    /// `-AppleLanguages` and `-AppleLocale` decide.
    @Test func nothingGoesAroundTheSystemsLanguageChoice() throws {
        var offenders: [String] = []
        for folder in ["App/Sources", "Packages/SparkKit/Sources/SparkKit"] {
            for url in SourceCorpus.urls(under: folder) {
                // (`LanguageGate` is the one place that sets the languages, at start: `LanguageGateTests`.)
                guard url.pathExtension == "swift", !["Localization.swift", "LanguageGate.swift"].contains(url.lastPathComponent) else { continue }
                let source = try SourceCorpus.text(at: url)
                for needle in ["preferredLanguages", "AppleLanguages", "Locale(identifier: \"sv", "preferredLocalizations"] where source.contains(needle) {
                    offenders.append("\(url.lastPathComponent): \(needle)")
                }
            }
        }
        #expect(offenders.isEmpty, "\(offenders)")
    }
}
