import SwiftUI
import SparkKit

/// Voice-over: generated ElevenLabs narration clips (list, play, delete, place on the
/// timeline) and a form to generate new ones. Generating is paid and only runs from the
/// Generera… button after a confirmation.
struct VoiceoverSheet: View {
    let session: ProjectSession
    @State private var clips: [Voiceover] = []
    @State private var selection: Voiceover.ID?
    @State private var catalog = VoiceCatalog()
    @State private var player = ClipPlayer()
    @State private var loading = true
    @State private var message: AudioToolMessage?

    // Form
    @State private var text = ""
    @State private var voiceId = ""
    @State private var sceneId = ""
    @State private var stability = 0.5
    @State private var similarity = 0.75
    @State private var generating = false
    @State private var paid = PaidActionPresenter()
    /// The register's voice models (nil: a server without the choice) and the one chosen.
    @State private var models: ModelCatalog?
    @State private var voiceModel: String?
    @State private var placing: String?
    @State private var confirmDelete: Voiceover?

    private var request: VoiceoverRequest {
        VoiceoverRequest(text: text, voiceId: voiceId, workspaceId: session.project.workspaceId,
                         sceneId: sceneId.isEmpty ? nil : sceneId, stability: stability, similarityBoost: similarity,
                         model: VoiceModels.offered(models) == nil ? nil : voiceModel)
    }

    var body: some View {
        HSplitView {
            clipList.frame(minWidth: 280, idealWidth: 340, maxWidth: 460)
            VStack(spacing: 0) {
                form
                Divider()
                generateBar
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolSheet(L("voiceover.title"), subtitle: L("voiceover.subtitle"), size: .large)
        .task {
            if sceneId.isEmpty, let s = session.store.selectedSceneId { sceneId = s }
            async let list: Void = load()
            async let voices: Void = catalog.load(api: session.api, workspaceId: session.project.workspaceId)
            async let catalogue = try? session.api.modelCatalog(workspaceId: session.project.workspaceId)
            _ = await (list, voices)
            models = await catalogue
            if voiceModel == nil { voiceModel = VoiceModels.offered(models)?.first?.id }
            if voiceId.isEmpty, let first = catalog.voices.first { voiceId = first.voiceId }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ClipPlayerBar(player: player) }
        .onDisappear { player.stop() }
        .paidConfirmation(paid)
        .confirmDelete($confirmDelete, title: { ConfirmText.delete(String($0.text.prefix(40)), fallback: L("confirm.delete.thing.voiceover")) },
                       message: L("voiceover.delete.message")) { clip in
            Task { await delete(clip) }
        }
    }

    // MARK: Clips

    private var clipList: some View {
        List(selection: $selection) {
            // action: sheets.voiceOverLista
            ForEach(clips) { clip in
                VoiceoverRow(clip: clip, sceneName: clip.sceneId.map { session.store.sceneName($0) } ?? "",
                             playing: player.playingId == clip.id) {
                    player.toggle(id: clip.id, url: session.api.resolveMediaURL(clip.url))
                }
                .tag(clip.id)
                .contextMenu {
                    // action: sheets.voiceOverLyssnaForhandslyssna
                    Button(player.playingId == clip.id ? L("audioTools.stop") : L("audioTools.play")) {
                        player.toggle(id: clip.id, url: session.api.resolveMediaURL(clip.url))
                    }
                    // action: sheets.voiceOverGenereraRostBetalt
                    Button(L("voiceover.reuseText")) { text = clip.text; voiceId = clip.voiceId; sceneId = clip.sceneId ?? "" }
                    Divider()
                    // action: sheets.voiceOverRadera
                    Button(L("audioTools.delete"), role: .destructive) { confirmDelete = clip }.disabled(!session.canEdit)
                }
            }
        }
        .overlay {
            if loading { ProgressView() }
            else if clips.isEmpty {
                ContentUnavailableView(L("voiceover.empty.title"), systemImage: "waveform",
                                       description: Text(L("voiceover.empty.text")))
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                if let clip = clips.first(where: { $0.id == selection }) {
                    // action: sheets.voiceOverLaggPaTidslinjen
                    TimelinePlacementMenu(session: session, preferredSceneId: clip.sceneId) { placement, scene in
                        Task { await place(clip, placement, scene) }
                    }
                    .fixedSize()
                    if placing == clip.id { ProgressView().controlSize(.small) }
                } else {
                    Text(L("voiceover.selectToPlace")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let clip = clips.first(where: { $0.id == selection }) {
                    // action: sheets.voiceOverRadera
                    Button(L("voiceover.deleteClip"), systemImage: "trash", role: .destructive) { confirmDelete = clip }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                        .disabled(!session.canEdit)
                        .help(L("voiceover.deleteClip.help"))
                }
                // action: sheets.voiceOverLista
                Button(L("audioTools.refresh"), systemImage: "arrow.clockwise") { Task { await load() } }
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(L("audioTools.refresh.help"))
            }
            .padding(8)
        }
    }

    // MARK: Form

    private var form: some View {
        Form {
            Section(L("voiceover.voice")) {
                // action: sheets.voiceOverGenereraRostBetalt
                VoiceModelPicker(models: models, selection: $voiceModel)
                // action: sheets.voiceOverGenereraRostBetalt
                VoicePicker(title: L("voiceover.voice"), catalog: catalog, voiceId: $voiceId)
                if let voice = catalog.voices.first(where: { $0.voiceId == voiceId }), !voice.previewUrl.isEmpty {
                    // action: sheets.voiceOverLyssnaForhandslyssna
                    Button(player.playingId == "preview-\(voice.voiceId)" ? L("voiceover.preview.stop") : L("voiceover.preview"),
                           systemImage: player.playingId == "preview-\(voice.voiceId)" ? "stop.fill" : "play.circle") {
                        player.toggle(id: "preview-\(voice.voiceId)", url: URL(string: voice.previewUrl))
                    }
                    .help(L("voiceover.preview.help"))
                }
                if let error = catalog.error {
                    StatusLabel(.error, error).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent(L("voiceover.stability")) {
                    // action: sheets.voiceOverGenereraRostBetalt
                    Slider(value: $stability, in: 0...1) { Text(L("voiceover.stability")) } minimumValueLabel: { Text(L("voiceover.stability.low")) } maximumValueLabel: { Text(L("voiceover.stability.high")) }
                        .labelsHidden()
                }
                .help(L("voiceover.stability.help", Localization.number(stability, fractionDigits: 2...2)))
                LabeledContent(L("voiceover.similarity")) {
                    // action: sheets.voiceOverGenereraRostBetalt
                    Slider(value: $similarity, in: 0...1) { Text(L("voiceover.similarity")) } minimumValueLabel: { Text(L("voiceover.similarity.low")) } maximumValueLabel: { Text(L("voiceover.similarity.high")) }
                        .labelsHidden()
                }
                .help(L("voiceover.similarity.help", Localization.number(similarity, fractionDigits: 2...2)))
            }
            Section(L("voiceover.text")) {
                // action: sheets.voiceOverGenereraRostBetalt
                Picker(L("voiceover.scene"), selection: $sceneId) {
                    Text(L("voiceover.noScene")).tag("")
                    ForEach(session.store.scenes) { Text(L("audioTools.sceneInStory", $0.scene.name, $0.story.name)).tag($0.id) }
                }
                // The grouped form shows the title beside the menu; VoiceOver gets it from here.
                .accessibilityLabel(L("voiceover.scene"))
                .accessibilityIdentifier("voiceover.scene")
                // action: sheets.voiceOverGenereraRostBetalt
                TextEditor(text: $text)
                    .font(.body).frame(minHeight: 140)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(L("voiceover.text.prompt")).foregroundStyle(.tertiary).padding(.top, 1).padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
                    .editorBorder()
                    .accessibilityLabel(L("voiceover.text.spoken"))
                HStack {
                    let counted = L("voiceover.characters", text.count.formatted(.number.locale(Localization.locale)),
                                    VoiceoverRequest.maxCharacters.formatted(.number.locale(Localization.locale)))
                    if text.count > VoiceoverRequest.maxCharacters {
                        StatusLabel(.error, counted).font(.caption).monospacedDigit()
                    } else {
                        Text(counted).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let id = sceneId.nilIfEmpty, !sceneDialogue(id).isEmpty {
                        // action: sheets.voiceOverGenereraRostBetalt
                        Button(L("voiceover.sceneDialogue")) { text = sceneDialogue(id) }
                            .sparkLinkButton().font(.caption)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Cost note and the paid button, pinned below the scrolling form so they are never clipped.
    private var generateBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                ElevenLabsCostNote(characters: request.billableCharacters, price: VoiceModels.price(request.model, in: models),
                                   statedUnknown: VoiceModels.statedUnknown(request.model, in: models))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if generating { ProgressView().controlSize(.small) }
                // action: sheets.voiceOverGenereraRostBetalt
                Button(L("audioTools.generate"), systemImage: "waveform.badge.mic") {
                    paid.ask(.voices(title: L("voiceover.paid.title"),
                                     detail: L("voiceover.paid.detail", VoiceModels.name(request.model, in: models) ?? "ElevenLabs", // i18n:ok the service's name
                                               catalog.name(for: voiceId), request.billableCharacters.formatted(.number.locale(Localization.locale))),
                                     characters: request.billableCharacters, price: VoiceModels.price(request.model, in: models),
                                     ownRate: VoiceModels.ownPriceApplies(request.model, in: models))) { Task { await generate() } }
                }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!request.isValid || generating || !session.canEdit)
                    .fixedSize()
            }
            if let message {
                StatusLabel(message.kind, message.text).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !session.canEdit { StatusLabel(.info, L("audioTools.readOnly"), prominent: false).font(.caption) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func sceneDialogue(_ sceneId: String) -> String {
        session.store.shots(in: sceneId).compactMap { $0.dialogue?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: Actions

    private func load() async {
        defer { loading = false }
        do { clips = try await session.api.voiceovers(projectId: session.project.id) }
        catch { message = .failure(error) }
    }

    /// The only place the paid voice-over endpoint is called (after the confirmation dialog).
    private func generate() async {
        let request = request
        guard request.isValid else { return }
        generating = true
        defer { generating = false }
        message = AudioToolMessage(.progress, L("voiceover.generating"))
        do {
            let clip = try await session.api.generateVoiceover(projectId: session.project.id, request)
            clips.insert(clip, at: 0)
            selection = clip.id
            message = AudioToolMessage(.success, L("voiceover.done", AudioToolsFormat.seconds(clip.duration)))
            player.toggle(id: clip.id, url: session.api.resolveMediaURL(clip.url))
        } catch {
            message = AudioToolMessage(.error, L("audioTools.generateFailed", UserFacingError.message(for: error)))
        }
    }

    private func delete(_ clip: Voiceover) async {
        if player.playingId == clip.id { player.stop() }
        do {
            try await session.api.deleteVoiceover(projectId: session.project.id, id: clip.id)
            clips.removeAll { $0.id == clip.id }
            if selection == clip.id { selection = nil }
        } catch { message = .failure(error) }
    }

    private func place(_ clip: Voiceover, _ placement: AudioPlacement, _ scene: String?) async {
        placing = clip.id
        defer { placing = nil }
        do {
            let name = "\(clip.voiceName) – \(clip.text.prefix(40))"
            // A voice-over made with a cloned voice is marked as such on its clip (rule 9).
            _ = try await session.api.placeAudioOnTimeline(sourceURL: clip.url, fileName: name, projectId: session.project.id,
                                                           sceneId: scene, placement: placement,
                                                           clonedVoice: clip.clonedVoice(voices: catalog.voices))
            message = AudioToolMessage(.success, L("voiceover.placed"))
        } catch {
            message = AudioToolMessage(.error, L("audioTools.placeFailed", UserFacingError.message(for: error)))
        }
    }
}

private struct VoiceoverRow: View {
    let clip: Voiceover
    let sceneName: String
    let playing: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // action: sheets.voiceOverLyssnaForhandslyssna
            Button(action: toggle) {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .help(playing ? L("audioTools.stop") : L("audioTools.play"))
            .accessibilityLabel(playing ? L("audioTools.stop") : L("audioTools.play"))
            VStack(alignment: .leading, spacing: 2) {
                Text(clip.text).lineLimit(2)
                HStack(spacing: 6) {
                    Text(clip.voiceName)
                    Text(verbatim: "·")
                    Text(AudioToolsFormat.seconds(clip.duration))
                    if !sceneName.isEmpty { Text(verbatim: "·"); Text(sceneName) }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text(clip.createdAt, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
