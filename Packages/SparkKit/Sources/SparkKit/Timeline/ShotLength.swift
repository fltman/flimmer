import Foundation
import Observation

// MARK: - A shot's length, from anywhere in the app

/// Every way to change a shot's length (the timeline's right edge, the shot inspector's
/// "Längd" and "Anpassa till videon", the shot list's length column) goes through one path:
/// `LinkedAudioMoveEdit(.length)` as one undo step via `EditHistory.attempt`. The server moves
/// the shots after it and re-tracks their linked audio in one transaction; ⌘Z sends
/// `restoreTracks`, so every clip goes back to its old track and a track the change made goes.
///
/// A new length that would shift linked audio in a locked track is refused (423
/// `track_locked`), as a move is. The editor then offers "Lås upp spåret och ändra" (`offer`),
/// which unlocks, changes and (on ⌘Z) changes back and locks again: one step.
@MainActor
@Observable
public final class ShotLengthEditor {
    public static var actionName: String { L("shotLength.actionName") }

    public enum Outcome: Sendable, Equatable {
        /// The server made the change (what happened to the linked audio).
        case changed(LinkedAudioMoves)
        /// Nothing to change (same length, or a viewer).
        case unchanged
        /// Refused for these locked tracks: `offer` is set.
        case locked([TimelineTrack])
        case failed(String)
    }

    /// A change refused for a locked track, waiting for "Lås upp spåret och ändra".
    public struct UnlockOffer: Sendable, Identifiable, Equatable {
        public let id = UUID()
        public var shotId: String
        public var duration: Double
        public var tracks: [TimelineTrack]
        public static func == (a: UnlockOffer, b: UnlockOffer) -> Bool { a.id == b.id }
    }

    /// Set when a change was refused for a locked track; the window offers to unlock.
    public var offer: UnlockOffer?
    /// The last failure, for the window to show.
    public var lastError: String?
    /// Called after every change, undo and redo (the timeline reloads its clips).
    @ObservationIgnored public var onChange: @MainActor () async -> Void = {}

    @ObservationIgnored public let history: EditHistory
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private let api: APIClient

    public init(store: ProjectStore, api: APIClient, history: EditHistory = EditHistory()) {
        self.store = store
        self.api = api
        self.history = history
    }

    /// Sets the shot's length as one undo step on `undoManager`. `unlock`: the tracks the user
    /// chose to unlock for it (the offer's). Waits for the server and returns what happened.
    @discardableResult
    public func change(_ shotId: String, to duration: Double, unlock: [TimelineTrack] = [],
                       undoManager: UndoManager?) async -> Outcome {
        guard let shot = store.shot(shotId) else { return .failed(L("shotLength.shotGone")) }
        let before = ProjectStore.timelineLength(of: shot)
        guard duration > 0, abs(before - duration) > 0.001 else { return .unchanged }
        let edit = LinkedAudioMoveEdit(.length(id: shotId, from: before, to: duration), unlock: unlock.map(\.id),
                                       store: store, api: api)
        let first = EditRef(true)
        return await withCheckedContinuation { continuation in
            history.attempt(Self.actionName, undoManager: undoManager, perform: { [weak self] in
                var outcome: Outcome
                do {
                    try await edit.perform()
                    outcome = .changed(edit.result ?? LinkedAudioMoves())
                } catch {
                    outcome = await self?.refusal(error, shotId: shotId, duration: duration) ?? .failed(error.localizedDescription)
                }
                await self?.onChange()
                // Only the first run answers the caller; a redo runs this again later.
                if first.value {
                    first.value = false
                    continuation.resume(returning: outcome)
                } else if case .failed(let message) = outcome {
                    self?.lastError = message
                }
                return edit.done
            }, undo: { [weak self] in
                do { try await edit.undo() } catch {
                    self?.lastError = L("shotLength.undoFailed", error.localizedDescription)
                }
                await self?.onChange()
            })
        }
    }

    /// "Lås upp spåret och ändra": the offered change with its tracks unlocked, one step.
    @discardableResult
    public func accept(_ offer: UnlockOffer, undoManager: UndoManager?) async -> Outcome {
        if self.offer == offer { self.offer = nil }
        return await change(offer.shotId, to: offer.duration, unlock: offer.tracks, undoManager: undoManager)
    }

    private func refusal(_ error: Error, shotId: String, duration: Double) async -> Outcome {
        guard (error as? APIError)?.isTrackLocked == true else {
            lastError = error.localizedDescription
            return .failed(error.localizedDescription)
        }
        // Which tracks: read them now (a collaborator may just have locked one).
        let clips = (try? await api.audioTracks(projectId: store.projectId)) ?? []
        let tracks = (try? await api.timelineTracks(projectId: store.projectId)) ?? []
        let locked = LinkedAudio.lockedTracks(forLengthOf: shotId, in: store.timelineShots(ofStoryWith: shotId),
                                              clips: clips, tracks: tracks)
        guard !locked.isEmpty else {
            lastError = TimelineTrack.lockedMessage(nil)
            return .failed(TimelineTrack.lockedMessage(nil))
        }
        offer = UnlockOffer(shotId: shotId, duration: duration, tracks: locked)
        return .locked(locked)
    }
}

public extension ShotPatch {
    /// The patch without its length, and the length: a new length goes through
    /// `ShotLengthEditor` (one undo step with the linked audio), the rest is a plain update.
    func splittingDuration() -> (rest: ShotPatch?, duration: Double?) {
        var rest = self
        rest.duration = nil
        let empty = rest.name == nil && rest.description == nil && rest.dialogue == nil && rest.status == nil
            && rest.shotType == nil && rest.cameraMovement == nil && rest.sortOrder == nil && rest.thumbnailUrl == nil
            && rest.priority == nil && rest.assigneeId == nil && rest.dueDate == nil
        return (empty ? nil : rest, duration)
    }
}

public extension ProjectStore {
    /// The shot's length on the timeline (the default when none is set).
    static func timelineLength(of shot: Shot) -> Double {
        (shot.duration ?? 0) > 0 ? shot.duration! : TimelineLayout.defaultShotDuration
    }

    /// The shots of the story that holds `shotId`, in timeline order (empty if it is unknown).
    func timelineShots(ofStoryWith shotId: String) -> [Shot] {
        guard let shot = shot(shotId), let storyId = scenes.first(where: { $0.id == shot.sceneId })?.story.id else { return [] }
        return scenes.filter { $0.story.id == storyId }.flatMap { shots(in: $0.id) }
    }
}

public extension LinkedAudio {
    /// What a refused change was going to do: move shots, or change a shot's length.
    enum Change: Sendable { case move, length }

    /// The locked tracks that hold audio linked to the shots after `shotId` on its timeline
    /// (`storyShots`, in order): a new length moves those clips, so the server refuses it
    /// until the tracks are unlocked. In track order.
    static func lockedTracks(forLengthOf shotId: String, in storyShots: [Shot], clips: [AudioTrack],
                             tracks: [TimelineTrack]) -> [TimelineTrack] {
        guard let index = storyShots.firstIndex(where: { $0.id == shotId }) else { return [] }
        return lockedTracks(for: Set(storyShots[(index + 1)...].map(\.id)), clips: clips, tracks: tracks)
    }

    static func unlockOfferTitle(_ tracks: [TimelineTrack], for change: Change) -> String {
        switch change {
        case .move: return unlockOfferTitle(tracks)
        case .length:
            if tracks.count == 1 { return L("shotLength.locked.one", tracks[0].name) }
            return L("shotLength.locked.many", TimelineTrack.quotedNames(tracks))
        }
    }

    static func unlockOfferButton(_ tracks: [TimelineTrack], for change: Change) -> String {
        switch change {
        case .move: return unlockOfferButton(tracks)
        case .length: return tracks.count == 1 ? L("shotLength.unlock.one") : L("shotLength.unlock.many")
        }
    }

    static func unlockOfferMessage(_ tracks: [TimelineTrack], for change: Change) -> String {
        let one = tracks.count == 1
        switch change {
        case .move: return one ? L("shotLength.unlock.move.message.one") : L("shotLength.unlock.move.message.many")
        case .length: return one ? L("shotLength.unlock.length.message.one") : L("shotLength.unlock.length.message.many")
        }
    }
}

public extension LinkedAudioMoveEdit.Move {
    var change: LinkedAudio.Change {
        if case .length = self { return .length }
        return .move
    }
}

// MARK: - The agent API

public extension LinkedAudioMoves {
    /// What the agent API answers about linked audio: which clips changed track and which
    /// tracks the change made.
    var agentJSON: JSONValue {
        .object([
            "retracked": .array(retracked.map { .object(["clipId": .string($0.clipId), "fromTrackId": .string($0.fromTrackId), "toTrackId": .string($0.toTrackId)]) }),
            "createdTracks": .array(createdTracks.map { .object(["id": .string($0.id), "name": .string($0.name), "position": .number(Double($0.position))]) }),
        ])
    }
}

public extension ProjectStore {
    /// `shots.update` with a `duration` (the agent API): the same server transaction as the
    /// timeline's length change, but not an undo step (an agent's change is not ⌘Z-undoable).
    /// Returns what happened to the linked audio, for the response. A length that would shift
    /// linked audio in a locked track is 422 `unprocessable` reason `track_locked`.
    func agentSetDuration(_ shotId: String, _ duration: Double) async throws -> LinkedAudioMoves {
        guard duration > 0, duration.isFinite else { throw AgentAPIError(.badRequest, "duration must be a positive number of seconds.") }
        do { return try await setShotDurationWithAudio(shotId, duration) } catch {
            lastError = nil
            if (error as? APIError)?.isTrackLocked == true {
                throw AgentAPIError.unprocessable("track_locked", "The new length would move audio linked to the shots after this one, and some of it is in a locked track; the user has to unlock that track first (Flimmer offers to when they change the length themselves). Nothing changed.")
            }
            throw AgentAPIError(.badRequest, "The server refused the change: \(error.localizedDescription)")
        }
    }
}
