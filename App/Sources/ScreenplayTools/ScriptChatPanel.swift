import SwiftUI
import UniformTypeIdentifiers
import SparkKit

struct ScriptChatPanel: View {
    enum Tab: Hashable { case chat, structure, attachments }

    let api: APIClient
    let projectId: String
    /// For the price in the confirmation before each message.
    var workspaceId: String?
    var canEdit = true
    /// The open script, for inserting ```screenplay suggestions (optional).
    var session: ScreenplaySession?
    var scriptId: String?
    /// Called after the assistant's tools changed the project (reload the shot structure).
    var onProjectChanged: (() -> Void)?
    /// The project window's writer (`InspectorContext.writer`): its conversation, its stream and
    /// its draft outlive a switch of tools.
    let writer: ScriptChatModel
    private var model: ScriptChatModel? { writer }
    @State private var tab: Tab = .chat
    @State private var confirmClear = false
    @State private var importing = false
    @State private var proposal: ScriptChangeProposal?
    @State private var pendingDelete: ScriptChatAttachment?
    /// Every message is a paid LLM call: asked before each send (or not, for the rest of the session).
    @State private var paid = PaidActionPresenter()

    /// The app's own figures for a message (AssistantFacts): what the answer is checked against.
    var facts: @MainActor () -> AssistantFacts? = { nil }

    init(api: APIClient, projectId: String, workspaceId: String? = nil, canEdit: Bool = true, session: ScreenplaySession? = nil,
         scriptId: String? = nil, writer: ScriptChatModel, facts: @escaping @MainActor () -> AssistantFacts? = { nil },
         onProjectChanged: (() -> Void)? = nil) {
        self.writer = writer
        self.facts = facts
        self.api = api
        self.projectId = projectId
        self.workspaceId = workspaceId
        self.canEdit = canEdit
        self.session = session
        self.scriptId = scriptId
        self.onProjectChanged = onProjectChanged
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                // action: chrome.valjFlik
                Picker(L("scriptChat.show"), selection: $tab) {
                    Text(L("scriptChat.tab.chat")).tag(Tab.chat)
                    Text(L("scriptChat.tab.structure")).tag(Tab.structure)
                    Text(model.map { $0.attachments.isEmpty ? L("scriptChat.tab.attachments")
                                         : L("scriptChat.tab.attachments.count", Localization.number(Double($0.attachments.count))) }
                         ?? L("scriptChat.tab.attachments")).tag(Tab.attachments)
                }
                .sparkSegmented().labelsHidden().fixedSize()
                Spacer()
                Menu {
                    // action: chrome.visaEllerDolj
                    Button(L("scriptChat.refresh"), systemImage: "arrow.clockwise") { Task { await model?.load() } }
                    Divider()
                    // action: script.aiSkribentenRensaHistoriken
                    Button(L("scriptChat.clear"), systemImage: "trash", role: .destructive) { confirmClear = true }
                        .disabled(model?.messages.isEmpty != false)
                } label: { Label(L("scriptChat.more"), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel(L("scriptChat.more"))
            }
            .padding(10)
            Divider()
            if let model {
                switch tab {
                case .chat: chat(model)
                case .structure: StructureTree(stories: model.structure) { ref in
                    model.draft += (model.draft.isEmpty || model.draft.hasSuffix(" ") ? "" : " ") + ref
                    tab = .chat
                }
                case .attachments: attachmentList(model)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            writer.onProjectChanged = onProjectChanged
            writer.facts = facts
            // A turn on its way reads the history itself when it ends.
            if !writer.isStreaming { await writer.load() }
        }
        .confirmationDialog(L("scriptChat.clear.title"), isPresented: $confirmClear, titleVisibility: .visible) {
            // action: script.aiSkribentenRensaHistoriken
            Button(L("scriptChat.clear.action"), role: .destructive) { Task { await model?.clearHistory() } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("scriptChat.clear.message"))
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.attachmentTypes) { result in
            guard case .success(let url) = result else { return }
            attach(url)
        }
        .confirmDelete($pendingDelete, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.attachment")) }) { a in
            Task { await model?.delete(a) }
        }
        .appSheet(item: $proposal) { p in
            if let session, let scriptId { ApplyScriptChangeSheet(api: api, scriptId: scriptId, session: session, proposal: p) }
        }
        .paidConfirmation(paid)
    }

    /// **Paid.** Asks (with the price), then sends the draft.
    private func send(_ model: ScriptChatModel) {
        let text = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEdit, !text.isEmpty, !model.isStreaming else { return }
        let history = model.messages.reduce(0) { $0 + $1.content.count }
        paid.ask(.scriptChatMessage(characters: text.count, historyCharacters: history, workspaceId: workspaceId ?? "")) {
            model.send()
        }
    }

    static let attachmentTypes: [UTType] = ["txt", "md", "pdf", "docx", "rtf", "png", "jpg", "webp", "gif"]
        .compactMap { UTType(filenameExtension: $0) }

    /// Bifoga fil… and Bifoga fler…: SwiftUI's file importer, or in a Debug build started with
    /// `-debugOpenName <name>` the file in debug-save instead of the panel (`DebugFilePanel`, the same
    /// names and refusals as every other panel; compiled away in Release, where the release guard
    /// looks for it). A refused name is as Avbryt in the panel: nothing is attached.
    private func chooseAttachment() {
        #if DEBUG
        if let choice = DebugFilePanel.choice(open: true) {
            if let url = choice { attach(url) }
            return
        }
        #endif
        importing = true
    }

    /// A file the user chose: an image costs an analysis and is asked about first; text is free.
    private func attach(_ url: URL) {
        if ["png", "jpg", "jpeg", "webp", "gif"].contains(url.pathExtension.lowercased()) {
            paid.ask(.imageAnalysis(title: L("scriptChat.uploadImage.title"),
                                    detail: L("scriptChat.uploadImage.detail"), pictures: .attachment,
                                    workspaceId: workspaceId ?? "", needs: .none)) {
                Task { await model?.upload(url) }
            }
        } else {
            Task { await model?.upload(url) }
        }
    }

    // MARK: Chat

    @ViewBuilder private func chat(_ model: ScriptChatModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.items.isEmpty, !model.isStreaming {
                        Text(L("scriptChat.intro"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(model.items) { item in bubble(item).id(item.id) }
                    if let pending = model.pendingUserText {
                        bubble(.init(id: "pending-user", role: .user, text: pending))
                    }
                    if model.isStreaming {
                        VStack(alignment: .leading, spacing: 6) {
                            if !model.streamingText.isEmpty { bubble(.init(id: "stream", role: .assistant, text: model.streamingText)) }
                            // Shown while the turn runs, whether or not the paid dialog was: a change is never made unseen.
                            ScriptChatChangesView(changes: model.streamingChanges)
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(model.streamingTools.isEmpty ? L("scriptChat.writing") : L("scriptChat.runningTools", ScriptChatTranscript.toolSummary(model.streamingTools, running: true)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .id("streaming")
                    } else if !model.unfinishedChanges.isEmpty {
                        ScriptChatChangesView(changes: model.unfinishedChanges, heading: ScriptChatChangeList.unfinishedHeading)
                            .id("unfinished-changes")
                    }
                }
                .padding(10)
            }
            .onChange(of: model.items.count) { proxy.scrollTo(model.items.last?.id, anchor: .bottom) }
            .onChange(of: model.streamingText) { proxy.scrollTo("streaming", anchor: .bottom) }
            .onChange(of: model.streamingChanges.count) { proxy.scrollTo("streaming", anchor: .bottom) }
            .onChange(of: model.unfinishedChanges.count) { proxy.scrollTo("unfinished-changes", anchor: .bottom) }
        }
        VStack(alignment: .leading, spacing: 4) {
            ToolError(message: model.error)
            if let notice = model.notice { StatusLabel(.warning, notice).font(.caption) }
        }
        .padding(.horizontal, 10)
        Divider()
        VStack(alignment: .leading, spacing: 6) {
            let images = model.attachments.filter { $0.kind == .image }
            if !images.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(images) { a in
                            // action: script.aiSkribentenSkickaBetaldVerktygsloop
                            Toggle(a.name, isOn: Binding(get: { model.selectedImageIds.contains(a.id) },
                                                         set: { if $0 { model.selectedImageIds.insert(a.id) } else { model.selectedImageIds.remove(a.id) } }))
                                .toggleStyle(.button).controlSize(.small).lineLimit(1)
                        }
                    }
                }
                .help(L("scriptChat.images.help"))
            }
            // A key that is known to be missing is said before the user writes and sends: the
            // same gate and the same text as the question at "Skicka" (`ProviderKeyGate`).
            // The writer runs on the workspace's text model for the screenplay: the price book has its settings.
            if let missing = ProviderKeyGate.shared.missing(forAction: .scriptChatMessage(characters: 1, historyCharacters: 0, workspaceId: workspaceId ?? ""),
                                                            book: workspaceId.flatMap { PriceBookStore.of(workspaceId: $0).book }) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "key.slash").foregroundStyle(StatusKind.warning.color).accessibilityHidden(true)
                    Text("\(MissingProviderKey.message(missing.providers, subject: L("scriptChat.subject"))) \(missing.detail)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("scriptChat.keyNotice")
            }
            HStack(alignment: .bottom) {
                // action: script.aiSkribentenBifogaFilText
                Button(L("scriptChat.attach"), systemImage: "paperclip") { chooseAttachment() }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .disabled(!canEdit)
                    .help(L("scriptChat.attach.help"))
                TextField(L("scriptChat.message.spoken"), text: Binding(get: { model.draft }, set: { model.draft = $0 }),
                          prompt: Text(L("scriptChat.message.prompt")), axis: .vertical)
                    .followsAccessibilityValue(Binding(get: { model.draft }, set: { model.draft = $0 }))
                    .labelsHidden()
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)) }
                    .onSubmit { send(model) }
                    // The field stays open while a message is on its way: the next can be written.
                    .disabled(!canEdit)
                if model.isStreaming {
                    // action: script.aiSkribentenSkickaBetaldVerktygsloop
                    Button(L("common.cancel"), systemImage: "stop.circle.fill") { model.cancel() }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).font(.title2)
                        .help(L("scriptChat.cancel.help"))
                } else {
                    // action: script.aiSkribentenSkickaBetaldVerktygsloop
                    Button(L("scriptChat.send"), systemImage: "arrow.up.circle.fill") { send(model) }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).font(.title2)
                        .disabled(!canEdit || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help(L("scriptChat.send.help"))
                }
            }
            PaidNote(text: canEdit ? L("scriptChat.paidNote")
                                   : L("scriptChat.readOnly"))
            if canEdit { TextPriceLine(.assistant(.script, inputCharacters: 0, outputCharacters: 0), workspaceId: workspaceId) }
        }
        .padding(10)
    }

    @ViewBuilder private func bubble(_ item: ScriptChatModel.Item) -> some View {
        let mine = item.role == .user
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            if !item.tools.isEmpty {
                Label(ScriptChatTranscript.toolSummary(item.tools, refused: item.refusedTools), systemImage: "wrench.and.screwdriver")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !item.text.isEmpty {
                Text(Localization.markdown(item.text)).sparkMarkdownLinks()   // the model's own words: Markdown, never a catalog key
                    .textSelection(.enabled)
                    .padding(8)
                    .background(mine ? Color.sparkAccentFill.opacity(0.18) : Color.secondary.opacity(0.12), in: .rect(cornerRadius: 10))
                if !mine, session != nil, scriptId != nil {
                    let fences = ScreenplayText.fencedBlocks(in: item.text)
                    ForEach(Array(fences.enumerated()), id: \.offset) { i, fence in
                        // action: script.aiSkribentenForhandsvisaManusforslag
                        Button(fences.count > 1 ? L("scriptChat.previewProposal.numbered", Localization.number(Double(i + 1))) : L("scriptChat.previewProposal"),
                               systemImage: "text.badge.checkmark") {
                            proposal = ScriptChangeProposal(title: L("scriptChat.proposal.title"), blocks: ScreenplayText.blocks(fromFountain: fence))
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(session?.canEdit != true)
                    }
                }
            }
            // Under the answer: what it changed in the project. Nothing extra for an answer that
            // changed nothing, or from a server that sends no list.
            // An interrupted turn (failed or cancelled after it changed something) says so.
            if !mine { ScriptChatChangesView(changes: item.changes, heading: ScriptChatChangeList.heading(interrupted: item.interrupted)) }
            // What Flimmer's checks held back of the answer, in its own words.
            if !mine, let checked = item.checked {
                ForEach(checked.notices, id: \.self) { line in
                    StatusLabel(.info, line, prominent: false).font(.caption)
                        .accessibilityIdentifier("scriptChat.withheld")
                }
            }
            // Changes the message did not ask for: not made. "Gör det" / "Låt bli".
            if !mine, !item.proposals.isEmpty, let model {
                proposals(item.proposals, model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    @ViewBuilder private func proposals(_ proposals: [ScriptChatProposal], model: ScriptChatModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("assistant.proposal.title")).font(.caption.weight(.semibold))
            ForEach(proposals) { proposal in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: proposal.line).font(.caption).lineLimit(3)
                    Spacer(minLength: 4)
                    switch proposal.state {
                    case .pending:
                        // action: script.aiSkribentenGorDetLat
                        Button(L("assistant.proposal.apply")) { Task { await model.decide(proposal, apply: true) } }
                            .sparkProminentButton()
                            .disabled(!canEdit || model.deciding.contains(proposal.id))
                            .accessibilityIdentifier("scriptChat.proposal.apply")
                        // action: script.aiSkribentenGorDetLat
                        Button(L("assistant.proposal.dismiss")) { Task { await model.decide(proposal, apply: false) } }
                            .disabled(!canEdit || model.deciding.contains(proposal.id))
                            .accessibilityIdentifier("scriptChat.proposal.dismiss")
                    case .applied:
                        StatusLabel(.success, L("assistant.proposal.applied"), prominent: false).font(.caption)
                    case .dismissed:
                        Text(L("assistant.proposal.dismissed")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scriptChat.proposals")
    }

    // MARK: Attachments

    @ViewBuilder private func attachmentList(_ model: ScriptChatModel) -> some View {
        List {
            ForEach(model.attachments) { a in
                HStack {
                    Image(systemName: Self.icon(a.kind)).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(a.name).lineLimit(1)
                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(a.sizeBytes), countStyle: .file)) · \(a.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    // action: script.aiSkribentenTaBortBilaga
                    Button(L("scriptChat.attachment.remove"), systemImage: "trash", role: .destructive) { pendingDelete = a }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).disabled(!canEdit)
                        .help(L("scriptChat.attachment.remove"))
                }
            }
        }
        .overlay {
            if model.attachments.isEmpty {
                ContentUnavailableView(L("scriptChat.attachments.empty.title"), systemImage: "paperclip",
                                       description: Text(L("scriptChat.attachments.empty.text")))
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                ToolError(message: model.error)
                // action: script.aiSkribentenBifogaFilText
                Button(L("scriptChat.attachMore"), systemImage: "plus") { chooseAttachment() }.buttonStyle(.borderless).disabled(!canEdit)
                Text(L("scriptChat.attachments.note"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func icon(_ kind: ScriptChatAttachment.Kind) -> String {
        switch kind {
        case .text: "doc.plaintext"
        case .pdf: "doc.richtext"
        case .docx, .rtf: "doc.text"
        case .image: "photo"
        }
    }
}

/// "Ändrade:" and one line per change the AI writer made, under its answer. One element for
/// VoiceOver, which reads the heading, the number of changes and every line.
struct ScriptChatChangesView: View {
    let changes: [ScriptChatChange]
    var heading = ScriptChatChangeList.heading

    var body: some View {
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Label(heading, systemImage: "pencil.line").font(.caption.weight(.semibold))
                ForEach(Array(ScriptChatChangeList.lines(changes).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(.secondary)
            // Not selectable: selectable text must not carry a label of its own (SelectableTextLabelTests).
            .padding(.leading, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ScriptChatChangeList.spoken(changes, heading: heading))
            .accessibilityIdentifier("scriptChat.changes")
        }
    }
}

/// The project tree the assistant works on (stories → scenes → shots).
struct StructureTree: View {
    let stories: [StructureStory]
    /// Inserts a reference into the chat draft.
    var insert: (String) -> Void

    var body: some View {
        List {
            ForEach(stories) { story in
                DisclosureGroup {
                    ForEach(story.scenes) { scene in
                        DisclosureGroup {
                            ForEach(scene.shots) { shot in
                                row(shot.name, detail: [shot.shotType, shot.duration.map { "\($0.formatted()) s" }].compactMap { $0 }.joined(separator: " · "),
                                    icon: "camera", ref: L("scriptChat.ref.shot", shot.name, scene.name))
                            }
                        } label: {
                            row(scene.name, detail: [scene.intExt, scene.timeOfDay, L("count.shots.app", count: scene.shots.count)].compactMap { $0 }.joined(separator: " · "),
                                icon: "film", ref: L("scriptChat.ref.scene", scene.name))
                        }
                    }
                } label: {
                    row(story.name, detail: L("count.scenes.app", count: story.scenes.count), icon: "book", ref: L("scriptChat.ref.story", story.name))
                }
            }
        }
        .overlay {
            if stories.isEmpty {
                ContentUnavailableView(L("scriptChat.structure.empty.title"), systemImage: "list.bullet.indent",
                                       description: Text(L("scriptChat.structure.empty.text")))
            }
        }
        .safeAreaInset(edge: .bottom) {
            Text(L("scriptChat.structure.hint")).font(.caption).foregroundStyle(.secondary).padding(8)
        }
    }

    private func row(_ name: String, detail: String, icon: String, ref: String) -> some View {
        HStack {
            Label(name, systemImage: icon).lineLimit(1)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(.rect)
        // action: script.aiSkribentenSkickaBetaldVerktygsloop
        .onTapGesture(count: 2) { insert(ref) }
        // action: script.aiSkribentenSkickaBetaldVerktygsloop
        .contextMenu { Button(L("scriptChat.insertReference")) { insert(ref) } }
    }
}
