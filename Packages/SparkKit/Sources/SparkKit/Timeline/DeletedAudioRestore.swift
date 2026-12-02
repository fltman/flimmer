import Foundation

/// A clip the timeline deleted, as the delete's undo puts it back: its place and mix
/// (`AudioClipState`, with its shared mute and the shot it follows), the clip it is a take of
/// (`sourceTrackId`) and the name its file is uploaded under.
public struct DeletedAudioClip: Sendable, Equatable {
    /// The id it had when it was deleted (or got from the last undo).
    public var id: String
    public var name: String
    public var sceneId: String?
    /// The clip it is a new take of, by the id that clip had when this one was deleted.
    public var sourceTrackId: String?
    public var state: AudioClipState
    /// The take group it was in, and whether it was the active take (`TakeGroups`).
    public var takeGroupId: String?
    public var takeActive: Bool
    /// Made with a cloned voice (rule 9): the mark comes back with it.
    public var clonedVoice: ClonedVoiceMark?
    /// The takes made of it that were NOT deleted with it, by the ids they had then: the delete
    /// cleared their link on the server (ON DELETE SET NULL), and the undo links them again.
    public var keptTakes: [String]

    public init(id: String, name: String, sceneId: String?, sourceTrackId: String?, state: AudioClipState,
                takeGroupId: String? = nil, takeActive: Bool = false, clonedVoice: ClonedVoiceMark? = nil, keptTakes: [String] = []) {
        self.id = id
        self.name = name
        self.sceneId = sceneId
        self.sourceTrackId = sourceTrackId
        self.state = state
        self.takeGroupId = takeGroupId
        self.takeActive = takeActive
        self.clonedVoice = clonedVoice
        self.keptTakes = keptTakes
    }

    /// `others`: the project's clips that are not deleted with it (its takes among them keep their place to be linked again).
    public init(_ track: AudioTrack, name: String, others: [AudioTrack] = []) {
        self.init(id: track.id, name: name, sceneId: track.sceneId, sourceTrackId: track.sourceTrackId, state: track.clipState,
                  takeGroupId: track.takeGroupId, takeActive: track.takeActive == true, clonedVoice: track.clonedVoice,
                  keptTakes: others.filter { $0.sourceTrackId == track.id && $0.id != track.id }.map(\.id))
    }
}

/// What the delete's undo asks the server for.
public protocol DeletedAudioRestoring: Sendable {
    /// The id to give back (`id` in `upload-wav`, servers with `ServerInfo.redoIds` and the WAV upload).
    var keepsIds: Bool { get }
    func uploadAudio(_ file: URL, sceneId: String?, sourceTrackId: String?, timelineOffset: Double?, trackId: String?) async throws -> AudioTrack
    func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String) async throws -> AudioTrack
    func setAudioState(_ id: String, _ state: AudioClipState) async throws
    /// Marks the clip as made with a cloned voice (a server with `ServerInfo.clonedVoice`).
    func markClonedVoice(_ id: String, _ mark: ClonedVoiceMark) async throws
    /// Links `takes` to `original` again (a server with `ServerInfo.relinkTakes`).
    func relinkTakes(_ takes: [String], to original: String) async throws
}

public extension DeletedAudioRestoring {
    func markClonedVoice(_ id: String, _ mark: ClonedVoiceMark) async throws {}
    func relinkTakes(_ takes: [String], to original: String) async throws {}
}

/// The project's server, as the delete's undo uses it.
public struct DeletedAudioServer: DeletedAudioRestoring {
    public let api: APIClient
    public let projectId: String
    public let keepsIds: Bool
    /// The server links takes again (`ServerInfo.relinkTakes`).
    public let relinks: Bool

    /// `keepsIds` only where the server takes an id (`ServerInfo.redoIds`) and a WAV body (`audioWavUpload`).
    public init(api: APIClient, projectId: String, server: ServerInfo?) {
        self.api = api
        self.projectId = projectId
        self.keepsIds = server?.redoIds == true && server?.audioWavUpload == true
        self.relinks = server?.relinkTakes == true
    }

    public func uploadAudio(_ file: URL, sceneId: String?, sourceTrackId: String?, timelineOffset: Double?, trackId: String?) async throws -> AudioTrack {
        try await api.uploadAudio(file, projectId: projectId, sceneId: sceneId, sourceTrackId: sourceTrackId,
                                  timelineOffset: timelineOffset, trackId: trackId)
    }

    public func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String) async throws -> AudioTrack {
        let clip = try await api.uploadWAV(file, projectId: projectId, name: name, sceneId: sceneId, sourceTrackId: sourceTrackId,
                                           trackId: trackId, timelineOffset: timelineOffset, id: id)
        // Back with the id it had: no longer one this Mac removed.
        if clip.id == id { DeletedAudioClips.shared.forget(clip.id, projectId: projectId) }
        return clip
    }

    public func setAudioState(_ id: String, _ state: AudioClipState) async throws {
        try await api.setAudioState(id, projectId: projectId, state)
    }

    public func markClonedVoice(_ id: String, _ mark: ClonedVoiceMark) async throws {
        guard await api.supportsClonedVoice() else { return }
        try await api.updateAudio(id, projectId: projectId, AudioPatch(clonedVoice: mark))
    }

    public func relinkTakes(_ takes: [String], to original: String) async throws {
        guard relinks, !takes.isEmpty else { return }
        try await api.relinkTakes(takes, to: original, projectId: projectId)
    }
}

/// The answer of `POST …/audio/:id/relink-takes`.
public struct RelinkedTakes: Decodable, Sendable, Equatable {
    public var relinked: [String]
    public var unchanged: [String]
    public var skipped: [String]
}

public extension APIClient {
    /// Links `takes` to their original again (`POST …/audio/:id/relink-takes`; servers with `ServerInfo.relinkTakes`).
    @discardableResult
    func relinkTakes(_ takes: [String], to original: String, projectId: String) async throws -> RelinkedTakes {
        struct Body: Encodable { let takes: [String] }
        return try await post("/api/projects/\(projectId)/audio/\(original)/relink-takes", Body(takes: takes))
    }
}

/// ⌘Z after deleting clips: each one is uploaded again from the copy the delete kept, and comes
/// back as it was: its place, mix and shared mute, the shot it follows, and the clip it is a
/// take of (`sourceTrackId`, which an upload without it loses). Where the server can, it gets
/// the id it had, so what refers to it still finds it.
public enum DeletedAudioRestore {
    public struct Item: Sendable {
        public var clip: DeletedAudioClip
        public var file: URL
        public init(clip: DeletedAudioClip, file: URL) { self.clip = clip; self.file = file }
    }

    /// What came back: the id each clip has now (by the id it had), and the first error.
    public struct Restored: Sendable {
        public var ids: [String: String] = [:]
        public var failure: (any Error)?
    }

    /// The clips in the order to put them back: a clip's source before the clip, when both were
    /// deleted together (the take then points at its original's new id). Otherwise as given.
    public static func ordered(_ items: [Item]) -> [Item] {
        let byId = Dictionary(items.map { ($0.clip.id, $0) }, uniquingKeysWith: { a, _ in a })
        func depth(_ item: Item) -> Int {
            var d = 0
            var seen: Set<String> = [item.clip.id]
            var next = item.clip.sourceTrackId
            while let id = next, let parent = byId[id], seen.insert(id).inserted { d += 1; next = parent.clip.sourceTrackId }
            return d
        }
        return items.enumerated().sorted { a, b in
            let (da, db) = (depth(a.element), depth(b.element))
            return da != db ? da < db : a.offset < b.offset
        }.map(\.element)
    }

    /// Puts every clip back. `live` gives the id a clip has now (an earlier undo may have
    /// uploaded it again); `exists` says whether a clip is on the server, so a take whose
    /// original is gone comes back without the link instead of being refused.
    public static func restoreAll(_ items: [Item], on server: any DeletedAudioRestoring, isolation: isolated (any Actor)? = #isolation,
                                  live: (String) -> String = { $0 }, exists: (String) -> Bool) async -> Restored {
        var restored = Restored()
        for item in ordered(items) {
            let source = item.clip.sourceTrackId.flatMap { old -> String? in
                let now = live(old)
                if let back = restored.ids[old] ?? restored.ids[now] { return back }
                return exists(now) ? now : nil
            }
            do {
                restored.ids[item.clip.id] = try await restore(item, source: source, on: server)
            } catch {
                if restored.failure == nil { restored.failure = error }
            }
        }
        // The takes that were not deleted with their original get their link back (the delete cleared it).
        for item in items {
            guard let original = restored.ids[item.clip.id] else { continue }
            let takes = item.clip.keptTakes.map(live).filter(exists)
            guard !takes.isEmpty else { continue }
            do { try await server.relinkTakes(takes, to: original) } catch { if restored.failure == nil { restored.failure = error } }
        }
        return restored
    }

    /// The take group writes that put restored clips back in the groups they were in (an upload
    /// puts a clip in none): per group, the members it has now with their mute, and the restored
    /// clips, the one that was active active again when the group has no active take now (it
    /// was deleted with it), else muted. A group of fewer than two is not written. `restored`:
    /// each clip as it was deleted and the id it has now; `clips`: the project's clips now.
    public static func rejoining(_ restored: [(clip: DeletedAudioClip, id: String)], in clips: [AudioTrack]) -> [(groupId: String, body: TakeGroupBody)] {
        var order: [String] = []
        for r in restored { if let g = r.clip.takeGroupId, !order.contains(g) { order.append(g) } }
        return order.compactMap { groupId in
            let back = restored.filter { $0.clip.takeGroupId == groupId }
            let backIds = Set(back.map(\.id))
            let others = TakeGroups.ordered(clips.filter { $0.takeGroupId == groupId && !backIds.contains($0.id) })
            let activeNow = others.first { $0.takeActive == true }?.id
            let active = activeNow ?? back.first { $0.clip.takeActive }?.id
            let members = others.map { TakeGroupMember(id: $0.id, muted: $0.isMutedForAll) }
                + back.map { TakeGroupMember(id: $0.id, muted: $0.id == active ? ($0.clip.state.muted ?? false) : true) }
            guard members.count >= 2 else { return nil }
            return (groupId, TakeGroupBody(activeId: active, members: members, ifActiveId: activeNow))
        }
    }

    /// Uploads one clip again with `source` as the clip it is a take of; its id now.
    static func restore(_ item: Item, source: String?, on server: any DeletedAudioRestoring) async throws -> String {
        let clip = item.clip
        let offset = (max(0, clip.state.timelineOffset) * 1000).rounded() / 1000
        var made: AudioTrack?
        if server.keepsIds, item.file.pathExtension.lowercased() == "wav" {
            do {
                made = try await server.uploadWAV(item.file, name: clip.name, sceneId: clip.sceneId, sourceTrackId: source,
                                                  trackId: clip.state.trackId, timelineOffset: offset, id: clip.id)
            } catch let APIError.server(status, _, _) where status == 409 || status == 415 {
                // The id is in use, or the stored file is not a WAV this route takes: a new id.
                made = nil
            }
        }
        let track: AudioTrack
        if let made { track = made } else {
            track = try await server.uploadAudio(item.file, sceneId: clip.sceneId, sourceTrackId: source,
                                                 timelineOffset: offset, trackId: clip.state.trackId)
        }
        try await server.setAudioState(track.id, clip.state)
        // The mark of a clip made with a cloned voice comes back (a take got it from its original already).
        if let mark = clip.clonedVoice, track.clonedVoice == nil { try await server.markClonedVoice(track.id, mark) }
        return track.id
    }
}
