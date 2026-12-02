import Foundation
import Testing
@testable import SparkKit

// "A feature without its key says so": which key each paid action needs, what is said when it is
// missing, and what an agent is told. Nothing here calls the network or reads the Keychain: the
// gates are made by hand, with names only.

@MainActor
@Suite struct ProviderKeyGateTests {
    private func gate(_ stored: Set<LocalAIKeys.Provider>?) -> ProviderKeyGate { ProviderKeyGate(stored: stored) }

    /// One action of every kind, as the app makes them.
    private var actions: [(PaidAction, [APIProvider])] {
        [
            (.upscale(scale: 2, workspaceId: "w"), [.fal]),
            (.lipsync(shotName: "1A", audioName: "Replik", modelId: "fal-ai/sync-lipsync", seconds: 4, workspaceId: "w", uploadAccess: .restricted), [.fal]),
            (.quickAction(.sceneCoverage, modelId: nil, workspaceId: "w"), [.fal]),
            (.quickAction(.sceneCoverage, modelId: "fal-ai/flux-pro/kontext", workspaceId: "w"), [.fal]),
            (.voices(title: "Generera voice-over?", detail: "", characters: 100), [.elevenlabs]),
            (.sceneOrder(day: 1, sceneCount: 3), [.openrouter, .openai]),
            (.rewrite(characters: 10, instructionCharacters: 10, workspaceId: "w"), [.openrouter, .openai]),
            (.copilotMessage(characters: 10, historyCharacters: 0, workspaceId: "w"), [.openrouter, .openai]),
            (.scriptChatMessage(characters: 10, historyCharacters: 0, workspaceId: "w"), [.openrouter, .openai]),
            (.rewriteChatMessage(characters: 10, scriptCharacters: 10, historyCharacters: 0, workspaceId: "w"), [.openrouter, .openai]),
            (.analysis(title: "Analysera?", detail: "", characters: 10, workspaceId: "w"), [.openrouter, .openai]),
            (PaidAction(.analysis, title: "Skanna?", detail: "", price: .fixed(.unknown)), [.openrouter, .openai]),
            (.imageAnalysis(title: "Analysera bilden?", detail: "", pictures: .selected, workspaceId: "w"), [.openrouter]),
        ]
    }

    @Test func everyPaidActionSaysWhichKeyItNeedsWhenThereIsNone() {
        let empty = gate([])
        for (action, providers) in actions {
            let missing = empty.missing(for: action.needs)
            #expect(missing?.providers == providers, "\(action.title)")
        }
        // No key of the user's: nothing to ask for.
        #expect(empty.missing(for: PaidAction.siblingOperation(.glimmer, operations: ["generate_layer"]).needs) == nil)
        #expect(empty.missing(for: PaidAction.imageAnalysis(title: "Ladda upp bilden?", detail: "", pictures: .attachment, workspaceId: "w", needs: .none).needs) == nil)
        // A quick action on a model whose provider is not known is never stopped here.
        #expect(empty.missing(for: PaidAction.quickAction(.sceneCoverage, modelId: "some-studio/own-model", workspaceId: "w").needs) == nil)
    }

    // MARK: Against a server: what the server reports for the workspace

    /// The live pass: a server where no provider has a key offered "Kör (pris okänt)" for
    /// upscaling, a quick action and the Copilot, because nothing was judged against a server.
    @Test func againstAServerThatReportsNoKeyEveryPaidActionOfAReportableProviderSaysSo() {
        let server = gate(nil)
        server.recordServerReport(workspaceId: "w", providers: [], canManageKeys: true)
        #expect(!server.isLocal)
        let upscale = PaidAction.upscale(scale: 2, workspaceId: "w")
        let quick = PaidAction.quickAction(.sceneCoverage, modelId: nil, workspaceId: "w")
        let copilot = PaidAction.copilotMessage(characters: 10, historyCharacters: 0, workspaceId: "w")
        func missing(_ action: PaidAction, in gate: ProviderKeyGate) -> MissingProviderKey? {
            gate.missing(for: action.needs, workspaceId: action.workspaceId)
        }
        #expect(missing(upscale, in: server)?.providers == [.fal])
        #expect(missing(quick, in: server)?.providers == [.fal])
        #expect(missing(copilot, in: server)?.providers == [.openrouter, .openai])
        // Who can do something about it.
        #expect(missing(upscale, in: server)?.place == .workspace(canManage: true))
        #expect(missing(copilot, in: server)?.place == .workspace(canManage: true), "text runs on the workspace's key too (rule 3 since 2026-11-17)")
        // Every other action of a provider the report speaks for.
        for (action, providers) in actions where Set(providers).isSubset(of: ProviderKeyGate.reportable) {
            // An action that names no workspace cannot be looked up: unknown, as before.
            #expect(missing(action, in: server)?.providers == (action.workspaceId == nil ? nil : providers), "\(action.title)")
        }
        // ElevenLabs is not a provider the report lists: unknown, so as before (the server answers).
        #expect(missing(.voices(title: "Generera voice-over?", detail: "", characters: 100), in: server) == nil)
        // No key of the user's, or a model of an unknown provider: never stopped.
        #expect(missing(.quickAction(.sceneCoverage, modelId: "some-studio/own-model", workspaceId: "w"), in: server) == nil)
    }

    @Test func aKeyTheServerCountsForTheWorkspaceLetsTheActionThrough() {
        let server = gate(nil)
        // The workspace's own key or the server's: the report does not say which, and need not.
        server.recordServerReport(workspaceId: "w", providers: [.fal], canManageKeys: false)
        #expect(server.missing(for: PaidAction.upscale(scale: 2, workspaceId: "w").needs, workspaceId: "w") == nil)
        #expect(server.missing(for: .text, workspaceId: "w")?.providers == [.openrouter, .openai])
        // One of several is enough.
        server.recordServerReport(workspaceId: "w", providers: [.fal, .openai])
        #expect(server.missing(for: .text, workspaceId: "w") == nil)
        // Gemini pictures run through OpenRouter (Google's key is the Gemini API's, for text since 2026-11-17).
        server.recordServerReport(workspaceId: "w", providers: [])
        #expect(server.missing(for: .model("gemini-2.0-flash", catalogProvider: "google"), workspaceId: "w")?.providers == [.openrouter])
    }

    @Test(.swedish) func eachRoleIsToldWhatItCanDo() {
        let server = gate(nil)
        let need = PaidAction.upscale(scale: 2, workspaceId: "w").needs
        // An owner or administrator of the workspace: where to add the key, and the prompt bar's button.
        server.recordServerReport(workspaceId: "w", providers: [], canManageKeys: true)
        let manager = server.missing(for: need, workspaceId: "w")
        #expect(manager?.message == "Det här behöver en nyckel från fal.ai.")
        #expect(manager?.detail == "Varken arbetsytan eller servern har en nyckel från fal.ai. Lägg till den under Inställningar för arbetsytan → API-nycklar. Inget har skickats och inget har kostat något.")
        #expect(manager?.actionTitle == "Lägg till API-nyckel…")
        // An editor: ask the owner; there is nothing for them to open.
        server.recordServerReport(workspaceId: "w", providers: [], canManageKeys: false)
        let editor = server.missing(for: need, workspaceId: "w")
        #expect(editor?.message == "Det här behöver en nyckel från fal.ai.")
        #expect(editor?.detail == "Varken arbetsytan eller servern har en nyckel från fal.ai. Be arbetsytans ägare lägga till en nyckel under Inställningar för arbetsytan → API-nycklar. Inget har skickats och inget har kostat något.")
        #expect(editor?.actionTitle == nil)
        // Text: the workspace's key or the server's, as for everything else (the line said a key
        // in the workspace's settings was not used, pass 7), and that a text model at another
        // service is the other way out.
        server.recordServerReport(workspaceId: "w", providers: [], canManageKeys: true)
        let ownerText = server.missing(for: .text, workspaceId: "w")
        #expect(ownerText?.message == "Det här behöver en nyckel från OpenRouter eller OpenAI.")
        #expect(ownerText?.detail == "Arbetsytan har ingen textmodell vald hos en annan tjänst, så texten går till OpenRouter eller OpenAI, och varken arbetsytan eller servern har en nyckel därifrån. Lägg till en under Inställningar för arbetsytan → API-nycklar, eller välj en textmodell hos en tjänst som har en nyckel under Allmänt → Standardmodeller. Inget har skickats och inget har kostat något.")
        #expect(ownerText?.actionTitle == "Lägg till API-nyckel…")
        server.recordServerReport(workspaceId: "w", providers: [], canManageKeys: false)
        let editorText = server.missing(for: .text, workspaceId: "w")
        #expect(editorText?.detail.hasPrefix("Arbetsytan har ingen textmodell vald hos en annan tjänst") == true && editorText?.detail.contains("Be arbetsytans ägare") == true)
        #expect(editorText?.actionTitle == nil)
        #expect(!(ownerText?.detail ?? "").contains("serverns egen nyckel") && !(editorText?.detail ?? "").contains("används inte"))
        // A text model chosen at OpenRouter: that key, with the words for any other key.
        let chosen = server.missing(for: .text(model: "openrouter:anthropic/claude-sonnet-4"), workspaceId: "w")
        #expect(chosen?.providers == [.openrouter] && chosen?.defaultText == false)
        // The role is kept when only the providers are reported again (the check before a paid action).
        server.recordServerReport(workspaceId: "w", providers: [], canManageKeys: true)
        server.recordServerReport(workspaceId: "w", providers: [])
        #expect(server.missing(for: need, workspaceId: "w")?.place == .workspace(canManage: true))
        // A dialog for one place is not the dialog for another.
        #expect(manager?.id != editor?.id)
    }

    @Test func whenTheServerDidNotSayNothingIsJudgedAsBefore() {
        let server = gate(nil)
        let need = PaidAction.upscale(scale: 2, workspaceId: "w").needs
        // Never reported (an older server, a failed request): unknown.
        #expect(server.missing(for: need, workspaceId: "w") == nil)
        // Reported for another workspace only.
        server.recordServerReport(workspaceId: "other", providers: [], canManageKeys: true)
        #expect(server.missing(for: need, workspaceId: "w") == nil)
        #expect(server.missing(for: need, workspaceId: nil) == nil)
        // A server that stops saying is unknown again, not "none".
        server.recordServerReport(workspaceId: "w", providers: [])
        #expect(server.missing(for: need, workspaceId: "w") != nil)
        server.recordServerReport(workspaceId: "w", providers: nil)
        #expect(server.missing(for: need, workspaceId: "w") == nil)
        // The check on this Mac alone still judges nothing against a server.
        #expect(server.missing(for: need) == nil)
    }

    @Test(.swedish) func inLocalModeTheKeysOnThisMacDecideAndAServersReportIsForgotten() {
        let local = gate(nil)
        local.recordServerReport(workspaceId: "w", providers: [.fal], canManageKeys: true)
        local.update(stored: [])
        #expect(local.serverReports.isEmpty)
        let need = PaidAction.upscale(scale: 2, workspaceId: "w").needs
        let missing = local.missing(for: need, workspaceId: "w")
        #expect(missing?.providers == [.fal] && missing?.place == .thisMac)
        #expect(missing?.actionTitle == "Lägg in nyckeln…")
        #expect(missing?.detail.hasPrefix("Lägg in din egen nyckel under Inställningar › Arbetssätt › AI-nycklar.") == true)
        // Text on this Mac runs on the user's own key: the place is this Mac, never "the server".
        #expect(local.missing(for: .text, workspaceId: "w")?.place == .thisMac)
        local.update(stored: [.fal])
        #expect(local.missing(for: need, workspaceId: "w") == nil)
    }

    @Test func theCatalogueSaysWhichProvidersHaveAKeyOrNothing() throws {
        let decode = { (json: String) in try APIClient.decoder.decode(ModelCatalog.self, from: Data(json.utf8)) }
        // An older server: no word about providers.
        #expect(try decode(#"{"models":[],"videoModels":[]}"#).providersWithKey == nil)
        // No key at all.
        #expect(try decode(#"{"models":[],"videoModels":[],"providers":[],"videoProviders":[]}"#).providersWithKey == [])
        // The server's names for its providers, the video ones and a custom model included.
        let some = try decode(#"{"models":[],"videoModels":[],"providers":["fal","openrouter","custom"],"videoProviders":["fal-video","sora"]}"#)
        #expect(some.providersWithKey == [.fal, .openrouter, .openai])
        // Since 2026-11-17 fal's video provider is "fal" like its image provider.
        #expect(try decode(#"{"models":[],"videoModels":[],"providers":[],"videoProviders":["fal"]}"#).providersWithKey == [.fal])
    }

    /// The dialog and the check are in the app target: the source is read for the wiring.
    @Test @concurrent nonisolated func thePaidDialogAsksTheGateWithTheWorkspaceAndTheSheetHasNoButtonForWhoCannotAdd() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dialog = try String(contentsOf: root.appendingPathComponent("App/Sources/Support/PaidActionConfirmation.swift"), encoding: .utf8)
        #expect(dialog.contains("let needs = action.needs(book: book)") && dialog.contains("keys.missing(for: needs, workspaceId: workspaceId)"))
        #expect(dialog.contains("await refreshServerReport(workspaceId)"))
        #expect(dialog.contains("missing.actionTitle") && dialog.contains(#"Button(L("common.ok"), action: close)"#))
        let prompt = try String(contentsOf: root.appendingPathComponent("App/Sources/Generation/PromptBarModel.swift"), encoding: .utf8)
        #expect(prompt.contains("recordServerReport(workspaceId: workspaceId, providers: c.providersWithKey, canManageKeys: canManage)"))
    }

    @Test func everyKindHasAnAnswerAboutItsKey() {
        // Kinds whose provider depends on the model say it per action; the rest always need the same.
        let perAction: Set<PaidActionKind> = [.generation, .quickAction]
        // The listening: the server asks only once it has checked its key (or, on this Mac, the user's).
        let needsNone: Set<PaidActionKind> = [.siblingOperation, .audioAnalysis]
        for kind in PaidActionKind.allCases where !perAction.contains(kind) && !needsNone.contains(kind) {
            #expect(kind.defaultNeed != .none, "\(kind) has a provider")
        }
        for kind in perAction.union(needsNone) { #expect(kind.defaultNeed == .none, "\(kind)") }
    }

    @Test func withTheKeyNothingIsInTheWay() {
        let all = gate(Set(LocalAIKeys.Provider.allCases))
        for (action, _) in actions { #expect(all.missing(for: action.needs) == nil, "\(action.title)") }
        // One of several is enough: text runs on OpenAI when that is the only key.
        #expect(gate([.openAI]).missing(for: .text) == nil)
        #expect(gate([.openRouter]).missing(for: .text) == nil)
        #expect(gate([.fal]).missing(for: .text)?.providers == [.openrouter, .openai])
        // Each provider's own key, and no other, opens its features.
        #expect(gate([.openRouter, .openAI, .elevenLabs]).missing(for: .provider(.fal))?.provider == .fal)
        #expect(gate([.fal]).missing(for: .provider(.fal)) == nil)
        #expect(gate([.fal]).missing(for: .provider(.elevenlabs))?.provider == .elevenlabs)
    }

    @Test func againstAServerNothingIsJudgedByTheApp() {
        let server = gate(nil)
        #expect(!server.isLocal)
        for (action, _) in actions { #expect(server.missing(for: action.needs) == nil, "\(action.title)") }
        #expect(server.workspaceShapedKeys == nil)
        #expect(server.statusJSON == .null)
    }

    @Test(.swedish) func theWordsNameTheProviderAndThePlace() {
        let fal = MissingProviderKey([.fal])
        #expect(fal.message == "Det här behöver en nyckel från fal.ai.")
        #expect(MissingProviderKey.buttonTitle == "Lägg in nyckeln…")
        #expect(fal.detail.contains("Inställningar › Arbetssätt › AI-nycklar"))
        #expect(fal.detail.contains("nyckelringen") && fal.detail.contains("Inget har skickats"))
        #expect(MissingProviderKey([.openrouter, .openai]).message == "Det här behöver en nyckel från OpenRouter eller OpenAI.")
        #expect(MissingProviderKey.message([.openrouter, .fal, .openai], subject: "Bilder")
                == "Bilder behöver en nyckel från OpenRouter, fal.ai eller OpenAI.")
    }

    @Test func theModelSaysWhichKey() {
        #expect(ProviderKeyNeed.model("fal-ai/flux/dev") == .provider(.fal))
        #expect(ProviderKeyNeed.model("gpt-image-1") == .provider(.openai))
        // Sora and Replicate were removed: their ids are left to the server, which knows no such model.
        #expect(ProviderKeyNeed.model("sora-2") == .none)
        #expect(ProviderKeyNeed.model("x", catalogProvider: "replicate") == .none)
        #expect(ProviderKeyNeed.model("x", catalogProvider: "fal-api") == .provider(.fal), "a price list's name is its provider's")
        #expect(ProviderKeyNeed.model("google/gemini-2.5-flash-image", catalogProvider: "google") == .provider(.openrouter), "Gemini pictures run through OpenRouter")
        #expect(ProviderKeyNeed.model("custom/1", catalogProvider: "custom") == .none)
        #expect(ProviderKeyNeed.model(nil) == .none)
        // A Gemini model without a key asks for OpenRouter's, the one that can be added here.
        #expect(gate([]).missing(for: .model("g", catalogProvider: "google"))?.providers == [.openrouter])
    }

    @Test(.swedish) func thePromptBarAsksForTheKeyOfTheModelOrOfTheKind() throws {
        let none = gate([])
        let video = GenerationAvailability.localMissingKey(video: true, modelId: nil, modelProvider: nil, hasModels: false, gate: none)
        #expect(video?.providers == [.fal], "fal's video only: Sora was removed")
        let videoMissing = try #require(video)
        #expect(GenerationAvailability.localMessage(videoMissing, video: true, hasModel: false) == "Video behöver en nyckel från fal.ai.")
        let image = GenerationAvailability.localMissingKey(video: false, modelId: nil, modelProvider: nil, hasModels: false, gate: none)
        let imageMissing = try #require(image)
        #expect(GenerationAvailability.localMessage(imageMissing, video: false, hasModel: false) == "Bilder behöver en nyckel från OpenRouter eller fal.ai.")

        // A model is chosen (the workspace enabled it) and its provider has no key.
        let onlyRouter = gate([.openRouter])
        let chosen = GenerationAvailability.localMissingKey(video: false, modelId: "fal-ai/flux/dev", modelProvider: "fal", hasModels: true, gate: onlyRouter)
        #expect(chosen?.providers == [.fal])
        let chosenMissing = try #require(chosen)
        #expect(GenerationAvailability.localMessage(chosenMissing, video: false, hasModel: true)
                == "Det här behöver en nyckel från fal.ai. Välj en annan modell, eller lägg in nyckeln.")
        #expect(GenerationAvailability.localMissingKey(video: false, modelId: "google/gemini", modelProvider: "openrouter", hasModels: true, gate: onlyRouter) == nil)
        // No video model on offer although there is a fal key: not a key problem.
        #expect(GenerationAvailability.localMissingKey(video: true, modelId: nil, modelProvider: nil, hasModels: false, gate: gate([.fal])) == nil)
        // A custom model needs no key of these.
        #expect(GenerationAvailability.localMissingKey(video: false, modelId: "custom/7", modelProvider: "custom", hasModels: true, gate: none) == nil)
        // Not local: the workspace's keys decide, as before.
        #expect(GenerationAvailability.localMissingKey(video: true, modelId: nil, modelProvider: nil, hasModels: false, gate: gate(nil)) == nil)

        // The same rule as before judges the local keys: the settings' shape, names only.
        let shaped = onlyRouter.workspaceShapedKeys
        #expect(GenerationAvailability.evaluate(modelProvider: "openrouter", hasModels: true, apiKeys: shaped) == .ready)
        #expect(GenerationAvailability.evaluate(modelProvider: "google", hasModels: true, apiKeys: shaped) == .ready)
        #expect(GenerationAvailability.evaluate(modelProvider: "fal", hasModels: true, apiKeys: shaped) == .missingKey(.fal))
        #expect(shaped?.values.compactMap { $0 }.allSatisfy { $0 == "•" } == true, "no key is in it")
    }

    @Test func theStatusForAgentsIsNamesAndBooleans() {
        let status = gate([.openRouter, .fal, .hedra]).statusJSON
        // Every provider a key can be added for on this Mac: the ten rows of the settings, the text
        // services and Hedra included.
        #expect(status == .object(["openrouter": .bool(true), "fal": .bool(true), "openai": .bool(false), "elevenlabs": .bool(false),
                                   "anthropic": .bool(false), "xai": .bool(false), "google_ai": .bool(false), "berget": .bool(false),
                                   "grunden": .bool(false), "hedra": .bool(true)]))
        guard case .object(let local) = status else { Issue.record("not an object"); return }
        #expect(Set(local.keys) == Set(LocalAIKeys.Provider.allCases.map(\.apiProvider.rawValue)), "no row is left out")
        // Against a server: the workspace's keys as its settings report them, masked keys never passed on.
        let workspace = ProviderKeyGate.statusJSON(workspaceKeys: ["fal": "fal-…1234", "openai": nil, "openrouter": "", "anthropic": "sk-ant-…12"])
        // No ElevenLabs against a server (it is offered only in local mode), even with a stored key.
        #expect(workspace == .object(["fal": .bool(true), "openai": .bool(false), "openrouter": .bool(false), "google_ai": .bool(false),
                                      "anthropic": .bool(true), "xai": .bool(false), "berget": .bool(false), "grunden": .bool(false),
                                      "hedra": .bool(false)]))
        #expect(ProviderKeyGate.statusJSON(workspaceKeys: ["elevenlabs": "sk_…9876"])["elevenlabs"] == nil)
        #expect(ProviderKeyGate.statusJSON(workspaceKeys: nil) == .null)
    }

    /// F14: the guide's example of status.get is in server mode, and had `"elevenlabs":false`.
    @Test func theStatusExampleNamesTheProvidersOfItsMode() throws {
        let status = try #require(AgentOperations.all.first { $0.name == "status.get" })
        let example = try JSONDecoder().decode(JSONValue.self, from: Data(status.example.response.utf8))
        let mode: String? = example["mode"]?.stringValue
        #expect(mode == "server")
        guard case .object(let shown)? = example["providerKeys"],
              case .object(let server) = ProviderKeyGate.statusJSON(workspaceKeys: [:]) else { Issue.record("not objects"); return }
        let shownNames = Set(shown.keys), serverNames = Set(server.keys)
        #expect(shownNames == serverNames, "the example names what a server-mode answer names")
        #expect(!shownNames.contains("elevenlabs"))
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", build: .release)
        #expect(!guide.contains(#""elevenlabs" : false"#) && !guide.contains(#""elevenlabs":false"#))
    }

    @Test func anAgentIsTold422MissingKeyWithTheProvider() throws {
        let error = AgentAPIError.missingKey(MissingProviderKey([.fal]), operation: "generate.queue")
        #expect(error.status == 422 && error.code == .unprocessable && error.reason == "missing_key")
        guard case .object(let body) = error.json, case .object(let inner)? = body["error"] else { Issue.record("not an object"); return }
        #expect(inner["code"] == .string("unprocessable") && inner["reason"] == .string("missing_key"))
        #expect(body["provider"] == .string("fal"))
        #expect(body["providers"] == .array([.string("fal")]))
        #expect(error.message.contains("fal.ai") && error.message.contains("Nothing was sent"))
        let either = AgentAPIError.missingKey(MissingProviderKey([.fal, .openai]), operation: "generate.queue")
        #expect(either.message.contains("fal.ai or OpenAI"))
        #expect(either.extra["providers"] == .array([.string("fal"), .string("openai")]))
    }

    @Test(.swedish) func theServersTypedAnswerBecomesTheSameWordsWithThePlaceOfTheMode() {
        let body = Data(#"{"error":"Fal.ai API key not configured","code":"missing_key","provider":"fal"}"#.utf8)
        #expect(APIClient.errorMessage(body, status: 400, isLocal: true)
                == "Det här behöver en nyckel från fal.ai. Lägg in den under Inställningar › Arbetssätt › AI-nycklar.")
        #expect(APIClient.errorMessage(body, status: 400, isLocal: false)
                == "Det här behöver en nyckel från fal.ai. Lägg in den under Inställningar för arbetsytan → API-nycklar.")
        let google = Data(#"{"error":"Google AI API key not configured","code":"missing_key","provider":"google"}"#.utf8)
        #expect(APIClient.errorMessage(google, status: 400, isLocal: false).hasPrefix("Det här behöver en nyckel från Google (Gemini)."))
        let unnamed = Data(#"{"error":"x","code":"missing_key"}"#.utf8)
        #expect(APIClient.errorMessage(unnamed, status: 400, isLocal: true).hasPrefix("Det här behöver en API-nyckel."))
        // Any other error is passed on as before.
        #expect(APIClient.errorMessage(Data(#"{"error":"Not found"}"#.utf8), status: 404) == "Not found")
    }

    /// The server refuses a media reference that is not one of its own uploads (2026-11-16):
    /// the user is told in Flimmer's words, and that nothing was sent.
    @Test(.swedish) func aRefusedMediaReferenceIsSaidInFlimmersWords() {
        let body = Data(#"{"error":"videoUrl: the address is not this server's own. A media reference must be one of this server's own uploads (/uploads/…); nothing is fetched from an address a client gives.","code":"media_reference_refused","field":"videoUrl","reason":"other_host"}"#.utf8)
        for local in [true, false] {
            #expect(APIClient.errorMessage(body, status: 400, isLocal: local) == MediaReferenceText.refused)
        }
        #expect(MediaReferenceText.refused.contains("Inget har skickats"))
    }

    /// The server refuses a file whose content is not a format it opens (2026-11-16): the user
    /// is told what the file is and what to do, in Flimmer's words, for a server and for this Mac.
    @Test(.swedish) func aRefusedMediaFormatIsSaidWithTheFormatAndWhatToDo() {
        func answer(_ format: String, local: Bool = false) -> String {
            APIClient.errorMessage(Data(#"{"error":"\"x.au\" is Sun AU sound, which this server does not open.","code":"media_format_refused","format":"\#(format)"}"#.utf8), status: 415, isLocal: local)
        }
        #expect(answer("au") == "Filen är i formatet ”au”, som servern inte öppnar. Gör om den till MP4 eller MOV (film) eller till WAV, MP3, M4A eller FLAC (ljud) och lägg till den igen.")
        #expect(answer("au", local: true).contains("som Flimmer på den här Macen inte öppnar"))
        #expect(answer("concat").contains("en lista eller ett skript som pekar på andra filer"))
        #expect(answer("unknown") == "Filen kunde inte läsas som film, ljud eller bild av servern. Gör om den till MP4 eller MOV (film) eller till WAV, MP3, M4A eller FLAC (ljud) och lägg till den igen.")
        #expect(answer("unknown", local: true).contains("Ansluten till en server läser Flimmer fler format"))
        // Without the field (it should not happen): the same as unknown, never the raw English.
        let bare = APIClient.errorMessage(Data(#"{"error":"x","code":"media_format_refused"}"#.utf8), status: 415)
        #expect(bare.hasPrefix("Filen kunde inte läsas som film, ljud eller bild av servern."))
        #expect(UploadError.unsupportedSound("röst.wma").errorDescription == "röst.wma kan inte läggas till som ljud (tillåtet: MP3, WAV, M4A, AAC, OGG, FLAC, AIFF). Gör om filen till något av dem och lägg till den igen.")
    }

    @Test func theGateFollowsTheSettings() {
        let gate = gate([])
        #expect(gate.missing(for: .provider(.fal)) != nil)
        gate.update(stored: [.fal])
        #expect(gate.missing(for: .provider(.fal)) == nil && gate.hasKey(.fal))
        gate.update(stored: nil)
        #expect(!gate.isLocal && !gate.hasKey(.fal))
    }

    @Test(.swedish) func thePlaceOfTheKeysFollowsTheMode() {
        let before = KeyPlace.isLocal
        defer { KeyPlace.isLocal = before }
        KeyPlace.isLocal = true
        #expect(KeyPlace.text == "Inställningar › Arbetssätt › AI-nycklar")
        KeyPlace.isLocal = false
        #expect(KeyPlace.text == "Inställningar för arbetsytan → API-nycklar")
    }
}
