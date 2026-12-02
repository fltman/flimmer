import Foundation
import Observation
import SparkKit

/// The project's audio clips and timeline tracks as the timeline shows them, shared with the
/// Copilot and the agent API: which clip is selected (what sibling tools act on), which are
/// muted, which tracks are soloed, and the list the sibling round trip adds its new take to.
@MainActor
@Observable
final class TimelineAudioModel {
    var tracks: [AudioTrack] = []
    /// Audio clips silenced in the preview (local to this Mac, never in the render). A clip a
    /// sibling take replaced is muted on the server with its own flag (`AudioTrack.muted`;
    /// on a server from before the flag: volume 0, and here too).
    var mutedTracks: Set<String> = []
    /// The timeline's tracks in order. Empty from a server without tracks (then the clips are
    /// packed into rows as before) and for a project without audio (its first clip brings
    /// "Ljud 1"; `tracksSupported` tells the two apart).
    var lanes: [TimelineTrack] = []
    /// The server has timeline tracks (it answered the track list).
    var tracksSupported = false
    /// Tracks soloed in the preview: local to this user and Mac, never sent to the server or
    /// into the render (saved per project in UserDefaults).
    var soloed: Set<String> = []
    /// The server has take groups (`ServerInfo.takeGroups`). Without it no group is shown and
    /// the timeline works as before.
    var takeGroupsSupported = false
    /// Take groups shown collapsed: per user and project on this Mac (`TakeGroupCollapse`),
    /// never on the server and no undo step.
    var collapsed: Set<String> = []

    /// The project's take groups (two or more clips with one `takeGroupId`), from `tracks`.
    var groups: [TakeGroup] { takeGroupsSupported ? TakeGroups.groups(in: tracks) : [] }

    func group(of clipId: String) -> TakeGroup? { groups.first { $0.contains(clipId) } }

    /// Each clip's mute and group as a write left them (until the timeline is read again).
    func apply(_ states: [String: TakeClipState]) {
        for (id, state) in states { if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i].apply(state) } }
    }

    /// What the preview plays.
    var mix: TimelineMix { TimelineMix(tracks: lanes, soloed: soloed, mutedClips: mutedTracks) }

    func lane(_ id: String?) -> TimelineTrack? { id.flatMap { id in lanes.first { $0.id == id } } }
    /// The clip last clicked on the timeline.
    var selectedId: String?

    var selected: AudioTrack? { selectedId.flatMap { id in tracks.first { $0.id == id } } }

    func load(api: APIClient, projectId: String) async throws {
        // Tracks first: reading them puts every clip in a track on the server.
        do { lanes = try await api.timelineTracks(projectId: projectId); tracksSupported = true }
        catch APIError.server(let status, _, _) where status == 404 { lanes = []; tracksSupported = false }   // a server without tracks
        tracks = try await api.audioTracks(projectId: projectId)
        // The first clip arrived between the two reads (it brought the first track): read them again.
        if tracksSupported, lanes.isEmpty, !tracks.isEmpty { lanes = try await api.timelineTracks(projectId: projectId) }
        if let selectedId, !tracks.contains(where: { $0.id == selectedId }) { self.selectedId = nil }
        if !takeGroupsSupported { takeGroupsSupported = await api.supportsTakeGroups() }
    }

    func track(_ id: String) -> AudioTrack? { tracks.first { $0.id == id } }

    /// A sibling take: the new track in, the original muted (with its own flag where the
    /// server has it, its volume kept; else volume 0 and muted here too).
    func addTake(_ take: SiblingTake) {
        tracks.removeAll { $0.id == take.newTrack.id }
        tracks.append(take.newTrack)
        if take.group != nil { apply(take.groupStates(after: true)) } else if take.mutedWithFlag { setMuted(take.original.id, true) } else {
            setVolume(take.original.id, 0)
            mutedTracks.insert(take.original.id)
        }
        selectedId = take.newTrack.id
    }

    /// Undoing a take: the new track out, the original unmuted (or its volume back).
    func removeTake(_ take: SiblingTake) {
        tracks.removeAll { $0.id == take.newTrack.id }
        if take.group != nil { apply(take.groupStates(after: false)) } else if take.mutedWithFlag { setMuted(take.original.id, false) } else {
            setVolume(take.original.id, take.previousVolume)
            mutedTracks.remove(take.original.id)
        }
        if selectedId == take.newTrack.id { selectedId = take.original.id }
    }

    /// A take from "Redigera i Jämmer" in or out (a save replaces the link's previous take),
    /// and the original: muted while a take of the link is on (with its flag, or volume 0).
    func apply(_ update: LinkedAudioTakes.Update) {
        if let removed = update.removed {
            tracks.removeAll { $0.id == removed.id }
            mutedTracks.remove(removed.id)
            if selectedId == removed.id { selectedId = update.added?.id ?? update.originalId }
        }
        if let added = update.added {
            tracks.removeAll { $0.id == added.id }
            tracks.append(added)
            selectedId = added.id
        }
        if update.mutedWithFlag {
            // 0 means muted with the flag; the volume itself is untouched.
            setMuted(update.originalId, update.originalVolume == 0)
            for (id, volume) in update.volumes { setMuted(id, volume == 0) }
            // A take group's write says each clip's mute and group itself.
            apply(update.groupStates)
            return
        }
        setVolume(update.originalId, update.originalVolume)
        if update.originalVolume == 0 { mutedTracks.insert(update.originalId) } else { mutedTracks.remove(update.originalId) }
        // The link's earlier takes stay on the timeline: muted under a newer take, or audible
        // again when the newer one was undone.
        for (id, volume) in update.volumes {
            setVolume(id, volume)
            if volume == 0 { mutedTracks.insert(id) } else { mutedTracks.remove(id) }
        }
    }

    private func setMuted(_ id: String, _ muted: Bool) {
        if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i].muted = muted }
    }

    private func setVolume(_ id: String, _ volume: Double) {
        if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i].volume = volume }
    }
}
