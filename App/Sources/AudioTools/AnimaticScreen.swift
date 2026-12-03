import SwiftUI
import SparkKit

/// Animatics: shot slideshows with per-shot durations and an optional radio play as the
/// soundtrack. Everything here is free. Playback is native (the server renders nothing).
struct AnimaticScreen: View {
    let session: ProjectSession
    /// Klar, Esc and another animatic in the list ask first when the open one is unsaved.
    var closeGuard = ToolSheetCloseGuard()
    @State private var animatics: [Animatic] = []
    @State private var radioPlays: [RadioPlay] = []
    @State private var selection: String?
    @State private var loading = true
    @State private var message: AudioToolMessage?

    static let newId = "__new__"

    var body: some View {
        HSplitView {
            // Another animatic with the open one unsaved: the sheet's question first (post 6).
            List(selection: Binding(get: { selection }, set: { new in
                guard new != selection else { return }
                closeGuard.attempt { selection = new }
            })) {
                // action: sheets.animaticsListaOchUppdatera
                ForEach(animatics) { a in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name)
                        Text(verbatim: [L("audioTools.scene.shots", count: a.timeline.count), AudioToolsFormat.seconds(a.duration), a.status.title]
                            .joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(a.id)
                }
            }
            .overlay {
                if loading { ProgressView() }
                else if animatics.isEmpty {
                    ContentUnavailableView(L("animatic.empty.title"), systemImage: "film.stack",
                                           description: Text(L("animatic.empty.text")))
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    // action: sheets.nyAnimatic
                    Button(L("animatic.new"), systemImage: "plus") { closeGuard.attempt { selection = Self.newId } }
                        .buttonStyle(.borderless).disabled(!session.canEdit)
                    Spacer()
                    // action: sheets.animaticsListaOchUppdatera
                    Button(L("audioTools.refresh"), systemImage: "arrow.clockwise") { Task { await load() } }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                        .help(L("audioTools.refresh.help"))
                }
                .padding(8)
            }
            .frame(minWidth: 200, idealWidth: 240, maxWidth: 300)

            Group {
                if selection == Self.newId {
                    NewAnimaticForm(session: session, radioPlays: radioPlays, suggestedName: L("animatic.defaultName", Localization.number(Double(animatics.count + 1)))) { created in
                        animatics.insert(created, at: 0)
                        selection = created.id
                    }
                } else if let animatic = animatics.first(where: { $0.id == selection }) {
                    AnimaticEditor(session: session, animatic: animatic, radioPlays: radioPlays, closeGuard: closeGuard,
                                   onChange: { updated in
                                       if let i = animatics.firstIndex(where: { $0.id == updated.id }) { animatics[i] = updated }
                                   },
                                   onDelete: { removed in
                                       animatics.removeAll { $0.id == removed.id }
                                       selection = animatics.first?.id
                                   })
                    .id(animatic.id)
                } else {
                    ContentUnavailableView(L("animatic.none.title"), systemImage: "film.stack",
                                           description: Text(L("animatic.none.text")))
                }
            }
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) {
            if let message {
                StatusLabel(message.kind, message.text).font(.callout).padding(8).glassEffect(in: .rect(cornerRadius: 8)).padding()
                    .onTapGesture { self.message = nil }
                    .accessibilityHint(L("audioTools.message.closeHint"))
            }
        }
        .task { await load() }
    }

    private func load() async {
        defer { loading = false }
        do {
            async let a = session.api.animatics(projectId: session.project.id)
            async let r = session.api.radioPlays(projectId: session.project.id)
            (animatics, radioPlays) = try await (a, r)
            if selection == nil || (selection != Self.newId && !animatics.contains { $0.id == selection }) { selection = animatics.first?.id }
        } catch { message = .failure(error) }
    }
}

/// `AnimaticScreen` in the shared sheet chrome.
struct AnimaticSheet: View {
    let session: ProjectSession
    @State private var closeGuard = ToolSheetCloseGuard()

    var body: some View {
        AnimaticScreen(session: session, closeGuard: closeGuard)
            .toolSheet(L("animatic.title"), subtitle: L("animatic.subtitle"), size: .large, closeGuard: closeGuard)
    }
}

// MARK: - New

private struct NewAnimaticForm: View {
    let session: ProjectSession
    let radioPlays: [RadioPlay]
    let suggestedName: String
    let created: (Animatic) -> Void
    @State private var name = ""
    @State private var scenes: Set<String> = []
    @State private var radioPlayId = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section(L("animatic.new")) {
                // action: sheets.nyAnimatic
                FormTextField(L("common.name"), text: $name, prompt: suggestedName)
                    .onSubmit { if !scenes.isEmpty, !busy { Task { await create() } } }
                // action: sheets.nyAnimatic
                Picker(L("animatic.radioPlayAsSound"), selection: $radioPlayId) {
                    Text(L("animatic.radioPlay.none.short")).tag("")
                    ForEach(radioPlays) { rp in
                        Text(rp.isGenerated ? rp.name : L("animatic.radioPlay.noSound", rp.name)).tag(rp.id)
                    }
                }
                // The grouped form shows the title beside the menu; VoiceOver gets it from here.
                .accessibilityLabel(L("animatic.radioPlayAsSound"))
            }
            Section {
                SceneChecklist(session: session, selection: $scenes)
            } header: {
                Text(L("animatic.scenes"))
            } footer: {
                Text(L("animatic.new.footer"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    if let error { StatusLabel(.error, error).font(.callout) }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    // No default-action shortcut here: the sheet's Klar owns Return.
                    // action: sheets.nyAnimatic
                    Button(L("animatic.create")) { Task { await create() } }
                        .sparkProminentButton()
                        .disabled(scenes.isEmpty || busy)
                }
            }
        }
        .formStyle(.grouped)
        .exportPreflightQuestion(session.exportPreflight, host: ExportPreflightHost.animatic)
        .onAppear {
            if let s = session.store.selectedSceneId { scenes = [s] }
            if let rp = radioPlays.first(where: { $0.sceneIds.contains { scenes.contains($0) } }) { radioPlayId = rp.id }
        }
    }

    private func create() async {
        busy = true
        defer { busy = false }
        let ordered = session.store.scenes.map(\.id).filter(scenes.contains)
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? suggestedName : name
        // Before the animatic is made: how many files are missing, and the choice to go on.
        guard await session.confirmExport(.animatic, sceneIds: ordered, host: ExportPreflightHost.animatic) else { return }
        do {
            created(try await session.api.createAnimatic(projectId: session.project.id, name: String(title.prefix(200)),
                                                         sceneIds: ordered, radioPlayId: radioPlayId.isEmpty ? nil : radioPlayId))
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

// MARK: - Editor + player

private struct AnimaticEditor: View {
    let session: ProjectSession
    let animatic: Animatic
    let radioPlays: [RadioPlay]
    let closeGuard: ToolSheetCloseGuard
    let onChange: (Animatic) -> Void
    let onDelete: (Animatic) -> Void

    /// What is edited before it is saved, with the sheet's own undo history (SparkKit
    /// `AnimaticDraft`): every change is a named step, and ⌘Z in the sheet undoes it.
    @State private var draft: AnimaticDraft
    /// The sheet's window, whose Edit menu acts on the draft's history while this is shown.
    @State private var sheetWindow = WeakWindow()
    @State private var playback = AnimaticPlayback()
    @State private var selectedRow: Int?
    @State private var busy = false
    @State private var message: AudioToolMessage?
    @State private var confirmDelete = false
    @State private var exporting: Double?
    @State private var exportTask: Task<Void, Never>?
    /// The film just exported: said with Visa i Finder (`ExportedFileNotice`), never opened by itself.
    @State private var exportedFile: URL?

    init(session: ProjectSession, animatic: Animatic, radioPlays: [RadioPlay], closeGuard: ToolSheetCloseGuard,
         onChange: @escaping (Animatic) -> Void, onDelete: @escaping (Animatic) -> Void) {
        self.session = session
        self.animatic = animatic
        self.radioPlays = radioPlays
        self.closeGuard = closeGuard
        self.onChange = onChange
        self.onDelete = onDelete
        _draft = State(initialValue: AnimaticDraft(saved: AnimaticDraft.State(animatic)))
    }

    private var dirty: Bool { draft.isDirty }
    /// Selected radio play id ("" = none); saved with the rest.
    private var radioPlayId: String { draft.state.radioPlayId ?? "" }
    private var timeline: [Animatic.Entry] { draft.state.timeline }
    private var fps: Int { draft.state.fps }
    /// The play the preview uses: the selected one (also before it is saved).
    private var radioPlay: RadioPlay? { radioPlays.first { $0.id == radioPlayId } }
    private var trimmedName: String {
        let t = draft.state.name.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? draft.saved.name : String(t.prefix(200))
    }
    static let fpsChoices = [12, 24, 25, 30, 60]

    var body: some View {
        VSplitView {
            VStack(spacing: 0) {
                AnimaticViewer(session: session, playback: playback)
                    .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity)
                    .background(Color.viewerBackground)
                transport
            }
            .frame(minHeight: 200)
            editor.frame(minHeight: 200)
        }
        // ⌘Z in the sheet undoes the draft's steps ("Ångra Ändra längd").
        .background(WindowAccess { window in
            sheetWindow.window = window
            UndoScopeRouter.register(window) { [draft] in draft.undoManager }
        })
        // Klar, Esc and another animatic ask while something is unsaved.
        .onChange(of: draft.isDirty, initial: true) { _, dirty in
            closeGuard.isDirty = dirty
            closeGuard.name = trimmedName
            closeGuard.save = { await save() }
            closeGuard.discard = {}
        }
        .onChange(of: draft.state.name) { _, _ in closeGuard.name = trimmedName }
        .task(id: PrepareKey(timeline: timeline, radioPlay: radioPlay)) {
            await playback.prepare(timeline: timeline, radioPlay: radioPlay, resolveURL: { session.api.resolveMediaURL($0) })
        }
        .onDisappear {
            playback.tearDown()
            exportTask?.cancel()
            closeGuard.clear()
            if let window = sheetWindow.window { UndoScopeRouter.unregister(window) }
        }
        .confirmDestructive(ConfirmText.delete(animatic.name, fallback: L("confirm.delete.thing.animatic")), isPresented: $confirmDelete,
                            message: L("animatic.delete.message")) {
            Task { await delete() }
        }
    }

    private struct PrepareKey: Equatable {
        var timeline: [Animatic.Entry]
        var radioPlay: RadioPlay?
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 12) {
            // action: sheets.animaticSpelaPausa
            Button(playback.isPlaying ? L("animatic.pause") : L("animatic.play"), systemImage: playback.isPlaying ? "pause.fill" : "play.fill") { playback.toggle() }
                .labelStyle(.iconOnly)
                .disabled(playback.duration <= 0)
            // action: sheets.animaticTillBorjanSkrubba
            Button(L("animatic.toStart"), systemImage: "backward.end.fill") { playback.seek(to: 0) }
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
            // action: sheets.animaticTillBorjanSkrubba
            Slider(value: Binding(get: { playback.time }, set: { playback.seek(to: $0) }), in: 0...max(playback.duration, 0.1))
                .accessibilityLabel(L("audioTools.player.position"))
            Text(verbatim: "\(AudioToolsFormat.timecode(playback.time)) / \(AudioToolsFormat.timecode(playback.duration))")
                .font(.callout.monospacedDigit())
            Text(L("animatic.frame", Localization.number(Double(AnimaticSchedule.frame(at: playback.time, fps: fps)))))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help(L("animatic.frame.help", Localization.number(Double(fps))))
            if playback.isPreparing { ProgressView().controlSize(.small).help(L("animatic.preparing")) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: Editor

    private var editor: some View {
        VStack(spacing: 0) {
            Form {
                HStack {
                    // The column form shows the titles beside the fields; VoiceOver gets them from here.
                    // action: sheets.animaticBytNamn
                    TextField(L("common.name"), text: Binding(get: { draft.state.name }, set: { draft.rename($0) }))
                        .followsAccessibilityValue(Binding(get: { draft.state.name }, set: { draft.rename($0) }))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(L("common.name"))
                        .accessibilityIdentifier("animatic.name")
                    // action: sheets.animaticBildfrekvens
                    Picker(L("animatic.frameRate"), selection: Binding(get: { draft.state.fps }, set: { draft.setFPS($0) })) {
                        ForEach(Self.fpsChoices + (Self.fpsChoices.contains(fps) ? [] : [fps]), id: \.self) { Text(verbatim: "\($0) fps").tag($0) }
                    }
                    .fixedSize()
                    .accessibilityLabel(L("animatic.frameRate"))
                    .accessibilityIdentifier("animatic.frameRate")
                }
                HStack(spacing: 6) {
                    // action: sheets.animaticHorspelSomLjud
                    Picker(selection: Binding(get: { radioPlayId }, set: { draft.setRadioPlay($0) })) {
                        Text(L("animatic.radioPlay.none")).tag("")
                        ForEach(radioPlays) { rp in
                            Text(rp.isGenerated ? rp.name : L("animatic.radioPlay.noSound", rp.name)).tag(rp.id)
                        }
                        if !radioPlayId.isEmpty, radioPlay == nil {
                            Text(L("animatic.radioPlay.unknown")).tag(radioPlayId)
                        }
                    } label: {
                        Label(L("animatic.sound"), systemImage: "waveform")
                    }
                    .fixedSize()
                    .accessibilityLabel(L("animatic.sound"))
                    .accessibilityIdentifier("animatic.radioPlay")
                    .disabled(!session.canEdit)
                    .help(L("animatic.radioPlay.help"))
                    if let rp = radioPlay {
                        if rp.isGenerated { Text(AudioToolsFormat.seconds(playback.audio.duration)).foregroundStyle(.secondary) }
                    } else if !radioPlayId.isEmpty {
                        StatusLabel(.warning, L("animatic.radioPlay.missing"))
                    }
                    Spacer()
                    Text(L("animatic.pictureLength", AudioToolsFormat.seconds(AnimaticSchedule(timeline).duration))).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
                .font(.callout)
            }
            .formStyle(.columns)
            .padding(.horizontal, 12).padding(.top, 10)

            List(selection: $selectedRow) {
                ForEach(Array(timeline.enumerated()), id: \.offset) { i, entry in
                    // Each change is a step of the draft: the length (a series of clicks is one) or the transition.
                    EntryRow(session: session, entry: Binding(get: { draft.state.timeline[safe: i] ?? entry }, set: { new in
                                 guard let old = draft.state.timeline[safe: i] else { return }
                                 if new.duration != old.duration { draft.setDuration(row: i, new.duration) }
                                 if new.transition != old.transition { draft.setTransition(row: i, new.transition) }
                             }),
                             index: i, isCurrent: playback.shownIndex == i,
                             remove: { draft.remove(at: [i]) })
                        .tag(i)
                }
                // action: sheets.animaticFlyttaRad
                .onMove { draft.move(from: $0, to: $1) }
                // action: sheets.animaticTaBortRad
                .onDelete { draft.remove(at: $0) }
            }
            .contextMenu(forSelectionType: Int.self) { rows in
                if let i = rows.min() {
                    // action: sheets.animaticVisaRadenISpelaren
                    Button(L("animatic.showInPlayer")) { seek(toRow: i) }
                }
                // action: sheets.animaticTaBortRad
                Button(L("animatic.remove"), role: .destructive) { draft.remove(at: IndexSet(rows)) }
                    .disabled(rows.isEmpty)
            } primaryAction: { rows in
                if let i = rows.min() { seek(toRow: i) }
            }
            .overlay {
                if timeline.isEmpty {
                    ContentUnavailableView(L("animatic.noShots.title"), systemImage: "rectangle.stack.badge.plus",
                                           description: Text(L("animatic.noShots.text")))
                }
            }
            .disabled(!session.canEdit)

            Divider()
            bottomBar.padding(8)
        }
    }

    /// The bar's buttons with their titles, or (`compact`) as symbols with the titles as their
    /// names and help.
    private func bottomButtons(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(session.store.scenes) { ref in
                    let shots = session.store.shots(in: ref.id)
                    if !shots.isEmpty {
                        Section(ref.scene.name) {
                            ForEach(shots) { shot in
                                // action: sheets.animaticLaggTillShotEller
                                Button(shot.name) { insert([Animatic.Entry(shot: shot)]) }
                            }
                            // action: sheets.animaticLaggTillShotEller
                            Button(L("animatic.allShotsIn", ref.scene.name)) { insert(shots.map(Animatic.Entry.init(shot:))) }
                        }
                    }
                }
            } label: { Label(L("animatic.addShot"), systemImage: "plus").labelStyle(AnimaticBarLabelStyle(compact: compact)) }
            .fixedSize()
            .help(L("animatic.addShot"))
            // action: sheets.animaticHamtaBildernaIgen
            Button { refreshImages() } label: {
                Label(L("animatic.refreshImages"), systemImage: "photo.badge.arrow.down").labelStyle(AnimaticBarLabelStyle(compact: compact))
            }
            .fixedSize()
            .help(L("animatic.refreshImages.help"))
            Spacer()
            if let exporting {
                ProgressView(value: exporting).frame(width: 90)
                // action: sheets.animaticAvbrytExporten
                Button(L("animatic.cancelExport")) { exportTask?.cancel() }.fixedSize()
            } else {
                // action: sheets.animaticExporteraMov
                Button { export() } label: {
                    Label(L("animatic.export"), systemImage: "square.and.arrow.up").labelStyle(AnimaticBarLabelStyle(compact: compact))
                }
                .fixedSize()
                .disabled(timeline.isEmpty || busy)
                .help(L("animatic.export.help"))
            }
            if busy { ProgressView().controlSize(.small) }
            Menu {
                // action: sheets.animaticMarkeraKlar
                Button(L("animatic.markDone")) { Task { await markCompleted() } }.disabled(timeline.isEmpty || dirty)
                Divider()
                // action: sheets.animaticRadera
                Button(L("animatic.delete"), role: .destructive) { confirmDelete = true }
            } label: { Label(L("animatic.more"), systemImage: "ellipsis.circle") }
            .fixedSize()
            .accessibilityLabel(L("animatic.more.spoken"))
            .disabled(!session.canEdit)
            // A step of its own: ⌘Z brings the changes back.
            // action: sheets.animaticAterga
            Button(L("animatic.revert")) { draft.revert() }
            .fixedSize()
            .disabled(!dirty)
            // action: sheets.animaticSpara
            Button(L("common.save")) { Task { await save() } }
                .fixedSize()
                .keyboardShortcut("s", modifiers: .command)   // ViewThatFits shows one of the two bars
                .disabled(!dirty || busy || !session.canEdit)
        }
    }

    /// The titles shortened ("Uppdater…") never: when the row is too
    /// narrow for them, the three tool buttons become symbols, and their titles stay their names.
    private var bottomBar: some View {
        ViewThatFits(in: .horizontal) {
            bottomButtons(compact: false)
            bottomButtons(compact: true)
        }
        .overlay(alignment: .topLeading) {
            if let message {
                StatusLabel(message.kind, message.text, prominent: false).font(.caption).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.regularMaterial, in: .rect(cornerRadius: 4))
                    .offset(y: -26).onTapGesture { self.message = nil }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let exportedFile {
                ExportedFileNotice(file: exportedFile) { self.exportedFile = nil }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.regularMaterial, in: .rect(cornerRadius: 6))
                    .offset(y: -34)
            }
        }
    }

    // MARK: Actions

    private func seek(toRow i: Int) {
        playback.seek(to: AnimaticSchedule(timeline).items[safe: i]?.start ?? 0)
    }

    private func insert(_ entries: [Animatic.Entry]) {
        let at = selectedRow.map { min($0 + 1, timeline.count) } ?? timeline.count
        draft.insert(entries, at: at)
        selectedRow = at + entries.count - 1
    }

    private func refreshImages() {
        let changed = draft.refreshImages(from: session.store)
        message = changed == 0 ? AudioToolMessage(.info, L("animatic.images.current"))
            : AudioToolMessage(.info, L("animatic.images.updated", count: changed))
    }

    /// Saves what differs from what the server has. True when it was saved (the history stays:
    /// ⌘Z afterwards makes the draft unsaved again).
    @discardableResult
    private func save() async -> Bool {
        busy = true
        defer { busy = false }
        let id = animatic.id, name = trimmedName
        do {
            try await draft.save { [draft, session, onChange] state in
                let saved = draft.saved
                let updated = try await session.api.updateAnimatic(id, name: name != saved.name ? name : nil,
                                                                    timeline: state.timeline != saved.timeline ? state.timeline : nil,
                                                                    fps: state.fps != saved.fps ? state.fps : nil,
                                                                    radioPlay: state.radioPlayId != saved.radioPlayId ? .to(state.radioPlayId ?? "") : nil)
                onChange(updated)
                return AnimaticDraft.State(updated)
            }
            message = AudioToolMessage(.success, L("animatic.saved"))
            return true
        } catch {
            message = .failure(error)
            return false
        }
    }

    private func markCompleted() async {
        busy = true
        defer { busy = false }
        do { onChange(try await session.api.markAnimaticCompleted(animatic.id)) }
        catch { message = .failure(error) }
    }

    private func delete() async {
        playback.tearDown()
        do {
            try await session.api.deleteAnimatic(animatic.id)
            onDelete(animatic)
        } catch { message = .failure(error) }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.nameFieldStringValue = "\(trimmedName).mov"
        guard let url = panel.chosenURL() else { return }
        playback.pause()
        exportedFile = nil
        exporting = 0
        let schedule = playback.schedule
        let frames = schedule.items.map { item in
            AnimaticExporter.Frame(image: item.entry.thumbnailUrl.flatMap { playback.images[$0] },
                                   title: session.store.shot(item.entry.shotId)?.name ?? L("animatic.entry.shotNumber", Localization.number(Double(item.index + 1))))
        }
        let audio = playback.audio.items.compactMap { item in
            session.api.resolveMediaURL(item.url).map { AnimaticExporter.AudioClip(url: $0, start: item.start, duration: item.duration) }
        }
        exportTask = Task {
            defer { exporting = nil; exportTask = nil }
            do {
                try await AnimaticExporter.export(schedule: schedule, frames: frames, audio: audio, fps: fps, to: url) { p in exporting = p }
                // Said, with Visa i Finder: Flimmer never brings Finder forward by itself.
                message = nil
                exportedFile = url
            } catch is CancellationError {
                message = AudioToolMessage(.info, L("animatic.export.canceled"))
            } catch {
                message = AudioToolMessage(.error, L("animatic.export.failed", UserFacingError.message(for: error)))
            }
        }
    }
}

/// The current frame (with a short cross-fade for "dissolve" transitions).
private struct AnimaticViewer: View {
    let session: ProjectSession
    let playback: AnimaticPlayback

    var body: some View {
        // Same dissolve timing as the video export (`AnimaticSchedule.blend` / `videoFrames`), under
        // the flash rule: at most three changes a second, shorter shots skipped (`playback.shown`).
        if let blend = playback.shown {
            ZStack {
                if let prev = blend.outgoing {
                    frame(prev.entry, shotIndex: prev.index)
                }
                frame(blend.incoming.entry, shotIndex: blend.incoming.index).opacity(blend.opacity)
            }
        } else {
            ContentUnavailableView(L("animatic.viewer.empty.title"), systemImage: "film", description: Text(L("animatic.viewer.empty.text")))
        }
    }

    @ViewBuilder private func frame(_ entry: Animatic.Entry, shotIndex: Int) -> some View {
        if let gone = session.missingMedia.availability(url: entry.thumbnailUrl) ?? session.store.shot(entry.shotId).flatMap({ session.missingMedia.availability(ofShownTake: $0) }) {
            // The shot's picture is not on the server: say so in the frame, with the thumbnail when one is left.
            MissingMediaPlaceholder(availability: gone, isVideo: false, resolveURL: { session.api.resolveMediaURL($0) })
                .background(Color.viewerBackground)
        } else if let path = entry.thumbnailUrl, let image = playback.images[path] {
            Image(nsImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.viewerBackground)
        } else if let path = entry.thumbnailUrl, let url = session.api.resolveMediaURL(path) {
            AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.viewerBackground)
        } else {
            Text(session.store.shot(entry.shotId)?.name ?? L("animatic.entry.shotNumber", Localization.number(Double(shotIndex + 1))))
                .font(.title).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.viewerBackground)
        }
    }
}

private struct EntryRow: View {
    let session: ProjectSession
    @Binding var entry: Animatic.Entry
    let index: Int
    let isCurrent: Bool
    let remove: () -> Void

    private static var transitions: [(String?, String)] { [(nil, L("animatic.transition.cut")), ("dissolve", L("animatic.transition.dissolve"))] }

    var body: some View {
        let shot = session.store.shot(entry.shotId)
        let shotName = shot?.name ?? L("animatic.entry.shotNumber", Localization.number(Double(index + 1)))
        HStack(spacing: 10) {
            Text(verbatim: Localization.number(Double(index + 1))).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
            PanelThumbnail(availability: session.missingMedia.availability(url: entry.thumbnailUrl) ?? shot.flatMap { session.missingMedia.availability(ofShownTake: $0) },
                           shown: entry.thumbnailUrl, resolveURL: { session.api.resolveMediaURL($0) }) { Color.secondary.opacity(0.15) }
                .frame(width: 64, height: 36).clipShape(.rect(cornerRadius: 4))
                .overlay { if isCurrent { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sparkAccent, lineWidth: 2) } }
            VStack(alignment: .leading, spacing: 1) {
                Text(shot?.name ?? L("animatic.entry.unknownShot")).lineLimit(1)
                Text(shot.map { session.store.sceneName($0.sceneId) } ?? L("animatic.entry.gone"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            // Each row's controls have hidden titles that name the shot: they are the spoken names.
            // action: sheets.animaticOvergang
            Picker(L("animatic.entry.transition.spoken", shotName), selection: Binding(get: { entry.transition.map { $0.isEmpty ? nil : $0 } ?? nil },
                                                  set: { entry.transition = $0 })) {
                ForEach(Self.transitions, id: \.1) { Text($0.1).tag($0.0) }
                if let t = entry.transition, !t.isEmpty, t != "dissolve" { Text(t).tag(Optional(t)) }
            }
            .labelsHidden().fixedSize()
            .accessibilityIdentifier("animatic.entry.\(index).transition")
            // action: sheets.animaticLangd
            TextField(L("animatic.entry.duration.spoken", shotName), value: Binding(get: { entry.duration }, set: { entry.duration = max(0.1, $0) }),
                      format: .number.precision(.fractionLength(1)))
                .followsAccessibilityValue()
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 56).multilineTextAlignment(.trailing)
                .accessibilityIdentifier("animatic.entry.\(index).duration")
            // action: sheets.animaticLangd
            Stepper(L("animatic.entry.duration.spoken", shotName), value: Binding(get: { entry.duration }, set: { entry.duration = max(0.1, ($0 * 2).rounded() / 2) }),
                    in: 0.1...600, step: 0.5)
                .labelsHidden()
                .accessibilityIdentifier("animatic.entry.\(index).step")
            Text(verbatim: "s").foregroundStyle(.secondary).accessibilityHidden(true)
            // A shot shorter than the viewer's hold may be skipped there (the flash rule); the export has it.
            if ViewerPace<Int>.mayBeSkipped(duration: entry.duration) {
                StatusSymbol(.warning, label: L("animatic.entry.tooShort"))
                    .font(.caption)
                    .help(L("animatic.entry.tooShort"))
                    .accessibilityIdentifier("animatic.entry.\(index).tooShort")
            }
            // action: sheets.animaticTaBortRad
            Button(L("animatic.remove"), systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                .help(L("animatic.remove.help"))
        }
        .padding(.vertical, 2)
    }
}

/// The animatic bar's tool buttons: title and symbol, or the symbol alone (in a 24 pt target) with
/// the title as its spoken name.
private struct AnimaticBarLabelStyle: LabelStyle {
    let compact: Bool
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if compact {
            Label { configuration.title } icon: { configuration.icon }.labelStyle(.iconOnlyHitTarget)
        } else {
            Label { configuration.title } icon: { configuration.icon }.labelStyle(.titleAndIcon)
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
