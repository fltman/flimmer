import Foundation
import Observation

/// Every change of the library from the canvas, the library panel and an entity's detail goes
/// through here: it says what it did ("Lagd till som referens för Anna",
/// "Fanns redan som referens för Anna", or why not), takes no second press while it is on its
/// way (`isWorking`), and is ONE named undo step, registered only when the server took it, with
/// its server calls on the project's shared queue (`EditQueue`, the same as the shots').
///
/// **Which history.** The library has no mode of its own: it is a side panel, shown beside every
/// mode. The routing gives the Edit menu the history of the mode in front
/// (`ProjectUndoScopes.current`), so a history of the library's own would never be in front,
/// and the menu could not reach it (post 1 again). Of the modes' histories, Produktion's is the
/// one that holds nothing else, so the library's steps go there (`ProjectUndoScopes.production`):
/// ⌘Z never undoes a library change in Canvas or Shots, the menu never names one step and undoes
/// another, and the notice carries "Ångra" where the change was made.
@MainActor
@Observable
public final class LibraryEditor {
    public enum Outcome: Equatable, Sendable { case added, alreadyThere, busy, failed(String) }

    public struct Notice: Equatable, Identifiable, Sendable {
        public let id = UUID()
        public var text: String
        public var entityId: String?
        public var isError = false
        /// The step the change made (for the notice's Ångra while it is the last one).
        public var step: String?
    }

    public var notice: Notice?
    private var working: Set<String> = []

    @ObservationIgnored public let history: EditHistory
    @ObservationIgnored private let store: LibraryStore

    public init(store: LibraryStore, history: EditHistory) {
        self.store = store
        self.history = history
    }

    /// A change of `entityId` is on its way.
    public func isWorking(_ entityId: String) -> Bool { working.contains(entityId) }

    public func dismissNotice() { notice = nil }

    private func name(_ entityId: String) -> String {
        store.entities.first { $0.id == entityId }?.name ?? ""
    }

    private func entity(ofState stateId: String) -> LibraryEntity? {
        store.entities.first { $0.states?.contains { $0.id == stateId } == true }
    }

    /// Runs `body` once per entity at a time.
    private func guarded<T>(_ key: String, busy: T, _ body: () async -> T) async -> T {
        guard !working.contains(key) else { return busy }
        working.insert(key)
        defer { working.remove(key) }
        return await body()
    }

    /// Waits for `perform` on the queue and records it as one step when it was done.
    private func step(_ name: String, undoManager: UndoManager?, perform: @escaping @MainActor () async -> Bool,
                      undo: @escaping @MainActor () async -> Bool) async -> Bool {
        let first = EditRef(true)
        return await withCheckedContinuation { continuation in
            history.attemptChecked(name, undoManager: undoManager, perform: {
                let done = await perform()
                if first.value {
                    first.value = false
                    continuation.resume(returning: done)
                }
                return done
            }, undo: undo)
            // Without an undo manager attemptChecked still runs perform: nothing else to do.
        }
    }

    private func failed(_ entityId: String?) -> Bool {
        if let error = store.lastError {
            notice = Notice(text: L("library.notice.failed", error), entityId: entityId, isError: true)
            return true
        }
        return false
    }

    // MARK: References

    /// Lägg till som referens: added, already there, or why not, said each time.
    @discardableResult
    public func addReference(url: String, to entityId: String, undoManager: UndoManager?) async -> Outcome {
        await guarded(entityId, busy: Outcome.busy) {
            let who = name(entityId)
            store.lastError = nil
            let assetId = EditRef<String?>(nil)
            let result = EditRef(LibraryStore.ReferenceResult.failed)
            let stepName = L("library.step.addReference", who)
            let done = await step(stepName, undoManager: undoManager, perform: { [store] in
                if let id = assetId.value { return await store.addReference(assetId: id, to: entityId) }
                let r = await store.addReference(url: url, to: entityId)
                result.value = r.result
                assetId.value = r.assetId
                return r.result == .added
            }, undo: { [store] in
                guard let id = assetId.value else { return false }
                return await store.removeReference(assetId: id, from: entityId)
            })
            if done {
                notice = Notice(text: L("library.notice.added", who), entityId: entityId, step: stepName)
                return .added
            }
            if result.value == .alreadyThere {
                notice = Notice(text: L("library.notice.alreadyThere", who), entityId: entityId)
                return .alreadyThere
            }
            let why = store.lastError ?? L("library.notice.unknown")
            notice = Notice(text: L("library.notice.failed", why), entityId: entityId, isError: true)
            return .failed(why)
        }
    }

    /// Ta bort referens: one step; ⌘Z puts it back.
    @discardableResult
    public func removeReference(assetId: String, from entityId: String, undoManager: UndoManager?) async -> Bool {
        await guarded(entityId, busy: false) {
            let who = name(entityId)
            store.lastError = nil
            let stepName = L("library.step.removeReference", who)
            let done = await step(stepName, undoManager: undoManager, perform: { [store] in
                await store.removeReference(assetId: assetId, from: entityId)
            }, undo: { [store] in
                await store.addReference(assetId: assetId, to: entityId)
            })
            if done { notice = Notice(text: L("library.notice.removed", who), entityId: entityId, step: stepName) }
            else { _ = failed(entityId) }
            return done
        }
    }

    /// A state's reference image added (from the canvas or the detail): one step.
    @discardableResult
    public func addStateReference(url: String, to stateId: String, undoManager: UndoManager?) async -> Bool {
        let owner = entity(ofState: stateId)
        return await guarded(owner?.id ?? stateId, busy: false) {
            let label = owner?.states?.first { $0.id == stateId }?.label ?? ""
            store.lastError = nil
            let assetId = EditRef<String?>(nil)
            let stepName = L("library.step.addStateReference", label)
            let done = await step(stepName, undoManager: undoManager, perform: { [store] in
                if let id = assetId.value { return await store.addStateReference(assetId: id, to: stateId) }
                let r = await store.addStateReference(url: url, to: stateId)
                assetId.value = r
                return r != nil
            }, undo: { [store] in
                guard let id = assetId.value else { return false }
                return await store.removeStateReference(assetId: id, from: stateId)
            })
            if done { notice = Notice(text: L("library.notice.stateAdded", label), entityId: owner?.id, step: stepName) }
            else if !failed(owner?.id) { notice = Notice(text: L("library.notice.stateAlreadyThere", label), entityId: owner?.id) }
            return done
        }
    }

    @discardableResult
    public func removeStateReference(assetId: String, from stateId: String, undoManager: UndoManager?) async -> Bool {
        let owner = entity(ofState: stateId)
        return await guarded(owner?.id ?? stateId, busy: false) {
            let label = owner?.states?.first { $0.id == stateId }?.label ?? ""
            store.lastError = nil
            let stepName = L("library.step.removeStateReference", label)
            let done = await step(stepName, undoManager: undoManager, perform: { [store] in
                await store.removeStateReference(assetId: assetId, from: stateId)
            }, undo: { [store] in
                await store.addStateReference(assetId: assetId, to: stateId)
            })
            if !done { _ = failed(owner?.id) }
            return done
        }
    }

    // MARK: Names and states

    /// Byt namn (and the description): one step; ⌘Z gives the old ones back. False, and no step,
    /// when the server refused (the notice says why).
    @discardableResult
    /// `scriptName` (Namn i manuset): nil leaves it, `""` clears it; ⌘Z gives the old one back.
    public func update(_ entityId: String, name newName: String?, description: String?, scriptName: String? = nil,
                       undoManager: UndoManager?) async -> Bool {
        guard let before = store.entities.first(where: { $0.id == entityId }) else { return false }
        return await guarded(entityId, busy: false) {
            store.lastError = nil
            let stepName = newName != nil && newName != before.name ? L("library.step.rename", before.name) : L("library.step.edit", before.name)
            let done = await step(stepName, undoManager: undoManager, perform: { [store] in
                await store.update(entityId, name: newName, description: description, scriptName: scriptName)
            }, undo: { [store] in
                await store.update(entityId, name: newName != nil ? before.name : nil,
                                   description: description != nil ? (before.description ?? "") : nil,
                                   scriptName: scriptName != nil ? (before.scriptName ?? "") : nil)
            })
            if !done { _ = failed(entityId) }
            return done
        }
    }

    /// A state's name and description: one step.
    @discardableResult
    public func updateState(_ stateId: String, label: String?, description: String?, undoManager: UndoManager?) async -> Bool {
        guard let owner = entity(ofState: stateId), let before = owner.states?.first(where: { $0.id == stateId }) else { return false }
        return await guarded(owner.id, busy: false) {
            store.lastError = nil
            let stepName = L("library.step.editState", before.label)
            let done = await step(stepName, undoManager: undoManager, perform: { [store] in
                await store.updateState(stateId, label: label, description: description)
            }, undo: { [store] in
                await store.updateState(stateId, label: label != nil ? before.label : nil,
                                        description: description != nil ? (before.description ?? "") : nil)
            })
            if !done { _ = failed(owner.id) }
            return done
        }
    }

    /// The notice's Ångra: the step it names, only while it is the last one in `undoManager`.
    public func canUndo(_ notice: Notice, undoManager: UndoManager?) -> Bool {
        guard let step = notice.step, let undoManager else { return false }
        return undoManager.canUndo && undoManager.undoActionName == step
    }
}
