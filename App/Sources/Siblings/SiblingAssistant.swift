import AppKit
import Foundation
import Observation
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "siblings")

/// Flimmer's side of the sibling protocol in an open project: which siblings run (their
/// operations become Copilot tools), the "Starta Jämmer" offer, running a turn's sibling calls
/// on the selected clip (`SiblingRoundTrip`) and registering the new take as one undo step.
@MainActor
@Observable
final class SiblingAssistant {
    /// Every running sibling's operations, core and advanced.
    private(set) var catalog = SiblingCatalog()
    /// The same as a table from tool name to operation: for labels, and for the debug round
    /// trips, which run without a Copilot request.
    private(set) var tools = SiblingToolSet()
    /// The conversation's sibling tools: the latest request's offer, and the advanced
    /// operations the model asked for, kept for the rest of the conversation.
    private(set) var conversation = SiblingConversationTools()
    /// The latest request's tools (`clientTools`). A turn's calls are checked against these: a
    /// tool that did not go along is invalid, even when the sibling has it.
    var offered: SiblingToolSet { conversation.offered }
    /// How often the model asked for more tools since the user's last message.
    private(set) var moreToolsRounds = 0
    /// More than this many `more_tools` rounds for one message and Flimmer stops asking the model.
    static let maxMoreToolsRounds = 3
    /// Siblings that are installed but not running: offered "Starta …", never started unasked.
    private(set) var notRunning: [Sibling] = []
    /// What the round trip is doing right now ("Öppnar klippet i Jämmer…").
    private(set) var progress: String?
    private(set) var isRunning = false
    /// The user asked to stop the running round trip.
    private(set) var isCancelling = false
    private(set) var lastError: String?
    /// The take of the last round trip, for the agent API's report.
    private(set) var lastTake: SiblingTake?
    /// The cover of the last round trip with Glimmer.
    private(set) var lastCover: SiblingCover?
    /// Each cover's undo step on the canvas, by node id ("Använd som projektbild" joins it).
    private(set) var covers: [String: CoverHistory] = [:]

    /// The takes in the undo history. UndoManager does not retain the targets of
    /// `registerUndo(withTarget:)`, so they are kept here while the project is open.
    @ObservationIgnored private var histories: [SiblingTakeHistory] = []
    @ObservationIgnored private var current: Task<SiblingRoundTrip.Outcome, Never>?
    @ObservationIgnored let directory: SiblingDirectory
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let projectId: String
    @ObservationIgnored private let audio: TimelineAudioModel
    /// The open project: the episode, its timeline and the canvas, for Glimmer's covers.
    @ObservationIgnored weak var session: ProjectSession?

    init(api: APIClient, projectId: String, audio: TimelineAudioModel, directory: SiblingDirectory = .shared) {
        self.api = api
        self.projectId = projectId
        self.audio = audio
        self.directory = directory
    }

    /// Looks for the siblings (on 127.0.0.1 only) and loads their operations.
    func refresh() async {
        let (found, missing) = await SiblingCatalog.load(from: Sibling.others, directory: directory)
        catalog = found
        tools = found.everything
        notRunning = missing.filter(Self.isInstalled)
    }

    /// The tools for a new user message (`SiblingConversationTools`): the core operations of
    /// the siblings it concerns, each with its `more_tools`, and the advanced operations asked
    /// for earlier in the conversation while they fit. `history`: the conversation, from which
    /// those are derived after a relaunch. Throws, and offers nothing, when even the core tools
    /// do not fit the server's limits.
    func offerTools(for context: SiblingToolContext, history: [CopilotMessage]) throws(SiblingOfferError) -> [SiblingTool] {
        let set = try conversation.offer(for: context, history: history, catalog: catalog)
        moreToolsRounds = 0
        log.notice("offered \(set.count) sibling tools (\(self.conversation.offer.siblings.joined(separator: ","), privacy: .public))")
        return set.tools
    }

    /// Answers a reply's `<slug>_more_tools` calls (nil when it has none): from now on the
    /// offer has the advanced operations asked for, and the turn is sent again with them.
    /// A reply without them is noted instead: its calls to advanced operations are uses.
    func answerMoreTools(_ calls: [SiblingCall]) -> SiblingToolOffer.MoreTools? {
        guard let answer = conversation.answerMoreTools(calls, catalog: catalog) else {
            conversation.noteCalls(calls)
            return nil
        }
        moreToolsRounds += 1
        log.notice("more tools from \(answer.siblings.map(\.slug).joined(separator: ","), privacy: .public): \(answer.added.joined(separator: ","), privacy: .public)")
        return answer
    }

    /// A new conversation (the Copilot history cleared): the advanced tools asked for go.
    func resetConversation() {
        conversation.reset()
        moreToolsRounds = 0
    }

    static func isInstalled(_ sibling: Sibling) -> Bool { SiblingApps.isInstalled(sibling) }

    /// Starts the sibling app. Only from the user's click on "Starta …". The copy is chosen by
    /// `SiblingApps` (the newest build, not whichever LaunchServices would pick).
    func launch(_ sibling: Sibling) {
        // Only a copy of this build's sort (the series' shared rules); a guest without its sibling's guest is told so.
        let resolution = SiblingApps.resolution(for: sibling)
        if let notice = SiblingApps.notice(resolution, name: sibling.displayName, notInstalled: L("siblingAssistant.notInstalled", sibling.displayName)) {
            lastError = notice.text
            return
        }
        guard let url = resolution.url else { return }
        // activation: the user's press (Starta …)
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            Task { @MainActor [weak self] in
                if let error { self?.lastError = error.localizedDescription; return }
                // Give its agent API a moment to listen, then look again.
                for _ in 0..<10 {
                    try? await Task.sleep(for: .seconds(1))
                    await self?.directory.forget(sibling)
                    await self?.refresh()
                    if self?.notRunning.contains(sibling) == false { break }
                }
            }
        }
    }

    /// Runs the calls on `clip` and, when the audio came back, adds the new take to the
    /// timeline as one undo step on `undoManager`. `offered`: the tools the request that asked
    /// for these calls carried (`offered`); a call to any other tool makes the turn invalid.
    /// The debug round trips pass `tools`, since no request was made.
    /// The siblings the user has ticked "Priset är okänt – jag vill fortsätta ändå" for
    /// (`UnknownPriceConsent`, per service; the service is the sibling).
    static func unknownPriceAccepted(_ consent: UnknownPriceConsent = .shared) -> Set<String> {
        Set(Sibling.others.filter { consent.isAccepted(.sibling($0)) }.map(\.slug))
    }

    /// `unknownPriceAccepted`: the siblings (slugs) the user has said yes to an unknown price
    /// for; empty (the default) from everything that is not the user's own confirmed click.
    /// `coverStill`: the picture behind a cover when the caller named one (the agent's
    /// `backgroundNodeId`, checked by `CoverStillChoice.requested`); else it is chosen here.
    /// `coverTitle`: the project's title graphic when the caller named one (`titleNodeId`,
    /// checked by `CoverTitleChoice.requested`); else it is found here.
    func run(_ calls: [SiblingCall], offered: SiblingToolSet, clip: AudioTrack?, allowPaid: Bool,
             unknownPriceAccepted: Set<String> = [], coverStill: CoverStillRef? = nil, coverTitle: CoverStillRef? = nil,
             undoManager: UndoManager?) async -> SiblingRoundTrip.Outcome {
        isRunning = true
        lastError = nil
        defer { isRunning = false; isCancelling = false; progress = nil; current = nil }
        let api = api
        var roundTrip = SiblingRoundTrip(editing: api, projectId: projectId, directory: directory) { track in
            (try await api.downloadAudio(track), true)
        }
        if calls.contains(where: { offered.entry(forTool: $0.tool)?.sibling.slug == Sibling.glimmer.slug }) {
            roundTrip.cover = await makeCoverFlow(still: coverStill, title: coverTitle)
        }
        let tools = offered
        let finalTrip = roundTrip
        let task = Task {
            await finalTrip.run(calls, tools: tools, clip: clip, allowPaid: allowPaid, unknownPriceAccepted: unknownPriceAccepted) { [weak self] line in
                await self?.show(line)
            }
        }
        current = task
        var outcome = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        log.notice("sibling calls \(calls.map(\.tool).joined(separator: ","), privacy: .public): \(outcome.summary, privacy: .public)")
        if let take = outcome.take {
            audio.addTake(take)
            lastTake = take
            registerUndo(SiblingTakeHistory(take), on: undoManager)
            // With take groups the whole line is one group now: say which takes were muted.
            let silenced = take.group?.silenced.map(\.originalName) ?? []
            if let line = SaidText({ TakeGroups.silencedNotice(silenced) ?? "" }) as SaidText?, !line.shown.isEmpty {
                outcome.summary = outcome.summary.isEmpty ? line.shown : "\(outcome.summary) \(line.shown)"
                outcome.englishSummary = outcome.englishSummary.isEmpty ? line.english : "\(outcome.englishSummary) \(line.english)"
            }
        }
        if let cover = outcome.cover { lastCover = cover }
        if !outcome.cancelled, outcome.results.contains(where: { $0.result["status"] == "failed" }) {
            lastError = outcome.summary.isEmpty ? L("siblingAssistant.failed") : outcome.summary
            await refresh()
        }
        return outcome
    }

    /// Stops the running round trip (from the Copilot panel): a chunked upload is thrown away
    /// in the sibling, a running job cancelled there, and nothing comes back to the timeline.
    func cancel() {
        guard isRunning, let current, !isCancelling else { return }
        isCancelling = true
        progress = L("siblingAssistant.canceling")
        current.cancel()
    }

    private func show(_ line: String) { if !isCancelling { progress = line } }

    // MARK: Covers from Glimmer

    /// "Det här avsnittet" right now: the story of the selected scene, or the project.
    func episode() -> CoverEpisode? {
        guard let session else { return nil }
        return CoverEpisode.resolve(projectName: session.project.name, scenes: session.store.scenes,
                                    selectedSceneId: session.store.selectedSceneId)
    }

    /// The cover flow for this turn: the episode, its audio for Jämmer (the timeline's mix as
    /// the render makes it, else the selected clip), the still behind it (`requested`, else the
    /// image node selected on the canvas, else the story's first still, else the project's
    /// picture: `CoverStillChoice`; its bytes from the project's own server), the project's
    /// title graphic (`requestedTitle`, else an image node named title, titel or logo, or in a
    /// frame named so, nearest the canvas's origin: `CoverTitleChoice`; from the same server)
    /// and the import onto the canvas.
    private func makeCoverFlow(still requested: CoverStillRef? = nil, title requestedTitle: CoverStillRef? = nil) async -> SiblingCoverFlow? {
        guard let session, let episode = episode() else { return nil }
        if audio.tracks.isEmpty { try? await audio.load(api: api, projectId: projectId) }
        let store = session.store
        let sceneIds = Set(episode.sceneIds)
        let shots = store.scenes.filter { sceneIds.contains($0.id) }.flatMap { store.shots(in: $0.id) }
        let layout = TimelineLayout(shots: shots, tracks: TimelineLayout.visibleClips(audio.tracks, sceneIds: sceneIds), lanes: audio.lanes)
        let audible = EpisodeAudioMix.audible(layout, mix: audio.mix)
        let selected = audio.selected
        let api = api
        let episodeAudio: @Sendable () async throws -> Data? = {
            if !audible.isEmpty {
                var files: [URL] = []
                defer { for f in files { try? FileManager.default.removeItem(at: f) } }
                do {
                    for item in audible { files.append(try await api.downloadAudio(item.track)) }
                    let clips = zip(audible, files).map { item, file in
                        EpisodeAudioMix.Clip(file: file, track: item.track, start: item.start, trackVolume: item.trackVolume)
                    }
                    return try EpisodeAudioMix.wav24(clips).data
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    Logger(subsystem: "com.brattoo.flimmer", category: "siblings").error("episode mix failed, using the selected clip: \(error.localizedDescription, privacy: .public)")
                }
            }
            guard let selected else { return nil }
            let source = try await api.downloadAudio(selected)
            defer { try? FileManager.default.removeItem(at: source) }
            return try ClipAudio.wav24(source: source, start: selected.startTime, end: selected.trimEnd).data
        }
        var flow = SiblingCoverFlow(directory: directory, episode: episode, episodeAudio: episodeAudio) { [weak self] image, fileName, episode in
            guard let self else { throw CancellationError() }
            return try await self.placeCover(image, fileName: fileName, episode: episode)
        }
        let stillRef = requested ?? CoverStillChoice.automatic(selection: session.canvas.selection, nodes: session.canvas.nodesByID,
                                                               storyShots: shots, projectImage: session.project.thumbnailUrl)
        if let stillRef {
            // From the project's own server, through the authenticated media request (block F).
            flow.still = CoverStillSource(ref: stillRef) { try await api.downloadCoverStill(stillRef.path) }
        }
        if let titleRef = requestedTitle ?? CoverTitleChoice.automatic(nodes: session.canvas.nodesByID) {
            flow.title = CoverStillSource(ref: titleRef) { try await api.downloadCoverStill(titleRef.path) }
        }
        return flow
    }

    /// Uploads the cover and puts it on the canvas next to the story's scenes: one undo step.
    private func placeCover(_ image: CoverImage, fileName: String, episode: CoverEpisode) async throws -> (url: String, assetId: String?, nodeId: String) {
        guard let session else { throw CancellationError() }
        let sceneIds = Set(episode.sceneIds)
        let shots = session.store.scenes.filter { sceneIds.contains($0.id) }.flatMap { session.store.shots(in: $0.id) }
        var media = Set(shots.compactMap(\.thumbnailUrl))
        for shot in shots {
            for take in shot.takes ?? [] { media.formUnion([take.asset?.url, take.asset?.thumbnailUrl].compactMap { $0 }) }
        }
        let clips = Set(audio.tracks.filter { $0.sceneId.map(sceneIds.contains) ?? false }.map(\.id))
        let history = try await CoverImporter.importCover(image, fileName: fileName, editing: api, canvas: session.canvas,
                                                          workspaceId: session.project.workspaceId, projectId: projectId,
                                                          storyMediaURLs: media, storyAudioTrackIds: clips)
        history.onError = { [weak self] message in self?.lastError = L("siblingAssistant.coverError", message) }
        covers[history.nodeId] = history
        return (history.url, history.assetId, history.nodeId)
    }

    /// "Använd som projektbild" for a cover: part of the cover's undo step.
    @discardableResult
    func useCoverAsProjectImage(_ nodeId: String) async -> Bool {
        guard let history = covers[nodeId] else { return false }
        do {
            try await history.useAsProjectImage()
            return true
        } catch {
            lastError = L("project.error.image", error.localizedDescription)
            return false
        }
    }

    // MARK: Undo

    /// The whole import (upload, new track, muting the original) is one step: undo takes the
    /// new track off the timeline (deleting it on the server) and unmutes the original; redo
    /// uploads the same audio again. Each waits for the one before it. The take comes back
    /// long after any event, so it is a step of its own (`separateStep`): it never joins a
    /// change registered just before it (another round trip, a timeline edit that finished).
    /// The round trip's undo step: "Jämmer-take" / "Jämmer Take" (GLOSSARY: take, never "tagning").
    static var takeStepName: String { L("siblingAssistant.takeStep", Sibling.jammer.displayName) }

    private func registerUndo(_ history: SiblingTakeHistory, on undoManager: UndoManager?) {
        guard let undoManager else { return }
        histories.append(history)
        let name = Self.takeStepName
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: history) { [weak self] history in
                MainActor.assumeIsolated { self?.undo(history, undoManager: undoManager) }
            }
            undoManager.setActionName(name)
        }
    }

    private func undo(_ history: SiblingTakeHistory, undoManager: UndoManager) {
        undoManager.registerUndo(withTarget: history) { [weak self] history in
            MainActor.assumeIsolated { self?.redo(history, undoManager: undoManager) }
        }
        undoManager.setActionName(Self.takeStepName)
        UndoMenu.stepRegistered()   // the Edit menu's Redo/Undo once this step is done
        let previous = history.pending
        let api = api
        history.pending = Task { [weak self] in
            await previous?.value
            let take = history.take
            self?.audio.removeTake(take)
            do { try await take.undo(api) } catch let e where e.isTakeGroupStale {
                // Someone changed the take group since: nothing was written, and the step goes.
                undoManager.removeAllActions(withTarget: history)
                UndoMenu.stepRegistered()
                self?.lastError = TakeGroups.staleNotice(Self.takeStepName)
                await self?.reloadTimeline()
            } catch {
                self?.lastError = L("siblingAssistant.undoFailed", Sibling.jammer.displayName, error.localizedDescription)
                await self?.reloadTimeline()
            }
        }
    }

    private func redo(_ history: SiblingTakeHistory, undoManager: UndoManager) {
        undoManager.registerUndo(withTarget: history) { [weak self] history in
            MainActor.assumeIsolated { self?.undo(history, undoManager: undoManager) }
        }
        undoManager.setActionName(Self.takeStepName)
        UndoMenu.stepRegistered()   // the Edit menu's Redo/Undo once this step is done
        let previous = history.pending
        let api = api
        history.pending = Task { [weak self] in
            await previous?.value
            do {
                let again = try await history.take.redo(api)
                history.take = again
                self?.audio.addTake(again)
                self?.lastTake = again
            } catch {
                self?.lastError = L("siblingAssistant.redoFailed", Sibling.jammer.displayName, error.localizedDescription)
                await self?.reloadTimeline()
            }
        }
    }

    private func reloadTimeline() async {
        try? await audio.load(api: api, projectId: projectId)
    }
}

/// One round trip's take in the undo history; redo replaces it (the new track gets a new id).
@MainActor
final class SiblingTakeHistory {
    var take: SiblingTake
    var pending: Task<Void, Never>?
    init(_ take: SiblingTake) { self.take = take }
}
