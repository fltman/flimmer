import SwiftUI
import Observation
import SparkKit

/// Comment pins on the canvas. Pins on an image target its asset (`data["assetId"]`);
/// pins on empty canvas target the current scene. Positions are world coordinates.
/// Pins follow the server's `comment:*` events live; they are also reloaded when the event
/// socket reconnects (events sent meanwhile are lost) and every 5 minutes as a fallback.
@MainActor
@Observable
final class CommentPinsModel {
    /// Where a new pin goes. Its text is the window's draft (`DraftBook`, `.newPin`): a click
    /// outside the popover closes it and keeps the draft, shown as the "+" marker.
    struct Composer: Equatable {
        var point: CGPoint
        var target: CommentTarget
    }

    private(set) var pins: [CommentPin] = []
    var composer: Composer?
    /// The new pin's popover is open (false: a kept draft, waiting behind its "+").
    var composerOpen = false
    /// "Släng kommentaren?" is showing.
    var askingDiscard = false
    /// Cluster whose thread popover is open.
    var openClusterId: String?
    var showResolved = false
    var isVisible = true
    private(set) var error: String?
    private(set) var loading = false

    @ObservationIgnored private weak var session: ProjectSession?

    init(session: ProjectSession) { self.session = session }

    var currentUserId: String? { session?.userId }
    /// The window's drafts: the new pin's text and each thread's reply.
    var drafts: DraftBook? { session?.drafts }

    /// The popover closed (a click outside): an empty draft goes with it, one with text stays.
    func composerClosed() {
        composerOpen = false
        guard let drafts else { composer = nil; return }
        if drafts.dismiss(.newPin) == .closed { composer = nil }
    }

    /// Avbryt: an empty draft closes; one with text asks "Släng kommentaren?" first.
    func cancelComposer() {
        if drafts.map({ $0.dismiss(.newPin) == .keptAsDraft }) == true {
            askingDiscard = true
        } else {
            composer = nil
            composerOpen = false
        }
    }

    /// Släng in that question.
    func discardComposer() {
        drafts?.discard(.newPin)
        composer = nil
        composerOpen = false
        askingDiscard = false
    }

    /// Scene of the root canvas: the selected scene, else the first.
    private var sceneId: String? { session.flatMap { $0.store.selectedSceneId ?? $0.store.scenes.first?.id } }

    /// Scene plus the assets of image nodes on the current (sub-)canvas (at most 40).
    var targets: [CommentTarget] {
        guard let session else { return [] }
        var result: [CommentTarget] = []
        if session.canvas.currentCanvasId == nil, let sceneId { result.append(.scene(sceneId)) }
        var seen = Set<String>()
        for node in session.canvas.visibleNodes where node.type == .image {
            guard let id = node.data["assetId"]?.stringValue, seen.insert(id).inserted else { continue }
            result.append(.asset(id))
            if result.count >= 41 { break }
        }
        return result
    }

    func visiblePins() -> [CommentPin] {
        let current = Set(targets)
        return pins.filter { current.contains($0.target) && (showResolved || !$0.resolved) }
    }

    func load() async {
        guard let api = session?.api else { return }
        let targets = self.targets
        loading = true
        defer { loading = false }
        // SparkKit `CommentPin.read`: returns when every target has answered (an agent's
        // commands.run refreshComments answers after it, block agentready).
        let reading = await CommentPin.read(targets, api: api)
        pins = reading.pins
        error = reading.failures > 0 && reading.pins.isEmpty && !targets.isEmpty ? L("commentPins.loadFailed") : nil
    }

    /// Slow fallback for the live events.
    static let refreshInterval: Duration = .seconds(300)

    /// Loads now and every 5 minutes until the calling task is cancelled (the overlay's `.task`).
    func poll() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: Self.refreshInterval)
        }
    }

    /// Applies `comment:*` events until the calling task is cancelled, and reloads when the
    /// event socket comes back after a drop.
    func listen() async {
        guard let stream = session?.serverEvents() else { return }
        var connected: Bool?
        for await event in stream {
            switch event {
            case .comment(let change):
                apply(change)
            case .connectionChanged(let isConnected):
                if isConnected, connected == false { await load() }
                connected = isConnected
            default:
                break
            }
        }
    }

    func apply(_ event: CommentEvent) {
        pins = CommentPin.applying(event, to: pins, targets: Set(targets))
        // A cluster's id is made of its pins; close the popover if its thread is gone.
        if case .deleted(let ids, _) = event, let open = openClusterId,
           ids.contains(where: { open.split(separator: "+").map(String.init).contains($0) }) {
            openClusterId = nil
        }
    }

    func stop() {
        // The draft stays in the window's book; only the popover goes.
        composerOpen = false
        if drafts?.dismiss(.newPin) != .keptAsDraft { composer = nil }
        openClusterId = nil
    }

    /// Opens the composer for a new pin at a world point.
    func beginPin(at point: CGPoint) {
        guard let session else { return }
        isVisible = true
        if let node = session.canvas.hitTest(point), let assetId = node.data["assetId"]?.stringValue {
            composer = Composer(point: point, target: .asset(assetId))
            composerOpen = true
            return
        }
        if let sceneId {
            composer = Composer(point: point, target: .scene(sceneId))
            composerOpen = true
        } else {
            Task {
                // Free-floating pins hang on a scene; create "Scen 1" if the project has none.
                if let id = await session.ensureFirstScene() {
                    composer = Composer(point: point, target: .scene(id))
                    composerOpen = true
                } else { error = L("commentPins.needScene") }
            }
        }
    }

    /// Sends the new pin's draft. It stays in the field until the server took it; a second
    /// Return meanwhile sends nothing.
    func submitComposer() async {
        guard let composer, let session else { return }
        let api = session.api, workspaceId = session.project.workspaceId
        let sent = await session.drafts.send(.newPin) { text in
            _ = try await api.addPinnedComment(target: composer.target, content: text,
                                               pinX: composer.point.x, pinY: composer.point.y, workspaceId: workspaceId)
        }
        guard sent else { return }
        self.composer = nil
        composerOpen = false
        await load()
        openClusterId = nil
    }

    /// Sends the reply drafted in `pin`'s thread; it stays in its field until the server took it.
    func reply(to pin: CommentPin) async {
        guard let session else { return }
        let api = session.api, workspaceId = session.project.workspaceId
        let sent = await session.drafts.send(.reply(commentId: pin.id)) { text in
            _ = try await api.addPinnedComment(target: pin.target, content: text, pinX: nil, pinY: nil,
                                               parentId: pin.id, workspaceId: workspaceId)
        }
        if sent { await load() }
    }

    func toggleResolved(_ pin: CommentPin) async {
        guard let session else { return }
        do { try await session.api.resolveComment(pin.id); await load() } catch { self.error = UserFacingError.message(for: error) }
    }

    func edit(_ comment: CommentEntry, to text: String) async -> Bool {
        guard let session else { return false }
        do {
            try await session.api.editComment(comment.id, content: text)
            await load()
            return true
        } catch {
            self.error = UserFacingError.message(for: error)
            return false
        }
    }

    func delete(_ comment: CommentEntry) async {
        guard let session else { return }
        do { try await session.api.deleteComment(comment.id); await load() } catch { self.error = UserFacingError.message(for: error) }
    }
}

/// Draws comment pins over the canvas. Apply it as an overlay with the same frame as the
/// canvas view, and pass the canvas' world→view transform, e.g.
/// `CanvasCommentPinsOverlay(session: s, worldToView: { s.canvas.viewPoint(fromWorld: $0) })`.
struct CanvasCommentPinsOverlay: View {
    let session: ProjectSession
    let worldToView: (CGPoint) -> CGPoint
    /// Pins closer than this (view points) share one marker.
    var clusterRadius: CGFloat = 24

    init(session: ProjectSession, worldToView: @escaping (CGPoint) -> CGPoint, clusterRadius: CGFloat = 24) {
        self.session = session
        self.worldToView = worldToView
        self.clusterRadius = clusterRadius
    }

    private var model: CommentPinsModel { ProductionToolsState.of(session).commentPins }

    var body: some View {
        let model = model
        let clusters = model.isVisible
            ? CommentPinCluster.group(model.visiblePins(), radius: clusterRadius, zoom: session.canvas.zoom) : []
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(clusters) { cluster in
                let p = worldToView(cluster.position)
                // action: sheets.oppnaEttKlusterAvNalar
                CommentPinMarker(badge: cluster.badge, resolved: cluster.allResolved)
                    .onTapGesture { model.openClusterId = cluster.id }
                    .popover(isPresented: Binding(get: { model.openClusterId == cluster.id },
                                                  set: { if !$0, model.openClusterId == cluster.id { model.openClusterId = nil } }),
                             arrowEdge: .trailing) {
                        CommentPinThreadsView(model: model, pins: cluster.pins)
                    }
                    .position(x: p.x, y: p.y - CommentPinMarker.size.height / 2)
            }
            // action: sheets.nyNalkommentar
            if let composer = model.composer {
                let p = worldToView(composer.point)
                // A closed popover with text is a kept draft: the "+" stays, and a click opens it again.
                CommentPinMarker(badge: "+", resolved: false, isDraft: true, keptDraft: !model.composerOpen)
                    .onTapGesture { model.composerOpen = true }
                    .popover(isPresented: Binding(get: { model.composer != nil && model.composerOpen },
                                                  set: { if !$0 { model.composerClosed() } }),
                             arrowEdge: .trailing) {
                        NewCommentPinView(model: model)
                    }
                    .position(x: p.x, y: p.y - CommentPinMarker.size.height / 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Restarts (and reloads) when the scene or the images on the canvas change.
        .task(id: model.targets) { await model.poll() }
        .task { await model.listen() }
    }
}

/// 40×50 pin anchored at its bottom tip, with a count badge: big enough to read the count
/// and to hit comfortably.
struct CommentPinMarker: View {
    static let size = CGSize(width: 40, height: 50)

    /// "3 kommentarer, lösta": the badge as it is shown ("9+"); one comment or more, as whole sentences.
    static func spoken(badge: String, resolved: Bool) -> String {
        let one = badge == "1"
        switch (one, resolved) {
        case (true, false): return L("commentPins.spoken.one", badge)
        case (false, false): return L("commentPins.spoken.many", badge)
        case (true, true): return L("commentPins.spoken.one.resolved", badge)
        case (false, true): return L("commentPins.spoken.many.resolved", badge)
        }
    }
    let badge: String
    let resolved: Bool
    var isDraft = false
    /// A draft whose popover is closed: "Utkast till kommentar. Klicka för att skriva vidare."
    var keptDraft = false

    var body: some View {
        ZStack(alignment: .top) {
            Image(systemName: "mappin")
                .resizable().scaledToFit()
                .frame(width: 12, height: 22)
                .foregroundStyle(.primary.opacity(0.85))
                .shadow(radius: 1)
                .offset(y: 28)
            Circle()
                .fill(resolved ? Color.gray : Color.sparkAccentFill)
                .frame(width: 34, height: 34)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .overlay {
                    Text(badge)
                        .font(.callout.bold().monospacedDigit())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                }
                .shadow(radius: 3, y: 1)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(.rect)
        .help(keptDraft ? L("commentPins.draft.help") : isDraft ? L("commentPins.new") : resolved ? L("commentPins.resolved.help") : L("commentPins.help"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keptDraft ? L("commentPins.draft.help") : isDraft ? L("commentPins.new") : Self.spoken(badge: badge, resolved: resolved))
        .accessibilityAddTraits(.isButton)
    }
}

private struct NewCommentPinView: View {
    @Bindable var model: CommentPinsModel

    private var text: String { model.drafts?[.newPin] ?? "" }
    private var sending: Bool { model.drafts?.isSending(.newPin) ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.composer?.target.type == "asset" ? L("commentPins.onImage") : L("commentPins.onScene")).font(.headline)
            // action: sheets.nyNalkommentar
            TextField(L("commentPins.placeholder"), text: Binding(
                get: { model.drafts?[.newPin] ?? "" }, set: { model.drafts?[.newPin] = $0 }), axis: .vertical)
                .followsAccessibilityValue(Binding(get: { model.drafts?[.newPin] ?? "" }, set: { model.drafts?[.newPin] = $0 }))
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
                .onSubmit { send() }
                .accessibilityIdentifier("commentPins.text")
            HStack {
                // action: chrome.stangUtanAndring
                Button(L("common.cancel")) { model.cancelComposer() }
                Spacer()
                if sending { ProgressView().controlSize(.small).accessibilityLabel(L("drafts.sending")) }
                // action: sheets.nyNalkommentar
                Button(L("comments.send")) { send() }
                    .sparkDefaultAction()
                    .accessibilityIdentifier("commentPins.send")
                    .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let failed = model.drafts?.error(for: .newPin) {
                StatusLabel(.error, L("drafts.notSent", failed)).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.error { StatusLabel(.error, error).font(.caption) }
        }
        .padding(12)
        .frame(width: 300)
        // Avbryt with text: the same form as the deletion questions, with Fortsätt skriva the default.
        .confirmationDialog(L("commentPins.discard.title"), isPresented: $model.askingDiscard, titleVisibility: .visible) {
            // action: sheets.nalkommentarSlangUtkastet
            Button(L("commentPins.discard.action"), role: .destructive) { model.discardComposer() }
            // action: chrome.stangUtanAndring
            Button(L("commentPins.discard.keep"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("commentPins.discard.message"))
        }
    }

    private func send() {
        Task { await model.submitComposer() }
    }
}

private struct CommentPinThreadsView: View {
    let model: CommentPinsModel
    let pins: [CommentPin]
    /// Deleting a comment can't be undone, so it is confirmed first.
    @State private var pendingDelete: PendingDelete?
    @State private var editingId: String?

    private struct PendingDelete: Identifiable {
        let comment: CommentEntry
        let isRoot: Bool
        var id: String { comment.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(pins) { pin in
                    VStack(alignment: .leading, spacing: 6) {
                        row(pin.thread.root, pin: pin, isRoot: true)
                        ForEach(pin.thread.replies) { row($0, pin: pin, isRoot: false).padding(.leading, 16) }
                        HStack {
                            // The reply is the window's draft: it stays when the popover closes,
                            // and in the field until the server took it.
                            // action: sheets.svara
                            TextField(L("commentPins.replyPlaceholder"), text: Binding(get: { model.drafts?[.reply(commentId: pin.id)] ?? "" },
                                                                                      set: { model.drafts?[.reply(commentId: pin.id)] = $0 }))
                                .followsAccessibilityValue(Binding(get: { model.drafts?[.reply(commentId: pin.id)] ?? "" }, set: { model.drafts?[.reply(commentId: pin.id)] = $0 }))
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { reply(pin) }
                            if model.drafts?.isSending(.reply(commentId: pin.id)) == true {
                                ProgressView().controlSize(.small).accessibilityLabel(L("drafts.sending"))
                            } else {
                                // action: sheets.svara
                                Button(L("comments.reply")) { reply(pin) }
                                    .disabled((model.drafts?[.reply(commentId: pin.id)] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                        .padding(.leading, 16)
                        if let failed = model.drafts?.error(for: .reply(commentId: pin.id)) {
                            StatusLabel(.error, L("drafts.notSent", failed)).font(.caption).padding(.leading, 16)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .opacity(pin.resolved ? 0.6 : 1)
                    if pin.id != pins.last?.id { Divider() }
                }
                if let error = model.error { StatusLabel(.error, error).font(.caption) }
            }
            .padding(12)
        }
        .frame(width: 340)
        .frame(maxHeight: 420)
        .confirmationDialog(pendingDelete?.isRoot == true ? L("commentPins.deleteThread.title") : L("commentPins.deleteReply.title"),
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { pending in
            // action: sheets.raderaTradEllerSvar
            Button(pending.isRoot ? L("commentPins.deleteThread") : L("commentPins.deleteReply"), role: .destructive) {
                Task { await model.delete(pending.comment) }
            }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { pending in
            Text(pending.isRoot ? L("commentPins.deleteThread.message")
                                : L("commentPins.deleteReply.message"))
        }
    }

    private func reply(_ pin: CommentPin) {
        Task { await model.reply(to: pin) }
    }

    @ViewBuilder
    private func row(_ c: CommentEntry, pin: CommentPin, isRoot: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(c.user?.name ?? L("comments.unknownAuthor")).font(.caption.bold())
                Text(c.createdAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if isRoot {
                    // action: sheets.losEllerOppnaIgen
                    Button(pin.resolved ? L("commentPins.reopen") : L("comments.resolve"), systemImage: pin.resolved ? "arrow.uturn.backward.circle" : "checkmark.circle") {
                        Task { await model.toggleResolved(pin) }
                    }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(pin.resolved ? L("commentPins.markUnresolved") : L("commentPins.markResolved"))
                }
                if c.userId == model.currentUserId {
                    // action: sheets.redigera
                    EditCommentButton(comment: c, editingId: $editingId)
                    // action: sheets.raderaTradEllerSvar
                    Button(isRoot ? L("commentPins.deleteThread") : L("commentPins.deleteReply"), systemImage: "trash", role: .destructive) {
                        pendingDelete = PendingDelete(comment: c, isRoot: isRoot)
                    }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(isRoot ? L("commentPins.deleteThread.ellipsis") : L("commentPins.deleteReply.ellipsis"))
                }
            }
            CommentBodyText(comment: c, editingId: $editingId) { await model.edit(c, to: $0) }
        }
    }
}

/// Toolbar/menu toggles for the pins (show, show resolved, refresh).
struct CommentPinsControls: View {
    let session: ProjectSession

    var body: some View {
        let model = ProductionToolsState.of(session).commentPins
        // action: canvas.visaKommentarsnalarOchLosta
        Toggle(L("commentPins.show"), isOn: Binding(get: { model.isVisible }, set: { model.isVisible = $0 }))
        // action: canvas.visaKommentarsnalarOchLosta
        Toggle(L("commentPins.showResolved"), isOn: Binding(get: { model.showResolved }, set: { model.showResolved = $0 }))
        // action: shotInspector.lasaKommentarstradarna
        Button(L("commentPins.refresh")) { Task { await model.load() } }
    }
}
