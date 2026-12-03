import SwiftUI
import SparkKit

/// Project team chat (live over the event socket). An alert message pops up for everyone in the project.
struct TeamChatPanel: View {
    let session: ProjectSession
    @Environment(WorkspaceActivity.self) private var activity: WorkspaceActivity?
    /// Project members' names, for @-completion and highlighting.
    @State private var memberNames: [String] = []
    @State private var mentionIndex = 0
    @State private var loadingOlder = false
    @FocusState private var inputFocused: Bool

    /// The draft and its alert switch live in the session (`DraftBook`): a tab switch in the
    /// side panel throws this view away, not what was written.
    private var draft: String {
        get { session.drafts[.teamChat] }
        nonmutating set { session.drafts[.teamChat] = newValue }
    }
    private var alert: Bool {
        get { session.drafts.flags[.teamChat] ?? false }
        nonmutating set { session.drafts.flags[.teamChat] = newValue ? true : nil }
    }
    private var sending: Bool { session.drafts.isSending(.teamChat) }
    private var mentionQuery: String? { ChatMentions.query(in: draft) }
    private var mentionSuggestions: [String] {
        mentionQuery.map { ChatMentions.suggestions(for: $0, names: memberNames) } ?? []
    }

    var body: some View {
        // On this Mac alone there is nobody to chat with.
        if session.api.isLocal {
            CollaborationNotice(title: L("teamChat.title"), detail: L("teamChat.localNotice"))
        } else {
            chat
        }
    }

    private var chat: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L("teamChat.title"), systemImage: "bubble.left.and.bubble.right").font(.headline)
                Spacer()
            }
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                List {
                    if !session.chatReachedStart, !session.teamChat.isEmpty {
                        // action: sheets.teamchattVisaAldre
                        Button {
                            Task { loadingOlder = true; await session.loadOlderTeamChat(); loadingOlder = false }
                        } label: {
                            if loadingOlder { ProgressView().controlSize(.small) } else { Text(L("teamChat.loadOlder")) }
                        }
                        .sparkLinkButton()
                        .frame(maxWidth: .infinity)
                        .disabled(loadingOlder)
                        .accessibilityIdentifier("chat.loadOlder")
                    }
                    ForEach(session.teamChat) { m in
                        let mentionsMe = ChatMentions.mentions(session.userName, in: m.content) && m.userId != session.userId
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(m.userName).font(.caption.bold())
                                Text(m.createdAt, format: .dateTime.hour().minute()).font(.caption2).foregroundStyle(.secondary)
                                if m.isAlert {
                                    StatusSymbol(.warning, label: L("teamChat.alertMark")).font(.caption)
                                }
                                if mentionsMe {
                                    Image(systemName: "at").foregroundStyle(Color.sparkAccent).font(.caption)
                                        .accessibilityLabel(L("teamChat.mentionsYou"))
                                }
                            }
                            Text(highlighted(m.content)).textSelection(.enabled)
                        }
                        .id(m.id)
                        .listRowBackground(m.isAlert ? StatusKind.warning.wash : mentionsMe ? Color.sparkAccent.opacity(0.10) : nil)
                    }
                }
                .overlay { if session.teamChat.isEmpty { ContentUnavailableView(L("teamChat.empty"), systemImage: "bubble.left.and.bubble.right") } }
                .onChange(of: session.teamChat.last?.id) { proxy.scrollTo(session.teamChat.last?.id, anchor: .bottom) }
                .onAppear { proxy.scrollTo(session.teamChat.last?.id, anchor: .bottom) }
            }
            Divider()
            if !mentionSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(mentionSuggestions.enumerated()), id: \.element) { i, name in
                        // action: sheets.teamchattSkickaMeddelandeMed
                        Button { complete(name) } label: {
                            Label(name, systemImage: "at")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(i == clampedIndex ? Color.sparkAccent.opacity(0.18) : .clear)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("chat.mention.\(i)")
                    }
                }
                .padding(.vertical, 4)
                Divider()
            }
            HStack {
                // Not a warning about the message: the switch that sends it as an alert, which pops up for
                // everyone in the project with the warning's triangle (ProjectScreen's chatAlert), so the
                // switch shows the same mark. A system toggle button: pressed while it is on.
                // action: sheets.teamchattSkickaSomLarm
                Toggle(isOn: Binding(get: { alert }, set: { alert = $0 })) { Label(L("teamChat.sendAsAlert"), systemImage: StatusKind.warningSymbol).labelStyle(.iconOnly) }
                    .toggleStyle(.button)
                    .help(L("teamChat.sendAsAlert.help"))
                    .accessibilityLabel(L("teamChat.sendAsAlert"))
                TextField(alert ? L("teamChat.alertPlaceholder") : L("teamChat.placeholder"), text: Binding(get: { draft }, set: { draft = $0 }), axis: .vertical)
                    .followsAccessibilityValue(Binding(get: { draft }, set: { draft = $0 }))
                    .lineLimit(1...4).textFieldStyle(.plain)
                    .focused($inputFocused)
                    .accessibilityLabel(alert ? L("teamChat.alert.spoken") : L("teamChat.message.spoken"))
                    // action: sheets.teamchattSkickaMeddelandeMed
                    .onSubmit {
                        if let name = mentionSuggestions[safe: clampedIndex] { complete(name) } else { send() }
                    }
                    .onKeyPress(.downArrow) { moveMention(1) }
                    .onKeyPress(.upArrow) { moveMention(-1) }
                    .onChange(of: mentionQuery) { mentionIndex = 0 }
                    .accessibilityIdentifier("chat.input")
                if sending {
                    // Within 100 ms, and no second message: the text stays in the field until it arrived.
                    ProgressView().controlSize(.small)
                        .help(L("drafts.sending"))
                        .accessibilityLabel(L("drafts.sending"))
                } else {
                    // action: sheets.teamchattSkickaMeddelandeMed
                    Button(L("teamChat.send"), systemImage: "arrow.up.circle.fill") { send() }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).font(.title2)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(10)
            if let error = session.drafts.error(for: .teamChat) {
                StatusLabel(.error, L("drafts.notSent", error)).font(.caption)
                    .padding(.horizontal, 10).padding(.bottom, 8)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("chat.notSent")
            }
        }
        .task { await session.loadTeamChat() }
        .task {
            let members = (try? await session.api.projectMembers(session.project.id)) ?? []
            memberNames = members.map(\.user.displayName)
        }
        .onAppear { activity?.chatVisible(session.project.id) }
        .onDisappear { activity?.chatVisible(nil) }
    }

    private var clampedIndex: Int { min(mentionIndex, max(mentionSuggestions.count - 1, 0)) }

    private func moveMention(_ step: Int) -> KeyPress.Result {
        guard !mentionSuggestions.isEmpty else { return .ignored }
        mentionIndex = (clampedIndex + step + mentionSuggestions.count) % mentionSuggestions.count
        return .handled
    }

    private func complete(_ name: String) {
        draft = ChatMentions.complete(draft, with: name)
        inputFocused = true
    }

    /// The message with `@Name` of project members in the accent colour.
    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for range in ChatMentions.mentionRanges(in: text, names: memberNames) {
            guard let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].foregroundColor = Color.sparkAccent
            result[lower..<upper].font = .body.weight(.semibold)
        }
        return result
    }

    /// The text stays in the field until the server took it; then it is emptied, unless more
    /// was written meanwhile. A second Return while it is on its way does nothing.
    private func send() {
        let session = session
        let isAlert = alert
        Task { await session.drafts.send(.teamChat) { text in try await session.deliverChat(text, alert: isAlert) } }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Server-rendered storyboard PDF, saved with a save panel.
struct StoryboardPDFSheet: View {
    let session: ProjectSession
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var dialogue = true
    @State private var details = true
    @State private var columns = 2
    @State private var scenes: Set<String> = []
    @State private var busy = false
    @State private var error: String?
    /// The PDF just saved: said with Visa i Finder (`ExportedFileNotice`), never opened by itself.
    @State private var exported: URL?
    /// What the server left out of it (`SkippedMedia.picturesNote`), said under it.
    @State private var skipped: String?

    var body: some View {
        Form {
            FormTextField(L("storyboard.pdf.title"), text: $title, prompt: session.project.name, width: 240)
            // action: sheets.exporteraStoryboardPdf
            Toggle(L("storyboard.pdf.dialogue"), isOn: $dialogue)
            // action: sheets.exporteraStoryboardPdf
            Toggle(L("storyboard.pdf.shotDetails"), isOn: $details)
            // action: sheets.exporteraStoryboardPdf
            Picker(L("storyboard.pdf.columns"), selection: $columns) { Text(verbatim: "2").tag(2); Text(verbatim: "3").tag(3) }.sparkSegmented()
            Section(L("storyboard.pdf.scenes")) {
                ForEach(session.store.scenes) { ref in
                    // action: sheets.exporteraStoryboardPdf
                    Toggle(ref.scene.name, isOn: Binding(get: { scenes.contains(ref.id) },
                                                         set: { if $0 { scenes.insert(ref.id) } else { scenes.remove(ref.id) } }))
                }
            }
            if let error { StatusLabel(.error, error) }
            // action: sheets.visaPdfEnIFinder
            if let exported { ExportedFileNotice(file: exported) }
            if exported != nil, let skipped {
                StatusLabel(.warning, skipped).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear { scenes = Set(session.store.scenes.map(\.id)) }
        .exportPreflightQuestion(session.exportPreflight, host: ExportPreflightHost.storyboardPDF)
        .toolSheetForm(L("storyboard.pdf.sheetTitle"), subtitle: L("storyboard.pdf.subtitle"), size: .small) {
            // action: sheets.exporteraStoryboardPdf
            ToolSheetFormActions(confirmTitle: L("storyboard.exportPDF"), isDisabled: scenes.isEmpty, isWorking: busy) {
                Task { await export() }
            }
        }
    }

    private func export() async {
        busy = true; defer { busy = false }
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? session.project.name : title
        let chosen = session.store.scenes.map(\.id).filter(scenes.contains)
        // Before anything is made: how many files are missing, and the choice to go on.
        guard await session.confirmExport(.storyboardPDF, sceneIds: chosen, host: ExportPreflightHost.storyboardPDF) else { return }
        do {
            let all = Set(session.store.scenes.map(\.id))
            let pdf = try await session.api.storyboardPDF(projectId: session.project.id, title: name, includeDialogue: dialogue,
                                                           includeShotDetails: details, columns: columns,
                                                           sceneIds: scenes == all ? nil : session.store.scenes.map(\.id).filter(scenes.contains))
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = "\(name) storyboard.pdf"
            guard let url = panel.chosenURL() else { return }
            try pdf.data.write(to: url)
            skipped = SkippedMedia.picturesNote(pdf.skippedPictures)
            // Said in the sheet with Visa i Finder; Preview or Finder opens only on the user's press
            // (it used to open the PDF in the default app by itself).
            error = nil
            exported = url
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }
}

/// Per-shot reference board: notes, links and images (e.g. from the canvas selection).
struct ReferencePinsSection: View {
    let session: ProjectSession
    let shotId: String
    @Environment(AppSession.self) private var app
    @State private var pins: [ReferencePin] = []
    @State private var title = ""
    @State private var link = ""
    @State private var error: String?
    @State private var deleteTarget: ReferencePin?
    @State private var editTarget: ReferencePin?

    var body: some View {
        if pins.isEmpty {
            Text(L("referencePins.empty")).foregroundStyle(.secondary)
        }
        // action: sheets.referenstavlanLasaOchOppnaEn
        ForEach(pins) { pin in
            HStack(alignment: .top) {
                if pin.type == .image, let url = pin.url.flatMap(URL.init(string:)) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.1) }
                        .frame(width: 64, height: 40).clipShape(.rect(cornerRadius: 4))
                } else {
                    Image(systemName: pin.type == .url ? "link" : "note.text").frame(width: 64)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading) {
                    if pin.type == .url, let url = pin.url.flatMap(URL.init(string:)) {
                        // action: sheets.referenstavlanLasaOchOppnaEn
                        SparkLink(pin.title, destination: url)
                    } else {
                        Text(pin.title)
                    }
                    if let d = pin.description, !d.isEmpty { Text(d).font(.caption).foregroundStyle(.secondary) }
                    if let tags = pin.tags, !tags.isEmpty {
                        Text(tags.map { "#\($0)" }.joined(separator: " ")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let hex = pin.color, let color = NSColor(hex: hex) {
                    Circle().fill(Color(nsColor: color)).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(.separator))
                        .help(L("referencePins.moodColor.spoken", hex))
                        .accessibilityLabel(L("referencePins.moodColor.spoken", hex))
                }
                Spacer()
                // action: sheets.referenstavlanRedigera
                Button(L("referencePins.edit"), systemImage: "pencil") { editTarget = pin }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(L("referencePins.edit.help"))
                    .disabled(!session.canEdit)
                    .accessibilityIdentifier("referencePin.edit")
                // action: sheets.referenstavlanTaBort
                Button(L("referencePins.remove"), systemImage: "xmark.circle", role: .destructive) { deleteTarget = pin }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(L("referencePins.remove.help"))
            }
        }
        // action: sheets.referenstavlanOrdnaOm
        .onMove { from, to in
            var ids = pins.map(\.id); ids.move(fromOffsets: from, toOffset: to)
            Task { if let list = try? await session.api.reorderReferencePins(shotId: shotId, ids: ids) { pins = list } }
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(L("referencePins.titleOrNote"), text: $title, prompt: Text(L("referencePins.titleOrNote")))
                    .followsAccessibilityValue($title)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await addNote() } }
                TextField(L("referencePins.link"), text: $link, prompt: Text(L("referencePins.link.prompt")))
                    .followsAccessibilityValue($link)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)
                    .onSubmit { Task { await addNote() } }
            }
            HStack {
                // action: sheets.referenstavlanNyAnteckningEllerLank
                Button(L("common.add")) { Task { await addNote() } }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                // action: sheets.referenstavlanMarkeradeBilder
                Button(L("referencePins.addSelected"), systemImage: "photo.badge.plus") { Task { await addSelection() } }
                    .disabled(session.canvas.selectedImages.isEmpty)
                    .help(L("referencePins.addSelected.help"))
                Spacer()
            }
        }
        .confirmDelete($deleteTarget, title: { ConfirmText.delete($0.title, fallback: L("confirm.delete.thing.reference")) }) { pin in
            Task { await remove(pin) }
        }
        .appSheet(item: $editTarget) { pin in
            ReferencePinEditSheet(api: session.api, pin: pin) { updated in
                if let i = pins.firstIndex(where: { $0.id == updated.id }) { pins[i] = updated }
            }
        }
        if let error { StatusLabel(.error, error).font(.caption) }
        Color.clear.frame(height: 0).task { pins = (try? await session.api.referencePins(shotId: shotId)) ?? [] }
    }

    private func addNote() async {
        let t = title.trimmingCharacters(in: .whitespaces)
        let l = link.trimmingCharacters(in: .whitespaces)
        do {
            let pin = try await session.api.addReferencePin(shotId: shotId, type: l.isEmpty ? .note : .url, title: t,
                                                            url: l.isEmpty ? nil : (l.contains("://") ? l : "https://\(l)"), description: nil)
            pins.append(pin)
            title = ""; link = ""; error = nil
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func addSelection() async {
        for node in session.canvas.selectedImages {
            guard let url = node.url.flatMap({ app.api.resolveMediaURL($0)?.absoluteString }) else { continue }
            do {
                let pin = try await session.api.addReferencePin(shotId: shotId, type: .image,
                                                                title: node.prompt ?? node.data["filename"]?.stringValue ?? L("referencePins.imageFallback"),
                                                                url: url, description: nil)
                pins.append(pin)
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }

    private func remove(_ pin: ReferencePin) async {
        do {
            try await session.api.deleteReferencePin(shotId: shotId, id: pin.id)
            pins.removeAll { $0.id == pin.id }
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

/// Edit a reference pin in place (title, description, tags, mood colour; the link for link pins).
struct ReferencePinEditSheet: View {
    let api: APIClient
    let pin: ReferencePin
    let saved: (ReferencePin) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var tags = ""
    @State private var link = ""
    @State private var hasColor = false
    @State private var color = Color.sparkAccent
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            FormTextField(L("referencePins.field.title"), text: $title, width: nil)
            if pin.type == .url { FormTextField(L("referencePins.link"), text: $link, prompt: "https://…", width: nil) }
            FormTextArea(L("referencePins.field.description"), text: $description, lines: 2...5)
            FormTextField(L("referencePins.field.tags"), text: $tags, prompt: L("referencePins.tags.prompt"), width: nil)
            // action: sheets.referenstavlanRedigera
            Toggle(L("referencePins.moodColor"), isOn: $hasColor)
                .accessibilityIdentifier("referencePin.hasColor")
            if hasColor {
                // action: sheets.referenstavlanRedigera
                ColorPicker(L("referencePins.color"), selection: $color, supportsOpacity: false)
                    .accessibilityIdentifier("referencePin.color")
            }
            if let error { StatusLabel(.error, error) }
        }
        .formStyle(.grouped)
        .onAppear {
            title = pin.title
            description = pin.description ?? ""
            tags = (pin.tags ?? []).joined(separator: ", ")
            link = pin.url ?? ""
            if let hex = pin.color, let ns = NSColor(hex: hex) { hasColor = true; color = Color(nsColor: ns) }
        }
        .toolSheetForm(L("referencePins.edit"), size: .small) {
            ToolSheetFormActions(isDisabled: title.trimmingCharacters(in: .whitespaces).isEmpty, isWorking: working) {
                Task { await save() }
            }
        }
    }

    private func save() async {
        working = true; defer { working = false }
        let newTags = PaletteHex.tags(from: tags)
        let newColor = hasColor ? NSColor(color).hexString : nil
        let l = link.trimmingCharacters(in: .whitespaces)
        do {
            let updated = try await api.updateReferencePin(
                shotId: pin.shotId, id: pin.id,
                title: title.trimmingCharacters(in: .whitespaces),
                description: description != (pin.description ?? "") ? PatchField(description.isEmpty ? nil : description) : nil,
                tags: newTags != (pin.tags ?? []) ? newTags : nil,
                // Turning the mood colour off clears it.
                color: newColor != pin.color ? PatchField(newColor) : nil,
                url: pin.type == .url && !l.isEmpty && l != pin.url ? (l.contains("://") ? l : "https://\(l)") : nil)
            saved(updated)
            dismiss()
        } catch { self.error = UserFacingError.message(for: error) }
    }
}
