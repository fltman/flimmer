import Foundation
import Observation

/// Deleting and restoring stories, scenes and shots as undo steps, for the scene menu, the
/// trash sheet and the agent API (the timeline deletes shots through its own history).
///
/// A delete is one step when the server has the trash: ⌘Z restores what went, redo puts it back
/// in the trash. On a server without the trash a delete is for good and leaves no step. A
/// restore is one step too: ⌘Z puts it back in the trash. The server calls of all steps run one
/// after another in the order they were made (`EditHistory`).
@MainActor
@Observable
public final class StructureTrashEditor {
    /// A change that was not the user's own, to show until the user closes it: a restore that
    /// (once: a sibling's restore; that is `SiblingRequestNotices` now, for every change), or the
    /// scene the user had open being put in the trash by someone else.
    public struct Notice: Sendable, Equatable, Identifiable {
        public let id: UUID
        /// "Storyn ”Två” återställdes ur papperskorgen." / "Scenen togs bort av Anna. Den ligger i papperskorgen."
        public var text: String

        public init(id: UUID = UUID(), text: String) {
            self.id = id
            self.text = text
        }

        /// One sentence for VoiceOver.
        public var spoken: String { text }
    }

    public private(set) var notice: Notice?

    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored public let history: EditHistory
    /// Called after every delete, restore, undo and redo that changed the project (the
    /// timeline's audio follows what is in the trash).
    @ObservationIgnored public var onChange: (@MainActor () async -> Void)?

    /// `queue`: the project's shared queue of server calls (`EditQueue`), or one of its own.
    public init(store: ProjectStore, queue: EditQueue = EditQueue()) {
        self.store = store
        history = EditHistory(queue: queue)
        // Someone else put the scene this user had open in the trash: it has left the view
        // (the store moved the selection on), and this says why and where it is.
        store.onSelectedSceneTrashed = { [weak self] change in
            self?.notice = Notice(text: change.removedText)
        }
    }

    public func dismissNotice() { notice = nil }

    /// The undo step's name: "Radera story", "Återställ scen", …
    public static func stepName(_ item: ProjectStore.TrashItem, restoring: Bool) -> String {
        switch item {
        case .story: restoring ? L("structureTrash.step.restore.story") : L("structureTrash.step.delete.story")
        case .scene: restoring ? L("structureTrash.step.restore.scene") : L("structureTrash.step.delete.scene")
        case .shot: restoring ? L("structureTrash.step.restore.shot") : L("structureTrash.step.delete.shot")
        }
    }

    /// "Storyn ”Två” återställdes ur papperskorgen." (the name is left out when it is not known).
    public static func restoredText(_ item: ProjectStore.TrashItem, name: String?) -> String {
        let named = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch item {
        case .story: return named.isEmpty ? L("structureTrash.restored.story") : L("structureTrash.restored.story.named", named)
        case .scene: return named.isEmpty ? L("structureTrash.restored.scene") : L("structureTrash.restored.scene.named", named)
        case .shot: return named.isEmpty ? L("structureTrash.restored.shot") : L("structureTrash.restored.shot.named", named)
        }
    }

    /// "Requested by Jämmer": the sibling's name as its slug says it (`jammer`, `glimmer`), or
    /// the slug itself for an app this version does not know.
    public static func requestedBy(_ sibling: String) -> String { SiblingRequestText.requestedBy(sibling) }

    /// Deletes a story, a scene or a shot. Returns false (with `store.lastError`) when the server
    /// refuses. With the trash the delete is one undo step; without it there is nothing to undo.
    @discardableResult
    public func delete(_ item: ProjectStore.TrashItem, undoManager: UndoManager?) async -> Bool {
        if store.structureTrash == .unknown { await store.checkStructureTrash() }
        let undoable = store.structureTrash == .available || { if case .shot = item { true } else { false } }()
        let reselect = selectionToKeep(for: item)
        let done = EditRef(false)
        history.attempt(Self.stepName(item, restoring: false), undoManager: undoable ? undoManager : nil,
                        perform: { [weak self] in
                            guard let self else { return false }
                            let ok = await self.store.moveToTrash(item)
                            done.value = done.value || ok
                            if ok { await self.onChange?() }
                            return ok
                        },
                        undo: { [weak self] in await self?.bringBack(item, reselect: reselect) })
        await history.idle()
        return done.value
    }

    /// Restores a story, a scene or a shot from the trash, as one undo step (⌘Z puts it back in
    /// the trash). Throws the server's refusal: `APIError.server(404, …)` when it is not in the
    /// trash, `409` when what it sits in is in the trash too. (A restore that a sibling app
    /// asked for is shown as "Requested by …" by the agent API: `SiblingRequestNotices`.)
    public func restore(_ item: ProjectStore.TrashItem, undoManager: UndoManager?) async throws {
        let failure = EditRef<Error?>(nil)
        history.attempt(Self.stepName(item, restoring: true), undoManager: undoManager,
                        perform: { [weak self] in
                            guard let self else { return false }
                            do { try await self.store.restoreFromTrashOrThrow(item) } catch {
                                // On redo there is nobody to throw to: the store's error line says it.
                                failure.value = error
                                self.store.lastError = error.localizedDescription
                                return false
                            }
                            await self.onChange?()
                            return true
                        },
                        undo: { [weak self] in
                            guard let self else { return }
                            if await self.store.moveToTrash(item) { await self.onChange?() }
                        })
        await history.idle()
        if let error = failure.value { throw error }
    }

    /// Forgets the steps (when the project closes, so ⌘Z elsewhere never changes it).
    public func clear(_ undoManager: UndoManager?) { history.clear(undoManager) }

    /// The selected scene, when deleting `item` takes it away: an undo selects it again.
    private func selectionToKeep(for item: ProjectStore.TrashItem) -> String? {
        guard let selected = store.selectedSceneId else { return nil }
        switch item {
        case .scene(let id): return id == selected ? selected : nil
        case .story(let id): return store.scenes.contains { $0.id == selected && $0.story.id == id } ? selected : nil
        case .shot: return nil
        }
    }

    private func bringBack(_ item: ProjectStore.TrashItem, reselect: String?) async {
        guard await store.restoreFromTrash(item) else { return }
        if let reselect, store.scenes.contains(where: { $0.id == reselect }) { store.selectedSceneId = reselect }
        await onChange?()
    }
}
