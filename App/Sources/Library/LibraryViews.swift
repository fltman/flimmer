import SwiftUI
import SparkKit

extension LibraryEntity.Kind {
    var title: String {
        switch self {
        case .character: L("screenplayCast.kind.character")
        case .location: L("screenplayCast.kind.location")
        case .prop: L("screenplayCast.kind.prop")
        }
    }
    var plural: String {
        switch self {
        case .character: L("screenplayCast.kind.characters")
        case .location: L("screenplayCast.kind.locations")
        case .prop: L("screenplayCast.kind.props")
        }
    }
    /// "Ny karaktär": the library's add button and the sheet it opens.
    var newTitle: String {
        switch self {
        case .character: L("library.new.character")
        case .location: L("library.new.location")
        case .prop: L("library.new.prop")
        }
    }
    /// The add button's help when no image is selected on the canvas.
    var newHelpWithoutReference: String {
        switch self {
        case .character: L("library.new.help.character")
        case .location: L("library.new.help.location")
        case .prop: L("library.new.help.prop")
        }
    }
    /// The add button's help when an image is selected (it becomes the reference).
    var newHelpWithReference: String {
        switch self {
        case .character: L("library.new.helpWithReference.character")
        case .location: L("library.new.helpWithReference.location")
        case .prop: L("library.new.helpWithReference.prop")
        }
    }
    /// "Redigera karaktär": the edit sheet's title.
    var editTitle: String {
        switch self {
        case .character: L("library.edit.title.character")
        case .location: L("library.edit.title.location")
        case .prop: L("library.edit.title.prop")
        }
    }
    /// The Namn i manuset field's prompt: a cue for a character, a heading's place for a location.
    var scriptNamePrompt: String {
        switch self {
        case .character: L("library.field.scriptName.prompt.character")
        case .location: L("library.field.scriptName.prompt.location")
        case .prop: L("library.field.scriptName.prompt.prop")
        }
    }
    /// "Inga karaktärer": the empty list's title.
    var emptyTitle: String {
        switch self {
        case .character: L("library.empty.character")
        case .location: L("library.empty.location")
        case .prop: L("library.empty.prop")
        }
    }
    /// How to add the first one, under `emptyTitle`.
    var emptyHint: String {
        switch self {
        case .character: L("library.empty.hint.character")
        case .location: L("library.empty.hint.location")
        case .prop: L("library.empty.hint.prop")
        }
    }
    var icon: String {
        switch self {
        case .character: "person.fill"
        case .location: "mappin.and.ellipse"
        case .prop: "cube.fill"
        }
    }
}

/// A pending "define this image as a character/location/prop" request from the canvas.
struct DefineEntityRequest: Identifiable {
    let id = UUID()
    var kind: LibraryEntity.Kind
    var referenceURL: String?
    var suggestedName: String
}

/// Inspector listing the project library.
struct LibraryInspector: View {
    let session: ProjectSession
    @Environment(AppSession.self) private var app
    @State private var kind: LibraryEntity.Kind = .character
    @State private var define: DefineEntityRequest?
    @State private var editing: LibraryEntity?
    @State private var pendingDelete: LibraryEntity?
    /// Id of the entity whose detail (reference images, states) replaces the list.
    @State private var detail: String?

    var body: some View {
        if let detail {
            EntityDetailView(session: session, entityId: detail) { self.detail = nil }
        } else {
            list
        }
    }

    private var list: some View {
        let library = session.library
        return VStack(spacing: 0) {
            // The add button lives in the panel (not the window toolbar), so it is only there
            // while the library shows and sits next to what it adds to.
            HStack(spacing: 8) {
                // action: library.flikarnaRollfigurerPlatserRekvisita
                Picker(L("common.type"), selection: $kind) {
                    ForEach(LibraryEntity.Kind.allCases, id: \.self) { Label($0.plural, systemImage: $0.icon).tag($0) }
                }
                .sparkSegmented()
                .labelsHidden()
                // action: library.nyEntitet
                Button(kind.newTitle, systemImage: "plus") {
                    let url = session.canvas.selectedImages.first?.url
                    define = DefineEntityRequest(kind: kind, referenceURL: url, suggestedName: "")
                }
                .labelStyle(.iconOnly)
                .disabled(!session.canEdit)
                .help(session.canvas.selectedImages.isEmpty ? kind.newHelpWithoutReference
                                                            : kind.newHelpWithReference)
            }
            .padding(10)
            if let notice = session.libraryEditor.notice {
                LibraryNoticeLine(session: session, notice: notice) { detail = $0 }
            }

            // action: library.lasaEntiteterNamnBeskrivningReferenser
            List {
                ForEach(library.entities(of: kind)) { entity in
                    row(entity)
                        .contextMenu {
                            // action: library.visaDetaljOchGaTillbaka
                            Button(L("library.showDetail")) { detail = entity.id }
                            // action: library.redigeraNamnOchBeskrivning
                            Button(L("library.menu.edit")) { editing = entity }
                            // action: library.infogaNamnIPrompten
                            Button(L("library.insertMention", entity.name)) { insertMention(entity.name) }
                            if session.canvas.selectedImages.count == 1, let url = session.canvas.selectedImages.first?.url {
                                // action: library.laggTillMarkeradBildSom
                                Button(L("library.addSelectedAsReference")) {
                                    Task { await session.libraryEditor.addReference(url: url, to: entity.id, undoManager: session.undo.production) }
                                }
                                .disabled(!session.canEdit || session.libraryEditor.isWorking(entity.id))
                            }
                            Divider()
                            // action: library.raderaEntitetGarInteAtt
                            Button(L("library.menu.delete"), role: .destructive) { pendingDelete = entity }
                                .disabled(!session.canEdit)
                        // action: library.infogaNamnIPrompten
                        }
                        // action: library.draEntitetTillCanvasen
                        .onTapGesture(count: 2) { insertMention(entity.name) }
                        .canvasLibraryDrag(entity, session: session)
                }
            }
            .overlay {
                if library.entities(of: kind).isEmpty {
                    ContentUnavailableView {
                        Label(kind.emptyTitle, systemImage: kind.icon)
                    } description: {
                        Text(kind.emptyHint)
                    }
                }
            }

            if let error = library.lastError {
                StatusLabel(.error, UserFacingError.message(for: error))
                    .font(.callout)
                    .padding(8)
            }
        }
        .appSheet(item: $define) { DefineEntitySheet(session: session, request: $0) }
        .appSheet(item: $editing) { EditEntitySheet(session: session, entity: $0) }
        .confirmDelete($pendingDelete, title: { ConfirmText.delete($0.name, fallback: $0.kind.title.lowercased()) },
                       message: L("library.delete.message")) { entity in
            Task { await library.delete(entity.id) }
        }
    }

    private func row(_ entity: LibraryEntity) -> some View {
        HStack(spacing: 10) {
            Group {
                if let path = session.library.thumbnailURL(for: entity) {
                    PanelThumbnail(availability: session.missingMedia.availability(url: path), shown: path,
                                   resolveURL: { app.api.resolveMediaURL($0) }) { Color.secondary.opacity(0.15) }
                } else {
                    Image(systemName: entity.kind.icon).foregroundStyle(.secondary)
                }
            }
            .frame(width: 40, height: 40)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(entity.name).font(.headline)
                if let d = entity.description, !d.isEmpty {
                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                let refs = entity.referenceAssetIds.count
                let states = entity.states?.count ?? 0
                if refs + states > 0 {
                    Text([refs > 0 ? L("library.row.references", count: refs) : nil,
                          states > 0 ? L("library.row.states", count: states) : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            // action: library.visaDetaljOchGaTillbaka
            Button(L("library.row.show", entity.name), systemImage: "chevron.right") { detail = entity.id }
                .labelStyle(.iconOnlyHitTarget)
                .buttonStyle(.borderless)
                .help(L("library.row.show.help"))
                .accessibilityIdentifier("library.row.detail")
        }
        .padding(.vertical, 2)
        .help(L("library.row.help", entity.name))
    }

    private func insertMention(_ name: String) {
        session.prompt.insertMention(name)
    }
}

/// What the library's last change did, where the library is: "Lagd till som referens för
/// Anna" with Visa (the character) and Ångra while it is the last step, or why it failed.
struct LibraryNoticeLine: View {
    let session: ProjectSession
    let notice: LibraryEditor.Notice
    let show: (String) -> Void

    var body: some View {
        let editor = session.libraryEditor
        HStack(spacing: 8) {
            StatusLabel(notice.isError ? .error : .success, notice.text, prominent: false)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("library.notice.text")
            Spacer(minLength: 0)
            if let id = notice.entityId, !notice.isError {
                // action: library.visaDetaljOchGaTillbaka
                Button(L("library.notice.show")) { show(id) }
                    .sparkLinkButton()
                    .accessibilityIdentifier("library.notice.show")
            }
            if editor.canUndo(notice, undoManager: session.undo.production) {
                // action: library.taBortReferensbild, library.redigeraNamnOchBeskrivning
                Button(L("library.notice.undo")) { session.undo.production.undo() }
                    .sparkLinkButton()
                    .accessibilityIdentifier("library.notice.undo")
            }
            // action: chrome.stangUtanAndring
            Button(L("common.close"), systemImage: "xmark") { editor.dismissNotice() }
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                .accessibilityIdentifier("library.notice.close")
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.bottom, 6)
    }
}

struct DefineEntitySheet: View {
    let session: ProjectSession
    @State var request: DefineEntityRequest
    @Environment(AppSession.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var working = false

    var body: some View {
        Form {
            // action: library.nyEntitet
            Picker(L("common.type"), selection: $request.kind) {
                ForEach(LibraryEntity.Kind.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
            FormTextField(L("common.name"), text: $name, width: nil)
            FormTextArea(L("library.field.description"), text: $description, prompt: L("library.field.description.prompt"), lines: 2...5)
            if let url = request.referenceURL.flatMap({ app.api.resolveMediaURL($0) }) {
                LabeledContent(L("library.field.referenceImage")) {
                    PanelThumbnail(availability: session.missingMedia.availability(url: request.referenceURL), shown: request.referenceURL,
                                   resolveURL: { _ in url }, fills: false) { ProgressView() }
                        .frame(maxHeight: 120)
                        .clipShape(.rect(cornerRadius: 6))
                }
            }
            if let error = session.library.lastError {
                StatusLabel(.error, UserFacingError.message(for: error))
            }
        }
        .formStyle(.grouped)
        .onAppear { name = request.suggestedName; session.library.lastError = nil }
        .toolSheetForm(request.kind.newTitle, size: .small) {
            // action: library.nyEntitet
            ToolSheetFormActions(confirmTitle: L("common.create"), isDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty,
                                 isWorking: working) {
                working = true
                Task {
                    let created = await session.library.create(
                        request.kind, name: name.trimmingCharacters(in: .whitespaces),
                        description: description.isEmpty ? nil : description, referenceURL: request.referenceURL)
                    working = false
                    if created != nil { dismiss() }
                }
            }
        }
    }
}

/// Closes when the save went through, like `DefineEntitySheet`; a refusal stays in the sheet
/// with the reason. The change is one step ("Byt namn på ”Anna”").
struct EditEntitySheet: View {
    let session: ProjectSession
    let entity: LibraryEntity
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var scriptName = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    /// Namn i manuset, only for a server that keeps it (an older one refuses the field).
    private var offersScriptName: Bool { session.library.scriptNameSupported }
    /// What would be sent: trimmed, one line; `""` clears it.
    private var typedScriptName: String { LibraryEntity.normalizedScriptName(scriptName) }
    private var scriptNameTooLong: Bool { typedScriptName.count > LibraryEntity.scriptNameMaxLength }

    var body: some View {
        Form {
            FormTextField(L("common.name"), text: $name, width: nil)
                .focused($nameFocused)
            if offersScriptName {
                // action: library.redigeraNamnOchBeskrivning
                FormTextField(L("library.field.scriptName"), text: $scriptName, prompt: entity.kind.scriptNamePrompt, width: nil,
                              identifier: "library.edit.scriptName")
                    .help(L("library.field.scriptName.help"))
                if scriptNameTooLong {
                    StatusLabel(.error, L("library.field.scriptName.tooLong", Localization.number(Double(LibraryEntity.scriptNameMaxLength))))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            FormTextArea(L("library.field.description"), text: $description, prompt: L("library.field.description.prompt"), lines: 3...8)
            if let error { StatusLabel(.error, error).fixedSize(horizontal: false, vertical: true) }
        }
        .formStyle(.grouped)
        // The first field has the focus.
        .defaultFocus($nameFocused, true)
        .onAppear { name = entity.name; description = entity.description ?? ""; scriptName = entity.scriptName ?? "" }
        .toolSheetForm(entity.kind.editTitle, size: .small) {
            // action: library.redigeraNamnOchBeskrivning
            ToolSheetFormActions(isDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty || scriptNameTooLong, isWorking: working) {
                guard !working else { return }
                working = true
                Task {
                    defer { working = false }
                    let changedScriptName = offersScriptName && typedScriptName != (entity.screenplayName ?? "")
                    if await session.libraryEditor.update(entity.id,
                                                          name: name != entity.name ? name : nil,
                                                          description: description != (entity.description ?? "") ? description : nil,
                                                          scriptName: changedScriptName ? typedScriptName : nil,
                                                          undoManager: session.undo.production) {
                        dismiss()
                    } else {
                        error = session.library.lastError.map { UserFacingError.message(for: $0) } ?? L("library.edit.notSaved")
                    }
                }
            }
        }
    }
}
