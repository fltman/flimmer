import Foundation

/// Where a generated clip should land on the project's audio track.
public enum AudioPlacement: Sendable, Equatable {
    /// Absolute position on the story timeline (seconds).
    case offset(Double)
    /// Follows a shot: starts `offset` seconds after the shot starts.
    case linked(shotId: String, offset: Double)
}

public enum AudioPlacementError: Error, LocalizedError, Equatable {
    case badURL(String)
    case download(String)

    public var errorDescription: String? {
        switch self {
        case .badURL(let url): L("error.audio.badURL", url)
        case .download(let detail): L("error.audio.download", detail)
        }
    }
}

public extension APIClient {
    /// Links an audio track to a shot (or unlinks it with `nil`).
    func linkAudio(_ id: String, projectId: String, to shotId: String?, clipRelativeOffset: Double = 0) async throws {
        struct Body: Encodable {
            let linkedShotId: String?
            let clipRelativeOffset: Double
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(linkedShotId, forKey: .linkedShotId)   // explicit null unlinks
                try c.encode(clipRelativeOffset, forKey: .clipRelativeOffset)
            }
            enum CodingKeys: String, CodingKey { case linkedShotId, clipRelativeOffset }
        }
        let _: JSONValue = try await patch("/api/projects/\(projectId)/audio/\(id)",
                                           Body(linkedShotId: shotId, clipRelativeOffset: max(0, clipRelativeOffset)))
    }

    /// Copies a generated clip (e.g. `/uploads/voiceover/<id>.mp3`, public) onto the project's
    /// audio track: downloads it, uploads it via `audio/upload` (the server converts to WAV and
    /// measures the real duration) and places it. Free. A clip made with a cloned voice is marked
    /// as such (`clonedVoice`, rule 9) on a server that has the mark (`ServerInfo.clonedVoice`).
    func placeAudioOnTimeline(sourceURL: String, fileName: String, projectId: String, sceneId: String?,
                              placement: AudioPlacement, clonedVoice: ClonedVoiceMark? = nil,
                              downloader: URLSession = SecretSession.media) async throws -> AudioTrack {
        guard let remote = resolveMediaURL(sourceURL) else { throw AudioPlacementError.badURL(sourceURL) }
        let data: Data
        do {
            let (body, response) = try await downloader.data(from: remote)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard (200..<300).contains(status) else { throw AudioPlacementError.download("HTTP \(status)") }
            data = body
        } catch let e as AudioPlacementError { throw e } catch {
            throw AudioPlacementError.download(error.localizedDescription)
        }
        let ext = remote.pathExtension.isEmpty ? "mp3" : remote.pathExtension.lowercased()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spark-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let local = dir.appendingPathComponent("\(Self.safeFileName(fileName)).\(ext)")
        try data.write(to: local)

        var track = try await uploadAudio(local, projectId: projectId, sceneId: sceneId)
        if let clonedVoice, track.clonedVoice == nil, await supportsClonedVoice() {
            try await updateAudio(track.id, projectId: projectId, AudioPatch(clonedVoice: clonedVoice))
            track.clonedVoice = clonedVoice
        }
        switch placement {
        case .offset(let t):
            if t > 0 {
                try await moveAudio(track.id, projectId: projectId, timelineOffset: t)
                track.timelineOffset = t
            }
        case .linked(let shotId, let offset):
            try await linkAudio(track.id, projectId: projectId, to: shotId, clipRelativeOffset: offset)
            track.linkedShotId = shotId
            track.clipRelativeOffset = max(0, offset)
        }
        return track
    }

    /// A file name without path separators or characters the multipart header can't carry.
    static func safeFileName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:\"\r\n\t").union(.controlCharacters)
        let cleaned = name.unicodeScalars.map { banned.contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespaces)
        let short = String(cleaned.prefix(80))
        return short.isEmpty ? L("audioPlacement.defaultFileName") : short
    }
}
