import Foundation
import Observation

/// Stories, scenes and shots of one project, kept live via `/ws/events`.
@MainActor
@Observable
public final class ProjectStore {
    public private(set) var project: ProjectDetail?
    public private(set) var shotsByScene: [String: [Shot]] = [:]
    public var selectedSceneId: String?
    public private(set) var isLoading = false
    public var lastError: String?
    /// What the server refused, by shot: said at the card, the row, the cell and the inspector,
    /// not only in the window's subtitle.
    public let refusals = Refusals()
    /// The last `load()` failed because the server couldn't be reached (not because it refused).
    public private(set) var lastLoadUnreachable = false

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored public let projectId: String
    @ObservationIgnored private var listenTask: Task<Void, Never>?

    public init(api: APIClient, projectId: String) {
        self.api = api
        self.projectId = projectId
    }

    // MARK: Derived

    public struct SceneRef: Identifiable, Hashable, Sendable {
        public var story: Story
        public var scene: ProjectScene
        public var id: String { scene.id }
    }

    /// All scenes in story order.
    public var scenes: [SceneRef] {
        (project?.sortedStories ?? []).flatMap { story in story.sortedScenes.map { SceneRef(story: story, scene: $0) } }
    }

    public var stories: [Story] { project?.sortedStories ?? [] }

    public func shots(in sceneId: String) -> [Shot] { shotsByScene[sceneId] ?? [] }

    public var allShots: [Shot] { scenes.flatMap { shots(in: $0.id) } }

    public func shot(_ id: String) -> Shot? { shotsByScene.values.lazy.flatMap { $0 }.first { $0.id == id } }

    public func sceneName(_ id: String) -> String { scenes.first { $0.id == id }?.scene.name ?? "" }

    // MARK: Format

    /// The project's frame rate and frame size: what the timecode, frame stepping, the render
    /// and the exports use. 24 fps, 1920×1080 until the project has loaded (and on a server
    /// from before the setting).
    public var format: ProjectFormat { pendingFormat ?? project?.format ?? .standard }

    /// A change on its way to the server (shown at once).
    private var pendingFormat: ProjectFormat?
    /// Counts changes, so an older answer never overwrites a newer choice.
    @ObservationIgnored private var formatChange = 0

    /// Changes the project's format: shown at once (timecode and frame stepping follow), then
    /// saved. Returns false, with `lastError`, and goes back when the server refuses.
    @discardableResult
    public func setFormat(_ format: ProjectFormat) async -> Bool {
        guard format != self.format else { return true }
        formatChange += 1
        let change = formatChange
        pendingFormat = format
        do {
            let saved = try await api.setProjectFormat(format, projectId: projectId)
            guard change == formatChange else { return true }
            // A server from before the setting answers without the fields: say so instead of
            // pretending (its render and exports would still be 24 fps).
            guard saved.fpsNum != nil, saved.frameWidth != nil else {
                pendingFormat = nil
                lastError = L("project.error.frameRateUnsupported")
                return false
            }
            project?.format = saved.format
            pendingFormat = nil
            return true
        } catch {
            if change == formatChange { pendingFormat = nil }
            lastError = error.localizedDescription
            return false
        }
    }

    // MARK: Loading & events

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let detail = try await api.project(projectId)
            project = detail
            var result: [String: [Shot]] = [:]
            // A scene that went to the trash while it was being read is left out, not an error.
            var failed: [(String, any Error)] = []
            await withTaskGroup(of: (String, Result<[Shot], any Error>).self) { group in
                for ref in scenes where !trashedScenes.contains(ref.id) {
                    let id = ref.id
                    group.addTask { [api] in
                        do { return (id, .success(try await api.scene(id).shots)) } catch { return (id, .failure(error)) }
                    }
                }
                for await (id, shots) in group {
                    switch shots {
                    case .success(let shots): result[id] = shots.sorted(by: Self.order)
                    case .failure(let error): failed.append((id, error))
                    }
                }
            }
            if let (_, error) = failed.first(where: { !trashedScenes.contains($0.0) }) { throw error }
            shotsByScene = result
            if selectedSceneId == nil || scenes.allSatisfy({ $0.id != selectedSceneId }) {
                selectedSceneId = scenes.first?.id
            }
            lastError = nil
            lastLoadUnreachable = false
        } catch {
            lastError = error.localizedDescription
            lastLoadUnreachable = OfflineState.isUnreachable(error)
        }
    }

    /// The loaded structure, for the offline cache (nil before the first successful load).
    public var snapshot: CachedProjectStructure? {
        project.map { CachedProjectStructure(project: $0, shotsByScene: shotsByScene) }
    }

    /// Shows a previously saved structure (read-only use while the server is unreachable).
    public func restore(_ snapshot: CachedProjectStructure) {
        project = snapshot.project
        shotsByScene = snapshot.shotsByScene.mapValues { $0.sorted(by: Self.order) }
        if selectedSceneId == nil || scenes.allSatisfy({ $0.id != selectedSceneId }) {
            selectedSceneId = scenes.first?.id
        }
    }

    public func listen(to events: EventSocket) {
        listenTask?.cancel()
        let stream = events.subscribe()
        listenTask = Task { [weak self] in
            for await event in stream { self?.apply(event) }
        }
    }

    public func stop() {
        listenTask?.cancel()
        listenTask = nil
    }

    public func apply(_ event: ServerEvent) {
        switch event {
        case .shotCreated(let shot), .shotUpdated(let shot):
            guard shotsByScene[shot.sceneId] != nil || scenes.contains(where: { $0.id == shot.sceneId }) else { return }
            upsertLocal(shot)
        case .clipsChanged(let projectId, _, let sceneId):
            guard projectId == self.projectId, shotsByScene[sceneId] != nil else { return }
            scheduleRefresh(sceneId)
        case .shotsChanged(let projectId, let sceneIds):
            // Shots moved, deleted or restored, or scenes reordered: re-read those scenes and the
            // structure (scene order lives there).
            guard projectId == self.projectId else { return }
            for id in sceneIds where shotsByScene[id] != nil { scheduleRefresh(id) }
            scheduleStructureRefresh()
        case .structureTrash(let change):
            guard change.projectId == self.projectId else { return }
            applyTrashChange(change)
        case .projectUpdated(let projectId, let format):
            // Someone changed the frame rate or size: timecode and frame stepping follow at once.
            guard projectId == self.projectId, let format, project != nil else { return }
            pendingFormat = nil
            project?.format = format
        default:
            break
        }
    }

    /// Called when someone else put the selected scene (or its story) in the trash: the scene
    /// is gone from the view, and the user is told by whom and where it is.
    @ObservationIgnored public var onSelectedSceneTrashed: (@MainActor (StructureTrashChange) -> Void)?
    /// Stories and scenes this app has just put in the trash itself: the server's event about
    /// them is not news to this user.
    @ObservationIgnored private var ownTrashed: Set<String> = []
    /// Scenes that are in the trash (put there by this user or someone else) until they come
    /// back: nothing asks the server for them. The server's "shots changed" about a scene
    /// that is just being deleted used to schedule a re-read of it, and the 404 for the scene
    /// the user had just deleted ("Not found") became the window's subtitle.
    @ObservationIgnored private var trashedScenes: Set<String> = []

    /// A story or a scene went to the trash (or came back) on the server. What went is taken
    /// out of the view at once, and when it was the selected scene and someone else did it,
    /// the selection moves on and `onSelectedSceneTrashed` says so. The structure is read
    /// again either way.
    private func applyTrashChange(_ change: StructureTrashChange) {
        defer { scheduleStructureRefresh() }
        guard !change.restored else {
            ownTrashed.remove(change.id)
            trashedScenes.subtract(change.sceneIds)
            return
        }
        let mine = ownTrashed.remove(change.id) != nil
        let gone = Set(change.sceneIds)
        forgetScenes(gone)
        let hadItOpen = selectedSceneId.map(gone.contains) ?? false
        if var detail = project {
            if change.kind == .story { detail.stories.removeAll { $0.id == change.id } }
            for i in detail.stories.indices { detail.stories[i].scenes?.removeAll { gone.contains($0.id) } }
            project = detail
        }
        for id in gone { shotsByScene[id] = nil }
        guard hadItOpen else { return }
        selectedSceneId = scenes.first?.id
        if !mine { onSelectedSceneTrashed?(change) }
    }

    @ObservationIgnored private var pendingRefresh: [String: Task<Void, Never>] = [:]
    /// Pause before re-reading a scene after `clips:changed`, so a burst of changes (a split
    /// sends several) is read once.
    @ObservationIgnored public var refreshDelay: Duration = .milliseconds(250)

    /// The scenes went to the trash: nothing waits to re-read them, and nothing will.
    private func forgetScenes(_ ids: Set<String>) {
        trashedScenes.formUnion(ids)
        for id in ids {
            pendingRefresh[id]?.cancel()
            pendingRefresh[id] = nil
        }
    }

    private func scheduleRefresh(_ sceneId: String) {
        guard !trashedScenes.contains(sceneId) else { return }
        pendingRefresh[sceneId]?.cancel()
        pendingRefresh[sceneId] = Task { [weak self] in
            guard let delay = self?.refreshDelay else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.pendingRefresh[sceneId] = nil
            await self.refreshScene(sceneId)
        }
    }

    @ObservationIgnored private var pendingStructure: Task<Void, Never>?

    private func scheduleStructureRefresh() {
        pendingStructure?.cancel()
        pendingStructure = Task { [weak self] in
            guard let delay = self?.refreshDelay else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.reloadStructure()
        }
    }

    /// The one shot order (`Shot.timelineOrder`): sortOrder, then name, then id, as the server.
    private static func order(_ a: Shot, _ b: Shot) -> Bool { Shot.timelineOrder(a, b) }

    /// `shot:updated` carries the bare row; keep the takes/clips we already have.
    private func upsertLocal(_ incoming: Shot) {
        var list = shotsByScene[incoming.sceneId] ?? []
        var shot = incoming
        // A shot may have moved scene.
        for (sceneId, shots) in shotsByScene where sceneId != incoming.sceneId {
            if let old = shots.first(where: { $0.id == incoming.id }) {
                shot.takes = shot.takes ?? old.takes
                shot.clips = shot.clips ?? old.clips
                shotsByScene[sceneId] = shots.filter { $0.id != incoming.id }
            }
        }
        if let i = list.firstIndex(where: { $0.id == shot.id }) {
            shot.takes = shot.takes ?? list[i].takes
            shot.clips = shot.clips ?? list[i].clips
            list[i] = shot
        } else {
            list.append(shot)
        }
        shotsByScene[incoming.sceneId] = list.sorted(by: Self.order)
    }

    // MARK: Mutations

    /// Returns the new story's id, or nil (with `lastError`) when the server refuses.
    @discardableResult
    public func createStory(named name: String) async -> String? {
        do {
            let story = try await api.createStory(projectId: projectId, name: name)
            await reloadStructure()
            return story.id
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    public func createScene(named name: String, in storyId: String) async -> ProjectScene? {
        do {
            let scene = try await api.createScene(storyId: storyId, name: name)
            await reloadStructure()
            shotsByScene[scene.id] = shotsByScene[scene.id] ?? []
            selectedSceneId = scene.id
            return scene
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Deletes a scene and its shots (to the trash: `restoreFromTrash`). Returns false (with
    /// `lastError`) when the server refuses.
    @discardableResult
    public func deleteScene(_ sceneId: String) async -> Bool {
        ownTrashed.insert(sceneId)
        let wasTrashed = trashedScenes.contains(sceneId)
        forgetScenes([sceneId])
        do {
            try await api.deleteScene(sceneId)
            shotsByScene[sceneId] = nil
            if var detail = project {
                for i in detail.stories.indices { detail.stories[i].scenes?.removeAll { $0.id == sceneId } }
                project = detail
            }
            if selectedSceneId == sceneId { selectedSceneId = scenes.first?.id }
            await reloadStructure()
            lastError = nil
            return true
        } catch {
            ownTrashed.remove(sceneId)
            if !wasTrashed { trashedScenes.remove(sceneId) }
            lastError = error.localizedDescription
            return false
        }
    }

    // MARK: The trash for stories and scenes

    /// Whether the server puts a deleted story or scene in the project's trash.
    public enum StructureTrashSupport: Sendable, Equatable {
        /// Not asked yet, or the server did not answer.
        case unknown
        /// Deleted stories and scenes can be restored (`restoreFromTrash`).
        case available
        /// A server from before the trash: a delete is for good, and a story with scenes is refused.
        case missing
    }

    /// What is known about the server's trash. `checkStructureTrash` asks.
    public private(set) var structureTrash: StructureTrashSupport = .unknown

    /// Asks the server whether it has the trash for stories and scenes, once (an answer is kept).
    /// First what the server says about itself (`server.structureTrash` in `GET /api/auth/me`);
    /// a server that does not say is asked for the project's trash: one that lists it has it,
    /// and one without the route does not. No answer at all leaves it unknown.
    @discardableResult
    public func checkStructureTrash() async -> StructureTrashSupport {
        guard structureTrash == .unknown else { return structureTrash }
        if (try? await api.account())?.server?.structureTrash == true {
            structureTrash = .available
            return structureTrash
        }
        do {
            _ = try await api.projectTrash(projectId: projectId)
            structureTrash = .available
        } catch let error where APIClient.isMissingRoute(error) {
            structureTrash = .missing
        } catch {
            // Unreachable, or a refusal that says nothing about the route: still unknown.
        }
        return structureTrash
    }

    /// How many shots a scene has now; nil while its shots have not been read (never a guess).
    public func shotCount(inScene sceneId: String) -> Int? { shotsByScene[sceneId]?.count }

    /// How many scenes and shots a story has now (what goes with it when it is deleted).
    /// `shots` is nil while the shots of one of its scenes have not been read.
    public func contents(ofStory storyId: String) -> (scenes: Int, shots: Int?) {
        let scenes = stories.first { $0.id == storyId }?.scenes ?? []
        let counts = scenes.map { shotCount(inScene: $0.id) }
        return (scenes.count, counts.contains(nil) ? nil : counts.compactMap { $0 }.reduce(0, +))
    }

    /// A story can be deleted with its scenes when the server has the trash (it can then be
    /// restored). On a server without it only an empty story can (the server refuses otherwise,
    /// and so do we), and while it is not known, likewise.
    public func canDeleteStory(_ storyId: String) -> Bool {
        guard let story = stories.first(where: { $0.id == storyId }) else { return false }
        return structureTrash == .available || (story.scenes?.isEmpty ?? false)
    }

    @discardableResult
    public func deleteStory(_ storyId: String) async -> Bool {
        if structureTrash == .unknown { await checkStructureTrash() }
        guard canDeleteStory(storyId) else {
            lastError = L("project.error.storyHasScenes")
            return false
        }
        let hadSelection = scenes.contains { $0.id == selectedSceneId && $0.story.id == storyId }
        ownTrashed.insert(storyId)
        let storyScenes = Set(scenes.filter { $0.story.id == storyId }.map(\.id)).subtracting(trashedScenes)
        forgetScenes(storyScenes)
        do {
            try await api.deleteStory(storyId)
            if var detail = project {
                for scene in detail.stories.first(where: { $0.id == storyId })?.scenes ?? [] { shotsByScene[scene.id] = nil }
                detail.stories.removeAll { $0.id == storyId }
                project = detail
            }
            if hadSelection { selectedSceneId = scenes.first?.id }
            await reloadStructure()
            lastError = nil
            return true
        } catch {
            ownTrashed.remove(storyId)
            trashedScenes.subtract(storyScenes)
            lastError = error.localizedDescription
            return false
        }
    }

    /// What can be brought back from the project's trash.
    public enum TrashItem: Sendable, Hashable {
        case story(String), scene(String), shot(String)
    }

    /// Restores a story, a scene or a shot from the trash and reloads the project (a story
    /// brings scenes and shots with it). Returns false (with `lastError`) when the server refuses.
    @discardableResult
    public func restoreFromTrash(_ item: TrashItem) async -> Bool {
        do {
            try await restoreFromTrashOrThrow(item)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        return lastError == nil
    }

    /// The same, with the server's refusal as the error (404: not in the trash; 409: what it sits
    /// in is in the trash too). The project is reloaded after a restore.
    public func restoreFromTrashOrThrow(_ item: TrashItem) async throws {
        switch item {
        case .story(let id): try await api.restoreStory(id)
        case .scene(let id): try await api.restoreScene(id)
        case .shot(let id): _ = try await api.restoreShot(id)
        }
        // What came back may be asked for again; `load` reads what is there now.
        trashedScenes = []
        await load()
    }

    /// Puts a story, a scene or a shot of the project in the trash. Returns false (with
    /// `lastError`) when the server refuses or there is none.
    @discardableResult
    public func moveToTrash(_ item: TrashItem) async -> Bool {
        switch item {
        case .story(let id): await deleteStory(id)
        case .scene(let id): await deleteScene(id)
        case .shot(let id): await deleteShot(id)
        }
    }

    /// Re-fetches stories/scenes without refetching every scene's shots.
    private func reloadStructure() async {
        if let detail = try? await api.project(projectId) { project = detail }
    }

    @discardableResult
    public func createShot(in sceneId: String, name: String? = nil) async -> Shot? {
        let existing = shots(in: sceneId)
        let order = (existing.map(\.sortOrder).max() ?? -1) + 1
        do {
            let shot = try await api.createShot(sceneId: sceneId, name: name ?? L("shot.defaultName", String(existing.count + 1)), sortOrder: order)
            upsertLocal(shot)
            return shot
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Creates one shot per canvas image/video node (in left-to-right order), each with the
    /// node's media as its first take. Mirrors dragging canvas media onto the web timeline.
    public func createShots(from nodes: [CanvasNode], in sceneId: String) async {
        for node in nodes.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) {
            guard let url = node.url else { continue }
            let existing = shots(in: sceneId)
            let order = (existing.map(\.sortOrder).max() ?? -1) + 1
            do {
                var shot = try await api.createShot(
                    sceneId: sceneId, name: L("shot.defaultName", String(existing.count + 1)),
                    description: node.prompt, thumbnailUrl: node.thumbnailUrl ?? url, sortOrder: order)
                upsertLocal(shot)
                let take = try await api.addTake(shotId: shot.id, url: url, thumbnailUrl: node.thumbnailUrl,
                                                 filename: node.data["filename"]?.stringValue,
                                                 mimeType: APIClient.filmMimeType(for: url))
                shot.takes = (shot.takes ?? []) + [take]
                if shot.thumbnailUrl == nil { shot.thumbnailUrl = take.asset?.thumbnailUrl ?? take.asset?.url }
                upsertLocal(shot)
            } catch {
                lastError = error.localizedDescription
                return
            }
        }
    }

    /// Adds a canvas node's media as a new selected take on an existing shot.
    public func addTake(from node: CanvasNode, to shotId: String) async {
        guard let url = node.url, var shot = shot(shotId) else { return }
        do {
            let take = try await api.addTake(shotId: shotId, url: url, thumbnailUrl: node.thumbnailUrl,
                                             mimeType: APIClient.filmMimeType(for: url))
            shot.takes = (shot.takes ?? []).map { var t = $0; t.isSelected = false; return t } + [take]
            shot.thumbnailUrl = take.asset?.thumbnailUrl ?? take.asset?.url ?? shot.thumbnailUrl
            upsertLocal(shot)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Optimistic update; reverts on failure. True when the server took it (`ShotEditor`
    /// registers an undo step only then).
    @discardableResult
    public func update(_ shotId: String, _ patch: ShotPatch) async -> Bool {
        guard let before = shot(shotId) else { return false }
        var after = before
        if let v = patch.name { after.name = v }
        if let v = patch.description { after.description = v }
        if let v = patch.dialogue { after.dialogue = v }
        if let v = patch.status { after.status = v }
        if let v = patch.shotType { after.shotType = v }
        if let v = patch.cameraMovement { after.cameraMovement = v }
        if let v = patch.duration { after.duration = v }
        if let v = patch.sortOrder { after.sortOrder = v }
        if let v = patch.priority { after.priority = v }
        if let v = patch.assigneeId { after.assigneeId = v.value }
        if let v = patch.dueDate {
            after.dueDate = v.value.flatMap { day in
                ISO8601DateFormatter().date(from: "\(day)T12:00:00Z")
            }
        }
        upsertLocal(after)
        do {
            upsertLocal(try await api.updateShot(shotId, patch))
            refusals.clear(shotId)
            return true
        } catch {
            // Back as it was, with the reason where the change was made.
            upsertLocal(before)
            lastError = error.localizedDescription
            refusals.report(shotId, error)
            return false
        }
    }

    /// Moves a shot to `index` in `sceneId` (another scene of the project, or its own; it may
    /// be empty). The server renumbers both scenes; the local lists follow at once. Returns
    /// false (with `lastError`) when the server refuses, and the lists are read again.
    @discardableResult
    public func moveShot(_ shotId: String, toScene sceneId: String, at index: Int) async -> Bool {
        do { _ = try await moveShotWithAudio(shotId, toScene: sceneId, at: index); return true } catch { return false }
    }

    /// `moveShot`, throwing the server's refusal (423 `track_locked` when audio linked to the
    /// shot is in a locked track) and returning what happened to the linked audio. `restore`
    /// is an undo's: the tracks are put back exactly.
    @discardableResult
    public func moveShotWithAudio(_ shotId: String, toScene sceneId: String, at index: Int,
                                  restore: TrackRestore? = nil) async throws -> LinkedAudioMoves {
        guard var shot = shot(shotId) else { throw APIError.server(status: 404, message: "Shot not found") } // i18n:ok the server's own words for the same failure
        let from = shot.sceneId
        var source = shots(in: from).filter { $0.id != shotId }
        var target = from == sceneId ? source : shots(in: sceneId).filter { $0.id != shotId }
        shot.sceneId = sceneId
        target.insert(shot, at: max(0, min(index, target.count)))
        for i in target.indices { target[i].sortOrder = i }
        if from != sceneId {
            for i in source.indices { source[i].sortOrder = i }
            shotsByScene[from] = source
        }
        shotsByScene[sceneId] = target
        do {
            let result = try await api.moveShot(shotId, toScene: from == sceneId ? nil : sceneId, position: index, restore: restore)
            lastError = nil
            return result.linkedAudio ?? LinkedAudioMoves()
        } catch {
            lastError = error.localizedDescription
            await refreshScene(from)
            if from != sceneId { await refreshScene(sceneId) }
            throw error
        }
    }

    /// Sets a shot's length (at once locally), throwing the server's refusal and returning what
    /// happened to the audio linked to the shots after it (as `moveShotWithAudio`). On a
    /// refusal the old length is back. `restore` is an undo's: the tracks are put back exactly.
    @discardableResult
    public func setShotDurationWithAudio(_ shotId: String, _ duration: Double, restore: TrackRestore? = nil) async throws -> LinkedAudioMoves {
        guard let before = shot(shotId) else { throw APIError.server(status: 404, message: "Shot not found") } // i18n:ok the server's own words for the same failure
        var after = before
        after.duration = duration
        upsertLocal(after)
        do {
            let result = try await api.setShotDuration(shotId, duration, restore: restore)
            upsertLocal(result.shot)
            lastError = nil
            refusals.clear(shotId)
            return result.linkedAudio ?? LinkedAudioMoves()
        } catch {
            upsertLocal(before)
            lastError = error.localizedDescription
            refusals.report(shotId, error)
            throw error
        }
    }

    /// Where a shot is: its scene and its index there.
    public func place(of shotId: String) -> (sceneId: String, index: Int)? {
        guard let shot = shot(shotId), let i = shots(in: shot.sceneId).firstIndex(where: { $0.id == shotId }) else { return nil }
        return (shot.sceneId, i)
    }

    /// Puts a story's scenes in `sceneIds` order (exactly the story's scenes).
    @discardableResult
    public func setSceneOrder(_ sceneIds: [String], in storyId: String) async -> Bool {
        do { _ = try await setSceneOrderWithAudio(sceneIds, in: storyId); return true } catch { return false }
    }

    /// `setSceneOrder`, throwing the server's refusal and returning what happened to the
    /// linked audio (as `moveShotWithAudio`).
    @discardableResult
    public func setSceneOrderWithAudio(_ sceneIds: [String], in storyId: String, restore: TrackRestore? = nil) async throws -> LinkedAudioMoves {
        guard var detail = project, let s = detail.stories.firstIndex(where: { $0.id == storyId }) else {
            throw APIError.server(status: 404, message: "Story not found") // i18n:ok the server's own words for the same failure
        }
        let before = detail
        let rank = Dictionary(sceneIds.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        detail.stories[s].scenes = detail.stories[s].scenes?.map { var c = $0; c.sortOrder = rank[c.id] ?? c.sortOrder; return c }
        project = detail
        do {
            let moves = try await api.setSceneOrder(storyId: storyId, sceneIds: sceneIds, restore: restore)
            lastError = nil
            return moves
        } catch {
            project = before
            lastError = error.localizedDescription
            throw error
        }
    }

    /// The order of a story's scenes now.
    public func sceneOrder(in storyId: String) -> [String] {
        stories.first { $0.id == storyId }?.sortedScenes.map(\.id) ?? []
    }

    /// Deletes a shot (soft: `restoreShot` brings it back with its audio links).
    @discardableResult
    public func deleteShot(_ shotId: String) async -> Bool {
        guard let shot = shot(shotId) else { return false }
        do {
            try await api.deleteShot(shotId)
            shotsByScene[shot.sceneId] = shots(in: shot.sceneId).filter { $0.id != shotId }
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Brings a deleted shot back in its place.
    @discardableResult
    public func restoreShot(_ shotId: String, in sceneId: String) async -> Bool {
        do {
            _ = try await api.restoreShot(shotId)
            await refreshScene(sceneId)
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func selectTake(_ take: Take) async {
        guard var shot = shot(take.shotId) else { return }
        // The server selects per clip: only takes in the same clip (or, without clips, the shot) change.
        func reselect(_ t: Take) -> Take {
            guard take.clipId == nil || t.clipId == take.clipId else { return t }
            var copy = t; copy.isSelected = (t.id == take.id); return copy
        }
        shot.takes = shot.takes?.map(reselect)
        shot.clips = shot.clips?.map { var c = $0; c.takes = c.takes?.map(reselect); return c }
        shot.thumbnailUrl = take.asset?.thumbnailUrl ?? take.asset?.url ?? shot.thumbnailUrl
        upsertLocal(shot)
        do { try await api.selectTake(take.id) } catch { lastError = error.localizedDescription }
    }

    // MARK: Takes and clips

    /// Re-reads one scene's shots with their clips and takes (after a change the server
    /// answers only partly, like a deleted take or a split clip).
    ///
    /// A scene in the trash is never asked for, and an answer about one that went there while
    /// the request was out is dropped: a 404 for what the user just deleted is not an error
    /// to show.
    public func refreshScene(_ sceneId: String) async {
        guard !trashedScenes.contains(sceneId) else { return }
        do {
            let shots = try await api.scene(sceneId).shots.sorted(by: Self.order)
            guard !trashedScenes.contains(sceneId) else { return }
            shotsByScene[sceneId] = shots
        } catch {
            guard !trashedScenes.contains(sceneId) else { return }
            lastError = error.localizedDescription
        }
    }

    /// Removes a take for good. The server picks a new selected take if this was it.
    @discardableResult
    public func deleteTake(_ take: Take) async -> Bool {
        guard let shot = shot(take.shotId) else { return false }
        do {
            try await api.deleteTake(take.id)
            await refreshScene(shot.sceneId)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Adds media as a new selected take on a shot (or on one of its clips).
    @discardableResult
    public func addTake(url: String, thumbnailUrl: String? = nil, filename: String? = nil, to shotId: String,
                        clipId: String? = nil) async -> Bool {
        guard let shot = shot(shotId) else { return false }
        do {
            _ = try await api.addTake(shotId: shotId, url: url, thumbnailUrl: thumbnailUrl, filename: filename,
                                      mimeType: APIClient.filmMimeType(for: url), clipId: clipId)
            await refreshScene(shot.sceneId)
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func shot(containingClip clipId: String) -> Shot? {
        shotsByScene.values.lazy.flatMap { $0 }.first { $0.clips?.contains { $0.id == clipId } == true }
    }

    /// The shot's length on the timeline (the server's default when none is set).
    private static func length(of shot: Shot) -> Double {
        (shot.duration ?? 0) > 0 ? shot.duration! : TimelineLayout.defaultShotDuration
    }

    /// Adds a clip at the end of the shot and shares the shot's duration evenly between all
    /// its clips, as the web does. Returns the new clip's id.
    @discardableResult
    public func addClip(to shotId: String) async -> String? {
        guard let shot = shot(shotId) else { return nil }
        let existing = shot.sortedClips
        let lengths = ClipLayout.evenDurations(count: existing.count + 1, shotDuration: Self.length(of: shot))
        do {
            let clip = try await api.createClip(shotId: shotId, duration: lengths.last)
            for (index, old) in existing.enumerated() where abs((old.duration ?? 0) - lengths[index]) > 0.001 {
                try await api.updateClip(old.id, ClipPatch(duration: lengths[index]))
            }
            await refreshScene(shot.sceneId)
            return clip.id
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
            return nil
        }
    }

    /// Removes a clip (never the last one) and shares the shot's duration between the rest.
    @discardableResult
    public func deleteClip(_ clipId: String) async -> Bool {
        guard let shot = shot(containingClip: clipId), shot.sortedClips.count > 1 else { return false }
        let remaining = shot.sortedClips.filter { $0.id != clipId }
        let lengths = ClipLayout.evenDurations(count: remaining.count, shotDuration: Self.length(of: shot))
        do {
            try await api.deleteClip(clipId)
            for (index, clip) in remaining.enumerated() where abs((clip.duration ?? 0) - lengths[index]) > 0.001 {
                try await api.updateClip(clip.id, ClipPatch(duration: lengths[index]))
            }
            await refreshScene(shot.sceneId)
            return true
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
            return false
        }
    }

    /// Optimistic clip change (name, duration, slip offset); re-reads the scene on failure.
    public func updateClip(_ clipId: String, _ patch: ClipPatch) async {
        guard var shot = shot(containingClip: clipId) else { return }
        shot.clips = shot.clips?.map { clip in
            guard clip.id == clipId else { return clip }
            var c = clip
            if let v = patch.name { c.name = v }
            if let v = patch.duration { c.duration = v }
            if let v = patch.clipStartOffset { c.clipStartOffset = v }
            if let v = patch.sortOrder { c.sortOrder = v }
            return c
        }
        upsertLocal(shot)
        do { try await api.updateClip(clipId, patch) } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
        }
    }

    /// Stores new durations for a shot's clips, in clip order (after dragging a divider).
    /// Only clips whose duration changed are sent.
    public func setClipDurations(_ durations: [Double], in shotId: String) async {
        guard var shot = shot(shotId) else { return }
        let clips = shot.sortedClips
        guard clips.count == durations.count else { return }
        let changed = zip(clips, durations).filter { abs(($0.duration ?? 0) - $1) > 0.001 }
        guard !changed.isEmpty else { return }
        let byId = Dictionary(uniqueKeysWithValues: zip(clips.map(\.id), durations))
        shot.clips = shot.clips?.map { var c = $0; c.duration = byId[c.id] ?? c.duration; return c }
        upsertLocal(shot)
        do {
            for (clip, duration) in changed { try await api.updateClip(clip.id, ClipPatch(duration: duration)) }
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
        }
    }

    /// Cuts the shot `elapsed` seconds after its start: the clip under that point becomes two
    /// that play the same source one after the other. False when the point is too close to
    /// a clip's edge.
    @discardableResult
    public func splitShot(_ shotId: String, at elapsed: Double) async -> Bool {
        await split(shotId, at: elapsed) != nil
    }

    /// What a split did, so that it can be undone.
    public struct SplitResult: Sendable, Equatable {
        public var shotId: String
        public var leftClipId: String
        public var rightClipId: String
        /// The clip's length before it was cut.
        public var originalDuration: Double
    }

    /// Like `splitShot`, returning the two halves (nil when nothing was cut).
    public func split(_ shotId: String, at elapsed: Double) async -> SplitResult? {
        guard let shot = shot(shotId) else { return nil }
        let length = Self.length(of: shot)
        guard let plan = ClipLayout.splitPlan(for: shot, shotDuration: length, at: elapsed),
              let segment = ClipLayout.segments(for: shot, shotDuration: length)
                .first(where: { elapsed >= $0.start && elapsed < $0.end }) else { return nil }
        do {
            let clipId: String
            if let existing = plan.clipId {
                clipId = existing
                if let duration = plan.clipDuration { try await api.updateClip(existing, ClipPatch(duration: duration)) }
            } else {
                clipId = try await api.createClip(shotId: shotId, duration: plan.clipDuration).id
            }
            let result = try await api.splitClip(clipId, at: plan.splitTime)
            await refreshScene(shot.sceneId)
            let ordered = result.clips.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
            guard let i = ordered.firstIndex(where: { $0.id == clipId }), i + 1 < ordered.count else { return nil }
            return SplitResult(shotId: shotId, leftClipId: clipId, rightClipId: ordered[i + 1].id,
                               originalDuration: segment.duration)
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
            return nil
        }
    }

    /// Undoes a split: removes the right half and gives the left half its whole length back.
    @discardableResult
    public func unsplit(_ split: SplitResult) async -> Bool {
        guard let shot = shot(split.shotId) else { return false }
        do {
            try await api.deleteClip(split.rightClipId)
            try await api.updateClip(split.leftClipId, ClipPatch(duration: split.originalDuration))
            await refreshScene(shot.sceneId)
            return true
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
            return false
        }
    }

    /// The length each clip of the shot plays now, by clip id.
    public func clipLengths(of shotId: String) -> [String: Double] {
        guard let shot = shot(shotId) else { return [:] }
        let segments = ClipLayout.segments(for: shot, shotDuration: Self.length(of: shot))
        return Dictionary(segments.compactMap { s in s.clip.map { ($0.id, s.duration) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Undoes adding a clip: removes it and gives the other clips back their lengths.
    @discardableResult
    public func removeClip(_ clipId: String, restoring lengths: [String: Double]) async -> Bool {
        guard let shot = shot(containingClip: clipId) else { return false }
        do {
            try await api.deleteClip(clipId)
            for clip in shot.sortedClips where clip.id != clipId {
                if let length = lengths[clip.id], abs((clip.duration ?? 0) - length) > 0.001 {
                    try await api.updateClip(clip.id, ClipPatch(duration: length))
                }
            }
            await refreshScene(shot.sceneId)
            return true
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
            return false
        }
    }

    /// A clip as it was before it was deleted, to put it back.
    public struct ClipSnapshot: Sendable {
        public var shotId: String
        public var clip: Clip
        public var index: Int
        public var takes: [Take]
        /// Every clip's length before the delete, by id.
        public var lengths: [String: Double]
    }

    public func snapshot(ofClip clipId: String) -> ClipSnapshot? {
        guard let shot = shot(containingClip: clipId), let index = shot.sortedClips.firstIndex(where: { $0.id == clipId }) else { return nil }
        let clip = shot.sortedClips[index]
        return ClipSnapshot(shotId: shot.id, clip: clip, index: index, takes: shot.takes(for: clip), lengths: clipLengths(of: shot.id))
    }

    /// Puts a deleted clip back where it was, with its name, length, slip and takes (the
    /// selected one selected). Returns the new clip's id.
    @discardableResult
    public func restoreClip(_ snapshot: ClipSnapshot) async -> String? {
        guard let shot = shot(snapshot.shotId) else { return nil }
        do {
            let clip = try await api.createClip(shotId: shot.id, name: snapshot.clip.name, duration: snapshot.lengths[snapshot.clip.id])
            if let offset = snapshot.clip.clipStartOffset, offset > 0 {
                try await api.updateClip(clip.id, ClipPatch(clipStartOffset: offset))
            }
            // The newest take becomes the selected one, so the selected take goes last.
            for take in snapshot.takes.sorted(by: { !$0.isSelected && $1.isSelected }) {
                guard let asset = take.asset else { continue }
                _ = try await api.addTake(shotId: shot.id, url: asset.url, thumbnailUrl: asset.thumbnailUrl, filename: asset.filename,
                                          mimeType: asset.mimeType, width: asset.width, height: asset.height, clipId: clip.id)
            }
            var order = shot.sortedClips.filter { $0.id != snapshot.clip.id }
            order.insert(clip, at: min(snapshot.index, order.count))
            for (i, c) in order.enumerated() {
                let current = c.id == clip.id ? clip.sortOrder : c.sortOrder
                let length = snapshot.lengths[c.id]
                let lengthChanged = c.id != clip.id && length.map { abs(($0) - (c.duration ?? 0)) > 0.001 } == true
                if current != i || lengthChanged {
                    try await api.updateClip(c.id, ClipPatch(duration: lengthChanged ? length : nil, sortOrder: i))
                }
            }
            await refreshScene(shot.sceneId)
            return clip.id
        } catch {
            lastError = error.localizedDescription
            await refreshScene(shot.sceneId)
            return nil
        }
    }

    /// A copy of the shot at the end of its scene: same description, dialogue, type, length
    /// and picture, with the selected take's media as its first take.
    @discardableResult
    public func duplicateShot(_ shotId: String) async -> Shot? {
        guard let source = shot(shotId) else { return nil }
        let order = (shots(in: source.sceneId).map(\.sortOrder).max() ?? -1) + 1
        do {
            var copy = try await api.createShot(sceneId: source.sceneId, name: L("shot.copyName", source.name),
                                                description: source.description, dialogue: source.dialogue,
                                                thumbnailUrl: source.thumbnailUrl, shotType: source.shotType, sortOrder: order)
            upsertLocal(copy)
            let patch = ShotPatch(cameraMovement: source.cameraMovement, duration: source.duration,
                                  priority: (source.priority ?? 0) > 0 ? source.priority : nil)
            if patch.cameraMovement != nil || patch.duration != nil || patch.priority != nil {
                let updated = try await api.updateShot(copy.id, patch)
                copy.cameraMovement = updated.cameraMovement
                copy.duration = updated.duration
                copy.priority = updated.priority
                upsertLocal(copy)
            }
            if let asset = source.selectedTake?.asset {
                _ = try await api.addTake(shotId: copy.id, url: asset.url, thumbnailUrl: asset.thumbnailUrl,
                                          filename: asset.filename, mimeType: asset.mimeType,
                                          width: asset.width, height: asset.height)
                await refreshScene(source.sceneId)
            }
            return shot(copy.id)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// The shot before or after `shotId` in film order (across scenes), for previous/next.
    public func neighbour(of shotId: String, offset: Int) -> Shot? {
        let all = allShots
        guard let index = all.firstIndex(where: { $0.id == shotId }), all.indices.contains(index + offset) else { return nil }
        return all[index + offset]
    }

    static func isVideo(_ url: String) -> Bool { APIClient.isFilmFile(url) }
}
