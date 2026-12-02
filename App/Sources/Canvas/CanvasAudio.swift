import AppKit
import SwiftUI
import AVFoundation
import Observation
import SparkKit

/// Plays audio nodes on the canvas (`CanvasAudio.tsx` in the web client): one at a time,
/// double-click or the node's play button starts and pauses it.
///
/// An audio node stores the track id, not its URL, so the project's tracks are looked up the
/// first time (and again when a track is missing, e.g. one a colleague just uploaded).
@MainActor
@Observable
final class CanvasAudioPlayer {
    private(set) var playingNodeId: String?
    private(set) var lastError: String?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var urls: [String: String] = [:]
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var failureWatch: SoundFailureWatch?

    private static var players: [ObjectIdentifier: (session: () -> ProjectSession?, player: CanvasAudioPlayer)] = [:]

    /// The player of an open project.
    static func of(_ session: ProjectSession) -> CanvasAudioPlayer {
        players = players.filter { $0.value.session() != nil }
        if let entry = players[ObjectIdentifier(session)] { return entry.player }
        let player = CanvasAudioPlayer()
        players[ObjectIdentifier(session)] = ({ [weak session] in session }, player)
        return player
    }

    func toggle(_ node: CanvasNode, session: ProjectSession) {
        if playingNodeId == node.id {
            stop()
            return
        }
        // The sound's file is not on the server any more: nothing is started, and the same
        // message as for a missing film says why (`MediaAvailability.message(for:)`).
        if let gone = session.canvas.mediaAvailability(of: node) {
            stop()
            say(gone.message(for: .sound))
            return
        }
        guard let trackId = node.audioTrackId else {
            say(L("canvas.audio.noTrack"))
            return
        }
        stop()
        playingNodeId = node.id
        Task { [weak self] in
            guard let self else { return }
            if urls[trackId] == nil, let tracks = try? await session.api.audioTracks(projectId: session.project.id) {
                for track in tracks { urls[track.id] = track.url }
            }
            guard playingNodeId == node.id else { return }   // stopped while looking up
            guard let path = urls[trackId], let url = session.api.resolveMediaURL(path) else {
                playingNodeId = nil
                say(L("canvas.audio.trackGone"))
                return
            }
            lastError = nil
            let item = AVPlayerItem(url: url)
            let player = PlaybackMute.player(item: item)
            endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                                 object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
            // A node names its track, not a file, so the project's list of missing files does
            // not know it: when the file does not come, say why (`SoundFailureWatch`, SparkKit).
            let nodeId = node.id
            // A 404 may be the project's access (block 403→404): its `ProjectAccess` is asked first.
            failureWatch = SoundFailureWatch(item: item, url: url, api: session.api, access: session.access) { [weak self] message in
                guard let self, self.playingNodeId == nodeId else { return }
                self.stop()
                self.say(message)
            }
            self.player = player
            player.play()
        }
    }

    /// Shows why a sound did not play (the notice above the project, `CanvasAudioNotice`) and says it.
    private func say(_ message: String) {
        lastError = message
        AccessibilityNotification.Announcement(message).post()
    }

    /// The user closed the notice.
    func dismissError() { lastError = nil }

    func stop() {
        player?.pause()
        player = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        failureWatch?.cancel()
        failureWatch = nil
        playingNodeId = nil
    }
}

extension ProjectSession {
    // action: canvas.slappEttBiblioteksobjektPaCanvasen
    /// A library entity dropped on the canvas: its first image, or a note with its name.
    func placeLibraryItem(_ item: CanvasLibraryDrag, at point: CGPoint) {
        guard canEdit else { return }
        Task {
            var size: CGSize?
            if let path = item.imageURL, let url = api.resolveMediaURL(path),
               let image = await ImagePipeline.shared.image(for: url, maxPixel: 600) {
                size = CGSize(width: image.width, height: image.height)
            }
            let node = CanvasNode.libraryDrop(item, at: point, imageSize: size)
            canvas.separateStep { canvas.add(node) }
            canvas.selection = [node.id]
        }
    }
}

extension View {
    /// Lets a library row be dragged onto the canvas, where it becomes its first reference
    /// image or a note with its name (`ProjectView.tsx` in the web client).
    func canvasLibraryDrag(_ entity: LibraryEntity, session: ProjectSession) -> some View {
        onDrag {
            let item = CanvasLibraryDrag(entityId: entity.id, kind: entity.kind, name: entity.name,
                                         imageURL: session.library.thumbnailURL(for: entity))
            let provider = NSItemProvider()
            let data = item.encoded()
            provider.registerDataRepresentation(forTypeIdentifier: CanvasLibraryDrag.pasteboardType, visibility: .ownProcess) { done in
                done(data, nil)
                return nil
            }
            provider.suggestedName = entity.name
            return provider
        }
    }
}

/// Why a sound on the canvas did not play (its file is gone, or its track is): in the shared
/// notice area above the project, until it is closed or a sound plays. It was said nowhere.
struct CanvasAudioNotice: View {
    let session: ProjectSession

    var body: some View {
        let audio = CanvasAudioPlayer.of(session)
        if let message = audio.lastError {
            HStack(alignment: .top, spacing: 8) {
                StatusSymbol(.error)
                Text(message).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("canvasAudio.notice.text")
                Spacer(minLength: 8)
                NoticeCloseButton(help: L("uploadFailures.close"), spoken: L("canvas.audio.notice.close.spoken"),
                                  identifier: "canvasAudio.notice.dismiss") { audio.dismissError() }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("canvasAudio.notice")
        }
    }
}
