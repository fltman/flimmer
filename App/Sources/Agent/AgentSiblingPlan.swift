import Foundation
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "siblings")

// Send to Flimmer on the app's side (the series' Send to Flimmer contract): the uploads and the plan.
// The checks and the work are SparkKit's (`AgentUploads`, `SiblingPlanRequest`,
// `SiblingPlanContext`, `SiblingPlanRun`); here they meet the open project, the job registry,
// the undo history and the notice that says what Jämmer asked for.

extension AgentController {
    /// `uploads.*`: someone signed in; a new upload only for a user who may edit the open project.
    func uploadOperation(_ name: String, _ params: [String: JSONValue]) async throws -> JSONValue {
        if name == "uploads.create" {
            let (_, session) = try await readySession()
            try Self.mayChange(session)
        } else {
            _ = try signedIn()
        }
        return try await AgentUploadOperations.perform(name, params, store: .shared, body: AgentCaller.bodyFile)
    }

    /// A viewer is refused with 403, as the sibling protocol says (not 409).
    static func mayChange(_ session: ProjectSession) throws {
        guard session.project.myRole != .viewer else {
            throw AgentAPIError(.forbidden, "The user only views the project \(session.project.name) in Flimmer; an editor or the owner receives sound from a sibling.")
        }
        guard session.canEdit else {
            throw AgentAPIError(.notAvailable, "The project is offline in Flimmer, so it cannot be changed right now.")
        }
    }

    /// `audio.applySiblingPlan`: checked whole, then a dry run's answer or a job.
    func applySiblingPlan(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try Self.mayChange(session)
        let plan = try SiblingPlanRequest.parse(params)
        try await reloadTimeline(session)
        // A server from before Send to Flimmer cannot take the files or the flag (local mode's
        // helper always can: it comes with the app). With take groups each take joins its line's group.
        let server = try? await session.api.account()
        let resolved = try await siblingPlanContext(session, storyId: plan.storyId, uploadIds: plan.items.map(\.uploadId),
                                                    takeGroups: server?.server?.takeGroups == true).resolve(plan)
        guard server?.server?.audioWavUpload == true, server?.server?.audioClipMute == true else {
            throw AgentAPIError.unprocessable("server_too_old",
                "The Flimmer server this project is on cannot take sound from a sibling yet (it has no WAV upload or clip mute). Its owner must update it.")
        }
        if plan.dryRun { return resolved.dryRunJSON }

        let sibling = AgentCaller.sibling?.trimmingCharacters(in: .whitespaces) ?? ""
        let uploads = resolved.uploadIds
        // Reserved for this plan while it runs: no other plan may use them meanwhile.
        await AgentUploads.shared.markUsed(uploads)
        // A redo puts the clips and tracks back with the ids they had where the server can.
        // And an undo has the server keep the clips' files, so a redo needs none of the sibling's.
        let editing = SiblingPlanServer(api: session.api, projectId: session.project.id, keepsIds: server?.server?.redoIds == true,
                                        keepsFiles: server?.server?.redoKeepsFiles == true)
        let projectId = session.project.id
        let jobs = jobs
        var runner: Task<Void, Never>?
        // `jobs.cancel` waits for the plan to be taken back (`cancelAsync`), so its answer is the
        // job `canceled` with `result.rolledBack` and what is left (pass 10, error C).
        let job = jobs.start(kind: "siblingPlan", cancel: {
            guard let runner, !runner.isCancelled else { return .notSupported("The plan has already ended.") }
            runner.cancel()
            return .cancelled
        }, cancelAsync: {
            guard let runner, !runner.isCancelled else { return .notSupported("The plan has already ended.") }
            runner.cancel()
            await runner.value
            return .cancelled
        })
        jobs.update(job.id, AgentJobUpdate(.running, progress: 0))
        runner = Task { @MainActor [weak self, weak session] in
            do {
                let applied = try await SiblingPlanRun.apply(resolved, editing: editing,
                                                             file: { await AgentUploads.shared.keptFile($0) },
                                                             progress: { p in await MainActor.run { _ = jobs.update(job.id, AgentJobUpdate(.running, progress: p)) } })
                // The undo step first, then the job is done: a sibling that sends the plan's
                // transcripts as soon as it sees `done` finds the plan's step there to join. A
                // cancel that comes now is too late (the plan is whole, and ⌘Z takes it back):
                // the timeline is read outside this task, whose requests a cancel would stop.
                if let self, let session {
                    await Task { @MainActor in try? await self.reloadTimeline(session) }.value
                    self.registerPlanUndo(resolved: resolved, applied: applied, editing: editing, sibling: sibling, session: session, jobId: job.id)
                }
                jobs.update(job.id, AgentJobUpdate(.done, result: resolved.resultJSON(applied)))
                guard let self else { return }
                self.addSiblingNotices(Self.planNotices(resolved, applied: applied, sibling: sibling.isEmpty ? AgentOperation.unnamedCaller : sibling),
                                       operation: "audio.applySiblingPlan", sibling: sibling.isEmpty ? AgentOperation.unnamedCaller : sibling, projectId: projectId)
            } catch {
                // SiblingPlanRun took back what it had made, the way ⌘Z does (no undo step for
                // it): the uploads may be used again. What it could not take back is an undo
                // step of its own, named in the job's result and in the window.
                await AgentUploads.shared.release(uploads)
                let stopped = error as? SiblingPlanRun.Stopped
                let cause = stopped?.cause ?? error
                let left = stopped?.left ?? SiblingPlanApplied()
                var undoStep = false
                if !left.isEmpty, let self, let session {
                    undoStep = self.registerLeftoverUndo(left, editing: editing, sibling: sibling, session: session)
                    log.error("a stopped sibling plan left \(left.created.count) clips and \(left.createdTracks.count) tracks it could not take back")
                }
                let result = resolved.stoppedResultJSON(left, undoStep: undoStep)
                if cause is CancellationError {
                    jobs.update(job.id, AgentJobUpdate(.cancelled, result: result))
                } else {
                    log.error("sibling plan failed: \(cause.localizedDescription, privacy: .public)")
                    let agent = cause as? AgentAPIError
                    jobs.update(job.id, .failed(agent?.code ?? .internal, agent?.message ?? AgentAPIError.serverWords(cause)))
                }
                // Also when the job was already marked finished (a plain `cancel`): its result says it.
                for (key, value) in result { jobs.note(job.id, key, value) }
                if let session { await Task { @MainActor in try? await self?.reloadTimeline(session) }.value }
            }
        }
        return (jobs.job(job.id) ?? job).response
    }

    /// The open project as the plan is checked against: the requested story's timeline (or
    /// an empty one when the story is not in the project: `resolve` refuses that), the clips and
    /// tracks as just read, and the uploads.
    func siblingPlanContext(_ session: ProjectSession, storyId: String, uploadIds: [String], takeGroups: Bool = false) async throws -> SiblingPlanContext {
        let store = session.store
        let scenes = store.scenes.filter { $0.story.id == storyId }
        let sceneIds = Set(scenes.map(\.id))
        let shots = scenes.flatMap { store.shots(in: $0.id) }
        let audio = session.timelineAudio
        let layout = TimelineLayout(shots: shots, tracks: TimelineLayout.visibleClips(audio.tracks, sceneIds: sceneIds), lanes: audio.lanes)
        var uploads: [String: AgentUpload] = [:]
        for id in uploadIds { if let upload = await AgentUploads.shared.lookup(id) { uploads[id] = upload } }
        let projectId = session.project.id
        return SiblingPlanContext(projectId: projectId, storyIds: Set(store.stories.map(\.id)), layout: layout,
                                  clips: audio.tracks, tracks: audio.lanes, uploads: uploads,
                                  wasDeleted: { DeletedAudioClips.shared.contains($0, projectId: projectId) },
                                  mixTrackName: L("siblingPlan.mixTrack"), takeGroups: takeGroups)
    }

    /// What the notice says once the plan is done: the new clips, the muted originals, the
    /// track settings, and each thing the sibling only listed (in its own words).
    static func planNotices(_ plan: SiblingPlanResolved, applied: SiblingPlanApplied, sibling: String) -> [String] {
        var lines: [String] = []
        if !applied.created.isEmpty { lines.append(L("siblingPlan.notice.created", count: applied.created.count)) }
        if !applied.groups.isEmpty {
            // Which takes were muted, by name: the group's earlier active take may be another clip than the original.
            let names = plan.groupPlans.flatMap(\.heard).filter { applied.groupMuted.contains($0.id) }
            if let line = TakeGroups.silencedNotice(names.map(\.name)) {
                lines.append(line)
            }
        } else if !applied.muted.isEmpty { lines.append(L("siblingPlan.notice.muted", count: applied.muted.count)) }
        if !applied.previousTracks.isEmpty { lines.append(L("siblingPlan.notice.tracks", count: applied.previousTracks.count)) }
        let name = SiblingRequestText.name(sibling)
        for entry in plan.request.listed {
            let note = entry["note"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !note.isEmpty { lines.append(L("siblingPlan.notice.listed", note)) }
            else if entry["kind"]?.stringValue == "deleted" { lines.append(L("siblingPlan.notice.listedDeleted", name)) }
            else { lines.append(L("siblingPlan.notice.listedOther", name)) }
        }
        return lines
    }

    // MARK: Undo

    /// The whole plan is one undo step, "Begärt av Jämmer" (SparkKit `SiblingPlanStep`): ⌘Z
    /// takes away every new clip, puts each original's mute back as it was before this plan and
    /// the tracks as they were; ⇧⌘Z carries
    /// it out again with the same ids, from the files the server kept at ⌘Z
    /// (`ServerInfo.redoKeepsFiles`; else the sibling's uploads, while they are there). A redo
    /// that cannot be done says why in the window and in the plan's job (`planStepReported`). The FIRST transcript the same sibling sends for
    /// each of the plan's clips right after it joins the step; a second one for the same clip is
    /// a step of its own (`transcriptOperation`, `SiblingPlanStep.join`).
    func registerPlanUndo(resolved: SiblingPlanResolved, applied: SiblingPlanApplied, editing: SiblingPlanServer,
                          sibling: String, session: ProjectSession, jobId: String) {
        let undoManager = session.undo.shots
        let named = sibling.isEmpty ? AgentOperation.unnamedCaller : sibling
        let step = SiblingPlanStep(resolved: resolved, applied: applied, editing: editing,
                                   transcripts: SiblingPlanServerTranscripts(api: editing.api, projectId: editing.projectId),
                                   sibling: sibling, name: SiblingRequestText.requestedBy(named),
                                   file: { await AgentUploads.shared.keptFile($0) },
                                   changed: { [weak self, weak session] clips in
                                       for clip in clips { TranscriptChanges.shared.changed(clip) }
                                       guard let session else { return }
                                       try? await self?.reloadTimeline(session)
                                   })
        step.failed = { what, error in log.error("\(what, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        let projectId = session.project.id
        step.reported = { [weak self] report in self?.planStepReported(report, jobId: jobId, projectId: projectId) }
        planSteps.append(PlanStepEntry(projectId: projectId, step: step))
        step.register(on: undoManager)
    }

    /// What became of a plan after ⌘Z or ⇧⌘Z: in its job's result (`history`), which a sibling
    /// reading `jobs.get` sees, and, when it could not be done, in the project window with the
    /// reason in the app's words (`SiblingPlanProblemNotice`).
    func planStepReported(_ report: SiblingPlanStep.Report, jobId: String, projectId: Project.ID) {
        switch report {
        case .undone:
            jobs.note(jobId, "history", .object(["state": "undone"]))
        case .redone:
            jobs.note(jobId, "history", .object(["state": "redone"]))
            planProblems[projectId] = nil
        case .problem(let problem):
            jobs.note(jobId, "history", .object(["state": .string(problem.kind == .redo ? "redoFailed" : "undoFailed"),
                                                 "reason": .string(problem.reason), "message": .string(problem.agentText)]))
            planProblems[projectId] = problem.text { UserFacingError.message(for: $0) }
        }
    }

    /// What a stopped plan made and could not take back (`SiblingPlanRun.Stopped.left`): one
    /// undo step, "Begärt av Jämmer", and a notice that says ⌘Z removes it. Nothing a plan made
    /// stays on the timeline without a step (pass 10, error C). False without an undo history.
    func registerLeftoverUndo(_ left: SiblingPlanApplied, editing: SiblingPlanServer, sibling: String, session: ProjectSession) -> Bool {
        let undoManager = session.undo.shots
        let named = sibling.isEmpty ? AgentOperation.unnamedCaller : sibling
        let step = SiblingPlanLeftovers(left: left, editing: editing, name: SiblingRequestText.requestedBy(named),
                                        changed: { [weak self, weak session] _ in
                                            guard let session else { return }
                                            try? await self?.reloadTimeline(session)
                                        })
        step.register(on: undoManager)
        let count = left.created.count + left.createdTracks.count + left.muted.count + left.previousTracks.count
        addSiblingNotices([L("siblingPlan.notice.left", count: count)], operation: "audio.applySiblingPlan", sibling: named,
                          projectId: session.project.id)
        return true
    }

    func dismissPlanProblem(_ projectId: Project.ID) { planProblems[projectId] = nil }

    /// The plan step a transcript for `clipId` from `sibling` joins, if there is one
    /// (`SiblingPlanStep.join`): only the latest plan can be on top of the undo history.
    func joinPlanStep(_ transcript: AudioTranscript, clipId: String, sibling: String, session: ProjectSession) -> Bool {
        guard let step = planSteps.last(where: { $0.projectId == session.project.id })?.step else { return false }
        return step.join(transcript, clipId: clipId, sibling: sibling)
    }
}
