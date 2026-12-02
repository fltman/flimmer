import Foundation
import Testing
@testable import SparkKit

/// Text requests do not ask every time (the series' shared rules,
/// the exception for text requests, the owner's decision of 2026-11-25): the notice once per service, shown again
/// the first time pictures go, Visa igen in Inställningar › AI, nothing for a local model. And,
/// read in the app's source, everything else still goes through the paid question.
@Suite(.swedish) @MainActor struct TextServiceNoticeTests {
    private static func defaults() -> UserDefaults {
        let name = "flimmer.test.textNotice.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private static let openRouter = PaidService.provider(.openrouter)

    @Test func theNoticeIsKeptPerService() {
        let d = Self.defaults()
        let notice = TextServiceNotice(defaults: d), consent = UnknownPriceConsent(defaults: d)
        #expect(!notice.hasBeenShown(Self.openRouter, pictures: false))
        #expect(notice.gate(service: Self.openRouter, pictures: nil, unknownPrice: consent)
                == TextRequestGate(service: Self.openRouter, noticeShown: false, unknownPriceAccepted: false))
        notice.record(Self.openRouter, pictures: false)
        #expect(notice.hasBeenShown(Self.openRouter, pictures: false))
        // One service's notice is not another's.
        #expect(!notice.hasBeenShown(.provider(.anthropic), pictures: false))
        // Kept: another object over the same defaults (the app after a restart) has it.
        #expect(TextServiceNotice(defaults: d).hasBeenShown(Self.openRouter, pictures: false))
        #expect(d.stringArray(forKey: TextServiceNotice.shownKey) == ["provider.openrouter"])
        notice.record(Self.openRouter, pictures: false)
        #expect(notice.shown == ["provider.openrouter"], "recorded twice is stored once")
        #expect(notice.services.map(\.displayName) == ["OpenRouter"])
        // After it, a request at a known price runs.
        let gate = notice.gate(service: Self.openRouter, pictures: nil, unknownPrice: consent)
        #expect(PaidActionPolicy.decide(.copilotMessage, origin: .user, priceKnown: true, text: gate) == .run)
    }

    /// As Glimmer's `toldPicturesKey`: told while only text went, told again when pictures go.
    @Test func aNoticeAgreedToWithoutPicturesIsShownAgainWhenPicturesGo() {
        let d = Self.defaults()
        let notice = TextServiceNotice(defaults: d), consent = UnknownPriceConsent(defaults: d)
        notice.record(Self.openRouter, pictures: false)
        #expect(!notice.hasBeenShown(Self.openRouter, pictures: true))
        let withPictures = notice.gate(service: Self.openRouter, pictures: .selected, unknownPrice: consent)
        #expect(PaidActionPolicy.decide(.analysis, origin: .user, priceKnown: true, text: withPictures) == .notice(Self.openRouter, sendsImages: .selected))
        notice.record(Self.openRouter, pictures: true)
        #expect(notice.hasBeenShown(Self.openRouter, pictures: true) && notice.includesPictures(Self.openRouter))
        #expect(d.stringArray(forKey: TextServiceNotice.picturesKey) == ["provider.openrouter"])
        // A notice that said pictures go covers text alone too.
        let other = PaidService.provider(.openai)
        notice.record(other, pictures: true)
        #expect(notice.hasBeenShown(other, pictures: false) && notice.hasBeenShown(other, pictures: true))
    }

    @Test func showAgainResetsTheNoticeForThatServiceOnly() {
        let d = Self.defaults()
        let notice = TextServiceNotice(defaults: d), consent = UnknownPriceConsent(defaults: d)
        notice.record(Self.openRouter, pictures: true)
        notice.record(.provider(.anthropic), pictures: false)
        consent.accept(Self.openRouter)
        notice.reset(Self.openRouter)
        #expect(!notice.hasBeenShown(Self.openRouter, pictures: false) && !notice.includesPictures(Self.openRouter))
        #expect(!TextServiceNotice(defaults: d).hasBeenShown(Self.openRouter, pictures: false))
        #expect(notice.hasBeenShown(.provider(.anthropic), pictures: false))
        // The next request shows it again; the tick for an unknown price is its own setting.
        let gate = notice.gate(service: Self.openRouter, pictures: nil, unknownPrice: consent)
        #expect(PaidActionPolicy.decide(.scriptChatMessage, origin: .user, priceKnown: false, text: gate) == .notice(Self.openRouter, sendsImages: nil))
        #expect(consent.isAccepted(Self.openRouter))
        #expect(notice.services.map(\.id) == ["provider.anthropic"])
    }

    /// The service is the one the text model for the action's role belongs to.
    @Test func theNoticeNamesTheServiceOfTheRolesTextModel() {
        let copilot = PaidAction.copilotMessage(characters: 10, historyCharacters: 0, workspaceId: "w")
        let rewrite = PaidAction.rewrite(characters: 10, instructionCharacters: 0, workspaceId: "w")
        // No setting: the first service whose key would do.
        #expect(copilot.textService(book: nil) == Self.openRouter)
        #expect(copilot.textService(book: ModelPriceBook()) == Self.openRouter)
        // A model of another service: that service, for the role that names it.
        let book = ModelPriceBook(settings: WorkspaceSettings(defaultChatModel: "anthropic:claude-x", defaultScriptModel: "google:gemini-x"))
        #expect(copilot.textService(book: book) == .provider(.anthropic))
        #expect(rewrite.textService(book: book) == .provider(.googleAI))
        // The same service for the tick for an unknown price.
        #expect(copilot.service(book: book) == .provider(.anthropic))
        // Where the server says the message runs, when the workspace names no service.
        let said = ModelPriceBook(textCosts: TextCosts(chat: TextCostBasis(provider: "openai", model: "gpt-x", price: nil, fixedInputCharacters: 0)))
        #expect(copilot.textService(book: said) == .provider(.openai))
        // Pictures: OpenRouter, which the vision calls always use.
        let picture = PaidAction.imageAnalysis(title: "", detail: "", pictures: .moodBoard, workspaceId: "w")
        #expect(picture.kind.isTextRequest && picture.pictures == .moodBoard)
        #expect(picture.textService(book: book) == Self.openRouter)
        // Not a text request: its own service, as before.
        let lipsync = PaidAction.lipsync(shotName: "S", audioName: "a", modelId: "fal-ai/x", seconds: 2, workspaceId: "w", uploadAccess: .restricted)
        #expect(lipsync.service(book: book) == lipsync.service)
    }

    /// A model on a local model server (Ollama) bills nothing and sends nothing to a paid service: no notice.
    @Test func aLocalModelGetsNoNotice() {
        let d = Self.defaults()
        let notice = TextServiceNotice(defaults: d), consent = UnknownPriceConsent(defaults: d)
        let book = ModelPriceBook(settings: WorkspaceSettings(defaultChatModel: "ollama:qwen3:8b"))
        let copilot = PaidAction.copilotMessage(characters: 10, historyCharacters: 0, workspaceId: "w")
        #expect(copilot.textService(book: book) == nil)
        let gate = notice.gate(service: copilot.textService(book: book), pictures: nil, unknownPrice: consent)
        #expect(gate.service == nil)
        for known in [true, false] {
            #expect(PaidActionPolicy.decide(.copilotMessage, origin: .user, priceKnown: known, text: gate) == .run)
        }
        #expect(notice.shown.isEmpty, "nothing is recorded for a local model")
        // Also when the server says it runs there.
        let said = ModelPriceBook(textCosts: TextCosts(chat: TextCostBasis(provider: "ollama", model: "qwen3:8b", price: nil, fixedInputCharacters: 0)))
        #expect(copilot.textService(book: said) == nil)
        #expect(ProviderKeyNeed.isLocalTextModel("ollama:qwen3:8b") && !ProviderKeyNeed.isLocalTextModel("openrouter:x") && !ProviderKeyNeed.isLocalTextModel(nil))
    }

    @Test func theNoticeSaysWhatIsSentAndWhichPictures() {
        #expect(TextServiceNotice.title(Self.openRouter) == "Skicka till OpenRouter?")
        let text = TextServiceNotice.message(Self.openRouter, pictures: nil)
        #expect(text.contains("skickar text till OpenRouter") && text.contains("OpenRouter tar betalt för varje förfrågan"))
        #expect(!text.contains("bilderna") && text.contains("Inställningar › AI"))
        let selected = TextServiceNotice.message(Self.openRouter, pictures: .selected)
        #expect(selected.contains("texten och bilderna") && selected.contains("den markerade bilden"))
        #expect(TextServiceNotice.message(Self.openRouter, pictures: .moodBoard).contains("moodboardens bilder"))
        #expect(TextServiceNotice.message(Self.openRouter, pictures: .attachment).contains("bilagan"))
        #expect(TextServiceNotice.unknownPriceLine.hasPrefix("Priset är okänt i förväg."))
    }

    // MARK: The app's sources (it has no unit-test target)

    /// Every place in the window that starts something paid, by file: how many paid questions
    /// it has, and the kind each starts. A new paid path must be added here, which means
    /// deciding whether it is text.
    nonisolated static let paidPaths: [(file: String, needle: String, kind: PaidActionKind)] = [
        ("Projects/ProjectSession.swift", "paid.ask(prompt.paidAction(workspaceId: project.workspaceId), run: send)", .generation),
        ("Canvas/CanvasMenu.swift", "session.paid.ask(action) { session.runWorkflow(type, on: source) }", .quickAction),
        ("Canvas/CanvasMenu.swift", "session.paid.ask(.upscale(scale: scale, workspaceId: workspaceId)) { session.upscale(source, scale: scale) }", .upscale),
        ("Timeline/TimelineScreen.swift", "let action = PaidAction.lipsync(", .lipsync),
        ("Timeline/TimelineScreen.swift", "let action = PaidAction.talkingPortrait(", .talkingPortrait),
        ("AudioTools/VoiceoverSheet.swift", "paid.ask(.voices(title: L(\"voiceover.paid.title\"),", .voice),
        ("AudioTools/RadioPlaySheet.swift", "paid.ask(.voices(title: L(\"radioPlaySheet.paid.title\"),", .voice),
        ("Creative/CopilotPanel.swift", "paid.ask(.siblingOperation(first.sibling,", .siblingOperation),
        ("Creative/CopilotPanel.swift", "paid.ask(.audioAnalysis(request), run: { decide(request, .run) }, cancelled: { decide(request, .declined) })", .audioAnalysis),
        ("Creative/CopilotPanel.swift", "paid.ask(.copilotMessage(characters: 0, historyCharacters: history,", .copilotMessage),
        ("Creative/CopilotPanel.swift", "paid.ask(.copilotMessage(characters: text.count,", .copilotMessage),
        ("Creative/CopilotPanel.swift", "paid.ask(.copilotMessage(characters: resultCharacters,", .copilotMessage),
        ("Creative/CopilotPanel.swift", "paid.ask(.copilotMessage(characters: resultCharacters,", .copilotMessage),
        ("ScreenplayTools/ScriptChatPanel.swift", "paid.ask(.scriptChatMessage(", .scriptChatMessage),
        ("ScreenplayTools/ScriptChatPanel.swift", "paid.ask(.imageAnalysis(title: L(\"scriptChat.uploadImage.title\"),", .analysis),
        ("ScreenplayTools/ScriptRewritePanel.swift", "paid.ask(.rewrite(", .rewrite),
        ("ScreenplayTools/ScriptRewritePanel.swift", "paid.ask(.rewriteChatMessage(", .rewriteChatMessage),
        ("Production/ProductionScreen.swift", "session.paid.ask(.sceneOrder(", .sceneOrder),
        ("Canvas/PromptInfoPanel.swift", "paid.ask(.imageAnalysis(title: L(\"promptInfo.analyze.title\"),", .analysis),
        ("Creative/LookDevSheet.swift", "paid.ask(.imageAnalysis(", .analysis),
        ("Creative/LookDevSheet.swift", "paid.ask(.analysis(", .analysis),
        ("ScreenplayTools/DramaturgPanel.swift", "paid.ask(.analysis(", .analysis),
        ("ScreenplayTools/StoryClockPane.swift", "paid.ask(.analysis(", .analysis),
        ("ScreenplayTools/ScreenplayCastViews.swift", "paid.ask(.analysis(", .analysis),
        ("ScreenplayTools/ContinuityPane.swift", "paid.ask(.analysis(", .analysis),
        ("ScreenplayTools/ScriptBreakdownPane.swift", "paid.ask(PaidAction(.analysis,", .analysis),
        ("ProductionTools/ShotSuggestionsSheet.swift", "paid.ask(PaidAction(.analysis,", .analysis),
        ("ProductionTools/ChangesSheet.swift", "paid.ask(PaidAction(.analysis,", .analysis),
        ("ProductionTools/ChainOfTitleSheet.swift", "paid.ask(PaidAction(.analysis,", .analysis),
    ]

    /// The kinds that are not text, written out (not read from `isTextRequest`).
    nonisolated static let alwaysAsk: Set<PaidActionKind> = [.generation, .quickAction, .upscale, .lipsync, .talkingPortrait, .voice, .siblingOperation,
                                                 .audioAnalysis]

    /// Every call of a kind that is not text goes through `PaidActionPresenter.ask`, which shows
    /// the dialog for it every time; no text path skips the notice. A mutation that counts
    /// `.generation` or `.voice` as text fails here and in `noPaidActionOfTheUserRunsWithoutAQuestion`.
    @Test @concurrent nonisolated func everyPaidPathAsksAndNoTextPathSkipsTheNotice() async throws {
        // 1. The paid questions in the window, counted in the code (not in comments).
        var found: [String: Int] = [:]
        for (path, text) in try SourceCorpus.sources(under: "App/Sources") {
            let file = String(path.dropFirst("App/Sources/".count))
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            let count = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .reduce(0) { $0 + $1.components(separatedBy: "paid.ask(").count - 1 }
            if count > 0 { found[file] = count }
        }
        let expected = Dictionary(Self.paidPaths.map { ($0.file, 1) }, uniquingKeysWith: +)
        // Lip-sync and the talking portrait build their action first and ask with it.
        #expect(found == expected.merging(["Timeline/TimelineScreen.swift": 2]) { _, new in new },
                "a paid question was added or removed: decide whether it is text, and list it here")
        // 2. Each path asks for its kind, and the kinds that are not text are not counted as text.
        for path in Self.paidPaths {
            let source = try HitTargetTests.source(path.file)
            #expect(source.contains(path.needle), "\(path.file): \(path.needle)")
            #expect(path.kind.isTextRequest == !Self.alwaysAsk.contains(path.kind), "\(path.kind) in \(path.file)")
        }
        #expect(Set(Self.paidPaths.map(\.kind)) == Set(PaidActionKind.allCases), "every kind has a path in the window")
        // 3. What starts the paid work that is not text is reached only from inside its question.
        let menu = try HitTargetTests.source("Canvas/CanvasMenu.swift"), session = try HitTargetTests.source("Projects/ProjectSession.swift")
        for (call, definition) in [("session.runWorkflow(", "func runWorkflow("), ("session.upscale(", "func upscale(")] {
            #expect(menu.components(separatedBy: call).count == 2, "\(call) once, in its question")
            #expect(session.contains(definition))
        }
        let timeline = try HitTargetTests.source("Timeline/TimelineScreen.swift")
        let lines = timeline.components(separatedBy: "\n")
        for call in ["generateLipsync(request", "generateTalkingPortrait(request"] {
            #expect(timeline.components(separatedBy: call).count == 2, "\(call) once")
            let at = try #require(lines.firstIndex { $0.contains(call) })
            #expect(at > 0 && lines[at - 1].contains("session.paid.ask(action) {"), "\(call) in its question")
        }
        // The radio play's Generera passes the number of lines its question named.
        for (file, call) in [("AudioTools/VoiceoverSheet.swift", "await generate()"), ("AudioTools/RadioPlaySheet.swift", "await generate(lines: now.lines)")] {
            let sheet = try HitTargetTests.source(file)
            #expect(sheet.components(separatedBy: call).count == 2, "\(file): the voices are made only after the question")
            #expect(sheet.components(separatedBy: "await generate(").count == 2, "\(file): and from nowhere else")
        }
        let copilot = try HitTargetTests.source("Creative/CopilotPanel.swift")
        #expect(copilot.components(separatedBy: "go(true)").count == 2, "a sibling's paid operation runs with allowPaid only after the question")
        // The listening: "run" only from inside its question, or for a call that cannot run (nothing is sent for it).
        #expect(copilot.components(separatedBy: "decide(request, .run)").count == 3)
        #expect(copilot.contains("if !request.ready { return decide(request, .run) }"))
        #expect(copilot.components(separatedBy: ".toolResult(").count == 2, "a decision is made in one place")
        // 4. The presenter: the one decision, with what is known about a text request; the notice
        //    for a service not told about; Skicka keeps it and decides again (an unknown price still
        //    needs its tick); nothing in the window decides for the user anywhere else.
        let dialog = try HitTargetTests.source("Support/PaidActionConfirmation.swift")
        #expect(dialog.contains("PaidActionPolicy.decide(action.kind, origin: origin, priceKnown: priceKnown(action), text: gate)"))
        #expect(dialog.contains("textNotice.gate(service: action.textService(book: book), pictures: action.pictures, unknownPrice: unknownPrice)"))
        #expect(dialog.contains("case .notice(let service, let pictures): notice = Notice(action: action, service: service, pictures: pictures, run: run, cancelled: cancelled)"))
        let send = try HitTargetTests.part(of: dialog, from: "func sendAfterNotice() {", to: "func cancelNotice()")
        let record = try #require(send.range(of: "textNotice.record(notice.service, pictures: notice.pictures != nil)"))
        let decideAgain = try #require(send.range(of: "PaidActionPolicy.decide(notice.action.kind, origin: .user"))
        #expect(record.lowerBound < decideAgain.lowerBound)
        #expect(!dialog.contains("skipForSession") && !dialog.contains("dontAskAgain") && !dialog.contains("offerSkip"))
        let cancel = try HitTargetTests.part(of: dialog, from: "func cancelNotice()", to: "func confirm(")
        #expect(!cancel.contains("run()") && !cancel.contains("record("), "Avbryt sends nothing and keeps nothing")
        // Avbryt tells a caller that goes on without the action (the listening), and runs nothing.
        let cancelPending = try HitTargetTests.part(of: dialog, from: "func cancel() {", to: "\n    }\n")
        #expect(cancelPending.contains("pending.cancelled?()") && !cancelPending.contains("run()"))
        for (path, text) in try SourceCorpus.sources(under: "App/Sources") {
            let file = String(path.dropFirst("App/Sources/".count))
            if file != "Support/PaidActionConfirmation.swift" {
                #expect(!text.contains("origin: .user") || !text.contains("PaidActionPolicy.decide("), "\(file) decides for the user outside the presenter")
                #expect(!text.contains("TextRequestGate("), "\(file) makes its own text gate")
                #expect(!text.contains("textNotice.record(") && !text.contains("TextServiceNotice.shared.record("), "\(file) records a notice outside the presenter")
            }
        }
    }

    /// The line about an unknown price by the send buttons and in the tools' panes.
    @Test @concurrent nonisolated func theLineAboutAnUnknownPriceIsByTheSendButtonsAndInTheTools() async throws {
        for (file, needle) in [("Creative/CopilotPanel.swift", "TextPriceLine(.assistant(.chat,"),
                               ("ScreenplayTools/ScriptChatPanel.swift", "TextPriceLine(.assistant(.script,"),
                               ("ScreenplayTools/ScriptRewritePanel.swift", "TextPriceLine(.assistant(.dramaturg,"),
                               ("ScreenplayTools/ScriptRewritePanel.swift", "TextPriceLine(.llm(.script,"),
                               ("ScreenplayTools/DramaturgPanel.swift", "TextPriceLine("),
                               ("ScreenplayTools/StoryClockPane.swift", "TextPriceLine("),
                               ("ScreenplayTools/ScreenplayCastViews.swift", "TextPriceLine("),
                               ("ScreenplayTools/ContinuityPane.swift", "TextPriceLine("),
                               ("ScreenplayTools/ScriptBreakdownPane.swift", "TextPriceLine("),
                               ("ProductionTools/ShotSuggestionsSheet.swift", "TextPriceLine("),
                               ("ProductionTools/ChangesSheet.swift", "TextPriceLine("),
                               ("ProductionTools/ChainOfTitleSheet.swift", "TextPriceLine("),
                               ("Production/ProductionScreen.swift", "TextPriceLine(.fixed(.unknown)"),
                               ("Canvas/PromptInfoPanel.swift", "TextPriceLine(.vision("),
                               ("Creative/LookDevSheet.swift", "TextPriceLine(.vision("),
                               ("Creative/LookDevSheet.swift", "TextPriceLine(.llm(.script,")] {
            #expect(try HitTargetTests.source(file).contains(needle), "\(file): \(needle)")
        }
        let line = try HitTargetTests.source("Support/TextNotice.swift")
        #expect(line.contains("return price.estimate(book: book, rates: rates.value) == .unknown"))
        // The tick is not read: the line is shown also once it is made.
        #expect(!line.contains("isAccepted("))
    }
}

/// The Copilot's listening (`analyze_audio`) is not text: it asks before every call, also after the
/// notice for the text service and with the tick for an unknown price (2026-11-25).
@Suite(.swedish) struct AudioAnalysisQuestionTests {
    static let request = AudioAnalysisRequest(
        id: "call-0", args: ["trackId": "t1", "startTime": 1, "endTime": 3, "question": "Vad hörs?"], trackId: "t1",
        clipName: "Intervju.wav", startTime: 1, endTime: 3, seconds: 2, service: "OpenRouter",
        model: "google/gemini-3.1-pro-preview", modelProvider: "Google", paidBy: "server")

    @Test func theListeningAsksEveryTimeAlsoAfterTheNoticeForTheTextService() {
        #expect(!PaidActionKind.audioAnalysis.isTextRequest)
        let openRouter = PaidService.provider(.openrouter)
        for _ in 0..<3 {
            for known in [true, false] {
                for gate in [TextRequestGate(service: openRouter, noticeShown: true, unknownPriceAccepted: true), nil] {
                    #expect(PaidActionPolicy.decide(.audioAnalysis, origin: .user, priceKnown: known, text: gate) == .confirm)
                }
            }
        }
        // An agent: allowPaid as for everything else.
        #expect(PaidActionPolicy.decide(.audioAnalysis, origin: .agent(allowPaid: true)) == .run)
        if case .refuse = PaidActionPolicy.decide(.audioAnalysis, origin: .agent(allowPaid: false)) {} else { Issue.record("an agent without allowPaid") }
    }

    @Test func theQuestionNamesTheClipTheLengthWhereItGoesAndThatThePriceIsUnknown() throws {
        let action = PaidAction.audioAnalysis(Self.request)
        #expect(action.kind == .audioAnalysis)
        #expect(action.title == "Lyssna på ”Intervju.wav”?")
        #expect(action.detail.contains("2 s av ljudet i ”Intervju.wav” (från 1 till 3 s)"))
        #expect(action.detail.contains("till OpenRouter och vidare till Google, modellen google/gemini-3.1-pro-preview"))
        #expect(action.detail.contains("serverns egen nyckel") && action.detail.contains("fortsätter Copilot utan att lyssna"))
        #expect(action.price.estimate(book: nil) == .unknown)
        #expect(PaidPriceText.summary(action.price.estimate(book: nil)) == PaidPriceText.unknown)
        #expect(action.service == .provider(.openrouter))
        // A listed price is shown with its source.
        var priced = Self.request
        priced.price = ListedPrice(amount: 0.01, per: "second", source: "https://openrouter.ai/x", asOf: "2026-11-25")
        let known = PaidAction.audioAnalysis(priced)
        #expect(known.price.estimate(book: nil) == .usd(0.02))
        #expect(known.price.origin(book: nil)?.source == "https://openrouter.ai/x")
    }

    /// In local mode the user's own key pays: the question names the service the request goes to,
    /// by the register's name, not always OpenRouter.
    @Test func theOwnKeyIsTheServiceTheRequestNames() {
        func paidBy(_ service: String) -> String {
            var request = Self.request
            request.paidBy = "own_key"
            request.service = service
            return PaidAction.audioAnalysis(request).detail
        }
        #expect(paidBy("OpenRouter").contains("Det betalas med din egen OpenRouter-nyckel."))
        #expect(paidBy("openrouter").contains("Det betalas med din egen OpenRouter-nyckel."), "the register's name, not the id")
        #expect(paidBy("google").contains("Det betalas med din egen Google (Gemini)-nyckel."))
        #expect(paidBy("fal-ai").contains("Det betalas med din egen fal.ai-nyckel."))
        #expect(paidBy("Acme Audio").contains("Det betalas med din egen Acme Audio-nyckel."), "a service the register does not know, as named")
        #expect(paidBy("").contains("Det betalas med din egen nyckel."), "no service named: no service guessed")
        #expect(!paidBy("google").contains("OpenRouter-nyckel"))
        let english = Localization.$override.withValue(.english) { paidBy("google") }
        #expect(english.contains("It is paid with your own Google (Gemini) key."), "\(english)")
    }

    /// Avbryt: the answer to the server says the user declined (and the server tells the model so,
    /// videoproducer test/audio-consent.test.ts); yes says run. Never a result of the app's own.
    @Test func cancelAnswersThatTheAnalysisWasDeclined() throws {
        let declined = Self.request.toolResult(.declined)
        #expect(declined.id == "call-0" && declined.tool == "analyze_audio")
        #expect(declined.result == .object(["decision": "declined"]))
        #expect(declined.args == .object(Self.request.args))
        #expect(Self.request.toolResult(.run).result == .object(["decision": "run"]))
        let body = CopilotChatBody(message: nil, context: CopilotContext(projectId: "p", projectName: nil, activeSceneId: nil, activeSceneName: nil, selectedNodeIds: [], viewMode: nil, shotCount: nil, sceneCount: nil), history: [], toolResults: [declined])
        let json = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        #expect(json.contains("\"decision\":\"declined\"") && json.contains("\"tool\":\"analyze_audio\""))
        #expect(!json.contains("clientTools"))
    }

    @Test func theServersRequestIsReadFromTheReply() throws {
        let reply = Data(#"{"type":"audio_analysis_request","id":"call-0","args":{"trackId":"t1"},"trackId":"t1","clipName":"Intervju.wav","startTime":1,"endTime":3,"seconds":2,"service":"OpenRouter","model":"m","modelProvider":"Google","paidBy":"server","price":null}"#.utf8)
        guard case .audioAnalysisRequest(let r) = try JSONDecoder().decode(CopilotAction.self, from: reply) else { Issue.record("not read"); return }
        #expect(r.ready && r.clipName == "Intervju.wav" && r.seconds == 2 && r.price == nil && r.args == ["trackId": "t1"])
        #expect(!CopilotAction.audioAnalysisRequest(r).isSupported)
        let notReady = Data(#"{"type":"audio_analysis_request","id":"call-1","args":{},"ready":false}"#.utf8)
        guard case .audioAnalysisRequest(let n) = try JSONDecoder().decode(CopilotAction.self, from: notReady) else { Issue.record("not read"); return }
        #expect(!n.ready)
    }
}
