import AVFoundation
import Foundation
import Observation
import SparkKit

// The agent API's transcripts: `audio.getTranscript`,
// `audio.setTranscript` and `audio.deleteTranscript` on the open project's audio clips. A change
// is one undo step in Flimmer, named "Begärt av Jämmer" when a sibling asked; ⌘Z puts back what
// was there before. The checks are SparkKit's (`AgentTranscript.check`).

extension AgentController {
    func transcriptOperation(_ name: String, _ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        let projectId = session.project.id
        let clipId = params["clipId"]?.stringValue ?? ""
        if name != "audio.getTranscript" { try Self.mayChange(session) }
        guard (try? await session.api.account())?.server?.transcripts == true else {
            throw AgentAPIError.unprocessable("server_too_old", "The Flimmer server this project is on has no transcripts yet. Its owner must update it.")
        }
        try await reloadTimeline(session)
        let clip = session.timelineAudio.track(clipId)
        let existing: AudioTranscript?
        do { existing = clip == nil ? nil : try await session.api.transcript(clipId: clipId, projectId: projectId) }
        catch { throw AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error) }
        switch name {
        case "audio.getTranscript":
            guard clip != nil else { throw AgentAPIError(.notFound, "There is no audio clip \(clipId) in the open project.") }
            guard let existing else { throw AgentAPIError(.notFound, "The clip \(clipId) has no transcript.") }
            return AgentTranscript.json(existing)
        case "audio.deleteTranscript":
            guard clip != nil else { throw AgentAPIError(.notFound, "There is no audio clip \(clipId) in the open project.") }
            guard let existing else { throw AgentAPIError(.notFound, "The clip \(clipId) has no transcript.") }
            do { try await session.api.deleteTranscript(clipId: clipId, projectId: projectId) }
            catch { throw AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error) }
            registerTranscriptUndo(session: session, clipId: clipId, before: existing, after: nil)
            return .object(["deleted": existing.id.map(JSONValue.string) ?? .null])
        default:
            let body = try AgentTranscript.check(params, openProjectId: projectId, clip: clip,
                                                 clipDeleted: DeletedAudioClips.shared.contains(clipId, projectId: projectId), existing: existing)
            let stored: APIClient.TranscriptStored
            do { stored = try await session.api.putTranscript(clipId: clipId, projectId: projectId, body) }
            catch { throw AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error) }
            // The transcript of a clip a sibling's plan just made is part of that plan's undo
            // step (SparkKit `SiblingPlanStep.join`); any other is a step of its own.
            let sibling = AgentCaller.sibling?.trimmingCharacters(in: .whitespaces) ?? ""
            if !joinPlanStep(stored.transcript, clipId: clipId, sibling: sibling, session: session) {
                registerTranscriptUndo(session: session, clipId: clipId, before: existing, after: stored.transcript)
            }
            TranscriptChanges.shared.changed(clipId)
            return AgentTranscript.answer(stored)
        }
    }

    /// One undo step: ⌘Z stores what was there before (or removes the new one); redo again.
    func registerTranscriptUndo(session: ProjectSession, clipId: String, before: AudioTranscript?, after: AudioTranscript?) {
        registerTranscriptUndo(session: session, target: .clip(clipId), before: before, after: after)
    }

    func registerTranscriptUndo(session: ProjectSession, target: TranscriptTarget, before: AudioTranscript?, after: AudioTranscript?) {
        let undoManager = session.undo.shots
        let sibling = AgentCaller.sibling?.trimmingCharacters(in: .whitespaces) ?? ""
        let name = SiblingRequestText.requestedBy(sibling.isEmpty ? AgentOperation.unnamedCaller : sibling)
        TranscriptUndo.register(on: undoManager, name: name, api: session.api, projectId: session.project.id, target: target, back: before, forth: after)
    }

    /// `assets.getTranscript`, `assets.setTranscript`, `assets.deleteTranscript`: a film's own
    /// sound, the take's asset (videoproducer `…/assets/:assetId/transcript`). The film must be a
    /// take of the open project; its length and whether it has sound are read from the file.
    func filmTranscriptOperation(_ name: String, _ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        let projectId = session.project.id
        let assetId = params["assetId"]?.stringValue ?? ""
        if name != "assets.getTranscript" { try Self.mayChange(session) }
        guard (try? await session.api.account())?.server?.transcripts == true else {
            throw AgentAPIError.unprocessable("server_too_old", "The Flimmer server this project is on has no transcripts yet. Its owner must update it.")
        }
        let take = session.store.allShots.lazy.flatMap { ($0.takes ?? []) + ($0.clips ?? []).flatMap { $0.takes ?? [] } }
            .first { $0.isVideo && $0.asset?.id == assetId }
        let existing: AudioTranscript?
        do { existing = take == nil ? nil : try await session.api.transcript(.asset(assetId), projectId: projectId) }
        catch { throw AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error) }
        switch name {
        case "assets.getTranscript":
            guard take != nil else { throw AgentAPIError(.notFound, "There is no film \(assetId) among the takes of the open project.") }
            guard let existing else { throw AgentAPIError(.notFound, "The film \(assetId) has no transcript.") }
            return AgentTranscript.json(existing)
        case "assets.deleteTranscript":
            guard take != nil else { throw AgentAPIError(.notFound, "There is no film \(assetId) among the takes of the open project.") }
            guard let existing else { throw AgentAPIError(.notFound, "The film \(assetId) has no transcript.") }
            do { try await session.api.deleteTranscript(.asset(assetId), projectId: projectId) }
            catch { throw AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error) }
            registerTranscriptUndo(session: session, target: .asset(assetId), before: existing, after: nil)
            TranscriptChanges.shared.changed(assetId)
            return .object(["deleted": existing.id.map(JSONValue.string) ?? .null])
        default:
            var duration: Double?
            var hasSound = false
            if let path = take?.asset?.url, let url = session.api.resolveMediaURL(path) {
                let film = AVURLAsset(url: url)
                if let seconds = try? await film.load(.duration).seconds, seconds.isFinite, seconds > 0 { duration = seconds }
                hasSound = !((try? await film.loadTracks(withMediaType: .audio)) ?? []).isEmpty
            }
            let body = try AgentTranscript.checkFilm(params, openProjectId: projectId, duration: duration, hasSound: hasSound, existing: existing)
            let stored: APIClient.TranscriptStored
            do { stored = try await session.api.putTranscript(.asset(assetId), projectId: projectId, body) }
            catch { throw AgentAPIError(.internal, AgentAPIError.serverWords(error)).carrying(error) }
            registerTranscriptUndo(session: session, target: .asset(assetId), before: existing, after: stored.transcript)
            TranscriptChanges.shared.changed(assetId)
            var answer = AgentTranscript.answer(stored)
            if case .object(var outer) = answer, case .object(var inner)? = outer["transcript"] {
                inner["assetId"] = .string(assetId)
                outer["transcript"] = .object(inner)
                answer = .object(outer)
            }
            return answer
        }
    }
}

/// Stores `state` for a clip or a film: a transcript (as it was, a correction kept as corrected), or none.
@MainActor
enum TranscriptUndo {
    static func store(_ state: AudioTranscript?, api: APIClient, projectId: String, target: TranscriptTarget) async {
        if let state { _ = try? await api.putTranscript(target, projectId: projectId, state.body(replaceEdited: true)) }
        else { try? await api.deleteTranscript(target, projectId: projectId) }
        TranscriptChanges.shared.changed(target.id)
    }

    static func register(on undoManager: UndoManager, name: String, api: APIClient, projectId: String, clipId: String,
                         back: AudioTranscript?, forth: AudioTranscript?) {
        register(on: undoManager, name: name, api: api, projectId: projectId, target: .clip(clipId), back: back, forth: forth)
    }

    static func register(on undoManager: UndoManager, name: String, api: APIClient, projectId: String, target: TranscriptTarget,
                         back: AudioTranscript?, forth: AudioTranscript?) {
        let undoTarget = TranscriptUndoTarget()
        TranscriptUndoTarget.alive.append(undoTarget)
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: undoTarget) { _ in
                MainActor.assumeIsolated {
                    register(on: undoManager, name: name, api: api, projectId: projectId, target: target, back: forth, forth: back)
                    UndoMenu.stepRegistered()
                    Task { await store(back, api: api, projectId: projectId, target: target) }
                }
            }
            undoManager.setActionName(name)
        }
    }
}

/// UndoManager does not retain its targets.
@MainActor
final class TranscriptUndoTarget {
    static var alive: [TranscriptUndoTarget] = []
}

/// Which clip's transcript changed last (the clip's mixer reads it again).
@MainActor
@Observable
final class TranscriptChanges {
    static let shared = TranscriptChanges()
    private(set) var generation: [String: Int] = [:]
    func changed(_ clipId: String) { generation[clipId, default: 0] += 1 }
}
