import Foundation

public enum ShotStatus: String, Codable, Sendable, CaseIterable, Identifiable {
    case none
    case inProgress = "in_progress"
    case needsReview = "needs_review"
    case approved
    case done

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: L("shotStatus.none")
        case .inProgress: L("shotStatus.inProgress")
        case .needsReview: L("shotStatus.needsReview")
        case .approved: L("shotStatus.approved")
        case .done: L("shotStatus.done")
        }
    }
}

public enum ShotType: String, Codable, Sendable, CaseIterable, Identifiable {
    case wide
    case medium
    case closeUp = "close_up"
    case extremeCloseUp = "extreme_close_up"
    case overShoulder = "over_shoulder"
    case pov
    case aerial
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wide: L("shotType.wide")
        case .medium: L("shotType.medium")
        case .closeUp: L("shotType.closeUp")
        case .extremeCloseUp: L("shotType.extremeCloseUp")
        case .overShoulder: L("shotType.overShoulder")
        case .pov: L("shotType.pov")
        case .aerial: L("shotType.aerial")
        case .custom: L("shotType.custom")
        }
    }
}

public struct Take: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var shotId: String
    public var clipId: String?
    public var assetId: String
    public var version: Int
    public var isSelected: Bool
    public var notes: String?
    public var asset: Asset?
}

public struct Clip: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var shotId: String
    public var name: String?
    public var duration: Double?
    /// Seconds into the source video where this clip starts playing (slip edit).
    public var clipStartOffset: Double?
    public var sortOrder: Int
    public var takes: [Take]?

    public init(id: String, shotId: String, name: String? = nil, duration: Double? = nil,
                clipStartOffset: Double? = nil, sortOrder: Int = 0, takes: [Take]? = nil) {
        self.id = id
        self.shotId = shotId
        self.name = name
        self.duration = duration
        self.clipStartOffset = clipStartOffset
        self.sortOrder = sortOrder
        self.takes = takes
    }
}

/// Fields a clip PATCH may change. Only non-nil fields are sent.
public struct ClipPatch: Encodable, Sendable {
    public var name: String?
    public var duration: Double?
    public var clipStartOffset: Double?
    public var sortOrder: Int?

    public init(name: String? = nil, duration: Double? = nil, clipStartOffset: Double? = nil, sortOrder: Int? = nil) {
        self.name = name
        self.duration = duration
        self.clipStartOffset = clipStartOffset
        self.sortOrder = sortOrder
    }
}

/// How urgent a shot is (the server stores 0…3).
public enum ShotPriority: Int, Sendable, CaseIterable, Identifiable {
    case none = 0, low, medium, high

    public var id: Int { rawValue }

    public init(_ stored: Int?) { self = ShotPriority(rawValue: stored ?? 0) ?? .none }

    public var title: String {
        switch self {
        case .none: L("shotPriority.none")
        case .low: L("shotPriority.low")
        case .medium: L("shotPriority.medium")
        case .high: L("shotPriority.high")
        }
    }
}

public struct Shot: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var sceneId: String
    public var name: String
    public var description: String?
    public var dialogue: String?
    public var status: ShotStatus
    public var shotType: ShotType?
    public var cameraMovement: String?
    public var thumbnailUrl: String?
    public var duration: Double?
    public var sortOrder: Int
    public var assigneeId: String?
    /// The day the shot is due (stored as 12:00 UTC; see `ShotDueDate`).
    public var dueDate: Date?
    public var priority: Int?
    public var clips: [Clip]?
    public var takes: [Take]?

    public init(id: String, sceneId: String, name: String, description: String? = nil, dialogue: String? = nil,
                status: ShotStatus = .none, shotType: ShotType? = nil, cameraMovement: String? = nil,
                thumbnailUrl: String? = nil, duration: Double? = nil, sortOrder: Int = 0) {
        self.id = id
        self.sceneId = sceneId
        self.name = name
        self.description = description
        self.dialogue = dialogue
        self.status = status
        self.shotType = shotType
        self.cameraMovement = cameraMovement
        self.thumbnailUrl = thumbnailUrl
        self.duration = duration
        self.sortOrder = sortOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sceneId = try c.decode(String.self, forKey: .sceneId)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        dialogue = try c.decodeIfPresent(String.self, forKey: .dialogue)
        // Unknown statuses/types from newer servers degrade instead of failing the decode.
        status = (try? c.decodeIfPresent(ShotStatus.self, forKey: .status)) ?? ShotStatus.none
        shotType = try? c.decodeIfPresent(ShotType.self, forKey: .shotType)
        cameraMovement = try c.decodeIfPresent(String.self, forKey: .cameraMovement)
        thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        assigneeId = try c.decodeIfPresent(String.self, forKey: .assigneeId)
        dueDate = try? c.decodeIfPresent(Date.self, forKey: .dueDate)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority)
        clips = try c.decodeIfPresent([Clip].self, forKey: .clips)
        takes = try c.decodeIfPresent([Take].self, forKey: .takes)
    }

    /// The selected take's media, if any.
    /// The shot's shown take, among all its takes (`Take.shown(among:)`).
    public var selectedTake: Take? { Take.shown(among: takes ?? []) }
}

/// `GET /api/scenes/:id`: scene with its shots.
public struct SceneDetail: Decodable, Sendable {
    public var id: String
    public var shots: [Shot]
}

/// Fields a shot PATCH may change. Only non-nil fields are sent; `.clear` sends `null`.
public struct ShotPatch: Encodable, Sendable {
    public var name: String?
    public var description: String?
    public var dialogue: String?
    public var status: ShotStatus?
    public var shotType: ShotType?
    public var cameraMovement: String?
    public var duration: Double?
    public var sortOrder: Int?
    public var thumbnailUrl: String?
    public var priority: Int?
    /// A project member's user id, or `.clear` for nobody.
    public var assigneeId: PatchField<String>?
    /// A calendar day (`ShotDueDate.dayString`), or `.clear` for no due date.
    public var dueDate: PatchField<String>?

    public init(name: String? = nil, description: String? = nil, dialogue: String? = nil, status: ShotStatus? = nil,
                shotType: ShotType? = nil, cameraMovement: String? = nil, duration: Double? = nil,
                sortOrder: Int? = nil, thumbnailUrl: String? = nil, priority: Int? = nil,
                assigneeId: PatchField<String>? = nil, dueDate: PatchField<String>? = nil) {
        self.name = name
        self.description = description
        self.dialogue = dialogue
        self.status = status
        self.shotType = shotType
        self.cameraMovement = cameraMovement
        self.duration = duration
        self.sortOrder = sortOrder
        self.thumbnailUrl = thumbnailUrl
        self.priority = priority
        self.assigneeId = assigneeId
        self.dueDate = dueDate
    }

    /// The due date to send for a day picked in `calendar` (`nil` clears it).
    public static func dueDay(_ date: Date?, calendar: Calendar = .current) -> PatchField<String> {
        PatchField(date.map { ShotDueDate.dayString($0, calendar: calendar) })
    }
}

/// `POST /api/clips/:id/split`: the shot's clips after the split, with their takes.
public struct ClipSplitResult: Decodable, Sendable {
    public var shotId: String
    public var clips: [Clip]
}

public extension APIClient {
    func scene(_ id: String) async throws -> SceneDetail { try await get("/api/scenes/\(id)") }

    func createStory(projectId: String, name: String) async throws -> Story {
        struct Body: Encodable { let name: String }
        return try await post("/api/projects/\(projectId)/stories", Body(name: name))
    }

    /// Puts a scene in the trash with its shots: `restoreScene` brings it back whole
    /// (ProjectTrash.swift). A server from before the trash deletes it for good.
    func deleteScene(_ id: String) async throws { try await delete("/api/scenes/\(id)") }

    /// Puts a story in the trash (`restoreStory` brings it back). A server from before the
    /// trash deletes it for good, and refuses (400) while the story still has scenes.
    func deleteStory(_ id: String) async throws { try await delete("/api/stories/\(id)") }

    func createScene(storyId: String, name: String) async throws -> ProjectScene {
        struct Body: Encodable { let name: String }
        return try await post("/api/stories/\(storyId)/scenes", Body(name: name))
    }

    func createShot(sceneId: String, name: String, description: String? = nil, dialogue: String? = nil,
                    thumbnailUrl: String? = nil, shotType: ShotType? = nil, sortOrder: Int? = nil) async throws -> Shot {
        struct Body: Encodable {
            let name: String; let description: String?; let dialogue: String?; let thumbnailUrl: String?
            let shotType: ShotType?; let sortOrder: Int?
        }
        return try await post("/api/scenes/\(sceneId)/shots",
                              Body(name: name, description: description, dialogue: dialogue, thumbnailUrl: thumbnailUrl,
                                   shotType: shotType, sortOrder: sortOrder))
    }

    func updateShot(_ id: String, _ patch: ShotPatch) async throws -> Shot {
        try await self.patch("/api/shots/\(id)", patch)
    }

    /// Adds media as a new (auto-selected) take; the server also updates the shot thumbnail.
    /// `clipId` puts the take on that clip; without it the server uses the shot's first clip.
    func addTake(shotId: String, url: String, thumbnailUrl: String? = nil, filename: String? = nil,
                 mimeType: String? = nil, width: Int? = nil, height: Int? = nil, clipId: String? = nil) async throws -> Take {
        struct Body: Encodable {
            let url: String; let thumbnailUrl: String?; let filename: String?; let mimeType: String?
            let width: Int?; let height: Int?; let clipId: String?
        }
        return try await post("/api/shots/\(shotId)/takes",
                              Body(url: url, thumbnailUrl: thumbnailUrl, filename: filename, mimeType: mimeType,
                                   width: width, height: height, clipId: clipId))
    }

    /// Removes a take. If it was the selected one, the server selects the newest remaining take.
    func deleteTake(_ id: String) async throws {
        try await delete("/api/takes/\(id)")
    }

    // MARK: Clips

    func createClip(shotId: String, name: String? = nil, duration: Double? = nil) async throws -> Clip {
        struct Body: Encodable { let name: String?; let duration: Double? }
        return try await post("/api/shots/\(shotId)/clips", Body(name: name, duration: duration))
    }

    @discardableResult
    func updateClip(_ id: String, _ patch: ClipPatch) async throws -> Clip {
        try await self.patch("/api/clips/\(id)", patch)
    }

    /// The server refuses to delete a shot's last clip.
    func deleteClip(_ id: String) async throws {
        try await delete("/api/clips/\(id)")
    }

    /// Splits a clip `splitTime` seconds after its start; the right half keeps playing the same
    /// source from where the left half ends.
    func splitClip(_ id: String, at splitTime: Double) async throws -> ClipSplitResult {
        struct Body: Encodable { let splitTime: Double }
        return try await post("/api/clips/\(id)/split", Body(splitTime: splitTime))
    }

    func selectTake(_ id: String) async throws {
        struct Empty: Encodable {}
        let _: JSONValue = try await patch("/api/takes/\(id)/select", Empty())
    }
}

public extension Take {
    /// The take that is shown: the selected one, else the newest (the highest version, then the
    /// greatest id, so the choice never depends on the order of the rows). The server's render
    /// and exports use the same rule (`selectedTake` in `lib/timeline-export.ts`); both are
    /// tested against `Fixtures/take-choice.json`.
    static func shown(among takes: [Take]) -> Take? {
        let selected = takes.filter(\.isSelected)
        return (selected.isEmpty ? takes : selected).max { a, b in
            a.version != b.version ? a.version < b.version : a.id.unicodeScalars.lexicographicallyPrecedes(b.id.unicodeScalars)
        }
    }
}
