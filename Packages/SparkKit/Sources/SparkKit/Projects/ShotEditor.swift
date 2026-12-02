import Foundation
import Observation

/// Every change of a shot from the storyboard, the shot list, the status board, the shot
/// inspector and the Copilot goes through here, as ONE undo step in the project's Shots history
/// (storyboard, shot list and timeline share it; `ProjectUndoScopes.shots`), with the name of
/// what it did: "Ändra status för 3 shots", "Byt namn på shot", "Ny shot", "Duplicera shot",
/// "Flytta shot". The server calls run on the project's shared queue (`EditQueue`), in the order
/// they were made, also with the timeline's.
///
/// A step is registered only when the server took the change (`EditHistory.attempt`), so a
/// refused change leaves no empty step. ⌘Z of a change sends the old values, but only for shots
/// whose fields still have the values the step set: someone else's change since stays, and when
/// nothing is left to take back, the step leaves the history and `notice` says so.
@MainActor
@Observable
public final class ShotEditor {
    /// A move refused because audio linked to the shot is in a locked track, waiting for "Lås
    /// upp spåret och flytta".
    public struct UnlockOffer: Sendable, Identifiable, Equatable {
        public let id = UUID()
        public var move: LinkedAudioMoveEdit.Move
        public var name: String
        public var tracks: [TimelineTrack]
        public init(move: LinkedAudioMoveEdit.Move, name: String, tracks: [TimelineTrack]) {
            self.move = move
            self.name = name
            self.tracks = tracks
        }
        public static func == (a: UnlockOffer, b: UnlockOffer) -> Bool { a.id == b.id }
    }

    /// Set when a move was refused for a locked track; the window offers to unlock.
    public var offer: UnlockOffer?
    /// A ⌘Z that was skipped because someone else changed the shots since (shown where the
    /// shots are, until closed).
    public var notice: String?
    /// The last failure, for the window to show.
    public var lastError: String?
    /// Called after every move, undo and redo of one (the timeline reloads its clips).
    @ObservationIgnored public var onChange: @MainActor () async -> Void = {}
    /// The ids audio clips and tracks have now (they change when an undo or redo makes them
    /// again), shared with the timeline so a move from the storyboard follows them.
    @ObservationIgnored public let clipAliases: EditRef<[String: String]>
    @ObservationIgnored public let trackAliases: EditRef<[String: String]>

    @ObservationIgnored public let history: EditHistory
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private let api: APIClient

    public init(store: ProjectStore, api: APIClient, history: EditHistory = EditHistory(),
                clipAliases: EditRef<[String: String]> = EditRef([:]), trackAliases: EditRef<[String: String]> = EditRef([:])) {
        self.store = store
        self.api = api
        self.history = history
        self.clipAliases = clipAliases
        self.trackAliases = trackAliases
    }

    public func dismissNotice() { notice = nil }

    // MARK: Names

    /// The step's name for `patch` on `count` shots: one field says what it changed, several
    /// say "Ändra shot" (the inspector's Spara).
    nonisolated public static func stepName(for patch: ShotPatch, count: Int) -> String {
        let fields = patch.changedFields
        guard fields.count == 1, let field = fields.first else { return L("shots.step.change") }
        switch field {
        case .status: return count > 1 ? L("shots.step.statusMany", count: count) : L("shots.step.status")
        case .name: return L("shots.step.rename")
        case .shotType: return L("shots.step.shotType")
        case .priority: return L("shots.step.priority")
        case .description: return L("shots.step.description")
        case .dialogue: return L("shots.step.dialogue")
        default: return L("shots.step.change")
        }
    }

    // MARK: Changes

    /// Changes `ids` with `patch` as ONE step on `undoManager`. Waits for the server; false
    /// when no shot could be changed (the store says why in `lastError`), and then there is no
    /// step. A length is not changed here (`ShotLengthEditor` moves the linked audio with it).
    @discardableResult
    public func update(_ ids: [String], _ patch: ShotPatch, undoManager: UndoManager?) async -> Bool {
        var patch = patch
        patch.duration = nil
        patch.sortOrder = nil
        let targets = ids.filter { store.shot($0) != nil }
        guard !targets.isEmpty, !patch.changedFields.isEmpty else { return false }
        // What each shot had before, for ⌘Z (only the patched fields are sent back).
        let before = Dictionary(uniqueKeysWithValues: targets.compactMap { id in store.shot(id).map { (id, $0) } })
        let changed = EditRef<[String]>([])
        let name = Self.stepName(for: patch, count: targets.count)
        let first = EditRef(true)
        return await withCheckedContinuation { continuation in
            history.attemptChecked(name, undoManager: undoManager, perform: { [weak self] in
                guard let self else { return false }
                // The first run changes every target; a redo only those that ⌘Z put back.
                let ids = first.value ? targets : changed.value
                var done: [String] = []
                for id in ids where await self.store.update(id, patch) { done.append(id) }
                changed.value = done
                if first.value {
                    first.value = false
                    continuation.resume(returning: !done.isEmpty)
                }
                return !done.isEmpty
            }, undo: { [weak self] in
                guard let self else { return false }
                // Only shots whose fields still have what this step set: a change made since
                // by someone else stays.
                let still = changed.value.filter { id in self.store.shot(id).map(patch.isApplied(to:)) ?? false }
                var back: [String] = []
                for id in still {
                    guard let old = before[id] else { continue }
                    if await self.store.update(id, patch.reverting(to: old)) { back.append(id) }
                }
                changed.value = back
                if back.isEmpty {
                    self.notice = L("shots.step.undoSkipped")
                    return false
                }
                return true
            })
        }
    }

    /// A new shot at the end of the scene, as one step: ⌘Z puts it in the server's trash
    /// (`deleteShot`, which keeps it), ⇧⌘Z brings it back (`restoreShot`).
    @discardableResult
    public func create(in sceneId: String, name: String? = nil, description: String? = nil, undoManager: UndoManager?) async -> Shot? {
        guard var shot = await store.createShot(in: sceneId, name: name) else { return nil }
        if let description, await store.update(shot.id, ShotPatch(description: description)) {
            shot = store.shot(shot.id) ?? shot
        }
        await registerCreated(shot, name: L("shots.step.new"), undoManager: undoManager)
        return shot
    }

    /// A copy of the shot at the end of its scene (`ProjectStore.duplicateShot`), as one step:
    /// ⌘Z puts the copy in the trash, ⇧⌘Z brings it back.
    @discardableResult
    public func duplicate(_ id: String, undoManager: UndoManager?) async -> Shot? {
        guard let copy = await store.duplicateShot(id) else { return nil }
        await registerCreated(copy, name: L("shots.step.duplicate"), undoManager: undoManager)
        return copy
    }

    /// The step for a shot the server has just made: registered before this returns, so the
    /// Edit menu names it at once.
    private func registerCreated(_ shot: Shot, name: String, undoManager: UndoManager?) async {
        let id = shot.id, sceneId = shot.sceneId
        let first = EditRef(true)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            history.attemptChecked(name, undoManager: undoManager, perform: { [weak self] in
                // The first run: the shot is there already. A redo restores it from the trash.
                if first.value {
                    first.value = false
                    continuation.resume()
                    return true
                }
                guard let self else { return false }
                return await self.store.restoreShot(id, in: sceneId)
            }, undo: { [weak self] in
                guard let self else { return false }
                return await self.store.deleteShot(id)
            })
        }
    }

    // MARK: Moves

    public enum MoveOutcome: Sendable, Equatable {
        /// The server made the move (what happened to the linked audio).
        case moved(LinkedAudioMoves)
        /// Dropped on its own place (or a viewer): no step.
        case unchanged
        /// Refused for these locked tracks: `offer` is set, and there is no step.
        case locked([TimelineTrack])
        case failed(String)
    }

    /// The place in the scene's list without the shot that a drop before cell `dropBefore`
    /// means (`count` = after the last). Nil: the same place as now.
    nonisolated public static func target(from: Int, dropBefore: Int, count: Int) -> Int? {
        let clamped = max(0, min(dropBefore, count))
        let index = from < clamped ? clamped - 1 : clamped
        return index == from ? nil : index
    }

    /// Moves a shot to the place before cell `dropBefore` of scene `sceneId` (its own scene,
    /// or another; `dropBefore` = the number of shots there for after the last), the way the
    /// timeline moves one: the server moves the linked audio with it in one transaction, and
    /// ⌘Z moves it back with every clip in its old track. Refused for a locked track: `offer`.
    @discardableResult
    public func move(_ id: String, dropBefore: Int, in sceneId: String, unlock: [TimelineTrack] = [],
                     undoManager: UndoManager?) async -> MoveOutcome {
        guard let from = store.place(of: id) else { return .failed(L("shotLength.shotGone")) }
        let index: Int
        if from.sceneId == sceneId {
            guard let i = Self.target(from: from.index, dropBefore: dropBefore, count: store.shots(in: sceneId).count) else { return .unchanged }
            index = i
        } else {
            index = max(0, min(dropBefore, store.shots(in: sceneId).count))
        }
        let move = LinkedAudioMoveEdit.Move.shot(id: id, from: .init(sceneId: from.sceneId, index: from.index),
                                                 to: .init(sceneId: sceneId, index: index))
        let name = from.sceneId == sceneId ? L("shots.step.move") : L("shots.step.moveToScene")
        return await perform(move, name: name, unlock: unlock, undoManager: undoManager)
    }

    /// A move or a scene reorder from the timeline, the storyboard or the film strip: ONE path
    /// (`LinkedAudioMoveEdit` through `EditHistory.attempt`). `name`: the step's.
    @discardableResult
    public func perform(_ move: LinkedAudioMoveEdit.Move, name: String, unlock: [TimelineTrack] = [],
                        undoManager: UndoManager?) async -> MoveOutcome {
        let edit = LinkedAudioMoveEdit(move, unlock: unlock.map(\.id), store: store, api: api)
        let clipAliases = clipAliases, trackAliases = trackAliases
        edit.liveClip = { id in Self.follow(id, in: clipAliases) }
        edit.liveTrack = { id in Self.follow(id, in: trackAliases) }
        edit.onTrackRemade = { old, new in trackAliases.value[old] = new }
        let first = EditRef(true)
        return await withCheckedContinuation { continuation in
            history.attempt(name, undoManager: undoManager, perform: { [weak self] in
                var outcome: MoveOutcome
                do {
                    try await edit.perform()
                    outcome = .moved(edit.result ?? LinkedAudioMoves())
                } catch {
                    outcome = await self?.refusal(error, move: move, name: name) ?? .failed(error.localizedDescription)
                }
                await self?.onChange()
                if first.value {
                    first.value = false
                    continuation.resume(returning: outcome)
                } else if case .failed(let message) = outcome {
                    self?.lastError = message
                }
                return edit.done
            }, undo: { [weak self] in
                do { try await edit.undo() } catch { self?.lastError = error.localizedDescription }
                await self?.onChange()
            })
        }
    }

    /// "Lås upp spåret och flytta": the offered move with its tracks unlocked, one step.
    @discardableResult
    public func accept(_ offer: UnlockOffer, undoManager: UndoManager?) async -> MoveOutcome {
        if self.offer == offer { self.offer = nil }
        return await perform(offer.move, name: offer.name, unlock: offer.tracks, undoManager: undoManager)
    }

    /// The shots a move would shift: the one shot, or every shot of the scenes that change place.
    public func movingShots(_ move: LinkedAudioMoveEdit.Move) -> Set<String> {
        switch move {
        case .shot(let id, _, _): [id]
        case .scenes(_, let from, let to): LinkedAudio.movingShots(from: from, to: to, shots: { self.store.shots(in: $0) })
        case .length(let id, _, _): Set(store.timelineShots(ofStoryWith: id).drop { $0.id != id }.dropFirst().map(\.id))
        }
    }

    private func refusal(_ error: Error, move: LinkedAudioMoveEdit.Move, name: String) async -> MoveOutcome {
        guard (error as? APIError)?.isTrackLocked == true else {
            lastError = error.localizedDescription
            return .failed(error.localizedDescription)
        }
        // Which tracks: read them now (a collaborator may just have locked one).
        let clips = (try? await api.audioTracks(projectId: store.projectId)) ?? []
        let tracks = (try? await api.timelineTracks(projectId: store.projectId)) ?? []
        let locked = LinkedAudio.lockedTracks(for: movingShots(move), clips: clips, tracks: tracks)
        guard !locked.isEmpty else {
            lastError = TimelineTrack.lockedMessage(nil)
            return .failed(TimelineTrack.lockedMessage(nil))
        }
        offer = UnlockOffer(move: move, name: name, tracks: locked)
        return .locked(locked)
    }

    /// An id through a chain of aliases (ids that changed when an undo or redo made things again).
    nonisolated public static func follow(_ id: String, in aliases: EditRef<[String: String]>) -> String {
        var current = id
        var hops = 0
        while let next = aliases.value[current], hops < 64 { current = next; hops += 1 }
        return current
    }
}

// MARK: - What a patch changes, and its way back

public extension ShotPatch {
    enum Field: Sendable, Hashable {
        case name, description, dialogue, status, shotType, cameraMovement, thumbnailUrl, priority, assigneeId, dueDate
    }

    /// The fields this patch sets (not its length or its place).
    var changedFields: [Field] {
        var fields: [Field] = []
        if name != nil { fields.append(.name) }
        if description != nil { fields.append(.description) }
        if dialogue != nil { fields.append(.dialogue) }
        if status != nil { fields.append(.status) }
        if shotType != nil { fields.append(.shotType) }
        if cameraMovement != nil { fields.append(.cameraMovement) }
        if thumbnailUrl != nil { fields.append(.thumbnailUrl) }
        if priority != nil { fields.append(.priority) }
        if assigneeId != nil { fields.append(.assigneeId) }
        if dueDate != nil { fields.append(.dueDate) }
        return fields
    }

    /// True when `shot` has every value this patch sets (no one has changed them since).
    func isApplied(to shot: Shot) -> Bool {
        if let name, shot.name != name { return false }
        if let description, (shot.description ?? "") != description { return false }
        if let dialogue, (shot.dialogue ?? "") != dialogue { return false }
        if let status, shot.status != status { return false }
        if let shotType, shot.shotType != shotType { return false }
        if let cameraMovement, (shot.cameraMovement ?? "") != cameraMovement { return false }
        if let thumbnailUrl, shot.thumbnailUrl != thumbnailUrl { return false }
        if let priority, (shot.priority ?? 0) != priority { return false }
        if let assigneeId, shot.assigneeId != assigneeId.value { return false }
        if let dueDate, shot.dueDate.map({ ShotDueDate.storedDayString($0) }) != dueDate.value { return false }
        return true
    }

    /// The patch that puts the fields this one sets back as `old` had them.
    func reverting(to old: Shot) -> ShotPatch {
        var back = ShotPatch()
        if name != nil { back.name = old.name }
        if description != nil { back.description = old.description ?? "" }
        if dialogue != nil { back.dialogue = old.dialogue ?? "" }
        if status != nil { back.status = old.status }
        if shotType != nil { back.shotType = old.shotType }
        if cameraMovement != nil { back.cameraMovement = old.cameraMovement ?? "" }
        if thumbnailUrl != nil { back.thumbnailUrl = old.thumbnailUrl }
        if priority != nil { back.priority = old.priority ?? 0 }
        if assigneeId != nil { back.assigneeId = PatchField(old.assigneeId) }
        if dueDate != nil { back.dueDate = PatchField(old.dueDate.map { ShotDueDate.storedDayString($0) }) }
        return back
    }
}
