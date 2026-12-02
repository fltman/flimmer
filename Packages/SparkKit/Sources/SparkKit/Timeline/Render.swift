import Foundation

/// Settings for rendering the timeline to a finished video file on the server
/// (`POST /api/projects/:id/render`). The render is ffmpeg on the server: no AI provider is
/// involved and it costs nothing.
///
/// The frame rate and the frame size are not here: they are the project's (`ProjectFormat`),
/// the same for the timecode, the render and every export.
public struct RenderSettings: Sendable, Equatable {
    public enum Codec: String, Sendable, CaseIterable, Identifiable, Encodable {
        case h264, prores422, prores4444
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .h264: "H.264 (MP4)"
            case .prores422: "ProRes 422 (MOV)"
            case .prores4444: "ProRes 4444 (MOV)"
            }
        }
        public var fileExtension: String { self == .h264 ? "mp4" : "mov" }
    }

    public enum AudioCodec: String, Sendable, CaseIterable, Identifiable, Encodable {
        case aac, pcm
        public var id: String { rawValue }
        public var title: String { self == .aac ? "AAC" : L("render.audioCodec.pcm") }  // i18n:ok "AAC" is the codec's name
    }

    /// Video bitrates in Mbit/s; nil lets the encoder choose (constant quality).
    public static let bitrates: [Int?] = [nil, 5, 15, 30, 50]

    public var codec = Codec.h264
    public var videoBitrate: Int?
    /// Mix in the timeline's audio clips.
    public var includeAudio = true
    /// Keep the sound embedded in video takes (lipsync results).
    public var includeVideoAudio = true
    public var audioCodec = AudioCodec.aac

    public init() {}

    /// Rough size of the finished file in megabytes (the web's estimate).
    public func estimatedMegabytes(duration: Double, format: ProjectFormat = .standard) -> Double {
        if let videoBitrate { return Double(videoBitrate) * duration / 8 }
        let pixelRate = Double(format.size.width * format.size.height) * Double(format.rate.num) / Double(format.rate.den)
        let mbps = pixelRate * (codec == .h264 ? 0.1 : 0.8) / 1_000_000
        return mbps * duration / 8
    }
}

/// The request body of the render endpoint.
public struct RenderRequest: Encodable, Sendable, Equatable {
    public struct Track: Encodable, Sendable, Equatable {
        public var id: String
        public var timelineOffset: Double
        public var volume: Double
        public var muted: Bool
    }

    public var width: Int
    public var height: Int
    /// The rate for servers from before the exact one: frames counted per second (24 at 23.976).
    public var fps: Int
    /// The exact rate (24000/1001 for 23.976); servers that know it use it instead of `fps`.
    public var fpsNum: Int
    public var fpsDen: Int
    public var codec: RenderSettings.Codec
    public var videoBitrate: Int?
    public var includeAudio: Bool
    public var videoAudioMuted: Bool
    public var audioCodec: RenderSettings.AudioCodec
    public var audioBitrate: Int?
    public var sceneIds: [String]?
    public var audioTracks: [Track]

    /// `tracks` are the timeline's audio clips; `muted` the ones left out of the film (the
    /// clips of muted tracks: the server applies track mute and volume itself, and solo and
    /// a clip's own mute are preview-only, so they are not sent).
    /// `otherTrackIds` are the project's other audio clips (other stories, or linked to shots
    /// that are not on this timeline): the server mixes every clip of the project that the
    /// request does not mute, so they are sent as muted to keep them out of this film.
    /// `format` is the project's: the request states it, so the film is in the format the
    /// timeline shows whatever the server would default to.
    public init(settings: RenderSettings, format: ProjectFormat = .standard, sceneIds: [String], tracks: [AudioTrack],
                muted: Set<String> = [], otherTrackIds: [String] = []) {
        width = format.size.width
        height = format.size.height
        fps = format.rate.timebase
        fpsNum = format.rate.num
        fpsDen = format.rate.den
        codec = settings.codec
        videoBitrate = settings.videoBitrate
        includeAudio = settings.includeAudio
        videoAudioMuted = !settings.includeVideoAudio
        audioCodec = settings.audioCodec
        audioBitrate = settings.audioCodec == .pcm ? nil : 192
        self.sceneIds = sceneIds.isEmpty ? nil : sceneIds
        audioTracks = tracks.map {
            Track(id: $0.id, timelineOffset: max(0, $0.timelineOffset), volume: min(max($0.volume ?? 1, 0), 1),
                  muted: muted.contains($0.id))
        }
        let onTimeline = Set(tracks.map(\.id))
        var seen = Set<String>()
        for id in otherTrackIds where !onTimeline.contains(id) && seen.insert(id).inserted {
            audioTracks.append(Track(id: id, timelineOffset: 0, volume: 1, muted: true))
        }
    }
}

/// The server's immediate answer: the render runs in the background and reports over the
/// event socket.
public struct RenderStarted: Decodable, Sendable {
    public var status: String?
    public var message: String?
    /// Shots left out because they have no take (or its file is missing on the server).
    public var skippedShots: [String]?
    /// Media files left out because they are not the user's files on the server (`SkippedMedia`).
    public var skippedMedia: Int?
}

/// `render:progress|complete|error` on the workspace event socket.
public enum RenderEvent: Sendable, Equatable {
    /// 0…100.
    case progress(projectId: String, percent: Double)
    case complete(projectId: String, url: String, filename: String?)
    case failed(projectId: String, error: String)

    public var projectId: String {
        switch self {
        case .progress(let id, _), .complete(let id, _, _), .failed(let id, _): id
        }
    }

    static func decode(type: String, data: Data) -> RenderEvent? {
        struct Payload: Decodable {
            let projectId: String; let progress: Double?; let url: String?; let filename: String?; let error: String?; let code: String?
        }
        struct Frame: Decodable { let payload: Payload }
        guard let p = (try? JSONDecoder().decode(Frame.self, from: data))?.payload else { return nil }
        switch type {
        case "render:progress": return .progress(projectId: p.projectId, percent: p.progress ?? 0)
        case "render:complete": return p.url.map { .complete(projectId: p.projectId, url: $0, filename: p.filename) }
        case "render:error": return .failed(projectId: p.projectId, error: RenderFailureText.message(code: p.code, serverSentence: p.error))
        default: return nil
        }
    }
}

/// What the export sheet says when a render failed. The server sends a code and an English
/// sentence a user can act on (`render:error`: `{ code, error }`; ffmpeg's own text stays in the
/// server's log). The app has its own words for each code it knows; a code it does not know
/// (a newer server) shows the server's sentence; an older server sends no code and its text is
/// shown as it always was.
public enum RenderFailureText {
    public static var generic: String { L("render.failed.generic") }

    public static func message(code: String?, serverSentence: String?) -> String {
        let sentence = serverSentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch code {
        case "source_unreadable":
            return L("render.failed.unreadableFile")
        case "disk_full":
            return L("render.failed.diskFull")
        case "format_refused":
            // The server's sentence begins with the file's name in quotes when it knows which file.
            let name = sentence.hasPrefix("\"") ? sentence.dropFirst().split(separator: "\"", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) : nil
            return name.flatMap { $0.isEmpty ? nil : L("render.failed.format.named", $0) } ?? L("render.failed.format.unnamed")
        // `needs_ffmpeg` since 2026-11-20, with `ffmpeg_missing` (the code before it) as its alias.
        case "needs_ffmpeg", "ffmpeg_missing":
            return L("render.failed.ffmpegMissing")
        case "unknown":
            return L("render.failed.seeLog")
        default:
            return sentence.isEmpty ? generic : sentence
        }
    }
}

/// Where a render is, as shown in the export sheet.
public enum RenderState: Sendable, Equatable {
    case idle
    case rendering(percent: Double, skipped: [String])
    case finished(url: String, filename: String?, skipped: [String])
    case failed(String)

    public var isRendering: Bool { if case .rendering = self { true } else { false } }

    /// The state after `event` for the render of `projectId` (events for other projects, or
    /// arriving when nothing is rendering, change nothing).
    public func applying(_ event: RenderEvent, projectId: String) -> RenderState {
        guard event.projectId == projectId, case .rendering(let current, let skipped) = self else { return self }
        switch event {
        case .progress(_, let percent): return .rendering(percent: max(current, min(percent, 100)), skipped: skipped)
        case .complete(_, let url, let filename): return .finished(url: url, filename: filename, skipped: skipped)
        case .failed(_, let error): return .failed(error)
        }
    }
}

public extension APIClient {
    /// Starts a render. Progress and the finished file arrive as `RenderEvent`s.
    func renderTimeline(projectId: String, _ request: RenderRequest) async throws -> RenderStarted {
        try await postEnvelope("/api/projects/\(projectId)/render", request)
    }
}
