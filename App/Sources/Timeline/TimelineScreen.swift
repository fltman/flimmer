import SwiftUI
import AVKit
import UniformTypeIdentifiers
import SparkKit

/// NLE-style timeline for the story of the selected scene: preview, scene row, video track of
/// shots and their clips, audio tracks with waveforms, playback, mixing, render and NLE export.
///
/// Audio tracks are saved on the server and shared: name, order, mute (M), lock and volume;
/// mute and volume also apply to the render. Solo (S) is local to this user and Mac and only
/// changes what the preview plays.
///
/// Every edit is saved on the server and is one step in the window's undo history (⌘Z,
/// ⇧⌘Z); the history belongs to the timeline and is forgotten when it closes.
struct TimelineScreen: View {
    let session: ProjectSession
    @Environment(AppSession.self) private var app
    @Environment(InspectorContext.self) private var inspector
    /// The Shots history (`ProjectUndoScopes.shots`): the timeline's steps, which the storyboard
    /// and the shot list share; the timeline forgets its own audio steps when it closes.
    private var undoManager: UndoManager? { session.undo.shots }
    /// Read only (never changed): with Reduce Motion on, a track's height changes at once when a
    /// take group is expanded or collapsed, without an animation.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The playhead and playback live in the session (`TimelineTransport`), so an
    /// agent's `timeline.seek` moves this one, and it stays between mode switches.
    private var transport: TimelineTransport { session.timeline }
    private var playhead: Double {
        get { transport.playhead }
        nonmutating set { transport.playhead = newValue }
    }
    private var isPlaying: Bool {
        get { transport.isPlaying }
        nonmutating set { transport.isPlaying = newValue }
    }
    /// The viewer under the flash rule (`ViewerPace`): at most three changes of picture
    /// a second, a shorter clip skipped. The playhead, the sound and the export are not changed.
    @State private var viewerPace = ViewerPace<String>()
    /// While the viewer holds a clip the playhead has left: the last moment that clip was under it.
    @State private var viewerHeld: Double?
    @State private var viewerLive: Double = 0
    @AppStorage("timelineZoom") private var pixelsPerSecond: Double = TimelineLayout.defaultPixelsPerSecond
    /// The sound embedded in video takes (lipsync results). On by default.
    @AppStorage("timelineVideoAudioMuted") private var videoAudioMuted = false
    @AppStorage("timelineFollowPlayhead") private var followPlayhead = true
    @AppStorage("timelineSnapping") private var snapping = true
    /// The clips, which one is selected and which are muted live in the session, so the
    /// Copilot and the agent API see them (sibling tools act on the selected clip).
    private var audio: TimelineAudioModel { session.timelineAudio }
    private var tracks: [AudioTrack] {
        get { audio.tracks }
        nonmutating set { audio.tracks = newValue }
    }
    /// Audio clips silenced in the preview (never in the render). Kept on this Mac per project.
    private var mutedTracks: Set<String> {
        get { audio.mutedTracks }
        nonmutating set { audio.mutedTracks = newValue }
    }
    /// The timeline's tracks (rows) in order.
    private var lanes: [TimelineTrack] {
        get { audio.lanes }
        nonmutating set { audio.lanes = newValue }
    }
    @State private var error: String?
    /// A short note that is not an error (a clip placed in the nearest free spot).
    @State private var notice: String?
    /// What the note is (`StatusKind`): information, or a warning (a take group's undo that
    /// someone else's change made impossible).
    @State private var noticeKind: StatusKind = .info
    @State private var dropTargeted = false
    @State private var playback = TimelinePlayback()
    @State private var renderJob = TimelineRenderJob()
    @State private var showRender = false
    @State private var importingAudio = false
    /// The timeline's own steps, on the project's shared queue (`ProjectSession.editQueue`):
    /// forgotten when the timeline closes.
    private var history: EditHistory { session.timelineHistory }
    /// ⌥↑ / ⌥↓ pressed in a row: each press shows at once, and the series is ONE step
    /// ("Byt aktiv take") once the presses stop (`QuietCommit`).
    @State private var takeRunSlot = QuietCommitSlot<String, TimelineTakeStep>()
    private var takeRun: QuietCommit<String, TimelineTakeStep> {
        takeRunSlot { QuietCommit(delay: .milliseconds(600)) { _, before, after in activateTake(after.takeId, in: before.group) } }
    }
    /// Audio clips that got a new id when they were uploaded again by an undo or redo.
    private var aliases: EditRef<[String: String]> { session.shotEditor.clipAliases }
    /// Tracks that got a new id when an undo or redo made them again.
    private var trackAliases: EditRef<[String: String]> { session.shotEditor.trackAliases }
    /// Clip → the track it is being dragged to.
    @State private var audioTrackDrag: [String: String] = [:]
    @State private var trackVolumeDrag: [String: Double] = [:]
    @State private var renamingTrack: String?
    @State private var trackNameDraft = ""
    @FocusState private var renameFocused: Bool
    @State private var removingTrack: TimelineTrack?
    @State private var trackMove: TrackMove?
    @State private var sceneMove: SceneMove?
    @State private var selectedAudio: Set<String> = []
    /// Live drag overrides so dragging doesn't wait for the server.
    @State private var shotDurationDrag: [String: Double] = [:]
    @State private var shotMove: ShotMove?
    @State private var audioStartDrag: [String: Double] = [:]
    @State private var audioTrimDrag: [String: TrimDrag] = [:]
    @State private var fadeDrag: [String: FadeDrag] = [:]
    @State private var clipDurationDrag: [String: [Double]] = [:]
    @State private var slipDrag: [String: Double] = [:]
    /// Lengths of source videos (URL → seconds), for keeping a slip inside the source.
    @State private var mediaDurations: [String: Double] = [:]
    /// Bumped when the app has read whether more of the timeline's films are HDR
    /// (`HDRVideo.kind(of:)`): their marks are drawn again.
    @State private var hdrRead = 0
    @State private var editingAudio: String?
    /// The clip whose take group's "Takes…" chooser is open (its AX action, for VoiceOver: the
    /// context menu's Takes ▸ opens only with a ctrl-click, and AppKit gives the clip no AXShowMenu).
    @State private var choosingTakes: String?
    // Scrolling: follow the playhead, ⌘-scroll to zoom.
    @State private var scrollPosition = ScrollPosition()
    @State private var visibleRect: CGRect = .zero
    @State private var hoveringTracks = false
    @State private var scrollMonitor: Any?
    @State private var keyMonitor: Any?
    @State private var clickMonitor: Any?
    /// The window the timeline is in, so its keys only act there.
    @State private var home = WeakWindow()

    struct TrimDrag: Equatable { var start: Double; var end: Double }
    struct FadeDrag: Equatable { var fadeIn: Double; var fadeOut: Double }
    struct ShotMove: Equatable { var id: String; var dx: Double }
    struct TrackMove: Equatable { var id: String; var dy: Double }
    struct SceneMove: Equatable { var id: String; var dx: Double }

    private var storyScenes: [ProjectStore.SceneRef] {
        let store = session.store
        let storyId = store.scenes.first { $0.id == store.selectedSceneId }?.story.id ?? store.scenes.first?.story.id
        return store.scenes.filter { $0.story.id == storyId }
    }

    private var storyShots: [Shot] { storyScenes.flatMap { session.store.shots(in: $0.id) } }

    /// Snapping distance: a few pixels at the current zoom.
    private var snapTolerance: Double { 8 / pixelsPerSecond }

    private var timelineTracks: [AudioTrack] {
        TimelineLayout.visibleClips(tracks, sceneIds: Set(storyScenes.map(\.id)))
    }

    /// The clips drawn: of a collapsed take group only its active take (or its newest).
    private var shownTracks: [AudioTrack] {
        TakeGroups.visible(timelineTracks, collapsed: audio.collapsed, groups: audio.groups)
    }

    /// The take groups shown expanded: each member gets a row of its own in its track
    /// (`ExpandedTakeRows`), so the members never lie on top of each other.
    private var expandedGroups: [TakeGroup] { audio.groups.filter { !audio.collapsed.contains($0.id) } }

    /// The timeline as saved, without the drags in progress. Every clip, a collapsed group's
    /// hidden takes too: room in a track is found among all of them. The rows are those drawn
    /// (expanded groups included), so a drag counts rows as the user sees them.
    private var savedLayout: TimelineLayout {
        TimelineLayout(shots: storyShots, tracks: timelineTracks, lanes: lanes, expanded: expandedGroups)
    }

    private var layout: TimelineLayout {
        let shots = storyShots.map { shot -> Shot in
            var s = shot
            if let d = shotDurationDrag[shot.id] { s.duration = d }
            return s
        }
        let visible = shownTracks.map { track -> AudioTrack in
            var t = track
            if let trim = audioTrimDrag[track.id] { t.apply(track.trimmed(start: trim.start, end: trim.end)) }
            if let fades = fadeDrag[track.id] { t.fadeIn = fades.fadeIn; t.fadeOut = fades.fadeOut }
            if let start = audioStartDrag[track.id] {
                t.linkedShotId = nil      // preview at the dragged absolute position
                t.timelineOffset = start
            }
            if let lane = audioTrackDrag[track.id] { t.trackId = lane }
            return t
        }
        let rows = lanes.map { lane -> TimelineTrack in
            var l = lane
            if let v = trackVolumeDrag[lane.id] { l.volume = v }
            return l
        }
        return TimelineLayout(shots: shots, tracks: visible, lanes: rows, expanded: expandedGroups)
    }

    /// What the preview plays: track mute, solo and volume, and the clips' own mutes.
    private var mix: TimelineMix { TimelineMix(tracks: layout.lanes, soloed: audio.soloed, mutedClips: mutedTracks) }

    var body: some View {
        let layout = layout
        VStack(spacing: 0) {
            preview(layout)
                .onChange(of: playhead, initial: true) { paceViewer(at: playhead) }
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
                .background(Color.viewerBackground)
                .overlay(alignment: .bottom) { GenerationJobsStrip(coordinator: session.generation, prompt: session.prompt).padding(10) }
            transport(layout)
            Divider()
            ScrollView([.horizontal, .vertical]) {
                tracksView(layout)
                    .padding(.vertical, 8)
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in visibleRect = rect }
            .onHover { hoveringTracks = $0 }
            .frame(minHeight: 180, idealHeight: 260)
            .background(Color(nsColor: .underPageBackgroundColor))
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Color.sparkAccent, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                        .overlay { Label(L("timeline.drop"), systemImage: "waveform").font(.headline)
                            .padding(8).background(.thinMaterial, in: .capsule) }
                }
            }
            // action: timeline.slappLjudfilerPaSparen
            .dropDestination(for: URL.self) { urls, location in
                // Dropped where the pointer is (the track area scrolls; the header is fixed).
                let x = location.x + visibleRect.minX - Self.headerWidth
                upload(urls, at: max(0, x / pixelsPerSecond))
                return true
            } isTargeted: { dropTargeted = $0 }
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    // action: timeline.renderaVideo
                    Button(L("timeline.renderVideo"), systemImage: "film") { showRender = true }
                        .accessibilityIdentifier("timeline.render")
                    Divider()
                    ForEach(TimelineExportFormat.allCases) { format in
                        // action: timeline.exporteraFcpxmlEdlDavinciResolve
                        Button(format.title) { export(format) }
                            .accessibilityIdentifier("timeline.export.\(format.rawValue)")
                    }
                    // The same FCPXML with its media beside it, as a zip (Arkiv › Exportera).
                    // action: timeline.exporteraFinalCutPaket
                    Button(L("timeline.exportPackage"), systemImage: WorkflowCommand.exportFinalCutPackage.icon) {
                        session.exportFinalCutPackage()
                    }
                    .accessibilityIdentifier("timeline.exportPackage")
                    // The story's subtitles from its transcripts (clips and films), in the story's time.
                    Menu(L("timeline.exportSubtitles"), systemImage: "captions.bubble") {
                        // action: timeline.berattelsensUndertexterSrtVtt
                        Button(L("transcript.export.srt")) { exportStorySubtitles(.srt) }
                            .accessibilityIdentifier("timeline.exportSubtitles.srt")
                        // action: timeline.berattelsensUndertexterSrtVtt
                        Button(L("transcript.export.vtt")) { exportStorySubtitles(.vtt) }
                            .accessibilityIdentifier("timeline.exportSubtitles.vtt")
                    }
                    .help(L("timeline.exportSubtitles.help"))
                    .accessibilityIdentifier("timeline.exportSubtitles")
                } label: {
                    if let badge = renderJob.badge {
                        Label(L("timeline.export.badge", badge), systemImage: "square.and.arrow.up")
                    } else {
                        Label(L("commandGroup.export"), systemImage: "square.and.arrow.up")
                    }
                }
                .help(renderJob.badge.map { L("timeline.export.help.rendering", $0) } ?? L("timeline.export.help"))
                .accessibilityIdentifier("timeline.export")
            }
        }
        // The window, and the Tidslinje menu's commands, the timeline's exports and ⌘+ ⌘− ⌘0
        // (SparkKit CommandRegistry), published from the same view.
        .background { TimelineCommandsPublisher(home: home, commands: commands, transport: transport, rate: rate, reveal: reveal) }
        .task { loadLocalState(); await loadTracks() }
        .task { await renderJob.listen(to: session.serverEvents(), projectId: session.project.id) }
        .task { await followAudioChanges() }
        .onAppear { installScrollZoom(); installKeys() }
        .onDisappear {
            playback.stop(); isPlaying = false
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            scrollMonitor = nil
            keyMonitor = nil
            clickMonitor = nil
            takeRunSlot.flush()
            history.clear(undoManager)
        }
        .onChange(of: playhead) { _, t in follow(t, layout: layout) }
        .onChange(of: videoAudioMuted) { _, muted in playback.setVideoMuted(muted) }
        .onChange(of: mutedTracks) { _, _ in saveMutes() }
        .onChange(of: audio.soloed) { _, soloed in TimelineSolo.save(soloed, projectId: session.project.id) }
        .onChange(of: mix) { _, mix in playback.setMix(mix) }
        .onChange(of: audio.selectedId) { _, id in
            // Selected elsewhere (a sibling take selects its new clip).
            if let id, !selectedAudio.contains(id) { selectedAudio = [id] }
        }
        .onChange(of: selectedAudio) { _, ids in
            if let current = audio.selectedId, !ids.contains(current) { audio.selectedId = ids.first }
        }
        .appSheet(isPresented: $showRender) {
            // Clips of muted tracks stay out of the film; solo and clip mutes are preview-only.
            TimelineRenderSheet(session: session, job: renderJob, sceneIds: storyScenes.map(\.id),
                                tracks: layout.audio.map(\.track), otherTrackIds: tracks.map(\.id),
                                muted: Set(layout.audio.filter { !mix.render.isAudible(track: $0.track.trackId) }.map(\.id)),
                                duration: layout.duration, layout: layout,
                                sceneName: { session.store.sceneName($0) },
                                hdrClips: hdrClipCount(layout))
        }
        .confirmationDialog(L("timeline.track.delete.title", removingTrack?.name ?? ""), isPresented: Binding(
            get: { removingTrack != nil }, set: { if !$0 { removingTrack = nil } }), presenting: removingTrack) { track in
            ForEach(lanes.filter { $0.id != track.id }) { target in
                // action: timeline.taBortSparOchFlytta
                Button(L("timeline.track.delete.moveTo", target.name)) { removeTrack(track, moveClipsTo: target.id) }
                    .disabled(target.locked)
            }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { track in
            let count = clips(in: track.id).count
            Text(L("timeline.track.delete.message", count: count))
        }
        // action: timeline.laggTillLjudFilvaljaren
        .fileImporter(isPresented: $importingAudio, allowedContentTypes: Self.audioContentTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { upload(urls, at: playhead, securityScoped: true) }
        }
    }

    static let audioContentTypes: [UTType] = APIClient.audioTypes.keys.sorted().compactMap { UTType(filenameExtension: $0) } + [.audio]

    // MARK: Preview & transport

    /// The viewer's picture for the playhead under the flash rule: the clip under it once the last
    /// change is a third of a second old, else the clip shown, held still at its last moment. Not
    /// ticking (paused), the due clip is shown when the hold is over.
    private func paceViewer(at t: Double) {
        let layout = self.layout
        let due = layout.viewerKey(at: t)
        let now = ProcessInfo.processInfo.systemUptime
        if viewerPace.show(due, at: now) == due {
            viewerLive = t
            viewerHeld = nil
        } else {
            viewerHeld = viewerLive
            if !isPlaying {
                let wait = viewerPace.wait(at: now)
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(wait))
                    paceViewer(at: playhead)
                }
            }
        }
    }

    @ViewBuilder
    private func preview(_ layout: TimelineLayout) -> some View {
        // The moment the viewer shows: the playhead, or a clip held by the flash rule.
        let playhead = viewerHeld ?? self.playhead
        let held = viewerHeld != nil
        if let entry = layout.shot(at: playhead) {
            let segment = entry.segment(at: playhead)
            // The clip's take, or for a shot's first clip without one the shot's own picture
            // (the same rule the playback's film cues are made by).
            if let gone = (segment?.take ?? (entry.shot.hasMultipleClips ? nil : entry.shot.selectedTake))?.asset.flatMap({ session.missingMedia.availability(of: $0) }) {
                // The take's file is not on the server: say so instead of playing black.
                MissingMediaPlaceholder(availability: gone, isVideo: (segment?.take ?? entry.shot.selectedTake)?.isVideo ?? false,
                                        resolveURL: { app.api.resolveMediaURL($0) })
            } else if let path = TimelineLayout.picturePath(of: segment, in: entry.shot), let url = app.api.resolveMediaURL(path) {
                if ImagePipeline.isVideo(url) {
                    let offset = (segment?.sourceOffset ?? 0) + playhead - entry.start - (segment?.start ?? 0)
                    // (Arguments in this order: the film that waits is asked for after the
                    // preview's own, which at a cut is the one that was waiting.)
                    PlayerView(player: playback.videoPlayer(for: url, at: offset, playing: isPlaying && !held, muted: videoAudioMuted),
                               next: playback.preparedPlayer, controls: .none)
                        .allowsHitTesting(false)
                } else {
                    AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                }
            } else if let segment, entry.shot.hasMultipleClips {
                ContentUnavailableView(L("timeline.viewer.noTake.title", segment.label), systemImage: "rectangle.dashed",
                                       description: Text(L("timeline.viewer.noTake.text")))
            } else {
                // No picture yet: the render shows black here too.
                VStack(spacing: 6) {
                    Text(entry.shot.name).font(.title)
                    Text(L("timeline.viewer.noTake")).font(.callout)
                }
                .foregroundStyle(.secondary)
            }
        } else {
            ContentUnavailableView(L("timeline.empty"), systemImage: "film",
                                   description: Text(L("timeline.empty.text")))
        }
    }

    /// The project's frame rate: timecode, frame stepping, the ruler's frame ticks and the
    /// frame grid shot lengths snap to. Changes at once when anyone changes the project's.
    private var rate: FrameRate { session.store.format.rate }

    /// What the timecode shows, for the tooltip.
    private var timecodeHelp: String {
        rate.isNTSC ? L("timeline.timecode.help.nonDrop", rate.title, Localization.number(Double(rate.timebase)))
                    : L("timeline.timecode.help", rate.title)
    }

    private func transport(_ layout: TimelineLayout) -> some View {
        HStack(spacing: 12) {
            // action: timeline.spelaPausaMellanslag
            Button { togglePlay() } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill").minimumHitTarget()
            }
            .keyboardShortcut(KeyboardShortcut(TimelineKeys.playPause))
            .disabled(layout.duration == 0)
            .accessibilityLabel(isPlaying ? L("canvas.menu.pause") : L("timeline.play"))
            .accessibilityIdentifier("timeline.play")
            .help(isPlaying ? L("timeline.pause.help") : L("timeline.play.help"))
            // action: timeline.tillBorjan
            Button { seek(0) } label: { Image(systemName: "backward.end.fill").minimumHitTarget() }
                .accessibilityLabel(L("timeline.toStart"))
                .accessibilityIdentifier("timeline.toStart")
                .help(L("timeline.toStart.help"))
            Text("\(Timecode.frames(playhead, rate: rate)) / \(Timecode.frames(layout.duration, rate: rate))")
                .font(.callout.monospacedDigit())
                .fixedSize()
                .help(timecodeHelp)
                .accessibilityLabel(L("timeline.timecode"))
                .accessibilityValue(L("timeline.timecode.spoken", Timecode.frames(playhead, rate: rate), Timecode.frames(layout.duration, rate: rate), rate.spoken))
                .accessibilityIdentifier("timeline.timecode")
            Text(rate.label)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help(L("timeline.frameRate.help", rate.title))
                .accessibilityLabel(L("timeline.frameRate"))
                .accessibilityValue(rate.spoken)
                .accessibilityIdentifier("timeline.frameRate")
            if let entry = layout.shot(at: playhead) {
                let label = entry.shot.hasMultipleClips ? entry.segment(at: playhead).map { " · \($0.label)" } ?? "" : ""
                Text(entry.shot.name + label).foregroundStyle(.secondary).lineLimit(1)
                    .layoutPriority(-1)
            }
            // ⌘B is Tidslinje › Dela vid spelhuvudet's (the menu bar owns the key).
            // action: timeline.delaBKlippEllerShot
            Button { splitAtPlayhead() } label: { Image(systemName: "scissors").minimumHitTarget() }
                .disabled(!session.canEdit || (splitTarget(layout) == nil && audioSplitTargets(layout).isEmpty))
                .accessibilityLabel(L("timeline.split"))
                .accessibilityIdentifier("timeline.split")
                .help(L("timeline.split.help"))
            Spacer(minLength: 4)
            if let error {
                StatusLabel(.error, error).lineLimit(1).help(error)
                    .layoutPriority(-2)
            } else if let notice {
                StatusLabel(noticeKind, notice, prominent: noticeKind != .info).lineLimit(1).help(notice)
                    .layoutPriority(-2)
                    .accessibilityIdentifier("timeline.notice")
            }
            // action: timeline.laggTillLjudFilvaljaren
            Button { importingAudio = true } label: { Image(systemName: "waveform.badge.plus").minimumHitTarget() }
                .disabled(!session.canEdit)
                .accessibilityLabel(L("timeline.addSound"))
                .accessibilityIdentifier("timeline.addAudio")
                .help(L("timeline.addSound.help"))
            // action: timeline.videoljudAvPaForhandslyssning
            Button { videoAudioMuted.toggle() } label: {
                Image(systemName: videoAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").minimumHitTarget()
            }
            .foregroundStyle(videoAudioMuted ? AnyShapeStyle(.red) : AnyShapeStyle(.primary)) // status:ok category: mute, as the tracks' M
            .accessibilityLabel(videoAudioMuted ? L("timeline.videoAudio.on") : L("timeline.videoAudio.off"))
            .accessibilityIdentifier("timeline.videoAudio")
            .help(videoAudioMuted ? L("timeline.videoAudio.on.help") : L("timeline.videoAudio.off.help"))
            // action: timeline.fastSnap
            Toggle(isOn: $snapping) { Image(systemName: "dot.squareshape.split.2x2").minimumHitTarget() }
                .toggleStyle(.button)
                .accessibilityLabel(L("timeline.snap"))
                .accessibilityIdentifier("timeline.snap")
                .help(L("timeline.snap.help"))
            // action: timeline.foljSpelhuvudet
            Toggle(isOn: $followPlayhead) { Image(systemName: "arrow.right.to.line").minimumHitTarget() }
                .toggleStyle(.button)
                .accessibilityLabel(L("timeline.follow"))
                .accessibilityIdentifier("timeline.follow")
                .help(L("timeline.follow.help"))
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            // action: timeline.zoomReglageOchScroll
            Slider(value: $pixelsPerSecond, in: TimelineLayout.zoomRange).frame(minWidth: 60, idealWidth: 140, maxWidth: 140)
                .accessibilityLabel(L("canvas.zoom.label"))
                .accessibilityValue(TimelineLayout.spokenZoom(pixelsPerSecond))
                .accessibilityIdentifier("timeline.zoom")
                .help(L("timeline.zoom.help"))
            Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .buttonStyle(.borderless)
    }

    // MARK: Tracks

    private static let videoTrackHeight: CGFloat = 64
    private static let sceneRowHeight: CGFloat = 20
    private static let laneHeight: CGFloat = 44
    private static let rulerHeight: CGFloat = 22
    private static let headerWidth: CGFloat = 188
    /// The row under the tracks with the button that adds one.
    private static let addTrackRowHeight: CGFloat = 26
    private static var videoTop: CGFloat { rulerHeight + sceneRowHeight + 2 }
    /// An empty scene's placeholder on the scene row (points, whatever the zoom).
    private static let emptySceneWidth: CGFloat = 132
    private static let emptySceneGap: CGFloat = 8

    /// The story's scenes without shots, after the last shot on the scene row (drop targets).
    private func emptyScenes(_ layout: TimelineLayout) -> [EmptySceneSlot] {
        layout.emptyScenes(storyScenes.map(\.id), width: Self.emptySceneWidth / pixelsPerSecond, gap: Self.emptySceneGap / pixelsPerSecond)
    }
    private static var audioTop: CGFloat { videoTop + videoTrackHeight + 8 }

    private func tracksView(_ layout: TimelineLayout) -> some View {
        let empty = emptyScenes(layout)
        // A project without audio on a server with tracks: no track yet, only the empty state.
        let noTracks = layout.lanes.isEmpty && audio.tracksSupported
        let width = max(600, (layout.duration + 5) * pixelsPerSecond, (empty.last?.end ?? 0) * pixelsPerSecond + 20)
        // Every row of every track: an expanded take group's track is a row taller per member.
        let rows = noTracks ? 1 : layout.rowCount
        let height = Self.audioTop + CGFloat(rows) * (Self.laneHeight + 4)
            + (layout.lanes.isEmpty && !noTracks ? 0 : Self.addTrackRowHeight)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: Self.rulerHeight)
                Label(L("timeline.row.scene"), systemImage: "rectangle.split.3x1").font(.caption).frame(height: Self.sceneRowHeight + 2)
                    .padding(.leading, 6)
                Label(L("timeline.row.video"), systemImage: "film").font(.caption).frame(height: Self.videoTrackHeight)
                    .padding(.leading, 6)
                Color.clear.frame(height: 8)
                if noTracks {
                    Label(L("timeline.row.audio"), systemImage: "waveform").font(.caption).foregroundStyle(.secondary)
                        .frame(height: Self.laneHeight + 4).padding(.leading, 6)
                    addTrackButton
                } else if layout.lanes.isEmpty {
                    // A server without tracks: rows packed by the app, without controls.
                    ForEach(0..<layout.laneCount, id: \.self) { i in
                        Label(L("timeline.lane.name", Localization.number(Double(i + 1))), systemImage: "waveform").font(.caption).frame(height: Self.laneHeight + 4)
                            .padding(.leading, 6)
                    }
                } else {
                    ForEach(Array(layout.lanes.enumerated()), id: \.element.id) { i, track in
                        trackHeader(track, index: i, layout: layout)
                    }
                    addTrackButton
                }
            }
            .frame(width: Self.headerWidth, alignment: .leading)
            ZStack(alignment: .topLeading) {
                // Clicking empty track space moves the playhead there and clears the selection. A
                // click that reaches a clip's row and time (each member of an expanded take group has
                // its own row) selects just that clip, as a click on its block does.
                Color.clear
                    .contentShape(.rect)
                    // action: timeline.klickPaTomtSparAvmarkera
                    .gesture(SpatialTapGesture().onEnded {
                        let time = max(0, $0.location.x / pixelsPerSecond)
                        let row = Int(floor(($0.location.y - Self.audioTop) / (Self.laneHeight + 4)))
                        if $0.location.y >= Self.audioTop, let hit = layout.audio(atRow: row, time: time) {
                            selectAudio(hit.id)
                            return
                        }
                        selectedAudio = []
                        seek(time)
                    })
                ruler(width: width, layout: layout)
                ForEach(layout.scenes) { span in sceneBlock(span, layout: layout) }
                ForEach(empty) { slot in emptySceneBlock(slot, layout: layout) }
                if noTracks {
                    Text(L("timeline.noTracks"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: Self.laneHeight, alignment: .leading)
                        .offset(x: max(0, visibleRect.minX) + 8, y: Self.audioTop + 2)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("timeline.noTracks")
                }
                ForEach(layout.shots) { entry in shotBlock(entry, layout: layout) }
                    // Whether each film on the timeline is HDR, for a take whose upload did not
                    // say (`metadata.hdr`): read once per file, the header only.
                    .task(id: Self.unsaidFilms(layout)) { await readHDR(Self.unsaidFilms(layout)) }
                    // A word found in the search sheet: the playhead goes to it, and its clip is selected.
                    .onChange(of: session.timelineJump) { _, jump in if let jump { go(to: jump) } }
                ForEach(layout.audio) { entry in audioBlock(entry, layout: layout) }
                Rectangle().fill(.red).frame(width: 2, height: height) // status:ok category: the playhead
                    .offset(x: playhead * pixelsPerSecond - 1)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }

    private var addTrackButton: some View {
        // action: timeline.knappenLaggTillSpar
        Button { addTrack() } label: { Label(L("timeline.addTrack.button"), systemImage: "plus") }
            .buttonStyle(.borderless)
            .font(.caption)
            .disabled(!session.canEdit)
            .frame(height: Self.addTrackRowHeight)
            .padding(.leading, 6)
            .help(L("timeline.addTrack.help"))
            .accessibilityIdentifier("timeline.addTrack")
    }

    // MARK: Track headers

    /// A track's name (double-click to rename), M (mute, shared and in the render), S (solo,
    /// only this Mac's preview), the lock and the volume. Drag the grip to move the track.
    private func trackHeader(_ track: TimelineTrack, index: Int, layout: TimelineLayout) -> some View {
        let count = layout.lanes.count
        // As tall as the track's rows: one, or one per member of an expanded take group.
        let rows = layout.laneRows.indices.contains(index) ? layout.laneRows[index] : 1
        let soloed = audio.soloed.contains(track.id)
        let silent = !mix.isAudible(track: track.id)
        let moving = trackMove?.id == track.id
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(width: 12, height: 16)
                    .contentShape(.rect)
                    // action: timeline.sparhuvudetDraIGreppet
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .onChanged { g in if session.canEdit { trackMove = TrackMove(id: track.id, dy: g.translation.height) } }
                        .onEnded { g in
                            trackMove = nil
                            // Counted in drawn rows: a track that is several rows tall is passed only after all of them.
                            let shift = Int((g.translation.height / (Self.laneHeight + 4)).rounded())
                            let to = min(max(0, shift == 0 ? index : layout.lane(atRow: layout.firstRow(ofLane: index) + shift)), count - 1)
                            if to != index { setTrack(track.id, TrackPatch(position: to), L("timeline.undo.moveTrack")) }
                        })
                    .help(L("timeline.track.drag.help"))
                    .accessibilityLabel(L("timeline.track.move.spoken", track.name))
                if renamingTrack == track.id {
                    // action: timeline.sparhuvudetNamnfaltet
                    TextField(L("common.name"), text: $trackNameDraft)
                        .followsAccessibilityValue($trackNameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .focused($renameFocused)
                        .onAppear { renameFocused = true }
                        .onSubmit { commitRename(track) }
                        .onExitCommand { renamingTrack = nil }
                        .onChange(of: renameFocused) { _, focused in
                            // Clicking elsewhere keeps the new name, as in Finder.
                            if !focused, renamingTrack == track.id { commitRename(track) }
                        }
                        .accessibilityLabel(L("timeline.track.name.spoken"))
                        .accessibilityIdentifier("timeline.track.name.\(track.id)")
                } else {
                    Text(track.name)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(silent ? .secondary : .primary)
                        // action: timeline.sparhuvudetNamnfaltet
                        .onTapGesture(count: 2) { startRename(track) }
                        .help(L("timeline.track.rename.help"))
                        .accessibilityIdentifier("timeline.track.title.\(track.id)")
                }
                Spacer(minLength: 0)
                if track.locked {
                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(StatusKind.warning.color).accessibilityHidden(true)
                }
            }
            HStack(spacing: 0) {
                // action: timeline.sparhuvudetM
                trackToggle("M", track: track.name, on: track.muted, tint: .red /* status:ok category: M on a track */, id: "mute.\(track.id)",
                            help: track.muted ? L("timeline.track.muted.help")
                                              : L("timeline.track.mute.help")) {
                    setTrack(track.id, TrackPatch(muted: !track.muted), track.muted ? L("timeline.track.unmute") : L("timeline.track.mute"))
                }
                .disabled(!session.canEdit)
                // action: timeline.sparhuvudetSSoloLokalt
                trackToggle("S", track: track.name, on: soloed, tint: .yellow /* status:ok category: S on a track */, id: "solo.\(track.id)",
                            help: soloed ? L("timeline.track.soloed.help") 
                                         : L("timeline.track.solo.help")) {
                    if soloed { audio.soloed.remove(track.id) } else { audio.soloed.insert(track.id) }
                }
                // action: timeline.sparhuvudetLas
                Button {
                    setTrack(track.id, TrackPatch(locked: !track.locked), track.locked ? L("timeline.track.unlock") : L("timeline.track.lock"))
                } label: {
                    Image(systemName: track.locked ? "lock.fill" : "lock.open").minimumHitTarget()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(track.locked ? AnyShapeStyle(StatusKind.warning.color) : AnyShapeStyle(.secondary))
                .disabled(!session.canEdit)
                .help(track.locked ? L("timeline.track.locked.help")
                                   : L("timeline.track.lock.help"))
                .accessibilityLabel(track.locked ? L("timeline.track.unlock.spoken", track.name) : L("timeline.track.lock.spoken", track.name))
                .accessibilityIdentifier("timeline.track.lock.\(track.id)")
                // action: timeline.sparhuvudetVolym
                Slider(value: Binding(get: { trackVolumeDrag[track.id] ?? track.volume },
                                      set: { trackVolumeDrag[track.id] = $0 }),
                       in: 0...1, onEditingChanged: { editing in
                    if !editing, let v = trackVolumeDrag[track.id] {
                        let rounded = (v * 100).rounded() / 100
                        if abs(rounded - track.volume) > 0.001 { setTrack(track.id, TrackPatch(volume: rounded), L("timeline.track.volume")) }
                        trackVolumeDrag[track.id] = nil
                    }
                })
                .controlSize(.mini)
                .disabled(!session.canEdit)
                .help(L("timeline.track.volume.help", SpokenValue.percent(trackVolumeDrag[track.id] ?? track.volume)))
                .accessibilityLabel(L("timeline.track.volume.spoken", track.name))
                .accessibilityValue(SpokenValue.percent(trackVolumeDrag[track.id] ?? track.volume))
                .accessibilityIdentifier("timeline.track.volume.\(track.id)")
            }
        }
        .padding(.horizontal, 6)
        .frame(width: Self.headerWidth, height: CGFloat(rows) * (Self.laneHeight + 4), alignment: .topLeading)
        .background(track.locked ? StatusKind.warning.color.opacity(0.08) : (index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.03)))
        .overlay(alignment: .bottom) { Divider() }
        .shadow(radius: moving ? 5 : 0)
        .offset(y: moving ? trackMove!.dy : 0)
        .zIndex(moving ? 1 : 0)
        .contextMenu { trackMenu(track, index: index, count: count) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(track.name)
        .accessibilityIdentifier("timeline.track.\(track.id)")
    }

    private func trackToggle(_ letter: String, track: String, on: Bool, tint: Color, id: String, help: String,
                             action: @escaping () -> Void) -> some View {
        // action: timeline.sparhuvudetM, timeline.sparhuvudetSSoloLokalt
        Button(action: action) {
            Text(letter)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 15)
                .background(on ? tint.opacity(0.85) : Color.secondary.opacity(0.18), in: .rect(cornerRadius: 3))
                .foregroundStyle(on ? Color.black : Color.primary)
                // The letter's plate looks as before; the room around it is the button's too.
                .minimumHitTarget()
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(letter == "M" ? L("timeline.track.mute.spoken", track) : L("timeline.track.solo.spoken", track))
        .accessibilityValue(SpokenValue.onOff(on))
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("timeline.track.\(id)")
    }

    @ViewBuilder
    private func trackMenu(_ track: TimelineTrack, index: Int, count: Int) -> some View {
        // action: timeline.sparmenynBytNamn
        Button(L("common.rename"), systemImage: "pencil") { startRename(track) }
            .disabled(!session.canEdit)
        // action: timeline.sparmenynFlyttaUpp
        Button(L("timeline.track.moveUp"), systemImage: "arrow.up") { setTrack(track.id, TrackPatch(position: index - 1), L("timeline.undo.moveTrack")) }
            .disabled(!session.canEdit || index == 0)
        // action: timeline.sparmenynFlyttaNed
        Button(L("timeline.track.moveDown"), systemImage: "arrow.down") { setTrack(track.id, TrackPatch(position: index + 1), L("timeline.undo.moveTrack")) }
            .disabled(!session.canEdit || index >= count - 1)
        Divider()
        // action: timeline.sparmenynLaggTillSpar
        Button(L("timeline.undo.addTrack"), systemImage: "plus") { addTrack() }
            .disabled(!session.canEdit)
        let hasClips = !clips(in: track.id).isEmpty
        // action: timeline.sparmenynTaBortSpar
        Button(L("timeline.track.delete"), systemImage: "trash", role: .destructive) {
            if hasClips { removingTrack = track } else { removeTrack(track, moveClipsTo: nil) }
        }
        .disabled(!session.canEdit || count <= 1 || (track.locked && hasClips))
    }

    private func ruler(width: CGFloat, layout: TimelineLayout) -> some View {
        Canvas { ctx, size in
            let step: Double = pixelsPerSecond >= 60 ? 1 : (pixelsPerSecond >= 20 ? 5 : 10)
            var t = 0.0
            while t * pixelsPerSecond < size.width {
                let x = t * pixelsPerSecond
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: size.height - 6)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                           with: .color(.secondary))
                ctx.draw(Text(Self.timecode(t)).font(.system(size: 9)).foregroundStyle(.secondary),
                         at: CGPoint(x: x + 2, y: 6), anchor: .topLeading)
                t += step
            }
            // Frame ticks when zoomed in far enough to tell them apart: each at its frame's
            // exact time (frame × den / num), never a sum of rounded steps.
            if rate.frameDuration * pixelsPerSecond >= 6 {
                var frame = 0
                var path = Path()
                while true {
                    let x = rate.seconds(ofFrame: frame) * pixelsPerSecond
                    if x >= size.width { break }
                    path.move(to: CGPoint(x: x, y: size.height - 3)); path.addLine(to: CGPoint(x: x, y: size.height))
                    frame += 1
                }
                ctx.stroke(path, with: .color(.secondary.opacity(0.5)), lineWidth: 0.5)
            }
        }
        .frame(width: width, height: Self.rulerHeight)
        .contentShape(.rect)
        // action: timeline.draILinjalenSpola
        .gesture(DragGesture(minimumDistance: 0).onChanged { seek(max(0, $0.location.x / pixelsPerSecond)) })
        .accessibilityElement()
        .accessibilityLabel(L("timeline.ruler"))
        .accessibilityValue(Timecode.frames(playhead, rate: rate))
        .accessibilityIdentifier("timeline.ruler")
    }

    /// The scene a run of shots belongs to; clicking it selects the scene and jumps to its
    /// start, dragging it sideways moves the scene (with its shots) in the story.
    private func sceneBlock(_ span: TimelineLayout.SceneSpan, layout: TimelineLayout) -> some View {
        let index = layout.scenes.firstIndex(of: span) ?? 0
        let name = session.store.sceneName(span.sceneId)
        let selected = span.sceneId == session.store.selectedSceneId
        let moving = sceneMove?.id == span.sceneId
        return Text(name.isEmpty ? L("timeline.row.scene") : name)
            .font(.caption2.weight(selected ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(width: max(4, span.duration * pixelsPerSecond - 2), height: Self.sceneRowHeight, alignment: .leading)
            .background((index.isMultiple(of: 2) ? Color.sparkAccent : Color.secondary).opacity(selected ? 0.30 : 0.14),
                        in: .rect(cornerRadius: 4))
            .overlay(alignment: .leading) { Rectangle().fill(Color.sparkAccent.opacity(0.8)).frame(width: 2) }
            .contentShape(.rect)
            .shadow(radius: moving ? 5 : 0)
            .zIndex(moving ? 2 : 0)
            .offset(x: span.start * pixelsPerSecond + (moving ? sceneMove!.dx : 0), y: Self.rulerHeight)
            // action: timeline.draScen
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { g in if session.canEdit { sceneMove = SceneMove(id: span.sceneId, dx: g.translation.width) } }
                .onEnded { g in
                    guard sceneMove?.id == span.sceneId else { return }
                    sceneMove = nil
                    moveScene(span, by: g.translation.width / pixelsPerSecond, layout: layout)
                })
            // action: timeline.klickPaScenMarkeraOch
            .onTapGesture { pressScene(span) }
            .help(L("timeline.scene.help", count: span.shotCount, name, Self.timecode(span.duration)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("timeline.scene.spoken", name))
            .accessibilityAddTraits(.isButton)
            // AXPress does what the click does (it did nothing: the click was only a tap gesture).
            // action: timeline.klickPaScenMarkeraOch
            .accessibilityAction { pressScene(span) }
            .accessibilityIdentifier("timeline.scene.\(span.sceneId)")
    }

    /// An empty scene of the story, after the last shot: drop a shot on it to put the shot in
    /// that scene (it then takes its place in the story's order).
    private func emptySceneBlock(_ slot: EmptySceneSlot, layout: TimelineLayout) -> some View {
        let name = session.store.sceneName(slot.sceneId)
        let targeted: Bool = {
            guard let move = shotMove, let entry = layout.shots.first(where: { $0.id == move.id }) else { return false }
            let center = entry.start + entry.duration / 2 + move.dx / pixelsPerSecond
            return center >= slot.start && center < slot.end
        }()
        return HStack(spacing: 4) {
            Image(systemName: "plus.rectangle.on.rectangle").font(.caption2)
            Text(name.isEmpty ? L("timeline.emptyScene") : L("timeline.emptyScene.named", name)).font(.caption2).lineLimit(1)
        }
        .foregroundStyle(targeted ? Color.sparkAccent : .secondary)
        .padding(.horizontal, 6)
        .frame(width: Self.emptySceneWidth, height: Self.sceneRowHeight, alignment: .leading)
        .background(Color.sparkAccent.opacity(targeted ? 0.18 : 0.0), in: .rect(cornerRadius: 4))
        .overlay {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(targeted ? Color.sparkAccent : Color.secondary.opacity(0.6),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 3]))
        }
        .contentShape(.rect)
        .offset(x: slot.start * pixelsPerSecond, y: Self.rulerHeight)
        // action: timeline.klickPaTomScenMarkera
        .onTapGesture { session.store.selectedSceneId = slot.sceneId }
        .help(name.isEmpty ? L("timeline.emptyScene.help") : L("timeline.emptyScene.help.named", name))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("timeline.emptyScene.spoken", name))
        .accessibilityIdentifier("timeline.emptyScene.\(slot.sceneId)")
    }

    /// A shot's help on the timeline: what it is, then how to work with it (whole texts, one per line).
    static func shotHelp(_ name: String, duration: Double, clips: Int?, animatedStill: Bool, hdr: String? = nil) -> String {
        let length = Localization.number(duration, fractionDigits: 0...2)
        let head = clips.map { L("timeline.shot.help.clips", count: $0, name, length) } ?? L("timeline.shot.help", name, length)
        return [head, animatedStill ? AnimatedStillText.help : nil, hdr, L("timeline.shot.help.howTo")].compactMap { $0 }.joined(separator: "\n")
    }

    /// The films on the timeline whose upload did not say whether they are HDR (`metadata.hdr`).
    static func unsaidFilms(_ layout: TimelineLayout) -> [String] {
        var paths: [String] = []
        for entry in layout.shots {
            for segment in entry.segments {
                guard let take = segment.take, take.isVideo, HDRKind(metadata: take.asset?.metadata) == nil, let path = take.asset?.url else { continue }
                if !paths.contains(path) { paths.append(path) }
            }
        }
        return paths
    }

    /// Reads whether those films are HDR (the header only, once per file), and draws the marks again.
    private func readHDR(_ paths: [String]) async {
        for path in paths {
            guard let url = app.api.resolveMediaURL(path), HDRVideo.knownKind(of: url) == nil else { continue }
            if await HDRVideo.kind(of: url) != nil { hdrRead += 1 }
        }
    }

    /// The playhead to a word of a clip or a film (`ProjectSession.timelineJump`), where this story's
    /// timeline shows it; a word that is not on it is said.
    private func go(to jump: ProjectSession.TimelineJump) {
        session.timelineJump = nil
        guard let t = TranscriptPlace.time(of: jump.seconds, in: jump.target, layout: layout) else {
            notice = L("search.transcripts.notOnTimeline")
            return
        }
        seek(t)
        if case .clip(let id) = jump.target { selectedAudio = [id] }
    }

    /// The story's subtitles (`ProjectSession.storySubtitles`), saved where the user says.
    private func exportStorySubtitles(_ format: TranscriptSubtitles.Format) {
        Task {
            guard let text = await session.storySubtitles(format) else { error = L("timeline.exportSubtitles.nothing"); return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
            panel.nameFieldStringValue = "\(session.project.name).\(format.fileExtension)"
            guard let url = panel.chosenURL() else { return }
            do { try Data(text.utf8).write(to: url, options: .atomic) }
            catch { self.error = L("transcript.export.failed", UserFacingError.message(for: error)) }
        }
    }

    /// How many of the film's clips are HDR films.
    private func hdrClipCount(_ layout: TimelineLayout) -> Int {
        _ = hdrRead
        let resolve: (String) -> URL? = { app.api.resolveMediaURL($0) }
        return layout.shots.reduce(0) { sum, entry in sum + entry.segments.filter { $0.take?.hdrKind(resolveURL: resolve) != nil }.count }
    }

    /// The shot's picture is an HDR film: what it says (`HDRVideo.notice`), else nil.
    private func hdrNotice(_ entry: TimelineLayout.ShotEntry) -> String? {
        _ = hdrRead
        let hdr = entry.segments.contains { $0.take?.hdrKind(resolveURL: { app.api.resolveMediaURL($0) }) != nil }
        return hdr ? HDRVideo.notice(serverToneMaps: app.serverInfo?.hdrToSdr) : nil
    }

    /// An audio clip's help: its name with whether it follows a shot and whether its track is locked, then how to work with it.
    static func audioClipHelp(_ name: String, linked: Bool, locked: Bool) -> String {
        let head = switch (linked, locked) {
        case (false, false): name
        case (true, false): L("timeline.audio.help.linked", name)
        case (false, true): L("timeline.audio.help.locked", name)
        case (true, true): L("timeline.audio.help.linkedLocked", name)
        }
        return head + "\n" + L("timeline.audio.help.howTo")
    }

    private func shotBlock(_ entry: TimelineLayout.ShotEntry, layout: TimelineLayout) -> some View {
        let w = max(4, entry.duration * pixelsPerSecond - 2)
        let multi = entry.shot.hasMultipleClips
        let moving = shotMove?.id == entry.shot.id
        let animatedStill = entry.segments.contains { $0.take?.isAnimatedStill == true }
        let hdr = hdrNotice(entry)
        return ZStack(alignment: .topLeading) {
            // Sized here: the thumbnail keeps its picture's aspect, and a wide shot's taller
            // thumbnail pushed the clips of a multi-clip shot up out of the track.
            ShotThumbnail(shot: entry.shot, missing: session.missingMedia, resolveURL: { app.api.resolveMediaURL($0) })
                .frame(width: w, height: Self.videoTrackHeight)
                .clipped()
                // Clipping only hides the overflow; without this the thumbnail of a wide still
                // also took the clicks above and below the track (a click in the ruler over it
                // selected the shot and jumped to its start).
                .contentShape(.rect)
                // One image named after the shot, not the placeholder symbol ("Film") or an unnamed picture.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(SpokenValue.shot(named: entry.shot.name)), \(SpokenValue.seconds(entry.duration))\(animatedStill ? ", \(AnimatedStillText.spoken)" : "")\(hdr.map { ", \($0)" } ?? "")")
                .accessibilityAddTraits(.isImage)
            if multi { clipSegments(entry) }
        }
        .frame(width: w, height: Self.videoTrackHeight)
        .clipShape(.rect(cornerRadius: 4))
        .contentShape(.rect)
        .overlay(alignment: .bottomLeading) {
            Text(entry.shot.name).font(.caption2.bold()).lineLimit(1)
                .padding(.horizontal, 4).background(.black.opacity(0.55), in: .rect(cornerRadius: 3))
                .foregroundStyle(.white).padding(3)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            if !multi, let segment = entry.segments.first { slipBadge(segment).padding(3) }
        }
        .overlay(alignment: .topTrailing) {
            // An animated GIF or PNG as the shot's picture: the film shows its first frame.
            // The words are in the shot's help text and its accessibility label.
            if animatedStill, !multi {
                Image(systemName: "square.stack")
                    .font(.system(size: 9, weight: .semibold))
                    .padding(3).background(.black.opacity(0.55), in: .rect(cornerRadius: 3))
                    .foregroundStyle(.white).padding(.top, 3).padding(.trailing, 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            // An HDR film as the shot's picture: shown and rendered in SDR. The words are in the
            // shot's help text and its accessibility label.
            if hdr != nil, w > 60 {
                Text(L("hdr.badge")).font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 3).background(.black.opacity(0.55), in: .rect(cornerRadius: 3))
                    .foregroundStyle(.white).padding(.bottom, 3).padding(.trailing, 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .trailing) {
            // Right-edge handle sets the shot's duration.
            Rectangle().fill(.white.opacity(0.001)).frame(width: 8)
                .overlay(Capsule().fill(.white.opacity(0.7)).frame(width: 3, height: 22))
                .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                // action: timeline.bildsparetLangdhandtaget
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        // The saved length: `entry` already shows the drag in progress.
                        let base = Self.length(of: session.store.shot(entry.shot.id) ?? entry.shot)
                        var end = entry.start + base + g.translation.width / pixelsPerSecond
                        if snapping, !Self.modifiers.contains(.command) {
                            let targets = TimelineSnap.targets(in: savedLayout, playhead: playhead).filter { $0 > entry.start }
                            end = TimelineSnap.snapped(end, targets: targets, tolerance: snapTolerance)
                        }
                        // Whole frames at the project's frame rate, never shorter than half a second.
                        shotDurationDrag[entry.shot.id] = max(rate.snapped(0.5), rate.snapped(end - entry.start))
                    }
                    .onEnded { _ in
                        guard let d = shotDurationDrag[entry.shot.id] else { return }
                        setShotDuration(session.store.shot(entry.shot.id) ?? entry.shot, to: d)
                    })
                .disabled(!session.canEdit)
                .accessibilityLabel(L("timeline.shot.length.spoken", entry.shot.name))
                .accessibilityIdentifier("timeline.shotEnd.\(entry.shot.id)")
        }
        // ⌥-drag a single-clip shot to slip its video (multi-clip shots slip per clip).
        // action: timeline.bildsparetDraSlip
        .simultaneousGesture(slipGesture(entry.segments[0], enabled: !multi))
        // A plain drag moves the shot to another place in its scene.
        // action: timeline.draShotOcksaTillEn
        .simultaneousGesture(moveGesture(entry, width: w, layout: layout))
        .inspectedShotOutline(inspector.shotId == entry.shot.id, cornerRadius: 4)
        .shadow(radius: moving ? 6 : 0)
        .zIndex(moving ? 1 : 0)
        .offset(x: entry.start * pixelsPerSecond + (moving ? shotMove!.dx : 0), y: Self.videoTop)
        // action: timeline.dubbelklickPaShotInspektoren
        .onTapGesture(count: 2) { inspector.showShot(entry.shot.id) }
        // action: timeline.klickPaShotSpolaOch
        .onTapGesture { pressShot(entry) }
        .contextMenu { shotMenu(entry, layout: layout) }
        .help(Self.shotHelp(entry.shot.name, duration: entry.duration, clips: multi ? entry.segments.count : nil, animatedStill: animatedStill, hdr: hdr))
        // A container, so the length handle keeps its own identifier and help.
        .accessibilityElement(children: .contain)
        // AXPress does what the click does, and the double-click's way is a named action.
        // action: timeline.klickPaShotSpolaOch
        .accessibilityAction { pressShot(entry) }
        // action: timeline.dubbelklickPaShotInspektoren
        .accessibilityAction(named: L("board.showDetails")) { inspector.showShot(entry.shot.id) }
        .accessibilityIdentifier("timeline.shot.\(entry.shot.id)")
    }

    /// The modifier keys of the event being handled (falls back to the keyboard's state).
    private static var modifiers: NSEvent.ModifierFlags { NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags }

    private static func length(of shot: Shot) -> Double {
        (shot.duration ?? 0) > 0 ? shot.duration! : TimelineLayout.defaultShotDuration
    }

    /// Dragging a shot (without ⌥) moves it: within its scene, or into the scene it is dropped on.
    private func moveGesture(_ entry: TimelineLayout.ShotEntry, width: Double, layout: TimelineLayout) -> some Gesture {
        // Global coordinates: the block itself moves while it is dragged. Not when the drag
        // is on the length handle or a clip border (their gestures start sooner, at 1 pt).
        func usable(_ g: DragGesture.Value) -> Bool {
            session.canEdit && !Self.modifiers.contains(.option)
                && shotDurationDrag[entry.shot.id] == nil && clipDurationDrag[entry.shot.id] == nil
        }
        // action: timeline.draShotOcksaTillEn
        return DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { g in
                guard shotMove?.id == entry.shot.id || (shotMove == nil && slipDrag.isEmpty && usable(g)) else { return }
                shotMove = ShotMove(id: entry.shot.id, dx: g.translation.width)
            }
            .onEnded { g in
                guard shotMove?.id == entry.shot.id else { return }
                shotMove = nil
                let center = entry.start + entry.duration / 2 + g.translation.width / pixelsPerSecond
                moveShot(entry.shot, toward: center, layout: layout)
            }
    }

    /// The clips of a multi-clip shot, each with its own picture, and draggable borders.
    private func clipSegments(_ entry: TimelineLayout.ShotEntry) -> some View {
        let lengths = clipDurationDrag[entry.shot.id] ?? entry.segments.map(\.duration)
        let starts = lengths.indices.map { lengths[..<$0].reduce(0, +) }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(entry.segments.enumerated()), id: \.element.id) { i, segment in
                let length = i < lengths.count ? lengths[i] : segment.duration
                ClipStill(path: segment.take?.stillPath, resolveURL: { app.api.resolveMediaURL($0) })
                    .frame(width: max(2, length * pixelsPerSecond), height: Self.videoTrackHeight)
                    .clipped()
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 3) {
                            if segment.take == nil {
                                // On the still's black plate: the dark variant of the warning's colour.
                                StatusSymbol(.warning).environment(\.colorScheme, .dark)
                            }
                            Text(L("timeline.segment.label", segment.label, Localization.number(length, fractionDigits: 1...1)))
                                .lineLimit(1)
                        }
                        .font(.system(size: 9, weight: .medium))
                        .padding(.horizontal, 3)
                        .background(.black.opacity(0.55), in: .rect(cornerRadius: 3))
                        .foregroundStyle(.white)
                        .padding(2)
                        .allowsHitTesting(false)
                    }
                    .overlay(alignment: .topTrailing) { slipBadge(segment).padding(.top, 16).padding(.trailing, 2) }
                    .contentShape(.rect)
                    // action: timeline.bildsparetDraSlip
                    .simultaneousGesture(slipGesture(segment))
                    .help(segment.take == nil ? L("timeline.segment.noTake", segment.label)
                          : segment.take?.isAnimatedStill == true ? L("timeline.segment.animated", segment.label, AnimatedStillText.help)
                          : L("timeline.segment.slip", segment.label))
                    .offset(x: (i < starts.count ? starts[i] : segment.start) * pixelsPerSecond)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([L("timeline.segment.spoken", segment.label, SpokenValue.seconds(length)),
                                         segment.take?.isAnimatedStill == true ? AnimatedStillText.spoken : nil].compactMap { $0 }.joined(separator: ", "))
            }
            ForEach(0..<max(0, entry.segments.count - 1), id: \.self) { i in
                clipDivider(entry, after: i, x: (i + 1 < starts.count ? starts[i + 1] : 0) * pixelsPerSecond)
            }
        }
    }

    private func clipDivider(_ entry: TimelineLayout.ShotEntry, after index: Int, x: Double) -> some View {
        Rectangle().fill(.white.opacity(0.001)).frame(width: 9, height: Self.videoTrackHeight)
            .overlay(Rectangle().fill(clipDurationDrag[entry.shot.id] != nil ? Color.sparkAccent : .white.opacity(0.8)).frame(width: 2))
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .offset(x: x - 4.5)
            // action: timeline.bildsparetGransenMellanKlippI
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    clipDurationDrag[entry.shot.id] = ClipLayout.movingDivider(after: index, by: g.translation.width / pixelsPerSecond,
                                                                               in: entry.segments.map(\.duration))
                }
                .onEnded { _ in
                    guard let lengths = clipDurationDrag[entry.shot.id] else { return }
                    setClipLengths(lengths, in: entry)
                })
            .disabled(!session.canEdit)
            .help(L("timeline.clipDivider.help"))
            .accessibilityLabel(L("timeline.clipDivider.spoken", Localization.number(Double(index + 1)), Localization.number(Double(index + 2))))
            .accessibilityIdentifier("timeline.clipDivider.\(entry.shot.id).\(index)")
    }

    @ViewBuilder
    private func slipBadge(_ segment: ClipSegment) -> some View {
        let offset = segment.clip.flatMap { slipDrag[$0.id] } ?? segment.sourceOffset
        if offset > 0 {
            Text(verbatim: "+\(Localization.number(offset, fractionDigits: 1...1)) s")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .padding(.horizontal, 3)
                .background(.black.opacity(0.6), in: .rect(cornerRadius: 3))
                .foregroundStyle(Color.sparkOrange)   // the icon's orange on the black plate, in both appearances (it was cyan)
                .allowsHitTesting(false)
                .accessibilityLabel(L("timeline.slip.spoken", SpokenValue.seconds(offset)))
        }
    }

    /// ⌥-drag shifts which part of the source video the clip plays (slip edit).
    private func slipGesture(_ segment: ClipSegment, enabled: Bool = true) -> some Gesture {
        let clip = segment.clip
        let url = segment.take?.isVideo == true ? segment.take?.asset?.url : nil
        let usable = enabled && session.canEdit && clip != nil && url != nil
        let original = clip?.clipStartOffset ?? 0
        func offset(_ g: DragGesture.Value) -> Double {
            ClipLayout.slipOffset(from: original, by: g.translation.width / pixelsPerSecond,
                                  clipDuration: segment.duration, mediaDuration: url.flatMap { mediaDurations[$0] })
        }
        return DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { g in
                guard usable, let clip, let url, shotMove == nil else { return }
                guard slipDrag[clip.id] != nil || Self.modifiers.contains(.option) else { return }
                if slipDrag[clip.id] == nil { probeDuration(url) }
                slipDrag[clip.id] = offset(g)
            }
            .onEnded { g in
                guard usable, let clip, slipDrag[clip.id] != nil else { return }
                setSlip(clip.id, from: original, to: offset(g))
            }
    }

    private func probeDuration(_ path: String) {
        guard mediaDurations[path] == nil, let url = app.api.resolveMediaURL(path) else { return }
        Task {
            if let duration = try? await AVURLAsset(url: url).load(.duration).seconds, duration.isFinite, duration > 0 {
                mediaDurations[path] = duration
            }
        }
    }

    @ViewBuilder
    private func shotMenu(_ entry: TimelineLayout.ShotEntry, layout: TimelineLayout) -> some View {
        // action: timeline.shotmenynVisaDetaljer
        Button(L("board.showDetails"), systemImage: "sidebar.right") { inspector.showShot(entry.shot.id) }
        Divider()
        // action: timeline.shotmenynDelaShotVidSpelhuvudet
        Button(L("timeline.split"), systemImage: "scissors") { splitShot() }
            .disabled(!session.canEdit || splitTarget(layout)?.shot.id != entry.shot.id)
        // action: timeline.shotmenynLaggTillKlipp
        Button(L("clips.add"), systemImage: "rectangle.split.2x1") { addClip(to: entry.shot) }
            .disabled(!session.canEdit)
        if entry.shot.hasMultipleClips {
            Menu(L("clips.delete"), systemImage: "rectangle.badge.minus") {
                ForEach(entry.segments) { segment in
                    if let clip = segment.clip {
                        // action: timeline.shotmenynTaBortKlipp
                        Button(segment.label) { deleteClip(clip.id) }
                    }
                }
            }
            .disabled(!session.canEdit)
        }
        // action: timeline.shotmenynDuplicera
        Button(L("board.duplicate"), systemImage: "plus.square.on.square") { duplicateShot(entry.shot) }
            .disabled(!session.canEdit)
        lipsyncMenu(entry, layout: layout)   // with its own divider above; nothing while lip sync is hidden
        portraitMenu(entry, layout: layout)
        Divider()
        // action: timeline.shotmenynRaderaShot
        Button(L("shots.menu.deleteShot"), systemImage: "trash", role: .destructive) { deleteShot(entry.shot) }
            .disabled(!session.canEdit)
            .help(L("timeline.shot.delete.message"))
    }

    private func audioBlock(_ entry: TimelineLayout.AudioEntry, layout: TimelineLayout) -> some View {
        let w = max(4, entry.duration * pixelsPerSecond)
        let linked = entry.track.linkedShotId != nil
        let muted = mutedTracks.contains(entry.id)
        let selected = selectedAudio.contains(entry.id)
        let track = entry.track
        let length = max(0.0001, entry.duration)
        let locked = isLocked(track)
        let editable = session.canEdit && !locked
        // Silent in the preview: its own mute, its track's mute, or another track's solo.
        let silent = !mix.isAudible(track)
        // Its take group: collapsed, it stands for the whole group (two outlines behind it).
        let group = audio.group(of: entry.id)
        let collapsed = group.map { audio.collapsed.contains($0.id) } ?? false
        let name = group?.label(for: track, collapsed: collapsed) ?? track.originalName
        return WaveformView(peaks: track.waveform, startFraction: track.duration > 0 ? track.startTime / track.duration : 0,
                            lengthFraction: track.duration > 0 ? entry.duration / track.duration : 1,
                            envelope: { track.gain(at: $0 * length) })
            .frame(width: w, height: Self.laneHeight)
            .background(alignment: .topLeading) { if collapsed { stackedOutlines(width: w) } }
            .background((linked ? Color.purple : Color.teal).opacity(selected ? 0.55 : 0.35), in: .rect(cornerRadius: 4))
            .overlay { fadeShape(entry).allowsHitTesting(false) }
            .opacity(silent ? 0.4 : 1)
            .overlay {
                if locked {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(StatusKind.warning.color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                // Expanded: each member of a group in a thin frame, the active one with a check.
                if let group, !collapsed {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        .allowsHitTesting(false)
                    if group.activeId == entry.id {
                        Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(Color.sparkAccent)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(3)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if let group, collapsed {
                    Label { Text(verbatim: Localization.number(Double(group.count))) } icon: { Image(systemName: "square.stack") }
                        .font(.caption2).labelStyle(.titleAndIcon)
                        .padding(.horizontal, 3)
                        .background(Color(nsColor: .windowBackgroundColor).opacity(0.75), in: .rect(cornerRadius: 3))
                        .padding(3).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topLeading) {
                // Shortened in the middle, so that a narrow clip keeps the end of its name ("· take 4 av 4");
                // the whole name is in its help and its spoken label.
                Label(name, systemImage: locked ? "lock.fill" : (muted || track.isMutedForAll ? "speaker.slash" : (linked ? "link" : "waveform")))
                    .font(.caption2).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 3)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.65), in: .rect(cornerRadius: 3))
                    .padding(.top, 3).padding(.leading, 18).padding(.trailing, 18)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                // What is said, under the clip, when the zoom leaves room (and as text for a screen reader).
                TimelineClipWords(track: track, pixelsPerSecond: pixelsPerSecond, api: app.api, projectId: session.project.id)
                    .padding(.bottom, 2)
            }
            .overlay(alignment: .leading) { if !locked { trimHandle(entry, leading: true) } }
            .overlay(alignment: .trailing) { if !locked { trimHandle(entry, leading: false) } }
            .overlay(alignment: .topLeading) { if !locked { fadeHandle(entry, fadeIn: true, width: w) } }
            .overlay(alignment: .topLeading) { if !locked { fadeHandle(entry, fadeIn: false, width: w) } }
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sparkAccent, lineWidth: 2.5).allowsHitTesting(false) }
            }
            .overlay(alignment: .bottomTrailing) { jammerBadge(entry.id) }
            .accessibilityValue(track.isMutedForAll ? L("timeline.audio.mutedForAll.spoken") : String())
            .contentShape(.rect)
            // action: timeline.draKlippITidOch
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { g in dragAudio(entry, by: g.translation.width / pixelsPerSecond, rows: g.translation.height) }
                .onEnded { _ in commitAudioMove() }, isEnabled: editable)
            // action: timeline.dubbelklickOppnarMixern
            .onTapGesture(count: 2) { selectedAudio = [entry.id]; audio.selectedId = entry.id; editingAudio = entry.id }
            // action: timeline.klickMarkerarEttKlipp
            .onTapGesture { selectAudio(entry.id) }
            .popover(isPresented: Binding(get: { editingAudio == entry.id }, set: { if !$0 { editingAudio = nil } }),
                     arrowEdge: .bottom) {
                // A real background: in the popover's own see-through material the clips' colours shone
                // through the text. The thick material is Apple's for content that must read.
                audioEditor(entry.id, layout: layout)
                    .background(.thickMaterial)
                    .presentationBackground(.thickMaterial)
            }
            .contextMenu {
                // action: timeline.klippmenynDelaVidSpelhuvudet
                Button(L("timeline.split"), systemImage: "scissors") { splitAudio([entry.id], at: playhead) }
                    .disabled(!editable || !(playhead > entry.start + 0.1 && playhead < entry.end - 0.1))
                // action: timeline.klippmenynTystaBaraForhandslyssning
                Button(muted ? L("timeline.audio.unmute") : L("timeline.audio.mute"), systemImage: muted ? "speaker.wave.2" : "speaker.slash") { toggleMute(entry.id) }
                // action: timeline.klippmenynMixaOppnarMixern
                Button(L("timeline.audio.mix"), systemImage: "slider.horizontal.3") { editingAudio = entry.id }
                jammerItem(track, editable: editable)
                takesMenu(track, group: group, collapsed: collapsed)
                if linked {
                    // action: timeline.kopplaLossFranShot
                    Button(L("timeline.audio.unlinkFromShot"), systemImage: "link.badge.plus") { link(entry.id, to: nil) }
                        .disabled(!editable)
                } else if let shot = layout.shot(at: entry.start) {
                    // action: timeline.kopplaTillShotX
                    Button(L("timeline.audio.linkTo", shot.shot.name), systemImage: "link") { link(entry.id, to: shot.shot.id) }
                        .disabled(!editable)
                }
                if !layout.lanes.isEmpty {
                    Menu(L("timeline.audio.moveToTrack"), systemImage: "arrow.up.arrow.down") {
                        ForEach(layout.lanes) { lane in
                            // action: timeline.flyttaTillSpar
                            Button(lane.name) { moveClips(selected ? selectedAudio : [entry.id], to: lane.id) }
                                .disabled(lane.id == track.trackId || lane.locked)
                        }
                    }
                    .disabled(!editable)
                }
                Divider()
                // action: timeline.raderaLjudklipp
                Button(L("timeline.audio.delete", count: selected ? max(1, selectedAudio.count) : 1),
                       role: .destructive) { deleteAudio(selected ? selectedAudio : [entry.id]) }
                    .disabled(!editable)
            }
            .help(Self.audioClipHelp(name, linked: linked, locked: locked))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(group?.spoken(track) ?? track.originalName)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            // VoiceOver's press opens the mixer, as a double-click does.
            // action: timeline.dubbelklickOppnarMixern
            .accessibilityAction { selectedAudio = [entry.id]; audio.selectedId = entry.id; editingAudio = entry.id }
            // action: timeline.voiceoverAtgarderPaTakesGor
            .modifier(TakeGroupAccessibility(group: group, member: track.id, collapsed: collapsed, canEdit: session.canEdit,
                                             step: { stepTake(in: $0, by: $1) }, toggle: { toggleCollapse($0) },
                                             ungroup: { ungroupTakes($0) }, makeActive: { activateTake(track.id, in: $0) },
                                             chooseTakes: { _ in choosingTakes = entry.id },
                                             collect: audio.takeGroupsSupported && group == nil && TakeGroups.canCollect(track, in: tracks)
                                                 ? { collectTakes(track) } : nil))
            .background {
                // The chooser the clip's "Takes…" action opens: the same takes as Takes ▸, the active one chosen.
                Color.clear.popover(isPresented: Binding(get: { choosingTakes == entry.id && group != nil },
                                                         set: { if !$0 { choosingTakes = nil } }), arrowEdge: .bottom) {
                    if let group { takesChooser(group) }
                }
            }
            .accessibilityIdentifier("timeline.audio.\(entry.id)")
            // Its row over every track: a member of an expanded take group has its own row in its track.
            // Last, so the popovers above (the mixer, the takes chooser) stand at the clip: `.offset`
            // only moves what is drawn, and a popover added after it opened at the clip's place
            // before it, the timeline's left edge. The drags read `.global`.
            .offset(x: entry.start * pixelsPerSecond, y: Self.audioTop + CGFloat(layout.row(of: entry)) * (Self.laneHeight + 4))
    }

    /// Two outlines behind a collapsed take group's block, a little up and to the right.
    private func stackedOutlines(width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.6), lineWidth: 1).offset(x: 6, y: -6)
            RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.8), lineWidth: 1).offset(x: 3, y: -3)
        }
        .frame(width: width, height: Self.laneHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Take groups (collapsed takes)

    /// The clip's take items: its group's takes (the active one checked), collapse or expand,
    /// ungroup; or "Samla takes" for a clip in no group whose chain has other takes.
    ///
    /// Takes ▸ is an inline Picker bound to the active take (the pattern of the prompt bar's
    /// format menu): macOS draws its items with the menu item's own check (NSMenuItem state on),
    /// which VoiceOver reads as checked. A Label with a checkmark image was never drawn in a menu,
    /// and a Toggle could be turned off. No active take: no check.
    @ViewBuilder
    private func takesMenu(_ track: AudioTrack, group: TakeGroup?, collapsed: Bool) -> some View {
        if audio.takeGroupsSupported {
            if let group {
                Menu(L("timeline.takes.menu"), systemImage: "square.stack") {
                    // action: timeline.takesValjAktivTake
                    Picker(L("timeline.takes.menu"), selection: Binding<String?>(
                        get: { group.activeId },
                        set: { chosen in if let id = TakeGroups.menuChoice(chosen, in: group) { activateTake(id, in: group) } })) {
                        ForEach(group.members) { member in
                            Text(group.label(for: member, collapsed: false)).tag(Optional(member.id))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .disabled(!session.canEdit)
                }
                // action: timeline.fallIhopFallUtTakes
                Button(collapsed ? L("timeline.takes.expand") : L("timeline.takes.collapse"),
                       systemImage: collapsed ? "square.stack.3d.down.right" : "square.stack.3d.up") { toggleCollapse(group) }
                // action: timeline.delaUppTakes
                Button(L("timeline.takes.ungroup"), systemImage: "square.on.square.dashed") { ungroupTakes(group) }
                    .disabled(!session.canEdit)
            } else if TakeGroups.canCollect(track, in: tracks) {
                // action: timeline.samlaTakes
                Button(L("timeline.takes.collect"), systemImage: "square.stack") { collectTakes(track) }
                    .disabled(!session.canEdit)
            }
        }
    }

    /// What the clip's AX action "Takes…" opens: the group's takes as radio buttons (VoiceOver
    /// reads which one is active, and picks another with one press), with the same choice as the
    /// context menu's Takes ▸ (`TakeGroups.menuChoice`) and an undo step as there.
    private func takesChooser(_ group: TakeGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("timeline.takes.menu")).font(.headline).accessibilityAddTraits(.isHeader)
            // action: timeline.takesValjarenRadioknapparKlar
            Picker(L("timeline.takes.menu"), selection: Binding<String?>(
                get: { group.activeId },
                set: { chosen in if let id = TakeGroups.menuChoice(chosen, in: group) { activateTake(id, in: group) } })) {
                ForEach(group.members) { member in
                    Text(group.label(for: member, collapsed: false)).tag(Optional(member.id))
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()   // its hidden title, "Takes", is what VoiceOver reads
            .disabled(!session.canEdit)
            .accessibilityIdentifier("timeline.takes.chooser.picker")
            HStack {
                Spacer()
                // action: timeline.takesValjarenRadioknapparKlar
                Button(L("common.done")) { choosingTakes = nil }
                    .sparkDefaultAction()
                    .accessibilityIdentifier("timeline.takes.chooser.done")
            }
        }
        .padding(14)
        .frame(minWidth: 260)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.takes.chooser")
    }

    /// The user and Mac the collapsed groups are kept for.
    private var collapseUser: String { app.user?.id ?? "local" }

    /// What this user keeps on this Mac for the project: the preview's mutes and solo, and
    /// which take groups are collapsed.
    private func loadLocalState() {
        loadMutes()
        audio.soloed = TimelineSolo.load(projectId: session.project.id)
        audio.collapsed = TakeGroupCollapse.load(userId: collapseUser, projectId: session.project.id)
    }

    /// Collapsed or expanded, saved for this user and project at once (no undo step). The
    /// track's height follows (a row per member when expanded), animated unless Reduce Motion is on.
    private func setCollapsed(_ groupId: String, _ on: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            if on { audio.collapsed.insert(groupId) } else { audio.collapsed.remove(groupId) }
        }
        TakeGroupCollapse.save(audio.collapsed, userId: collapseUser, projectId: session.project.id)
    }

    /// Collapse or expand: a view, like solo and zoom, never an undo step. A selected take
    /// that is hidden by it hands the selection to the one shown.
    private func toggleCollapse(_ group: TakeGroup) {
        if audio.collapsed.contains(group.id) {
            setCollapsed(group.id, false)
        } else {
            setCollapsed(group.id, true)
            if !selectedAudio.isDisjoint(with: group.members.map(\.id)) {
                selectedAudio.subtract(group.members.map(\.id))
                selectedAudio.insert(group.shown.id)
                audio.selectedId = group.shown.id
            }
        }
    }

    /// ⌥↑ / ⌥↓ (and VoiceOver's adjust): the previous or next take of the group becomes active.
    /// It shows at once; five presses in a row are one step, sent with the group as it was
    /// before the first (its `ifActiveId`), once the presses stop.
    private func stepTake(in group: TakeGroup, by step: Int) {
        guard session.canEdit, let to = group.neighbour(step), let body = group.activating(to.id) else { return }
        let before = TimelineTakeStep(group: group, takeId: group.shown.id)
        audio.apply(body.states(groupId: group.id))
        takeRun.push(group.id, before: before, after: TimelineTakeStep(group: group, takeId: to.id))
    }

    /// A body with each clip's id as it is now (an undo or redo may have uploaded it again).
    private func liveBody(_ body: TakeGroupBody) -> TakeGroupBody {
        TakeGroupBody(activeId: body.activeId.map(live), members: body.members.map { TakeGroupMember(id: live($0.id), muted: $0.muted) },
                      released: body.released.map { TakeGroupMember(id: live($0.id), muted: $0.muted) }, ifActiveId: body.ifActiveId.map(live))
    }

    private enum GroupWrite { case done(TakeGroupAnswer), stale, failed }

    /// Writes a take group. A write someone else's change made impossible (409 `stale`) writes
    /// nothing; the timeline says so (`name`: the step) and reads the clips again.
    private func writeGroup(_ groupId: String, _ body: TakeGroupBody, name: String) async -> GroupWrite {
        let body = liveBody(body)
        do {
            let answer = try await session.api.putTakeGroup(groupId, projectId: session.project.id, body)
            audio.apply(body.states(groupId: groupId))
            return .done(answer)
        } catch let stale where stale.isTakeGroupStale {
            showNotice(TakeGroups.staleNotice(name), kind: .warning)
            await loadTracks()
            return .stale
        } catch {
            self.error = Self.message(for: error)
            await loadTracks()
            return .failed
        }
    }

    /// One take group change as one undo step: `after` now, the server's `before` on ⌘Z,
    /// `after` again on ⇧⌘Z. The app always sends `ifActiveId`; a ⌘Z or ⇧⌘Z after someone
    /// else changed the group writes nothing and the step leaves the history.
    private func changeGroup(_ groupId: String, name: String, after: TakeGroupBody, then: @escaping @MainActor (TakeGroupAnswer) -> Void = { _ in }) {
        guard session.canEdit else { return }
        let before = EditRef<TakeGroupBody?>(nil)
        history.attemptChecked(name, undoManager: undoManager,
                               perform: {
                                   guard case .done(let answer) = await writeGroup(groupId, after, name: name) else { return false }
                                   before.value = answer.before
                                   then(answer)
                                   return true
                               },
                               undo: {
                                   guard let body = before.value else { return true }
                                   if case .stale = await writeGroup(groupId, body, name: name) { return false }
                                   return true
                               })
    }

    /// "Byt aktiv take": `id` is heard, every other take muted. One step per switch.
    private func activateTake(_ id: String, in group: TakeGroup) {
        guard let body = group.activating(id) else { return }
        let collapsed = audio.collapsed.contains(group.id)
        let spoken = group.members.first { $0.id == id }?.originalName ?? ""
        changeGroup(group.id, name: L("timeline.takes.undo.switch"), after: body) { [audio] _ in
            if collapsed || audio.selectedId.map(group.contains) == true {
                selectedAudio = [live(id)]
                audio.selectedId = live(id)
            }
            AccessibilityNotification.Announcement(L("takeGroups.announce.active", spoken)).post()
        }
    }

    /// "Samla takes": the clip's chain to its root as one group, collapsed. One step; ⌘Z gives
    /// back exactly the mutes there were.
    private func collectTakes(_ clip: AudioTrack) {
        guard let collect = TakeGroups.collect(clip, in: tracks) else { return }
        changeGroup(collect.groupId, name: L("timeline.takes.undo.collect"), after: collect.body) { _ in
            setCollapsed(collect.groupId, true)
            if let line = TakeGroups.heardAtOnceNotice(collect) { showNotice(line) }
        }
    }

    /// "Dela upp takes": every clip leaves the group with its mute; nothing starts to sound.
    private func ungroupTakes(_ group: TakeGroup) {
        changeGroup(group.id, name: L("timeline.takes.undo.ungroup"), after: group.ungrouping) { _ in
            setCollapsed(group.id, false)
        }
    }

    /// Ramps drawn over the clip where it fades in and out (as heard: overlapping fades on a
    /// short clip share it).
    private func fadeShape(_ entry: TimelineLayout.AudioEntry) -> some View {
        Canvas { ctx, size in
            let fades = entry.track.effectiveFades
            let fadeIn = fades.fadeIn * pixelsPerSecond
            let fadeOut = fades.fadeOut * pixelsPerSecond
            var shade = Path()
            var line = Path()
            if fadeIn > 0 {
                shade.move(to: .zero); shade.addLine(to: CGPoint(x: fadeIn, y: 0)); shade.addLine(to: CGPoint(x: 0, y: size.height)); shade.closeSubpath()
                line.move(to: CGPoint(x: 0, y: size.height)); line.addLine(to: CGPoint(x: fadeIn, y: 0))
            }
            if fadeOut > 0 {
                shade.move(to: CGPoint(x: size.width - fadeOut, y: 0)); shade.addLine(to: CGPoint(x: size.width, y: 0))
                shade.addLine(to: CGPoint(x: size.width, y: size.height)); shade.closeSubpath()
                line.move(to: CGPoint(x: size.width - fadeOut, y: 0)); line.addLine(to: CGPoint(x: size.width, y: size.height))
            }
            ctx.fill(shade, with: .color(.black.opacity(0.25)))
            ctx.stroke(line, with: .color(.primary.opacity(0.75)), lineWidth: 1.5)
        }
    }

    /// The round knob at a top corner that sets a fade by dragging (FCP style).
    private func fadeHandle(_ entry: TimelineLayout.AudioEntry, fadeIn: Bool, width: Double) -> some View {
        let fades = entry.track.effectiveFades
        let px = (fadeIn ? fades.fadeIn : fades.fadeOut) * pixelsPerSecond
        let x = fadeIn ? min(max(px, 9), width / 2) : max(width - max(px, 9), width / 2)
        return Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(.black.opacity(0.5), lineWidth: 1))
            .frame(width: 9, height: 9)
            .padding(4)
            .contentShape(.rect)
            .offset(x: x - 8.5, y: -2)
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            // action: timeline.fadehandtagen
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    guard let track = track(entry.id) else { return }
                    let delta = g.translation.width / pixelsPerSecond
                    let maxFade = track.maximumFade
                    var drag = fadeDrag[entry.id] ?? FadeDrag(fadeIn: track.fadeIn ?? 0, fadeOut: track.fadeOut ?? 0)
                    if fadeIn { drag.fadeIn = min(max(0, ((track.fadeIn ?? 0) + delta) * 10).rounded() / 10, maxFade) }
                    else { drag.fadeOut = min(max(0, ((track.fadeOut ?? 0) - delta) * 10).rounded() / 10, maxFade) }
                    fadeDrag[entry.id] = drag
                }
                .onEnded { _ in
                    guard let drag = fadeDrag[entry.id], let track = track(entry.id) else { return }
                    fadeDrag[entry.id] = nil
                    var state = track.clipState
                    state.fadeIn = drag.fadeIn
                    state.fadeOut = drag.fadeOut
                    editAudio(L("timeline.undo.fades"), [(track.id, state)])
                })
            .disabled(!session.canEdit || isLocked(entry.track))
            .help(fadeIn ? L("timeline.fadeIn.help", Localization.number(fades.fadeIn, fractionDigits: 1...1))
                         : L("timeline.fadeOut.help", Localization.number(fades.fadeOut, fractionDigits: 1...1)))
            .accessibilityLabel(fadeIn ? L("audioEditor.fadeIn.spoken") : L("audioEditor.fadeOut.spoken"))
            .accessibilityValue(SpokenValue.seconds(fadeIn ? fades.fadeIn : fades.fadeOut))
            .accessibilityIdentifier("timeline.audio.\(fadeIn ? "fadeInHandle" : "fadeOutHandle").\(entry.id)")
    }

    /// Edge handle that trims the clip. The left edge keeps the sound where it was in time
    /// (the clip's start moves with the cut), like the web.
    private func trimHandle(_ entry: TimelineLayout.AudioEntry, leading: Bool) -> some View {
        Rectangle().fill(.white.opacity(0.001)).frame(width: 7)
            .overlay(Rectangle().fill(.yellow.opacity(0.7)).frame(width: 2)) // status:ok category: a trim handle
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            // action: timeline.trimhandtagen
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    guard let track = track(entry.id), let saved = savedLayout.audio.first(where: { $0.id == track.id }) else { return }
                    var delta = g.translation.width / pixelsPerSecond
                    if snapping, !Self.modifiers.contains(.command) {
                        let edge = leading ? saved.start + delta : saved.end + delta
                        let targets = TimelineSnap.targets(in: savedLayout, playhead: playhead, excluding: [track.id])
                        delta += TimelineSnap.adjustment(edges: [edge], targets: targets, tolerance: snapTolerance)
                    }
                    let trim = leading
                        ? track.trimForDrag(start: track.startTime + delta, end: track.trimEnd)
                        : track.trimForDrag(start: track.startTime, end: track.trimEnd + delta)
                    audioTrimDrag[entry.id] = TrimDrag(start: trim.start, end: trim.end)
                }
                .onEnded { _ in
                    guard let trim = audioTrimDrag[entry.id], let track = track(entry.id) else { return }
                    audioTrimDrag[entry.id] = nil
                    editAudio(L("timeline.undo.trim"), [(track.id, track.trimmed(start: trim.start, end: trim.end))])
                })
            .disabled(!session.canEdit || isLocked(entry.track))
            .help(leading ? L("timeline.trimStart.help", Self.timecode(entry.track.startTime))
                          : L("timeline.trimEnd.help", Self.timecode(entry.track.trimEnd), Self.timecode(entry.track.duration)))
            .accessibilityLabel(leading ? L("audioEditor.trimStart.spoken") : L("audioEditor.trimEnd.spoken"))
            .accessibilityIdentifier("timeline.audio.\(leading ? "trimStart" : "trimEnd").\(entry.id)")
    }

    @ViewBuilder
    private func audioEditor(_ id: String, layout: TimelineLayout) -> some View {
        if let track = tracks.first(where: { $0.id == id }) {
            TimelineAudioEditor(
                track: track, canEdit: session.canEdit && !isLocked(track),
                isMuted: Binding(get: { mutedTracks.contains(id) }, set: { if $0 != mutedTracks.contains(id) { toggleMute(id) } }),
                shots: layout.shots.enumerated().map { (id: $1.shot.id, name: "\($0 + 1). \($1.shot.name)") },
                onVolume: { v in var s = track.clipState; s.volume = v; editAudio(L("timeline.undo.volume"), [(id, s)]) },
                onFades: { fadeIn, fadeOut in
                    var s = track.clipState; s.fadeIn = fadeIn; s.fadeOut = fadeOut
                    editAudio(L("timeline.undo.fades"), [(id, s)])
                },
                onTrim: { start, end in editAudio(L("timeline.undo.trim"), [(id, track.trimmed(start: start, end: end))]) },
                onLink: { shotId in link(id, to: shotId) },
                // The clip's own shared mute, where the server has it (a take's original is muted so).
                onMuteForAll: track.muted == nil ? nil : { muted in
                    var s = track.clipState
                    s.muted = muted
                    if muted { editAudio(L("timeline.undo.clipMute"), [(id, s)]) } else { editAudio(L("timeline.undo.clipUnmute"), [(id, s)]) }
                },
                transcript: TranscriptSection.Context(api: session.api, projectId: session.project.id, canEdit: session.canEdit, undoManager: undoManager),
                siblingEdit: jammerAction(track, editable: session.canEdit && !isLocked(track)),
                onDelete: { editingAudio = nil; deleteAudio([id]) })
        }
    }

    // MARK: Edit in Jämmer

    private var jammer: JammerEditController { ProductionToolsState.of(session).jammer }

    /// "Redigera i Jämmer" (only when Jämmer is installed), or "Sluta redigera i Jämmer" while
    /// the clip (or the take its link made) is linked. Free: the take goes up with the free
    /// audio upload.
    private func jammerAction(_ clip: AudioTrack, editable: Bool) -> TimelineAudioEditor.SiblingEdit? {
        let jammer = jammer
        if jammer.isLinked(clip.id) {
            return .init(title: L("timeline.jammer.stop", jammer.app.name), systemImage: "link.badge.minus", enabled: true,
                         help: jammer.link(for: clip.id)?.status ?? "") { jammer.unlink(clip.id) }
        }
        guard jammer.isAvailable else { return nil }
        let undoManager = undoManager
        return .init(title: L("timeline.jammer.edit", jammer.app.name), systemImage: "waveform.badge.magnifyingglass", enabled: editable,
                     help: L("timeline.jammer.edit.help", jammer.app.name)) {
            jammer.edit(clip, undoManager: undoManager)
        }
    }

    @ViewBuilder
    private func jammerItem(_ clip: AudioTrack, editable: Bool) -> some View {
        // While the clip is linked the menu still offers the hand-over: the same working copy
        // again (`LinkedEditMenu`; Jämmer may have been quit since).
        let jammer = jammer
        if LinkedEditMenu.items(isLinked: jammer.isLinked(clip.id), isAvailable: jammer.isAvailable) == [.edit, .stop] {
            let undoManager = undoManager
            // action: timeline.klippmenynRedigeraIJammer
            Button(L("timeline.jammer.edit", jammer.app.name), systemImage: "waveform.badge.magnifyingglass") { jammer.edit(clip, undoManager: undoManager) }
                .disabled(!editable)
        }
        if let action = jammerAction(clip, editable: editable) {
            // action: timeline.klippmenynRedigeraIJammer, timeline.klippmenynSlutaRedigeraIJammer
            Button(action.title, systemImage: action.systemImage, action: action.perform)
                .disabled(!action.enabled)
                .help(action.help)
        }
    }

    @ViewBuilder
    private func jammerBadge(_ clipId: String) -> some View {
        let jammer = jammer
        if let link = jammer.link(for: clipId) {
            SiblingEditBadge(app: jammer.app)
                .fixedSize()
                .padding(.trailing, 10).padding(.bottom, 3)
                .help(L("timeline.jammer.linked.help", jammer.app.name, link.status))
                .allowsHitTesting(false)
                .accessibilityIdentifier("timeline.audio.jammerBadge.\(clipId)")
        }
    }

    // MARK: Lipsync

    @ViewBuilder
    private func lipsyncMenu(_ entry: TimelineLayout.ShotEntry, layout: TimelineLayout) -> some View {
        let video = (entry.shot.selectedTake?.asset?.url).flatMap { app.api.resolveMediaURL($0) }
        let overlapping = layout.audio.filter { $0.start < entry.end && $0.end > entry.start }
        let hasVideo = video.map { ImagePipeline.isVideo($0) } == true && session.canEdit
        switch LipsyncMenu.state(hasVideoTake: hasVideo, soundNames: overlapping.map(\.track.originalName)) {
        case .needsVideoTake:
            Divider()
            Text(LipsyncMenu.needsVideoTakeTitle)
        case .sounds:
            if let video {
                Divider()
                Menu(LipsyncMenu.title) {
                    ForEach(overlapping) { audio in
                        // action: timeline.shotmenynLappsynkLjudBetalt
                        Button(audio.track.originalName) { lipsync(entry, audio: audio, videoURL: video) }
                    }
                    if overlapping.isEmpty { Text(L("portrait.menu.noSound")) }
                }
            }
        }
    }

    /// Reads the workspace's lip-sync model (free), asks with its price, then starts the paid run.
    private func lipsync(_ entry: TimelineLayout.ShotEntry, audio: TimelineLayout.AudioEntry, videoURL: URL) {
        Task {
            do {
                let workspaceId = session.project.workspaceId
                let settings = try await session.api.workspaceSettings(workspaceId)
                guard let model = settings.defaultLipsyncModel, !model.isEmpty else {
                    error = L("timeline.lipsync.noModel")
                    return
                }
                // The server runs three lip-sync models and refuses any other; say so before the question.
                guard LipsyncModels.isKnown(model) else {
                    error = LipsyncModels.unsupported(model)
                    return
                }
                // A server that does not say how it uploads is one that uploads the video and the
                // sound publicly and never removes them: nothing is sent to it.
                guard let uploadAccess = settings.uploadAccess else {
                    error = FalPrivacyText.lipsyncNeedsNewerServer
                    return
                }
                let request = LipsyncRequest(videoUrl: videoURL.absoluteString, audioTrackId: audio.track.id,
                                             shotStartTime: entry.start, shotDuration: entry.duration,
                                             audioTimelineOffset: audio.start, audioTrimStart: audio.track.startTime,
                                             model: model, workspaceId: workspaceId,
                                             projectId: session.project.id, shotId: entry.shot.id)
                let action = PaidAction.lipsync(shotName: entry.shot.name, audioName: audio.track.originalName,
                                                modelId: model, seconds: entry.duration, workspaceId: workspaceId,
                                                uploadAccess: uploadAccess)
                session.paid.ask(action) {
                    Task { await session.generation.generateLipsync(request, shotName: entry.shot.name) }
                }
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }

    // MARK: Talking portrait

    /// A shot whose selected take is a still picture: the picture and a sound under the shot
    /// become a film of the person speaking (Hedra), the shot's new take.
    @ViewBuilder
    private func portraitMenu(_ entry: TimelineLayout.ShotEntry, layout: TimelineLayout) -> some View {
        let picture = (entry.shot.selectedTake?.asset?.url).flatMap { app.api.resolveMediaURL($0) }
        let overlapping = layout.audio.filter { $0.start < entry.end && $0.end > entry.start }
        if let picture, !ImagePipeline.isVideo(picture), session.canEdit {
            Menu(L("portrait.menu.title"), systemImage: "person.wave.2") {
                ForEach(overlapping) { audio in
                    // action: timeline.shotmenynTalandePortrattLjudBetalt
                    Button(audio.track.originalName) { talkingPortrait(entry, audio: audio, pictureURL: picture) }
                }
                if overlapping.isEmpty { Text(L("portrait.menu.noSound")) }
            }
            .help(L("portrait.menu.help"))
            .accessibilityIdentifier("timeline.shot.portrait")
        }
    }

    /// Reads the server's talking-portrait model (free), asks (at the register's price for the shot's
    /// length, or unknown when the server states none), then starts the paid run.
    private func talkingPortrait(_ entry: TimelineLayout.ShotEntry, audio: TimelineLayout.AudioEntry, pictureURL: URL) {
        Task {
            do {
                let workspaceId = session.project.workspaceId
                let catalog = try await session.api.modelCatalog(workspaceId: workspaceId)
                guard let model = catalog.portraitModels?.first else {
                    error = L("portrait.notOnServer")
                    return
                }
                let request = TalkingPortraitRequest(imageUrl: pictureURL.absoluteString, audioTrackId: audio.track.id,
                                                     shotStartTime: entry.start, shotDuration: entry.duration,
                                                     audioTimelineOffset: audio.start, audioTrimStart: audio.track.startTime,
                                                     model: model.id, workspaceId: workspaceId,
                                                     projectId: session.project.id, shotId: entry.shot.id)
                let action = PaidAction.talkingPortrait(shotName: entry.shot.name, audioName: audio.track.originalName,
                                                        modelName: model.name, seconds: entry.duration, workspaceId: workspaceId,
                                                        price: model.price)
                session.paid.ask(action) {
                    Task { await session.generation.generateTalkingPortrait(request, shotName: entry.shot.name) }
                }
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }

    // MARK: Loading

    private func loadTracks() async {
        do {
            try await audio.load(api: session.api, projectId: session.project.id)
            let ids = Set(tracks.map(\.id))
            selectedAudio = selectedAudio.intersection(ids)
            error = nil
        } catch { self.error = UserFacingError.message(for: error) }
    }

    /// Reloads the tracks and audio clips when a collaborator changes them (`audio:changed`,
    /// `tracks:changed`, `shots:changed`) and after
    /// the event socket reconnects (events sent meanwhile are lost). Waits for this
    /// timeline's own saves first, so a reload never shows a half-saved edit.
    private func followAudioChanges() async {
        var pending: Task<Void, Never>?
        for await event in session.serverEvents() {
            let reload: Bool
            switch event {
            case .audioChanged(let projectId), .tracksChanged(let projectId): reload = projectId == session.project.id
            case .shotsChanged(let projectId, _): reload = projectId == session.project.id   // linked audio follows its shots
            case .connectionChanged(let connected): reload = connected
            default: reload = false
            }
            guard reload else { continue }
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                await history.idle()
                await loadTracks()
            }
        }
        pending?.cancel()
    }

    private var mutesKey: String { "timelineMuted.\(session.project.id)" }

    /// Adds the saved mutes (a sibling take may already have muted the clip it replaced).
    private func loadMutes() {
        mutedTracks.formUnion(UserDefaults.standard.stringArray(forKey: mutesKey) ?? [])
    }

    private func saveMutes() {
        UserDefaults.standard.set(mutedTracks.sorted(), forKey: mutesKey)
    }

    private func toggleMute(_ id: String) {
        if mutedTracks.contains(id) { mutedTracks.remove(id) } else { mutedTracks.insert(id) }
    }

    // MARK: Selection

    private func selectAudio(_ id: String) {
        // action: timeline.klickLaggerTillIMarkeringen
        if !KeyModifiers(Self.modifiers).isDisjoint(with: TimelineKeys.extendSelection) {
            if selectedAudio.contains(id) { selectedAudio.remove(id) } else { selectedAudio.insert(id) }
        } else {
            selectedAudio = [id]
        }
        // The session's selection (what the Copilot and sibling tools act on): the last clicked.
        audio.selectedId = selectedAudio.contains(id) ? id : selectedAudio.first
    }

    // MARK: Audio edits (each one undo step)

    /// The id a clip has now (it changes when an undo or redo uploads it again).
    private func live(_ id: String) -> String {
        var current = id
        var hops = 0
        while let next = aliases.value[current], hops < 64 { current = next; hops += 1 }
        return current
    }

    private func track(_ id: String) -> AudioTrack? {
        let id = live(id)
        return tracks.first { $0.id == id }
    }

    private func setLocal(_ id: String, _ state: AudioClipState) {
        let id = live(id)
        if let i = tracks.firstIndex(where: { $0.id == id }) { tracks[i].apply(state) }
    }

    /// Changes one or more clips as a single undo step named `name`.
    private func editAudio(_ name: String, _ changes: [(id: String, after: AudioClipState)]) {
        guard session.canEdit else { return }
        // A locked track's clips stay as they are, and nothing moves into a locked track.
        if let blocked = changes.lazy.compactMap({ change -> TimelineTrack? in
            guard let track = track(change.id) else { return nil }
            if let lane = audio.lane(track.trackId), lane.locked { return lane }
            if let lane = audio.lane(change.after.trackId), lane.locked { return lane }
            return nil
        }).first {
            error = TimelineTrack.lockedMessage(blocked.name)
            return
        }
        let steps = changes.compactMap { change -> (id: String, before: AudioClipState, after: AudioClipState)? in
            guard let track = track(change.id), track.clipState != change.after else { return nil }
            return (track.id, track.clipState, change.after)
        }
        guard !steps.isEmpty else { return }
        for step in steps { setLocal(step.id, step.after) }
        history.perform(name, undoManager: undoManager,
                        perform: { for step in steps { await saveAudio(step.id, step.after) } },
                        undo: { for step in steps { await saveAudio(step.id, step.before) } })
    }

    private func saveAudio(_ id: String, _ state: AudioClipState) async {
        let id = live(id)
        setLocal(id, state)
        do { try await session.api.setAudioState(id, projectId: session.project.id, state) }
        catch {
            self.error = Self.message(for: error, track: audio.lane(state.trackId)?.name)
            await loadTracks()
        }
    }

    /// A server error as the timeline shows it (a locked track in words).
    private static func message(for error: Error, track: String? = nil) -> String {
        if (error as? APIError)?.isTrackLocked == true { return TimelineTrack.lockedMessage(track) }
        return UserFacingError.message(for: error)
    }

    /// Whether the clip's track is locked (its clips can't be dragged, trimmed or deleted).
    private func isLocked(_ clip: AudioTrack) -> Bool { audio.lane(clip.trackId)?.locked == true }

    /// The project's clips in a track (on every story, not only this timeline).
    private func clips(in trackId: String) -> [AudioTrack] { tracks.filter { $0.trackId == trackId } }

    private func showNotice(_ text: String, kind: StatusKind = .info) {
        notice = text
        noticeKind = kind
        Task {
            try? await Task.sleep(for: .seconds(5))
            if notice == text { notice = nil }
        }
    }

    /// Live preview of dragging clips: every selected clip moves with the one under the
    /// pointer, and the dragged clip's edges snap.
    private func dragAudio(_ entry: TimelineLayout.AudioEntry, by delta: Double, rows dy: Double = 0) {
        guard session.canEdit else { return }
        if audioStartDrag.isEmpty, !selectedAudio.contains(entry.id) { selectedAudio = [entry.id] }
        let saved = savedLayout
        let moving = selectedAudio.contains(entry.id) ? selectedAudio : [entry.id]
        // Up or down whole rows, counted as drawn (an expanded take group's track has a row per
        // member): into the track of the row it reaches (every selected clip moves as many rows).
        // Within its own track's rows a clip stays where it is: a member of an expanded group
        // changes only its time, never its group or its row.
        if !saved.lanes.isEmpty {
            let shift = Int((dy / (Self.laneHeight + 4)).rounded())
            var targets: [String: String] = [:]
            if shift != 0 {
                for clip in saved.audio where moving.contains(clip.id) {
                    let lane = min(max(0, saved.lane(atRow: saved.row(of: clip) + shift)), saved.lanes.count - 1)
                    if lane != clip.lane { targets[clip.id] = saved.lanes[lane].id }
                }
            }
            if audioTrackDrag != targets { audioTrackDrag = targets }
        }
        let starts = Dictionary(saved.audio.filter { moving.contains($0.id) }.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        guard let start = starts[entry.id] else { return }
        var shift = delta
        if snapping, !Self.modifiers.contains(.command) {
            let targets = TimelineSnap.targets(in: saved, playhead: playhead, excluding: moving)
            shift += TimelineSnap.adjustment(edges: [start + delta, start + delta + entry.duration], targets: targets,
                                             tolerance: snapTolerance)
        }
        // Nothing before 0: the whole group stops at the start.
        shift = max(shift, -(starts.values.min() ?? 0))
        audioStartDrag = starts.mapValues { ($0 + shift) }
    }

    /// Saves a drag. Clips never overlap within a track: dropped on another clip, they go to
    /// the nearest free spot in the track (earlier or later, whichever is closer) and the
    /// timeline says so. Nothing moves into a locked track.
    private func commitAudioMove() {
        let drags = audioStartDrag
        let rows = audioTrackDrag
        audioStartDrag = [:]
        audioTrackDrag = [:]
        guard !drags.isEmpty else { return }
        let saved = savedLayout
        if let locked = rows.values.lazy.compactMap({ audio.lane($0) }).first(where: \.locked) {
            error = TimelineTrack.lockedMessage(locked.name)
            return
        }
        var shift = 0.0
        if let first = saved.lanes.first {
            let moving = drags.compactMap { id, start -> TrackPlacement.Moving? in
                guard let clip = saved.audio.first(where: { $0.id == id }) else { return nil }
                return .init(id: id, start: start, length: clip.duration,
                             trackId: rows[id] ?? saved.lane(clip.lane)?.id ?? first.id)
            }
            shift = TrackPlacement.shift(moving, among: saved.occupied(excluding: Set(drags.keys)))
            if shift != 0 {
                showNotice(drags.count == 1 ? L("timeline.notice.placed.one") : L("timeline.notice.placed.many"))
            }
        }
        let shotStarts = Dictionary(saved.shots.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        let changes = drags.compactMap { id, start -> (id: String, after: AudioClipState)? in
            guard let track = track(id) else { return nil }
            var state = track.moved(to: (max(0, start + shift) * 1000).rounded() / 1000,
                                    shotStart: track.linkedShotId.flatMap { shotStarts[$0] })
            if let row = rows[id] { state.trackId = row }
            return (id, state)
        }
        let across = !rows.isEmpty
        editAudio(across && changes.count == 1 ? L("timeline.undo.moveClipsToTrack", count: 1)
                                                : L("timeline.undo.moveClips", count: changes.count), changes)
    }

    /// Moves clips to another track where they are in time (or the nearest free spot there).
    private func moveClips(_ ids: Set<String>, to trackId: String) {
        let saved = savedLayout
        let entries = saved.audio.filter { ids.contains($0.id) }
        guard !entries.isEmpty else { return }
        let moving = entries.map { TrackPlacement.Moving(id: $0.id, start: $0.start, length: $0.duration, trackId: trackId) }
        let shift = TrackPlacement.shift(moving, among: saved.occupied(excluding: ids))
        if shift != 0 { showNotice(L("timeline.notice.placed.one")) }
        let shotStarts = Dictionary(saved.shots.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        let changes = entries.compactMap { entry -> (id: String, after: AudioClipState)? in
            guard let track = track(entry.id) else { return nil }
            var state = shift == 0 ? track.clipState
                : track.moved(to: ((entry.start + shift) * 1000).rounded() / 1000, shotStart: track.linkedShotId.flatMap { shotStarts[$0] })
            state.trackId = trackId
            return (entry.id, state)
        }
        editAudio(L("timeline.undo.moveClipsToTrack", count: changes.count), changes)
    }

    /// Links the clip to a shot where it stands now, or frees it at its current position.
    /// The absolute position is stored either way, so a clip whose shot disappears stays put.
    private func link(_ id: String, to shotId: String?) {
        let saved = savedLayout
        guard let track = track(id), track.linkedShotId != shotId,
              let start = saved.audio.first(where: { $0.id == track.id })?.start else { return }
        var state = track.clipState
        state.linkedShotId = shotId
        state.timelineOffset = start
        if let shotId {
            state.clipRelativeOffset = max(0, start - (saved.shots.first { $0.id == shotId }?.start ?? 0))
        }
        editAudio(shotId == nil ? L("timeline.undo.unlinkClip") : L("timeline.undo.linkClip"), [(track.id, state)])
    }

    /// A local copy of a clip's file, so an undo can upload it again after a delete.
    private func keepCopy(of track: AudioTrack) async -> URL? {
        guard let remote = app.api.resolveMediaURL(track.url) else { return nil }
        // (The download's own temporary file is removed when it does not become the copy.)
        return await TimelineUndoCopy.download(remote, named: Self.copyName(track))
    }

    /// The name the copy is uploaded under: the clip's own name, with the stored file's
    /// extension (the server keeps audio as WAV).
    private static func copyName(_ track: AudioTrack) -> String {
        let stored = (track.url as NSString).pathExtension
        let base = (track.originalName as NSString).deletingPathExtension
        let own = (track.originalName as NSString).pathExtension
        return stored.isEmpty || own.lowercased() == stored.lowercased() ? track.originalName : "\(base).\(stored)"
    }

    /// Uploads a kept copy as a clip with `state`; returns its id.
    private func reupload(_ file: URL, sceneId: String?, state: AudioClipState) async -> String? {
        do {
            let track = try await session.api.uploadAudio(file, projectId: session.project.id, sceneId: sceneId)
            try await session.api.setAudioState(track.id, projectId: session.project.id, state)
            return track.id
        } catch {
            self.error = UserFacingError.message(for: error)
            return nil
        }
    }

    /// Uploads kept copies again as the clips that were deleted: their place, mix, shared mute,
    /// shot and the clip each is a take of, with the ids they had where the server can
    /// (`DeletedAudioRestore`). The clips' refs get the ids they have now.
    private func restoreDeleted(_ kept: [(ref: EditRef<String>, file: URL, clip: DeletedAudioClip)]) async {
        let server = DeletedAudioServer(api: session.api, projectId: session.project.id, server: (try? await session.api.account())?.server)
        let items = kept.map { k in
            var clip = k.clip
            clip.id = k.ref.value
            clip.sourceTrackId = clip.sourceTrackId.map(live)
            return DeletedAudioRestore.Item(clip: clip, file: k.file)
        }
        let present = Set(tracks.map(\.id))
        let restored = await DeletedAudioRestore.restoreAll(items, on: server, live: live, exists: { present.contains($0) })
        for k in kept {
            guard let now = restored.ids[k.ref.value] else { continue }
            if now != k.ref.value { aliases.value[k.ref.value] = now }
            k.ref.value = now
        }
        if let failure = restored.failure { self.error = UserFacingError.message(for: failure) }
        // Back in the take groups they were in (the upload put them in none).
        let back = kept.compactMap { k in restored.ids[k.ref.value].map { (clip: k.clip, id: $0) } }
        guard audio.takeGroupsSupported, back.contains(where: { $0.clip.takeGroupId != nil }) else { return }
        await loadTracks()
        for write in DeletedAudioRestore.rejoining(back, in: tracks) {
            do { _ = try await session.api.putTakeGroup(write.groupId, projectId: session.project.id, write.body) }
            catch { self.error = Self.message(for: error) }
        }
    }

    private func removeTrack(_ id: String) async {
        do { try await session.api.deleteAudio(live(id), projectId: session.project.id) }
        catch { self.error = UserFacingError.message(for: error) }
    }

    /// Deletes clips as one undo step. Their files are copied first, so ⌘Z can bring them back.
    private func deleteAudio(_ ids: Set<String>) {
        let victims = ids.compactMap { track($0) }
        guard session.canEdit, !victims.isEmpty else { return }
        if let locked = victims.first(where: isLocked) {
            error = TimelineTrack.lockedMessage(audio.lane(locked.trackId)?.name)
            return
        }
        Task {
            // A copy of every clip, or none: when one cannot be made, the copies already made
            // are removed again (nothing is deleted, so no undo step will ever use them).
            let copies: [URL]
            switch await TimelineUndoCopy.all(victims, copy: { await keepCopy(of: $0) }) {
            case .success(let files): copies = files
            case .failure(let failure):
                error = L("timeline.audio.copyFailed", failure.item.originalName)
                return
            }
            // The takes that stay: the delete clears their link on the server, the undo links them again.
            let staying = tracks.filter { t in !victims.contains { $0.id == t.id } }
            let kept = zip(victims, copies).map { track, file in
                (ref: EditRef(track.id), file: file, clip: DeletedAudioClip(track, name: Self.copyName(track), others: staying))
            }
            selectedAudio.subtract(victims.map(\.id))
            tracks.removeAll { t in kept.contains { $0.ref.value == t.id } }
            history.perform(L("timeline.audio.delete", count: kept.count), undoManager: undoManager,
                            perform: {
                                for k in kept { await removeTrack(k.ref.value) }
                                await loadTracks()
                            },
                            undo: {
                                await restoreDeleted(kept)
                                await loadTracks()
                            })
        }
    }

    /// Uploads audio files one after another from `start`, as one undo step.
    private func upload(_ urls: [URL], at start: Double, securityScoped: Bool = false) {
        let audio = urls.filter { APIClient.audioTypes[$0.pathExtension.lowercased()] != nil }
        guard !audio.isEmpty, session.canEdit else {
            error = L("timeline.audio.importOnly")
            return
        }
        let sceneId = session.store.selectedSceneId
        Task {
            var at = start
            var added: [(ref: EditRef<String>, file: URL, state: AudioClipState)] = []
            for file in audio {
                var kept: URL?
                do {
                    let copy = securityScoped
                        ? try await withSecurityScopedAccess(file) { try TimelineUndoCopy.stash(file, named: file.lastPathComponent, move: false) }
                        : try TimelineUndoCopy.stash(file, named: file.lastPathComponent, move: false)
                    kept = copy
                    // The server puts it at `at` in the first track with room there.
                    let track = try await session.api.uploadAudio(copy, projectId: session.project.id, sceneId: sceneId,
                                                                  timelineOffset: (at * 1000).rounded() / 1000)
                    var state = track.clipState
                    state.timelineOffset = (at * 1000).rounded() / 1000
                    // An older server ignores the offset in the upload.
                    if abs(track.timelineOffset - state.timelineOffset) > 0.0005 {
                        try await session.api.setAudioState(track.id, projectId: session.project.id, state)
                    }
                    added.append((EditRef(track.id), copy, state))
                    kept = nil
                    at += track.playLength
                } catch {
                    // The file never became a clip: no undo step will use its copy.
                    if let kept { TimelineUndoCopy.discard(kept) }
                    self.error = UserFacingError.message(for: error)
                }
            }
            await loadTracks()
            guard !added.isEmpty else { return }
            selectedAudio = Set(added.map(\.ref.value))
            history.record(L("timeline.undo.addAudio", count: added.count), undoManager: undoManager,
                           undo: {
                               for a in added { await removeTrack(a.ref.value) }
                               await loadTracks()
                           },
                           redo: {
                               for a in added {
                                   guard let new = await reupload(a.file, sceneId: sceneId, state: a.state) else { continue }
                                   aliases.value[a.ref.value] = new
                                   a.ref.value = new
                               }
                               await loadTracks()
                           })
        }
    }

    /// Selected audio clips under the playhead (what ⌘B cuts first).
    private func audioSplitTargets(_ layout: TimelineLayout) -> [String] {
        layout.audio.filter { selectedAudio.contains($0.id) && playhead > $0.start + 0.1 && playhead < $0.end - 0.1 }.map(\.id)
    }

    private func splitAtPlayhead() {
        let audio = audioSplitTargets(layout)
        if audio.isEmpty { splitShot() } else { splitAudio(audio, at: playhead) }
    }

    /// One clip's cut, worked out before anything is sent.
    private struct AudioSplit {
        let id: String
        let sceneId: String?
        let before: AudioClipState
        let left: AudioClipState
        let right: AudioClipState
        let file: URL
        /// The right part's id (a new one at every redo).
        let rightRef = EditRef<String?>(nil)
    }

    /// Cuts the clips in two at `time`, as ONE undo step "Dela 3 ljudklipp": the left part
    /// keeps its fade-in, the right part (the same file uploaded again) keeps the fade-out, and
    /// there is no fade at the cut. Every file is fetched first, so which ⌘Z takes what never
    /// depends on which download was done first; ⌘Z puts them back in the opposite order.
    private func splitAudio(_ ids: [String], at time: Double) {
        guard session.canEdit else { return }
        let plans: [(AudioTrack, AudioClipState, AudioClipState, AudioClipState)] = ids.compactMap { id in
            guard let track = track(id), !isLocked(track), let entry = savedLayout.audio.first(where: { $0.id == track.id }),
                  time > entry.start + 0.1, time < entry.end - 0.1 else { return nil }
            let fileTime = ((track.startTime + time - entry.start) * 1000).rounded() / 1000
            let before = track.clipState
            var left = before
            left.endTime = fileTime
            left.fadeOut = 0
            var right = before
            right.startTime = fileTime
            right.fadeIn = 0
            if track.linkedShotId != nil { right.clipRelativeOffset = before.clipRelativeOffset + fileTime - before.startTime }
            else { right.timelineOffset = (time * 1000).rounded() / 1000 }
            return (track, before, left, right)
        }
        guard !plans.isEmpty else { return }
        Task {
            var splits: [AudioSplit] = []
            for (track, before, left, right) in plans {
                guard let file = await keepCopy(of: track) else {
                    error = L("timeline.audio.splitFetchFailed")
                    return
                }
                splits.append(AudioSplit(id: track.id, sceneId: track.sceneId, before: before, left: left, right: right, file: file))
            }
            for split in splits { setLocal(split.id, split.left) }
            history.perform(L("timeline.undo.splitAudio", count: splits.count), undoManager: undoManager,
                            perform: {
                                var selected: Set<String> = []
                                for split in splits {
                                    await saveAudio(split.id, split.left)
                                    guard let new = await reupload(split.file, sceneId: split.sceneId, state: split.right) else { continue }
                                    // The new part is a copy of the same file: its transcript goes with it.
                                    await TranscriptSplit.copy(api: session.api, projectId: session.project.id, from: live(split.id), to: new)
                                    if let old = split.rightRef.value { aliases.value[old] = new }
                                    split.rightRef.value = new
                                    selected.formUnion([live(split.id), new])
                                }
                                if !selected.isEmpty { selectedAudio = selected }
                                await loadTracks()
                            },
                            undo: {
                                for split in splits.reversed() {
                                    if let r = split.rightRef.value { await removeTrack(r) }
                                    await saveAudio(split.id, split.before)
                                }
                                await loadTracks()
                            })
        }
    }

    // MARK: Shot edits (each one undo step)

    /// A new length moves the shots after it, and the audio linked to them: the server does
    /// it in one transaction and puts a clip that would now overlap another in its track in
    /// the first unlocked track where it fits, or a new one. One undo step, which puts the
    /// length and the tracks back exactly. Refused, like a move, when it would shift linked
    /// audio in a locked track: then the timeline offers "Lås upp spåret och ändra".
    private func setShotDuration(_ shot: Shot, to duration: Double) {
        let before = Self.length(of: shot)
        let id = shot.id
        guard session.canEdit, abs(before - duration) > 0.001 else { shotDurationDrag[id] = nil; return }
        // "Moving" for the locked-track check: the shots after it on this timeline.
        let later = Set(storyShots.drop { $0.id != id }.dropFirst().map(\.id))
        let move = LinkedAudioMoveEdit.Move.length(id: id, from: before, to: duration)
        let locked = LinkedAudio.lockedTracks(for: later, clips: tracks, tracks: lanes)
        if !locked.isEmpty {
            shotDurationDrag[id] = nil
            session.shotEditor.offer = ShotEditor.UnlockOffer(move: move, name: ShotLengthEditor.actionName, tracks: locked)
            return
        }
        commitMove(move, name: ShotLengthEditor.actionName, unlock: [], movingShots: later,
                   done: { shotDurationDrag[id] = nil })
    }

    private func setClipLengths(_ lengths: [Double], in entry: TimelineLayout.ShotEntry) {
        let before = entry.segments.map(\.duration)
        let id = entry.shot.id
        guard lengths != before else { clipDurationDrag[id] = nil; return }
        history.perform(L("timeline.undo.moveClipBoundary"), undoManager: undoManager,
                        perform: {
                            await session.store.setClipDurations(lengths, in: id)
                            clipDurationDrag[id] = nil
                            if let message = session.store.lastError { error = message }
                        },
                        undo: { await session.store.setClipDurations(before, in: id) })
    }

    private func setSlip(_ clipId: String, from original: Double, to value: Double) {
        guard abs(value - original) > 0.005 else { slipDrag[clipId] = nil; return }
        history.perform(L("timeline.undo.slip"), undoManager: undoManager,
                        perform: {
                            await session.store.updateClip(clipId, ClipPatch(clipStartOffset: value))
                            slipDrag[clipId] = nil
                        },
                        undo: { await session.store.updateClip(clipId, ClipPatch(clipStartOffset: original)) })
    }

    /// Puts the shot where its centre was dropped: among the shots of the scene it lands in
    /// (its own or another scene of the story), or into an empty scene's placeholder. Linked
    /// audio follows the shot (to another track where it would overlap).
    private func moveShot(_ shot: Shot, toward center: Double, layout: TimelineLayout) {
        guard let from = session.store.place(of: shot.id),
              let to = layout.dropPlace(for: shot.id, center: center, emptyScenes: emptyScenes(layout)) else { return }
        guard to.sceneId != from.sceneId || to.index != from.index else { return }
        startMove(.shot(id: shot.id, from: .init(sceneId: from.sceneId, index: from.index), to: to),
                  name: to.sceneId == from.sceneId ? L("timeline.undo.moveShot") : L("timeline.undo.moveShotToScene"), movingShots: [shot.id])
    }

    /// Moves a scene (dragged by `delta` seconds on the scene row) in its story's order.
    private func moveScene(_ span: TimelineLayout.SceneSpan, by delta: Double, layout: TimelineLayout) {
        guard session.canEdit, let storyId = storyScenes.first?.story.id else { return }
        let order = session.store.sceneOrder(in: storyId)
        let center = span.start + span.duration / 2 + delta
        let others = layout.scenes.filter { $0.sceneId != span.sceneId }
        var next = order.filter { $0 != span.sceneId }
        if let before = others.first(where: { $0.start + $0.duration / 2 > center }), let i = next.firstIndex(of: before.sceneId) {
            next.insert(span.sceneId, at: i)
        } else if let after = others.last, let i = next.firstIndex(of: after.sceneId) {
            next.insert(span.sceneId, at: i + 1)
        } else {
            next.append(span.sceneId)
        }
        guard next != order else { return }
        startMove(.scenes(storyId: storyId, from: order, to: next), name: L("timeline.undo.moveScene"),
                  movingShots: LinkedAudio.movingShots(from: order, to: next, shots: { session.store.shots(in: $0) }))
    }

    /// A shot move or scene reorder. Audio linked to the moving shots in a locked track would
    /// refuse it: then the timeline offers to unlock the track and move.
    private func startMove(_ move: LinkedAudioMoveEdit.Move, name: String, movingShots: Set<String>) {
        guard session.canEdit else { return }
        let locked = LinkedAudio.lockedTracks(for: movingShots, clips: tracks, tracks: lanes)
        if !locked.isEmpty {
            session.shotEditor.offer = ShotEditor.UnlockOffer(move: move, name: name, tracks: locked)
            return
        }
        commitMove(move, name: name, unlock: [], movingShots: movingShots)
    }

    /// The move (after unlocking `unlock`, if any) as ONE undo step, the way the storyboard and
    /// the film strip move a shot (`ShotEditor.perform`): the server moves the shots and
    /// re-tracks their audio in one transaction; ⌘Z moves back with every clip in its old track,
    /// removes a track the move made and locks the unlocked tracks again. The step is registered
    /// only once the server has made the move: a refused move leaves none (refused for a track
    /// locked meanwhile: the window offers to unlock it, `ShotEditor.offer`). `done` runs after
    /// the attempt (the drag preview goes).
    private func commitMove(_ move: LinkedAudioMoveEdit.Move, name: String, unlock: [TimelineTrack], movingShots: Set<String>,
                            done: @escaping @MainActor () -> Void = {}) {
        guard session.canEdit else { done(); return }
        for track in unlock { applyLocal(track.id, TrackPatch(locked: false)) }
        Task {
            let outcome = await session.shotEditor.perform(move, name: name, unlock: unlock, undoManager: undoManager)
            done()
            await loadTracks()
            if case .failed(let message) = outcome { error = message }   // after the reload, which clears errors
        }
    }

    /// An id through a chain of aliases (ids that changed when an undo or redo made things again).
    private static func follow(_ id: String, in aliases: EditRef<[String: String]>) -> String {
        var current = id
        var hops = 0
        while let next = aliases.value[current], hops < 64 { current = next; hops += 1 }
        return current
    }

    /// Deletes a shot (on the server it is kept and can be restored): ⌘Z restores it, with
    /// the audio that followed it linked again.
    private func deleteShot(_ shot: Shot) {
        guard session.canEdit, let place = session.store.place(of: shot.id) else { return }
        let id = shot.id
        if inspector.shotId == id { inspector.close() }
        let deleted = EditRef(false)
        // The step is registered only once the shot is gone: a refused delete leaves none.
        history.attempt(L("shots.menu.deleteShot"), undoManager: undoManager,
                        perform: {
                            deleted.value = await session.store.deleteShot(id)
                            let failure = deleted.value ? nil : session.store.lastError
                            await loadTracks()
                            if let failure { error = failure }
                            return deleted.value
                        },
                        undo: {
                            guard deleted.value else { return }
                            deleted.value = false
                            if await !session.store.restoreShot(id, in: place.sceneId) { error = session.store.lastError }
                            await loadTracks()
                        })
    }

    /// Duplicates a shot the way the storyboard and the shot list do (`ShotEditor.duplicate`):
    /// one step "Duplicera shot"; ⌘Z puts the copy in the trash (and redo restores it).
    private func duplicateShot(_ shot: Shot) {
        Task {
            if await session.duplicateShot(shot.id) == nil { error = session.store.lastError }
        }
    }

    // MARK: Track edits (each one undo step; solo is local and not one)

    /// The id a track has now (it changes when an undo or redo makes it again).
    private func liveTrack(_ id: String) -> String {
        var current = id
        var hops = 0
        while let next = trackAliases.value[current], hops < 64 { current = next; hops += 1 }
        return current
    }

    private func applyLocal(_ id: String, _ patch: TrackPatch) {
        if let position = patch.position { lanes = TimelineTrack.moving(id, to: position, in: lanes) }
        var fields = patch
        fields.position = nil
        lanes = lanes.map { $0.id == id ? $0.applying(fields) : $0 }
    }

    /// Changes a track (name, place, mute, lock, volume) as one undo step.
    private func setTrack(_ id: String, _ patch: TrackPatch, _ name: String) {
        guard session.canEdit, let before = lanes.first(where: { $0.id == liveTrack(id) }), !patch.isEmpty else { return }
        let undo = patch.undoing(before)
        applyLocal(before.id, patch)
        history.perform(name, undoManager: undoManager,
                        perform: { await saveTrack(id, patch) },
                        undo: { await saveTrack(id, undo) })
    }

    private func saveTrack(_ id: String, _ patch: TrackPatch) async {
        let id = liveTrack(id)
        applyLocal(id, patch)
        do { _ = try await session.api.updateTimelineTrack(id, patch) }
        catch {
            self.error = Self.message(for: error)
            await loadTracks()
        }
    }

    private func startRename(_ track: TimelineTrack) {
        guard session.canEdit else { return }
        trackNameDraft = track.name
        renamingTrack = track.id
    }

    private func commitRename(_ track: TimelineTrack) {
        guard renamingTrack == track.id else { return }
        renamingTrack = nil
        let name = trackNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != track.name else { return }
        setTrack(track.id, TrackPatch(name: String(name.prefix(80))), L("timeline.undo.renameTrack"))
    }

    /// Adds a track at the end, as one undo step (⌘Z removes it while it is empty).
    private func addTrack() {
        guard session.canEdit else { return }
        let ref = EditRef<String?>(nil)
        let name = TimelineTrack.nextName(after: lanes)
        history.perform(L("timeline.undo.addTrack"), undoManager: undoManager,
                        perform: {
                            do {
                                let track = try await session.api.addTimelineTrack(projectId: session.project.id, name: name)
                                if let old = ref.value { trackAliases.value[old] = track.id }
                                ref.value = track.id
                                lanes = TimelineTrack.ordered(lanes.filter { $0.id != track.id } + [track])
                            } catch { self.error = Self.message(for: error) }
                        },
                        undo: {
                            guard let id = ref.value.map(liveTrack) else { return }
                            do {
                                try await session.api.deleteTimelineTrack(id)
                                lanes.removeAll { $0.id == id }
                                audio.soloed.remove(id)
                            } catch { self.error = Self.message(for: error); await loadTracks() }
                        })
    }

    /// Removes a track, moving its clips to `target` first (the server never deletes clips).
    /// ⌘Z makes the track again where it was, with its settings, and moves the clips back.
    private func removeTrack(_ track: TimelineTrack, moveClipsTo target: String?) {
        guard session.canEdit else { return }
        let ref = EditRef(track.id)
        let removed = EditRef(false)
        let moved = clips(in: track.id).map(\.id)
        history.perform(L("timeline.undo.deleteTrack"), undoManager: undoManager,
                        perform: {
                            var failure: String?
                            do {
                                try await session.api.deleteTimelineTrack(liveTrack(ref.value), moveClipsTo: target.map(liveTrack))
                                audio.soloed.remove(liveTrack(ref.value))
                                removed.value = true
                            } catch {
                                failure = (error as? APIError)?.isTrackWithClips == true
                                    ? L("timeline.track.hasClips") : Self.message(for: error)
                            }
                            await loadTracks()
                            if let failure { self.error = failure }   // after the reload, which clears errors
                        },
                        undo: {
                            // Nothing to bring back when the removal was refused.
                            guard removed.value else { return }
                            removed.value = false
                            do {
                                let made = try await session.api.addTimelineTrack(projectId: session.project.id, name: track.name)
                                _ = try await session.api.updateTimelineTrack(made.id, TrackPatch(position: track.position, muted: track.muted,
                                                                                                    volume: track.volume))
                                trackAliases.value[ref.value] = made.id
                                ref.value = made.id
                                for clip in moved {
                                    try await session.api.setAudioTrack(live(clip), projectId: session.project.id, trackId: made.id)
                                }
                                if track.locked { _ = try await session.api.updateTimelineTrack(made.id, TrackPatch(locked: true)) }
                            } catch { self.error = Self.message(for: error) }
                            await loadTracks()
                        })
    }

    /// The shot under the playhead, if it can be cut there.
    private func splitTarget(_ layout: TimelineLayout) -> TimelineLayout.ShotEntry? {
        guard let entry = layout.shots.first(where: { playhead > $0.start && playhead < $0.end }),
              ClipLayout.splitPlan(for: entry.shot, shotDuration: entry.duration, at: playhead - entry.start) != nil else { return nil }
        return entry
    }

    private func splitShot() {
        guard session.canEdit, let entry = splitTarget(savedLayout) else { return }
        let elapsed = playhead - entry.start
        let id = entry.shot.id
        let result = EditRef<ProjectStore.SplitResult?>(nil)
        history.perform(L("timeline.undo.splitShot"), undoManager: undoManager,
                        perform: {
                            result.value = await session.store.split(id, at: elapsed)
                            if result.value == nil { error = session.store.lastError }
                        },
                        undo: { if let split = result.value { await session.store.unsplit(split) } })
    }

    private func addClip(to shot: Shot) {
        let id = shot.id
        let before = session.store.clipLengths(of: id)
        let added = EditRef<String?>(nil)
        history.perform(L("clips.add"), undoManager: undoManager,
                        perform: {
                            added.value = await session.store.addClip(to: id)
                            if added.value == nil { error = session.store.lastError }
                        },
                        undo: { if let clip = added.value { await session.store.removeClip(clip, restoring: before) } })
    }

    private func deleteClip(_ clipId: String) {
        guard let snapshot = session.store.snapshot(ofClip: clipId) else { return }
        let current = EditRef(clipId)
        history.perform(L("clips.delete"), undoManager: undoManager,
                        perform: { if await !session.store.deleteClip(current.value) { error = session.store.lastError } },
                        undo: {
                            if let id = await session.store.restoreClip(snapshot) { current.value = id }
                            else { error = session.store.lastError }
                        })
    }

    // MARK: Export

    private func export(_ format: TimelineExportFormat) {
        let sceneIds = storyScenes.map(\.id)
        let name = "\(session.project.name).\(format.fileExtension)"
        Task {
            // Before anything is made: how many files are missing, and the choice to go on.
            guard await session.confirmExport(.timelineFile, sceneIds: sceneIds.isEmpty ? nil : sceneIds, host: ExportPreflightHost.project) else { return }
            do {
                let exported = try await session.api.exportTimeline(format, projectId: session.project.id,
                                                                     sceneIds: sceneIds.isEmpty ? nil : sceneIds)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = name
                // Where the file expects its media, and what the server left out of it (`SkippedMedia`),
                // said where the file is saved.
                let skipped = SkippedMedia.filesNote(exported.skippedMedia)
                let note = [format.mediaNote(local: app.isLocal), skipped].compactMap { $0 }.joined(separator: "\n\n")
                if !note.isEmpty { panel.message = note }
                if let url = panel.chosenURL() {
                    try exported.data.write(to: url)
                    // And again in the window once it is saved.
                    if let skipped { showNotice(skipped, kind: .warning) }
                }
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }

    /// Scrolls the tracks so the playhead is in view (an agent's `timeline.seek` with `reveal`).
    private func reveal(_ t: Double) {
        guard visibleRect.width > 0 else { return }
        let x = Self.headerWidth + t * pixelsPerSecond
        guard x < visibleRect.minX + Self.headerWidth || x > visibleRect.maxX else { return }
        scrollPosition.scrollTo(x: max(0, x - Self.headerWidth - visibleRect.width / 3))
    }

    /// A click on a scene block, and VoiceOver's press: the scene is selected and the playhead goes to its start.
    private func pressScene(_ span: TimelineLayout.SceneSpan) {
        session.store.selectedSceneId = span.sceneId
        seek(span.start)
    }

    /// A click on a shot, and VoiceOver's press: the playhead goes to its start and the inspector to the shot.
    private func pressShot(_ entry: TimelineLayout.ShotEntry) {
        seek(entry.start)
        inspector.switchShot(to: entry.shot.id)
    }

    // MARK: The menu bar's commands

    /// What the Tidslinje menu, Arkiv › Exportera and the zoom items need from the timeline in front.
    private var commands: TimelineCommands {
        let layout = self.layout
        let selected = audio.selectedId ?? selectedAudio.first
        let state = TimelineCommandState(duration: layout.duration, playing: isPlaying,
                                         hasSplitTarget: splitTarget(layout) != nil || !audioSplitTargets(layout).isEmpty,
                                         selectedClips: selectedAudio.count,
                                         hasTakeGroup: selected.flatMap { audio.group(of: $0) } != nil)
        return TimelineCommands(state: state, isOn: { id in
            switch id {
            case .timelineSnap: snapping
            case .timelineFollow: followPlayhead
            case .timelineVideoAudio: !videoAudioMuted
            default: false
            }
        }, run: { run($0) })
    }

    /// Runs one of the registry's timeline commands through the timeline's own functions.
    private func run(_ id: CommandID) {
        let layout = self.layout
        let selected = audio.selectedId ?? selectedAudio.first
        switch id {
        case .timelinePlay: togglePlay()
        case .timelineToStart: seek(0)
        case .timelineToEnd: seek(layout.duration)
        case .timelinePreviousEdit, .timelineNextEdit:
            if let t = TimelineSnap.edit(from: playhead, in: layout, forward: id == .timelineNextEdit) { seek(t) } else { PlaybackMute.alert() }
        case .timelineSplit: splitAtPlayhead()
        case .timelineDeleteClips: if !selectedAudio.isEmpty { deleteAudio(selectedAudio) }
        case .timelineToggleTakes: if let group = selected.flatMap({ audio.group(of: $0) }) { toggleCollapse(group) }
        case .timelinePreviousTake, .timelineNextTake:
            if let group = selected.flatMap({ audio.group(of: $0) }) { stepTake(in: group, by: id == .timelineNextTake ? 1 : -1) }
        case .timelineSnap: snapping.toggle()
        case .timelineFollow: followPlayhead.toggle()
        case .timelineVideoAudio: videoAudioMuted.toggle()
        case .timelineAddSound: importingAudio = true
        case .timelineRender: showRender = true
        case .exportFCPXML: export(.fcpxml)
        case .exportEDL: export(.edl)
        case .exportResolve: export(.davinci)
        case .exportSubtitlesSRT: exportStorySubtitles(.srt)
        case .exportSubtitlesVTT: exportStorySubtitles(.vtt)
        case .zoomIn: pixelsPerSecond = TimelineLayout.zoomed(pixelsPerSecond, by: 1.25)
        case .zoomOut: pixelsPerSecond = TimelineLayout.zoomed(pixelsPerSecond, by: 1 / 1.25)
        case .zoomToFit:
            // The whole timeline in the visible width.
            let width = visibleRect.width - Self.headerWidth
            guard layout.duration > 0, width > 0 else { return }
            pixelsPerSecond = min(max(width / layout.duration, TimelineLayout.zoomRange.lowerBound), TimelineLayout.zoomRange.upperBound)
        default: break
        }
    }

    // MARK: Playback

    // Actions read the timeline as it is now: a keyboard shortcut can keep the closure of an
    // earlier render, and with a captured layout space stopped playback where the timeline
    // ended when it first appeared (the end of the audio, before the shots had loaded) and
    // ⌘B cut at stale positions.

    private func togglePlay() {
        let layout = self.layout
        if isPlaying {
            playback.stop()
            isPlaying = false
        } else {
            if playhead >= layout.duration { playhead = 0 }
            isPlaying = true
            startPlayback(layout)
        }
    }

    private func startPlayback(_ layout: TimelineLayout) {
        // The films of the timeline, so that the next one is loaded before its cut.
        let films = layout.filmCues(resolve: { app.api.resolveMediaURL($0) }, isVideo: ImagePipeline.isVideo)
        // A film or sound of the own server that fails may be the project's access (block 403→404).
        playback.mediaServer = app.api.baseURL
        playback.onMediaFailed = { [weak session] in session?.reportAccess(.mediaNotFound) }
        playback.play(from: playhead, layout: layout, mix: mix, films: films, resolveURL: { app.api.resolveMediaURL($0) }) { t in
            playhead = min(t, layout.duration)
            if t >= layout.duration { playback.stop(); isPlaying = false }
        }
    }

    private func seek(_ t: Double) {
        let layout = self.layout
        playhead = min(max(0, t), layout.duration)
        if isPlaying { startPlayback(layout) }
    }

    /// Keeps the playhead in view while playing.
    private func follow(_ t: Double, layout: TimelineLayout) {
        guard followPlayhead, isPlaying, visibleRect.width > 0 else { return }
        let contentWidth = Self.headerWidth + max(600, (layout.duration + 5) * pixelsPerSecond)
        let x = TimelineLayout.followOffset(playheadX: Self.headerWidth + t * pixelsPerSecond, currentOffset: visibleRect.minX,
                                            viewportWidth: visibleRect.width, contentWidth: contentWidth)
        if abs(x - visibleRect.minX) > 1 { scrollPosition.scrollTo(x: x) }
    }

    /// ⌘ + scroll wheel over the tracks zooms the timeline.
    private func installScrollZoom() {
        guard scrollMonitor == nil else { return }
        // action: timeline.zoomReglageOchScroll
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard event.modifierFlags.contains(.command), hoveringTracks, event.scrollingDeltaY != 0 else { return event }
            pixelsPerSecond = TimelineLayout.zoomed(pixelsPerSecond, by: event.scrollingDeltaY > 0 ? 1.08 : 1 / 1.08)
            return nil
        }
    }

    /// Editing keys: ← → step a frame (⇧ a second), Home/End jump, ⌫ deletes the selected
    /// audio clips, Esc clears the selection. Never while text is being typed, nor while a
    /// control that uses those keys has the keyboard (the inspector's list, a track's volume
    /// slider, a field): the key goes on to it (`KeyFocus`).
    private func installKeys() {
        guard keyMonitor == nil else { return }
        let home = home
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = event.window, window === home.window, window.isKeyWindow, window.attachedSheet == nil,
                  KeyFocus.of(window.firstResponder).windowKeysApply, editingAudio == nil else { return event }
            // The same table the Kortkommandon window lists (`TimelineKeys`, SparkKit).
            guard let action = TimelineKeys.action(code: event.keyCode, modifiers: KeyModifiers(event.modifierFlags)) else { return event }
            let layout = self.layout
            switch action {
            // action: timeline.enBildruta
            case .frameBack: seek(Timecode.stepped(playhead, frames: -1, rate: rate))
            case .frameForward: seek(Timecode.stepped(playhead, frames: 1, rate: rate))
            // action: timeline.enSekund
            case .secondBack: seek(playhead - 1)
            case .secondForward: seek(playhead + 1)
            // action: timeline.homeEnd
            case .toStart: seek(0)
            case .toEnd: seek(layout.duration)
            // action: timeline.raderarMarkeradeKlipp
            case .deleteSelection:
                guard !selectedAudio.isEmpty, session.canEdit else { return event }
                deleteAudio(selectedAudio)
            // action: timeline.escAvmarkerar
            case .clearSelection:
                guard !selectedAudio.isEmpty else { return event }
                selectedAudio = []
            // action: timeline.foregaendeNastaTake
            case .previousTake, .nextTake:
                // The selected clip's take group; without one the key is not the timeline's.
                guard session.canEdit, let id = audio.selectedId ?? selectedAudio.first, let group = audio.group(of: id) else { return event }
                stepTake(in: group, by: action == .nextTake ? 1 : -1)
            // action: timeline.tFallIhopUtTakes
            case .toggleTakes:
                guard let id = audio.selectedId ?? selectedAudio.first, let group = audio.group(of: id) else { return event }
                toggleCollapse(group)
            }
            return nil
        }
        // A click on the tracks while the inspector's list (or another control) has the keys
        // gives them back to the timeline, so that ⌫ and ← → work there again.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if hoveringTracks, let window = event.window, window === home.window,
               KeyFocus.of(window.firstResponder).clickOnTheTimelineTakesTheKeys {
                window.makeFirstResponder(nil)
            }
            return event
        }
    }

    static func timecode(_ t: Double) -> String { Timecode.tenths(t) }
}

/// One press of ⌥↑ / ⌥↓ on a take group: the group as it was, and the take it switches to.
struct TimelineTakeStep {
    var group: TakeGroup
    var takeId: String
}

/// The view behind the timeline that remembers its window and publishes its commands for the
/// menu bar (a view of its own keeps the timeline's body simple enough to type-check).
private struct TimelineCommandsPublisher: View {
    let home: WeakWindow
    let commands: TimelineCommands
    /// The session's transport learns the timeline's length and rate, and how to show the playhead.
    let transport: TimelineTransport
    let rate: FrameRate
    let reveal: (Double) -> Void
    var body: some View {
        WindowReader(box: home).focusedSceneValue(\.timelineCommands, commands)
            .onChange(of: commands.state.duration, initial: true) { _, duration in transport.duration = duration }
            .onChange(of: rate, initial: true) { _, rate in transport.rate = rate }
            .onAppear { transport.onMove = { seconds, show in if show { reveal(seconds) } } }
            .onDisappear { transport.onMove = nil }
    }
}

/// Remembers the window a view is in.
final class WeakWindow {
    weak var window: NSWindow?
}

private struct WindowReader: NSViewRepresentable {
    let box: WeakWindow
    func makeNSView(context: Context) -> NSView { Reader(box: box) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Reader: NSView {
        let box: WeakWindow
        init(box: WeakWindow) { self.box = box; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            box.window = window
        }
    }
}

/// A clip's still picture inside a shot block.
private struct ClipStill: View {
    let path: String?
    let resolveURL: (String) -> URL?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let url = path.flatMap(resolveURL) {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            } else {
                Image(systemName: "rectangle.dashed").foregroundStyle(.secondary)
            }
        }
    }
}

extension KeyModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        var m: KeyModifiers = []
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        self = m
    }
}

extension KeyboardShortcut {
    /// A transport shortcut from `TimelineKeys` (the Kortkommandon window lists the same).
    init(_ binding: (key: Character, modifiers: KeyModifiers)) {
        var m: EventModifiers = []
        if binding.modifiers.contains(.shift) { m.insert(.shift) }
        if binding.modifiers.contains(.command) { m.insert(.command) }
        if binding.modifiers.contains(.option) { m.insert(.option) }
        if binding.modifiers.contains(.control) { m.insert(.control) }
        self.init(binding.key == " " ? .space : KeyEquivalent(binding.key), modifiers: m)
    }
}

/// VoiceOver for a take group's clip: collapsed it is adjustable (up and down switch the active
/// take); expanded each member is an element of its own ("…, take 2 av 4, inte aktiv"), not
/// adjustable, and an inactive one has the action Make Active Take. Every member has Takes… (the
/// chooser of the group's takes: the context menu's Takes ▸, which AX cannot open), Next Take,
/// Previous Take, Expand or Collapse, Ungroup. A clip in no group that can collect its takes has
/// Collect Takes.
private struct TakeGroupAccessibility: ViewModifier {
    let group: TakeGroup?
    let member: String
    let collapsed: Bool
    let canEdit: Bool
    let step: (TakeGroup, Int) -> Void
    let toggle: (TakeGroup) -> Void
    let ungroup: (TakeGroup) -> Void
    let makeActive: (TakeGroup) -> Void
    /// "Takes…": opens the chooser of the group's takes (what Takes ▸ of the context menu has).
    let chooseTakes: (TakeGroup) -> Void
    /// "Samla takes" for a clip in no group whose chain has other takes; nil when there is none.
    let collect: (() -> Void)?

    // action: timeline.voiceoverAtgarderPaTakesGor
    func body(content: Content) -> some View {
        if let group, collapsed {
            actions(content
                .accessibilityAdjustableAction { direction in
                    guard canEdit else { return }
                    switch direction {
                    case .increment: step(group, 1)
                    case .decrement: step(group, -1)
                    @unknown default: break
                    }
                }, group: group)
        } else if let group {
            actions(content, group: group)
        } else if let collect {
            content.accessibilityAction(named: Text(L("timeline.takes.collect"))) { if canEdit { collect() } }
        } else {
            content
        }
    }

    @ViewBuilder
    private func actions(_ content: some View, group: TakeGroup) -> some View {
        if group.activeId != member {
            common(content.accessibilityAction(named: Text(L("takeGroups.action.makeActive"))) { if canEdit { makeActive(group) } }, group: group)
        } else {
            common(content, group: group)
        }
    }

    private func common(_ content: some View, group: TakeGroup) -> some View {
        content
                .accessibilityAction(named: Text(L("takeGroups.action.chooseTake"))) { chooseTakes(group) }
                .accessibilityAction(named: Text(L("takeGroups.action.next"))) { if canEdit { step(group, 1) } }
                .accessibilityAction(named: Text(L("takeGroups.action.previous"))) { if canEdit { step(group, -1) } }
                .accessibilityAction(named: Text(collapsed ? L("timeline.takes.expand") : L("timeline.takes.collapse"))) { toggle(group) }
                .accessibilityAction(named: Text(L("timeline.takes.ungroup"))) { if canEdit { ungroup(group) } }
    }
}
