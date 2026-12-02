import Foundation

/// The agent API's changes of shots and scenes (`shots.update`, `shots.move`, `shots.delete`,
/// `scenes.reorder`), on the project's ONE queue of server calls (`EditQueue`), as the window's
/// own changes are.
///
/// Before, the agent called the store directly, round the queue. With an edit of the user's still
/// on its way in the queue (a rename in the shot list, a shot moved on the storyboard while a
/// timeline save waited), the agent's change of the same shot reached the server first, and the
/// user's older answer then came back and was shown over it: the window said one thing and the
/// server another (AgentUnsureStepsTests (c)). Now each runs after everything queued before it,
/// and the answer comes when it is done.
@MainActor
public enum AgentShotEdits {
    /// `shots.update`'s `duration`: the shot's new length, with the audio linked to the later shots.
    public static func setDuration(_ shotId: String, _ duration: Double, store: ProjectStore, queue: EditQueue) async throws -> LinkedAudioMoves {
        try await queue.run { try await store.agentSetDuration(shotId, duration) }
    }

    /// `shots.update`'s other fields, as the shot list's optimistic update; 400 with the server's
    /// words when it refused (the update is then undone in the window).
    public static func update(_ shotId: String, _ patch: ShotPatch, store: ProjectStore, queue: EditQueue) async throws {
        try await queue.run {
            store.lastError = nil
            await store.update(shotId, patch)
            if let error = store.lastError {
                store.lastError = nil
                throw AgentAPIError(.badRequest, "The server refused the change: \(error)")
            }
        }
    }

    /// `shots.move`: to `index` in `sceneId`, with its linked audio.
    public static func move(_ shotId: String, toScene sceneId: String, at index: Int, store: ProjectStore, queue: EditQueue) async throws -> LinkedAudioMoves {
        try await queue.run { try await store.moveShotWithAudio(shotId, toScene: sceneId, at: index) }
    }

    /// `shots.delete`: true when the server took it (`store.lastError` says why not).
    public static func delete(_ shotId: String, store: ProjectStore, queue: EditQueue) async throws -> Bool {
        try await queue.run { await store.deleteShot(shotId) }
    }

    /// `scenes.reorder`: the story's scenes in this order, with the audio linked to their shots.
    public static func reorder(_ sceneIds: [String], in storyId: String, store: ProjectStore, queue: EditQueue) async throws -> LinkedAudioMoves {
        try await queue.run { try await store.setSceneOrderWithAudio(sceneIds, in: storyId) }
    }
}
