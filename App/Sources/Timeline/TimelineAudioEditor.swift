import SwiftUI
import SparkKit

/// Mixing an audio clip on the timeline: mute, volume, fades, trim and the link to a shot.
/// Shown as a popover on the clip; changes are saved when a slider is let go.
struct TimelineAudioEditor: View {
    /// An action in a sibling app ("Redigera i Jämmer" / "Sluta redigera i Jämmer").
    struct SiblingEdit {
        var title: String
        var systemImage: String
        var enabled: Bool
        var help: String
        var perform: () -> Void
    }

    let track: AudioTrack
    let canEdit: Bool
    @Binding var isMuted: Bool
    /// Shots on this timeline, for linking; the name to show and the shot's id.
    let shots: [(id: String, name: String)]
    let onVolume: (Double) -> Void
    let onFades: (_ fadeIn: Double, _ fadeOut: Double) -> Void
    let onTrim: (_ start: Double, _ end: Double) -> Void
    let onLink: (String?) -> Void
    /// Mutes or unmutes the clip for everyone and in the render (its own flag); nil on a server
    /// without the flag.
    var onMuteForAll: ((Bool) -> Void)? = nil
    /// Where the clip's transcript is read and corrected; nil: no transcript section.
    var transcript: TranscriptSection.Context? = nil
    var siblingEdit: SiblingEdit? = nil
    let onDelete: () -> Void

    @State private var volume = 1.0
    @State private var fadeIn = 0.0
    @State private var fadeOut = 0.0
    @State private var trimStart = 0.0
    @State private var trimEnd = 0.0

    var body: some View {
        Form {
            // Speech made with a cloned voice is marked as such (the series' provider rules).
            if let voice = track.clonedVoice {
                Section {
                    Label(voice.detailText, systemImage: "person.wave.2")
                        .accessibilityIdentifier("timeline.audio.clonedVoice")
                } footer: {
                    Text(L("audioEditor.clonedVoice.footer"))
                }
            }
            Section {
                // action: timeline.mixernTystaLokalt
                Toggle(L("audioEditor.mute"), isOn: $isMuted)
                    .help(L("audioEditor.mute.help"))
                    .accessibilityIdentifier("timeline.audio.mute")
                if let onMuteForAll {
                    // action: timeline.mixernTystaForAlla
                    Toggle(L("audioEditor.muteForAll"), isOn: Binding(get: { track.isMutedForAll }, set: { onMuteForAll($0) }))
                        .help(L("audioEditor.muteForAll.help"))
                        .disabled(!canEdit)
                        .accessibilityIdentifier("timeline.audio.muteForAll")
                }
                LabeledContent(L("audioEditor.volume")) {
                    HStack {
                        // action: timeline.mixernVolym
                        Slider(value: $volume, in: 0...1) { editing in if !editing { onVolume(volume) } }
                            .frame(width: 160)
                            .accessibilityLabel(L("audioEditor.volume"))
                            .accessibilityValue(SpokenValue.percent(volume))
                            .accessibilityIdentifier("timeline.audio.volume")
                        Text(SpokenValue.percent(volume)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            }
            Section {
                // action: timeline.mixernFadeInFadeUt
                fadeSlider(L("audioEditor.fadeIn"), spoken: L("audioEditor.fadeIn.spoken"), value: $fadeIn, id: "timeline.audio.fadeIn")
                // action: timeline.mixernFadeInFadeUt
                fadeSlider(L("audioEditor.fadeOut"), spoken: L("audioEditor.fadeOut.spoken"), value: $fadeOut, id: "timeline.audio.fadeOut")
            } header: {
                Text(L("audioEditor.fades"))
            } footer: {
                Text(L("audioEditor.fades.footer"))
            }
            Section {
                // action: timeline.mixernTrimStartTrimSlut
                trimSlider(L("audioEditor.trimStart"), spoken: L("audioEditor.trimStart.spoken"), value: $trimStart, range: 0...max(0.1, track.duration - 0.1), id: "timeline.audio.trimStart")
                // action: timeline.mixernTrimStartTrimSlut
                trimSlider(L("audioEditor.trimEnd"), spoken: L("audioEditor.trimEnd.spoken"), value: $trimEnd, range: min(0.1, track.duration)...max(0.1, track.duration), id: "timeline.audio.trimEnd")
                // action: timeline.mixernAterstallTrim
                Button(L("audioEditor.trimReset")) {
                    trimStart = 0; trimEnd = track.duration
                    onTrim(0, track.duration)
                }
                .disabled(trimStart == 0 && abs(trimEnd - track.duration) < 0.01)
            } header: {
                Text(L("audioEditor.trim"))
            } footer: {
                Text(L("audioEditor.trim.footer", TimelineScreen.timecode(max(0, trimEnd - trimStart)), TimelineScreen.timecode(track.duration)))
            }
            Section {
                // action: timeline.mixernFoljerShot
                Picker(L("audioEditor.follows"), selection: Binding(get: { track.linkedShotId }, set: { onLink($0) })) {
                    Text(L("audioEditor.follows.none")).tag(String?.none)
                    ForEach(shots, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                }
                .accessibilityIdentifier("timeline.audio.link")
            } footer: {
                Text(L("audioEditor.follows.footer"))
            }
            if let transcript { TranscriptSection(track: track, context: transcript) }
            if let siblingEdit {
                Section {
                    // action: timeline.mixernJammerKnappen
                    Button(siblingEdit.title, systemImage: siblingEdit.systemImage, action: siblingEdit.perform)
                        .disabled(!siblingEdit.enabled)
                        .help(siblingEdit.help)
                        .accessibilityIdentifier("timeline.audio.jammer")
                }
            }
            Section {
                // action: timeline.mixernRadera
                Button(L("audioEditor.delete"), role: .destructive, action: onDelete)
                    .accessibilityIdentifier("timeline.audio.delete")
            }
        }
        .formStyle(.grouped)
        .disabled(!canEdit)
        .frame(width: 380)
        .frame(minHeight: 460)
        .onAppear(perform: sync)
        .onChange(of: track) { sync() }
    }

    private func sync() {
        volume = track.volume ?? 1
        fadeIn = track.fadeIn ?? 0
        fadeOut = track.fadeOut ?? 0
        trimStart = track.startTime
        trimEnd = track.trimEnd
    }

    private func fadeSlider(_ title: String, spoken: String, value: Binding<Double>, id: String) -> some View {
        LabeledContent(title) {
            HStack {
                // action: timeline.mixernFadeInFadeUt
                Slider(value: value, in: 0...max(0.1, track.maximumFade, value.wrappedValue), step: 0.1) { editing in
                    if !editing { onFades(fadeIn, fadeOut) }
                }
                    .frame(width: 160)
                    .accessibilityLabel(spoken)
                    .accessibilityValue(SpokenValue.seconds(value.wrappedValue))
                    .accessibilityIdentifier(id)
                Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(1)))) s")
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }

    private func trimSlider(_ title: String, spoken: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
        LabeledContent(title) {
            HStack {
                // action: timeline.mixernTrimStartTrimSlut
                Slider(value: value, in: range) { editing in
                    guard !editing else { return }
                    let clamped = AudioTrack.clampedTrim(start: trimStart, end: trimEnd, duration: track.duration)
                    trimStart = clamped.start; trimEnd = clamped.end
                    onTrim(clamped.start, clamped.end)
                }
                .frame(width: 160)
                .accessibilityLabel(spoken)
                .accessibilityValue(SpokenValue.seconds(value.wrappedValue))
                .accessibilityIdentifier(id)
                Text(TimelineScreen.timecode(value.wrappedValue)).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }
}
