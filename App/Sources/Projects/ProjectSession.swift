import Foundation
import AVFoundation
import ImageIO
import Observation
import SparkKit

/// Everything one open project needs, created once and torn down together: the live
/// canvas, the shot structure, generation, and the shared workspace event socket.
@MainActor
@Observable
final class ProjectSession: QuitSaving, CanvasExportSaving, AccessLosingSession {
    /// The timeline's playhead and playback (SparkKit): the timeline view and an
    /// agent's `timeline.seek` move it, and it lives between mode switches.
    let timeline = TimelineTransport()
    /// Everything `run()` loads before its save loop, done (SparkKit `SessionReadiness`, block
    /// agentready): what the agent API waits for before it reads or changes the project, never a
    /// single property of it.
    let readiness = SessionReadiness()
    let project: Project
    let api: APIClient
    let canvas: CanvasModel
    /// The canvas's saves, one at a time (SparkKit `CanvasSaver`): the loop's, the teardown's and
    /// the quit's (`saveBeforeQuit`), so that none of them goes on while another is on its way.
    private let canvasSaver: CanvasSaver
    /// The canvas's changes the server has not confirmed, kept on this Mac for the signed-in user,
    /// workspace and project (SparkKit `CanvasJournal`): written before every save
    /// is sent, emptied only by a confirmed save or the user's choice, and replayed when the
    /// project opens (`journalReplay`). Nil without a user id.
    private let journal: CanvasJournal?
    /// The journal sent when the project opens or the server answers again, and its conflicts
    /// (the sheet "Canvasen ändrades på servern medan dina ändringar väntade").
    let journalReplay: CanvasJournalReplay?
    /// Before the window closes with canvas changes the server has not taken: they are saved
    /// first, and the window asks only if that does not go through (SparkKit `ProjectCloseGuard`,
    /// reached from the window's `windowShouldClose` through `ProjectWindowCloser`).
    let closeGuard = ProjectCloseGuard()
    let store: ProjectStore
    let library: LibraryStore
    let generation: GenerationCoordinator
    let prompt = PromptBarModel()
    /// Asks before the paid actions started from the board, the timeline and the production
    /// views (shown by `ProjectScreen`).
    let paid = PaidActionPresenter()
    @ObservationIgnored private let events: EventSocket
    private(set) var saveError: String?
    /// The last canvas save the server refused because nodes name a file this user cannot reach
    /// (SparkKit `CanvasMediaRefusal`): the change stays in the journal and is not sent
    /// again until the node changes; the window says which node, with Välj noden.
    var mediaRefusal: CanvasMediaRefusal?
    /// The user no longer reaches the project (it went to the trash, or the user was removed):
    /// set first by `ProjectAccessClose` (`markGone`), when `access` decided it. Nothing more is
    /// sent, the journal is not replayed, and the window asks no close question for it.
    private(set) var goneFromServer = false
    /// THE ONE OWNER of "the user no longer reaches this project" (SparkKit `ProjectAccess`, block
    /// 403→404): every signal is reported to it, the event, the channels' frames and refusals, a
    /// save's 404, the journal's replay, a player's missing file; `ProjectScreen` closes on its `onLost`.
    let access: ProjectAccess
    /// The screenplay open in the Manus view (its unsent text is counted and offered for export
    /// when the access goes), and the script's name.
    @ObservationIgnored weak var openScreenplay: ScreenplaySession?
    @ObservationIgnored var openScreenplayName = ""
    /// What the replay of the script journals said when the project opened: one
    /// line per screenplay, in the window's notice area.
    var scriptJournalLines: [ScriptJournalProjectLine] = []
    /// A replay without an editor on its way, per script: the Manus view waits for it before it
    /// takes the journal over (only one replay or session per journal).
    @ObservationIgnored private var scriptReplays: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var scriptReplayRun: Task<Void, Never>?
    /// Files of the upload that is going on (0 when none is).
    private(set) var uploadsInFlight = 0
    /// What the server never got, counted now (for the notice when the project is closed
    /// because it went to the trash).
    var unsavedWork: UnsavedWork {
        let canvasChanges = canvas.unsavedChanges
        return UnsavedWork(canvasChanged: canvasChanges.changed, canvasRemoved: canvasChanges.removed, uploads: uploadsInFlight,
                           canvasKeptOnThisMac: keepsCanvasOnThisMac && journal?.isEmpty == false)
    }
    /// Short status for in-flight uploads ("Laddar upp 2 filer…"), shown as the window's
    /// subtitle. Never a failure: that is `uploadFailures`.
    private(set) var uploadStatus: String?
    /// Uploads that have started and not finished. (The status text is in the user's language, so it cannot say.)
    private var uploadsRunning = 0
    /// What the last upload could not add, per file, with the whole reason: shown in a notice
    /// above the project (`UploadFailureNotice`) until it is closed or the next upload starts.
    private(set) var uploadFailures = UploadFailureList()
    /// The names of the last upload's HDR films (the server read their tags; `UploadedFile.hdr`):
    /// told above the project that they are shown and rendered in SDR (`UploadHDRNotice`), until
    /// closed or the next upload starts.
    /// A word found in the project's transcripts (the search sheet): the timeline goes there.
    struct TimelineJump: Equatable {
        let id = UUID()
        let target: TranscriptTarget
        /// Seconds in the clip's or the film's own file.
        let seconds: Double
    }
    var timelineJump: TimelineJump?

    private(set) var uploadedHDR: [String] = []
    func dismissUploadedHDR() { uploadedHDR = [] }
    /// A take or a file from Finder that the server read as HDR (`UploadedFile.hdr`).
    func noteUploadedHDR(_ files: [UploadedFile]) {
        uploadedHDR.append(contentsOf: files.filter { $0.hdr != nil }.map(\.filename))
    }
    /// The project's originals that the server no longer has (SparkKit `MissingMediaIndex`).
    /// Empty when nothing is missing and against a server that does not say.
    private(set) var missingMedia = MissingMediaIndex()

    /// When the report is read again while the project is open (SparkKit `MissingMediaRefresh`,
    /// through `MissingMediaReads`: a caller returns when a read that began after it has landed).
    @ObservationIgnored private let missingReads = MissingMediaReads()

    func loadMissingMedia() async { await refreshMissingMedia(.projectOpened) }

    /// Reads the report again when something may have changed (an upload or a generation has
    /// finished, the app is active again, an agent trashed or restored an asset): never on a
    /// timer, one read at a time. The canvas, the timeline and the panels show `missingMedia`, so
    /// their marks follow. Returns when they do, also when a read was already on its way (block
    /// agentready: `assets.delete` answers after it).
    func refreshMissingMedia(_ trigger: MissingMediaRefresh.Trigger) async {
        await missingReads.refresh(trigger) { [weak self] in
            guard let self, let report = try? await api.projectMissingMedia(project.id) else { return }
            adoptMissingMedia(report)
        }
    }

    /// A report that has just been read (also by the list of missing files): the marks follow it.
    func adoptMissingMedia(_ report: ProjectMissingMedia) {
        let next = MissingMediaIndex(report, server: api.baseURL, replacing: missingMedia)
        guard next != missingMedia else { return }
        missingMedia = next
        canvas.missingMedia = next
    }

    /// The shots of the given scenes that a render or an export cannot show, by name.
    func shotsWithMissingMedia(inScenes sceneIds: [String]) -> [String] {
        missingMedia.affectedShots(sceneIds.flatMap { store.shots(in: $0) }).map(\.name)
    }
    func dismissUploadFailures() { uploadFailures.dismiss() }
    /// True while files are being uploaded (the subtitle says so).
    var isUploading: Bool { uploadsRunning > 0 }
    /// Why dropped 3D models were refused before upload (not glTF, or with separate files):
    /// shown as an alert, since the reason and what to do instead don't fit the subtitle.
    var modelRefusal: String?
    /// The same refusal for the agent API's answer: English, whatever language the app runs in.
    var agentModelRefusal: String?
    /// Everyone online in the workspace (from presence heartbeats), excluding nobody.
    private(set) var presence: [PresenceUser] = []
    @ObservationIgnored var userName: String?
    @ObservationIgnored private var presenceTask: Task<Void, Never>?

    /// Cached state is shown read-only.
    var canEdit: Bool { project.myRole != .viewer && !isOffline }

    // Offline / last-known state.
    /// True while the project shows the last saved state because the server can't be
    /// reached (opened from the cache, or the structure couldn't be loaded). Cleared when
    /// the server answers again.
    private(set) var isOffline: Bool {
        didSet { canvas.isReadOnly = !canEdit }
    }
    /// When the state on screen was saved, if it came from the cache.
    private(set) var offlineSavedAt: Date?
    /// "Offline – visar senast sparade läge" while `isOffline`, for a banner.
    var offlineNotice: String? { isOffline ? OfflineState.notice : nil }
    @ObservationIgnored private var cache: OfflineCache?
    @ObservationIgnored private var cachedCanvasHash: Int?
    @ObservationIgnored private var hasConnectedOnce = false

    // Phase 4: notifications, team chat and the copilot.
    private(set) var notifications: [AppNotification] = []
    private(set) var unreadNotifications = 0
    private(set) var teamChat: [TeamChatMessage] = []
    /// A `chat:alert` from someone else, shown as a banner until dismissed.
    var chatAlert: TeamChatMessage?
    @ObservationIgnored var userId: String? {
        // Stamps who adds and edits canvas items, for their history (set after `userName`).
        didSet { canvas.editor = userId.map { CanvasEditor(userId: $0, name: userName ?? "") } }
    }
    let copilot: CopilotModel
    /// What is written in the window's fields (chat, Copilot, the screenplay tools, comments,
    /// pins), per target: it outlives the views and stays until the receiver took it (SparkKit
    /// `DraftBook`). Saved on this Mac for the signed-in user, workspace and
    /// project, and there again when the project opens (SparkKit `ProjectDraftStore`).
    let drafts: DraftBook
    /// What the screenplay tools have made, per script: switching tools throws
    /// a panel away, not its paid results, and closing the window does not either.
    let toolShelf: ScreenplayToolShelf
    /// The project's saved drafts (nil without a user id: then they live as long as the window).
    @ObservationIgnored private let savedDrafts: ProjectDrafts?
    /// The timeline's audio clips (selection, mutes), shared with the Copilot and the agent API.
    let timelineAudio = TimelineAudioModel()
    /// The export of the timeline as a Final Cut package (menu, palette, the timeline's menu).
    let packageExport = PackageExportJob()
    /// The one question every export asks when the server no longer has files it would use
    /// (SparkKit `ExportPreflightModel`; shown by `View.exportPreflightQuestion`).
    let exportPreflight = ExportPreflightModel()

    /// Asks the server what an export of `sceneIds` (nil: the whole project) would be missing
    /// and, if anything, asks the user. True: go on. `host`: the view that shows the question.
    func confirmExport(_ kind: ExportKind, sceneIds: [String]?, host: String) async -> Bool {
        await exportPreflight.confirm(kind, host: host) { [api, project] in
            try await api.exportPreflight(projectId: project.id, sceneIds: sceneIds)
        }
    }
    /// Sibling apps (Jämmer): their operations as Copilot tools and the clip round trip.
    let siblings: SiblingAssistant
    /// The window's undo histories, one per document (SparkKit `ProjectUndoScopes`): the Edit
    /// menu and ⌘Z act on the mode in front's, and every step goes to the history of what it
    /// changes (shots, sibling takes and the timeline's audio to `shots`, the board to `canvas`).
    let undo: ProjectUndoScopes
    /// A shot's length from the inspector or the shot list: one undo step with its linked audio
    /// (the timeline's own right-edge drag takes the same path through its history).
    let shotLengths: ShotLengthEditor
    /// Every other change of a shot (status, name, type, priority, description, dialogue, a new
    /// shot, a copy, a move) as one step in the Shots history, from every view (`ShotEditor`).
    let shotEditor: ShotEditor
    /// The project's ONE queue of server calls for undoable edits (SparkKit `EditQueue`): the
    /// timeline's, the shots', the shot lengths' and the trash's run in the order they were made.
    @ObservationIgnored let editQueue = EditQueue()
    /// The timeline's own steps (audio clips and tracks), on that queue. The timeline forgets
    /// them when it closes (`EditHistory.clear`).
    @ObservationIgnored let timelineHistory: EditHistory
    /// Deleting and restoring stories, scenes and shots as undo steps (the scene menu, the trash
    /// sheet, the agent API), and the notice for a restore that a sibling app asked for.
    let structureTrash: StructureTrashEditor
    /// Every change of the library, with a notice and one named step in Produktion's history,
    /// on the same queue as the shots (SparkKit `LibraryEditor`).
    let libraryEditor: LibraryEditor
    /// Time tracking heartbeats while the project is open and Flimmer is in use.
    let timeTracker: TimeTracker

    /// `openedOffline`: `initialNodes` came from the offline cache
    /// (`APIClient.canvasNodesOrCached`), i.e. the server couldn't be reached.
    init(project: Project, api: APIClient, initialNodes: [CanvasNode], user: BridgeCanvasSync.LocalUser,
         userId: String?, openedOffline: Bool = false, offlineSavedAt: Date? = nil) {
        self.project = project
        self.api = api
        // Only this user's drafts, in this workspace and project; the same objects as the window
        // that had the project before in this run (a send or a paid run that landed after it
        // closed is in them).
        if let userId, !userId.isEmpty {
            let saved = ProjectDraftStore.shared.drafts(for: DraftOwner(userId: userId, workspaceId: project.workspaceId, projectId: project.id))
            savedDrafts = saved
            drafts = saved.book
            toolShelf = saved.tools
        } else {
            savedDrafts = nil
            drafts = DraftBook()
            toolShelf = ScreenplayToolShelf()
        }
        isOffline = openedOffline
        self.offlineSavedAt = openedOffline ? offlineSavedAt : nil
        events = EventSocket(api: api, workspaceId: project.workspaceId)
        canvas = CanvasModel(nodes: initialNodes, sync: BridgeCanvasSync(api: api, projectId: project.id, user: user))
        access = ProjectAccess(probe: ProjectAccess.probe(api: api, projectId: project.id))
        // Only this user's journal, in this workspace and project (keyed as the drafts are).
        let journal = userId.flatMap { $0.isEmpty ? nil : $0 }.map {
            CanvasJournals.shared.journal(for: DraftOwner(userId: $0, workspaceId: project.workspaceId, projectId: project.id), projectName: project.name)
        }
        self.journal = journal
        canvas.journal = journal
        canvasSaver = CanvasSaver(canvas: canvas, journal: journal) { [api, projectId = project.id] upserts, removals in
            try await api.saveCanvasChanges(projectId: projectId, upsert: upserts, remove: removals)
        }
        journalReplay = journal.map { [canvasSaver, canvas, api, projectId = project.id] journal in
            let replay = CanvasJournalReplay(journal: journal, saver: canvasSaver, canvas: canvas) {
                try await api.canvasNodes(projectId: projectId)
            }
            replay.describe = { UserFacingError.message(for: $0) }
            return replay
        }
        // Viewers (and the cached state) can't change the board: the model refuses the edits.
        canvas.isReadOnly = project.myRole == .viewer || openedOffline
        undo = ProjectUndoScopes(canvas: canvas)
        store = ProjectStore(api: api, projectId: project.id)
        library = LibraryStore(api: api, projectId: project.id)
        generation = GenerationCoordinator(api: api, canvas: canvas, events: events, projectId: project.id)
        prompt.library = library
        drafts.describe = { UserFacingError.message(for: $0) }
        copilot = CopilotModel(api: api, projectId: project.id, drafts: drafts)
        siblings = SiblingAssistant(api: api, projectId: project.id, audio: timelineAudio)
        timeTracker = TimeTracker(api: api, projectId: project.id)
        timelineHistory = EditHistory(queue: editQueue)
        shotLengths = ShotLengthEditor(store: store, api: api, history: EditHistory(queue: editQueue))
        shotEditor = ShotEditor(store: store, api: api, history: EditHistory(queue: editQueue))
        structureTrash = StructureTrashEditor(store: store, queue: editQueue)
        libraryEditor = LibraryEditor(store: library, history: EditHistory(queue: editQueue))
        // Lipsync results arrive as new takes on the shot; refresh shots to show them.
        generation.onLipsyncCompleted = { [weak store] _ in Task { await store?.load() } }
        siblings.session = self
        // What goes to the trash or comes back takes its audio links with it: the timeline follows, also after ⌘Z.
        structureTrash.onChange = { [weak self] in
            guard let self else { return }
            try? await self.timelineAudio.load(api: self.api, projectId: self.project.id)
        }
        // A new length moves the later shots' linked audio (maybe to another track): the
        // timeline shows it at once, also after ⌘Z.
        shotEditor.onChange = { [weak self] in
            guard let self else { return }
            try? await self.timelineAudio.load(api: self.api, projectId: self.project.id)
        }
        shotLengths.onChange = { [weak self] in
            guard let self else { return }
            try? await self.timelineAudio.load(api: self.api, projectId: self.project.id)
        }
        // Paid screenplay tool runs that were on their way when Flimmer last ended: the
        // server kept their answers; they land in the tools' memory (or say why not).
        if !toolShelf.awaitingServer.isEmpty {
            let shelf = toolShelf, drafts = drafts, api = api, projectId = project.id
            Task { await shelf.recoverRuns(api: api, projectId: projectId, drafts: drafts) }
        }
        closeGuard.projectName = project.name
        closeGuard.session = self
        closeGuard.exportsThroughSavePanel()
        // The canvas channel's `removed`, `trashed` and refused connection (block 403→404).
        canvas.onAccess = { [weak self] signal in self?.reportAccess(signal) }
    }

    /// A signal about the access (SparkKit `ProjectAccess`). A refused canvas connection that the
    /// probe finds was not the access is opened again.
    func reportAccess(_ signal: ProjectAccess.Signal) {
        Task { [weak self] in
            guard let self else { return }
            let lost = await self.access.report(signal)
            if signal == .handshakeRefused, !lost { await self.canvas.reconnect() }
        }
    }

    /// The scenes on the timeline: the story of the selected scene (the first story otherwise),
    /// which is what the timeline shows, renders and exports.
    var timelineSceneIds: [String] {
        let storyId = store.scenes.first { $0.id == store.selectedSceneId }?.story.id ?? store.scenes.first?.story.id
        return store.scenes.filter { $0.story.id == storyId }.map(\.id)
    }

    /// Arkiv › Exportera › Final Cut-paket…: asks where to save, then exports the timeline.
    func exportFinalCutPackage() {
        let exported = timelineSceneIds.isEmpty ? store.scenes.map(\.id) : timelineSceneIds
        let sceneIds = timelineSceneIds
        Task {
            // Before anything is made: how many files are missing, and the choice to go on.
            guard await confirmExport(.finalCutPackage, sceneIds: sceneIds.isEmpty ? nil : sceneIds, host: ExportPreflightHost.project) else { return }
            packageExport.start(api: api, project: project, sceneIds: sceneIds,
                                warning: MissingMediaText.exportWarning(shotsWithMissingMedia(inScenes: exported)),
                                subtitles: { [weak self] in await self?.storySubtitles(.srt) })
        }
    }

    /// The story on the timeline as it is saved: its shots and the clips the timeline shows.
    var savedTimelineLayout: TimelineLayout {
        let scenes = timelineSceneIds.isEmpty ? store.scenes.map(\.id) : timelineSceneIds
        return TimelineLayout(shots: scenes.flatMap { store.shots(in: $0) },
                              tracks: TimelineLayout.visibleClips(timelineAudio.tracks, sceneIds: Set(scenes)), lanes: timelineAudio.lanes)
    }

    /// The story's subtitles (`StorySubtitles`): every clip that is heard in the film (not in a
    /// muted track, not muted itself) and every film's own sound, in the story's time. Nil when
    /// the server has no transcripts or nothing on the timeline has words.
    func storySubtitles(_ format: TranscriptSubtitles.Format) async -> String? {
        guard (try? await api.account())?.server?.transcripts == true else { return nil }
        let mix = timelineAudio.mix
        let parts = await StorySubtitles.load(api: api, projectId: project.id, layout: savedTimelineLayout,
                                              heard: { mix.render.isAudible(track: $0.trackId) && $0.muted != true })
        return StorySubtitles.file(parts, format: format)
    }

    /// Sets a shot's length as one undo step (refused for a locked track: the window offers
    /// "Lås upp spåret och ändra").
    func setShotLength(_ shotId: String, to seconds: Double) async {
        guard canEdit else { return }
        await shotLengths.change(shotId, to: seconds, undoManager: undo.shots)
    }

    /// Changes `ids` with `patch` as one undo step in the Shots history ("Ändra status för 3
    /// shots"). False when nothing was changed (a viewer, or the server refused).
    @discardableResult
    func updateShots(_ ids: [String], _ patch: ShotPatch) async -> Bool {
        guard canEdit else { return false }
        return await shotEditor.update(ids, patch, undoManager: undo.shots)
    }

    /// A new shot at the end of the scene, as one undo step ("Ny shot": ⌘Z puts it in the trash).
    @discardableResult
    func newShot(in sceneId: String, name: String? = nil, description: String? = nil) async -> Shot? {
        guard canEdit else { return nil }
        return await shotEditor.create(in: sceneId, name: name, description: description, undoManager: undo.shots)
    }

    /// Ny shot, the registry's `newShot`: in the button's scene, else the selected
    /// one, else the first (made when the project has none, as the empty shot list did). The menu
    /// bar, ⌘K, commands.run and the shot views' buttons all come here through `ProjectScreen.run`.
    @discardableResult
    func newShotCommand(in requested: String?) async -> Shot? {
        guard canEdit else { return nil }
        var scene = ShotCommandTarget.scene(requested, in: store)
        if scene == nil { scene = await ensureFirstScene() }
        guard let scene else { return nil }
        return await newShot(in: scene)
    }

    /// Moves a shot to the place before cell `dropBefore` of `sceneId` (the number of shots there:
    /// after the last), as one undo step with its linked audio ("Flytta shot"). Refused for a
    /// locked track: the window offers to unlock (`ShotEditor.offer`).
    func moveShot(_ id: String, dropBefore: Int, in sceneId: String) async {
        guard canEdit else { return }
        if case .failed(let message) = await shotEditor.move(id, dropBefore: dropBefore, in: sceneId, undoManager: undo.shots) {
            store.lastError = message
        }
    }

    /// A copy of the shot, as one undo step ("Duplicera shot": ⌘Z puts the copy in the trash).
    @discardableResult
    func duplicateShot(_ shotId: String) async -> Shot? {
        guard canEdit else { return nil }
        return await shotEditor.duplicate(shotId, undoManager: undo.shots)
    }

    /// Runs until the calling task is cancelled, then flushes and disconnects.
    func run() async {
        // An upload to this project was still going when Flimmer last quit (`QuitCleanup`
        // marked it): said once, in the notice the upload's own failures use.
        if InterruptedUploads().take(projectId: project.id) {
            uploadFailures.add(fileName: nil, InterruptedUploads.message, agent: "An upload was interrupted when Flimmer quit; files that had not been uploaded are not in the project.")
        }
        // Open for the quit's canvas save (SparkKit `OpenProjectSessions`, held weakly), until
        // the teardown below has made its own last save.
        OpenProjectSessions.shared.opened(self)
        // The AI keys behind the model lists, changed while the project is open:
        // followed from here, so a change during the loads below is not missed.
        let keyChanges = KeyChangeSignal.shared.changes()
        generation.start()        // starts the event socket
        store.listen(to: events)
        startPresence()
        timeTracker.start()
        ProductionToolsState.of(self).comfyUI.attach(events: comfyUIEvents())
        // Each load counts itself done in `readiness` when it returns: the agent
        // API waits for all of them, and a source test holds that every load here is tracked.
        await readiness.track(.canvas) { await canvas.start() }
        async let structure: Void = readiness.track(.structure) { await store.load() }
        async let libraryLoad: Void = readiness.track(.library) { await library.load() }
        async let promptSetup: Void = readiness.track(.catalog) { await prompt.load(api: api, workspaceId: project.workspaceId, projectId: project.id) }
        async let inbox: Void = readiness.track(.notifications) { await loadNotifications() }
        async let chat: Void = readiness.track(.teamChat) { await loadTeamChat() }
        // Free (settings and model lists): the prices the paid-action confirmations show.
        async let prices: Void = readiness.track(.prices) { await PriceBookStore.of(workspaceId: project.workspaceId).load(api: api, workspaceId: project.workspaceId) }
        // Which of the project's originals the server no longer has (one request, not one per
        // file; nil from a server without the check, which leaves everything as it was).
        async let gone: Void = readiness.track(.missingMedia) { await loadMissingMedia() }
        _ = await (structure, libraryLoad, promptSetup, inbox, chat, prices, gone)
        keyWatch = Task { [weak self] in
            for await change in keyChanges {
                guard let self else { return }
                if change.concerns(workspaceId: project.workspaceId) { await reloadModelsAndPrices() }
            }
        }
        cache = api.offlineCache(userId: userId)
        await readiness.track(.offlineCache) { await syncStructureWithCache() }
        // What waited on this Mac from the last time (a refused save, a quit, a crash, a session
        // that ended): sent now, or asked about.
        await readiness.track(.journalReplay) { await replayJournal() }
        // Screenplay text a crash or a closed window left: sent without an
        // editor, after the canvas's; not a load the agent waits for (status.get says what waits).
        scriptReplayRun = Task { await replayScriptJournals() }

        // Like the web client, persist canvas edits ~2 s after they happen.
        var tick = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            await saveCanvas()
            tick += 1
            if tick % 15 == 0 { await cacheCanvas() }   // every 30 s, if it changed
        }
        keyWatch?.cancel()
        // The last save is on its way from here, before the task below has begun: the project
        // opened again in another window waits for it (SparkKit `PreviousCanvasSaveWait`, block reopen).
        let lastSave = journal?.saveSetsOff()
        // The canvas's journal, the drafts and the tool results are written now, not after a quiet moment.
        journal?.flush()
        savedDrafts?.flush()
        Task { @MainActor in
            await saveCanvas()
            // Saved: a quit from here on has nothing of this window's to send.
            OpenProjectSessions.shared.closed(self)
            // Back (taken, or refused and kept in the journal): a reopen waits no more for it.
            if let lastSave { journal?.saveLanded(lastSave) }
            await cacheCanvas()
            await canvas.stop()
            store.stop()
            generation.stop()
            presenceTask?.cancel()
            await timeTracker.stop()
            ProductionToolsState.tearDown(self)
        }
    }

    /// Follows `KeyChangeSignal` while the project is open (`run`).
    @ObservationIgnored private var keyWatch: Task<Void, Never>?

    /// The keys behind the model lists may have changed: a key handed to the
    /// local helper or saved for the workspace (`KeyChangeSignal`), the workspace's settings
    /// closed, the helper back after a restart. The prompt bar's models (it keeps the remembered
    /// model, else the first, as when the project opened) and the prices of the paid questions
    /// are read again, whatever mode the window shows. Free: settings and model lists.
    func reloadModelsAndPrices() async {
        async let bar: Void = prompt.load(api: api, workspaceId: project.workspaceId, projectId: project.id)
        async let book: Void = PriceBookStore.of(workspaceId: project.workspaceId).load(api: api, workspaceId: project.workspaceId, again: true)
        _ = await (bar, book)
    }

    // MARK: Offline cache and reconnects

    /// After a structure load: remember it, or show the remembered one if the load failed
    /// because the server is unreachable.
    private func syncStructureWithCache() async {
        if store.lastError == nil, let snapshot = store.snapshot {
            await cache?.save(snapshot, for: .structure(projectId: project.id))
            isOffline = false       // the server answered
            offlineSavedAt = nil
            return
        }
        guard store.project == nil, store.lastLoadUnreachable,
              let entry = await cache?.load(CachedProjectStructure.self, for: .structure(projectId: project.id)) else { return }
        store.restore(entry.value)
        store.lastError = nil
        isOffline = true
        offlineSavedAt = min(offlineSavedAt ?? entry.savedAt, entry.savedAt)
    }

    /// Remembers the canvas as the server has it (only while synced, so a stale or
    /// half-loaded canvas never replaces a good snapshot).
    private func cacheCanvas() async {
        guard let cache, canvas.isConnected, !isOffline else { return }
        let nodes = canvas.allNodes
        let hash = nodes.hashValue
        guard hash != cachedCanvasHash else { return }
        if await cache.save(nodes, for: .canvas(projectId: project.id)) { cachedCanvasHash = hash }
    }

    /// The event socket (re)connected: whatever was sent while it was down is lost, so
    /// reload what this session keeps from events. Also leaves offline mode.
    private func eventsConnectionChanged(_ connected: Bool) {
        guard connected else { return }
        let firstConnect = !hasConnectedOnce
        hasConnectedOnce = true
        guard !firstConnect || isOffline else { return }   // `run()` loads everything on the first connect
        Task {
            await store.load()
            await syncStructureWithCache()
            await loadNotifications()
            await loadTeamChat()
            // Back online: what waited on this Mac goes now.
            await replayJournal()
        }
    }

    /// Sends what waited in the journal (SparkKit `CanvasJournalReplay`), when this project may
    /// change the canvas and the server is reachable. A project the server answers "not found"
    /// for is closed with its notice, and its journal stays (the project list offers it as a
    /// new project or a file). Conflicts wait for the user's choice.
    private func replayJournal() async {
        guard let journalReplay, journalReplay.hasWaiting, canEdit, !goneFromServer, !canvas.projectInTrash else { return }
        switch journalReplay.status {
        case .idle, .offline, .signedOut, .failed: await journalReplay.run()
        case .running, .done, .projectGone: return
        }
        // "Not found" for the project's canvas: the access is gone (SparkKit `ProjectAccess`).
        if journalReplay.status == .projectGone { await access.report(.projectNotFound) }
        if let refusal = journalReplay.mediaRefusal { mediaRefusal = refusal }
    }

    /// Workspace events for views that keep their own live state (e.g. comment pins).
    /// Starts with the current connection state; `.connectionChanged(true)` after a drop
    /// means events were missed and the view should reload.
    func serverEvents() -> AsyncStream<ServerEvent> { events.subscribe() }

    /// ComfyUI bridge events from the workspace event socket.
    func comfyUIEvents() -> AsyncStream<ComfyUIEvent> {
        let source = events.subscribe()
        return AsyncStream { continuation in
            let task = Task {
                for await event in source { if case .comfyUI(let e) = event { continuation.yield(e) } }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func startPresence() {
        let stream = events.subscribe()
        let api = api, workspaceId = project.workspaceId, page = "project:\(project.id)", label = project.name
        let name = userName
        presenceTask = Task { [weak self] in
            // Heartbeats keep us listed (the web client sends one every 30 s).
            let beat = Task {
                while !Task.isCancelled {
                    if let list = try? await api.presenceHeartbeat(workspaceId: workspaceId, page: page, label: label, userName: name) {
                        await MainActor.run { self?.presence = list }
                    }
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            for await event in stream {
                switch event {
                case .connectionChanged(let connected): self?.eventsConnectionChanged(connected)
                case .presence(let users): self?.presence = users
                case .notification(let note): self?.receive(note)
                case .teamChat(let message): self?.receive(message)
                case .assetAnalyzed(let url, let description, let keywords):
                    // An AI description arrived; only editors write it into the shared board.
                    if self?.canEdit == true { self?.canvas.annotate(imageURL: url, description: description, keywords: keywords) }
                // A new file is on the server (it may stand where a missing one stood): read the report again.
                case .generationCompleted, .upscaleCompleted: await self?.refreshMissingMedia(.generationFinished)
                // Taken out of this project (block 403→404): sent to this user alone, at once.
                case .projectAccessRemoved(let removed) where removed.projectId == self?.project.id:
                    await self?.access.report(.accessRemovedEvent(byName: removed.byName))
                default: break
                }
            }
            beat.cancel()
        }
    }

    // MARK: Notifications and team chat

    func loadNotifications() async {
        guard let page = try? await api.notifications(workspaceId: project.workspaceId) else { return }
        notifications = page.data
        unreadNotifications = page.unreadCount
    }

    private func receive(_ note: AppNotification) {
        guard note.workspaceId == nil || note.workspaceId == project.workspaceId,
              !notifications.contains(where: { $0.id == note.id }) else { return }
        notifications.insert(note, at: 0)
        if !note.read { unreadNotifications += 1 }
    }

    func markRead(_ note: AppNotification) {
        guard let i = notifications.firstIndex(where: { $0.id == note.id }), !notifications[i].read else { return }
        notifications[i].read = true
        unreadNotifications = max(0, unreadNotifications - 1)
        Task { try? await api.markNotificationRead(note.id) }
    }

    func markAllRead() {
        for i in notifications.indices { notifications[i].read = true }
        unreadNotifications = 0
        Task { try? await api.markAllNotificationsRead(workspaceId: project.workspaceId) }
    }

    func loadTeamChat() async {
        if let list = try? await api.teamChat(projectId: project.id) {
            teamChat = list
            chatReachedStart = list.count < ChatHistory.pageSize
        }
    }

    /// True once the oldest message of the project's chat is loaded.
    private(set) var chatReachedStart = false

    /// Puts the page of messages before the oldest loaded one in front.
    func loadOlderTeamChat() async {
        guard let oldest = teamChat.first?.createdAt, !chatReachedStart else { return }
        guard let older = try? await api.teamChat(projectId: project.id, limit: ChatHistory.pageSize, before: oldest) else { return }
        let merged = ChatHistory.prepend(older, to: teamChat)
        teamChat = merged.messages
        chatReachedStart = merged.reachedStart
    }

    private func receive(_ message: TeamChatMessage) {
        guard message.projectId == project.id, !teamChat.contains(where: { $0.id == message.id }) else { return }
        teamChat.append(message)
        if message.isAlert, message.userId != userId { chatAlert = message }
    }

    /// Sends a team chat message; throws when the server did not take it (the draft stays,
    /// and the chat says why under its field).
    func deliverChat(_ text: String, alert: Bool) async throws {
        let sent = try await api.sendTeamChat(projectId: project.id, content: text, isAlert: alert)
        receive(sent)
    }

    /// Sends the canvas's pending changes (after the save on its way, if one is: `CanvasSaver`).
    func saveCanvas() async {
        // A project in the trash takes nothing: what is unsaved stays counted for the notice.
        guard canvas.isDirty || canvasSaver.isSaving, canEdit, !goneFromServer, !canvas.projectInTrash else { return }
        switch await canvasSaver.save() {
        case .nothingToSave:
            break
        case .saved:
            saveError = nil
            // The refused nodes were saved since (changed, then taken): the line goes.
            if let refusal = mediaRefusal, !refusal.nodeIds.contains(where: { journal?.entries[$0] != nil }) { mediaRefusal = nil }
        case .refused(let refusal):
            // Not "the project is gone", and not sent again: kept in the journal (SparkKit `CanvasSaver`).
            mediaRefusal = refusal
        case .failed(let error):
            // Put back in the canvas by the saver: the next save sends them again.
            saveError = L("project.error.notSaved", UserFacingError.message(for: error))
            // "Not found" for the project's own canvas (403 `not_a_member` from an older server):
            // the project is gone for this user (SparkKit `ProjectAccess` decides, once).
            await access.report(error: error, projectRoute: true)
        }
    }

    // MARK: Before a project package is exported (SparkKit `CanvasSaveBeforeExport`, block agentready)

    var exportProjectId: String { project.id }

    /// Sends the canvas's pending changes now, without the loop's two seconds, after a save on its
    /// way, and says what stands: a refusal the window shows or changes that are still unsent.
    func saveBeforeExport() async -> CanvasSaveBeforeExport.Outcome {
        journal?.flush()
        await saveCanvas()
        return CanvasSaveBeforeExport.standing(refusal: mediaRefusal, nodeName: { [canvas] in canvas.nodesByID[$0]?.spokenLabel },
                                               unsent: canEdit && canvas.isDirty, saveError: saveError)
    }

    /// At quit (SparkKit `QuitCleanup`, the step `saveCanvases`, before the local helper stops):
    /// the canvas's pending changes now, with no wait for the loop's next two seconds, after a
    /// save already on its way. True when nothing is left unsaved. What the server did not take
    /// stays in the project's journal on this Mac and is sent when the project opens again
    /// (without a journal; no user id or a write that failed; it is lost; and the
    /// quit asked first if an earlier save had already failed: `project.quitHold.canvas`, which
    /// offers Exportera ändringarna…, block export).
    func saveBeforeQuit() async -> Bool {
        // On this Mac first, whatever the save does.
        journal?.flush()
        await saveCanvas()
        // The open screenplay's last batch, and its ack (L2; at most its 3 s): what is not
        // stored stays in its journal and is sent at the next open.
        _ = await openScreenplay?.sendAndWait()
        return !canvas.isDirty
    }

    /// What the server has not taken is in the journal on this Mac (written, and not let go):
    /// the window's question says so, and a quit need not ask.
    var keepsCanvasOnThisMac: Bool { journal?.isKeptOnThisMac == true }

    /// Before the close question (and the quit's): the journal writes once more.
    func retryKeepingCanvasOnThisMac() -> Bool { journal?.writeAgain() == true }

    // MARK: Losing the access (SparkKit `AccessLosingSession`, block 403→404)

    var accessProjectId: String { project.id }
    var accessProjectName: String { project.name }
    func markGone() { goneFromServer = true }
    func stopChannels() async {
        await canvas.stop()
        await openScreenplay?.stop()
    }
    var accessJournal: CanvasJournal? { journal }
    var canvasUnsavedWithoutJournal: (changed: Int, removed: Int) {
        let changes = canvas.unsavedChanges
        return (changes.changed, changes.removed)
    }
    var unsentScreenplay: UnsentScreenplay? {
        guard let openScreenplay, openScreenplay.hasUnsentText else { return nil }
        // From the journal: a batch that was on its way and got 404 counts.
        return UnsentScreenplay(scriptName: openScreenplayName, blocks: openScreenplay.unsentBlocks,
                                keptOnThisMac: openScreenplay.journal?.isKeptOnThisMac == true)
    }

    // MARK: The script journals

    /// Whose script journals: this user, workspace and project (nil without a user: no journal).
    var scriptOwner: DraftOwner? {
        guard let userId, !userId.isEmpty else { return nil }
        return DraftOwner(userId: userId, workspaceId: project.workspaceId, projectId: project.id)
    }

    /// The journal for the Manus view's session: one a crash or a closed window left for this
    /// script (after a replay of it on its way has ended), else a new one. Local mode keeps a
    /// confirmed journal 60 s (PGlite never fsyncs).
    func screenplayJournal(scriptId: String, scriptName: String) async -> ScriptJournal? {
        guard let owner = scriptOwner else { return nil }
        await scriptReplays[scriptId]?.value
        let journals = ScriptJournals.shared
        journals.linger = AppSession.current?.mode == .local ? ScriptJournals.localLinger : nil
        let key = ScriptJournalKey(owner, scriptId: scriptId)
        if let left = journals.recoverable(in: owner).first(where: { $0.key == key }), let adopted = await journals.adopt(left) {
            adopted.scriptName = scriptName
            return adopted
        }
        return journals.open(key, scriptName: scriptName, projectName: project.name, serverHost: api.baseURL.host() ?? "")
    }

    /// Sends what the script journals of this project kept (plan 5.1), oldest first, without an
    /// editor: merged with the server's text, sent with `ifBlocks`, the ack waited for. Offline
    /// or signed out, everything stays for the next open. A screenplay the server no longer lists
    /// is held as gone (the line offers Spara som nytt manus and Exportera…).
    func replayScriptJournals() async {
        guard let owner = scriptOwner, !goneFromServer else { return }
        let journals = ScriptJournals.shared
        let found = journals.recoverable(in: owner)
        guard !found.isEmpty, let listed = try? await api.scripts(projectId: project.id) else { return }
        for left in found where openScreenplay?.journal?.key != left.key {
            let scriptId = left.key.scriptId
            let name = listed.first { $0.id == scriptId }?.name ?? left.scriptName
            var line: ScriptJournalProjectLine?
            let run = Task { @MainActor [api] in
                guard let journal = await journals.adopt(left) else { return }
                guard listed.contains(where: { $0.id == scriptId }) else {
                    line = await ScriptJournalProjectLine.heldAsGone(journal, name: name)
                    return
                }
                let session = ScreenplaySession(transport: WebSocketScreenplayTransport(api: api, scriptId: scriptId), journal: journal)
                session.onAccess = { [weak self] in self?.reportAccess($0) }
                line = ScriptJournalProjectLine(scriptId: scriptId, scriptName: name, outcome: await session.replay(within: .seconds(20)))
            }
            scriptReplays[scriptId] = run
            await run.value
            scriptReplays[scriptId] = nil
            if let line, line.text != nil { scriptJournalLines.append(line) }
        }
    }

    /// The project window's lines about text that waited for a choice, once the choice is made
    /// (the sheet, or the agent's `scripts.saveAsBranch` / `saveAsNewScript`, block sjsheets):
    /// a line whose screenplay has no held text left goes.
    func pruneScriptJournalLines() {
        guard let owner = scriptOwner else { return }
        scriptJournalLines.removeAll { line in
            (line.outcome == .scriptGone || line.outcome == .waitingForChoice)
                && ScriptJournalWaiting.find(scriptId: line.scriptId, owner: owner, open: openScreenplay, journals: .shared) == nil
        }
    }

    /// What Exportera ändringarna… writes (SparkKit `CanvasJournalRescue.waiting`).
    var canvasExport: CanvasJournalOrphan? {
        CanvasJournalRescue.waiting(in: journal, owner: DraftOwner(userId: userId ?? "", workspaceId: project.workspaceId, projectId: project.id),
                                    projectName: project.name, canvas: canvas.allNodes)
    }

    /// The window's question before the project is ended under the user (SparkKit `ProjectCloseGuard`).
    var leaveGuard: ProjectCloseGuard? { closeGuard }

    /// The project's copy for offline use goes when the access does (block 403→404). The journal
    /// and the drafts stay: they are the user's own work. The media cache (no index per project)
    /// is emptied at sign-out, as in block F.
    func removeOfflineCopy() async {
        let cache = cache ?? api.offlineCache(userId: userId)
        await cache?.remove(.canvas(projectId: project.id))
        await cache?.remove(.structure(projectId: project.id))
    }

    /// Canvas changes the server has not taken, that a save could still send: what makes the
    /// window ask before it closes (`closeGuard`). A project gone from the server or in the trash
    /// is not asked about: it says what was not saved in its own notice.
    var hasUnsavedCanvas: Bool {
        (canvas.isDirty || canvasSaver.isSaving) && !goneFromServer && !canvas.projectInTrash
    }

    func submitPrompt() {
        let send = { [self] in
            Task {
                await prompt.submit(api: api, coordinator: generation, canvas: canvas,
                                    workspaceId: project.workspaceId, projectId: project.id)
            }
            return
        }
        // Nothing paid runs without a question in the window (decided 2026-11-19): the price on
        // the send button is not a confirmation. Pressing send asks, with the price, how it was
        // worked out, the provider's rule and where it is from; an unknown price is said in so
        // many words and must be accepted (`PaidActionPolicy`). "Unknown" is as the window counts
        // it: also a price without a real source and a date. A bar that cannot send (its button
        // is off and says why) asks nothing and sends nothing.
        guard prompt.canSubmit else { return }
        paid.ask(prompt.paidAction(workspaceId: project.workspaceId), run: send)
    }

    func runWorkflow(_ type: WorkflowType, on node: CanvasNode) {
        let request = WorkflowRequest(type: type, sourcePrompt: node.prompt, sourceImageUrl: node.url,
                                      sourceNodeId: node.id, model: prompt.imageModelID,
                                      workspaceId: project.workspaceId, projectId: project.id)
        Task { await generation.runWorkflow(request, source: node) }
    }

    /// Image → point cloud on the server; result opens in the 3D viewer (SparkKit `World3DBuild`).
    let world3d = World3DBuild()
    var world3dProgress: Int? { world3d.progress }
    /// The 3D world being built: its job at the server and the canvas node it is built from
    /// (that node's menu offers to cancel it).
    var world3dJob: (id: String, nodeId: String)? { world3d.job }
    var openedWorld: World3DLibrary.OpenedWorld?

    func generateWorld(from node: CanvasNode) {
        guard let url = node.url.flatMap({ api.resolveMediaURL($0)?.absoluteString }) else { return }
        let title = node.prompt ?? node.data["filename"]?.stringValue ?? L("project.world.title")
        world3d.start(api: api, imageURL: url, workspaceId: project.workspaceId, projectId: project.id, nodeId: node.id,
                      opened: { [weak self] cloud in self?.openedWorld = .init(title: title, cloud: cloud) },
                      failed: { [weak self] error in
                          guard let self else { return }
                          uploadFailures.begin()
                          uploadFailures.add(fileName: nil, L("project.error.world", UserFacingError.message(for: error)), agent: "The 3D world could not be created: \(UserFacingError.agentMessage(for: error))")
                      })
    }

    /// Cancels the 3D world being built (`DELETE /api/jobs/:id`, sent from a task of its own:
    /// `World3DBuild.cancel`). It is built on the server, so nothing was sent to an AI service
    /// and nothing was charged.
    func cancelWorld() {
        Task {
            guard let error = await world3d.cancel(api: api) else { return }
            uploadFailures.begin()
            uploadFailures.add(fileName: nil, L("project.error.worldCancel", UserFacingError.message(for: error)), agent: "The 3D world could not be cancelled: \(UserFacingError.agentMessage(for: error))")
        }
    }

    func upscale(_ node: CanvasNode, scale: Int) {
        guard let url = node.url.flatMap({ api.resolveMediaURL($0)?.absoluteString }) else { return }
        Task { await generation.upscale(node, scale: scale, imageURL: url, workspaceId: project.workspaceId, projectId: project.id) }
    }

    /// Selected canvas media → new shots at the end of the current scene.
    func createShotsFromSelection() {
        createShots(from: canvas.selectedImages)
    }

    func createShots(from nodes: [CanvasNode]) {
        guard !nodes.isEmpty else { return }
        Task {
            var sceneId = store.selectedSceneId
            if sceneId == nil { sceneId = await ensureFirstScene() }
            guard let sceneId else { return }
            await store.createShots(from: nodes, in: sceneId)
        }
    }

    /// Uploads files dropped from Finder and places them on the canvas: pictures, films and 3D
    /// models in a row to the right from the drop point, sound stacked under that row
    /// (`CanvasDropCursor`), so the files of one drop never cover each other. Mirrors the web
    /// client: videos are `image` nodes with a video URL, and `assetId` is set so web clients
    /// can fetch a server thumbnail.
    ///
    /// Each file is uploaded by itself: one that the server refuses (a film that cannot be
    /// read, a file with sound only) is listed with its name and the whole reason in
    /// `uploadFailures`, and the others are added all the same. The subtitle says only that
    /// an upload is going on.
    ///
    /// The files are new material in the project, so a server whose owner turned on automatic
    /// image analysis analyses each picture (`AssetUploadKind`). `origin` is who dropped them:
    /// for an agent without `allowPaid` the upload says that it must not be analysed.
    /// `completion`: true when every picture and film of the drop was added.
    func uploadFiles(_ files: [URL], at point: CGPoint, extraData: [String: JSONValue] = [:],
                     origin: PaidActionOrigin = .user, completion: ((Bool) -> Void)? = nil) {
        // Audio becomes a project track with an audio node, as in the web client; glTF models go
        // to the workspace's 3D library (no analysis runs on them) and onto the board.
        let routes = Dictionary(grouping: files, by: APIClient.canvasDropRoute)
        let media = routes[.media] ?? [], models = routes[.model] ?? [], audio = routes[.audio] ?? []
        // The next upload starts: what the last one said is gone.
        uploadFailures.begin()
        uploadedHDR = []
        for file in routes[.unsupported] ?? [] {
            uploadFailures.add(fileName: file.lastPathComponent, L("project.error.fileType", APIClient.canvasDropTypes), agent: "The file type is not supported (\(APIClient.canvasDropTypes)).")
        }
        let count = media.count + models.count + audio.count
        guard count > 0 else { return }
        uploadStatus = count == 1 ? L("upload.status.one", (media + models + audio)[0].lastPathComponent) : L("upload.status.many", count: count)
        uploadsInFlight += count
        uploadsRunning += 1
        Task {
            defer { uploadsInFlight = max(0, uploadsInFlight - count); uploadsRunning = max(0, uploadsRunning - 1) }
            var cursor = CanvasDropCursor(at: point)
            let mediaAdded = await uploadMediaFiles(media, cursor: &cursor, extraData: extraData, origin: origin)
            await uploadModelFiles(models, cursor: &cursor)
            await uploadAudioFiles(audio, cursor: &cursor)
            uploadStatus = nil
            // An upload may have replaced a file that was missing: the marks follow.
            await refreshMissingMedia(.uploadFinished)
            if !media.isEmpty { completion?(mediaAdded) }
        }
    }

    /// Pictures and films, one request each. True when all of them were added.
    private func uploadMediaFiles(_ files: [URL], cursor: inout CanvasDropCursor, extraData: [String: JSONValue],
                                  origin: PaidActionOrigin) async -> Bool {
        var allAdded = true
        for file in files {
            // Measure locally before uploading (security-scoped access ends with the drop).
            let size = await Self.mediaSize(file)
            do {
                let uploaded = try await api.upload(files: [file], workspaceId: project.workspaceId, projectId: project.id,
                                                    as: .newMaterial(from: origin))
                noteUploadedHDR(uploaded)
                for item in uploaded {
                    let width = 300.0
                    let height = width * Double(size.height / max(size.width, 1))
                    var data: [String: JSONValue] = extraData.merging(["url": .string(item.url), "filename": .string(item.filename)]) { $1 }
                    // An HDR film: its mark on the canvas at once (`CanvasNode.hdrKind`).
                    if let hdr = item.hdr { data["hdr"] = .string(hdr.rawValue) }
                    if let asset = try? await api.lookupAsset(url: item.url) { data["assetId"] = .string(asset.id) }
                    let at = cursor.nextInRow(width: width, height: height)
                    // A finished upload: a step of its own, also when it lands mid-drag.
                    let node = CanvasNode(id: "upload-\(UUID().uuidString.lowercased())", type: .image,
                                          x: at.x, y: at.y, width: width, height: height, data: data)
                    canvas.separateStep { canvas.add(node) }
                }
            } catch {
                allAdded = false
                uploadFailures.add(fileName: file.lastPathComponent, UserFacingError.message(for: error), agent: UserFacingError.agentMessage(for: error))
            }
        }
        return allAdded
    }

    /// Uploads glTF models to the workspace's 3D library and places a model card for each in
    /// the drop's row. A model that could not be shown afterwards (a `.gltf` that keeps its
    /// buffers or textures in separate files, or a file that isn't glTF) is not uploaded, and
    /// an alert says why; a `.glb` holds everything.
    private func uploadModelFiles(_ files: [URL], cursor: inout CanvasDropCursor) async {
        guard !files.isEmpty else { return }
        var refused: [(name: String, error: GLTFError)] = []
        for file in files {
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            do {
                let model = try await api.uploadWorld3D(file, workspaceId: project.workspaceId)
                let at = cursor.nextInRow(width: 300, height: 300)
                let node = CanvasNode.model3D(url: model.url, name: model.originalName, centredAt: CGPoint(x: at.x + 150, y: at.y + 150))
                canvas.separateStep { canvas.add(node) }
            } catch let error as GLTFError {
                refused.append((file.lastPathComponent, error))
            } catch {
                uploadFailures.add(fileName: file.lastPathComponent, L("project.error.modelUpload", UserFacingError.message(for: error)), agent: "The 3D model could not be uploaded: \(UserFacingError.agentMessage(for: error))")
            }
        }
        modelRefusal = GLTFFile.refusalMessage(refused)
        agentModelRefusal = GLTFFile.agentRefusalMessage(refused)
    }

    /// Uploads audio files as project tracks and places an audio node for each, stacked
    /// downwards under the drop's row (from the drop point when the drop is sound only).
    private func uploadAudioFiles(_ files: [URL], cursor: inout CanvasDropCursor) async {
        for file in files {
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            do {
                let track = try await api.uploadAudio(file, projectId: project.id, sceneId: nil)
                let node = CanvasNode.audio(track: track, at: cursor.nextInStack(height: 72))
                canvas.separateStep { canvas.add(node) }
            } catch {
                uploadFailures.add(fileName: file.lastPathComponent, L("project.error.soundUpload", UserFacingError.message(for: error)), agent: "The sound could not be uploaded: \(UserFacingError.agentMessage(for: error))")
            }
        }
    }

    /// The picture on the project's card on the start page ("Set as Project Image").
    func setProjectImage(_ node: CanvasNode) {
        guard canEdit, let url = node.url else { return }
        Task {
            do {
                try await api.setProjectImage(projectId: project.id, url: url)
                uploadStatus = L("project.imageChanged")
            } catch {
                uploadFailures.begin()
                uploadFailures.add(fileName: nil, L("project.error.image", UserFacingError.message(for: error)), agent: "The project image could not be changed: \(UserFacingError.agentMessage(for: error))")
            }
        }
    }

    private nonisolated static func mediaSize(_ file: URL) async -> CGSize {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        if APIClient.filmExtensions.contains(file.pathExtension.lowercased()) {
            let asset = AVURLAsset(url: file)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) {
                let r = CGRect(origin: .zero, size: natural).applying(transform)
                return CGSize(width: abs(r.width), height: abs(r.height))
            }
            return CGSize(width: 16, height: 9)
        }
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat, let h = props[kCGImagePropertyPixelHeight] as? CGFloat
        else { return CGSize(width: 1, height: 1) }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// Projects start without stories; create "Story 1 / Scen 1" on demand.
    func ensureFirstScene() async -> String? {
        if let first = store.scenes.first { return first.id }
        if store.stories.isEmpty { await store.createStory(named: "Story 1") }
        guard let story = store.stories.first else { return nil }
        return await store.createScene(named: L("project.firstSceneName"), in: story.id)?.id
    }
}
