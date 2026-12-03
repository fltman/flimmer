import SwiftUI
import SparkKit

/// AI rewrite of the open script: one scene or the selected passage with an instruction (`rewrite`), or a
/// conversation about the whole script (`rewrite-chat`). Both are paid and never change the
/// script by themselves: results open a preview that applies through the live session.
struct ScriptRewritePanel: View {
    enum Mode: Hashable { case scene, chat }

    let api: APIClient
    let projectId: String
    /// For the prices in the confirmations.
    let workspaceId: String
    let scriptId: String
    let session: ScreenplaySession
    /// The editor selection, for rewriting just the marked passage.
    let cursor: ScreenplayEditorCursor
    /// The project window's drafts: the instruction and the message outlive a switch of tools.
    let drafts: DraftBook
    /// The script's tool memory: the suggestion and the conversation outlive a switch of tools,
    /// and a rewrite that lands after the switch is kept.
    let memory: ScreenplayToolMemory
    /// The app's own figures for a message (AssistantFacts): what the answer is checked against.
    var facts: @MainActor () -> AssistantFacts? = { nil }
    @State private var mode: Mode = .scene
    private var useSelection: Bool {
        get { memory.rewriteUsesSelection }
        nonmutating set { memory.rewriteUsesSelection = newValue }
    }
    /// The selection the suggestion was made for; it replaces exactly that passage.
    private var rewrittenSelection: ScreenplaySelection? {
        get { memory.rewrittenSelection }
        nonmutating set { memory.rewrittenSelection = newValue }
    }
    private var sceneId: Int? {
        get { memory.rewriteSceneId }
        nonmutating set { memory.rewriteSceneId = newValue }
    }
    private var rewritten: String? {
        get { memory.rewritten }
        nonmutating set { memory.rewritten = newValue }
    }
    private var turns: [RewriteChatTurn] {
        get { memory.rewriteTurns }
        nonmutating set { memory.rewriteTurns = newValue }
    }
    /// A rewrite or a message on its way, also one started before the panel was switched away.
    private var busy: Bool { memory.isRunning("rewrite") || memory.isRunning("rewriteChat") }
    private var error: String? {
        get { memory.errors["rewrite"] }
        nonmutating set { memory.errors["rewrite"] = newValue }
    }
    @State private var proposal: ScriptChangeProposal?
    @State private var confirmClear = false
    /// Both modes are paid: asked before each rewrite and each message.
    @State private var paid = PaidActionPresenter()

    private var instructionTarget: DraftTarget { .rewriteInstruction(scriptId: scriptId) }
    private var chatTarget: DraftTarget { .rewriteChat(scriptId: scriptId) }
    private var instruction: String { drafts[instructionTarget] }
    private var message: String { drafts[chatTarget] }
    private var scenes: [ScreenplaySceneRange] { ScreenplaySceneRange.scenes(in: session.blocks) }
    private var selectedScene: ScreenplaySceneRange? { scenes.first { $0.id == sceneId } ?? scenes.first }

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker(L("scriptRewrite.mode"), selection: $mode) {
                Text(L("scriptRewrite.mode.scene")).tag(Mode.scene)
                Text(L("scriptRewrite.mode.chat")).tag(Mode.chat)
            }
            .sparkSegmented().labelsHidden().padding(10)
            Divider()
            switch mode {
            case .scene: scenePane
            case .chat: chatPane
            }
        }
        .appSheet(item: $proposal) { ApplyScriptChangeSheet(api: api, scriptId: scriptId, session: session, proposal: $0) }
        .confirmDestructive(L("scriptRewrite.clear.title"), isPresented: $confirmClear,
                            message: L("scriptRewrite.clear.message"), actionTitle: L("scriptRewrite.clear.action")) { memory.clearRewriteChat() }
        .paidConfirmation(paid)
    }

    /// The text "Skriv om" sends: the marked passage or the chosen scene.
    private var rewriteSource: String {
        if useSelection { return selectionText }
        return selectedScene.map(sceneText) ?? ""
    }

    private func askRewrite() {
        let text = rewriteSource
        guard session.canEdit, !busy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        paid.ask(.rewrite(characters: text.count, instructionCharacters: instruction.count, workspaceId: workspaceId)) {
            Task { await rewriteScene() }
        }
    }

    private func askChat() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard session.canEdit, !text.isEmpty, !busy else { return }
        let script = ScreenplayText.plainText(from: session.blocks).count
        let history = turns.reduce(0) { $0 + $1.content.count }
        paid.ask(.rewriteChatMessage(characters: text.count, scriptCharacters: script, historyCharacters: history,
                                     workspaceId: workspaceId)) {
            Task { await sendChat() }
        }
    }

    // MARK: Scene rewrite

    private var scenePane: some View {
        Form {
            Section {
                // action: script.skrivOmScenEllerMarkering
                Toggle(L("scriptRewrite.onlySelection"), isOn: Binding(get: { useSelection }, set: { useSelection = $0; rewritten = nil }))
                    .disabled(!cursor.hasSelection && !useSelection)
                    .help(L("scriptRewrite.onlySelection.help"))
                    // In a grouped form the title stands beside the switch and is not its spoken name.
                    .accessibilityLabel(L("scriptRewrite.onlySelection"))
                    .accessibilityIdentifier("screenplay.rewrite.selection")
                // action: script.skrivOmScenEllerMarkering
                Picker(L("scriptRewrite.scene"), selection: Binding(get: { selectedScene?.id }, set: { sceneId = $0; rewritten = nil })) {
                    ForEach(scenes) { Text($0.heading).lineLimit(1).tag(Optional($0.id)) }
                }
                .disabled(useSelection)
                // The form shows "Scen" beside the menu; VoiceOver gets it from here.
                .accessibilityLabel(L("scriptRewrite.scene"))
                .accessibilityIdentifier("scriptRewrite.scene")
                FormTextArea(L("scriptRewrite.instruction"), text: Binding(get: { drafts[instructionTarget] }, set: { drafts[instructionTarget] = $0 }), prompt: L("scriptRewrite.instruction.prompt"), lines: 2...5)
                HStack {
                    // action: script.skrivOmScenEllerMarkering
                    Button(L("scriptRewrite.rewrite"), systemImage: "wand.and.stars") { askRewrite() }
                        .accessibilityIdentifier("scriptRewrite.rewrite")
                        .disabled(busy || !session.canEdit || (useSelection ? !cursor.hasSelection : selectedScene == nil)
                                  || instruction.trimmingCharacters(in: .whitespaces).isEmpty)
                    if busy { ProgressView().controlSize(.small) }
                }
                PaidNote(text: L("scriptRewrite.paidNote"))
                TextPriceLine(.llm(.script, inputCharacters: 0, outputCharacters: 0), workspaceId: workspaceId)
                ToolError(message: error)
            }
            if useSelection {
                let original = selectionText
                if let rewritten {
                    Section(L("scriptRewrite.suggestion")) {
                        Text(rewritten).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        VStack(alignment: .leading) {
                            // action: script.ersattMarkeringenMedForslaget
                            Button(L("scriptRewrite.replaceSelection"), systemImage: "text.badge.checkmark") { replaceSelection(with: rewritten) }
                                .disabled(!session.canEdit)
                                .accessibilityIdentifier("screenplay.rewrite.replaceSelection")
                            // action: script.kopieraForslag
                            Button(L("common.copy"), systemImage: "doc.on.doc") { copy(rewritten) }
                        }
                    }
                }
                Section(L("scriptRewrite.selectedText", count: original.count)) {
                    Text(original.isEmpty ? L("scriptRewrite.nothingSelected") : original)
                        .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else if let scene = selectedScene {
                let original = sceneText(scene)
                if let rewritten {
                    Section(L("scriptRewrite.suggestion")) {
                        Text(rewritten).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        // Stacked: side by side they are wider than the inspector's narrowest width.
                        VStack(alignment: .leading) { proposalButtons(rewritten, scene: scene) }
                    }
                }
                Section(L("scriptRewrite.currentScene", count: original.count)) {
                    Text(original).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func proposalButtons(_ rewritten: String, scene: ScreenplaySceneRange) -> some View {
        // action: script.forhandsvisaOchErsattScen
        Button(L("scriptRewrite.previewAndReplace"), systemImage: "text.badge.checkmark") {
            proposal = ScriptChangeProposal(title: L("scriptRewrite.proposal.title", scene.heading),
                                            blocks: ScreenplayText.blocks(fromFountain: rewritten),
                                            defaultPlacement: .scene(scene.id))
        }
        .disabled(!session.canEdit)
        // action: script.kopieraForslag
        Button(L("common.copy"), systemImage: "doc.on.doc") { copy(rewritten) }
    }
    private func sceneText(_ scene: ScreenplaySceneRange) -> String {
        let blocks = session.blocks
        guard scene.range.upperBound <= blocks.count else { return "" }
        return ScreenplayText.plainText(from: Array(blocks[scene.range]))
    }

    private var selectionText: String { ScreenplayText.plainText(from: cursor.selectedBlocks()) }

    /// Puts the suggestion in place of the passage it was written for (undoable in the editor).
    private func replaceSelection(with text: String) {
        guard let wanted = rewrittenSelection, cursor.selection == wanted else {
            error = L("scriptRewrite.selectionChanged")
            return
        }
        if cursor.insert(ScreenplayText.blocks(fromFountain: text), actionName: L("screenplay.step.useRewrite")) {
            rewritten = nil
            rewrittenSelection = nil
            useSelection = false
        } else {
            error = L("scriptRewrite.cannotChange")
        }
    }

    /// The suggestion lands in the script's memory, also when the panel was switched away meanwhile.
    private func rewriteScene() async {
        error = nil
        let memory = memory, api = api, projectId = projectId, instruction = instruction
        do {
            let text: String
            if useSelection {
                text = selectionText
                rewrittenSelection = cursor.selection
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            } else {
                guard let scene = selectedScene else { return }
                text = sceneText(scene)
            }
            guard text.count <= ScreenplayAnalysisLimits.rewriteText else {
                throw ScreenplayAnalysisError.tooLong(limit: ScreenplayAnalysisLimits.rewriteText)
            }
            memory.rewritten = try await memory.run("rewrite", message: nil) {
                try await api.rewriteScreenplay(projectId: projectId, text: text, instruction: instruction, clientRunId: $0)
            }
        } catch is ScreenplayToolMemory.AlreadyRunning {
        } catch { memory.errors["rewrite"] = UserFacingError.message(for: error) }
    }

    // MARK: Chat

    private var chatPane: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if turns.isEmpty {
                            Text(L("scriptRewrite.chat.intro"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(turns) { turn in bubble(turn).id(turn.id) }
                        if busy { HStack { ProgressView().controlSize(.small); Text(L("scriptRewrite.chat.thinking")).foregroundStyle(.secondary) } }
                    }
                    .padding(10)
                }
                .onChange(of: turns.count) { proxy.scrollTo(turns.last?.id, anchor: .bottom) }
            }
            ToolError(message: error).padding(.horizontal, 10)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom) {
                    TextField(L("scriptRewrite.chat.message.spoken"), text: Binding(get: { drafts[chatTarget] }, set: { drafts[chatTarget] = $0 }), prompt: Text(L("scriptRewrite.chat.prompt")), axis: .vertical)
                        .followsAccessibilityValue(Binding(get: { drafts[chatTarget] }, set: { drafts[chatTarget] = $0 }))
                        .labelsHidden()
                        .lineLimit(1...5).textFieldStyle(.plain)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)) }
                        .onSubmit { askChat() }
                    // action: script.omskrivningschattenSkicka
                    Button(L("comments.send"), systemImage: "arrow.up.circle.fill") { askChat() }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).font(.title2)
                        .disabled(busy || !session.canEdit || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help(L("scriptRewrite.chat.send.help"))
                    Menu {
                        // action: script.rensaOmskrivningschatten
                        Button(L("scriptRewrite.chat.clear"), systemImage: "trash", role: .destructive) { confirmClear = true }
                            .disabled(turns.isEmpty)
                    } label: { Label(L("shotInspector.more"), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(L("shotInspector.more"))
                }
                PaidNote(text: L("scriptRewrite.chat.paidNote", count: ScreenplayText.plainText(from: session.blocks).count))
                TextPriceLine(.assistant(.dramaturg, inputCharacters: 0, outputCharacters: 0), workspaceId: workspaceId)
            }
            .padding(10)
        }
    }

    @ViewBuilder private func bubble(_ turn: RewriteChatTurn) -> some View {
        let mine = turn.role == .user
        VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
            Text(Localization.markdown(turn.content)).sparkMarkdownLinks()   // the model's own words: Markdown, never a catalog key
                .textSelection(.enabled)
                .padding(8)
                .background(mine ? Color.sparkAccentFill.opacity(0.18) : Color.secondary.opacity(0.12), in: .rect(cornerRadius: 10))
            if !mine, let checked = turn.checked {
                ForEach(checked.notices, id: \.self) { line in
                    StatusLabel(.info, line, prominent: false).font(.caption)
                        .accessibilityIdentifier("rewriteChat.withheld")
                }
            }
            if !mine {
                let fences = ScreenplayText.fencedBlocks(in: turn.content)
                ForEach(Array(fences.enumerated()), id: \.offset) { i, fence in
                    HStack {
                        // action: script.forhandsvisaChattensForslag
                        Button(fences.count > 1 ? L("scriptRewrite.preview.numbered", Localization.number(Double(i + 1))) : L("scriptRewrite.preview"),
                               systemImage: "text.badge.checkmark") {
                            proposal = ScriptChangeProposal(title: L("scriptRewrite.chat.proposal.title"), blocks: ScreenplayText.blocks(fromFountain: fence))
                        }
                        .disabled(!session.canEdit)
                        // action: script.kopieraForslag
                        Button(L("common.copy"), systemImage: "doc.on.doc") { copy(fence) }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    /// The message stays in the field until the reply came (then the turn is added and the
    /// field empties, unless more was written meanwhile); a failure leaves it, with the reason.
    private func sendChat() async {
        guard !busy, let send = drafts.beginSend(chatTarget) else { return }
        let memory = memory, api = api, projectId = projectId, drafts = drafts
        let history = memory.rewriteTurns
        let script = ScreenplayText.plainText(from: session.blocks), facts = facts()
        memory.errors["rewrite"] = nil
        do {
            // The question goes with the run's marker: a reply fetched later is shown with it.
            let reply = try await memory.run("rewriteChat", message: send.text) {
                try await api.rewriteChatTurn(projectId: projectId, scriptContent: script,
                                              userMessage: send.text, history: history, facts: facts, clientRunId: $0)
            }
            memory.rewriteTurns += [RewriteChatTurn(role: .user, content: send.text), reply]
            drafts.confirm(send)
        } catch {
            let message = UserFacingError.message(for: error)
            memory.errors["rewrite"] = message
            drafts.fail(send, message: message)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
