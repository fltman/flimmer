import Foundation
import Observation
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "agent")
/// Used on the server's queue (the X-Sibling log line), off the main actor.
nonisolated private let siblingRequestLog = Logger(subsystem: "com.brattoo.flimmer", category: "siblings")

/// The local agent API inside Flimmer: owns the loopback HTTP server (`AgentHTTPServer`,
/// started at launch) and performs operations from `AgentOperations` in the user's
/// signed-in session, on the main actor where the app's state lives.
///
/// Views register what they show: `RootView` the `AppSession`, `ProjectBrowserView` the
/// project list and workspace, `ProjectScreen` the open project. With several windows, the
/// most recently opened one is the one agents act on.
@MainActor
@Observable
final class AgentController {
    static let shared = AgentController()

    enum State: Equatable {
        case starting
        case running(port: UInt16)
        case failed(String)
    }

    private(set) var state: State = .starting

    var port: UInt16? { if case .running(let port) = state { port } else { nil } }
    var baseURL: String? { port.map { "http://127.0.0.1:\($0)" } }
    var guideURL: String? { baseURL.map { "\($0)/flimmer" } }

    @ObservationIgnored private var server: AgentHTTPServer?
    /// Long-running jobs started by agents (`generate.queue`), answered by `jobs.get`,
    /// `jobs.cancel` and `status.jobs`.
    @ObservationIgnored let jobs = AgentJobRegistry()
    /// The sibling plans in the undo history (UndoManager does not retain its targets), with
    /// the project each is in (they leave the history when it closes).
    @ObservationIgnored var planSteps: [PlanStepEntry] = []
    struct PlanStepEntry {
        let projectId: Project.ID
        let step: SiblingPlanStep
    }
    /// Why the last undo or redo of a sibling's plan could not be done, per project, until the
    /// user closes it (`SiblingPlanProblemNotice`).
    var planProblems: [Project.ID: String] = [:]
    @ObservationIgnored private weak var app: AppSession?
    @ObservationIgnored private var browser: BrowserHandle?
    @ObservationIgnored private var project: ProjectHandle?
    /// A project window that waits, before it reads the canvas, for the last save of a window of
    /// the same project that closed (SparkKit `PreviousCanvasSaveWait`, block reopen): what
    /// `projects.open` waits through, and what `status.get`'s `opening` says.
    @ObservationIgnored private var opening: (projectId: Project.ID, wait: PreviousCanvasSaveWait)?

    /// What the project browser offers: its project list and workspace-level commands.
    struct BrowserHandle {
        weak var nav: WorkflowNavigation?
        let workspace: () -> Workspace?
        let run: (WorkflowCommand) -> Void
        /// Reads the project list again, and returns when it has been read (an imported project).
        let reload: () async -> Void
    }

    /// The open project: its session, its mode and its command runner (`ProjectScreen.run`).
    struct ProjectHandle {
        let projectId: Project.ID
        weak var session: ProjectSession?
        let mode: () -> ProjectScreen.Mode
        /// A script is open beside which the script's tools work.
        let hasScript: () -> Bool
        /// Runs a command and returns when what it started has landed (`ProjectScreen.run`'s
        /// `CommandWork`: the comment pins loaded, the new shot made), so that `commands.run`
        /// answers after it.
        let run: (WorkflowCommand) async -> Void
    }

    // MARK: Lifecycle and registration

    /// Starts the server once (at launch).
    func start() {
        guard server == nil else { return }
        let jobs = jobs
        // An upload's body is streamed to a file (`AgentUploads`), never held in memory.
        let server = AgentHTTPServer(streamer: { request, port in await AgentUploads.shared.streamPlan(for: request, port: Int(port)) }) { request, port in
            // A sibling app (the series' shared rules): logged, never given extra rights.
            if let sibling = request.header("x-sibling") {
                siblingRequestLog.notice("\(request.method, privacy: .public) \(request.path, privacy: .public) requested by \(sibling, privacy: .public)")
            }
            // Who asked follows the request (`AgentAPI.handle` reads the header), and every
            // change a sibling asked for says so: "Requested by …" (the series' shared rules), set HERE
            // for all operations, never by an operation itself.
            let api = AgentAPI(port: Int(port), operations: AgentController.operations, jobs: jobs,
                               perform: { operation, params in try await AgentController.shared.performChecked(operation, params) },
                               preflight: { operation, params in await AgentController.shared.preflight(operation, params) },
                               requested: { operation, params, result, sibling in
                                   await AgentController.shared.siblingRequested(operation, params, result, by: sibling)
                               },
                               media: { path, range in try await AgentController.shared.media(path, range: range) },
                               mediaServer: { await AgentController.shared.app?.api.baseURL },
                               // Never waits for the main thread, a sibling or the link journal's files:
                               // the fresh status when the main actor gives it within 150 ms, else the
                               // last one, with what the background checks last found (AgentStatusBoard).
                               status: { @Sendable in await AgentStatusBoard.shared.answer { AgentController.shared.statusFields() } },
                               // What of the register is on this Mac (an app by its bundle id): read, never installed.
                               installed: { @Sendable in Requirements.probeThisMac() })
            return await api.handle(request)
        }
        self.server = server
        // Uploads whose hour is up are removed (and every one when Flimmer quits).
        Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await AgentUploads.shared.expire()
            }
        }
        Task {
            do {
                let port = try await server.start()
                state = .running(port: port)
                log.info("agent API on http://127.0.0.1:\(port, privacy: .public)")
            } catch {
                state = .failed(error.localizedDescription)
                log.error("agent API did not start: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func attach(_ app: AppSession) { self.app = app }

    func browserAppeared(_ handle: BrowserHandle) { browser = handle }

    func browserDisappeared(_ nav: WorkflowNavigation) {
        if browser?.nav === nav || browser?.nav == nil { browser = nil }
    }

    func projectOpened(_ handle: ProjectHandle) {
        project = handle
        // Another project is open: the one closed for its access is no longer told (block 403→404).
        closedForAccess = nil
    }

    // MARK: A project closed because the user lost access to it (block 403→404)

    /// The project closed because the user no longer reaches it, while its notice is there or
    /// until another project opens: `noProject`'s and `status.get`'s `closed`/`closedProject`.
    private(set) var closedForAccess: ProjectAccessLoss?

    func projectAccessLost(_ loss: ProjectAccessLoss) { closedForAccess = loss }

    /// A later signal said more about why (`ProjectAccess.onRefined`).
    func projectAccessRefined(_ projectId: Project.ID, _ reason: ProjectAccess.Reason) {
        if closedForAccess?.projectId == projectId { closedForAccess?.reason = reason }
    }

    /// The notice was closed (Stäng).
    func accessNoticeClosed(_ projectId: Project.ID) {
        if closedForAccess?.projectId == projectId { closedForAccess = nil }
    }

    /// Every operation's error passes here before it is answered (SparkKit `AgentProjectAccess`):
    /// a 404 may be the open project's access, which its `ProjectAccess` then decides (a probe).
    func performChecked(_ op: AgentOperation, _ params: [String: JSONValue]) async throws -> JSONValue {
        let session = project?.session
        do {
            return try await perform(op, params)
        } catch {
            throw await AgentProjectAccess.refine(error, access: session?.access, projectId: session?.project.id, closed: closedForAccess)
        }
    }

    /// The project's window waits for a closed window's save of it (`waits`), or no longer (nil).
    func projectOpening(_ projectId: Project.ID, waits: PreviousCanvasSaveWait?) {
        if let waits { opening = (projectId, waits) } else if opening?.projectId == projectId { opening = nil }
    }

    /// The window opening `projectId` waits for a closed window's save of it now.
    private func waitsForPreviousSave(_ projectId: Project.ID) -> Bool {
        opening?.projectId == projectId && opening?.wait.isWaiting == true
    }

    func projectClosed(_ projectId: Project.ID) {
        if project?.projectId == projectId { project = nil }
        // Its sibling plans leave the undo history, as the timeline's own steps do (so ⌘Z
        // elsewhere never edits it); a redo one of them still had lets the server delete the
        // files it kept for it.
        for entry in planSteps where entry.projectId == projectId { entry.step.forget() }
        planSteps.removeAll { $0.projectId == projectId }
        planProblems[projectId] = nil
    }

    // MARK: What a sibling app asked for

    /// The changes sibling apps have asked for since the user last closed the notice, shown
    /// in the notice area at the top of the project window (`SiblingRequestNoticeView`).
    /// Kept on disk between runs (`SiblingRequestNotices.standardFile`), not in the window's saved state.
    /// Per project: a notice is shown only in the project the change was made in, and kept per
    /// project between runs (`SiblingRequestBook`).
    let siblingRequests = SiblingRequestBook(file: SiblingRequestBook.standardFile, legacyFile: SiblingRequestNotices.standardFile)

    /// An operation that changes data was performed for a sibling: the one notice says what
    /// and by whom. (Called by the agent API for every such operation and batch step.)
    func siblingRequested(_ operation: AgentOperation, _ params: [String: JSONValue], _ result: JSONValue, by sibling: String) {
        var text = SiblingRequestText.describe(operation.name, params: params, result: result, name: changedName(operation.name, params, result))
        // A sibling replaced a transcript a person corrected: said so, and ⌘Z puts it back.
        if operation.name == "audio.setTranscript" || operation.name == "assets.setTranscript", result["transcript"]?["replacedEdited"] == .bool(true) {
            text = SiblingRequestText.transcriptReplaced(by: sibling)
        }
        // The project the change was made in: the open one (every operation that changes a
        // project's data needs it open). Without one there is no project to show it in.
        guard let projectId = project?.projectId else { return }
        notice(text, operation: operation.name, sibling: sibling, projectId: projectId)
    }

    /// Notices for a change that was made in `projectId` for a sibling, said after the fact
    /// (a plan's job, `AgentOperation.saidWhenJobEnds`): one line each.
    func addSiblingNotices(_ texts: [String], operation: String, sibling: String, projectId: Project.ID) {
        for text in texts { notice(text, operation: operation, sibling: sibling, projectId: projectId) }
    }

    /// The one place a sibling's notice is added.
    private func notice(_ text: String, operation: String, sibling: String, projectId: Project.ID) {
        siblingRequests.add(SiblingRequest(sibling: sibling, operation: operation, text: text), project: projectId)
    }

    /// What the changed thing is called, when the answer or the open project knows.
    private func changedName(_ operation: String, _ params: [String: JSONValue], _ result: JSONValue) -> String? {
        if let name = result["shot"]?["name"]?.stringValue { return name }
        guard let id = params["id"]?.stringValue, let store = project?.session?.store else { return nil }
        switch operation {
        case "shots.restore", "shots.update", "shots.move": return store.shot(id)?.name
        case "scenes.restore": return store.scenes.first { $0.id == id }?.scene.name
        case "stories.restore": return store.stories.first { $0.id == id }?.name
        default: return nil
        }
    }

    // MARK: Media by address (`media.get`)

    /// The bytes of one of the open project's own files, fetched in the user's session and
    /// passed on (`AgentMedia.serve`). Only what the open project shows is served.
    func media(_ path: String, range: String?) async throws -> AgentHTTPResponse {
        let (_, session) = try await readySession()
        return try await AgentMedia.serve(path: path, range: range, shown: shownMedia(session), api: session.api)
    }

    /// The own files the open project shows: every address on its canvases, its shots' takes
    /// and thumbnails, its sound, and its cover.
    private func shownMedia(_ session: ProjectSession) -> Set<String> {
        var addresses: [String] = []
        for node in session.canvas.allNodes { AgentMedia.addresses(in: .object(node.data), into: &addresses) }
        if let cover = session.project.thumbnailUrl { addresses.append(cover) }
        for ref in session.store.scenes {
            for shot in session.store.shots(in: ref.id) {
                if let thumbnail = shot.thumbnailUrl { addresses.append(thumbnail) }
                let takes = (shot.takes ?? []) + (shot.clips ?? []).flatMap { $0.takes ?? [] }
                for asset in takes.compactMap(\.asset) {
                    addresses.append(asset.url)
                    if let thumbnail = asset.thumbnailUrl { addresses.append(thumbnail) }
                }
            }
        }
        for track in session.timelineAudio.tracks { addresses.append(track.url) }
        return AgentMedia.ownPaths(in: addresses, server: session.api.baseURL)
    }

    // MARK: Performing operations

    func perform(_ op: AgentOperation, _ params: [String: JSONValue]) async throws -> JSONValue {
        switch op.name {
        case "status.get": return .object(statusFields())
        case "projects.list": return try projects()
        case "projects.open": return try await openProject(params.string("id"))
        case "project.exportPackage": return try exportPackage(params)
        case "project.importPackage": return try importPackage(params)
        case "mode.set": return try await setMode(params.string("mode"))
        case "timeline.seek": return try await seekTimeline(params)
        case "canvas.get": return try await canvasNodes()
        case "canvas.addNote": return try await addNote(params)
        case "canvas.updateNode": return try await updateNode(params)
        case "canvas.deleteNode": return try await deleteNode(params.string("id"))
        case "shots.list": return try await shots()
        case "shots.update": return try await updateShot(params)
        case "shots.move": return try await moveShot(params)
        case "shots.delete": return try await deleteShot(params.string("id"))
        case "shots.restore": return try await restoreShot(params.string("id"))
        case "trash.list": return try await trash()
        case "media.missing": return try await missingMedia()
        case "stories.restore", "scenes.restore": return try await restoreFromTrash(op.name, params.string("id"))
        case "scenes.list": return try await scenes()
        case "scenes.reorder": return try await reorderScenes(params)
        case "tracks.list": return try await timelineTracks()
        case "tracks.add": return try await addTrack(params)
        case "tracks.update": return try await updateTrack(params)
        case "tracks.delete": return try await deleteTrack(params)
        case "audio.move": return try await moveAudio(params)
        case "audio.applySiblingPlan": return try await applySiblingPlan(params)
        case "audio.getTranscript", "audio.setTranscript", "audio.deleteTranscript": return try await transcriptOperation(op.name, params)
        case "assets.getTranscript", "assets.setTranscript", "assets.deleteTranscript": return try await filmTranscriptOperation(op.name, params)
        case let name where AgentUploadOperations.names.contains(name): return try await uploadOperation(name, params)
        case "share.list":
            let (_, session) = try await readySession()
            return try await AgentShareOperations.list(projectId: session.project.id, role: session.project.myRole, api: session.api)
        case "share.revoke":
            let (_, session) = try await readySession()
            return try await AgentShareOperations.revoke(id: params.string("id"), confirm: params["confirm"]?.stringValue,
                                                         projectId: session.project.id, role: session.project.myRole, api: session.api)
        case "assets.delete", "assets.restore":
            let answer = try await AgentAssetOperations.perform(op.name, id: params.string("id"), api: try signedIn().api)
            // The open project's marks follow before the answer: `shots.list`'s
            // and `canvas.get`'s `fileMissing` say it at once.
            if let session = project?.session { await session.refreshMissingMedia(.assetsChanged) }
            return answer
        case "scripts.list": return try await scripts()
        case "scripts.get": return try await script(params.string("id"), format: params["format"]?.stringValue ?? "fountain")
        case "scripts.saveAsBranch", "scripts.saveAsNewScript": return try await keepJournaledText(op.name, params)
        case "commands.list": return try commands()
        case "commands.run": return try await runCommand(params.string("name"))
        case "generate.queue": return try await generate(params)
        #if DEBUG
        case AgentController.debugSiblingRoundTrip.name: return try await debugSiblingRoundTrip(params)
        case AgentController.debugSiblingCoverRoundTrip.name: return try await debugSiblingCoverRoundTrip(params)
        case AgentController.debugDropFiles.name: return try await debugDropFiles(params)
        case AgentController.debugPlayback.name: return TimelinePlayback.debugState(events: params["events"]?.stringValue != "0")
        case AgentController.debugCanvas.name: return try await debugCanvas()
        #endif
        default: throw AgentAPIError(.notFound, "\(op.name) is not implemented in this version of Flimmer.")
        }
    }

    func signedIn() throws -> AppSession {
        guard let app, app.phase == .signedIn else { throw AgentAPIError.notSignedIn }
        return app
    }

    func openSession() throws -> (ProjectHandle, ProjectSession) {
        _ = try signedIn()
        guard let project, let session = project.session else { throw AgentProjectAccess.noProject(closed: closedForAccess) }
        return (project, session)
    }

    /// The open project once everything its window loads has landed (SparkKit `SessionReadiness`,
    /// block agentready): its shots, catalogue, missing media and journal's replay, not only the
    /// project itself. 409 `not_ready` (with `notReady`) past `SessionReadiness.agentLimit`.
    func readySession() async throws -> (ProjectHandle, ProjectSession) {
        let (_, session) = try openSession()
        try await session.readiness.wait()
        // Asked again: the window may have closed or another project come in front meanwhile.
        let (handle, now) = try openSession()
        guard now === session else { throw AgentProjectAccess.noProject(closed: closedForAccess) }
        return (handle, now)
    }

    private func editable(_ session: ProjectSession) throws {
        guard session.canEdit else {
            throw AgentAPIError(.notAvailable, session.isOffline
                ? "The project is offline in Flimmer, so it cannot be changed right now."
                : "The user can only view this project, not change it.")
        }
    }

    // MARK: Status and projects

    /// The status as the main actor has it now, from memory only. `GET /api/v1/status` gets it
    /// through `AgentStatusBoard`, which adds `siblings`, `links`, `fresh` and `statusAt`.
    func statusFields() -> [String: JSONValue] {
        let info = Bundle.main.infoDictionary ?? [:]
        let signedIn = app?.phase == .signedIn
        let workspace = signedIn ? browser?.workspace() : nil
        return [
            // com.brattoo.flimmer, com.brattoo.flimmer.debug, or a guest copy's
            // com.brattoo.flimmer.debug.guest: siblings pair only with the same kind of build, and
            // the one who started a copy talks to the pid it started (the series' shared rules).
            "app": .object(AgentStatus.app(
                name: info["CFBundleDisplayName"] as? String ?? "Flimmer",
                version: info["CFBundleShortVersionString"] as? String ?? "",
                build: info["CFBundleVersion"] as? String ?? "",
                bundleID: Bundle.main.bundleIdentifier ?? AppIdentity.ownBundleIdentifier(),
                pid: Int(ProcessInfo.processInfo.processIdentifier),
                port: port.map { Int($0) })),
            // "local": on this Mac alone, with Flimmer's own helper; "server": a Flimmer server.
            "mode": AppMode.statusField(app?.mode),
            // Null in local mode: the helper's address is Flimmer's own business.
            "serverURL": AppMode.statusServerURL(app?.mode, serverURL: app?.serverURLString ?? ""),
            "signedIn": .bool(signedIn),
            // The display name only: an agent has no use for the e-mail address.
            "user": signedIn ? app?.user.map { .object(["name": .string($0.name)]) } ?? .null : .null,
            "workspace": workspace.map { .object(["id": .string($0.id), "name": .string($0.name)]) } ?? .null,
            "project": signedIn ? projectSummary() ?? .null : .null,
            // A project being opened that waits for the last canvas save of a window of it that
            // closed (`{projectId, waitingFor: "previous_save", since}`); null otherwise.
            "opening": signedIn ? opening.flatMap { $0.wait.agentStatus(projectId: $0.projectId) } ?? .null : .null,
            // The project closed because the user lost access to it (block 403→404), while its
            // notice is there: {projectId, name, reason, unsaved, keptOnThisMac, exportOffered}.
            "closedProject": signedIn ? closedForAccess?.agentJSON ?? .null : .null,
            // Screenplay text that has not reached the server, kept on this Mac:
            // {waiting: [{scriptId, name, state, blocks, since}], otherProjects}; null
            // without an open project. Read only.
            "scriptJournal": signedIn ? project?.session.map { ScriptJournalAgent.status(owner: $0.scriptOwner, open: $0.openScreenplay, journals: .shared) } ?? .null : .null,
            "selection": signedIn ? selection() ?? .null : .null,
            // The timeline's playhead (`timeline.seek` moves it): {playhead, frame, timecode, playing}.
            "timeline": signedIn ? project?.session.map { .object($0.timeline.agentFields) } ?? .null : .null,
            // Which providers have a key: names and booleans, never a key. On this Mac the
            // user's own keys; against a server the open project's workspace keys (the server
            // may have others).
            "providerKeys": signedIn ? providerKeys() : .null,
            // Work saved in Glimmer, Jämmer or Photoshop that never came back to the frontmost
            // project (read-only: fetching one in or throwing it away is the user's to do).
            "unreturnedEdits": signedIn ? unreturnedEdits() ?? .null : .null,
            "agentServer": .object([
                "url": baseURL.map(JSONValue.string) ?? .null,
                "port": port.map { .number(Double($0)) } ?? .null,
            ]),
            // Answers carry `mediaPath` + `mediaUrl` beside a media `url`, and `media.get` exists.
            "capabilities": .object(["mediaUrl": true]),
        ]
    }

    private func providerKeys() -> JSONValue {
        if ProviderKeyGate.shared.isLocal { return ProviderKeyGate.shared.statusJSON }
        return ProviderKeyGate.statusJSON(workspaceKeys: project?.session?.prompt.apiKeys)
    }

    /// The project agents act on: the one in the frontmost project window (`frontmost`).
    private func projectSummary() -> JSONValue? {
        guard let project, let session = project.session else { return nil }
        // The format is the open project's as it is now (it follows `project:updated`).
        let format = session.store.format.agentFields
        return .object(["id": .string(session.project.id), "name": .string(session.project.name),
                        "mode": .string(project.mode().rawValue), "frontmost": true]
            .merging(format) { current, _ in current })
    }

    /// What the user has selected in the frontmost project, read-only, so a sibling can resolve
    /// "det här klippet": the timeline's audio clip, the canvas nodes and the scene.
    private func selection() -> JSONValue? {
        guard let project, let session = project.session else { return nil }
        let audio = session.timelineAudio
        let clip = audio.selected
        // Its take group (collapsed takes): a lone clip left with a group id is in none.
        let group: TakeGroup? = clip.flatMap { c in audio.groups.first { $0.contains(c.id) } }
        var clipJSON: JSONValue = .null
        if let clip {
            var o: [String: JSONValue] = ["id": .string(clip.id), "name": .string(clip.originalName),
                                          "timelineOffset": .number(clip.timelineOffset),
                                          "linkedShotId": clip.linkedShotId.map(JSONValue.string) ?? .null,
                                          "trackId": clip.trackId.map(JSONValue.string) ?? .null]
            o["takeGroupId"] = group.map { JSONValue.string($0.id) } ?? .null
            o["takeActive"] = .bool(group?.activeId == clip.id)
            o["takeCount"] = .number(Double(group?.count ?? 1))
            // Made with a cloned voice (rule 9): `{voiceName, provider, model}`, null when not.
            o["clonedVoice"] = clip.clonedVoice?.json ?? .null
            clipJSON = .object(o)
        }
        return .object([
            "audioClip": clipJSON,
            "nodeIds": .array(session.canvas.selection.sorted().map(JSONValue.string)),
            "sceneId": session.store.selectedSceneId.map(JSONValue.string) ?? .null,
        ])
    }

    /// The frontmost project's unreturned edits, as its notice lists them.
    private func unreturnedEdits() -> JSONValue? {
        guard let project, let session = project.session else { return nil }
        let model = ProductionToolsState.of(session).unreturned
        return UnreturnedEdit.agentJSON(model.items) { model.targetExists($0) }
    }

    private func navigation() throws -> WorkflowNavigation {
        _ = try signedIn()
        guard let nav = browser?.nav else {
            throw AgentAPIError(.notAvailable, "Flimmer has no project window open. Ask the user to open one.")
        }
        return nav
    }

    private func projects() throws -> JSONValue {
        let nav = try navigation()
        let workspace = browser?.workspace()
        return .object([
            "workspace": workspace.map { .object(["id": .string($0.id), "name": .string($0.name)]) } ?? .null,
            "projects": .array(nav.projects.map { p in
                // The open project's format is the live one; the others' as the list was loaded.
                let open = project?.projectId == p.id ? project?.session : nil
                let format = (open?.store.format ?? p.format).agentFields
                return .object([
                    "id": .string(p.id), "name": .string(p.name),
                    "description": p.description.map(JSONValue.string) ?? .null,
                    "role": p.myRole.map { .string($0.rawValue) } ?? .null,
                    "updatedAt": .string(Self.iso(p.updatedAt)),
                    "isOpen": .bool(project?.projectId == p.id),
                    // The project in the frontmost project window: "this project".
                    "frontmost": .bool(project?.projectId == p.id && project?.session != nil),
                ].merging(format) { current, _ in current })
            }),
        ])
    }

    // MARK: Project packages (`.flimmerproject`)

    /// `project.exportPackage`: the project to a package file in a folder the user approved
    /// (Inställningar › Agenter), as a job. Owners and editors only. Everything about the path
    /// is checked before anything runs.
    private func exportPackage(_ params: [String: JSONValue]) throws -> JSONValue {
        let app = try signedIn()
        let nav = try navigation()
        let id = params.string("id")
        if let refusal = AgentAPIError.projectLookup(id: id, known: nav.projects.map(\.id), listLoaded: nav.projectsLoaded) { throw refusal }
        guard let project = nav.projects.first(where: { $0.id == id }) else { throw AgentAPIError(.notFound, "No project with id \(id).") }
        guard project.myRole != .viewer else {
            throw AgentAPIError(.notAvailable, "The user only reads the project \(project.name); its owners and editors export it.", reason: "read_only")
        }
        let overwrite = params["overwrite"] == .bool(true)
        let file = try AgentFolderStore.shared.access.file(params.string("path"), for: .write(overwrite: overwrite),
                                                           fileExtension: ProjectPackage.fileExtension)
        let transfer = ProjectPackageTransfer()
        // The canvas of every open window of the project is saved first (the two-second loop not
        // waited for), and a save the server refused for a node fails the job with the reason
        // (`canvas_refused`), never a package without the change.
        let owner = app.user.map { DraftOwner(userId: $0.id, workspaceId: project.workspaceId, projectId: project.id) }
        transfer.export(api: app.api, projectId: project.id, to: file, overwrite: overwrite,
                        saveCanvasFirst: CanvasSaveBeforeExport.openWindows(of: project.id, owner: owner))
        return jobs.startPackageTransfer(transfer, kind: "projectExport").response
    }

    /// `project.importPackage`: a package file in an approved folder, as a new project in the
    /// workspace the window shows, as a job. The package's manifest is read first: a file that is
    /// no package, or a newer one, is refused before anything runs.
    private func importPackage(_ params: [String: JSONValue]) throws -> JSONValue {
        let app = try signedIn()
        let nav = try navigation()
        guard let workspace = browser?.workspace() else {
            throw AgentAPIError(.notAvailable, "No workspace is open in Flimmer's window.")
        }
        guard WorkspaceAccess.canCreateProjects(role: workspace.role) else {
            throw AgentAPIError(.notAvailable, "The user only reads the workspace \(workspace.name), so no project can be imported into it.", reason: "read_only")
        }
        let file = try AgentFolderStore.shared.access.file(params.string("path"), for: .read, fileExtension: ProjectPackage.fileExtension)
        let summary: ProjectPackageSummary
        do { summary = try ProjectPackageSummary.read(file) } catch {
            switch error {
            case .newerFormat(let version):
                throw AgentAPIError(.badRequest, "The package has format version \(version); this Flimmer reads version \(ProjectPackage.formatVersion). Update Flimmer.", reason: "newer_format")
            case .notAPackage:
                throw AgentAPIError(.badRequest, "The file is not a Flimmer project package.", reason: "not_a_package")
            case .unreadable(let why):
                throw AgentAPIError(.badRequest, "The package could not be read: \(why)", reason: "unreadable")
            }
        }
        let transfer = ProjectPackageTransfer()
        // The job is done only when the project list has been read again with the new project in
        // it (SparkKit `ImportedProjectListing`, block agentready): `projects.list` and
        // `projects.open` have it at once. The answer is the job, which waits for it.
        let listing = ImportedProjectListing()
        let reload = browser?.reload
        listing.follow(transfer, reload: { await reload?() }, listed: { [weak nav] id in nav?.projects.contains { $0.id == id } ?? false })
        transfer.importPackage(api: app.api, file: file, workspaceId: workspace.id, summary: summary, local: app.api.isLocal)
        return jobs.startPackageTransfer(transfer, kind: "projectImport", listing: listing).response
    }

    private func openProject(_ id: String) async throws -> JSONValue {
        let nav = try navigation()
        // Shortly after launch the list has not been read: 409 "projektet laddas" (the agent
        // waits and asks again), never a wrong 404. A real unknown id is 404 once it is loaded.
        if let refusal = AgentAPIError.projectLookup(id: id, known: nav.projects.map(\.id), listLoaded: nav.projectsLoaded) {
            // Not in this workspace's list. If the account can reach the project in ANOTHER
            // workspace, say that (409 `other_workspace`, with its name) instead of "no such
            // project": the server is asked for the project (a free read), and the workspace
            // is never switched for an agent.
            if refusal.code == .notFound, let app, let found = try? await app.api.project(id),
               found.workspaceId != browser?.workspace()?.id {
                let name = (try? await app.api.workspaces())?.first { $0.id == found.workspaceId }?.name
                throw AgentAPIError.projectInOtherWorkspace(id: id, workspaceId: found.workspaceId, workspaceName: name)
            }
            throw refusal
        }
        if project?.projectId != id || project?.session == nil {
            // No signed-in account yet (a switch to Work on This Mac on its way): the window would
            // wait for it, so the agent is told at once (SparkKit `AgentProjectOpening`, block export B2).
            if let refusal = AgentProjectOpening.refusal(userId: app?.user?.id) { throw refusal }
            // Listed on the other side after a switch of mode: the window would open nothing.
            if let app, let elsewhere = ProjectElsewhere.check(projectId: id, projectName: "", listedOn: nav.projectsListedOn,
                                                               workingOn: app.api.isLocal ? .local : .server,
                                                               serverReachable: false, serverSignedIn: false) {
                throw elsewhere.agentError
            }
            // As clicking it in the sidebar: through the open project's question.
            nav.selection = id
            // Wait until the project screen has loaded the canvas and registered its session:
            // 20 s, not counting the time its window waits for the last save of a window of the
            // same project that closed (SparkKit `AgentProjectOpening`, block reopen).
            var limits = AgentProjectOpening(start: .now)
            while project?.projectId != id || project?.session == nil {
                // The project the user has open has canvas changes the server did not take, and
                // the user is being asked about them: the agent is told at once, not kept waiting.
                if nav.gate.isAsking {
                    throw AgentAPIError.unprocessable("unsaved_canvas", "The project the user has open has canvas changes that could not be saved, and Flimmer is asking the user about them. Nothing was opened; ask again when the user has answered.")
                }
                if let refusal = AgentProjectOpening.refusal(userId: app?.user?.id) { throw refusal }
                if let elsewhere = nav.elsewhere, elsewhere.projectId == id { throw elsewhere.agentError }
                // The server answered 404 for it (an older list pointed at it, block 403→404).
                if let closed = closedForAccess, closed.projectId == id { throw AgentProjectAccess.lost(closed.reason, projectId: id, closed: closed) }
                try limits.check(now: .now, waitingForPreviousSave: waitsForPreviousSave(id))
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        // Answered only when everything the window loads has landed: the shots, the catalogue, the
        // missing media and the journal's replay (SparkKit `SessionReadiness`, block agentready);
        // at the limit 409 `not_ready` with what is still loading, never a quiet success.
        let (_, session) = try await readySession()
        return .object(["project": projectSummary() ?? .null, "canEdit": .bool(session.canEdit)])
    }

    private func setMode(_ raw: String) async throws -> JSONValue {
        let (project, _) = try await readySession()
        guard let mode = ProjectScreen.Mode(rawValue: raw) else { throw AgentAPIError(.badRequest, "Unknown mode \(raw).") }
        await project.run(.mode(mode))
        return .object(["mode": .string(project.mode().rawValue)])
    }

    // MARK: Canvas

    /// `media`: for a node with a file, where it is (`url`, `mediaPath`, `mediaUrl`) and whether
    /// the server still has it (`fileMissing`, `state`): SparkKit `AgentMedia.canvasNodeFields`.
    private static func nodeJSON(_ node: CanvasNode, media: [String: JSONValue] = [:]) -> JSONValue {
        let fields: [String: JSONValue] = [
            "id": .string(node.id), "type": .string(node.type.rawValue),
            "text": (node.text ?? node.label).map(JSONValue.string) ?? .null,
            "x": .number(node.x), "y": .number(node.y), "width": .number(node.width), "height": .number(node.height),
        ]
        return .object(fields.merging(media) { current, _ in current })
    }

    /// `media.missing`: asked of the server now (not the copy read when the project opened).
    private func missingMedia() async throws -> JSONValue {
        let (_, session) = try await readySession()
        let report: ProjectMissingMedia?
        do { report = try await session.api.projectMissingMedia(session.project.id) } catch {
            throw AgentAPIError(.internal, "The server did not answer which files are missing: \(UserFacingError.agentMessage(for: error))")
        }
        guard let report else { throw AgentMissingMedia.unsupported }
        return AgentMissingMedia.report(report)
    }

    private func canvasNodes() async throws -> JSONValue {
        let (_, session) = try await readySession()
        let canvas = session.canvas
        let nodes = canvas.allNodes.filter { $0.canvasId == canvas.currentCanvasId }.sorted { $0.zIndex < $1.zIndex }
        return .object(["canvasId": canvas.currentCanvasId.map(JSONValue.string) ?? .null,
                        "nodes": .array(nodes.map { node in
                            Self.nodeJSON(node, media: AgentMedia.canvasNodeFields(
                                url: node.url, missing: canvas.mediaAvailability(of: node),
                                server: session.api.baseURL, port: port.map { Int($0) }))
                        })])
    }

    private func addNote(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let canvas = session.canvas
        var point: CGPoint?
        let x = params["x"]?.doubleValue, y = params["y"]?.doubleValue
        if x != nil || y != nil {
            let centre = canvas.placementCenter
            point = CGPoint(x: x ?? centre.x - 100, y: y ?? centre.y - 75)
        }
        // The same path as Verktyg > Ny lapp: one commit, one ⌘Z step of its own, also when the
        // request arrives in the middle of the user's drag (`separateStep`).
        // Not the user's own edit: a fitted canvas stays fitted, so it is fitted again when the
        // notice about this request takes its room above the project (`keepingFit`).
        let node = canvas.keepingFit { canvas.separateStep { canvas.addStickyNote(at: point, text: params["text"]?.stringValue ?? "") } }
        return .object([
            "node": Self.nodeJSON(node),
            "undo": .object(["method": "DELETE", "path": .string(AgentRouter.path("/api/v1/canvas/nodes/{id}", ["id": node.id]))]),
        ])
    }

    private func existingNode(_ id: String, in session: ProjectSession) throws -> CanvasNode {
        guard let node = session.canvas.nodesByID[id] else {
            throw AgentAPIError(.notFound, "No node with id \(id) on the canvas (see GET /api/v1/canvas).")
        }
        guard !node.locked else { throw AgentAPIError.unprocessable("node_locked", "The node \(id) is locked; the user has to unlock it first.") }
        return node
    }

    private func updateNode(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let id = params.string("id")
        let node = try existingNode(id, in: session)
        let text = params["text"]?.stringValue, x = params["x"]?.doubleValue, y = params["y"]?.doubleValue
        guard text != nil || x != nil || y != nil else {
            throw AgentAPIError.unprocessable("nothing_to_change", "Nothing to change: give at least one of text, x and y.")
        }
        let textKey: String? = switch node.type {
        case .stickyNote, .textLabel: "text"
        case .group, .wormhole: "label"
        default: nil
        }
        if text != nil, textKey == nil { throw AgentAPIError.unprocessable("no_text", "A \(node.type.rawValue) node has no text.") }
        // One commit: one ⌘Z step of its own.
        session.canvas.keepingFit {
            session.canvas.separateStep {
                session.canvas.update(id) { node in
                    if let text, let textKey { node.data[textKey] = .string(text) }
                    if let x { node.x = x }
                    if let y { node.y = y }
                }
            }
        }
        return .object(["node": Self.nodeJSON(session.canvas.nodesByID[id] ?? node)])
    }

    private func deleteNode(_ id: String) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        _ = try existingNode(id, in: session)
        session.canvas.keepingFit { session.canvas.separateStep { session.canvas.remove([id]) } }
        guard session.canvas.nodesByID[id] == nil else { throw AgentAPIError(.internal, "The node could not be removed.") }
        return .object(["deleted": .string(id)])
    }

    // MARK: Shots

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private static func shotJSON(_ shot: Shot, sceneName: String?) -> JSONValue {
        .object([
            "id": .string(shot.id), "sceneId": .string(shot.sceneId),
            "sceneName": sceneName.map(JSONValue.string) ?? .null,
            "name": .string(shot.name),
            "description": shot.description.map(JSONValue.string) ?? .null,
            "status": .string(shot.status.rawValue),
            "priority": .number(Double(shot.priority ?? 0)),
            // Due dates are stored as 12:00 UTC on the day.
            "dueDate": shot.dueDate.map { .string(ShotDueDate.dayString($0, calendar: utc)) } ?? .null,
            "assigneeId": shot.assigneeId.map(JSONValue.string) ?? .null,
            "duration": shot.duration.map(JSONValue.number) ?? .null,
            "shotType": shot.shotType.map { .string($0.rawValue) } ?? .null,
            // The films its clips show: the address of a film's own transcript (`assets.*Transcript`).
            "films": .array(Self.films(of: shot)),
        ])
    }

    /// For each clip whose shown take is a film: the clip (null for a shot of one clip) and the film's asset id.
    static func films(of shot: Shot) -> [JSONValue] {
        if shot.hasMultipleClips {
            return shot.sortedClips.compactMap { clip in
                guard let take = Take.shown(among: shot.takes(for: clip)), take.isVideo, let id = take.asset?.id else { return nil }
                return .object(["clipId": .string(clip.id), "assetId": .string(id)])
            }
        }
        guard let take = shot.selectedTake, take.isVideo, let id = take.asset?.id else { return [] }
        return [.object(["clipId": .null, "assetId": .string(id)])]
    }

    private func shots() async throws -> JSONValue {
        let (_, session) = try await readySession()
        let store = session.store
        var list: [JSONValue] = []
        for ref in store.scenes {
            for shot in store.shots(in: ref.id) {
                // A shot whose shown take is a file the server no longer has says so (`fileMissing`, `state`).
                let missing = AgentMissingMedia.fields(session.missingMedia.availability(ofShot: shot))
                guard case .object(let fields) = Self.shotJSON(shot, sceneName: ref.scene.name) else { continue }
                list.append(.object(fields.merging(missing) { current, _ in current }))
            }
        }
        return .object(["shots": .array(list)])
    }

    private func updateShot(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let store = session.store
        let id = params.string("id")
        guard store.shot(id) != nil else {
            throw AgentAPIError(.notFound, "No shot with id \(id) in the open project (see GET /api/v1/shots).")
        }
        var patch = ShotPatch()
        patch.name = params["name"]?.stringValue
        patch.description = params["description"]?.stringValue
        patch.status = params["status"]?.stringValue.flatMap(ShotStatus.init(rawValue:))
        patch.priority = params["priority"]?.doubleValue.map { Int($0) }
        if let due = params["dueDate"] { patch.dueDate = PatchField(due.stringValue) }
        if let assignee = params["assigneeId"] { patch.assigneeId = PatchField(assignee.stringValue) }
        let duration = params["duration"]?.doubleValue
        let fields = ["name", "description", "status", "priority", "dueDate", "assigneeId", "duration"]
        guard fields.contains(where: { params[$0] != nil }) else {
            throw AgentAPIError.unprocessable("nothing_to_change", "Nothing to change: give at least one of \(fields.joined(separator: ", ")).")
        }
        // A new length first: it is refused as a whole when it would move audio in a locked
        // track, and then nothing else should have changed either.
        // On the project's queue, after the edits made before it (SparkKit `AgentShotEdits`, block agentready).
        var linkedAudio: LinkedAudioMoves?
        if let duration {
            linkedAudio = try await AgentShotEdits.setDuration(id, duration, store: store, queue: session.editQueue)
            // The later shots' audio moved (and may have changed track): the timeline shows it at once.
            try? await session.timelineAudio.load(api: session.api, projectId: session.project.id)
        }
        if patch.splittingDuration().rest != nil {
            // The same optimistic update as the shot list; it reverts and is 400 on failure.
            try await AgentShotEdits.update(id, patch, store: store, queue: session.editQueue)
        }
        guard let shot = store.shot(id) else { throw AgentAPIError(.notFound, "The shot \(id) is gone.") }
        let scene = store.scenes.first { $0.id == shot.sceneId }?.scene.name
        var reply: [String: JSONValue] = ["shot": Self.shotJSON(shot, sceneName: scene)]
        if let linkedAudio { reply["linkedAudio"] = linkedAudio.agentJSON }
        return .object(reply)
    }

    // MARK: Shot and scene moves, deleting and restoring shots

    private func existingShot(_ id: String, in session: ProjectSession) throws -> Shot {
        guard let shot = session.store.shot(id) else {
            throw AgentAPIError(.notFound, "No shot with id \(id) in the open project (see GET /api/v1/shots).")
        }
        return shot
    }

    private func moveShot(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let store = session.store
        let shot = try existingShot(params.string("id"), in: session)
        let sceneId = params["sceneId"]?.stringValue ?? shot.sceneId
        guard store.scenes.contains(where: { $0.id == sceneId }) else {
            throw AgentAPIError(.notFound, "No scene with id \(sceneId) in the open project (see GET /api/v1/scenes).")
        }
        let count = store.shots(in: sceneId).filter { $0.id != shot.id }.count
        let position = min(params["position"]?.doubleValue.map { Int($0) } ?? count, count)
        if let place = store.place(of: shot.id), place.sceneId == sceneId, place.index == position {
            throw AgentAPIError.unprocessable("nothing_to_change", "The shot is already there.")
        }
        let audio: LinkedAudioMoves
        do { audio = try await AgentShotEdits.move(shot.id, toScene: sceneId, at: position, store: store, queue: session.editQueue) } catch { throw Self.moveError(error) }
        // Linked audio followed the shot (and may have changed track): the timeline shows it at once.
        try? await session.timelineAudio.load(api: session.api, projectId: session.project.id)
        let moved = store.shot(shot.id) ?? shot
        return .object(["shot": Self.shotJSON(moved, sceneName: store.sceneName(moved.sceneId)), "linkedAudio": Self.linkedAudioJSON(audio)])
    }

    /// A refused shot move or scene reorder: audio linked to a moving shot in a locked track
    /// is 422 `track_locked`; anything else the server refused is 400.
    private static func moveError(_ error: Error) -> AgentAPIError {
        if (error as? APIError)?.isTrackLocked == true {
            return .unprocessable("track_locked", "Audio linked to the shot is in a locked track; the user has to unlock that track first (Flimmer offers to when they move it themselves).")
        }
        return AgentAPIError(.badRequest, "The server refused the move: \(UserFacingError.agentMessage(for: error))")
    }

    /// Which linked clips changed track and which tracks the move made.
    private static func linkedAudioJSON(_ audio: LinkedAudioMoves) -> JSONValue { audio.agentJSON }

    private func deleteShot(_ id: String) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        _ = try existingShot(id, in: session)
        guard try await AgentShotEdits.delete(id, store: session.store, queue: session.editQueue) else {
            throw AgentAPIError(.badRequest, "The server refused: \(session.store.lastError ?? "")")
        }
        try? await session.timelineAudio.load(api: session.api, projectId: session.project.id)
        return .object(["deleted": .string(id),
                        "restore": .object(["method": "POST", "path": .string("/api/v1/shots/\(id)/restore")])])
    }

    private func restoreShot(_ id: String) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        // One undo step in Flimmer; a shot whose scene is in the trash is refused (409), not an internal error.
        _ = try await AgentTrashOperations.restore(.shot(id), editor: session.structureTrash, undoManager: session.undo.shots)
        guard let shot = session.store.shot(id) else { throw AgentAPIError(.internal, "The shot was restored, but Flimmer could not read it back. GET /api/v1/shots lists it.") }
        return .object(["shot": Self.shotJSON(shot, sceneName: session.store.sceneName(shot.sceneId))])
    }

    private func trash() async throws -> JSONValue {
        let (_, session) = try await readySession()
        return try await AgentTrashOperations.list(projectId: session.project.id, workspaceId: session.project.workspaceId, api: session.api)
    }

    /// `stories.restore` and `scenes.restore`: out of the trash, as one undo step in Flimmer.
    private func restoreFromTrash(_ operation: String, _ id: String) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        guard let item = AgentTrashOperations.item(operation, id: id) else { throw AgentAPIError(.notFound, "\(operation) is not a trash operation.") }
        return try await AgentTrashOperations.restore(item, editor: session.structureTrash, undoManager: session.undo.shots)
    }

    private func scenes() async throws -> JSONValue {
        let (_, session) = try await readySession()
        let store = session.store
        return .object(["stories": .array(store.stories.map { story in
            .object(["id": .string(story.id), "name": .string(story.name),
                     "scenes": .array(story.sortedScenes.map { scene in
                         .object(["id": .string(scene.id), "name": .string(scene.name),
                                  "shotCount": .number(Double(store.shots(in: scene.id).count))])
                     })])
        })])
    }

    private func reorderScenes(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let store = session.store
        let storyId = params.string("id")
        guard store.stories.contains(where: { $0.id == storyId }) else {
            throw AgentAPIError(.notFound, "No story with id \(storyId) in the open project (see GET /api/v1/scenes).")
        }
        guard case .array(let raw) = params["sceneIds"] ?? .null else { throw AgentAPIError(.badRequest, "sceneIds must be an array of scene ids.") }
        let ids = raw.compactMap(\.stringValue)
        let current = store.sceneOrder(in: storyId)
        guard ids.count == raw.count, Set(ids) == Set(current), ids.count == current.count else {
            throw AgentAPIError(.badRequest, "sceneIds must be every scene of the story exactly once: \(current.joined(separator: ", ")).")
        }
        guard ids != current else { throw AgentAPIError.unprocessable("nothing_to_change", "The scenes are already in that order.") }
        let audio: LinkedAudioMoves
        do { audio = try await AgentShotEdits.reorder(ids, in: storyId, store: store, queue: session.editQueue) } catch { throw Self.moveError(error) }
        try? await session.timelineAudio.load(api: session.api, projectId: session.project.id)
        return .object(["storyId": .string(storyId), "sceneIds": .array(ids.map(JSONValue.string)), "linkedAudio": Self.linkedAudioJSON(audio)])
    }

    // MARK: Timeline tracks

    /// A server refusal in the family's terms: a locked track is 422 `track_locked`, a track
    /// that still has clips 422 `track_has_clips` (409 is only for the app's own state).
    private static func trackError(_ error: Error) -> AgentAPIError {
        guard let api = error as? APIError else { return serverError(error) }
        if api.isTrackLocked { return .unprocessable("track_locked", "The track is locked; the user has to unlock it first.") }
        if api.isTrackWithClips {
            return .unprocessable("track_has_clips", "The track has audio clips: give moveClipsTo, the track they should move to.")
        }
        if case .server(let status, let message, _) = api {
            if status == 404 || status == 403 { return AgentAPIError(.notFound, "No such track or clip in the open project.") }
            if status == 400 { return AgentAPIError(.badRequest, "The server refused the value: \(message)").carrying(error) }
        }
        return serverError(error)
    }

    private func trackJSON(_ track: TimelineTrack, session: ProjectSession) -> JSONValue {
        .object([
            "id": .string(track.id), "name": .string(track.name), "position": .number(Double(track.position)),
            "muted": .bool(track.muted), "locked": .bool(track.locked), "volume": .number(track.volume),
            "soloed": .bool(session.timelineAudio.soloed.contains(track.id)),
            "clipCount": .number(Double(session.timelineAudio.tracks.filter { $0.trackId == track.id }.count)),
        ])
    }

    /// Reads the tracks and clips again (the timeline shows the change at once).
    func reloadTimeline(_ session: ProjectSession) async throws {
        do { try await session.timelineAudio.load(api: session.api, projectId: session.project.id) }
        catch { throw Self.trackError(error) }
    }

    private func timelineTracks() async throws -> JSONValue {
        let (_, session) = try await readySession()
        try await reloadTimeline(session)
        return .object(["tracks": .array(session.timelineAudio.lanes.map { trackJSON($0, session: session) })])
    }

    private func addTrack(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        try await reloadTimeline(session)   // the project's first tracks come from its clips
        let name = params["name"]?.stringValue ?? TimelineTrack.nextName(after: session.timelineAudio.lanes)
        let track: TimelineTrack
        do { track = try await session.api.addTimelineTrack(projectId: session.project.id, name: name) } catch { throw Self.trackError(error) }
        try await reloadTimeline(session)
        return .object(["track": trackJSON(session.timelineAudio.lane(track.id) ?? track, session: session)])
    }

    private func existingTrack(_ id: String, in session: ProjectSession) async throws -> TimelineTrack {
        try await reloadTimeline(session)
        guard let track = session.timelineAudio.lane(id) else {
            throw AgentAPIError(.notFound, "No track with id \(id) in the open project (see GET /api/v1/timeline/tracks).")
        }
        return track
    }

    private func updateTrack(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let track = try await existingTrack(params.string("id"), in: session)
        if let v = params["volume"]?.doubleValue, !(0...1).contains(v) { throw AgentAPIError(.badRequest, "volume must be between 0 and 1.") }
        let patch = TrackPatch(name: params["name"]?.stringValue, position: params["position"]?.doubleValue.map { Int($0) },
                               muted: params["muted"]?.boolValue, locked: params["locked"]?.boolValue,
                               volume: params["volume"]?.doubleValue)
        guard !patch.isEmpty else {
            throw AgentAPIError.unprocessable("nothing_to_change", "Nothing to change: give at least one of name, position, muted, locked, volume.")
        }
        do { _ = try await session.api.updateTimelineTrack(track.id, patch) } catch { throw Self.trackError(error) }
        try await reloadTimeline(session)
        return .object(["track": trackJSON(session.timelineAudio.lane(track.id) ?? track.applying(patch), session: session)])
    }

    private func deleteTrack(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let track = try await existingTrack(params.string("id"), in: session)
        let target = params["moveClipsTo"]?.stringValue
        if let target, session.timelineAudio.lane(target) == nil {
            throw AgentAPIError(.notFound, "moveClipsTo: no track with id \(target) in the open project.")
        }
        do { try await session.api.deleteTimelineTrack(track.id, moveClipsTo: target) } catch { throw Self.trackError(error) }
        session.timelineAudio.soloed.remove(track.id)
        try await reloadTimeline(session)
        return .object(["deleted": .string(track.id), "movedClipsTo": target.map(JSONValue.string) ?? .null])
    }

    private func moveAudio(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        try await reloadTimeline(session)
        let audio = session.timelineAudio
        let id = params.string("id")
        guard let clip = audio.track(id) else {
            throw AgentAPIError(.notFound, "No audio clip with id \(id) in the open project.")
        }
        let trackId = params["trackId"]?.stringValue
        if let trackId, audio.lane(trackId) == nil {
            throw AgentAPIError(.notFound, "No track with id \(trackId) in the open project (see GET /api/v1/timeline/tracks).")
        }
        let offset = params["timelineOffset"]?.doubleValue
        if let offset, offset < 0 { throw AgentAPIError(.badRequest, "timelineOffset must be 0 or more.") }
        guard trackId != nil || offset != nil else {
            throw AgentAPIError.unprocessable("nothing_to_change", "Nothing to change: give trackId and/or timelineOffset.")
        }
        for lane in [audio.lane(clip.trackId), trackId.flatMap { audio.lane($0) }].compactMap({ $0 }) where lane.locked {
            throw AgentAPIError.unprocessable("track_locked", "The track \(lane.name) is locked; the user has to unlock it first.")
        }
        var state = clip.clipState
        if let offset { state.linkedShotId = nil; state.timelineOffset = offset }
        if let trackId { state.trackId = trackId }
        guard state != clip.clipState else { throw AgentAPIError.unprocessable("nothing_to_change", "The clip is already there.") }
        // Never on top of another clip in the same track (where it shows on the timeline it
        // would be placed by the user, so the agent is told instead).
        let start = state.linkedShotId == nil ? state.timelineOffset : nil
        if let start, let target = state.trackId {
            let length = clip.playLength
            let others = audio.tracks.filter { $0.id != clip.id && $0.trackId == target && $0.linkedShotId == nil }
            if others.contains(where: { $0.timelineOffset < start + length - 0.0001 && start < $0.timelineOffset + $0.playLength - 0.0001 }) {
                throw AgentAPIError.unprocessable("overlaps", "It would overlap another clip in that track; pick another time or track.")
            }
        }
        do { try await session.api.setAudioState(clip.id, projectId: session.project.id, state) } catch { throw Self.trackError(error) }
        try await reloadTimeline(session)
        let moved = audio.track(clip.id) ?? clip.applying(state)
        return .object(["audioClip": .object([
            "id": .string(moved.id), "name": .string(moved.originalName), "timelineOffset": .number(moved.timelineOffset),
            "linkedShotId": moved.linkedShotId.map(JSONValue.string) ?? .null, "trackId": moved.trackId.map(JSONValue.string) ?? .null,
        ])])
    }

    // MARK: Scripts

    private func scripts() async throws -> JSONValue {
        let (_, session) = try await readySession()
        let list: [Script]
        do { list = try await session.api.scripts(projectId: session.project.id) } catch { throw Self.serverError(error) }
        return .object(["scripts": .array(list.map { s in
            // `pending`: text of it waits on this Mac (`scripts.get` says what).
            .object(["id": .string(s.id), "name": .string(s.name), "updatedAt": .string(Self.iso(s.updatedAt)),
                     "pending": .bool(ScriptJournalAgent.pending(scriptId: s.id, owner: session.scriptOwner, open: session.openScreenplay, journals: .shared) != .null)])
        })])
    }

    private func script(_ id: String, format: String) async throws -> JSONValue {
        let (_, session) = try await readySession()
        let documents: [ScriptDocument]
        do { documents = try await session.api.scriptDocuments(projectId: session.project.id) } catch { throw Self.serverError(error) }
        guard let document = documents.first(where: { $0.id == id }) else {
            throw AgentAPIError(.notFound, "No script with id \(id) in the open project (see GET /api/v1/scripts).")
        }
        var result: [String: JSONValue] = ["id": .string(document.id), "name": .string(document.name), "format": .string(format)]
        // The text is the server's, as before; what of it waits on this Mac:
        // null, or {state, blocks, since}. The agent never chooses for the user.
        result["pending"] = ScriptJournalAgent.pending(scriptId: id, owner: session.scriptOwner, open: session.openScreenplay, journals: .shared)
        let blocks = document.blocks
        if format == "blocks" {
            result["blocks"] = .array(blocks.map { .object(["type": .string($0.element.rawValue), "text": .string($0.text)]) })
        } else {
            result["text"] = .string(ScreenplayExport.fountain(blocks, title: document.name))
        }
        return .object(result)
    }

    /// `scripts.saveAsBranch` and `scripts.saveAsNewScript`: the text
    /// that waits on this Mac for the user's choice, kept as a branch or a new script, read back,
    /// and only then let go. After the schema, the requirement and the price (`AgentAPI`): the
    /// project must be editable (409), then something must wait (422), then the server's answer.
    private func keepJournaledText(_ name: String, _ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        guard let owner = session.scriptOwner else { throw AgentAPIError.notSignedIn }
        let id = params.string("id")
        let given = params["name"]?.stringValue
        let answer = name == "scripts.saveAsBranch"
            ? try await ScriptJournalAgent.saveAsBranch(scriptId: id, name: given, owner: owner, open: session.openScreenplay,
                                                        journals: .shared, api: session.api)
            : try await ScriptJournalAgent.saveAsNewScript(scriptId: id, name: given, projectId: session.project.id, owner: owner,
                                                           open: session.openScreenplay, journals: .shared, api: session.api)
        session.pruneScriptJournalLines()
        return answer
    }

    /// A failed server call as a JSON error.
    private static func serverError(_ error: Error) -> AgentAPIError {
        AgentAPIError(.internal, "Flimmer's server answered with an error: \(UserFacingError.agentMessage(for: error))").carrying(error)
    }

    // MARK: The timeline's playhead

    /// `timeline.seek`: the playhead to a time, a timecode or a frame, never while the timeline
    /// plays, and never starting playback. View state: no undo step.
    private func seekTimeline(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        let given = ["seconds", "timecode", "frame"].filter { params[$0] != nil }
        guard given.count == 1 else {
            throw AgentAPIError(.badRequest, "timeline.seek takes exactly one of \"seconds\", \"timecode\" and \"frame\"; it got \(given.isEmpty ? "none" : given.joined(separator: ", ")).")
        }
        let transport = session.timeline
        let layout = session.storyTimelineLayout
        transport.rate = session.store.format.rate
        // The view keeps the length while it is shown (with what is dragged); otherwise it is the story's.
        if transport.onMove == nil { transport.duration = layout.duration }
        let reveal = params["reveal"]?.boolValue ?? true
        let result: TimelineTransport.SeekResult
        if let seconds = params["seconds"]?.doubleValue {
            result = transport.seek(to: seconds, by: .agent, reveal: reveal)
        } else if let frame = params["frame"]?.doubleValue {
            result = transport.seek(frame: Int(frame), by: .agent, reveal: reveal)
        } else {
            let timecode = params["timecode"]?.stringValue ?? ""
            guard let moved = transport.seek(timecode: timecode, by: .agent, reveal: reveal) else {
                throw AgentAPIError(.badRequest, "\"\(timecode)\" is not a timecode HH:MM:SS:FF at the project's \(transport.rate.label) frames per second (non-drop).")
            }
            result = moved
        }
        if case .refused(let reason) = result {
            throw AgentAPIError(.notAvailable, "\(reason.apiText). Nothing was moved.", reason: reason.code)
        }
        var answer = transport.agentFields
        let shot = layout.shot(at: transport.playhead)
        answer["shotId"] = shot.map { .string($0.shot.id) } ?? .null
        answer["sceneId"] = shot.map { .string($0.shot.sceneId) } ?? .null
        return .object(answer)
    }

    // MARK: Commands

    /// The window agents act on, as the registry sees it (the same reasons the menus and ⌘K give).
    private func commandState() -> CommandState {
        let session = project?.session
        let mode = project.flatMap { WorkMode(rawValue: $0.mode().rawValue) }
        return CommandState(hasWorkspace: browser?.nav != nil && browser?.workspace() != nil,
                            hasProject: session != nil, canEdit: session?.canEdit == true, mode: mode,
                            canvas: mode == .canvas ? session.map { CanvasCommandState($0.canvas) } : nil,
                            timeline: mode == .timeline ? session.map { TimelineCommandState(duration: $0.timeline.duration, playing: $0.timeline.isPlaying) } : nil,
                            hasScript: project?.hasScript() == true, stories: session?.store.stories.count ?? 0,
                            scenes: session?.store.scenes.count ?? 0)
    }

    private func commands() throws -> JSONValue {
        _ = try signedIn()
        let state = commandState()
        let allowed = AgentCommandPolicy.allowed.map { command in
            var row: [String: JSONValue] = [
                "name": .string(command.rawValue), "title": .string(command.apiTitle), "group": .string(command.apiGroup),
                "needsProject": .bool(AgentCommandPolicy.scope(command) == .project),
                "available": .bool(CommandRegistry.availability(command, in: state).isOn),
            ]
            // Why it cannot run now: the registry's reason, in English.
            if let reason = CommandRegistry.availability(command, in: state).reason {
                row["reason"] = .string(reason.apiText)
                row["reasonCode"] = .string(reason.code)
            }
            return JSONValue.object(row)
        }
        let excluded = CommandID.allCases.compactMap { command -> JSONValue? in
            guard case .excluded(let reason) = AgentCommandPolicy.access(command) else { return nil }
            return .object(["name": .string(command.rawValue), "reason": .string(reason)]
                .merging(AgentCommandPolicy.excludedFields(command)) { own, _ in own })
        }
        return .object(["commands": .array(allowed), "excluded": .array(excluded)])
    }

    private func runCommand(_ name: String) async throws -> JSONValue {
        _ = try signedIn()
        guard let command = WorkflowCommand(rawValue: name) else {
            throw AgentAPIError(.notFound, "No command named \(name) (see GET /api/v1/commands).")
        }
        if case .excluded(let reason) = AgentCommandPolicy.access(command) {
            throw AgentAPIError(.notFound, "\(name) is not offered to agents (\(reason)).")
        }
        // Asked again now: a command that went off since commands.list says the registry's reason.
        if case .off(let reason) = CommandRegistry.availability(command, in: commandState()) {
            throw AgentAPIError(.notAvailable, "\(name) cannot run now: \(reason.apiText).", reason: reason.code)
        }
        switch AgentCommandPolicy.scope(command) {
        // None is offered to agents today (helpManual brings the browser forward: `view`).
        case .app: break
        case .workspace: browser?.run(command)
        // Awaited: what the command started (the comment pins loading, the new shot) has landed
        // when the answer goes (`ProjectScreen.run`'s `CommandWork`, block agentready).
        case .project:
            if let project {
                if project.session != nil { try await project.session?.readiness.wait() }
                await project.run(command)
            }
        }
        return .object(["ran": .string(name)])
    }

    // MARK: Generation (paid; `AgentAPI` has already checked `allowPaid`)

    private func generate(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        // The explicit "allowPaid": true is the confirmation: no dialog is shown to an agent.
        let decision = PaidActionPolicy.decide(.generation, origin: .agent(allowPaid: params["allowPaid"] == .bool(true)))
        if case .refuse(let reason) = decision {
            throw AgentAPIError(.paidNotAllowed, "generate.queue \(reason)")
        }
        let bar = session.prompt
        // Sound on or off, only for a model with the choice (Veo 3); checked against the model that will run.
        let audio = params["generateAudio"]?.boolValue
        if let model = params["model"]?.stringValue {
            if bar.catalog.models.contains(where: { $0.id == model }) {
                bar.mode = .image
                bar.imageModelID = model
            } else if bar.catalog.videoModels.contains(where: { $0.id == model }) {
                bar.mode = .video
                bar.videoModelID = model
            } else {
                throw AgentAPIError(.badRequest, "The prompt bar offers no model \(model).")
            }
        }
        if let audio {
            guard bar.mode == .video, bar.videoModel?.audioChoice == true else {
                throw AgentAPIError(.badRequest, "generateAudio is only for a video model whose sound can be turned off (Veo 3); \(bar.mode == .video ? bar.videoModel?.id ?? "the selected model" : "the image mode") has none.")
            }
            bar.generateAudio = audio
        }
        let typed = bar.prompt
        bar.prompt = params.string("prompt")
        guard bar.canSubmit else {
            let reason = bar.agentDisabledReason ?? "The prompt bar cannot send right now."
            let missing = bar.missingKeyForAgent
            bar.prompt = typed
            // No key for the model's provider: said precisely, before anything is sent.
            if let missing { throw AgentAPIError.missingKey(missing, operation: "generate.queue") }
            throw AgentAPIError(.notAvailable, reason)
        }
        let model = bar.mode == .image ? bar.imageModelID : bar.videoModelID
        // `allowPaid` is not "whatever it costs": a price Flimmer does not know needs the
        // request's own `allowUnknownPrice`, every time. Nothing is remembered for an agent,
        // and what the user has ticked for the service in the window is not read here.
        // (The same rule as `preflight`, which a batch asks before any of its steps runs.)
        let quote = GenerationQuote(bar: bar)
        if let refusal = quote.refusal(allowUnknownPrice: params[AgentAPI.allowUnknownPrice] == .bool(true)) {
            bar.prompt = typed
            throw refusal
        }
        // The prompt bar's own send path (`ProjectSession.submitPrompt`), awaited: it returns
        // once the request is with the server, or at once if the generation waits in the queue.
        let generation = await bar.submit(api: session.api, coordinator: session.generation, canvas: session.canvas,
                                          workspaceId: session.project.workspaceId, projectId: session.project.id)
        guard let generation else {
            throw AgentAPIError(.internal, bar.submitError ?? "The prompt bar did not start a generation.")
        }
        // A job that follows the generation's row in the strip (answered with 202).
        let job = jobs.startGeneration(generation, in: session.generation)
        var answer: [String: JSONValue] = ["job": job.json, "mode": .string(bar.mode.rawValue), "model": model.map(JSONValue.string) ?? .null]
        // The price in the family's shape: an object with its currency, source and date, or null.
        answer.merge(quote.answerFields) { _, new in new }
        return .object(answer)
    }

    /// Asked by a batch for each of its paid steps BEFORE any step runs (`AgentAPI.Preflight`):
    /// an unknown price is found before anything runs, and the batch is refused whole. Changes
    /// nothing: the prompt bar's model and text are read, not set. Anything else that would stop
    /// the step (no project, an unknown model, no key) is said when the step runs, as before.
    func preflight(_ operation: AgentOperation, _ params: [String: JSONValue]) async -> AgentAPIError? {
        // What is missing first (with `requirement`), then the price.
        if let missing = missingRequirement(operation) { return missing }
        guard operation.name == "generate.queue", let (_, session) = try? openSession() else { return nil }
        // The price is read from the catalogue the window is still loading: it
        // is waited for, and when it is not there at the limit that is said, not a price of nothing.
        do { try await session.readiness.wait() } catch { return error }
        // The bar's own model: its provider's key before the price (a step's other model is checked when it runs).
        if params["model"] == nil, session.canEdit, let missing = session.prompt.missingKeyForAgent {
            return AgentAPIError.missingKey(missing, operation: operation.name)
        }
        guard let quote = GenerationQuote(bar: session.prompt, model: params["model"]?.stringValue, audio: params["generateAudio"]?.boolValue) else { return nil }
        return quote.refusal(allowUnknownPrice: params[AgentAPI.allowUnknownPrice] == .bool(true))
    }

    /// The operation's `requires` as the window is now: nobody signed in, or no project open.
    private func missingRequirement(_ operation: AgentOperation) -> AgentAPIError? {
        switch operation.requires {
        case .nothing: return nil
        case .signedIn: return (try? signedIn()) == nil ? AgentAPIError.notSignedIn : nil
        case .openProject:
            if (try? signedIn()) == nil { return AgentAPIError.notSignedIn }
            return project?.session == nil ? AgentProjectAccess.noProject(closed: closedForAccess) : nil
        }
    }

    private static func iso(_ date: Date) -> String { date.formatted(.iso8601) }
}

/// What a generation with the prompt bar's settings costs, as the agent API states it: the unit
/// price as the server has it (a table price without a date is still a price here; the window
/// alone treats it as unknown), how many units, and what they come to.
@MainActor
struct GenerationQuote {
    let modelId: String?
    /// The price of one unit, or nil when the server lists none (or the prices are not read).
    let unit: AgentPrice?
    let quantity: Double
    let estimate: CostEstimate
    /// How a price of the register was worked out (its rule and parameters); nil for any other.
    let reckoned: ReckonedPrice?

    /// The prompt bar's selected model and settings.
    init(bar: PromptBarModel) {
        self.init(bar: bar, video: bar.mode == .video, image: bar.imageModel, clip: bar.videoModel)
    }

    /// Another model of the bar's catalogue (a batch step's `model`), with the bar's other
    /// settings; nil when the bar offers no such model. Nil `model`: the selected one. `audio`:
    /// the step's `generateAudio` (nil: the bar's choice).
    init?(bar: PromptBarModel, model: String?, audio: Bool? = nil) {
        guard let model else {
            self.init(bar: bar, video: bar.mode == .video, image: bar.imageModel, clip: bar.videoModel, audio: audio)
            return
        }
        if let image = bar.catalog.models.first(where: { $0.id == model }) {
            self.init(bar: bar, video: false, image: image, clip: nil)
        } else if let clip = bar.catalog.videoModels.first(where: { $0.id == model }) {
            self.init(bar: bar, video: true, image: nil, clip: clip, audio: audio)
        } else {
            return nil
        }
    }

    private init(bar: PromptBarModel, video: Bool, image: ImageModel?, clip: VideoModel?, audio: Bool? = nil) {
        if video {
            modelId = clip?.id
            let seconds = clip?.length(for: bar.videoDuration) ?? bar.videoDuration
            // The size the bar sends (in the model's own sizes): Wan 2.5's resolution follows it.
            let size = clip.flatMap { m in m.dimensions.first { $0.label == bar.dimension?.label } } ?? bar.dimension
            // The sound the request sends: the step's own, else the bar's choice, for a model with the choice (Veo 3).
            let sound = clip?.audioChoice == true ? (audio ?? bar.generateAudio) : nil
            estimate = .video(clip, seconds: seconds, width: size?.width, height: size?.height, audio: sound)
            if estimate == .unknown {
                unit = nil; quantity = 1; reckoned = nil
            } else if let price = clip?.price, let r = price.reckon(PriceCall(width: size?.width, height: size?.height, seconds: seconds, audio: sound)) {
                // A price of the register: its unit price at what the server sends, and how many units when that is the whole price.
                unit = AgentPrice(amount: r.unitPrice, per: price.per, origin: clip?.priceOrigin); quantity = r.quantity ?? 1; reckoned = r
            } else if let perSecond = clip?.costPerSecond, perSecond >= 0, seconds > 0 {
                unit = AgentPrice(amount: perSecond, per: "second", origin: clip?.priceOrigin); quantity = seconds; reckoned = nil
            } else {
                unit = estimate.usd.map { AgentPrice(amount: $0, per: "clip", origin: clip?.priceOrigin) }; quantity = 1; reckoned = nil
            }
        } else {
            modelId = image?.id
            let size = image.flatMap { m in m.dimensions.first { $0.label == bar.dimension?.label } } ?? bar.dimension
            let references = bar.references(for: image)
            estimate = .image(image, count: bar.numImages, width: size?.width, height: size?.height, references: references)
            if estimate != .unknown, let price = image?.price,
               let r = price.reckon(PriceCall(images: bar.numImages, width: size?.width, height: size?.height, referencePictures: references)) {
                unit = AgentPrice(amount: r.unitPrice, per: price.per, origin: image?.priceOrigin); quantity = r.quantity ?? Double(max(1, bar.numImages)); reckoned = r
            } else {
                quantity = Double(max(1, bar.numImages)); reckoned = nil
                unit = estimate == .unknown ? nil : image?.costPerImage.map { AgentPrice(amount: $0, per: "image", origin: image?.priceOrigin) }
            }
        }
    }

    /// 422 `unprocessable`, reason `unknown_price`, with `model` beside `error`; nil when the
    /// price is known or the request says `allowUnknownPrice` itself.
    func refusal(allowUnknownPrice: Bool) -> AgentAPIError? {
        guard var refusal = UnknownPriceRule.agentRefusal(operation: "generate.queue", priceKnown: unit != nil, allowUnknownPrice: allowUnknownPrice,
                                                          what: modelId.map { "the model \($0)" } ?? "the selected model") else { return nil }
        refusal.extra["model"] = modelId.map(JSONValue.string) ?? .null
        return refusal
    }

    /// `price` and `priceKnown`, and for a known price `quantity` and `total`.
    var answerFields: [String: JSONValue] {
        var fields = AgentPrice.fields(unit)
        if unit != nil, let total = estimate.usd {
            // No quantity where the price is not the unit price times one (Kling's first 5 s and then per second).
            if reckoned == nil || reckoned?.quantity != nil { fields["quantity"] = .number(quantity) }
            // An upper bound (a price per megapixel: fal does not define one) says so: `bound: "atMost"`.
            var totalFields: [String: JSONValue] = ["amount": .number(total), "currency": .string(AgentPrice.usd)]
            if estimate.isUpperBound { totalFields["bound"] = .string(PriceBound.atMost.rawValue) }
            fields["total"] = .object(totalFields)
            // A price of the register: the provider's own words for how it bills, and the parameters it was worked out from.
            if let reckoned {
                var reckoning: [String: JSONValue] = ["rule": reckoned.rule.map(JSONValue.string) ?? .null, "parameters": .object(reckoned.parameters)]
                if let bound = reckoned.bound { reckoning["bound"] = .string(bound.rawValue) }
                // A price per megapixel whose page says nothing of rounding: the amount without it, beside the bound.
                if let unrounded = reckoned.unrounded { reckoning["unrounded"] = .number(unrounded) }
                fields["reckoning"] = .object(reckoning)
            }
        }
        return fields
    }
}

// MARK: - Siblings

extension AgentController {
    /// The registry, plus in Debug builds the round-trip trigger used to test the sibling
    /// protocol without a (paid) Copilot request.
    nonisolated static var operations: [AgentOperation] {
        #if DEBUG
        AgentOperations.offered() + [debugSiblingRoundTrip, debugSiblingCoverRoundTrip, debugDropFiles, debugPlayback, debugCanvas]
        #else
        AgentOperations.offered()
        #endif
    }

    #if DEBUG
    /// DEBUG builds only: runs sibling calls on a timeline clip exactly as a Copilot reply's
    /// `sibling_call` actions would (tools from Jämmer's own /operations, steps batched, the
    /// new "(Jämmer)" take as one ⌘Z step), without asking a model.
    nonisolated static let debugSiblingRoundTrip = AgentOperation(
        "siblings.roundTrip", .POST, "/api/v1/debug/siblings/round-trip",
        summary: "DEBUG builds only. Runs sibling tool calls on a timeline audio clip as the Copilot would, and brings the result back as a new take. Default calls: jammer_gain +6 dB, then jammer_echo with a tail.",
        params: [
            AgentParam("trackId", .nonEmptyString, "Audio track id; default: the clip selected on the timeline."),
            AgentParam("calls", .array, "Tool calls `[{\"tool\": \"jammer_gain\", \"args\": {\"db\": 6}}]`; default: gain +6 dB, then echo."),
        ],
        undoable: true, requires: .openProject,
        example: .init(path: "/api/v1/debug/siblings/round-trip", body: #"{"trackId":"5c1e…"}"#,
                       response: #"{"documentName":"Flimmer – Repliken","take":{"name":"Repliken (Jämmer).wav","trackId":"9b2f…"}}"#))  // i18n:ok: the agent API's English example; Jämmer is a name

    private func debugSiblingRoundTrip(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let audio = session.timelineAudio
        if audio.tracks.isEmpty { try? await audio.load(api: session.api, projectId: session.project.id) }
        let id = params["trackId"]?.stringValue ?? audio.selectedId
        guard let id, let clip = audio.track(id) else {
            throw AgentAPIError(.notFound, "No audio track \(params["trackId"]?.stringValue ?? "selected") in the open project.")
        }
        audio.selectedId = clip.id
        var calls: [SiblingCall] = [
            SiblingCall(id: "debug-1", tool: "jammer_gain", args: ["db": 6]),
            SiblingCall(id: "debug-2", tool: "jammer_echo", args: ["delay": 0.3, "feedback": 0.45, "mix": 0.4, "tail": true]),
        ]
        if case .array(let list)? = params["calls"] {
            calls = list.enumerated().map { i, item in
                let args: [String: JSONValue] = if case .object(let a)? = item["args"] { a } else { [:] }
                return SiblingCall(id: "debug-\(i + 1)", tool: item["tool"]?.stringValue ?? "", args: args)
            }
        }
        await session.siblings.refresh()
        // Never paid from here: allowPaid stays false.
        let outcome = await session.siblings.run(calls, offered: session.siblings.tools, clip: clip, allowPaid: false, undoManager: session.undo.shots)
        var body: [String: JSONValue] = [
            "results": .array(outcome.results.map { .object(["id": .string($0.id), "tool": .string($0.tool), "result": $0.result]) }),
            "summary": .string(outcome.englishSummary),  // the agent API is English, whatever the app's language
            "documentName": outcome.documentName.map(JSONValue.string) ?? .null,
            "undoRegistered": .bool(outcome.take != nil),
        ]
        if let take = outcome.take {
            body["take"] = .object([
                "trackId": .string(take.newTrack.id), "name": .string(take.newTrack.originalName),
                "timelineOffset": .number(take.newTrack.timelineOffset),
                "linkedShotId": take.newTrack.linkedShotId.map(JSONValue.string) ?? .null,
                "sourceTrackId": take.newTrack.sourceTrackId.map(JSONValue.string) ?? .null,
            ])
            body["original"] = .object(["id": .string(take.original.id), "volume": 0, "previousVolume": .number(take.previousVolume)])
        }
        return .object(body)
    }

    /// DEBUG builds only: uploads local files exactly as dropping them on the canvas from Finder
    /// does (`ProjectSession.uploadFiles`, the app's own upload), for live checks that may not
    /// touch Finder or an open panel. The sandbox still applies: the files must be where
    /// Flimmer can read them (its own container).
    nonisolated static let debugDropFiles = AgentOperation(
        "debug.dropFiles", .POST, "/api/v1/debug/drop-files",
        summary: "DEBUG builds only. Uploads local files as dropping them on the canvas does, at `x`,`y` or else at a free spot (the answer's `at` says where; `nodes` is what was added and `refused` what was not, per file with the reason, and the call fails only when nothing was added) (images and videos; sound becomes a timeline clip with an audio node; a GLB or glTF goes to the 3D library and becomes a model card, or is refused with the alert a drop shows: `modelRefusal`); with `asShots` also makes a shot of each uploaded image or video, as dragging the new nodes to the timeline does. On a server whose owner turned on automatic image analysis, the pictures are analysed (one paid call each, on the owner's key) only with `allowPaid`; without it the upload tells the server not to.",
        params: [
            AgentParam("paths", .strings, required: true, "Absolute paths of files the canvas takes that Flimmer can read (inside its container)."),
            AgentParam("x", .number, "Where the first file lands on the canvas (world coordinates), with `y`. Without them: a free spot, at x 80, below everything that is already to the right of it, so that several calls never stack their files on each other."),
            AgentParam("y", .number, "See `x`. Both or neither."),
            AgentParam("asShots", .boolean, "Also make a shot of each uploaded file, in the selected scene (the first scene otherwise)."),
            AgentParam("allowPaid", .boolean, "True lets the server's automatic image analysis run on the uploaded pictures, as it does for a drop by the user (it runs only on a server that has it on). Default false: never analysed."),
        ],
        undoable: true, requires: .openProject,
        example: .init(path: "/api/v1/debug/drop-files", body: #"{"paths":["/Users/…/Containers/com.brattoo.flimmer.debug/Data/tmp/still.png"]}"#,
                       response: #"{"at":{"x":80,"y":80},"modelRefusal":null,"nodes":[{"id":"upload-…","url":"/uploads/user/4f0c….png"}],"refused":[],"shots":0,"status":null}"#))

    /// DEBUG builds only: what the timeline preview's players are doing (`TimelinePlayback.debugState`),
    /// for live checks: whether anything is still playing after a stop cannot be heard by a script.
    nonisolated static let debugPlayback = AgentOperation(
        "debug.playback", .GET, "/api/v1/debug/playback",
        summary: "DEBUG builds only. The timeline preview's players right now: for each live playback its playhead, whether a run is on and its clock has started, every audio clip's and the film's player (rate, clock rate, time, expected time), players that are no longer part of a run (`strays`), and the latest play/stop events with their host times. For a silent run (`-muteAllPlayback YES`): every player has `muted`, `volume` and `outputGain` (what the app's own level leaves of it: 0 when muted, else its volume); `players` lists EVERY player the app has made that is alive (also the lightbox's, the canvas's sounds and the audio tools' previews), and `output` sums them up: `players`, `playing`, `audible` (playing with a gain above 0) and `maxOutputGain`. `audible: 0` with `maxOutputGain: 0` means that the app left nothing for the output device. `output.measured` is false: the numbers are read back from the players, not measured at the device. Each playback's `keeper` is the engine that keeps the output awake: it renders silence, and `mixerVolume` is its level read back from it.",
        params: [AgentParam("events", .oneOf(["0", "1"]), in: .query, "`0` leaves the event list out.")],
        example: .init(path: "/api/v1/debug/playback", response: #"{"host":412345.67,"output":{"audible":0,"basis":"each live AVPlayer's isMuted and volume, read back from the player; not a measurement of the output device","maxOutputGain":0,"measured":false,"players":2,"playing":2,"silentRun":true},"playbacks":[{"audio":[],"clockStarted":false,"keeper":{"mixerVolume":0,"renders":"silence","running":true},"origin":0,"playhead":0,"running":false,"strays":[],"video":null}],"players":[{"muted":true,"outputGain":0,"rate":1,"volume":1}]}"#))

    /// DEBUG builds only: what a click and a key on the canvas would meet right now. For live
    /// checks of "a click, then Return": whether the canvas has the keyboard, what is selected,
    /// which tool is on, whether the board is still as a fit left it (and so is fitted again
    /// when the room changes), and where the view is.
    nonisolated static let debugCanvas = AgentOperation(
        "debug.canvas", .GET, "/api/v1/debug/canvas",
        summary: "DEBUG builds only. The canvas's input state right now: `selection` (node ids), `tool`, `fit` (`automatic`: fitted again when the room changes; `user`; `none`), `zoom`, `viewportOrigin`, `viewSize`, and of the canvas view `firstResponder`, `firstResponderClass`, `keyWindow`, `spaceHeld`, `drag`, `editingText` (absent when no canvas is shown).",
        requires: .openProject,
        example: .init(path: "/api/v1/debug/canvas", response: #"{"canvasId":null,"drag":"none","editingText":false,"firstResponder":true,"firstResponderClass":"CanvasNSView","fit":"automatic","keyWindow":true,"selection":["upload-4f0c"],"spaceHeld":false,"tool":"select","viewSize":{"height":811,"width":1200},"viewportOrigin":{"x":-120,"y":-340},"zoom":0.29}"#))

    private func debugCanvas() async throws -> JSONValue {
        let (_, session) = try await readySession()
        let canvas = session.canvas
        var state: [String: JSONValue] = [
            "canvasId": canvas.currentCanvasId.map(JSONValue.string) ?? .null,
            "selection": .array(canvas.selection.sorted().map(JSONValue.string)),
            "tool": .string(canvas.tool.rawValue),
            "fit": .string(canvas.fitStateName),
            "zoom": .number(Double(canvas.zoom)),
            "viewportOrigin": .object(["x": .number(Double(canvas.viewportOrigin.x)), "y": .number(Double(canvas.viewportOrigin.y))]),
            "viewSize": .object(["width": .number(Double(canvas.viewSize.width)), "height": .number(Double(canvas.viewSize.height))]),
        ]
        if let view = CanvasNSView.latest, view.model === canvas { state.merge(view.debugInputState) { $1 } }
        return .object(state)
    }

    /// Where `debug.dropFiles` starts looking for a free spot.
    nonisolated static let debugDropOrigin = CGPoint(x: 80, y: 80)

    private func debugDropFiles(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        guard case .array(let list)? = params["paths"], !list.isEmpty else { throw AgentAPIError(.badRequest, "paths must list at least one file.") }
        let files = list.compactMap(\.stringValue).map { URL(fileURLWithPath: $0) }
        for file in files {
            guard FileManager.default.isReadableFile(atPath: file.path) else { throw AgentAPIError(.badRequest, "Flimmer cannot read \(file.path).") }
            guard APIClient.canvasDropRoute(for: file) != .unsupported else {
                throw AgentAPIError(.badRequest, "\(file.lastPathComponent) is not a file the canvas takes (\(APIClient.canvasDropTypes)).")
            }
        }
        // Where: the caller's point, or a free spot (never the same corner for every call).
        let x = params["x"]?.doubleValue, y = params["y"]?.doubleValue
        guard (x == nil) == (y == nil) else { throw AgentAPIError(.badRequest, "x and y go together: give both, or neither for a free spot.") }
        if let x, let y, !(x.isFinite && y.isFinite) { throw AgentAPIError(.badRequest, "x and y must be finite numbers.") }
        let point: CGPoint = if let x, let y { CGPoint(x: x, y: y) } else {
            CanvasDropCursor.freeOrigin(near: Self.debugDropOrigin,
                                        occupied: session.canvas.nodesByID.values.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) })
        }
        let before = Set(session.canvas.nodesByID.keys)
        let routes = Dictionary(grouping: files, by: APIClient.canvasDropRoute)
        session.modelRefusal = nil
        session.agentModelRefusal = nil
        // Nothing paid without `allowPaid`: the pictures' upload then declines the server's analysis.
        let origin = PaidActionOrigin.agent(request: params)
        if routes[.media] != nil {
            let uploaded = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                session.uploadFiles(files, at: point, origin: origin) { done.resume(returning: $0) }
            }
            // Some files may have been added although others were refused: the answer below
            // says both, per file. Only when NOTHING was added is the call itself refused.
            let addedAny = session.canvas.nodesByID.keys.contains { !before.contains($0) }
            guard uploaded || addedAny else { throw AgentAPIError(.unprocessable, session.uploadFailures.agentLine ?? "The upload failed.") }
        } else {
            session.uploadFiles(files, at: point, origin: origin)
        }
        // Sound and 3D models upload on their own, as after a drop: wait until they are done.
        if routes[.audio] != nil || routes[.model] != nil {
            for _ in 0..<1200 where session.isUploading { try? await Task.sleep(for: .milliseconds(50)) }
        }
        let nodes = session.canvas.nodesByID.values.filter { !before.contains($0.id) }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        var shots = 0
        if params["asShots"]?.boolValue == true {
            let count = { session.store.shotsByScene.values.reduce(0) { $0 + $1.count } }
            let known = count()
            var sceneId = session.store.selectedSceneId
            if sceneId == nil { sceneId = await session.ensureFirstScene() }
            if let sceneId { await session.store.createShots(from: nodes, in: sceneId) }
            shots = count() - known
        }
        return .object([
            "at": .object(["x": .number(point.x), "y": .number(point.y)]),
            // `url` as stored, with `mediaPath` and `mediaUrl` beside it (`AgentMedia`).
            "nodes": .array(nodes.map { .object(AgentMedia.adding(to: ["id": .string($0.id), "url": $0.url.map(JSONValue.string) ?? .null],
                                                                 server: session.api.baseURL, port: port.map { Int($0) })) }),
            "refused": .array(session.uploadFailures.items.map { .object(["file": $0.fileName.map(JSONValue.string) ?? .null, "reason": .string($0.agentReason)]) }),
            "shots": .number(Double(shots)),
            "status": session.uploadFailures.agentStatus(uploading: session.uploadStatus != nil).map(JSONValue.string) ?? .null,
            "modelRefusal": session.agentModelRefusal.map(JSONValue.string) ?? .null,
        ])
    }

    /// DEBUG builds only: "gör ett omslag till det här avsnittet" exactly as a Copilot reply's
    /// Glimmer calls would run (tools from Glimmer's own /operations, the episode's audio to
    /// Jämmer for the waveform when it runs, the cover onto the canvas as one ⌘Z step),
    /// without asking a model. Never paid: a paid call is refused before anything is sent.
    nonisolated static let debugSiblingCoverRoundTrip = AgentOperation(
        "siblings.coverRoundTrip", .POST, "/api/v1/debug/siblings/cover-round-trip",
        summary: "DEBUG builds only. Makes the selected story's cover in Glimmer as the Copilot would and places it on the canvas. Behind it a still of the project, darkened (backgroundNodeId, else the image node selected on the canvas, else the story's first still, else the project's picture; none keeps it black). The title is the project's title graphic in the lower third (titleNodeId, else an image node whose name or file name contains title, titel or logo, or that lies in a frame named so, the one nearest the canvas origin), else the story's name as text, bold, in a light or dark colour taken from the still. Default calls: glimmer_add_waveform (the episode's audio, sent to Jämmer when it runs; a narrow band at the bottom, 8 % of the height, half transparent, in the title graphic's colour; skipped when Jämmer's waveform stays silent for 10 s), then glimmer_add_text with the story's name (left out when the title graphic is on the cover). Nothing in it is paid.",  // i18n:ok: the agent API's English; Jämmer is a name
        params: [
            AgentParam("calls", .array, "Tool calls `[{\"tool\": \"glimmer_add_text\", \"args\": {\"text\": \"Avsnitt 1\", \"position\": \"bottom\"}}]`; default: the waveform, then the title."),
            AgentParam("useAsProjectImage", .boolean, "Also make the cover the project's picture (part of the same undo step)."),
            AgentParam("backgroundNodeId", .nonEmptyString, "An image node of the open project's canvas whose picture goes behind the cover. 404 for a node that is not on it, 422 not_a_picture for one without a picture."),
            AgentParam("titleNodeId", .nonEmptyString, "An image node of the open project's canvas that is the project's title graphic, put on the cover as its title. 404 for a node that is not on it, 422 not_a_picture for one without a picture."),
        ],
        undoable: true, requires: .openProject,
        example: .init(path: "/api/v1/debug/siblings/cover-round-trip", body: #"{}"#,
                       response: #"{"background":{"layerId":"…","nodeId":null,"opacity":0.55,"path":"/uploads/user/still.jpg","source":"storyStill","status":"added"},"cover":{"bytes":402113,"format":"jpeg","height":3000,"nodeId":"cover-…","width":3000},"episode":"Avsnitt 1","title":{"color":null,"graphic":{"frame":{"height":437,"width":2250,"x":375,"y":2038},"layerId":"…","nodeId":"demo-image-…","path":"/uploads/user/title.png","source":"namedNode","status":"added"},"kind":"graphic"}}"#))

    private func debugSiblingCoverRoundTrip(_ params: [String: JSONValue]) async throws -> JSONValue {
        let (_, session) = try await readySession()
        try editable(session)
        let siblings = session.siblings
        guard let episode = siblings.episode() else { throw AgentAPIError(.notAvailable, "No open project.") }
        // The schema has checked it is a non-empty string, and readySession that a project is open:
        // now that it is a picture on THIS project's canvas (404 otherwise, as any node id).
        let still = try params["backgroundNodeId"]?.stringValue.map { try CoverStillChoice.requested($0, nodes: session.canvas.nodesByID) }
        let title = try params["titleNodeId"]?.stringValue.map { try CoverTitleChoice.requested($0, nodes: session.canvas.nodesByID) }
        var calls = SiblingCoverFlow.defaultCalls(episode: episode)
        if case .array(let list)? = params["calls"] {
            calls = list.enumerated().map { i, item in
                let args: [String: JSONValue] = if case .object(let a)? = item["args"] { a } else { [:] }
                return SiblingCall(id: "debug-cover-\(i + 1)", tool: item["tool"]?.stringValue ?? "", args: args)
            }
        }
        await siblings.refresh()
        // Never paid from here: allowPaid stays false, so generate_layer is refused unsent. The
        // cover's upload is a derivative (`CoverAssetEditing`): no server analyses it by itself.
        let outcome = await siblings.run(calls, offered: siblings.tools, clip: session.timelineAudio.selected, allowPaid: false,
                                         coverStill: still, coverTitle: title, undoManager: session.undo.shots)
        var projectImage = false
        if let cover = outcome.cover, params["useAsProjectImage"] == .bool(true) {
            projectImage = await siblings.useCoverAsProjectImage(cover.nodeId)
        }
        var body: [String: JSONValue] = [
            "episode": .string(episode.title),
            "storyId": episode.storyId.map(JSONValue.string) ?? .null,
            "results": .array(outcome.results.map { .object(["id": .string($0.id), "tool": .string($0.tool), "result": $0.result]) }),
            "summary": .string(outcome.englishSummary),  // the agent API is English, whatever the app's language
            "jammerDocument": outcome.coverAudioDocument.map { .object(["id": .string($0.id), "name": .string($0.name)]) } ?? .null,
            "undoRegistered": .bool(outcome.cover.map { session.canvas.undoHookName != nil && siblings.covers[$0.nodeId] != nil } ?? false),
            "projectImage": .bool(projectImage),
            // The still behind the cover: where it came from, Glimmer's layer, or why it is not there.
            "background": outcome.coverBackground?.json ?? .null,
            // The title: the project's title graphic (where it came from, its layer and frame), or text and its colour.
            "title": outcome.coverTitle?.json ?? .null,
        ]
        if let cover = outcome.cover {
            var info = cover.image.json
            if case .object(var o) = info {
                o["nodeId"] = .string(cover.nodeId)
                o["url"] = .string(cover.url)
                o = AgentMedia.adding(to: o, server: session.api.baseURL, port: port.map { Int($0) })
                o["assetId"] = cover.assetId.map(JSONValue.string) ?? .null
                o["fileName"] = .string(cover.fileName)
                if let node = session.canvas.nodesByID[cover.nodeId] {
                    o["frame"] = .object(["x": .number(node.x), "y": .number(node.y), "width": .number(node.width), "height": .number(node.height)])
                }
                info = .object(o)
            }
            body["cover"] = info
            body["glimmerDocument"] = .object(["id": .string(cover.glimmerDocument.id), "name": .string(cover.glimmerDocument.name)])
        }
        return .object(body)
    }
    #endif
}

private extension Dictionary where Key == String, Value == JSONValue {
    /// A string parameter the registry marks as required (validated before `perform`).
    func string(_ key: String) -> String { self[key]?.stringValue ?? "" }
}
