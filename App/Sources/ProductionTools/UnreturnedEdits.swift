import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers
import SparkKit

/// The working copies of this project's pictures and sound that were being edited in another
/// app (Glimmer, Jämmer, Photoshop) and hold work that never came back to Flimmer: a save
/// made after Flimmer had quit or crashed, or one whose upload failed (`LinkedEditStore`).
///
/// They are found when the project opens and whenever a link ends with its copy kept, shown
/// in a notice above the project (`UnreturnedEditsNotice`) and, for as long as they exist,
/// under Arkiv › Redigeringar som inte kom tillbaka… (`UnreturnedEditsSheet`). Nothing is
/// uploaded or removed until the user chooses to.
@MainActor
@Observable
final class UnreturnedEditsModel {
    private(set) var items: [UnreturnedEdit] = []
    /// The ones being fetched in right now, by id.
    private(set) var working: Set<String> = []
    /// What the last action did, or why it could not.
    var message: String?
    /// The notice was closed; the list stays under Arkiv. A new unreturned edit shows it again.
    var noticeHidden = false

    @ObservationIgnored private weak var session: ProjectSession?
    @ObservationIgnored private let jammer: JammerEditController
    @ObservationIgnored private let store: LinkedEditStore
    /// The timeline's clip ids, read once when the timeline has not been opened yet; nil: not known.
    @ObservationIgnored private var clipIds: Set<String>?
    /// Versions fetched in: kept so that a failing undo can still say so.
    @ObservationIgnored private var returned: [LinkedImageVersions] = []

    /// An upload that ended after its link had (the project was closed and opened again
    /// while a save was on its way): the list and the timeline are read again.
    @ObservationIgnored nonisolated(unsafe) private var lateUploads: (any NSObjectProtocol)?

    init(session: ProjectSession, jammer: JammerEditController, store: LinkedEditStore = .standard) {
        self.session = session
        self.jammer = jammer
        self.store = store
        let projectId = session.project.id
        lateUploads = NotificationCenter.default.addObserver(forName: ExternalEditLink.uploadEndedAfterLink, object: nil, queue: .main) { [weak self] note in
            guard let record = note.userInfo?["record"] as? LinkedEditRecord, record.projectId == projectId else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.lateUploadEnded(record) }
            }
        }
    }

    deinit {
        if let lateUploads { NotificationCenter.default.removeObserver(lateUploads) }
    }

    private func lateUploadEnded(_ record: LinkedEditRecord) async {
        guard let session else { return }
        if record.kind == .audio { try? await session.timelineAudio.load(api: session.api, projectId: session.project.id) }
        await refresh()
    }

    /// The name shown for a picture: the node's label, else the name its file came with,
    /// else the working copy's (`CanvasNode.linkedEditName`).
    static func name(of node: CanvasNode, file: URL) -> String { node.linkedEditName(workingCopy: file) }

    /// Reads the list from disk (hashing the files, so not on the main thread).
    func refresh() async {
        guard let session else { return }
        let store = store, projectId = session.project.id
        var found = await Task.detached(priority: .utility) { store.unreturned(projectId: projectId) }.value
        // An upload that was cut off (Flimmer quit while it ran) may have arrived: the server
        // is asked (free requests) before such a copy is listed, and it is never uploaded blindly.
        if found.contains(where: \.uploadInDoubt) {
            let api = session.api, canvas = session.canvas
            found = await LinkedEditArrival.settle(found) { edit in
                try await LinkedEditArrival.check(edit, api: api, nodeURL: edit.record.nodeId.flatMap { canvas.nodesByID[$0]?.url })
            }
        }
        if found.contains(where: { $0.record.kind == .audio }), session.timelineAudio.tracks.isEmpty, clipIds == nil {
            // Free; only to say whether the clip is still there.
            clipIds = (try? await session.api.audioTracks(projectId: projectId)).map { Set($0.map(\.id)) }
        }
        if !Set(found.map(\.id)).isSubset(of: Set(items.map(\.id))) { noticeHidden = false }
        items = found
    }

    /// Whether the picture or clip the edit belongs to is still in the project. A clip counts
    /// as there when the timeline could not be read: fetching it in then says what is wrong.
    func targetExists(_ item: UnreturnedEdit) -> Bool {
        guard let session else { return false }
        return item.targetExists(hasNode: { session.canvas.nodesByID[$0] != nil }, hasClip: { id in
            if session.timelineAudio.track(id) != nil { return true }
            if !session.timelineAudio.tracks.isEmpty { return false }
            return clipIds?.contains(id) ?? true
        })
    }

    func actions(for item: UnreturnedEdit) -> [UnreturnedEdit.Action] {
        UnreturnedEdit.actions(targetExists: targetExists(item), canEdit: session?.canEdit == true)
    }

    var canEdit: Bool { session?.canEdit == true }

    /// What the notice above the project shows now.
    var noticeContent: UnreturnedEdit.NoticeContent {
        UnreturnedEdit.noticeContent(items, message: message, hidden: noticeHidden)
    }

    /// ⌘Z goes to the canvas only while the canvas has the keyboard, and pressing a button in
    /// the notice does not give it that: after a picture has come back the canvas takes it,
    /// when it is the mode showing and no text is being typed.
    private func giveTheCanvasTheKeyboard() {
        guard let window = NSApp.mainWindow, !(window.firstResponder is NSText), let root = window.contentView else { return }
        func find(_ view: NSView) -> CanvasNSView? {
            if let canvas = view as? CanvasNSView { return canvas }
            for child in view.subviews { if let canvas = find(child) { return canvas } }
            return nil
        }
        if let canvas = find(root) { window.makeFirstResponder(canvas) }
    }

    /// L("unreturned.fetch"): the file goes up as the save would have: a new version of the picture, or a
    /// new take of the clip. One undo step; the original is never overwritten.
    func fetch(_ item: UnreturnedEdit) async {
        guard let session, session.canEdit, !working.contains(item.id) else { return }
        working.insert(item.id)
        defer { working.remove(item.id) }
        let name = item.record.originalName
        var item = item
        if item.doubt == .unchecked {
            // The server is asked again now; without an answer nothing is uploaded.
            await refresh()
            guard let now = items.first(where: { $0.id == item.id }) else {
                message = L("unreturned.alreadyArrived", name)
                return
            }
            item = now
        }
        do {
            switch item.record.kind {
            case .image:
                let versions = try await UnreturnedEditReturn.image(item, api: session.api, canvas: session.canvas,
                                                                    workspaceId: session.project.workspaceId, projectId: session.project.id)
                versions.onError = { [weak self] error in self?.message = L("photoshop.undoError", String(describing: error)) }
                returned.append(versions)
                message = L("unreturned.fetchedImage", name)
                giveTheCanvasTheKeyboard()
            case .audio:
                guard let clipId = item.record.clipId else { throw UnreturnedEditReturn.Failure.wrongKind }
                if session.timelineAudio.track(clipId) == nil {
                    try await session.timelineAudio.load(api: session.api, projectId: session.project.id)
                }
                guard let clip = session.timelineAudio.track(clipId) else { throw UnreturnedEditReturn.Failure.targetGone }
                let takes = try await UnreturnedEditReturn.audio(item, clip: clip, projectId: session.project.id, editing: session.api,
                                                                 undoManager: session.undo.shots) { jammer.wire($0, clipId: clipId) }
                jammer.keep(takes)
                // The half-placed take of a cut-off upload was taken off the server: read the timeline again.
                if case .unfinished = item.doubt { try? await session.timelineAudio.load(api: session.api, projectId: session.project.id) }
                message = L("unreturned.fetchedTake", name)
            }
        } catch {
            message = L("unreturned.fetchFailed", name, UserFacingError.message(for: error))
        }
        await refresh()
    }

    /// L("unreturned.reveal").
    func reveal(_ item: UnreturnedEdit) {
        // activation: the user's press (the list's Visa i Finder)
        NSWorkspace.shared.activateFileViewerSelecting([item.file])
    }

    /// L("unreturned.discard"): the working copy and its record are removed (the view asks first).
    func discard(_ item: UnreturnedEdit) async {
        LinkedEditStore.remove(entry: LinkedEditStore.entry(of: item.file))
        message = L("unreturned.discarded", item.record.originalName)
        await refresh()
    }

    /// L("unreturned.saveAs"): a copy of the file where the user chooses. The working copy stays until
    /// it is thrown away.
    func saveAs(_ item: UnreturnedEdit) {
        let panel = NSSavePanel()
        let ext = item.file.pathExtension
        panel.nameFieldStringValue = SiblingRoundTrip.marked(item.record.originalName, by: item.record.editor.displayName) + (ext.isEmpty ? "" : ".\(ext)")
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        panel.canCreateDirectories = true
        guard let destination = panel.chosenURL() else { return }
        do {
            let data = try Data(contentsOf: item.file)
            try data.write(to: destination, options: .atomic)
            message = L("unreturned.savedAs", destination.lastPathComponent)
        } catch {
            message = L("unreturned.saveFailed", error.localizedDescription)
        }
    }
}

// MARK: - One edit

/// One unreturned edit: what it is, when it was last changed, and its three actions.
struct UnreturnedEditRow: View {
    let model: UnreturnedEditsModel
    let item: UnreturnedEdit
    @State private var confirmDiscard = false
    @State private var confirmFetch = false

    private var name: String { item.record.originalName }

    /// "”Hamnen” · senast ändrad 14 nov. 2026 21:14", and what stands in the way of fetching it in.
    private var detail: String {
        var parts = [L("unreturned.quoted", name), L("unreturned.changedAt", item.changedAt.formatted(date: .abbreviated, time: .shortened))]
        if !model.targetExists(item) {
            parts.append(item.missingTargetText)
        } else if !model.canEdit {
            parts.append(L("unreturned.readOnly"))
        } else if let doubt = item.doubtText {
            parts.append(doubt)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: item.record.kind == .image ? "photo" : "waveform")
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            // One element for the two lines, and a text: without the trait it has no role
            // (AXUnknown) and assistive technology cannot tell what it is.
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(item.title)
            .accessibilityValue(detail)
            Spacer(minLength: 8)
            if model.working.contains(item.id) {
                ProgressView().controlSize(.small).accessibilityLabel(L("unreturned.fetching.spoken", name))
            }
            ForEach(model.actions(for: item), id: \.self) { action in
                button(action)
            }
            .disabled(model.working.contains(item.id))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("unreturnedEdit.row")
        // action: sheets.ejAterlamnadeSlang
        .confirmDestructive(L("unreturned.discard.title", name), isPresented: $confirmDiscard,
                            message: L("unreturned.discard.message", item.record.editor.displayName),
                            actionTitle: L("unreturned.discard")) {
            Task { await model.discard(item) }
        }
    }

    @ViewBuilder
    private func button(_ action: UnreturnedEdit.Action) -> some View {
        switch action {
        case .fetch:
            // action: sheets.ejAterlamnadeHamtaIn
            Button(L("unreturned.fetch")) {
                if item.fetchNeedsConfirmation { confirmFetch = true } else { Task { await model.fetch(item) } }
            }
                .help(item.record.kind == .image
                      ? L("unreturned.fetch.image.help")
                      : L("unreturned.fetch.audio.help"))
                .accessibilityLabel(L("unreturned.fetch.spoken", name))
                .accessibilityIdentifier("unreturnedEdit.fetch")
                .confirmationDialog(L("unreturned.fetchAnyway.title", name), isPresented: $confirmFetch, titleVisibility: .visible) {
                    // action: sheets.ejAterlamnadeHamtaIn
                    Button(L("unreturned.fetchAnyway")) { Task { await model.fetch(item) } }
                    // action: chrome.stangUtanAndring
                    Button(L("common.cancel"), role: .cancel) {}
                } message: {
                    Text(L("unreturned.fetchAnyway.message", item.doubtText ?? ""))
                }
        case .saveAs:
            // action: sheets.ejAterlamnadeSparaSom
            Button(L("unreturned.saveAs")) { model.saveAs(item) }
                .help(L("unreturned.saveAs.help"))
                .accessibilityLabel(L("unreturned.saveAs.spoken", name))
                .accessibilityIdentifier("unreturnedEdit.saveAs")
        case .reveal:
            // action: sheets.ejAterlamnadeVisaIFinder
            Button(L("unreturned.reveal")) { model.reveal(item) }
                .help(L("unreturned.reveal.help"))
                .accessibilityLabel(L("unreturned.reveal.spoken", name))
                .accessibilityIdentifier("unreturnedEdit.reveal")
        case .discard:
            // action: sheets.ejAterlamnadeSlang
            Button(L("unreturned.discard"), role: .destructive) { confirmDiscard = true }
                .help(L("unreturned.discard.help"))
                .accessibilityLabel(L("unreturned.discard.spoken", name))
                .accessibilityIdentifier("unreturnedEdit.discard")
        }
    }
}

// MARK: - The notice above the project

/// Shown above the project while it has unreturned edits: never a dialog, nothing is blocked.
/// L("unreturned.hide") closes it for now; the list stays under Arkiv.
///
/// **One line, whatever the number of edits** (and a second for what the last action did):
/// one edit is shown with its actions, several as a count with L("unreturned.showAll"), which opens the
/// list. The room the notice takes is taken from the project's content, and the modes do not
/// all shrink: with a header and one row per edit, two edits in a window of the default
/// height pushed the whole window's content up under the toolbar, in the timeline so far that
/// the notice itself was out of sight (`UnreturnedEdit.noticeContent`).
struct UnreturnedEditsNotice: View {
    let session: ProjectSession
    let showAll: () -> Void

    var body: some View {
        let model = ProductionToolsState.of(session).unreturned
        let content = model.noticeContent
        if content != .nothing {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    switch content {
                    case .row(let item):
                        UnreturnedEditRow(model: model, item: item)
                    case .summary(let count):
                        Label(Self.headline(count), systemImage: "arrow.uturn.backward.circle")
                            .font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        // action: sheets.ejAterlamnadeVisaAlla
                        Button(L("unreturned.showAll"), action: showAll)
                            .help(L("unreturned.showAll.help"))
                            .accessibilityLabel(L("unreturned.showAll.spoken", Localization.number(Double(count))))
                            .accessibilityIdentifier("unreturnedEdit.showAll")
                    case .message, .nothing:
                        Label(Self.headline(0), systemImage: "arrow.uturn.backward.circle")
                            .font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                    }
                    // action: sheets.ejAterlamnadeDoljNotisen
                    NoticeCloseButton(L("unreturned.hide"), help: L("unreturned.hide.help"),
                                      spoken: L("unreturned.hide.spoken"), hint: L("unreturned.hide.hint"),
                                      identifier: "unreturnedEdit.hide") {
                        model.noticeHidden = true
                        model.message = nil
                    }
                }
                if let message = model.message {
                    Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .accessibilityIdentifier("unreturnedEdit.message")
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("unreturned.title"))
            .accessibilityIdentifier("project.unreturnedEdits")
        }
    }

    static func headline(_ count: Int) -> String {
        switch count {
        case 0: L("unreturned.title")
        default: L("unreturned.headline", count: count)
        }
    }
}

// MARK: - The list under Arkiv

/// Arkiv › Redigeringar som inte kom tillbaka…: every unreturned edit of the project, for as
/// long as its working copy exists.
struct UnreturnedEditsSheet: View {
    let session: ProjectSession

    var body: some View {
        let model = ProductionToolsState.of(session).unreturned
        VStack(alignment: .leading, spacing: 0) {
            Text(L("unreturned.list.note"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
            Divider()
            if model.items.isEmpty {
                ContentUnavailableView(L("unreturned.nothing"), systemImage: "checkmark.circle",
                                       description: Text(L("unreturned.nothing.text")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.items) { item in
                    UnreturnedEditRow(model: model, item: item).padding(.vertical, 4)
                }
                .accessibilityLabel(L("unreturned.title"))
            }
            ToolMessage(text: model.message)
        }
        .task { await model.refresh() }
        .toolSheet(L("unreturned.title"), subtitle: session.project.name, size: .medium)
    }
}
