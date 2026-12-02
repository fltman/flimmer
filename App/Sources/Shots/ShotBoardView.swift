import SwiftUI
import SparkKit

/// The shots as a status board: one column per status, drag a card to change its status.
struct ShotBoardView: View {
    let session: ProjectSession
    let onlySelectedScene: Bool
    @Environment(AppSession.self) private var app
    @Environment(InspectorContext.self) private var inspector
    @State private var targetStatus: ShotStatus?

    private struct Card: Identifiable {
        var shot: Shot
        var sceneName: String
        var number: Int
        var id: String { shot.id }
    }

    private var cards: [Card] {
        let store = session.store
        return store.scenes.flatMap { ref -> [Card] in
            if onlySelectedScene, ref.id != store.selectedSceneId { return [] }
            return store.shots(in: ref.id).enumerated().map { Card(shot: $1, sceneName: ref.scene.name, number: $0 + 1) }
        }
    }

    var body: some View {
        let all = cards
        // The columns share the board's width, down to a narrowest column; only below that does
        // the board scroll sideways (SparkKit `ShotBoardColumns`: "Done" lay outside the window).
        GeometryReader { proxy in
            let width = ShotBoardColumns.width(available: proxy.size.width, columns: ShotStatus.allCases.count)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: ShotBoardColumns.spacing) {
                    ForEach(ShotStatus.allCases) { status in
                        column(status, cards: all.filter { $0.shot.status == status }, width: width)
                    }
                }
                .padding(ShotBoardColumns.edge)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .background(.background)
    }

    private func column(_ status: ShotStatus, cards: [Card], width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Circle().fill(status.color).frame(width: 8, height: 8)
                Text(status == .none ? L("board.noStatus") : status.title).font(.headline)
                Spacer()
                Text("\(cards.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(.quaternary, in: .capsule)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            Divider()
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(cards) { card($0) }
                    if cards.isEmpty {
                        Text(session.canEdit ? L("board.dropHere") : L("board.noShots"))
                            .font(.callout).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color(nsColor: .separatorColor), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(targetStatus == status ? Color.sparkAccent : Color(nsColor: .separatorColor),
                              lineWidth: targetStatus == status ? 2 : 1)
        }
        // action: shotMenu.tavlanDraKortTillEn
        .dropDestination(for: String.self) { ids, _ in
            targetStatus = nil
            guard session.canEdit else { return false }
            let store = session.store
            let moved = ids.filter { store.shot($0).map { $0.status != status } ?? false }
            // Ten cards dropped on a column are one step.
            if !moved.isEmpty { Task { await session.updateShots(moved, ShotPatch(status: status)) } }
            return !moved.isEmpty
        } isTargeted: { targetStatus = $0 ? status : (targetStatus == status ? nil : targetStatus) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("board.column.spoken", count: cards.count, status == .none ? L("board.noStatus") : status.title))
        .accessibilityIdentifier("board.column.\(status.rawValue)")
    }

    private func card(_ card: Card) -> some View {
        let shot = card.shot
        let priority = ShotPriority(shot.priority)
        return VStack(alignment: .leading, spacing: 6) {
            ShotThumbnail(shot: shot, missing: session.missingMedia, resolveURL: { app.api.resolveMediaURL($0) })
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 6))
            HStack(spacing: 6) {
                Text("\(card.sceneName) · \(card.number)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if priority != .none {
                    PriorityMark(priority: priority)
                }
            }
            Text(shot.name).font(.callout.weight(.semibold)).lineLimit(2)
            if let text = shot.description, !text.isEmpty {
                Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            // A move the server refused went back to its column: said on the card.
            if let refused = session.store.refusals.message(for: shot.id) {
                StatusLabel(.error, refused, prominent: false)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if shot.shotType != nil || shot.duration != nil || shot.dueDate != nil {
                HStack(spacing: 8) {
                    if let type = shot.shotType { Label(type.title, systemImage: "camera") }
                    if let d = shot.duration { Label("\(d.formatted(.number.precision(.fractionLength(0...1)))) s", systemImage: "clock") }
                    ShotDueDateLabel(shot: shot)
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(.background, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)) }
        .inspectedShotOutline(inspector.shotId == shot.id, cornerRadius: 8)
        .contentShape(.rect(cornerRadius: 8))
        // action: shotMenu.tavlanDraKortTillEn
        .draggableWhen(session.canEdit, shot.id) {
            Text(shot.name).padding(6).background(.thinMaterial, in: .rect(cornerRadius: 6))
        }
        // action: shotMenu.tavlanKlickVisaDetaljer
        .onTapGesture { inspector.showShot(shot.id) }
        .contextMenu {
            // action: shotMenu.tavlanKlickVisaDetaljer
            Button(L("board.showDetails"), systemImage: "sidebar.right") { inspector.showShot(shot.id) }
            Menu(L("board.status"), systemImage: "circle.lefthalf.filled") {
                // Toggles, so the menu ticks the card's current status.
                ForEach(ShotStatus.allCases) { status in
                    // action: shotMenu.tavlanStatus
                    Toggle(status.title, isOn: Binding(get: { shot.status == status }, set: { on in
                        guard on, shot.status != status else { return }
                        Task { await session.updateShots([shot.id], ShotPatch(status: status)) }
                    }))
                }
            }
            .disabled(!session.canEdit)
            Menu(L("board.priority"), systemImage: "flag") {
                // Toggles like Status, so the current priority is ticked.
                ForEach(ShotPriority.allCases) { p in
                    // action: shotMenu.tavlanPrioritet
                    Toggle(p.title, isOn: Binding(get: { ShotPriority(shot.priority) == p }, set: { on in
                        guard on, ShotPriority(shot.priority) != p else { return }
                        Task { await session.updateShots([shot.id], ShotPatch(priority: p.rawValue)) }
                    }))
                }
            }
            .disabled(!session.canEdit)
            // action: shotMenu.tavlanDuplicera
            DuplicateShotButton(session: session, shotId: shot.id)
            Divider()
            // action: shotMenu.tavlanRadera
            DeleteShotButton(session: session, shotId: shot.id)
        }
        .help(L("board.card.help", shot.name))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { inspector.showShot(shot.id) }
        .accessibilityIdentifier("board.shot.\(shot.id)")
    }
}

/// ”Duplicera shot” for context menus: a copy right after the original's scene's last shot.
struct DuplicateShotButton: View {
    let session: ProjectSession
    let shotId: String
    @Environment(InspectorContext.self) private var inspector

    var body: some View {
        // action: shotMenu.filmremsanDuplicera, shotMenu.storyboardkortDuplicera, shotMenu.shotlistanDuplicera, shotMenu.tavlanDuplicera
        Button(L("board.duplicate"), systemImage: "plus.square.on.square") {
            Task {
                if let copy = await session.duplicateShot(shotId), inspector.shotId != nil { inspector.showShot(copy.id) }
            }
        }
        .disabled(!session.canEdit)
    }
}

/// "Radera shot" in a shot's own menu (the strip over the canvas, a storyboard card, a row of
/// the shot list, a card on the board): the same delete as the timeline's and the agent's. The
/// shot goes to the project's trash, ⌘Z brings it back, and "Papperskorgen…" in the scene menu
/// lists it. No question is asked, as on the timeline: nothing is lost.
struct DeleteShotButton: View {
    let session: ProjectSession
    let shotId: String
    @Environment(InspectorContext.self) private var inspector

    var body: some View {
        // action: shotMenu.filmremsanRadera, shotMenu.storyboardkortRadera, shotMenu.shotlistanRadera, shotMenu.tavlanRadera
        Button(L("shots.menu.deleteShot"), systemImage: "trash", role: .destructive) {
            if inspector.shotId == shotId { inspector.close() }
            Task { await session.structureTrash.delete(.shot(shotId), undoManager: session.undo.shots) }
        }
        .disabled(!session.canEdit)
        .accessibilityIdentifier("shot.menu.delete")
    }
}

/// A story or a scene the user asked to delete, before the question is put.
struct StructureDeleteRequest: Identifiable {
    let id = UUID()
    var item: ProjectStore.TrashItem
    var name: String
    /// What it is called without a name ("scenen", "storyn").
    var fallback: String
}

/// "Radera scen…" in a scene's own menu (its header in the storyboard and in the shot list).
/// The question and the trash are the scene menu's own (`StructureDeleteDialog`).
struct DeleteSceneButton: View {
    let session: ProjectSession
    let scene: ProjectStore.SceneRef
    @Binding var request: StructureDeleteRequest?

    var body: some View {
        // action: shotMenu.storyboardensScenrubrikRaderaScen, shotMenu.shotlistansScenrubrikRaderaScen
        Button(L("shots.menu.deleteScene"), systemImage: "trash", role: .destructive) {
            request = StructureDeleteRequest(item: .scene(scene.id), name: scene.scene.name, fallback: L("confirm.delete.thing.scene"))
        }
        .disabled(!session.canEdit)
        .accessibilityIdentifier("scene.menu.delete")
    }
}

/// THE question before a story or a scene is deleted, once: the scene menu, a scene's header
/// in the storyboard and in the shot list all ask through this. It asks the server (once)
/// whether it has the trash, and then asks the user with the text that is true for that
/// server (with the trash: what goes there and that it can be restored; without: that it is
/// gone for good), or says why the delete cannot be offered. With the trash the delete is one
/// undo step.
struct StructureDeleteDialog: ViewModifier {
    let session: ProjectSession
    @Binding var request: StructureDeleteRequest?
    @State private var pending: Pending?
    @State private var refusal: String?

    private struct Pending {
        var item: ProjectStore.TrashItem
        var title: String
        var message: String
        var action: String
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) { _, id in
                guard id != nil, let asked = request else { return }
                request = nil
                ask(asked)
            }
            .confirmationDialog(pending?.title ?? "",
                                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible, presenting: pending) { pending in
                // action: shotMenu.raderaValdScen, shotMenu.raderaBerattelse, shotMenu.storyboardensScenrubrikRaderaScen, shotMenu.shotlistansScenrubrikRaderaScen
                Button(pending.action, role: .destructive) {
                    // One undo step where the server has the trash: ⌘Z restores what went.
                    Task { await session.structureTrash.delete(pending.item, undoManager: session.undo.shots) }
                }
                .accessibilityIdentifier("structureDelete.confirm")
                // action: chrome.stangUtanAndring
                Button(L("common.cancel"), role: .cancel) {}
                    .accessibilityIdentifier("structureDelete.cancel")
                    .sparkDefaultAction()
            } message: { pending in
                Text(pending.message)
            }
            .alert(L("shots.delete.unavailable.title"), isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
                // action: chrome.stangUtanAndring
                Button(L("common.ok"), role: .cancel) {}
            } message: {
                Text(refusal ?? "")
            }
    }

    private func ask(_ request: StructureDeleteRequest) {
        let store = session.store
        Task {
            let trash = await store.checkStructureTrash()
            let target: StructureDeleteConfirmation.Target
            switch request.item {
            case .story(let id):
                let contents = store.contents(ofStory: id)
                target = .story(scenes: contents.scenes, shots: contents.shots)
            case .scene(let id): target = .scene(shots: store.shotCount(inScene: id))
            case .shot: return
            }
            if let message = StructureDeleteConfirmation.message(target, trash: trash) {
                let note = StructureDeleteConfirmation.screenplayNote(target).map { " " + $0 } ?? ""
                pending = Pending(item: request.item, title: ConfirmText.delete(request.name, fallback: request.fallback), message: message + note,
                                  action: StructureDeleteConfirmation.actionTitle(trash: trash))
            } else {
                refusal = StructureDeleteConfirmation.refusal(target, trash: trash)
            }
        }
    }
}

extension View {
    /// The question before a story or a scene is deleted (`StructureDeleteDialog`).
    func structureDeleteDialog(session: ProjectSession, request: Binding<StructureDeleteRequest?>) -> some View {
        modifier(StructureDeleteDialog(session: session, request: request))
    }
}

/// A shot's priority on a card or a row: a flag and the word, NEUTRAL. High priority is not a
/// warning: it can stand on every card of the board at once, and real warnings (a missing
/// file, a passed deadline) drowned among them when the flag had the warning's colour. High is
/// a FILLED flag in the label colour with the word in the label colour; the others an outlined
/// flag and the word in the secondary colour. Shape and word carry it, no state colour.
struct PriorityMark: View {
    let priority: ShotPriority

    var body: some View {
        let high = priority == .high
        Label {
            Text(priority.title).fontWeight(high ? .semibold : .regular)
        } icon: {
            Image(systemName: high ? "flag.fill" : "flag")
        }
        .foregroundStyle(high ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        .font(.caption2)
        .keepsItsWidth()
        .help(L("board.priority.help", priority.title))
        .accessibilityIdentifier("shot.priority")
    }
}
