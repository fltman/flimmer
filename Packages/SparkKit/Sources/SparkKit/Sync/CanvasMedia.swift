import Foundation
import CoreGraphics

// Audio and library things on the canvas, and the project image, in the web client's formats
// (`pages/ProjectView.tsx`, `stores/audioStore.ts`, `components/canvas/ContextMenu.tsx`).

public extension CanvasNode {
    /// An audio node for an uploaded track, as the web client places one: 280 × 72, id
    /// `audio-<trackId>`, the track's id, names, duration and waveform in `data`. `point` is
    /// the node's top-left corner.
    static func audio(track: AudioTrack, at point: CGPoint) -> CanvasNode {
        CanvasNode(id: "audio-\(track.id)", type: .audio, x: point.x, y: point.y, width: 280, height: 72, data: [
            "audioTrackId": .string(track.id),
            "filename": .string(track.filename),
            "originalName": .string(track.originalName),
            "duration": .number(track.duration),
            "waveform": .array(track.waveform.map { .number($0) }),
        ])
    }

    /// The track an audio node plays.
    var audioTrackId: String? { data["audioTrackId"]?.stringValue }

    /// "Musik.mp3" for an audio node.
    var audioTitle: String {
        data["originalName"]?.stringValue ?? data["filename"]?.stringValue ?? L("canvasNode.kind.sound")
    }

    /// "1:05" for an audio node with a known duration.
    var audioDurationLabel: String? {
        guard let seconds = data["duration"]?.doubleValue, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    /// Waveform samples (0…1) of an audio node.
    var waveform: [Double] {
        guard case .array(let raw)? = data["waveform"] else { return [] }
        return raw.compactMap(\.doubleValue)
    }

    /// What dragging a library entity onto the board makes: its image when it has one,
    /// otherwise a sticky note with its name, blue for a character and green for a location
    /// (as the web client does). `point` is the drop point.
    static func libraryDrop(_ item: CanvasLibraryDrag, at point: CGPoint, imageSize: CGSize? = nil) -> CanvasNode {
        if let url = item.imageURL, !url.isEmpty {
            let size = imageSize ?? CGSize(width: 1, height: 1)
            let width = 300.0
            let height = width * Double(size.height / max(size.width, 1))
            return CanvasNode(id: "library-\(UUID().uuidString.lowercased())", type: .image,
                              x: point.x - width / 2, y: point.y - height / 2, width: width, height: height,
                              data: ["url": .string(url), "filename": .string(item.name)])
        }
        let color = switch item.kind { case .character: "blue"; case .location: "green"; default: "yellow" }
        return CanvasNode(id: "sticky-\(UUID().uuidString.lowercased())", type: .stickyNote,
                          x: point.x, y: point.y, width: 200, height: 150,
                          data: ["text": .string(item.name), "color": .string(color)])
    }
}

/// A library entity being dragged onto the canvas (the payload of the drag).
public struct CanvasLibraryDrag: Codable, Sendable, Hashable {
    public var entityId: String
    public var kind: LibraryEntity.Kind
    public var name: String
    public var imageURL: String?

    public init(entityId: String, kind: LibraryEntity.Kind, name: String, imageURL: String?) {
        self.entityId = entityId
        self.kind = kind
        self.name = name
        self.imageURL = imageURL
    }

    /// Pasteboard type of the drag.
    public static let pasteboardType = "se.flimmer.library-entity"

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }
    public static func decode(_ data: Data) -> CanvasLibraryDrag? { try? JSONDecoder().decode(Self.self, from: data) }
}

/// The upload a file dropped on the canvas takes.
public enum CanvasDropRoute: Equatable, Sendable {
    /// A project audio track (`POST /api/projects/:id/audio/upload`) with an audio node.
    case audio
    /// A glTF model in the workspace's 3D library (`POST /api/world3d/upload`) with a 3D card.
    /// Never the asset upload: that takes pictures and video, and analyses and thumbnails them.
    case model
    /// A picture or video asset (`POST /api/assets/upload`).
    case media
    case unsupported
}

public extension APIClient {
    /// Audio the canvas uploads as a track (`audio/upload`) rather than as an image or video.
    /// WebM stays a video, as in the web client's drop handler.
    static func isCanvasAudioFile(_ file: URL) -> Bool { audioTypes[file.pathExtension.lowercased()] != nil }

    /// Where a file dropped on the canvas goes, by its extension.
    static func canvasDropRoute(for file: URL) -> CanvasDropRoute {
        if isCanvasAudioFile(file) { return .audio }
        if GLTFFile.isModel(file.path) { return .model }
        return uploadMimeType(for: file) != nil ? .media : .unsupported
    }

    /// The file types the canvas takes, as the refusal lists them.
    static let canvasDropTypes = "PNG, JPEG, WebP, GIF, MP4, MOV, WebM, MP3, WAV, M4A, AAC, OGG, FLAC, GLB, glTF"

    /// Makes an image the project's picture on the start page (`PATCH /projects/:id`).
    func setProjectImage(projectId: String, url: String) async throws {
        struct Body: Encodable { let thumbnailUrl: String }
        let _: JSONValue = try await patch("/api/projects/\(projectId)", Body(thumbnailUrl: url))
    }
}
