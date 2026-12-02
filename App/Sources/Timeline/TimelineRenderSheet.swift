import SwiftUI
import Observation
import SparkKit

/// One render of the timeline to a finished video file on the server. Lives as long as the
/// timeline is open, so the sheet can be closed while the server works.
@MainActor
@Observable
final class TimelineRenderJob {
    private(set) var state: RenderState = .idle
    /// Media files the server left out of the film (`SkippedMedia`), said with its progress and result.
    private(set) var skippedMedia = 0
    var settings = RenderSettings()

    /// Follows `render:*` events for `projectId` until the calling task is cancelled.
    func listen(to events: AsyncStream<ServerEvent>, projectId: String) async {
        for await event in events {
            if case .render(let render) = event { state = state.applying(render, projectId: projectId) }
        }
    }

    /// Starts the render: ffmpeg on the server, no AI provider, nothing to pay. `format` is
    /// the project's frame rate and size.
    func start(api: APIClient, projectId: String, format: ProjectFormat, sceneIds: [String], tracks: [AudioTrack],
               otherTrackIds: [String], muted: Set<String>) async {
        guard !state.isRendering else { return }
        state = .rendering(percent: 0, skipped: [])
        skippedMedia = 0
        let request = RenderRequest(settings: settings, format: format, sceneIds: sceneIds, tracks: tracks, muted: muted,
                                    otherTrackIds: otherTrackIds)
        do {
            let started = try await api.renderTimeline(projectId: projectId, request)
            skippedMedia = max(0, started.skippedMedia ?? 0)
            // Events may already have moved the state on; only add what the answer knows.
            if case .rendering(let percent, _) = state {
                state = .rendering(percent: percent, skipped: started.skippedShots ?? [])
            }
        } catch {
            let message = UserFacingError.message(for: error)
            // The server says this in English when no shot has a picture or video to show.
            state = .failed(message.localizedCaseInsensitiveContains("no renderable segments")
                            ? L("render.nothingToRender") : message)
        }
    }

    func reset() { if !state.isRendering { state = .idle } }

    /// A short label for the toolbar while a render runs or has just finished.
    var badge: String? {
        switch state {
        case .rendering(let percent, _): SpokenValue.percent(Double(Int(percent)) / 100)
        case .finished: L("common.done")
        default: nil
        }
    }
}

/// Settings and progress for rendering the timeline to a video file.
struct TimelineRenderSheet: View {
    let session: ProjectSession
    @Bindable var job: TimelineRenderJob
    let sceneIds: [String]
    let tracks: [AudioTrack]
    /// Every audio clip of the project; the ones not on this timeline are left out of the film.
    let otherTrackIds: [String]
    let muted: Set<String>
    let duration: Double
    /// What the film will contain, in order (the timeline as it is now).
    var layout: TimelineLayout?
    var sceneName: (String) -> String = { _ in "" }
    /// How many of the film's clips are HDR films (`HDRVideo`): said before the render starts.
    var hdrClips = 0
    @Environment(AppSession.self) private var app
    @State private var saving = false
    @State private var saveError: String?

    var body: some View {
        Form {
            // Shots whose file the server no longer has: said here, before the render starts.
            if let warning = MissingMediaText.exportWarning(session.shotsWithMissingMedia(inScenes: sceneIds)) {
                Section {
                    StatusLabel(.warning, warning)
                        .font(.callout)
                        .accessibilityIdentifier("render.missingMedia")
                }
            }
            // HDR films: tone-mapped to SDR as the preview shows them, or (an older server) flat.
            if hdrClips > 0 {
                Section {
                    StatusLabel(.info, app.serverInfo?.hdrToSdr == false ? L("render.hdr.flat", count: hdrClips) : L("render.hdr", count: hdrClips))
                        .font(.callout)
                        .accessibilityIdentifier("render.hdr")
                }
            }
                        // The film is rendered in the project's format: the same two settings as in
            // Projektinställningar, so the timecode on the timeline is the film's.
            Section {
                // action: timeline.projektetsFormatBildfrekvensUpplosning
                ProjectFormatControls(session: session)
            } header: {
                Text(L("render.projectFormat"))
            } footer: {
                ProjectFormatFootnote(session: session)
            }
            Section {
                // action: timeline.renderingensKodekBithastighetLjudVideoljud
                Picker(L("render.codec"), selection: $job.settings.codec) {
                    ForEach(RenderSettings.Codec.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("render.codec")
                // action: timeline.renderingensKodekBithastighetLjudVideoljud
                Picker(L("render.bitrate"), selection: $job.settings.videoBitrate) {
                    ForEach(RenderSettings.bitrates, id: \.self) { rate in
                        Text(verbatim: rate.map { "\($0) Mbit/s" } ?? L("render.bitrate.automatic")).tag(rate)
                    }
                }
                .accessibilityIdentifier("render.bitrate")
            }
            Section(L("render.audio")) {
                // action: timeline.renderingensKodekBithastighetLjudVideoljud
                Toggle(L("render.includeAudio"), isOn: $job.settings.includeAudio)
                    .accessibilityIdentifier("render.includeAudio")
                // action: timeline.renderingensKodekBithastighetLjudVideoljud
                Toggle(L("render.includeVideoAudio"), isOn: $job.settings.includeVideoAudio)
                    .accessibilityIdentifier("render.includeVideoAudio")
                // action: timeline.renderingensKodekBithastighetLjudVideoljud
                Picker(L("render.audioCodec"), selection: $job.settings.audioCodec) {
                    ForEach(RenderSettings.AudioCodec.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!job.settings.includeAudio && !job.settings.includeVideoAudio)
                if !muted.isEmpty, job.settings.includeAudio {
                    Text(L("render.mutedLeftOut", count: muted.count))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if job.settings.includeAudio || job.settings.includeVideoAudio {
                    Text(L("render.volumeNote"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let layout { contents(layout) }
            Section {
                LabeledContent(L("promptInfo.length"), value: TimelineScreen.timecode(duration))
                LabeledContent(L("render.estimatedSize"),
                               value: L("render.estimatedSize.value", Localization.number(job.settings.estimatedMegabytes(duration: duration, format: session.store.format), fractionDigits: 0...0)))
                status
            } footer: {
                Text(session.api.isLocal ? L("render.footer.local") : L("render.footer.server"))
            }
        }
        .formStyle(.grouped)
        // Higher than its room on a small window: say that it goes on (`ScrollMoreCue`).
        .scrollMoreCue()
        .disabled(job.state.isRendering)
        .toolSheet(L("render.title"), subtitle: L("render.subtitle"), size: .medium) {
            // action: timeline.renderaVideo
            Button(job.state.isRendering ? L("render.rendering") : L("render.render")) {
                Task {
                    await job.start(api: session.api, projectId: session.project.id, format: session.store.format,
                                    sceneIds: sceneIds, tracks: tracks, otherTrackIds: otherTrackIds, muted: muted)
                }
            }
            .disabled(job.state.isRendering || duration == 0)
            .accessibilityIdentifier("render.start")
        }
    }

    @ViewBuilder
    private var status: some View {
        switch job.state {
        case .idle:
            EmptyView()
        case .rendering(let percent, let skipped):
            ProgressView(value: percent, total: 100) {
                Text(percent > 0 ? L("render.progress", SpokenValue.percent(Double(Int(percent)) / 100)) : L("render.starting"))
            }
            .accessibilityIdentifier("render.progress")
            skippedNote(skipped)
        case .finished(let url, let filename, let skipped):
            HStack {
                StatusLabel(.success, L("render.done"))
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                // action: timeline.sparaDenRenderadeFilen
                Button(L("render.save")) { save(url: url, filename: filename) }
                    .sparkProminentButton()
                    .disabled(saving)
                    .accessibilityIdentifier("render.save")
            }
            skippedNote(skipped)
            if let saveError { StatusLabel(.error, saveError).font(.callout) }
        case .failed(let message):
            StatusLabel(.error, message)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func skippedNote(_ skipped: [String]) -> some View {
        if !skipped.isEmpty {
            Text(L("render.skipped", Localization.list(skipped)))
                .font(.callout).foregroundStyle(.secondary)
        }
        if let files = SkippedMedia.filesNote(job.skippedMedia) {
            StatusLabel(.warning, files).font(.callout).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("render.skippedMedia")
        }
    }

    /// The film's segments and audio clips as the server will put them together.
    private func contents(_ layout: TimelineLayout) -> some View {
        Section {
            DisclosureGroup(Localization.list([L("render.contents.segments", count: layout.shots.reduce(0) { $0 + $1.segments.count }), L("render.contents.audioClips", count: layout.audio.count)])) {
                ForEach(layout.shots) { entry in
                    ForEach(entry.segments) { segment in
                        let start = entry.start + segment.start
                        HStack {
                            Text(TimelineScreen.timecode(start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            Text(entry.shot.hasMultipleClips ? "\(entry.shot.name) · \(segment.label)" : entry.shot.name).lineLimit(1)
                            Text(sceneName(entry.shot.sceneId)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            if segment.take?.asset == nil {
                                StatusChip(.warning, L("render.contents.black"))
                            }
                            Text("\(segment.duration.formatted(.number.precision(.fractionLength(0...2)))) s").monospacedDigit()
                        }
                        .font(.callout)
                    }
                }
                ForEach(layout.audio) { audio in
                    HStack {
                        Text(TimelineScreen.timecode(audio.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                        Label(audio.track.originalName, systemImage: muted.contains(audio.id) ? "speaker.slash" : "waveform").lineLimit(1)
                        Spacer()
                        if muted.contains(audio.id) || !job.settings.includeAudio { Text(L("render.contents.muted")).foregroundStyle(.secondary) }
                        Text("\(audio.duration.formatted(.number.precision(.fractionLength(0...2)))) s").monospacedDigit()
                    }
                    .font(.callout)
                }
            }
            .accessibilityIdentifier("render.contents")
        }
    }

    private func save(url path: String, filename: String?) {
        guard let remote = session.api.resolveMediaURL(path) else { return }
        let panel = NSSavePanel()
        let ext = remote.pathExtension.isEmpty ? job.settings.codec.fileExtension : remote.pathExtension
        panel.nameFieldStringValue = "\(session.project.name).\(ext)"
        guard let target = panel.chosenURL() else { return }
        saving = true
        saveError = nil
        Task {
            defer { saving = false }
            do {
                // Removes the download's own temporary file also when the server says no or
                // the file cannot be put in place.
                do { try await MediaDownload.save(from: remote, to: target) }
                catch MediaDownload.Failure.server { throw URLError(.badServerResponse) }
            } catch {
                saveError = L("render.saveFailed", UserFacingError.message(for: error))
            }
        }
    }
}
