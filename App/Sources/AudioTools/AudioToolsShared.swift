import SwiftUI
import AVFoundation
import SparkKit

/// Plays one clip, or a list of clips back to back, and reports which one is playing.
/// Used for voice previews, voice-over clips and radio-play segments.
@MainActor
@Observable
final class ClipPlayer {
    private(set) var playingId: String?
    /// Paused mid-clip (the clip stays current; `resume()` continues).
    private(set) var isPaused = false
    /// Position and length of the current clip, in seconds.
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var queue: [(id: String, url: URL)] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var timeObserver: Any?

    /// A clip is current (playing or paused).
    var isPlaying: Bool { playingId != nil }

    func pause() {
        guard isPlaying, !isPaused else { return }
        player?.pause()
        isPaused = true
    }

    func resume() {
        guard isPlaying, isPaused else { return }
        player?.play()
        isPaused = false
    }

    func togglePause() { if isPaused { resume() } else { pause() } }

    /// Jumps within the current clip.
    func seek(to seconds: Double) {
        guard let player else { return }
        let target = min(max(0, seconds), duration > 0 ? duration : seconds)
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func toggle(id: String, url: URL?) {
        if playingId == id { stop() } else if let url { play([(id, url)]) }
    }

    /// Plays the clips in order; `stop()` or a new `play` ends the sequence.
    func play(_ clips: [(id: String, url: URL)]) {
        stop()
        queue = clips
        advance()
    }

    func stop() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        removeTimeObserver()
        player?.pause()
        player = nil
        queue = []
        playingId = nil
        isPaused = false
        currentTime = 0
        duration = 0
    }

    private func removeTimeObserver() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func advance() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        guard !queue.isEmpty else { stop(); return }
        removeTimeObserver()
        let next = queue.removeFirst()
        let item = AVPlayerItem(url: next.url)
        let player = PlaybackMute.player(item: item)
        self.player = player
        playingId = next.id
        isPaused = false
        currentTime = 0
        duration = 0
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self, weak item] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let length = item?.duration.seconds, length.isFinite, length > 0 { self.duration = length }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        player.play()
    }
}

/// Pause and scrubbing for the clip a `ClipPlayer` is playing; shows nothing while idle.
struct ClipPlayerBar: View {
    let player: ClipPlayer
    @State private var scrub: Double?

    var body: some View {
        if player.isPlaying {
            HStack(spacing: 10) {
                Button { player.togglePause() } label: {
                    Image(systemName: player.isPaused ? "play.fill" : "pause.fill").frame(width: 18)
                }
                .accessibilityLabel(player.isPaused ? L("audioTools.player.resume") : L("audioTools.player.pause"))
                .accessibilityIdentifier("clipPlayer.pause")
                .help(player.isPaused ? L("audioTools.player.resume.help") : L("audioTools.player.pause"))
                Text(Self.time(scrub ?? player.currentTime)).monospacedDigit().font(.caption)
                Slider(value: Binding(get: { scrub ?? player.currentTime }, set: { scrub = $0 }),
                       in: 0...max(player.duration, 0.1)) { editing in
                    if !editing, let scrub { player.seek(to: scrub); self.scrub = nil }
                }
                .disabled(player.duration <= 0)
                .accessibilityLabel(L("audioTools.player.position"))
                .accessibilityIdentifier("clipPlayer.position")
                Text(Self.time(player.duration)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                Button { player.stop() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel(L("audioTools.stop"))
                    .help(L("audioTools.stop"))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    static func time(_ t: Double) -> String {
        let total = Int(max(0, t).rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The ElevenLabs voices of the workspace (free to list, but needs a configured key).
@MainActor
@Observable
final class VoiceCatalog {
    private(set) var voices: [Voice] = []
    private(set) var error: String?
    private(set) var loaded = false

    func load(api: APIClient, workspaceId: String) async {
        do {
            voices = try await api.voices(workspaceId: workspaceId).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            error = nil
        } catch {
            voices = []
            let raw = error.localizedDescription
            let text = raw.localizedCaseInsensitiveContains("ELEVENLABS_API_KEY")
                ? UserFacingError.message(for: "ElevenLabs API key not configured")
                : UserFacingError.message(for: error)
            // Whether it is the KEY that is missing is decided on the server's code (for an
            // older server: on its own English words), never on the text shown here, which
            // follows the app's language ("nyckel" is not in the English text).
            var keyMissing = raw.localizedCaseInsensitiveContains("ELEVENLABS_API_KEY")
            if case APIError.server(_, let words, let answer) = error {
                keyMissing = keyMissing || answer?.code == ServerErrorCode.missingKey.rawValue
                    || (answer == nil && words.localizedCaseInsensitiveContains("api key")) // i18n:ok the server's own English words
            }
            // The picker falls back to a free-text voice ID, so say that it still works.
            self.error = keyMissing ? L("audioTools.voices.keyMissing", text) : L("audioTools.voices.failed", text)
        }
        loaded = true
    }

    func name(for voiceId: String) -> String {
        voices.first { $0.voiceId == voiceId }?.name ?? voiceId
    }
}

/// Voice picker that falls back to a free-text voice ID when the list is unavailable.
struct VoicePicker: View {
    let title: String
    let catalog: VoiceCatalog
    @Binding var voiceId: String
    var allowsNone = false

    var body: some View {
        if catalog.voices.isEmpty {
            FormTextField(title, text: $voiceId, prompt: L("audioTools.voiceId.prompt"), width: 220)
        } else {
            Picker(title, selection: $voiceId) {
                if allowsNone || voiceId.isEmpty { Text(allowsNone ? L("audioTools.voice.default") : L("audioTools.voice.choose")).tag("") }
                ForEach(catalog.voices) { voice in
                    // The user's own cloned voices are listed and marked (the series' provider rules).
                    Text(voice.listTitle).tag(voice.voiceId).accessibilityLabel(voice.spokenTitle)
                }
                if !voiceId.isEmpty, !catalog.voices.contains(where: { $0.voiceId == voiceId }) {
                    Text(voiceId).tag(voiceId)
                }
            }
            // The grouped form shows the title beside the menu; VoiceOver gets it from here.
            .accessibilityLabel(title)
        }
    }
}

/// The voice model (the register's), shown only when the server offers a choice.
struct VoiceModelPicker: View {
    let models: ModelCatalog?
    @Binding var selection: String?

    var body: some View {
        if let offered = VoiceModels.offered(models) {
            Picker(L("audioTools.voiceModel"), selection: $selection) {
                ForEach(offered) { Text($0.name).tag(Optional($0.id)) }
            }
            .help(L("audioTools.voiceModel.help"))
            .accessibilityLabel(L("audioTools.voiceModel"))
            .accessibilityIdentifier("audioTools.voiceModel")
            // A model that has never answered a real call says so (the series' provider rules).
            if offered.first(where: { $0.id == selection })?.tried == false {
                StatusLabel(.info, ServiceRegistry.untriedLine).font(.caption)
                    .accessibilityIdentifier("audioTools.voiceModel.untried")
            }
        }
    }
}

/// "Kostar ElevenLabs-tecken: cirka …" note shown next to every paid button.
struct ElevenLabsCostNote: View {
    let characters: Int
    var rebill = false
    /// The voice model's price (the register's); nil: the user's own, else unknown.
    var price: ListedPrice? = nil
    /// The voice model's name when the server states its price is unknown (`VoiceModels.statedUnknown`).
    var statedUnknown: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label {
                let count = characters.formatted(.number.locale(Localization.locale))
                Text(rebill ? L("audioTools.cost.rebill", count) : L("audioTools.cost", count))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "creditcard")
            }
            CostBadge(elevenLabsCharacters: characters, price: price, statedUnknown: statedUnknown)
                .fixedSize()
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

/// Checkbox list of the project's scenes, grouped by story.
struct SceneChecklist: View {
    let session: ProjectSession
    @Binding var selection: Set<String>

    var body: some View {
        let scenes = session.store.scenes
        if scenes.isEmpty {
            Text(L("audioTools.scenes.none")).foregroundStyle(.secondary)
        } else {
            ForEach(scenes) { ref in
                let shots = session.store.shots(in: ref.id)
                let lines = shots.filter { !($0.dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
                Toggle(isOn: Binding(get: { selection.contains(ref.id) },
                                     set: { if $0 { selection.insert(ref.id) } else { selection.remove(ref.id) } })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ref.scene.name)
                        Text(verbatim: [ref.story.name, L("audioTools.scene.shots", count: shots.count),
                                        L("audioTools.scene.withDialogue", count: lines)].joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // A switch whose label is a stack has no spoken name of its own.
                .accessibilityLabel(L("audioTools.scene.spoken", ref.scene.name, ref.story.name))
                .accessibilityIdentifier("audioTools.scene.\(ref.id)")
            }
        }
    }
}

/// Menu for placing generated audio on the project's audio track: at the start of the
/// timeline, or linked to the first shot of a scene (so it follows the shot when re-cut).
struct TimelinePlacementMenu: View {
    let session: ProjectSession
    var title = L("audioTools.place")
    var preferredSceneId: String?
    let place: (_ placement: AudioPlacement, _ sceneId: String?) -> Void

    var body: some View {
        Menu {
            if let id = preferredSceneId, let shot = session.store.shots(in: id).first {
                Button(L("audioTools.place.sceneStart", session.store.sceneName(id))) { place(.linked(shotId: shot.id, offset: 0), id) }
                Divider()
            }
            Button(L("audioTools.place.timelineStart")) { place(.offset(0), preferredSceneId) }
            let scenes = session.store.scenes.filter { !session.store.shots(in: $0.id).isEmpty }
            if !scenes.isEmpty {
                Menu(L("audioTools.place.atScene")) {
                    ForEach(scenes) { ref in
                        Button(L("audioTools.sceneInStory", ref.scene.name, ref.story.name)) {
                            place(.linked(shotId: session.store.shots(in: ref.id)[0].id, offset: 0), ref.id)
                        }
                    }
                }
            }
        } label: {
            Label(title, systemImage: "waveform.badge.plus")
        }
        .disabled(!session.canEdit)
        .help(L("audioTools.place.help"))
    }
}

/// A line under an audio tool's form: what happened, with its state (`StatusLabel`).
struct AudioToolMessage: Equatable {
    var kind: StatusKind
    var text: String
    init(_ kind: StatusKind, _ text: String) { self.kind = kind; self.text = text }
    /// An error the server or the system gave, in the app's words.
    static func failure(_ error: Error) -> AudioToolMessage { AudioToolMessage(.error, UserFacingError.message(for: error)) }
}

enum AudioToolsFormat {
    /// "2,5 s" / "2.5 s" under a minute (the region's decimal sign), "1:05" from a minute.
    static func seconds(_ t: Double) -> String {
        let shown = t.isFinite && t > 0 ? t : 0
        if shown < 60 { return L("audioTools.seconds", shown.formatted(.number.precision(.fractionLength(1)).locale(Localization.locale))) }
        let total = Int(t.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func timecode(_ t: Double) -> String {
        let total = Int(max(0, t).rounded(.down))
        return String(format: "%d:%02d.%d", total / 60, total % 60, Int((max(0, t) - Double(total)) * 10))
    }
}
