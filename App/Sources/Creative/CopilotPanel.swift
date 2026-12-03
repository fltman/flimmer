import SwiftUI
import SparkKit

// The conversation's state is SparkKit's `CopilotModel` (a turn is shown once by its server
// id, and a send that failed after the server kept the turn is not sent again).

struct CopilotPanel: View {
    let session: ProjectSession
    let mode: ProjectScreen.Mode
    var switchMode: (ProjectScreen.Mode) -> Void
    /// Runs a command from the catalogue (for `open_panel` / `analyze_storyboard` suggestions).
    var runCommand: (WorkflowCommand) -> Void = { _ in }
    @State private var paletteResult: [PaletteColor]?
    @State private var confirmClear = false
    /// Every message is a paid LLM call: asked before each send (or not, for the rest of the session).
    @State private var paid = PaidActionPresenter()
    /// What a reply's sibling calls did, by message id (shown under the reply).
    @State private var siblingSummaries: [String: String] = [:]
    /// What happened to each sibling call, by message id and call id.
    @State private var siblingStatuses: [String: [String: SiblingCallStatus]] = [:]
    /// Why a step was skipped (in the app's language), by message and call id: said on the step's row.
    @State private var siblingNotes: [String: [String: String]] = [:]
    /// The cover a reply's Glimmer calls put on the canvas (its node id), by message id.
    @State private var siblingCovers: [String: String] = [:]
    /// What the user answered to a reply's question about sending sound to a cloud model, by
    /// message id (this session; the answer itself is stored on the server).
    @State private var consentOutcomes: [String: AudioConsentAnswer] = [:]
    @State private var consentErrors: [String: String] = [:]
    @State private var consentBusy = false

    var body: some View {
        let model = session.copilot
        VStack(spacing: 0) {
            HStack {
                Label(L("sidePanel.copilot"), systemImage: "sparkles").font(.headline)
                Spacer()
                Menu {
                    // action: sheets.copilotRensaHistoriken
                    Button(L("scriptChat.clear"), systemImage: "trash", role: .destructive) { confirmClear = true }
                        .disabled(model.messages.isEmpty)
                } label: { Label(L("promptBar.options"), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L("promptBar.options"))
            }
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        // Older turns are read when the top is reached.
                        if model.olderCursor != nil {
                            HStack {
                                if model.isLoadingOlder { ProgressView().controlSize(.small) }
                                // action: chrome.visaEllerDolj
                                Button(L("copilot.history.older")) { Task { await model.loadOlder() } }
                                    .sparkLinkButton().disabled(model.isLoadingOlder)
                                    .accessibilityIdentifier("copilot.history.older")
                            }
                            .frame(maxWidth: .infinity)
                            .onAppear { Task { await model.loadOlder() } }
                        }
                        if model.messages.isEmpty && model.pending == nil {
                            Text(L("copilot.empty"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(model.messages) { message in
                            bubble(message).id(message.id)
                        }
                        if let pending = model.pending {
                            pendingTurn(pending)
                        } else if model.isSending {
                            HStack { ProgressView().controlSize(.small); Text(L("scriptRewrite.chat.thinking")).foregroundStyle(.secondary) }
                        }
                    }
                    .padding(10)
                }
                .onChange(of: model.messages.count) { proxy.scrollTo(model.messages.last?.id, anchor: .bottom) }
            }
            if let error = model.error {
                StatusLabel(.error, error).font(.caption).padding(.horizontal, 10)
            }
            // A server from before block T listens without asking: the listening is off here.
            if let line = CopilotListening.line(serverAsks: model.serverAsksBeforeListening) {
                StatusLabel(.warning, line).font(.caption).padding(.horizontal, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("copilot.listening.serverDoesNotAsk")
            }
            siblingStatus
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom) {
                    TextField(L("copilot.field.placeholder"), text: Binding(get: { model.draft }, set: { model.draft = $0 }), axis: .vertical)
                        .followsAccessibilityValue(Binding(get: { model.draft }, set: { model.draft = $0 }))
                        .lineLimit(1...5)
                        .textFieldStyle(.plain)
                        .onSubmit { send() }
                        .accessibilityLabel(L("copilot.field"))
                    if model.isSending {
                        ProgressView().controlSize(.small)
                            .help(L("drafts.sending"))
                            .accessibilityLabel(L("drafts.sending"))
                    } else {
                        // action: sheets.copilotSkickaFraga
                        Button(L("scriptChat.send"), systemImage: "arrow.up.circle.fill") { send() }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).font(.title2)
                            .disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                            .help(L("scriptChat.send.help"))
                    }
                }
                // Every time the price is unknown, also once the tick for the service is made.
                TextPriceLine(.assistant(.chat, inputCharacters: 0, outputCharacters: 0), workspaceId: session.project.workspaceId)
            }
            .padding(10)
        }
        .task { await model.loadHistory() }
        .task { await model.checkListening() }
        .task { await session.siblings.refresh() }
        .confirmDestructive(L("copilot.clear.title"), isPresented: $confirmClear,
                            message: L("copilot.clear.message"), actionTitle: L("scriptChat.clear.action")) {
            Task {
                await model.clear()
                // A new conversation: the advanced sibling tools asked for in the old one go.
                session.siblings.resetConversation()
            }
        }
        .paidConfirmation(paid)
        .popover(item: Binding(get: { paletteResult.map { PaletteBox(colors: $0) } }, set: { paletteResult = $0?.colors })) {
            PaletteSwatches(colors: $0.colors.map(\.hex)).padding()
        }
    }

    /// A question the server is still answering from an earlier send (409 `turn_in_progress`,
    /// it stands as the user's bubble with a spinner and "Svaret är på väg från förra
    /// försöket."; after a minute without the reply, "Svaret kom inte fram. Skicka igen?" with
    /// Skicka igen (and, when the server still holds the turn, that a new send may cost).
    @ViewBuilder private func pendingTurn(_ pending: CopilotPendingTurn) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                if pending.state == .waiting { ProgressView().controlSize(.small) }
                Text(pending.text)   // what the user wrote, as sent
                    .textSelection(.enabled)
                    .padding(8)
                    .background(Color.sparkAccentFill.opacity(0.18), in: .rect(cornerRadius: 10))
            }
            StatusLabel(pending.state == .waiting ? .info : .warning, pending.line)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("copilot.pending.line")
            if case .timedOut = pending.state {
                if let note = pending.costNote {
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                // action: sheets.copilotSkickaFraga
                Button(L("copilot.pending.retry")) { send() }
                    .disabled(session.copilot.isSending)
                    .accessibilityIdentifier("copilot.pending.retry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("copilot.pending")
    }

    private func send() {
        let model = session.copilot
        let text = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !model.isSending else { return }
        let history = model.messages.reduce(0) { $0 + $1.content.count }
        paid.ask(.copilotMessage(characters: text.count, historyCharacters: history, workspaceId: session.project.workspaceId)) {
            sendNow()
        }
    }

    private func context() -> CopilotContext {
        let store = session.store
        let scene = store.selectedSceneId
        return CopilotContext(
            projectId: session.project.id, projectName: session.project.name,
            activeSceneId: scene, activeSceneName: scene.map(store.sceneName),
            selectedNodeIds: Array(session.canvas.selection), viewMode: mode.rawValue,
            shotCount: store.allShots.count, sceneCount: store.scenes.count,
            selectedAudioClip: session.timelineAudio.selected.map { CopilotAudioClip($0) },
            episode: session.siblings.episode().map(CopilotEpisode.init),
            // The app's own figures: what the answer is checked against (AssistantFacts).
            facts: AssistantFacts.of(session))
    }

    private func sendNow() {
        let siblings = session.siblings
        let model = session.copilot
        Task {
            // Which siblings run right now, and which of them the message concerns: their core
            // operations go along as tools (SiblingToolOffer).
            await siblings.refresh()
            let clientTools: [SiblingTool]
            do {
                clientTools = try siblings.offerTools(for: toolContext(message: model.draft), history: model.messages)
            } catch {
                model.error = error.localizedDescription
                return
            }
            if let reply = await model.send(context: context(), clientTools: clientTools) { answerMoreTools(reply) }
        }
    }

    /// What the message is about, for choosing the siblings whose tools go along.
    private func toolContext(message: String) -> SiblingToolContext {
        let canvas = session.canvas
        return SiblingToolContext(
            message: message,
            audioClipSelected: session.timelineAudio.selected != nil,
            imageSelected: canvas.selection.contains { canvas.nodesByID[$0]?.type == .image },
            earlierTools: SiblingToolContext.earlierTools(in: session.copilot.messages))
    }

    /// The model asked for a sibling's advanced tools (`<slug>_more_tools`): Flimmer answers
    /// it itself and sends the turn again with them added (one more paid message, asked like
    /// any other). Every call of that reply is answered; the others are asked again. Any other
    /// reply's calls to advanced tools count as uses (they stay offered, least recently used
    /// out first).
    private func answerMoreTools(_ reply: CopilotMessage) {
        // The Copilot wants to listen: the user is asked about every call first.
        if askAboutListening(reply) { return }
        let calls = siblingCalls(reply)
        let siblings = session.siblings
        guard let answer = siblings.answerMoreTools(calls.map(\.call)) else { return }
        for item in calls { session.copilot.markExecuted(reply, index: item.index) }
        guard siblings.moreToolsRounds <= SiblingAssistant.maxMoreToolsRounds else {
            session.copilot.error = L("copilot.moreTools.tooMany", Self.joined(answer.siblings.map(\.displayName)))
            return
        }
        let history = session.copilot.messages.reduce(0) { $0 + $1.content.count }
        let resultCharacters = answer.results.reduce(0) { $0 + String(describing: $1.result).count }
        paid.ask(.copilotMessage(characters: resultCharacters, historyCharacters: history, workspaceId: session.project.workspaceId)) {
            Task {
                if let next = await session.copilot.continueAfterSiblings(answer.results, context: context(), clientTools: answer.tools.tools) {
                    answerMoreTools(next)
                }
            }
        }
    }

    // MARK: Listening to a clip

    /// The reply's listening calls (`audio_analysis_request`), asked about one at a time with the
    /// paid question (`PaidAction.audioAnalysis`), every time: the clip, the segment's length,
    /// where it goes and the price. Avbryt answers "declined": the Copilot goes on without it and
    /// says so. A call that cannot run is answered "run" without asking (the server sends
    /// nothing for it). Then the decisions go back, one more paid message (text). False when
    /// the reply has none.
    private func askAboutListening(_ reply: CopilotMessage) -> Bool {
        let requests = reply.actions.enumerated().compactMap { index, action -> (Int, AudioAnalysisRequest)? in
            if case .audioAnalysisRequest(let r) = action { return (index, r) }
            return nil
        }
        guard !requests.isEmpty else { return false }
        for (index, _) in requests { session.copilot.markExecuted(reply, index: index) }
        var answers: [SiblingToolResult] = []
        func decide(_ request: AudioAnalysisRequest, _ decision: AudioAnalysisRequest.Decision) {
            answers.append(request.toolResult(decision))
            next()
        }
        func next() {
            guard answers.count < requests.count else { return continueAfterListening(answers) }
            let request = requests[answers.count].1
            // Nothing can be sent for it: the server says why, without reading or sending anything.
            if !request.ready { return decide(request, .run) }
            // After the sheet before this one (if any) has gone: two sheets of one view cannot overlap.
            Task { @MainActor in
                if !answers.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
                paid.ask(.audioAnalysis(request), run: { decide(request, .run) }, cancelled: { decide(request, .declined) })
            }
        }
        next()
        return true
    }

    /// The decisions go back to the server, which runs the yes and tells the model of the no.
    private func continueAfterListening(_ answers: [SiblingToolResult]) {
        let history = session.copilot.messages.reduce(0) { $0 + $1.content.count }
        let tools = session.siblings.offered.tools
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            paid.ask(.copilotMessage(characters: 0, historyCharacters: history, workspaceId: session.project.workspaceId)) {
                Task {
                    if let next = await session.copilot.continueAfterSiblings(answers, context: context(), clientTools: tools) {
                        answerMoreTools(next)
                    }
                }
            }
        }
    }

    // MARK: Sibling apps

    /// "Jämmer kör inte" with "Starta Jämmer" (only on a click), and the round trip's progress.
    @ViewBuilder
    private var siblingStatus: some View {
        let siblings = session.siblings
        if let progress = siblings.progress {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(progress).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                // action: sheets.copilotAvbrytSyskonrundturen
                Button(L("common.cancel")) { siblings.cancel() }
                    .controlSize(.small)
                    .disabled(siblings.isCancelling)
                    .accessibilityIdentifier("copilot.sibling.cancel")
            }
            .padding(.horizontal, 10).padding(.top, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("copilot.sibling.progress")
        } else if let error = siblings.lastError {
            StatusLabel(.error, error).font(.caption)
                .padding(.horizontal, 10).padding(.top, 4)
        }
        // Offered where it matters: Jämmer in the timeline or with an audio clip selected,
        // Glimmer (covers) everywhere.
        let audioMatters = mode == .timeline || session.timelineAudio.selected != nil
        ForEach(siblings.notRunning.filter { $0.slug == Sibling.glimmer.slug || audioMatters }) { sibling in
            let glimmer = sibling.slug == Sibling.glimmer.slug
            HStack(spacing: 8) {
                Label(sibling.notRunningMessage, systemImage: glimmer ? "photo.badge.exclamationmark" : "waveform.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                // action: sheets.copilotStartaJammerEllerGlimmer
                Button(L("copilot.sibling.launch", sibling.displayName)) { siblings.launch(sibling) }
                    .controlSize(.small)
                    .help(glimmer ? L("copilot.sibling.launch.help.cover", sibling.displayName)
                                  : L("copilot.sibling.launch.help.sound", sibling.displayName))
                    .accessibilityIdentifier("copilot.sibling.launch.\(sibling.slug)")
            }
            .padding(.horizontal, 10).padding(.top, 4)
        }
    }

    /// The siblings a reply's calls go to, in order ("Jämmer", "Glimmer").
    private func siblings(of calls: [(index: Int, call: SiblingCall)]) -> [Sibling] {
        var seen: [Sibling] = []
        for item in calls {
            let sibling = session.siblings.tools.entry(forTool: item.call.tool)?.sibling
                ?? item.call.tool.split(separator: "_").first.flatMap { Sibling.named(slug: String($0)) }
            if let sibling, !seen.contains(where: { $0.slug == sibling.slug }) { seen.append(sibling) }
        }
        return seen
    }

    /// What the card says will happen, per sibling.
    private func cardNote(for sibling: Sibling, calls: [(index: Int, call: SiblingCall)]) -> String {
        if sibling.slug == Sibling.glimmer.slug {
            let title = session.siblings.episode()?.title ?? session.project.name
            let waveform = calls.contains { $0.call.tool.hasSuffix("_\(SiblingCoverFlow.waveformOperation)") }
            // The cover's side in pixels (`SiblingCoverFlow.side`), in the region's digits.
            let side = 3000.formatted(.number.locale(Localization.locale))
            return waveform ? L("copilot.card.glimmer.waveform", title, sibling.displayName, side, Sibling.jammer.displayName)
                            : L("copilot.card.glimmer", title, sibling.displayName, side)
        }
        // A take beside the original (`SiblingTake`), not a new track.
        return session.timelineAudio.selected.map { L("copilot.card.jammer.selected", SiblingRoundTrip.clipName($0), sibling.displayName) }
            ?? L("copilot.card.jammer.none", sibling.displayName)
    }

    /// A reply that asked for more tools: Flimmer answered all its calls itself, so it gets
    /// no card.
    private func asksForMoreTools(_ message: CopilotMessage) -> [Sibling] {
        var seen: [Sibling] = []
        for item in siblingCalls(message) {
            if let s = SiblingToolNames.moreToolsSibling(item.call.tool), !seen.contains(where: { $0.slug == s.slug }) { seen.append(s) }
        }
        return seen
    }

    private func siblingCalls(_ message: CopilotMessage) -> [(index: Int, call: SiblingCall)] {
        message.actions.enumerated().compactMap { index, action in
            if case .siblingCall(let id, let tool, let args) = action { (index, SiblingCall(id: id, tool: tool, args: args)) } else { nil }
        }
    }

    /// The reply's sibling calls as one card: what will run where, and one button for all.
    @ViewBuilder
    private func siblingCard(_ message: CopilotMessage) -> some View {
        let calls = siblingCalls(message)
        let moreFrom = asksForMoreTools(message)
        if !moreFrom.isEmpty {
            Label(L("copilot.moreTools.fetched", Self.joined(moreFrom.map(\.displayName))), systemImage: "wrench.and.screwdriver")
                .font(.caption2).foregroundStyle(.secondary)
                .accessibilityIdentifier("copilot.sibling.moreTools")
        } else if !calls.isEmpty {
            let done = calls.allSatisfy { message.executedActions.contains($0.index) }
            let statuses = siblingStatuses[message.id] ?? [:]
            // After a run each call shows what really happened to it; "Klart" only when all are done.
            let title = SiblingCallStatus.cardTitle(calls.compactMap { statuses[$0.call.id] })
            let targets = siblings(of: calls)
            // Calls the user's message did not ask for: a proposal, "Gör det" / "Låt bli".
            let proposed = !done && calls.contains { message.isProposal($0.index) }
            VStack(alignment: .leading, spacing: 4) {
                if proposed {
                    Text(L("assistant.proposal.title")).font(.caption.weight(.semibold))
                        .accessibilityIdentifier("copilot.sibling.proposal")
                }
                ForEach(calls, id: \.index) { item in
                    let status = statuses[item.call.id]
                    let sibling = session.siblings.tools.entry(forTool: item.call.tool)?.sibling
                    let note = siblingNotes[message.id]?[item.call.id]
                    let label = SiblingCallStatus.rowValue(label: status?.label(in: sibling) ?? "", note: note)
                    // The state's colour is on the symbol; the words stay in the label colour
                    // (secondary for a step that did not run).
                    Label {
                        Text(Self.describe(item.call))
                            .foregroundStyle(status.map { $0 == .done || $0.kind == .error ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary) } ?? AnyShapeStyle(.primary))
                    } icon: {
                        Image(systemName: status?.systemImage ?? (done ? StatusKind.successSymbol
                                : sibling?.slug == Sibling.glimmer.slug ? "photo" : "waveform"))
                            .foregroundStyle((status?.kind ?? (status == nil && done ? .success : nil)).map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                    }
                        .font(.caption).lineLimit(2)
                        .help(label)
                        .accessibilityValue(label)
                    // A skipped step says why on its own row (the cover's waveform when Jämmer
                    // could not open the episode's audio), not only "Hoppades över" as help.
                    if let note {
                        Text(SiblingCallStatus.rowValue(label: status?.label(in: sibling) ?? SiblingCallStatus.skipped.label, note: note))
                            .font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 22)
                            .accessibilityIdentifier("copilot.sibling.skipReason.\(item.index)")
                    }
                }
                ForEach(targets, id: \.slug) { sibling in
                    Text(cardNote(for: sibling, calls: calls)).font(.caption2).foregroundStyle(.secondary)
                }
                if let summary = siblingSummaries[message.id] {
                    Text(summary).font(.caption2)
                }
                HStack {
                    // action: sheets.copilotKorIJammerEller
                    Button(done ? title : proposed ? L("assistant.proposal.apply") : L("copilot.runIn", Self.joined(targets.map(\.displayName))),
                           systemImage: done ? (SiblingCallStatus.allDone(calls.compactMap { statuses[$0.call.id] }) ? "checkmark" : StatusKind.warningSymbol) : "play.fill") {
                        runSiblingCalls(message)
                    }
                    .sparkProminentButton().controlSize(.small)
                    .disabled(done || session.siblings.isRunning || !session.canEdit)
                    .accessibilityIdentifier("copilot.sibling.run")
                    if proposed {
                        // action: sheets.copilotLatBliAvfardaForslag
                        Button(L("assistant.proposal.dismiss")) {
                            for item in calls { session.copilot.markExecuted(message, index: item.index) }
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("copilot.proposal.dismiss")
                    }
                    if let nodeId = siblingCovers[message.id], let cover = session.siblings.covers[nodeId] {
                        // action: sheets.copilotAnvandOmslagetSomProjektbild
                        Button(cover.isProjectImage ? L("copilot.cover.projectImage") : L("canvas.menu.projectImage"),
                               systemImage: cover.isProjectImage ? "checkmark" : "photo.on.rectangle") {
                            Task { await session.siblings.useCoverAsProjectImage(nodeId) }
                        }
                        .controlSize(.small)
                        .disabled(cover.isProjectImage || cover.isUndone || !session.canEdit)
                        .help(cover.isUndone ? L("copilot.cover.undone") : L("copilot.cover.projectImage.help"))
                        .accessibilityIdentifier("copilot.sibling.coverProjectImage")
                    }
                }
            }
            .padding(8)
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        }
    }

    // MARK: Sound to a cloud model

    /// The reply's question about sending sound to a cloud model. The listening tool ran
    /// nothing; this is where the user is told where the sound would go and says yes or not
    /// now. Only the latest such question in the conversation has buttons.
    @ViewBuilder
    private func consentCard(_ message: CopilotMessage) -> some View {
        if let found = AudioConsentQuestion.question(in: message) {
            let open = AudioConsentQuestion.open(in: session.copilot.messages).flatMap { $0.messageId == message.id ? $0 : nil }
            VStack(alignment: .leading, spacing: 6) {
                Label(AudioConsentTexts.questionTitle, systemImage: "waveform.badge.exclamationmark")
                    .font(.caption.weight(.semibold))
                if let open {
                    Text(AudioConsentTexts.question(open.request)).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("copilot.audioConsent.question")
                    if open.request.canAllow {
                        HStack {
                            // action: sheets.copilotTillatInteNuFor
                            Button(AudioConsentTexts.allowButton) { answerConsent(.allow, open, in: message) }
                                .sparkProminentButton()
                                .accessibilityIdentifier("copilot.audioConsent.allow")
                            // action: sheets.copilotTillatInteNuFor
                            Button(AudioConsentTexts.notNowButton) { answerConsent(.notNow, open, in: message) }
                                .accessibilityIdentifier("copilot.audioConsent.notNow")
                        }
                        .controlSize(.small)
                        .disabled(consentBusy)
                    } else {
                        Text(AudioConsentTexts.cannotAllow).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = consentErrors[message.id] {
                        StatusLabel(.error, error).font(.caption2)
                    }
                } else {
                    Text(consentOutcomes[message.id].map(AudioConsentTexts.answered)
                         ?? (message.executedActions.contains(found.index) ? AudioConsentTexts.answeredEarlier : AudioConsentTexts.askedAgainLater))
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("copilot.audioConsent.answered")
                }
            }
            .padding(8)
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("copilot.audioConsent")
        }
    }

    /// "Tillåt" stores the yes for the workspace on the server; "Inte nu" stores nothing there.
    /// Either way the question is marked as answered. Nothing is sent again by itself: after a
    /// yes the user's question goes back in the field, and sending it is their click (a paid
    /// message, asked like any other).
    private func answerConsent(_ answer: AudioConsentAnswer, _ open: AudioConsentQuestion.Open, in message: CopilotMessage) {
        guard !consentBusy else { return }
        consentBusy = true
        consentErrors[message.id] = nil
        let model = session.copilot
        Task {
            defer { consentBusy = false }
            do {
                try await AudioConsentQuestion.answer(answer, to: open, api: session.api)
            } catch {
                consentErrors[message.id] = UserFacingError.message(for: error)
                return
            }
            consentOutcomes[message.id] = answer
            model.markExecuted(message, index: open.index)
            if answer == .allow, model.draft.isEmpty,
               let at = model.messages.firstIndex(where: { $0.id == message.id }),
               let asked = model.messages[..<at].last(where: { $0.role == "user" }) {
                model.draft = asked.content
            }
        }
    }

    /// "Jämmer och Glimmer", "Jämmer, Glimmer och Flimmer" ("Jämmer and Glimmer" in English).
    static func joined(_ names: [String]) -> String {
        names.isEmpty ? L("copilot.siblingApp") : Localization.list(names)
    }

    /// "Jämmer: echo (delay 0,3, tail true)".
    static func describe(_ call: SiblingCall) -> String {
        let args = call.args.sorted { $0.key < $1.key }.map { key, value -> String in
            switch value {
            case .number(let n): "\(key) \(Localization.number(n))"
            case .string(let s): "\(key) \(s)"
            case .bool(let b): b ? L("copilot.call.arg.on", key) : L("copilot.call.arg.off", key)
            default: key
            }
        }
        let title = SiblingCallDescription.title(tool: call.tool)
        return args.isEmpty ? title : "\(title) (\(args.joined(separator: ", ")))"
    }

    /// Runs the reply's sibling calls (after the paid question, if any are paid), then lets the
    /// model summarise the results (one more paid message, asked like any other).
    private func runSiblingCalls(_ message: CopilotMessage) {
        let calls = siblingCalls(message)
        let siblings = session.siblings
        // A card from an earlier session: no request offered anything yet, so the offer is
        // the one its conversation gives (the siblings it already called, their core tools and
        // the advanced ones asked for).
        if siblings.offered.isEmpty { _ = try? siblings.offerTools(for: toolContext(message: ""), history: session.copilot.messages) }
        let paidEntries = calls.compactMap { siblings.tools.entry(forTool: $0.call.tool) }.filter(\.operation.paid)
        // A sibling's take is on the timeline: the Shots history.
        let manager = session.undo.shots
        let go: (Bool) -> Void = { allowPaid in
            Task {
                // Checked against what the request offered, not every operation the sibling has.
                // What the user has said yes to an unknown price for is read when the calls run
                // (the paid question just asked may have added this sibling).
                let outcome = await siblings.run(calls.map(\.call), offered: siblings.offered, clip: session.timelineAudio.selected,
                                                 allowPaid: allowPaid, unknownPriceAccepted: allowPaid ? SiblingAssistant.unknownPriceAccepted() : [],
                                                 undoManager: manager)
                siblingSummaries[message.id] = outcome.summary
                siblingStatuses[message.id] = Dictionary(outcome.results.map { ($0.id, SiblingCallStatus($0)) }) { a, _ in a }
                siblingNotes[message.id] = Dictionary(outcome.results.compactMap { result in
                    SiblingCallStatus.note(for: result, userReason: outcome.skipReasons[result.id]).map { (result.id, $0) }
                }) { a, _ in a }
                if let cover = outcome.cover { siblingCovers[message.id] = cover.nodeId }
                // Cancelled: the card can run again, and the model is not asked to go on.
                guard !outcome.cancelled else { return }
                for item in calls { session.copilot.markExecuted(message, index: item.index) }
                let tools = siblings.offered.tools
                let history = session.copilot.messages.reduce(0) { $0 + $1.content.count }
                let resultCharacters = outcome.results.reduce(0) { $0 + String(describing: $1.result).count }
                paid.ask(.copilotMessage(characters: resultCharacters, historyCharacters: history, workspaceId: session.project.workspaceId)) {
                    Task {
                        if let next = await session.copilot.continueAfterSiblings(outcome.results, context: context(), clientTools: tools) {
                            answerMoreTools(next)
                        }
                    }
                }
            }
        }
        if let first = paidEntries.first {
            // The sibling's own list says whether it knows the price (`priceKnown`). When any of
            // the paid operations has none, the question shows "the price is unknown" and needs
            // the tick for that sibling; only then is `allowUnknownPrice` sent with the request.
            let unknown = paidEntries.contains { $0.operation.hasUnknownPrice }
            let price: CostEstimate = unknown ? .unknown : .usd(paidEntries.reduce(0) { $0 + ($1.operation.price ?? 0) })
            paid.ask(.siblingOperation(first.sibling, operations: paidEntries.map(\.operation.name), price: price)) { go(true) }
        } else {
            go(false)
        }
    }

    @ViewBuilder
    private func bubble(_ message: CopilotMessage) -> some View {
        let mine = message.role == "user"
        VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
            // A reply that only carries sibling calls may have no text.
            if !message.content.isEmpty || message.actions.isEmpty {
                Text(Localization.markdown(message.content)).sparkMarkdownLinks()   // the model's own words: Markdown, never a catalog key
                    .textSelection(.enabled)
                    .padding(8)
                    .background(mine ? Color.sparkAccentFill.opacity(0.18) : Color.secondary.opacity(0.12), in: .rect(cornerRadius: 10))
            }
            // What Flimmer's checks held back of the reply, in its own words.
            if let checked = message.answerChecked {
                ForEach(checked.notices, id: \.self) { line in
                    StatusLabel(.info, line, prominent: false).font(.caption)
                        .accessibilityIdentifier("copilot.withheld")
                }
            }
            siblingCard(message)
            consentCard(message)
            // Suggestions Flimmer cannot carry out (web paths, auto layout, unknown types) are
            // left out instead of showing as dead buttons. A change the user's message did not
            // ask for is a proposal: "Gör det" or "Låt bli".
            ForEach(Array(message.actions.enumerated()).filter { $0.element.isSupported && message.isProposal($0.offset) }, id: \.offset) { index, action in
                proposalCard(action, in: message, index: index)
            }
            ForEach(Array(message.actions.enumerated()).filter { $0.element.isSupported && !message.isProposal($0.offset) }, id: \.offset) { index, action in
                let done = message.executedActions.contains(index)
                // action: sheets.copilotGorDetSkapaScen, sheets.copilotGorDetSkapaShot, sheets.copilotGorDetLapp, sheets.copilotGorDetBytVy, sheets.copilotGorDetOppnaPanel, sheets.copilotGorDetBildVideo, sheets.copilotGorDetExtraheraPalett
                Button {
                    run(action, from: message, index: index)
                } label: {
                    Label(action.title, systemImage: done ? "checkmark.circle.fill" : (action.isPaid ? "text.cursor" : "bolt"))
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(done || !canRun(action))
                .help(action.isPaid ? L("copilot.action.paid.help")
                      : action == .analyzeStoryboard ? L("copilot.action.analyze.help") : "")
                .accessibilityIdentifier("copilot.action")
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    /// A change the user did not ask for: what it would do, "Gör det" (runs it, as the button
    /// would) and "Låt bli" (puts it away, nothing changes).
    @ViewBuilder
    private func proposalCard(_ action: CopilotAction, in message: CopilotMessage, index: Int) -> some View {
        let done = message.executedActions.contains(index)
        VStack(alignment: .leading, spacing: 4) {
            Text(L("assistant.proposal.title")).font(.caption.weight(.semibold))
            Text(verbatim: action.title).font(.caption).lineLimit(3)
            if !done {
                HStack {
                    // action: sheets.copilotGorDetSkapaScen, sheets.copilotGorDetSkapaShot, sheets.copilotGorDetLapp, sheets.copilotGorDetBytVy, sheets.copilotGorDetOppnaPanel, sheets.copilotGorDetBildVideo, sheets.copilotGorDetExtraheraPalett
                    Button(L("assistant.proposal.apply")) { run(action, from: message, index: index) }
                        .sparkProminentButton()
                        .disabled(!canRun(action))
                        .accessibilityIdentifier("copilot.proposal.apply")
                    // action: sheets.copilotLatBliAvfardaForslag
                    Button(L("assistant.proposal.dismiss")) { session.copilot.markExecuted(message, index: index) }
                        .accessibilityIdentifier("copilot.proposal.dismiss")
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("copilot.proposal")
    }

    private func canRun(_ action: CopilotAction) -> Bool {
        switch action {
        case .other, .navigate, .autoLayout, .siblingCall, .audioConsentRequired, .audioAnalysisRequest, .answerChecked: false
        case .openPanel, .analyzeStoryboard: action.isSupported
        case .switchView, .extractPalette: true
        default: session.canEdit
        }
    }

    private func run(_ action: CopilotAction, from message: CopilotMessage, index: Int) {
        let store = session.store
        switch action {
        case .generateImage(let prompt), .suggestPrompt(let prompt):
            // Into the bar with a way back (nothing is generated: the bar asks as always).
            session.prompt.offer(prompt, mode: .image, from: .copilot)
            switchMode(.canvas)
        case .generateVideo(let prompt):
            session.prompt.offer(prompt, mode: .video, from: .copilot)
            switchMode(.canvas)
        case .createScene(let name):
            Task {
                if store.stories.isEmpty { await store.createStory(named: "Story 1") }   // i18n:ok: the first story is "Story 1" in both languages, as in ProjectSession.ensureFirstScene
                if let story = store.stories.first, let scene = await store.createScene(named: name, in: story.id) {
                    store.selectedSceneId = scene.id
                }
            }
        case .createShot(let sceneId, let description):
            Task {
                guard let target = store.scenes.contains(where: { $0.id == sceneId }) ? sceneId : await session.ensureFirstScene(),
                      await session.newShot(in: target, name: String(description.prefix(60)), description: description) != nil else { return }
            }
        case .addStickyNote(let text, let color):
            let c = session.canvas.visibleCenter
            session.canvas.add(CanvasNode(type: .stickyNote, x: c.x - 100, y: c.y - 75, width: 200, height: 150,
                                          data: ["text": .string(text), "color": .string(color ?? "yellow")]))
            switchMode(.canvas)
        case .switchView(let view):
            switch view {
            case "storyboard": switchMode(.storyboard)
            case "shotlist", "kanban": switchMode(.shotList)
            default: switchMode(.canvas)
            }
        case .extractPalette(let url):
            Task { paletteResult = try? await session.api.extractPalette(imageURL: url) }
        case .openPanel, .analyzeStoryboard:
            // Opens the tool only; anything paid in it (the shot analysis) is its own click there.
            guard let name = action.commandName, let command = WorkflowCommand(rawValue: name) else { return }
            runCommand(command)
        case .navigate, .autoLayout, .other, .siblingCall, .audioConsentRequired, .audioAnalysisRequest, .answerChecked:
            return
        }
        session.copilot.markExecuted(message, index: index)
    }
}

private struct PaletteBox: Identifiable { let colors: [PaletteColor]; var id: String { colors.map(\.hex).joined() } }
