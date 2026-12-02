import SwiftUI
import SparkKit

/// Detail of one library entity inside the Bibliotek inspector: its reference images (which
/// can be removed again) and its states – a costume, a location by night, a broken prop –
/// each with its own description and reference images.
struct EntityDetailView: View {
    let session: ProjectSession
    let entityId: String
    let close: () -> Void
    @Environment(AppSession.self) private var app
    @State private var editing: LibraryEntity?
    @State private var newState = false
    @State private var editingState: LibraryEntity.State?
    @State private var pendingStateDelete: LibraryEntity.State?
    @State private var pendingReference: PendingReference?

    /// A reference image about to be removed, from the entity itself or from one of its states.
    struct PendingReference: Identifiable {
        let assetId: String
        var stateId: String?
        var id: String { (stateId ?? "entity") + assetId }
    }

    private var entity: LibraryEntity? { session.library.entities.first { $0.id == entityId } }
    private var selectedImageURL: String? {
        session.canvas.selectedImages.count == 1 ? session.canvas.selectedImages.first?.url : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // action: library.visaDetaljOchGaTillbaka
                Button(L("entityDetail.back"), systemImage: "chevron.left", action: close)
                    .labelStyle(.iconOnlyHitTarget)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("library.detail.back")
                VStack(alignment: .leading, spacing: 1) {
                    Text(entity?.name ?? "").font(.headline).lineLimit(1)
                    Text(entity?.kind.title ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let entity {
                    // action: library.redigeraNamnOchBeskrivning
                    Button(L("library.menu.edit"), systemImage: "pencil") { editing = entity }
                        .labelStyle(.iconOnlyHitTarget)
                        .buttonStyle(.borderless)
                        .disabled(!session.canEdit)
                        .help(L("entityDetail.edit.help"))
                        .accessibilityIdentifier("library.detail.edit")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            Divider()

            if let entity {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let cue = entity.screenplayName {
                            // Namn i manuset: what the screenplay calls the entry (its cue, a heading's place).
                            LabeledContent(L("library.field.scriptName")) {
                                Text(cue).textSelection(.enabled)
                            }
                            .font(.callout)
                            .help(L("library.field.scriptName.help"))
                            .accessibilityIdentifier("library.detail.scriptName")
                        }
                        if let d = entity.description, !d.isEmpty {
                            Text(d).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        references(entity)
                        states(entity)
                        if let notice = session.libraryEditor.notice, notice.entityId == entityId {
                            LibraryNoticeLine(session: session, notice: notice) { _ in }
                        } else if let error = session.library.lastError {
                            StatusLabel(.error, UserFacingError.message(for: error))
                                .font(.callout)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView(L("entityDetail.gone"), systemImage: "questionmark.folder")
            }
        }
        .task(id: (entity?.states?.flatMap(\.referenceAssetIds).count ?? 0) + (entity?.referenceAssetIds.count ?? 0)) {
            await session.library.resolveReferences(of: entityId)
        }
        .appSheet(item: $editing) { EditEntitySheet(session: session, entity: $0) }
        .appSheet(isPresented: $newState) {
            EntityStateSheet(session: session, entityId: entityId, state: nil, referenceURL: selectedImageURL)
        }
        .appSheet(item: $editingState) {
            EntityStateSheet(session: session, entityId: entityId, state: $0, referenceURL: nil)
        }
        .confirmDelete($pendingStateDelete, title: { ConfirmText.delete($0.label, fallback: L("confirm.delete.thing.state")) },
                       message: L("entityDetail.deleteState.message")) { state in
            Task { await session.library.deleteState(state.id) }
        }
        .confirmDelete($pendingReference, title: { _ in L("entityDetail.removeReference.title") },
                       message: L("entityDetail.removeReference.message")) { ref in
            Task {
                if let stateId = ref.stateId {
                    await session.libraryEditor.removeStateReference(assetId: ref.assetId, from: stateId, undoManager: session.undo.production)
                } else {
                    await session.libraryEditor.removeReference(assetId: ref.assetId, from: entityId, undoManager: session.undo.production)
                }
            }
        }
    }

    // MARK: Sections

    private func references(_ entity: LibraryEntity) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("entityDetail.references")).font(.subheadline.weight(.semibold))
                Spacer()
                if let url = selectedImageURL, session.canEdit {
                    // action: library.laggTillMarkeradBildSom
                    Button(L("entityDetail.addSelected"), systemImage: "plus") {
                        Task { await session.libraryEditor.addReference(url: url, to: entity.id, undoManager: session.undo.production) }
                    }
                    .controlSize(.small)
                    .disabled(session.libraryEditor.isWorking(entity.id))
                    .accessibilityIdentifier("library.detail.addReference")
                }
            }
            if entity.referenceAssetIds.isEmpty {
                Text(L("entityDetail.references.empty"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                thumbnails(entity.referenceAssetIds, stateId: nil)
            }
        }
    }

    private func states(_ entity: LibraryEntity) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("entityDetail.states")).font(.subheadline.weight(.semibold))
                Spacer()
                // action: library.nyttTillstand
                Button(L("entityDetail.newState"), systemImage: "plus") { newState = true }
                    .controlSize(.small)
                    .disabled(!session.canEdit)
                    .accessibilityIdentifier("library.detail.newState")
            }
            if entity.sortedStates.isEmpty {
                Text(L("entityDetail.states.empty"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(entity.sortedStates) { state in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(state.label).font(.callout.weight(.medium))
                        Spacer(minLength: 4)
                        Menu {
                            // action: library.redigeraTillstand
                            Button(L("library.menu.edit")) { editingState = state }
                            if let url = selectedImageURL {
                                // action: library.laggMarkeradBildTillEtt
                                Button(L("library.addSelectedAsReference")) {
                                    Task { await session.libraryEditor.addStateReference(url: url, to: state.id, undoManager: session.undo.production) }
                                }
                            }
                            Divider()
                            // action: library.raderaTillstand
                            Button(L("library.menu.delete"), role: .destructive) { pendingStateDelete = state }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .disabled(!session.canEdit)
                        .accessibilityLabel(L("entityDetail.state.actions", state.label))
                        .accessibilityIdentifier("library.state.menu")
                    }
                    if let d = state.description, !d.isEmpty {
                        Text(d).font(.caption).foregroundStyle(.secondary)
                    }
                    if !state.referenceAssetIds.isEmpty { thumbnails(state.referenceAssetIds, stateId: state.id) }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            }
        }
    }

    private func thumbnails(_ assetIds: [String], stateId: String?) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64, maximum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(assetIds, id: \.self) { assetId in
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let path = session.library.assetURLs[assetId] {
                            PanelThumbnail(availability: session.missingMedia.availability(assetId: assetId, url: path), shown: path,
                                           resolveURL: { app.api.resolveMediaURL($0) }) { Color.secondary.opacity(0.15) }
                        } else {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(minWidth: 64, maxWidth: .infinity, minHeight: 64, maxHeight: 64)
                    .background(.quaternary)
                    .clipShape(.rect(cornerRadius: 6))
                    if session.canEdit {
                        // action: library.taBortReferensbild, library.taBortTillstandetsReferensbild
                        Button(L("entityDetail.reference.remove"), systemImage: "xmark.circle.fill") {
                            pendingReference = PendingReference(assetId: assetId, stateId: stateId)
                        }
                        .labelStyle(.iconOnlyHitTarget)
                        .buttonStyle(.plain)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.primary, .regularMaterial)
                        .padding(3)
                        .help(L("entityDetail.reference.remove.help"))
                        .accessibilityIdentifier("library.reference.remove")
                    }
                }
                .contextMenu {
                    // action: library.taBortReferensbild, library.taBortTillstandetsReferensbild
                    Button(L("entityDetail.reference.removeMenu"), role: .destructive) {
                        pendingReference = PendingReference(assetId: assetId, stateId: stateId)
                    }
                    .disabled(!session.canEdit)
                }
            }
        }
    }
}

/// Create or edit a state of an entity.
struct EntityStateSheet: View {
    let session: ProjectSession
    let entityId: String
    let state: LibraryEntity.State?
    /// The selected canvas image, offered as the first reference of a new state.
    let referenceURL: String?
    @Environment(AppSession.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var description = ""
    @State private var useReference = true
    @State private var working = false

    var body: some View {
        Form {
            FormTextField(L("common.name"), text: $label, prompt: L("entityDetail.state.name.prompt"), width: nil)
            FormTextArea(L("library.field.description"), text: $description, prompt: L("entityDetail.state.description.prompt"),
                         lines: 2...5)
            if state == nil, let url = referenceURL.flatMap({ app.api.resolveMediaURL($0) }) {
                // action: library.nyttTillstand
                Toggle(L("entityDetail.state.useReference"), isOn: $useReference)
                if useReference {
                    PanelThumbnail(availability: session.missingMedia.availability(url: referenceURL), shown: referenceURL,
                                   resolveURL: { _ in url }, fills: false) { ProgressView() }
                        .frame(maxHeight: 110)
                        .clipShape(.rect(cornerRadius: 6))
                }
            }
            if let error = session.library.lastError {
                StatusLabel(.error, UserFacingError.message(for: error))
            }
        }
        .formStyle(.grouped)
        .onAppear {
            label = state?.label ?? ""
            description = state?.description ?? ""
            session.library.lastError = nil
        }
        .toolSheetForm(state == nil ? L("entityDetail.newState") : L("entityDetail.editState"), size: .small) {
            // action: library.nyttTillstand, library.redigeraTillstand
            ToolSheetFormActions(confirmTitle: state == nil ? L("common.create") : L("common.save"),
                                 isDisabled: label.trimmingCharacters(in: .whitespaces).isEmpty, isWorking: working) {
                working = true
                Task {
                    let name = label.trimmingCharacters(in: .whitespaces)
                    if let state {
                        await session.libraryEditor.updateState(state.id, label: name, description: description,
                                                                undoManager: session.undo.production)
                    } else {
                        await session.library.addState(to: entityId, label: name,
                                                       description: description.isEmpty ? nil : description,
                                                       referenceURL: useReference ? referenceURL : nil)
                    }
                    working = false
                    if session.library.lastError == nil { dismiss() }
                }
            }
        }
    }
}
