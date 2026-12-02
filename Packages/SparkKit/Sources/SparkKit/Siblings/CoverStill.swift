import Foundation
import os

/// The picture behind the cover's waveform and title: a still of the project, never generated
/// (the series film's cover, 2026-11-30: Flimmer sent Glimmer only a blank black square, and the
/// cover was a thin waveform and a small title on black).
///
/// Which one (`CoverStillChoice`): the image node the agent named (`backgroundNodeId`), else the
/// image node selected on the canvas, else the story's first still, else the project's picture;
/// none keeps the black. Its bytes come from the project's own server only
/// (`APIClient.downloadCoverStill`), and go to Glimmer as a layer of their own
/// (`SiblingClient.addImageLayer`, `fit=cover`), darkened by the black under it (`set_layer`
/// opacity `SiblingCoverFlow.stillOpacity`).
public struct CoverStillRef: Sendable, Hashable {
    public enum Source: String, Sendable, Hashable {
        /// The node the agent named.
        case requestedNode
        /// The image node selected on the canvas.
        case selectedNode
        /// The first still of the story's shots.
        case storyStill
        /// The project's picture.
        case projectImage
        /// The title graphic (`CoverTitleChoice`): an image node named title, titel or logo.
        case namedNode
        /// The title graphic: an image node in a frame named so.
        case inNamedFrame
    }

    /// The stored media reference (`/uploads/…`).
    public var path: String
    public var source: Source
    /// The canvas node it is the picture of, for the two node sources.
    public var nodeId: String?

    public init(path: String, source: Source, nodeId: String? = nil) {
        self.path = path
        self.source = source
        self.nodeId = nodeId
    }
}

/// The chosen still and how its bytes are fetched (from the project's own server).
public struct CoverStillSource: Sendable {
    public var ref: CoverStillRef
    public var fetch: @Sendable () async throws -> Data

    public init(ref: CoverStillRef, fetch: @escaping @Sendable () async throws -> Data) {
        self.ref = ref
        self.fetch = fetch
    }
}

/// What the cover flow did with the still, for the agent API's answer.
public struct CoverBackgroundReport: Sendable, Equatable {
    public var ref: CoverStillRef
    /// Glimmer's layer, when the picture went in.
    public var layerId: String?
    public var opacity: Double
    /// Why it is not behind the cover (or not darkened), in English; nil when all went well.
    public var error: String?

    public var json: JSONValue {
        var o: [String: JSONValue] = [
            "status": .string(error == nil ? "added" : "failed"),
            "source": .string(ref.source.rawValue),
            "path": .string(ref.path),
            "nodeId": ref.nodeId.map(JSONValue.string) ?? .null,
            "layerId": layerId.map(JSONValue.string) ?? .null,
            "opacity": .number(opacity),
        ]
        if let error { o["error"] = .string(error) }
        return .object(o)
    }
}

public enum CoverStillChoice {
    /// The picture of a canvas node: an image node with its file. Nil for anything else.
    public static func picture(of node: CanvasNode) -> String? {
        guard node.type == .image, let url = node.url?.trimmingCharacters(in: .whitespaces), !url.isEmpty else { return nil }
        return url
    }

    /// `backgroundNodeId` (and `titleNodeId`, `parameter`): a node of the open project's canvas,
    /// with a picture. 404 `not_found` for an id that is not on it (another project's node, or
    /// none), 422 `not_a_picture` for a node without one. Asked after the schema and the open
    /// project.
    public static func requested(_ id: String, nodes: [String: CanvasNode], parameter: String = "backgroundNodeId") throws -> CoverStillRef {
        guard let node = nodes[id] else {
            throw AgentAPIError(.notFound, "No node with id \(id) on the open project's canvas (see GET /api/v1/canvas).")
        }
        guard let path = picture(of: node) else {
            throw AgentAPIError.unprocessable("not_a_picture", "The node \(id) is a \(node.type.rawValue) node, not a picture: \(parameter) must be an image node of the canvas.")
        }
        return CoverStillRef(path: path, source: .requestedNode, nodeId: id)
    }

    /// Without a node named: the selected image node (the first in reading order when several
    /// are), else the first still of `storyShots` (in story order), else `projectImage`; nil
    /// keeps the cover black.
    public static func automatic(selection: Set<String>, nodes: [String: CanvasNode], storyShots: [Shot],
                                 projectImage: String?) -> CoverStillRef? {
        let selected = selection.compactMap { nodes[$0] }.filter { picture(of: $0) != nil }
            .sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }
        if let node = selected.first, let path = picture(of: node) {
            return CoverStillRef(path: path, source: .selectedNode, nodeId: node.id)
        }
        if let path = firstStill(of: storyShots) { return CoverStillRef(path: path, source: .storyStill) }
        if let path = projectImage?.trimmingCharacters(in: .whitespaces), !path.isEmpty {
            return CoverStillRef(path: path, source: .projectImage)
        }
        return nil
    }

    /// The first shot's picture, as the canvas places the cover beside it: its shown take's
    /// file when that is a picture, else that take's thumbnail (a video's frame), else the
    /// shot's own thumbnail.
    public static func firstStill(of shots: [Shot]) -> String? {
        for shot in shots {
            if let asset = shot.selectedTake?.asset {
                let isPicture = asset.type == "image" || asset.mimeType?.hasPrefix("image/") == true
                if isPicture, asset.fileMissing != true, !asset.url.isEmpty { return asset.url }
                if let thumb = asset.thumbnailUrl, !thumb.isEmpty, asset.thumbnailMissing != true { return thumb }
            }
            if let thumb = shot.thumbnailUrl, !thumb.isEmpty { return thumb }
        }
        return nil
    }
}

extension APIClient {
    /// The still's bytes, from THIS client's own server only, through `mediaRequest` (the
    /// session's Bearer from a Flimmer server, block F; the helper's secret in local mode). A
    /// reference that resolves anywhere else (a provider's CDN) is refused before any request.
    public func downloadCoverStill(_ path: String, session: URLSession = SecretSession.media) async throws -> Data {
        guard let url = resolveMediaURL(path), isOwnServer(url) else {
            throw SiblingError.badResponse(L("siblingCover.still.notOwnServer"))
        }
        let (data, response) = try await session.data(for: mediaRequest(for: url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else { throw SiblingError.badResponse(L("siblingCover.still.download", String(status))) }
        guard !data.isEmpty else { throw SiblingError.badResponse(L("siblingCover.still.empty")) }
        return data
    }
}

/// The stopgap for Jämmer's waveform of zeros: right after a long
/// document opens, Jämmer answers its waveform before its overview is built, all zeros, and
/// Glimmer drew that as a flat line. Before Glimmer's waveform step Flimmer asks Jämmer's
/// waveform itself, as Glimmer will (`GET …/waveform?width=`), every `interval`, until a column
/// is not silent, at most `limit` (`firstOf`: never longer). Still silent then: the step is
/// skipped, with the reason, and no line is drawn.
public struct WaveformWait: Sendable {
    public var limit: Duration = .seconds(10)
    public var interval: Duration = .milliseconds(250)
    /// The limit's wait (`firstOf`'s `sleep`); tests hold it at a gate.
    public var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The pause between two asks; tests make it nothing.
    public var pause: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    public init() {}

    public enum Outcome: Sendable, Equatable {
        case sound
        /// Still silent (or unreadable: `lastError`) at the limit.
        case silent(lastError: String?)
    }

    /// Asks until the waveform has sound or the limit passes. A cancelled caller stops the asks
    /// at once (the next ask or pause), not at the limit.
    public func run(_ ask: @escaping @Sendable () async throws -> Bool) async -> Outcome {
        let stop = OSAllocatedUnfairLock(initialState: false)
        let lastError = OSAllocatedUnfairLock<String?>(initialState: nil)
        let interval = interval, pause = pause
        let answer = await withTaskCancellationHandler {
            await firstOf(limit: limit, cancelsJobAtLimit: true, sleep: sleep) { () -> Bool in
                while !Task.isCancelled, !stop.withLock({ $0 }) {
                    do {
                        if try await ask() { return true }
                    } catch {
                        if Task.isCancelled || stop.withLock({ $0 }) { return false }
                        lastError.withLock { $0 = error.localizedDescription }
                    }
                    do { try await pause(interval) } catch { return false }
                }
                return false
            }
        } onCancel: {
            stop.withLock { $0 = true }
        }
        return answer == true ? .sound : .silent(lastError: lastError.withLock { $0 })
    }
}
