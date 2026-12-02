import Foundation
import Testing
@testable import SparkKit

/// The register's services as the app shows them at the key fields (`ServiceRegistry`), held
/// against the server's register (`server/src/lib/model-registry.json`, from the checkout
/// `Tools/check.sh` uses: `VP`, `../videoproducer` or `~/Projekt/videoproducer`); the line for a
/// service that has never answered a real call; the terms; the cloned voices; and that no
/// price is written in the app's code and the "hidden until tried" list does not come back.
@Suite struct ServiceRegistryTests {
    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// The server's register, or nil when there is no checkout with one.
    private static func serverRegister() throws -> [String: Any]? {
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          repo.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        guard let checkout = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("server/package.json").path) }),
              let data = try? Data(contentsOf: checkout.appendingPathComponent("server/src/lib/model-registry.json")) else { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: The same list as the server's

    @Test func theServicesAreTheServersRegister() throws {
        guard let register = try Self.serverRegister() else { return }
        let services = try #require(register["services"] as? [[String: Any]])
        // A local model server (Ollama) is in the register and shown nowhere until a model has
        // passed the evaluation (the series' provider rules): not one of the key fields.
        let shown = services.filter { ($0["local"] as? Bool) != true }
        #expect(services.contains { $0["id"] as? String == "ollama" && ($0["evaluatedModels"] as? [String]) == [] }, "Ollama: built, no model evaluated yet")
        let server: [String: (uses: [String], tried: Bool, links: [String])] = Dictionary(uniqueKeysWithValues: shown.map { service in
            let uses = (service["uses"] as? [[String: Any]] ?? []).map { use in
                "\(use["kind"] as? String ?? "?") \(use["key"] as? String ?? "?") \(use["tried"] as? Bool ?? false)"
            }
            let links = ((service["terms"] as? [String: Any])?["links"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
            return (service["id"] as? String ?? "?", (uses, service["tried"] as? Bool ?? false, links))
        })
        #expect(Set(server.keys) == Set(ServiceRegistry.services.map(\.registerId)), "the same services")
        for service in ServiceRegistry.services {
            let theirs = try #require(server[service.registerId])
            let ours = service.uses.map { "\($0.kind.rawValue) \($0.workspaceKey ? "workspace" : "server") \($0.tried)" }
            #expect(ours == theirs.uses, "\(service.provider.rawValue): uses")
            #expect(service.tried == theirs.tried, "\(service.provider.rawValue): tried")
            #expect(service.termsLinks.map(\.absoluteString) == theirs.links, "\(service.provider.rawValue): terms")
        }
        // A fixed price only with the provider's page as its source, the day it was read and the
        // price word for word (the series' shared rules; the register's form since 2026-11-19:
        // {amount, currency, per, rule, source: {url, date, quote}}); every other model's price is
        // null, with why (`priceUnknown`). How the app works them out: `RegisterPriceTests`.
        let models = try #require(register["models"] as? [[String: Any]])
        for model in models {
            guard let price = model["price"] as? [String: Any] else {
                #expect(model["price"] is NSNull && model["priceUnknown"] is [String: Any], "\(model["id"] ?? "")")
                continue
            }
            let source = price["source"] as? [String: Any]
            #expect((source?["url"] as? String)?.hasPrefix("https://") == true && (source?["date"] as? String)?.count == 10
                    && ((source?["quote"] as? String)?.isEmpty == false) && ((price["rule"] as? String)?.isEmpty == false),
                    "\(model["id"] ?? ""): a fixed price needs its page, its day, the price word for word and the rule")
        }
        // The lip-sync models the app offers are the register's.
        #expect(Set(LipsyncModels.all) == Set(models.filter { $0["kind"] as? String == "lipsync" }.compactMap { $0["id"] as? String }))
    }

    // MARK: What the key fields show

    @Test func theWorkspacesKeyTabShowsTheBuiltServicesAWorkspaceKeyIsUsedFor() {
        // Every service, since a workspace's key is used for text too (2026-11-17); not Replicate (removed).
        // Not ElevenLabs: only in local mode, with the user's own key (the series' provider rules, 2026-11-17).
        #expect(ServiceRegistry.workspaceProviders == [.openrouter, .fal, .openai, .anthropic, .xai, .googleAI, .berget, .grunden, .hedra])
        #expect(ServiceRegistry.localOnlyProviders == [.elevenlabs])
        #expect(!APIProvider.allCases.map(\.rawValue).contains("replicate"))
        #expect(Set(LocalAIKeys.Provider.allCases.map(\.apiProvider)) == Set(ServiceRegistry.services.map(\.provider)),
                "this Mac's keys are every service of the register")
    }

    @Test(.swedish) func aServiceThatHasNeverAnsweredARealCallSaysSoUnderItsKeyField() {
        let line = "Byggd efter dokumentationen, inte provad med ett riktigt anrop."
        #expect(ServiceRegistry.untriedNote(.elevenlabs, workspace: true) == line)
        #expect(ServiceRegistry.untriedNote(.openai, workspace: false) == line)
        // A service tried for some uses says which have not been.
        // The uses are the subject, and the words agree with them (it said "Byggt … provat").
        #expect(ServiceRegistry.untriedNote(.fal, workspace: true)
                == "Bild, uppskalning och läppsynk är byggda efter dokumentationen och inte provade med ett riktigt anrop.")
        #expect(ServiceRegistry.untriedNote(.openrouter, workspace: true) == nil, "its pictures (2026-11-13) and the Copilot (2026-11-13) have answered real calls")
        #expect(ServiceRegistry.untriedNote(.openrouter, workspace: false) == nil)
        for provider in [APIProvider.anthropic, .xai, .googleAI, .berget, .grunden, .openai, .hedra] {
            #expect(ServiceRegistry.untriedNote(provider, workspace: true) == line, "\(provider.rawValue)")
        }
    }

    @Test(.swedish) func hedrasTermsAreShownWhereItsKeyIsEntered() throws {
        // the series' provider rules: only material of yourself, and Hedra gets a license to the result.
        let note = try #require(APIProvider.hedra.termsNote)
        #expect(note.text.contains("av dig själv") && note.text.contains("licens"))
        #expect(note.links.map(\.url.absoluteString) == ["https://www.hedra.com/terms", "https://www.hedra.com/acceptable-use"])
        #expect(LocalAIKeys.Provider.hedra.apiProvider.termsNote == note)
        #expect(LocalAIKeys.Provider.hedra.environmentNames == ["HEDRA_API_KEY"])
        #expect(LocalAIKeys.clearedVariables.contains("HEDRA_API_KEY"))
        #expect(ProviderName.keyProvider(for: "hedra") == .hedra)
    }

    /// The new models' fixed parameters come from the server's answer (`GET /api/ai/models`).
    @Test func theNewModelFieldsAreRead() throws {
        let json = #"""
        {"models":[{"id":"fal-ai/flux/schnell","name":"FLUX Schnell","provider":"fal","referenceImages":0,"dimensions":[]},
                   {"id":"gpt-image-2.6-flare","name":"GPT Image 2.6 Flare","provider":"openai","referenceImages":8,"dimensions":[]},
                   {"id":"custom/x","name":"Own","provider":"custom","dimensions":[]}],
         "videoModels":[{"id":"gemini-omni-1.2-flash","name":"Gemini Omni Flash","provider":"google","maxDuration":15,"minDuration":3,"supportsImageToVideo":true,"dimensions":[]},
                        {"id":"fal-ai/ovi/image-to-video","name":"Ovi","provider":"fal","maxDuration":6,"imageRequired":true,"fixedDuration":true,"supportsImageToVideo":true,"dimensions":[]},
                        {"id":"fal-ai/kling-video/v2/master/image-to-video","name":"Kling","provider":"fal","maxDuration":10,"durations":[5,10],"imageRequired":true,"dimensions":[]},
                        {"id":"fal-ai/wan-25-preview/text-to-video","name":"Wan","provider":"fal","maxDuration":10,"supportsImageToVideo":false,"dimensions":[]}],
         "voiceModels":[{"id":"eleven_multilingual_v2","name":"Eleven Multilingual v2","provider":"elevenlabs","tried":false,"price":null},
                        {"id":"eleven_v4","name":"Eleven v4","provider":"elevenlabs","tried":false,"price":null}],
         "portraitModels":[{"id":"hedra-character-3","name":"Hedra Character 3","provider":"hedra","tried":false,"price":null,"maxDuration":600}]}
        """#
        let catalog = try APIClient.decoder.decode(ModelCatalog.self, from: Data(json.utf8))
        #expect(catalog.models.map(\.takesReferences) == [false, true, true], "a model the register does not have: nothing is known, nothing is withheld")
        let omni = catalog.videoModels[0], ovi = catalog.videoModels[1], kling = catalog.videoModels[2], wan = catalog.videoModels[3]
        #expect(omni.length(for: 1) == 3 && omni.length(for: 20) == 15)
        #expect(omni.offeredLengths == Array(3...15).map(Double.init))
        #expect(ovi.offeredLengths.isEmpty && ovi.imageRequired == true)
        #expect(kling.offeredLengths == [5, 10] && kling.length(for: 7) == 5)
        #expect(!wan.takesStartPicture && omni.takesStartPicture)
        #expect(VoiceModels.offered(catalog)?.map(\.id) == ["eleven_multilingual_v2", "eleven_v4"])
        #expect(VoiceModels.name("eleven_v4", in: catalog) == "Eleven v4")
        #expect(VoiceModels.offered(ModelCatalog()) == nil, "an older server offers no choice")
        #expect(catalog.portraitModels?.first?.id == "hedra-character-3")
    }

    @Test(.english) func theLineInEnglish() {
        #expect(ServiceRegistry.untriedNote(.elevenlabs, workspace: true) == "Built from the documentation, not tried with a real call.")
        #expect(ServiceRegistry.untriedNote(.fal, workspace: true) == "Image, upscaling, and lip sync are built from the documentation and not tried with a real call.")
        #expect(L("provider.untriedUses.one", "Upscaling") == "Upscaling is built from the documentation and not tried with a real call.")
    }

    /// One use alone agrees with its own number: "Uppskalning är byggd", "Röster är byggda".
    @Test(.swedish) func oneUseAloneAgreesWithItsOwnNumber() {
        #expect(L("provider.untriedUses.one", "Uppskalning") == "Uppskalning är byggd efter dokumentationen och inte provad med ett riktigt anrop.")
        #expect(L("provider.untriedUses.plural", "Röster") == "Röster är byggda efter dokumentationen och inte provade med ett riktigt anrop.")
        #expect(ServiceUse.voice.isPlural && ServiceUse.portrait.isPlural)
        #expect(!ServiceUse.image.isPlural && !ServiceUse.upscale.isPlural && !ServiceUse.lipsync.isPlural && !ServiceUse.video.isPlural && !ServiceUse.text.isPlural)
        // The line for a whole service is about the service ("tjänsten": byggd, provad).
        #expect(ServiceRegistry.untriedLine == "Byggd efter dokumentationen, inte provad med ett riktigt anrop.")
    }

    @Test(.swedish) func theTextServicesTermsAreShownWhereTheirKeysAreEntered() throws {
        let google = try #require(APIProvider.googleAI.termsNote)
        #expect(google.text.contains("18 år") && google.text.contains("igenkännbara personer") && google.text.contains("EES"))
        #expect(google.links.map(\.url.absoluteString) == ["https://ai.google.dev/gemini-api/terms"])
        #expect(try #require(APIProvider.berget.termsNote).text.contains("Stockholm"))
        #expect(try #require(APIProvider.grunden.termsNote).links.map(\.url.absoluteString) == ["https://grunden.ai/terms"])
        // Nothing read for these: nothing said (rule 8).
        for provider in [APIProvider.anthropic, .xai, .openai, .openrouter] { #expect(provider.termsNote == nil, "\(provider.rawValue)") }
    }

    @Test(.swedish) func elevenLabsTermsAreShownWhereItsKeyIsEntered() throws {
        let note = try #require(APIProvider.elevenlabs.termsNote)
        #expect(note.text.contains("följer din ElevenLabs-plan"))
        // Flimmer makes no music with ElevenLabs, so the note says nothing about music prompts.
        #expect(!note.text.localizedCaseInsensitiveContains("musik") && !note.text.contains("skivbolag"))
        let english = Localization.$override.withValue(.english) { APIProvider.elevenlabs.termsNote?.text ?? "" }
        #expect(english == "Your rights to what you generate follow your ElevenLabs plan.")
        #expect(note.links.map(\.url.absoluteString) == ["https://elevenlabs.io/terms-of-use"])
        #expect(note.accessibilityLabel.hasSuffix(note.text))
        #expect(LocalAIKeys.Provider.elevenLabs.apiProvider.termsNote == note)
    }

    /// The manual's table of the services ("The AI services" in `site/manual/07-ai-services-keys-and-costs.md`)
    /// says, for each service, whether it has been tried: the same as the register.
    @Test func theManualsTableSaysTheSameAsTheRegister() throws {
        let manual = Self.repo.appendingPathComponent("site/manual/07-ai-services-keys-and-costs.md")
        guard let text = try? String(contentsOf: manual, encoding: .utf8) else { return }   // no site checkout
        let rows = text.components(separatedBy: "\n").filter { $0.hasPrefix("| **") }
        for service in ServiceRegistry.services {
            let row = try #require(rows.first { $0.hasPrefix("| **\(service.provider.title)**") }, "\(service.provider.title) has a row")
            let cells = row.components(separatedBy: " | ")
            try #require(cells.count >= 5, "\(row)")
            let tried = cells[3]
            if !service.tried { #expect(tried == "**No**", "\(service.provider.title): never tried, the manual says \(tried)") }
            for use in service.uses where !use.tried {
                #expect(tried.contains("**no**") || tried == "**No**", "\(service.provider.title): \(use.kind) is untried")
            }
            if service.uses.contains(where: \.tried) { #expect(tried.contains("yes"), "\(service.provider.title): tried for something") }
            #expect(cells[4].hasPrefix(service.termsLinks.isEmpty ? "No" : "Yes"), "\(service.provider.title): terms")
        }
    }

    // MARK: Cloned voices

    @Test(.swedish) func theUsersOwnClonedVoicesAreListedAndMarked() throws {
        let json = #"""
        [{"voiceId":"premade-1","name":"Berättaren","category":"premade","cloned":false,"previewUrl":""},
         {"voiceId":"clone-1","name":"Min egen röst","category":"cloned","cloned":true,"previewUrl":""},
         {"voiceId":"clone-2","name":"Studioklonen","category":"professional","previewUrl":""},
         {"voiceId":"made-1","name":"Påhittad","category":"generated"}]
        """#
        let voices = try APIClient.decoder.decode([Voice].self, from: Data(json.utf8))
        #expect(voices.map(\.cloned) == [false, true, true, false], "the server's word, else the category (an older server)")
        #expect(voices.map(\.listTitle) == ["Berättaren", "Min egen röst (klonad röst)", "Studioklonen (klonad röst)", "Påhittad (generated)"])
        #expect(voices[1].spokenTitle == "Min egen röst, klonad röst")
    }

    // MARK: Guards over the code

    private static func sources(_ dir: String) -> [URL] { SourceCorpus.urls(under: dir) }

    /// The code without its comments: a number named in a comment is history, not a price.
    private static func code(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            guard let range = line.range(of: "//") else { return line }
            return String(line[..<range.lowerBound])
        }.joined(separator: "\n")
    }

    @Test func noPriceIsWrittenInTheAppsCode() throws {
        // The register is the server's; the app writes no price of its own. The Debug stand-in
        // catalogue (`DebugModelCatalog`, `-debugModelCatalog`, Debug builds only) is the one
        // exception: its models are made up, for seeing the paid dialog.
        let patterns = [#"\bcostPer(Image|Generation|Second)\s*:\s*\d"#, #"USDPer\w*\s*=\s*\d"#, #"\bprice\w*\s*[:=]\s*\d*\.\d+"#,
                        #"static let \w*(Price|Cost)\w*\s*=\s*\d"#]
        var offenders: [String] = []
        for dir in ["App/Sources", "Packages/SparkKit/Sources"] {
            for file in Self.sources(dir) where file.lastPathComponent != "DebugModelCatalog.swift" {
                let text = Self.code(try SourceCorpus.text(at: file))
                for pattern in patterns {
                    if let hit = text.range(of: pattern, options: .regularExpression) { offenders.append("\(file.lastPathComponent): \(text[hit])") }
                }
            }
        }
        #expect(offenders == [])
    }

    @Test func theHiddenUntilTriedListDoesNotComeBack() throws {
        #expect(!FileManager.default.fileExists(atPath: Self.repo.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Support/HiddenUntilTried.swift").path))
        // (`Tools/lib/release-guard.zsh` names the switch on purpose: it refuses a binary that has it.)
        for dir in ["App/Sources", "Packages/SparkKit/Sources"] {
            for file in Self.sources(dir) {
                let text = Self.code(try SourceCorpus.text(at: file))
                for word in ["HiddenUntilTried", "enableHidden", "FLIMMER_ENABLE_HIDDEN", "hidden-until-tried"] {
                    #expect(!text.contains(word), "\(file.lastPathComponent) has \(word)")
                }
            }
        }
    }
}
