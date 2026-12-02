import Foundation

// MARK: - Story Clock (`/screenplay/analyze-clock`, `/screenplay/clock-assignments`)

/// The eight Story Clock beats (Seth Worley): position 0–7, clockwise from 12:00.
public enum StoryClock {
    public struct Beat: Sendable, Hashable, Identifiable {
        public var position: Int
        public var time: String
        public var title: String
        public var id: Int { position }
    }

    /// In the app's language (computed, so it follows the language).
    public static var beats: [Beat] { [
        Beat(position: 0, time: "12:00", title: L("storyClock.beat.opening")),
        Beat(position: 1, time: "1:30", title: L("storyClock.beat.inciting")),
        Beat(position: 2, time: "3:00", title: L("storyClock.beat.lockIn")),
        Beat(position: 3, time: "4:30", title: L("storyClock.beat.firstCulmination")),
        Beat(position: 4, time: "6:00", title: L("storyClock.beat.midpoint")),
        Beat(position: 5, time: "7:30", title: L("storyClock.beat.mainCulmination")),
        Beat(position: 6, time: "9:00", title: L("storyClock.beat.bottom")),
        Beat(position: 7, time: "10:30", title: L("storyClock.beat.climax")),
    ] }

    /// The act a beat belongs to (two beats per act), as the web clock assigns it.
    public static func act(forPosition position: Int) -> Int { min(max(position, 0), 7) / 2 + 1 }

    /// The mirrored beat (0↔4, 1↔5, 2↔6, 3↔7).
    public static func mirror(of position: Int) -> Int { (position + 4) % 8 }
}

/// Story Clock analysis as the LLM returned it. `raw` keeps the original JSON so manual
/// assignments can be written back into it (`storyClockData`) without losing fields.
public struct StoryClockAnalysis: LooseDecodable, Hashable {
    public struct Beat: Sendable, Hashable {
        public var position: Int?
        public var label, description, sceneName: String
        public var sceneIndex: Int?
        /// Set by manual assignment (web and native), not by the model.
        public var sceneId: String?
        public var act: Int?
    }
    public struct SymmetryPair: Sendable, Hashable { public var posA, posB: Int?; public var relationship: String }
    public struct Balance: Sendable, Hashable { public var act1, act2, act3, act4: Double? }

    public var beats: [Beat]
    public var balance: Balance
    public var symmetryPairs: [SymmetryPair]
    public var suggestions: [String]
    public var raw: JSONValue

    public init(loose json: JSONValue) {
        let j = Loose(json)
        raw = json
        beats = j["beats"].array.map {
            Beat(position: $0["position"].int, label: $0["label"].text, description: $0["description"].text,
                 sceneName: $0["sceneName"].text, sceneIndex: $0["sceneIndex"].int, sceneId: $0["sceneId"].string,
                 act: $0["act"].int)
        }
        let b = j["balance"]
        balance = Balance(act1: b["act1"].double, act2: b["act2"].double, act3: b["act3"].double, act4: b["act4"].double)
        symmetryPairs = j["symmetryPairs"].array.map {
            SymmetryPair(posA: $0["posA"].int, posB: $0["posB"].int, relationship: $0["relationship"].text)
        }
        suggestions = j["suggestions"].strings
    }

    public var isEmpty: Bool { beats.isEmpty && symmetryPairs.isEmpty && suggestions.isEmpty }

    /// The beat at a clock position (first match).
    public func beat(at position: Int) -> Beat? { beats.first { $0.position == position } }

    /// `raw` with the beat at `position` pointed at a scene (or cleared with `nil`), like the
    /// web clock's drag-assign. Other beats pointing at the same scene are cleared (a scene
    /// holds one beat); beats missing from the analysis are added. Unknown fields are kept.
    public func assigning(sceneId: String?, sceneName: String?, sceneIndex: Int?, toPosition position: Int) -> JSONValue {
        var root: [String: JSONValue] = if case .object(let o) = raw { o } else { [:] }
        var beats: [JSONValue] = if case .array(let a)? = root["beats"] { a } else { [] }
        func point(_ beat: inout [String: JSONValue], id: String?, name: String?, index: Int?) {
            beat["sceneId"] = id.map(JSONValue.string) ?? .null
            beat["sceneName"] = .string(name ?? "")
            beat["sceneIndex"] = index.map { .number(Double($0)) } ?? .null
        }
        var found = false
        for i in beats.indices {
            guard case .object(var beat) = beats[i] else { continue }
            let b = Loose(beats[i])
            if b["position"].int == position, !found {
                point(&beat, id: sceneId, name: sceneName, index: sceneIndex)
                found = true
            } else if sceneId != nil, b["sceneId"].string == sceneId || (sceneIndex != nil && b["sceneIndex"].int == sceneIndex) {
                point(&beat, id: nil, name: nil, index: nil)
            } else {
                continue
            }
            beats[i] = .object(beat)
        }
        if !found {
            let label = StoryClock.beats.first { $0.position == position }?.title ?? ""
            var beat: [String: JSONValue] = ["position": .number(Double(position)), "label": .string(label), "description": "",
                                             "act": .number(Double(StoryClock.act(forPosition: position)))]
            point(&beat, id: sceneId, name: sceneName, index: sceneIndex)
            beats.append(.object(beat))
        }
        root["beats"] = .array(beats)
        return .object(root)
    }
}

/// `POST …/analyze-clock` response: the analysis plus the story it was saved to (`nil`:
/// the target was ambiguous and nothing was saved).
public struct StoryClockResult: Decodable, Sendable, Hashable {
    public var analysis: StoryClockAnalysis
    public var storyId: String?

    enum CodingKeys: String, CodingKey { case data, storyId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        analysis = StoryClockAnalysis(loose: (try? c.decodeIfPresent(JSONValue.self, forKey: .data)) ?? .null)
        storyId = try? c.decodeIfPresent(String.self, forKey: .storyId)
    }
}

/// A story's saved clock (`stories.storyClockData`) and its scenes' act/beat assignments,
/// read from the free `GET /api/projects/:id`.
public struct StoryClockState: Decodable, Sendable, Hashable, Identifiable {
    public struct Scene: Decodable, Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var sortOrder: Int
        public var actNumber: Int?
        public var clockPosition: Int?
        /// ISO timestamp, the server's tie-breaker after sortOrder.
        var createdAt: String = ""

        enum CodingKeys: String, CodingKey { case id, name, sortOrder, actNumber, clockPosition, createdAt }

        public init(id: String, name: String, sortOrder: Int = 0, actNumber: Int? = nil, clockPosition: Int? = nil) {
            self.id = id
            self.name = name
            self.sortOrder = sortOrder
            self.actNumber = actNumber
            self.clockPosition = clockPosition
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            sortOrder = (try? c.decode(Int.self, forKey: .sortOrder)) ?? 0
            actNumber = try? c.decodeIfPresent(Int.self, forKey: .actNumber)
            clockPosition = try? c.decodeIfPresent(Int.self, forKey: .clockPosition)
            createdAt = (try? c.decode(String.self, forKey: .createdAt)) ?? ""
        }
    }

    public var id: String
    public var name: String
    public var sortOrder: Int
    /// `nil` when the story has never been analysed (or the data isn't an object).
    public var clock: StoryClockAnalysis?
    /// In the server's order (sortOrder, then creation), which is what `sceneIndex` refers to.
    public var scenes: [Scene]

    enum CodingKeys: String, CodingKey { case id, name, sortOrder, storyClockData, scenes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        sortOrder = (try? c.decode(Int.self, forKey: .sortOrder)) ?? 0
        if case .object(let o)? = try? c.decodeIfPresent(JSONValue.self, forKey: .storyClockData), !o.isEmpty {
            clock = StoryClockAnalysis(loose: .object(o))
        }
        scenes = ((try? c.decodeIfPresent([Scene].self, forKey: .scenes)) ?? [])
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// The scene assigned to a beat: the scene row's `clockPosition`, else the analysis'
    /// `sceneId`/`sceneIndex`.
    public func scene(at position: Int) -> Scene? {
        if let s = scenes.first(where: { $0.clockPosition == position }) { return s }
        guard let beat = clock?.beat(at: position) else { return nil }
        if let id = beat.sceneId, let s = scenes.first(where: { $0.id == id }) { return s }
        if let i = beat.sceneIndex, scenes.indices.contains(i) { return scenes[i] }
        return nil
    }

    /// What to send to put `sceneId` on the beat at `position` (`nil` clears the beat): the
    /// scene-row assignments and, when the story has a clock, its updated data.
    public func assignment(sceneId: String?, toPosition position: Int) -> (assignments: [StoryClockAssignment], storyClockData: JSONValue?) {
        let index = sceneId.flatMap { id in scenes.firstIndex { $0.id == id } }
        let data = clock?.assigning(sceneId: sceneId, sceneName: index.map { scenes[$0].name }, sceneIndex: index, toPosition: position)
        return (StoryClockAssignment.assign(sceneId: sceneId, toPosition: position, in: self), data)
    }
}

/// One scene's manual act/beat. `nil` clears it (sent as JSON `null`, which the server requires).
public struct StoryClockAssignment: Encodable, Sendable, Hashable {
    public var sceneId: String
    public var actNumber: Int?
    public var clockPosition: Int?

    public init(sceneId: String, actNumber: Int?, clockPosition: Int?) {
        self.sceneId = sceneId
        self.actNumber = actNumber
        self.clockPosition = clockPosition
    }

    enum CodingKeys: String, CodingKey { case sceneId, actNumber, clockPosition }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sceneId, forKey: .sceneId)
        try c.encode(actNumber, forKey: .actNumber)
        try c.encode(clockPosition, forKey: .clockPosition)
    }

    /// Assigning `sceneId` to `position`: the scene gets the beat (and its act); any other
    /// scene holding that beat is cleared. `sceneId == nil` only clears.
    public static func assign(sceneId: String?, toPosition position: Int, in state: StoryClockState) -> [StoryClockAssignment] {
        var out = state.scenes.filter { $0.clockPosition == position && $0.id != sceneId }
            .map { StoryClockAssignment(sceneId: $0.id, actNumber: nil, clockPosition: nil) }
        if let sceneId {
            out.append(StoryClockAssignment(sceneId: sceneId, actNumber: StoryClock.act(forPosition: position), clockPosition: position))
        }
        return out
    }
}

public extension APIClient {
    /// **Paid** (one LLM call). Saves to `storyId`, else the script's story, else the
    /// project's only story; `result.storyId` is where it was saved (`nil`: not saved).
    func analyzeStoryClock(projectId: String, content: String, storyId: String?, scriptId: String?) async throws -> StoryClockResult {
        struct Body: Encodable { let content: String; let storyId: String?; let scriptId: String? }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ScreenplayAnalysisError.empty }
        guard content.count <= ScreenplayAnalysisLimits.content else { throw ScreenplayAnalysisError.tooLong(limit: ScreenplayAnalysisLimits.content) }
        return try await postEnvelope("/api/projects/\(projectId)/screenplay/analyze-clock",
                                      Body(content: content, storyId: storyId, scriptId: scriptId))
    }

    /// Free. Saved clocks and assignments of every story in the project.
    func storyClocks(projectId: String) async throws -> [StoryClockState] {
        struct Detail: Decodable { let stories: [StoryClockState] }
        let d: Detail = try await get("/api/projects/\(projectId)")
        return d.stories.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    /// Free (DB only). Manual act/beat assignments, optionally with updated clock data.
    @discardableResult
    func saveClockAssignments(projectId: String, storyId: String, assignments: [StoryClockAssignment],
                              storyClockData: JSONValue? = nil) async throws -> Int {
        struct Body: Encodable { let storyId: String; let assignments: [StoryClockAssignment]; let storyClockData: JSONValue? }
        struct R: Decodable { let updated: Int }
        let r: R = try await patch("/api/projects/\(projectId)/screenplay/clock-assignments",
                                   Body(storyId: storyId, assignments: assignments, storyClockData: storyClockData))
        return r.updated
    }
}
