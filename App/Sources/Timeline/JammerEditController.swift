import SwiftUI
import AppKit
import Observation
import SparkKit
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "siblings")

/// "Redigera i Jämmer" (the series' shared rules, a linked file) for timeline audio clips.
///
/// The clip's audio file is downloaded from the server (free) into Flimmer's own temporary
/// folder as WAV, AIFF or FLAC (`JammerEdit.prepareWorkingCopy`) and opened in Jämmer through
/// LaunchServices, so Jämmer sees it came from Flimmer and edits it in linked mode: ⌘S there
/// writes back into the same file, in place. Each save that is a whole audio file
/// (`LinkedAudioFile.isComplete`, after a pause of about 0.5 s) becomes a new take of the clip
/// (`LinkedAudioTakes`): uploaded with the free audio upload, placed like the original, with
/// the original muted, replacing the link's previous take; one undo step per save.
///
/// The link stops (and the working copy is deleted) on "Sluta redigera i Jämmer", when the
/// clip leaves the timeline and when the project closes. Its takes and their undo steps stay
/// until the project closes. Nothing here costs anything.
@MainActor
@Observable
final class JammerEditController {
    struct Link: Identifiable {
        let clipId: String
        let edit: LinkedAudioEdit
        var status: String
        var id: String { clipId }
    }

    let app: LinkedEditorApp = .jammer
    /// By the original clip's id.
    private(set) var links: [String: Link] = [:]
    /// Latest status line ("Laddar upp…", errors) for the project subtitle.
    private(set) var message: String? { didSet { if message != oldValue, settingNotice == false { messageKind = nil } } }
    @ObservationIgnored private var settingNotice = false
    /// The message is a state (`StatusLabel`): no copy of Jämmer's sort to open. Nil: a plain line.
    private(set) var messageKind: StatusKind?
    /// A link ended and its working copy was kept: it holds work that never came back.
    @ObservationIgnored var onCopyKept: (() -> Void)?

    @ObservationIgnored private weak var session: ProjectSession?
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let projectId: String
    @ObservationIgnored private let audio: TimelineAudioModel
    /// Takes of links that ended: their undo steps still need them.
    @ObservationIgnored private var ended: [LinkedAudioTakes] = []
    @ObservationIgnored private var watchingClips = false
    /// Whether Jämmer is installed, looked up at most every few seconds (menus ask often).
    @ObservationIgnored private var availability: (at: Date, offered: Bool)?

    init(session: ProjectSession) {
        self.session = session
        api = session.api
        projectId = session.project.id
        audio = session.timelineAudio
    }

    /// Whether the menus offer it (`LinkedEditorApp.offers`): a copy of this build's sort, or
    /// something to tell about it.
    var isAvailable: Bool {
        if let availability, Date().timeIntervalSince(availability.at) < 5 { return availability.offered }
        let offered = LinkedEditorApp.offers(app.resolution)
        availability = (Date(), offered)
        return offered
    }

    /// The copy to open in; nil after saying why there is none (`StatusLabel`).
    private func appURLOrSay() -> URL? {
        let resolution = app.resolution
        if let notice = SiblingApps.notice(resolution, name: app.name, notInstalled: L("jammerEdit.notInstalled", app.name)) {
            settingNotice = true
            message = notice.text
            messageKind = notice.kind
            settingNotice = false
            return nil
        }
        return resolution.url
    }

    /// The link that `clipId` belongs to: its original, or the link's live take.
    func link(for clipId: String) -> Link? {
        links[clipId] ?? links.values.first { $0.edit.covers(clipId) }
    }

    func isLinked(_ clipId: String) -> Bool { link(for: clipId) != nil }

    func edit(_ clip: AudioTrack, undoManager: UndoManager?) {
        if let existing = link(for: clip.id) {
            open(existing.edit.file, clipId: existing.clipId)
            return
        }
        guard let appURL = appURLOrSay() else { return }
        guard session?.canEdit == true, let source = api.resolveMediaURL(clip.url) else { return }
        message = L("jammerEdit.preparing", app.name)
        let clipId = clip.id, api = api, projectId = projectId, name = SiblingRoundTrip.clipName(clip)
        let comment = clip.clonedVoice?.note
        Task {
            do {
                let file = try await JammerEdit.prepareWorkingCopy(clipId: clipId, from: source, name: name, comment: comment)
                // On disk from now on: what this copy is, and after each upload what has come back.
                try LinkedEditStore.begin(file: file, projectId: projectId, editor: .jammer, kind: .audio, clipId: clipId, originalName: name)
                let edit = LinkedAudioEdit(clip: audio.track(clipId) ?? clip, file: file, projectId: projectId, editing: api,
                                           undoManager: undoManager, onEvent: { [weak self] event in
                    await self?.handle(event, clipId: clipId)
                })
                wire(edit.takes, clipId: clipId)
                try await edit.start(debounce: app.debounce)
                links[clipId] = Link(clipId: clipId, edit: edit, status: L("jammerEdit.status.open", app.name))
                watchClips()
                open(file, clipId: clipId, app: appURL)
            } catch {
                message = L("jammerEdit.openFailed", app.name, UserFacingError.message(for: error))
            }
        }
    }

    /// The takes of `clipId` follow the timeline and show on it (a link's, or an unreturned
    /// edit's that is fetched in).
    func wire(_ takes: LinkedAudioTakes, clipId: String) {
        let audio = audio, api = api, projectId = projectId
        takes.currentOriginal = { audio.track(clipId) }
        takes.isOnTimeline = { audio.track($0) != nil }
        takes.namesOnTimeline = { audio.tracks.map(SiblingRoundTrip.clipName) }
        takes.onUpdate = { [weak self] update in
            self?.audio.apply(update)
            // With take groups the line is one group: say which takes the save muted.
            if let line = TakeGroups.silencedNotice(update.silenced) { self?.message = line }
        }
        takes.onError = { [weak self] message in
            self?.message = message
            Task { try? await self?.audio.load(api: api, projectId: projectId) }
        }
    }

    /// Takes that came some other way than a live link (an unreturned edit fetched in): their
    /// undo steps need them until the project closes.
    func keep(_ takes: LinkedAudioTakes) { ended.append(takes) }

    private func open(_ file: URL, clipId: String, app appURL: URL? = nil) {
        guard let appURL = appURL ?? appURLOrSay() else { return }
        let config = NSWorkspace.OpenConfiguration()
        // activation: the user's press (Redigera i Jämmer, or the same working copy again)
        config.activates = true
        let name = app.name
        log.notice("opening a linked clip in \(appURL.path, privacy: .public)")
        NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: config) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.message = L("jammerEdit.appFailed", name, error.localizedDescription)
                    self.unlink(clipId)
                } else {
                    self.message = L("jammerEdit.opened", name)
                }
            }
        }
    }

    private func handle(_ event: ExternalEditLink.Event, clipId: String) {
        guard links[clipId] != nil else { return }
        switch event {
        case .uploading:
            links[clipId]?.status = L("jammerEdit.status.uploading")
            message = L("jammerEdit.uploading", app.name)
        case .updated:
            let n = links[clipId]?.edit.takes.swaps.count ?? 0
            links[clipId]?.status = L("jammerEdit.status.newTake", count: n, Date().formatted(date: .omitted, time: .shortened), app.name)
            message = nil
        case .skipped(.notCompleteAudio), .skipped(.notAnImage):
            links[clipId]?.status = L("jammerEdit.status.waiting", app.name)
        case .skipped(.unchanged):
            break
        case .failed(let error):
            links[clipId]?.status = L("jammerEdit.status.uploadFailed")
            message = "\(app.name): \(UserFacingError.message(for: "\(error)"))"
        }
    }

    /// Stops watching and deletes the working copy (Jämmer may still have it open; its next
    /// ⌘S then fails there instead of coming back). The takes stay, with their undo steps.
    func unlink(_ clipId: String) {
        guard let id = link(for: clipId)?.clipId, let link = links.removeValue(forKey: id) else { return }
        ended.append(link.edit.takes)
        Task { if await link.edit.unlink() { onCopyKept?() } }
    }

    func unlinkAll() {
        for id in Array(links.keys) { unlink(id) }
    }

    /// The project closes: every link stops and the takes' undo steps go.
    ///
    /// A save that is being uploaded right now still becomes a take on the server and is
    /// recorded as come back (`ExternalEditLink`); it registers no undo step, since the
    /// history it would go into is the closed project's.
    func tearDown() {
        unlinkAll()
        for takes in ended {
            takes.forgetUndo()
            takes.undoManager = nil
        }
        ended.removeAll()
    }

    /// Unlinks clips that left the timeline (deleted here or by a collaborator), for as long as
    /// anything is linked.
    private func watchClips() {
        guard !watchingClips else { return }
        watchingClips = true
        withObservationTracking {
            _ = audio.tracks.map(\.id)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.watchingClips = false
                self.pruneDeletedClips()
                if !self.links.isEmpty { self.watchClips() }
            }
        }
    }

    func pruneDeletedClips() {
        for id in Array(links.keys) where audio.track(id) == nil {
            log.notice("a clip linked to Jämmer left the timeline: unlinking")   // i18n:ok the log, in English
            unlink(id)
        }
    }
}
