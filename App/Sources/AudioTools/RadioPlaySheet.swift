import SwiftUI
import SparkKit

/// Radio plays: built (free) from the dialogue of the chosen scenes' shots, cast with
/// ElevenLabs voices, generated (paid, explicit button only) and played per line or in full.
struct RadioPlaySheet: View {
    let session: ProjectSession
    @State private var plays: [RadioPlay] = []
    /// The list's selection: a switch with unsaved roles asks first (`SelectionGuard`).
    @State private var choice = SelectionGuard<String>(current: nil)
    /// The roles being cast, per play: they outlive a switch in the list.
    @State private var casts: [String: FormDraft<[String: String]>] = [:]
    /// Klar and Esc ask while some play's roles are unsaved.
    @State private var closeGuard = ToolSheetCloseGuard()
    @State private var saveError: String?
    private var selection: String? { choice.current }
    @State private var catalog = VoiceCatalog()
    @State private var player = ClipPlayer()
    @State private var loading = true
    @State private var message: AudioToolMessage?

    static let newId = "__new__"

    var body: some View {
        HSplitView {
            List(selection: Binding(get: { choice.current }, set: { select($0) })) {
                // action: sheets.horspelLista
                ForEach(plays) { play in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(play.name)
                        Text(verbatim: [L("radioPlaySheet.lines", count: play.segments.count), play.status.title].joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(play.id)
                }
            }
            .overlay {
                if loading { ProgressView() }
                else if plays.isEmpty {
                    ContentUnavailableView(L("radioPlaySheet.empty.title"), systemImage: "theatermasks",
                                           description: Text(L("radioPlaySheet.empty.text")))
                }
            }
            .safeAreaInset(edge: .bottom) {
                // action: sheets.horspelNytt
                Button(L("radioPlaySheet.new"), systemImage: "plus") { select(Self.newId) }
                    .buttonStyle(.borderless).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(!session.canEdit)
            }
            .frame(minWidth: 200, idealWidth: 240, maxWidth: 300)

            Group {
                if selection == Self.newId {
                    NewRadioPlayForm(session: session, suggestedName: L("radioPlaySheet.defaultName", Localization.number(Double(plays.count + 1)))) { created in
                        plays.insert(created, at: 0)
                        choice.set(created.id)
                    }
                } else if let play = plays.first(where: { $0.id == selection }) {
                    RadioPlayDetail(session: session, play: play, catalog: catalog, player: player,
                                    cast: castBinding(play),
                                    onChange: { updated in replace(updated) },
                                    onDelete: { removed in
                                        plays.removeAll { $0.id == removed.id }
                                        casts[removed.id] = nil
                                        choice.set(plays.first?.id)
                                    })
                    .id(play.id)
                } else {
                    ContentUnavailableView(L("radioPlaySheet.none.title"), systemImage: "theatermasks",
                                           description: Text(L("radioPlaySheet.none.text")))
                }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolSheet(L("radioPlaySheet.title"), subtitle: L("radioPlaySheet.subtitle"), size: .large, closeGuard: closeGuard) {
            // action: sheets.horspelLista
            Button(L("audioTools.refresh"), systemImage: "arrow.clockwise") { Task { await load() } }
                .labelStyle(.iconOnly)
                .help(L("radioPlaySheet.refresh.help"))
        }
        .overlay(alignment: .bottom) {
            if let message {
                StatusLabel(message.kind, message.text).font(.callout).padding(8).glassEffect(in: .rect(cornerRadius: 8)).padding()
                    .onTapGesture { self.message = nil }
                    .accessibilityHint(L("audioTools.message.closeHint"))
            }
        }
        .task {
            async let list: Void = load()
            async let voices: Void = catalog.load(api: session.api, workspaceId: session.project.workspaceId)
            _ = await (list, voices)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ClipPlayerBar(player: player) }
        .onDisappear { player.stop() }
        .onChange(of: dirtyPlays, initial: true) { _, dirty in
            closeGuard.isDirty = !dirty.isEmpty
            closeGuard.name = dirty.count == 1 ? (plays.first { $0.id == dirty[0] }?.name ?? "") : L("radioPlaySheet.title")
            closeGuard.save = { await saveAllCasts() }
            closeGuard.discard = { casts = [:] }
        }
        // Another play with unsaved roles: Spara (the default), Släng or Avbryt, which keeps both.
        .alert(L("radioPlaySheet.unsaved.title", plays.first { $0.id == choice.current }?.name ?? ""),
               isPresented: Binding(get: { choice.asking }, set: { if !$0, choice.asking { choice.resolve(.cancel) } })) {
            // action: sheets.horspelSparaRollbesattning
            Button(L("common.save")) { Task { await saveAndSwitch() } }
                .sparkDefaultAction()
                .accessibilityIdentifier("toolSheet.unsaved.save")
            // action: sheets.horspelSlangRollbesattningen
            Button(L("toolSheet.unsaved.discard"), role: .destructive) {
                if let id = choice.current { casts[id] = nil }
                choice.resolve(.discard)
            }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) { choice.resolve(.cancel) }
        } message: {
            Text(L("radioPlaySheet.unsaved.message"))
        }
    }

    /// The plays whose roles are changed and not saved.
    private var dirtyPlays: [String] { casts.filter(\.value.isDirty).map(\.key).sorted() }

    private func castBinding(_ play: RadioPlay) -> Binding<FormDraft<[String: String]>> {
        Binding(get: { casts[play.id] ?? FormDraft(saved: play.voiceAssignments) },
                set: { casts[play.id] = $0 })
    }

    private func select(_ id: String?) {
        let dirty = choice.current.map { casts[$0]?.isDirty ?? false } ?? false
        _ = choice.request(id, dirty: dirty)
    }

    private func saveCast(_ playId: String) async -> Bool {
        guard let draft = casts[playId], draft.isDirty else { return true }
        let roles = draft.value.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        do {
            let updated = try await session.api.updateRadioPlay(playId, voiceAssignments: roles)
            replace(updated)
            casts[playId] = nil
            return true
        } catch {
            message = .failure(error)
            return false
        }
    }

    private func saveAndSwitch() async {
        guard let id = choice.current else { choice.resolve(.discard); return }
        if await saveCast(id) { choice.resolve(.save) } else { choice.resolve(.cancel) }
    }

    private func saveAllCasts() async -> Bool {
        for id in dirtyPlays { guard await saveCast(id) else { return false } }
        return true
    }

    private func load() async {
        defer { loading = false }
        do {
            plays = try await session.api.radioPlays(projectId: session.project.id)
            if selection == nil || (selection != Self.newId && !plays.contains { $0.id == selection }) { choice.set(plays.first?.id) }
        } catch { message = .failure(error) }
    }

    private func replace(_ play: RadioPlay) {
        if let i = plays.firstIndex(where: { $0.id == play.id }) { plays[i] = play }
    }
}

// MARK: - New

private struct NewRadioPlayForm: View {
    let session: ProjectSession
    let suggestedName: String
    let created: (RadioPlay) -> Void
    @State private var name = ""
    @State private var scenes: Set<String> = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section(L("radioPlaySheet.new")) {
                // action: sheets.horspelNytt
                FormTextField(L("common.name"), text: $name, prompt: suggestedName)
                    .onSubmit { if !scenes.isEmpty, !busy { Task { await create() } } }
            }
            Section {
                SceneChecklist(session: session, selection: $scenes)
            } header: {
                Text(L("radioPlaySheet.scenes"))
            } footer: {
                Text(L("radioPlaySheet.new.footer"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    if let error { StatusLabel(.error, error).font(.callout) }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    // No default-action shortcut here: the sheet's Klar owns Return.
                    // action: sheets.horspelNytt
                    Button(L("radioPlaySheet.create")) { Task { await create() } }
                        .sparkProminentButton()
                        .disabled(scenes.isEmpty || busy)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if let s = session.store.selectedSceneId { scenes = [s] } }
    }

    private func create() async {
        busy = true
        defer { busy = false }
        let ordered = session.store.scenes.map(\.id).filter(scenes.contains)
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? suggestedName : name
        do {
            created(try await session.api.createRadioPlay(projectId: session.project.id, name: String(title.prefix(200)), sceneIds: ordered))
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

// MARK: - Detail

private struct RadioPlayDetail: View {
    let session: ProjectSession
    let play: RadioPlay
    let catalog: VoiceCatalog
    let player: ClipPlayer
    /// The roles being cast: the sheet's, so a switch in the list does not throw them away.
    @Binding var cast: FormDraft<[String: String]>
    let onChange: (RadioPlay) -> Void
    let onDelete: (RadioPlay) -> Void

    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var busy: String?
    @State private var message: AudioToolMessage?
    @State private var paid = PaidActionPresenter()
    @State private var confirmDelete = false
    /// The register's voice models (nil: a server without the choice) and the one chosen.
    @State private var models: ModelCatalog?
    @State private var voiceModel: String?
    @State private var liveStatus: AudioToolStatus?
    /// The server stops and resumes a run (`ServerInfo.radioPlayResume`): only then is Avbryt offered.
    @State private var resumable = false
    /// Avbryt has been pressed and its answer has not come.
    @State private var cancelling = false
    /// Avbryt was pressed for the run this sheet started (its answer is the play as a draft).
    @State private var cancelRequested = false

    private var castToSave: [String: String] { cast.value.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty } }
    private var castDirty: Bool { castToSave != play.voiceAssignments }
    /// The play as it would be generated (with unsaved casting applied).
    private var effective: RadioPlay { var p = play; p.voiceAssignments = castToSave; return p }
    private var status: AudioToolStatus { liveStatus ?? play.status }
    /// What Generera makes and costs now: only the lines that are missing or have changed (1c).
    private var cost: RadioPlayGenerateCost { RadioPlayGenerateCost(effective, chosen: voiceModel, catalog: models) }
    /// The voice model sent with Generera: only when the server offers a choice.
    private var chosenModel: String? { VoiceModels.offered(models) == nil ? nil : voiceModel }
    private var fullClips: [(id: String, url: URL)] {
        play.segments.enumerated().compactMap { i, seg in
            seg.audioUrl.flatMap { session.api.resolveMediaURL($0) }.map { ("seg-\(play.id)-\(i)", $0) }
        }
    }

    var body: some View {
        Form {
            Section {
                // action: sheets.horspelBytNamn
                FormTextField(L("common.name"), text: $name)
                    .focused($nameFocused)
                    .onSubmit { Task { await rename() } }
                    // Saved when the field loses focus too, not only with Return.
                    .onChange(of: nameFocused) { _, focused in if !focused { Task { await rename() } } }
                LabeledContent(L("radioPlaySheet.status")) {
                    HStack(spacing: 6) {
                        if status == .generating { ProgressView().controlSize(.small) }
                        Text(status.title)
                    }
                }
                LabeledContent(L("radioPlaySheet.scenes"), value: Localization.list(play.sceneIds.map { session.store.sceneName($0) }.filter { !$0.isEmpty }))
                let total = play.segments.compactMap(\.duration).reduce(0, +)
                if total > 0 { LabeledContent(L("radioPlaySheet.length"), value: AudioToolsFormat.seconds(total)) }
                // At the top, with the play's own facts: at the end of the form it lay below the sheet's
                // visible part, under the cast and every line.
                HStack {
                    Spacer()
                    // action: sheets.horspelRadera
                    Button(L("radioPlaySheet.delete"), role: .destructive) { confirmDelete = true }
                        .disabled(!session.canEdit)
                        .accessibilityIdentifier("radioPlay.delete")
                }
            }

            Section {
                if play.characters.isEmpty {
                    Text(L("radioPlaySheet.noLines")).foregroundStyle(.secondary)
                }
                // action: sheets.horspelGenereraRosterBetalt
                VoiceModelPicker(models: models, selection: $voiceModel)
                ForEach(play.characters, id: \.self) { character in
                    // action: sheets.horspelSparaRollbesattning
                    VoicePicker(title: character, catalog: catalog,
                                voiceId: Binding(get: { cast.value[character] ?? "" }, set: { cast.value[character] = $0 }),
                                allowsNone: true)
                }
                if let error = catalog.error {
                    StatusLabel(.error, error).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if let fallback = effective.fallbackVoiceId, play.characters.contains(where: { castToSave[$0] == nil }) {
                        Text(L("radioPlaySheet.fallbackVoice", catalog.name(for: fallback))).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    // action: sheets.horspelSparaRollbesattning
                    Button(L("radioPlaySheet.saveCast")) { Task { await saveCast() } }
                        .disabled(!castDirty || busy != nil)
                }
            } header: {
                Text(L("radioPlaySheet.cast"))
            }

            Section(L("radioPlaySheet.linesHeader")) {
                ForEach(Array(play.segments.enumerated()), id: \.offset) { i, seg in
                    SegmentRow(segment: seg, voiceName: effective.voiceId(for: seg.characterName).map(catalog.name(for:)),
                               playing: player.playingId == "seg-\(play.id)-\(i)") {
                        player.toggle(id: "seg-\(play.id)-\(i)", url: seg.audioUrl.flatMap { session.api.resolveMediaURL($0) })
                    }
                }
            }

            Section {
                HStack {
                    // action: sheets.horspelSpelaReplikEllerAlla
                    Button(player.isPlaying && player.playingId?.hasPrefix("seg-\(play.id)") == true ? L("audioTools.stop") : L("radioPlaySheet.playAll"),
                           systemImage: player.isPlaying && player.playingId?.hasPrefix("seg-\(play.id)") == true ? "stop.fill" : "play.fill") {
                        if player.playingId?.hasPrefix("seg-\(play.id)") == true { player.stop() } else { player.play(fullClips) }
                    }
                    .disabled(fullClips.isEmpty)
                    // action: sheets.horspelLaggAllaReplikerPa
                    TimelinePlacementMenu(session: session, title: L("radioPlaySheet.placeAll"), preferredSceneId: play.sceneIds.first) { placement, scene in
                        Task { await placeAll(placement, scene) }
                    }
                    .fixedSize()
                    .disabled(!play.isGenerated || busy != nil)
                    Spacer()
                    if busy != nil { ProgressView().controlSize(.small) }
                    // Avbryt: only from a server that stops a run (an older one has no such route).
                    if status == .generating, resumable {
                        // action: sheets.horspelAvbrytGenereringen
                        Button(L("common.cancel")) { cancel() }
                            .disabled(cancelling || !session.canEdit)
                            .help(L("radioPlaySheet.cancel.help"))
                            .accessibilityIdentifier("radioPlay.cancel")
                    }
                    // action: sheets.horspelGenereraRosterBetalt
                    Button(L("audioTools.generate"), systemImage: "waveform.badge.mic") {
                        // Only the lines that are missing or have changed, and the price of just those (1c).
                        let now = cost
                        paid.ask(.voices(title: L("radioPlaySheet.paid.title"), detail: generateWarning(now), characters: now.characters,
                                         price: VoiceModels.price(chosenModel, in: models),
                                         ownRate: VoiceModels.ownPriceApplies(chosenModel, in: models),
                                         verb: L("radioPlaySheet.paid.verb", count: now.lines))) { Task { await generate(lines: now.lines) } }
                    }
                        .disabled(effective.generateBlocker != nil || busy != nil || status == .generating || cost.lines == 0 || !session.canEdit)
                        .accessibilityIdentifier("radioPlay.generate")
                }
                if status == .generating {
                    // Read again while it runs (`RadioPlayFollow`): how far it has come, from the play itself.
                    Text(verbatim: [L("radioPlaySheet.inProgress"), RadioPlayFollow.progress(play)].joined(separator: " "))
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("radioPlay.progress")
                }
                HStack(alignment: .firstTextBaseline) {
                    ElevenLabsCostNote(characters: cost.characters, rebill: cost.kept > 0,
                                       price: VoiceModels.price(chosenModel, in: models),
                                       statedUnknown: VoiceModels.statedUnknown(chosenModel, in: models))
                    Spacer()
                    if let blocker = effective.generateBlocker { StatusLabel(.warning, blocker).font(.caption) }
                }
                if let busy, status != .generating { Text(busy).font(.callout).foregroundStyle(.secondary) }
                if let message { StatusLabel(message.kind, message.text).font(.callout).textSelection(.enabled) }
            }

        }
        .formStyle(.grouped)
        .onAppear {
            name = play.name
            cast.adoptSaved(play.voiceAssignments)
        }
        .task {
            // The register's voice models (the picker, and the price of the one chosen), and
            // whether the server can stop a run.
            async let catalogue = try? session.api.modelCatalog(workspaceId: session.project.workspaceId)
            async let resumes = session.api.serverResumesRadioPlays()
            models = await catalogue
            if voiceModel == nil { voiceModel = VoiceModels.offered(models)?.first?.id }
            resumable = await resumes
        }
        // While the play is being generated (by this sheet, or a run the sheet found going): read
        // it again after 2, 4 and 8 s, then every 15 s. A play a stopped helper left `generating`
        // comes back as the draft it is, with the lines already made.
        .task(id: status == .generating) {
            guard status == .generating else { return }
            _ = await RadioPlayFollow.follow(play.id, api: session.api) { fresh in onChange(fresh) }
        }
        .paidConfirmation(paid)
        .confirmDestructive(ConfirmText.delete(play.name, fallback: L("confirm.delete.thing.radioPlay")), isPresented: $confirmDelete,
                            message: L("radioPlaySheet.delete.message")) {
            Task { await delete() }
        }
    }

    /// Whole sentences, each its own key, one after another.
    private func generateWarning(_ cost: RadioPlayGenerateCost) -> String {
        var sentences = [L("radioPlaySheet.warning.cost", cost.characters.formatted(.number.locale(Localization.locale)))]
        // The lines that already have their sound are kept: they are not made or billed again.
        if cost.kept > 0 { sentences.append(L("radioPlaySheet.warning.kept", count: cost.kept)) }
        if castDirty { sentences.append(L("radioPlaySheet.warning.saveCast")) }
        sentences.append(L("radioPlaySheet.warning.long"))
        return sentences.joined(separator: " ")
    }

    // MARK: Actions

    private func rename() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != play.name else { return }
        do { onChange(try await session.api.updateRadioPlay(play.id, name: String(trimmed.prefix(200)))) }
        catch { message = .failure(error) }
    }

    @discardableResult
    private func saveCast() async -> Bool {
        do {
            let updated = try await session.api.updateRadioPlay(play.id, voiceAssignments: castToSave)
            cast.markSaved(cast.value)
            onChange(updated)
            return true
        } catch {
            message = .failure(error)
            return false
        }
    }

    /// The only place the paid radio-play endpoint is called (after the confirmation dialog).
    private func generate(lines: Int) async {
        player.stop()
        if castDirty { guard await saveCast() else { return } }
        busy = L("radioPlaySheet.generating", count: lines)
        liveStatus = .generating
        cancelRequested = false
        defer { busy = nil; liveStatus = nil }
        do {
            let done = try await session.api.generateRadioPlay(play.id, model: chosenModel)
            onChange(done)
            // Avbryt's answer is the play as a draft, with the lines made so far.
            message = done.status == .completed ? AudioToolMessage(.success, L("radioPlaySheet.done")) : stoppedMessage(done)
        } catch {
            let fresh = try? await session.api.radioPlay(play.id)
            if let fresh { onChange(fresh) }
            message = cancelRequested ? stoppedMessage(fresh ?? play)
                : AudioToolMessage(.error, L("audioTools.generateFailed", UserFacingError.message(for: error)))
        }
    }

    /// Avbryt: sent in a task of its own (`RadioPlayFollow.cancel`, the Stop rule), so that it
    /// reaches the server even when this sheet is closing and its own tasks are cancelled. The
    /// line on its way is finished and saved; no more are made.
    private func cancel() {
        cancelling = true
        cancelRequested = true
        let request = RadioPlayFollow.cancel(play.id, api: session.api)
        Task {
            defer { cancelling = false }
            do {
                let stopped = try await request.value
                onChange(stopped)
                message = stoppedMessage(stopped)
            } catch {
                message = .failure(error)
            }
        }
    }

    /// "Avbrutet. 2 av 5 repliker är klara och sparade."
    private func stoppedMessage(_ stopped: RadioPlay) -> AudioToolMessage {
        AudioToolMessage(.info, L("radioPlaySheet.stopped", Localization.number(Double(stopped.linesDone())), Localization.number(Double(stopped.spokenLines))))
    }

    private func delete() async {
        player.stop()
        // The server can't delete a radio play an animatic links to (FK error, 500).
        if let users = try? await session.api.animatics(projectId: session.project.id).filter({ $0.radioPlayId == play.id }),
           !users.isEmpty {
            message = AudioToolMessage(.warning, L("radioPlaySheet.inUse", Localization.list(users.map { L("radioPlaySheet.quoted", $0.name) })))
            return
        }
        do {
            try await session.api.deleteRadioPlay(play.id)
            onDelete(play)
        } catch {
            message = error.localizedDescription.contains("foreign key") // i18n:ok the database's own words in an older server's error
                ? AudioToolMessage(.warning, L("radioPlaySheet.inUseByAnimatic"))
                : .failure(error)
        }
    }

    /// Copies every line, back to back, onto the project's audio track (free).
    private func placeAll(_ placement: AudioPlacement, _ scene: String?) async {
        let segments = play.segments.filter(\.hasAudio)
        var cursor = 0.0
        defer { busy = nil }
        do {
            for (n, seg) in segments.enumerated() {
                busy = L("radioPlaySheet.placing", Localization.number(Double(n + 1)), Localization.number(Double(segments.count)))
                let at: AudioPlacement = switch placement {
                case .offset(let t): .offset(t + cursor)
                case .linked(let shot, let off): .linked(shotId: shot, offset: off + cursor)
                }
                let track = try await session.api.placeAudioOnTimeline(
                    sourceURL: seg.audioUrl!, fileName: "\(play.name) \(n + 1) \(seg.characterName)",
                    projectId: session.project.id, sceneId: scene, placement: at,
                    clonedVoice: seg.clonedVoice(voices: catalog.voices))
                cursor += track.duration > 0 ? track.duration : (seg.duration ?? 0)
            }
            message = AudioToolMessage(.success, L("radioPlaySheet.placed", count: segments.count))
        } catch {
            message = AudioToolMessage(.error, L("audioTools.placeFailed", UserFacingError.message(for: error)))
        }
    }
}

private struct SegmentRow: View {
    let segment: RadioPlay.Segment
    let voiceName: String?
    let playing: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // action: sheets.horspelSpelaReplikEllerAlla
            Button(action: toggle) {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle")
            }
            .buttonStyle(.borderless)
            .disabled(!segment.hasAudio)
            .help(segment.hasAudio ? (playing ? L("audioTools.stop") : L("radioPlaySheet.playLine")) : L("radioPlaySheet.notGenerated"))
            .accessibilityLabel(playing ? L("audioTools.stop") : L("radioPlaySheet.playLine"))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(segment.characterName == "Narrator" ? L("radioPlaySheet.narrator") : segment.characterName).font(.callout.bold()) // i18n:ok the server's own name for the narrator
                    if let voiceName { Text(voiceName).font(.caption).foregroundStyle(.secondary) }
                }
                Text(segment.line).textSelection(.enabled)
            }
            Spacer()
            if let d = segment.duration { Text(AudioToolsFormat.seconds(d)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
        }
    }
}
