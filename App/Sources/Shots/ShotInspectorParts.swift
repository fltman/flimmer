import SwiftUI
import AVKit
import SparkKit

/// A video take in the shot inspector: a real player with its own sound.
struct ShotVideoPreview: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player { PlayerView(player: player) } else { Rectangle().fill(.quaternary) }
        }
        .onAppear { if player == nil { player = PlaybackMute.player(url: url) } }
        .onChange(of: url) { _, new in player?.pause(); player = PlaybackMute.player(url: new) }
        .onDisappear { player?.pause() }
        .accessibilityLabel(L("clips.videoTake"))
        .accessibilityIdentifier("inspector.shot.video")
    }
}

/// Seconds of a (remote) video, or nil when AVFoundation can't read it (WebM).
func mediaDuration(of url: URL) async -> Double? {
    guard let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite, seconds > 0 else { return nil }
    return (seconds * 100).rounded() / 100
}

extension ProjectSession {
    /// Puts a take's picture on the canvas, selected, so the prompt bar uses it: as a
    /// reference image (image mode) or as the start frame of a video (video mode, with the
    /// shot's description as the prompt). Nothing is generated until the user sends.
    func useTakeOnCanvas(_ take: Take, asVideoSource: Bool, shotDescription: String?) {
        guard let asset = take.asset else { return }
        // A video take starts a new video from its poster frame.
        let url = asVideoSource && take.isVideo ? (asset.thumbnailUrl ?? asset.url) : asset.url
        let aspect = (asset.width ?? 0) > 0 && (asset.height ?? 0) > 0 ? Double(asset.height!) / Double(asset.width!) : 9.0 / 16
        let width = 300.0
        let center = canvas.visibleCenter
        var data: [String: JSONValue] = ["url": .string(url), "assetId": .string(asset.id)]
        if let name = asset.filename { data["filename"] = .string(name) }
        if url == asset.url, let thumb = asset.thumbnailUrl { data["thumbnailUrl"] = .string(thumb) }
        let node = CanvasNode(id: "take-\(UUID().uuidString.lowercased())", type: .image,
                              x: center.x - width / 2, y: center.y - width * aspect / 2,
                              width: width, height: width * aspect, data: data)
        canvas.add(node)
        canvas.selection = [node.id]
        prompt.mode = asVideoSource ? .video : .image
        if asVideoSource, let text = shotDescription, !text.isEmpty, !prompt.hasPrompt { prompt.offer(text, from: .shot) }
        prompt.requestFocus()
    }
}

/// The clips of a shot: length, slip offset and how many takes each has; add and remove.
struct ShotClipsSection: View {
    let session: ProjectSession
    let shot: Shot
    /// The clip whose takes the inspector shows.
    @Binding var selectedClipId: String?
    @Environment(AppSession.self) private var app
    @State private var pendingDelete: ClipSegment?
    @State private var error: String?

    private var length: Double { (shot.duration ?? 0) > 0 ? shot.duration! : TimelineLayout.defaultShotDuration }

    var body: some View {
        let segments = ClipLayout.segments(for: shot, shotDuration: length)
        VStack(alignment: .leading, spacing: 8) {
            // action: shotInspector.lasaEnShotsTakesOch
            ForEach(segments) { segment in
                if let clip = segment.clip { row(segment, clip: clip, removable: segments.count > 1) }
            }
            HStack {
                // action: shotInspector.nyttKlipp
                Button(L("clips.add"), systemImage: "plus") {
                    Task {
                        if let id = await session.store.addClip(to: shot.id) { selectedClipId = id } else { error = session.store.lastError }
                    }
                }
                .accessibilityIdentifier("inspector.shot.addClip")
                Spacer()
                Text(L("clips.share", Localization.number(length, fractionDigits: 0...1)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { StatusLabel(.error, error).font(.caption) }
        }
        .confirmDelete($pendingDelete, title: { ConfirmText.delete($0.label, fallback: L("confirm.delete.thing.clip")) },
                       message: L("clips.delete.message")) { segment in
            guard let clip = segment.clip else { return }
            Task {
                if await session.store.deleteClip(clip.id) {
                    if selectedClipId == clip.id { selectedClipId = nil }
                } else { error = session.store.lastError }
            }
        }
    }

    private func row(_ segment: ClipSegment, clip: Clip, removable: Bool) -> some View {
        let selected = (selectedClipId ?? shot.sortedClips.first?.id) == clip.id
        return HStack(spacing: 8) {
            // action: shotInspector.valjaKlippVarsTakesVisas
            Button {
                selectedClipId = clip.id
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
                    Text(segment.label).lineLimit(1)
                    if segment.take == nil {
                        StatusSymbol(.warning, label: L("clips.noTake"))
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(L("clips.showTakes"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            Spacer()
            // action: shotInspector.klipplangd
            TextField(L("clips.length.spoken", segment.label), value: Binding(get: { segment.duration }, set: { value in
                guard abs(value - segment.duration) > 0.001, value > 0 else { return }
                Task { await session.store.updateClip(clip.id, ClipPatch(duration: (value * 100).rounded() / 100)) }
            }), format: .number.precision(.fractionLength(0...2)))
                .followsAccessibilityValue()
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 54)
                .labelsHidden()   // in the inspector's form the label would stand above the field; hidden, it is the spoken name
            Text("s").foregroundStyle(.secondary)
            if segment.sourceOffset > 0 {
                Text(verbatim: "+\(Localization.number(segment.sourceOffset, fractionDigits: 1...1)) s")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help(L("clips.offset.help", Localization.number(segment.sourceOffset, fractionDigits: 2...2)))
            }
            if let take = segment.take, take.isVideo, let url = take.asset.flatMap({ app.api.resolveMediaURL($0.url) }) {
                // action: shotInspector.anpassaKlippTillVideon
                Button(L("clips.fit"), systemImage: "arrow.left.and.right") {
                    Task {
                        guard let seconds = await mediaDuration(of: url) else { error = L("clips.durationFailed"); return }
                        await session.store.updateClip(clip.id, ClipPatch(duration: seconds, clipStartOffset: 0))
                    }
                }
                .labelStyle(.iconOnlyHitTarget)
                .buttonStyle(.borderless)
                .help(L("clips.fit.help"))
            }
            // action: shotInspector.raderaKlipp
            Button(L("clips.delete"), systemImage: "trash") { pendingDelete = segment }
                .labelStyle(.iconOnlyHitTarget)
                .buttonStyle(.borderless)
                .disabled(!removable)
                .help(removable ? L("clips.delete.help") : L("clips.delete.last"))
                .accessibilityIdentifier("inspector.shot.deleteClip.\(clip.id)")
        }
    }
}
