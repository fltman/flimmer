import Foundation

// MARK: - Models (`animatic.ts`, all free)

public struct Animatic: Decodable, Sendable, Identifiable, Hashable {
    /// One shot in the slideshow. Also the PATCH body element.
    public struct Entry: Codable, Sendable, Hashable {
        public var shotId: String
        public var thumbnailUrl: String?
        /// Seconds, > 0.
        public var duration: Double
        public var transition: String?

        public init(shotId: String, thumbnailUrl: String? = nil, duration: Double = Animatic.defaultShotDuration,
                    transition: String? = nil) {
            self.shotId = shotId
            self.thumbnailUrl = thumbnailUrl
            self.duration = duration
            self.transition = transition
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            shotId = try c.decode(String.self, forKey: .shotId)
            thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl)
            duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? Animatic.defaultShotDuration
            transition = try c.decodeIfPresent(String.self, forKey: .transition)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(shotId, forKey: .shotId)
            // The server's zod schema takes `string | undefined`, not null.
            if let thumbnailUrl, !thumbnailUrl.isEmpty { try c.encode(thumbnailUrl, forKey: .thumbnailUrl) }
            try c.encode(duration > 0 ? duration : Animatic.defaultShotDuration, forKey: .duration)
            if let transition, !transition.isEmpty { try c.encode(transition, forKey: .transition) }
        }

        private enum CodingKeys: String, CodingKey { case shotId, thumbnailUrl, duration, transition }
    }

    public static let defaultShotDuration = 3.0

    /// A change of the linked radio play in `updateAnimatic`.
    public enum RadioPlayChange: Sendable, Equatable {
        case link(String)
        case unlink

        /// `.link(id)`, or `.unlink` for nil/empty.
        public static func to(_ id: String?) -> RadioPlayChange {
            if let id, !id.isEmpty { .link(id) } else { .unlink }
        }
    }

    public var id: String
    public var projectId: String
    public var name: String
    public var sceneIds: [String]
    public var fps: Int
    public var status: AudioToolStatus
    public var timeline: [Entry]
    public var radioPlayId: String?
    public var createdById: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        sceneIds = try c.decodeIfPresent([String].self, forKey: .sceneIds) ?? []
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 24
        status = try c.decodeIfPresent(AudioToolStatus.self, forKey: .status) ?? .draft
        timeline = try c.decodeIfPresent([Entry].self, forKey: .timeline) ?? []
        radioPlayId = try c.decodeIfPresent(String.self, forKey: .radioPlayId)
        createdById = try c.decodeIfPresent(String.self, forKey: .createdById)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, projectId, name, sceneIds, fps, status, timeline, radioPlayId, createdById, createdAt, updatedAt
    }

    public var duration: Double { timeline.reduce(0) { $0 + max(0, $1.duration) } }
}

/// Start/end times of an animatic's shots (seconds).
public struct AnimaticSchedule: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public var index: Int
        public var entry: Animatic.Entry
        public var start: Double
        public var end: Double { start + entry.duration }
    }

    public let items: [Item]
    public var duration: Double { items.last?.end ?? 0 }

    public init(_ timeline: [Animatic.Entry]) {
        var t = 0.0
        var list: [Item] = []
        for (i, entry) in timeline.enumerated() {
            var e = entry
            if !(e.duration > 0) { e.duration = Animatic.defaultShotDuration }
            list.append(Item(index: i, entry: e, start: t))
            t += e.duration
        }
        items = list
    }

    /// The shot showing at `time`; the last shot holds after the end.
    public func item(at time: Double) -> Item? {
        if let hit = items.first(where: { time >= $0.start && time < $0.end }) { return hit }
        return time >= duration ? items.last : items.first
    }

    /// Frame number at `time` for a given fps (for a timecode display).
    public static func frame(at time: Double, fps: Int) -> Int { Int((max(0, time) * Double(max(1, fps))).rounded(.down)) }

    // MARK: Dissolves

    /// Longest cross-fade (seconds). A dissolve never takes more than half of its shot.
    public static let maxDissolve = 0.5

    /// Length of the cross-fade at the start of `item` (seconds): 0 for a cut and for the
    /// first shot (nothing to fade from), otherwise `min(0.5, duration / 2)`. The fade lies
    /// inside the incoming shot, so it never changes the total length.
    public func fadeIn(of item: Item) -> Double {
        guard item.index > 0, item.entry.dissolves else { return 0 }
        return max(0, min(Self.maxDissolve, item.entry.duration / 2))
    }

    /// Opacity of the incoming image `elapsed` seconds into a fade of length `fade`
    /// (0 at the cut point, 1 once the fade is over; 1 when there is no fade).
    public static func dissolveOpacity(elapsed: Double, fade: Double) -> Double {
        guard fade > 0 else { return 1 }
        return min(1, max(0, elapsed / fade))
    }

    /// What to show at `time`: the current shot, drawn at `opacity` over `outgoing` while a
    /// dissolve runs (`outgoing` is nil, and `opacity` 1, outside dissolves).
    public struct Blend: Sendable, Equatable {
        public var incoming: Item
        public var outgoing: Item?
        public var opacity: Double
    }

    public func blend(at time: Double) -> Blend? {
        guard let item = item(at: time) else { return nil }
        let opacity = Self.dissolveOpacity(elapsed: time - item.start, fade: fadeIn(of: item))
        guard opacity < 1, items.indices.contains(item.index - 1) else { return Blend(incoming: item, outgoing: nil, opacity: 1) }
        return Blend(incoming: item, outgoing: items[item.index - 1], opacity: opacity)
    }

    /// One image to write to a video track, shown from `frame` until the next one.
    public struct VideoFrame: Sendable, Equatable {
        public var frame: Int
        /// Index of the incoming shot.
        public var shot: Int
        /// Index of the outgoing shot while a dissolve runs (drawn under `shot` at `opacity`).
        public var previous: Int?
        public var opacity: Double

        public init(frame: Int, shot: Int, previous: Int? = nil, opacity: Double = 1) {
            self.frame = frame
            self.shot = shot
            self.previous = previous
            self.opacity = opacity
        }
    }

    /// The images a video export writes at `fps`: one per shot (held until the next
    /// presentation time) plus one per frame during dissolves, and the last image again on the
    /// final frame so it is held to the end. Shot lengths are rounded to whole frames (at least
    /// one) and dissolves never add frames, so `totalFrames / fps` is the movie length.
    public func videoFrames(fps: Int) -> (frames: [VideoFrame], totalFrames: Int) {
        let rate = Double(max(1, fps))
        var out: [VideoFrame] = []
        var start = 0
        for item in items {
            let length = max(1, Int((item.entry.duration * rate).rounded()))
            let fade = fadeIn(of: item)
            // Frames k with k / fps < fade are blended (frame 0 is still all outgoing, as in the player).
            let fadeFrames = fade > 0 ? min(length, Int((fade * rate - 1e-9).rounded(.up))) : 0
            for k in 0..<fadeFrames {
                out.append(VideoFrame(frame: start + k, shot: item.index, previous: item.index - 1,
                                      opacity: Self.dissolveOpacity(elapsed: Double(k), fade: fade * rate)))   // in frames
            }
            if fadeFrames < length { out.append(VideoFrame(frame: start + fadeFrames, shot: item.index)) }
            start += length
        }
        if var last = out.last, last.frame < start - 1 {
            last.frame = start - 1
            out.append(last)
        }
        return (out, start)
    }
}

public extension Animatic.Entry {
    /// A fresh entry for a shot: its selected take (or thumbnail) as the image, its duration
    /// or the 3 s default.
    init(shot: Shot) {
        var image = shot.thumbnailUrl
        if let take = shot.selectedTake?.asset {
            if let thumb = take.thumbnailUrl, !thumb.isEmpty { image = thumb }
            else if !Self.isVideoURL(take.url) { image = take.url }
        }
        self.init(shotId: shot.id, thumbnailUrl: image,
                  duration: (shot.duration ?? 0) > 0 ? shot.duration! : Animatic.defaultShotDuration)
    }

    /// The same entry with the shot's current image (keeps duration and transition).
    func refreshed(from shot: Shot) -> Animatic.Entry {
        var e = self
        if let url = Animatic.Entry(shot: shot).thumbnailUrl { e.thumbnailUrl = url }
        return e
    }

    /// Whether the cut into this shot is a cross-fade. Any named transition other than
    /// "cut"/"none" counts (the editor writes "dissolve"; other clients may write e.g. "fade").
    var dissolves: Bool {
        guard let t = transition?.trimmingCharacters(in: .whitespaces).lowercased(), !t.isEmpty else { return false }
        return t != "cut" && t != "none"
    }

    static func isVideoURL(_ url: String) -> Bool {
        let ext = (url.split(separator: "?").first.map(String.init) ?? url).split(separator: ".").last?.lowercased() ?? ""
        return APIClient.filmExtensions.contains(ext) || ext == "m4v"
    }
}

// MARK: - API

public extension APIClient {
    func animatics(projectId: String) async throws -> [Animatic] {
        try await get("/api/projects/\(projectId)/animatics")
    }

    /// The timeline is built from the scenes' shots in scene order. `radioPlayId` must be a
    /// radio play in the same project (it can be changed later with `updateAnimatic`).
    func createAnimatic(projectId: String, name: String, sceneIds: [String], radioPlayId: String? = nil) async throws -> Animatic {
        struct Body: Encodable { let name: String; let sceneIds: [String]; let radioPlayId: String? }
        return try await post("/api/projects/\(projectId)/animatic", Body(name: name, sceneIds: sceneIds, radioPlayId: radioPlayId))
    }

    func animatic(_ id: String) async throws -> Animatic {
        try await get("/api/animatics/\(id)")
    }

    /// `timeline` replaces the whole list. `radioPlay` relinks the soundtrack: `.link(id)` (a
    /// radio play in the same project; another project's gives 403/404) or `.unlink` (sent as
    /// an explicit JSON `null`). `nil` leaves the link as it is.
    func updateAnimatic(_ id: String, name: String? = nil, timeline: [Animatic.Entry]? = nil, fps: Int? = nil,
                        radioPlay: Animatic.RadioPlayChange? = nil) async throws -> Animatic {
        struct Body: Encodable {
            let name: String?
            let timeline: [Animatic.Entry]?
            let fps: Int?
            let radioPlay: Animatic.RadioPlayChange?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encodeIfPresent(name, forKey: .name)
                try c.encodeIfPresent(timeline, forKey: .timeline)
                try c.encodeIfPresent(fps, forKey: .fps)
                switch radioPlay {
                case .link(let rp)?: try c.encode(rp, forKey: .radioPlayId)
                case .unlink?: try c.encodeNil(forKey: .radioPlayId)   // explicit null unlinks
                case nil: break
                }
            }
            enum CodingKeys: String, CodingKey { case name, timeline, fps, radioPlayId }
        }
        return try await patch("/api/animatics/\(id)", Body(name: name, timeline: timeline, fps: fps.map { min(120, max(1, $0)) },
                                                            radioPlay: radioPlay))
    }

    func deleteAnimatic(_ id: String) async throws {
        try await delete("/api/animatics/\(id)")
    }

    /// Free. Renders nothing: the server only sets `status: completed`.
    func markAnimaticCompleted(_ id: String) async throws -> Animatic {
        try await post("/api/animatics/\(id)/generate")
    }
}
