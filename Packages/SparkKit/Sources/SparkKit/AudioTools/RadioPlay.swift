import Foundation

/// Status shared by radio plays and animatics (`radio_play_status` / `animatic_status`).
public enum AudioToolStatus: String, Codable, Sendable, CaseIterable {
    case draft, generating, completed, failed

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AudioToolStatus(rawValue: raw) ?? .draft
    }

    public var title: String {
        switch self {
        case .draft: L("radioPlay.status.draft")
        case .generating: L("radioPlay.status.generating")
        case .completed: L("radioPlay.status.completed")
        case .failed: L("radioPlay.status.failed")
        }
    }
}

// MARK: - Models (`radio-play.ts`)

public struct RadioPlay: Decodable, Sendable, Identifiable, Hashable {
    public struct Segment: Codable, Sendable, Hashable {
        public var characterName: String
        public var line: String
        /// `/uploads/voiceover/<uuid>.mp3` once generated.
        public var audioUrl: String?
        /// Server estimate in seconds (bytes / 16000).
        public var duration: Double?
        /// The voice the sound was made with, whether it is one of the user's own cloned voices,
        /// its name and the voice model (the server's `voiceId`, `voiceCloned`, `voiceName`,
        /// `voiceModel`; nil on a line made before them).
        public var voiceId: String?
        public var voiceCloned: Bool?
        public var voiceName: String?
        public var voiceModel: String?
        /// What the sound was made from besides the voice and the model (the server's `audioLine`
        /// and `voiceSettings`): a line whose text has changed since is made again.
        /// Nil on a line made before.
        public var audioLine: String?
        public var voiceSettings: VoiceSettingsUsed?

        public struct VoiceSettingsUsed: Codable, Sendable, Hashable {
            public var stability: Double
            public var similarity: Double
        }

        public init(characterName: String, line: String, audioUrl: String? = nil, duration: Double? = nil) {
            self.characterName = characterName
            self.line = line
            self.audioUrl = audioUrl
            self.duration = duration
        }

        public var hasAudio: Bool { !(audioUrl ?? "").isEmpty }

        /// The mark the line's clip gets on the timeline (rule 9), or nil: the server's word, else
        /// (a line from before it) the voice list's for the voice it was made with.
        public func clonedVoice(voices: [Voice]) -> ClonedVoiceMark? {
            let listed = voices.first { $0.voiceId == voiceId }
            guard voiceCloned ?? listed?.cloned ?? false else { return nil }
            return ClonedVoiceMark(voiceName: voiceName ?? listed?.name ?? voiceId ?? characterName, model: voiceModel)
        }
    }

    public var id: String
    public var projectId: String
    public var name: String
    public var sceneIds: [String]
    /// Character name → ElevenLabs voice id.
    public var voiceAssignments: [String: String]
    public var status: AudioToolStatus
    public var segments: [Segment]
    public var createdById: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        sceneIds = try c.decodeIfPresent([String].self, forKey: .sceneIds) ?? []
        voiceAssignments = try c.decodeIfPresent([String: String].self, forKey: .voiceAssignments) ?? [:]
        status = try c.decodeIfPresent(AudioToolStatus.self, forKey: .status) ?? .draft
        segments = try c.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        createdById = try c.decodeIfPresent(String.self, forKey: .createdById)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, projectId, name, sceneIds, voiceAssignments, status, segments, createdById, createdAt, updatedAt
    }

    /// Distinct character names in order of first appearance.
    public var characters: [String] {
        var seen = Set<String>()
        return segments.map(\.characterName).filter { seen.insert($0).inserted }
    }

    /// Characters of every line: what a run of the whole play would send (`force`).
    public var billableCharacters: Int { segments.reduce(0) { $0 + $1.line.count } }

    /// Whether line `index` has sound that the server would keep now (mirrors the server's
    /// `lineIsCurrent`, lib/radio-play.ts). A line saved with what it was made from
    /// (`audioLine`) is kept while its text and its voice are the same and, when `model` is
    /// given, the voice model too; a line from before, while its voice is the same. (The server
    /// also compares the voice settings; they are its own, the same for every line, and not
    /// known here.)
    public func isCurrent(_ index: Int, model: String? = nil) -> Bool {
        guard segments.indices.contains(index) else { return false }
        let seg = segments[index]
        guard seg.hasAudio else { return false }
        let voice = voiceId(for: seg.characterName)
        guard let made = seg.audioLine else { return seg.voiceId == nil || seg.voiceId == voice }
        guard made == seg.line, seg.voiceId == voice else { return false }
        if let model, seg.voiceModel != model { return false }
        return true
    }

    /// The lines Generera would make (and ElevenLabs bill): the spoken ones whose sound is
    /// missing or not current (`isCurrent`), as the server picks them.
    public func linesToGenerate(model: String? = nil) -> [Int] {
        segments.indices.filter { isSpoken($0) && !isCurrent($0, model: model) }
    }

    /// The characters of those lines: what Generera costs (a design decision).
    public func charactersToGenerate(model: String? = nil) -> Int {
        linesToGenerate(model: model).reduce(0) { $0 + segments[$1].line.count }
    }

    /// The lines with something to say (the server skips the empty ones).
    public var spokenLines: Int { segments.indices.filter(isSpoken).count }

    /// The spoken lines whose sound is there and current: "Repliker klara: 2 av 5".
    public func linesDone(model: String? = nil) -> Int { spokenLines - linesToGenerate(model: model).count }

    private func isSpoken(_ index: Int) -> Bool { !segments[index].line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var isGenerated: Bool { !segments.isEmpty && segments.allSatisfy(\.hasAudio) }

    /// The voice the server uses for characters without an assignment: the first value of the
    /// stored `jsonb` object. Postgres orders `jsonb` keys by byte length, then bytewise.
    public var fallbackVoiceId: String? {
        Self.fallbackVoice(in: voiceAssignments.filter { !$0.value.isEmpty })
    }

    public static func fallbackVoice(in assignments: [String: String]) -> String? {
        let first = assignments.keys.min { a, b in
            let (la, lb) = (a.utf8.count, b.utf8.count)
            return la != lb ? la < lb : Array(a.utf8).lexicographicallyPrecedes(Array(b.utf8))
        }
        return first.flatMap { assignments[$0] }
    }

    /// The voice a segment will be generated with (mirrors the server).
    public func voiceId(for characterName: String) -> String? {
        if let v = voiceAssignments[characterName], !v.isEmpty { return v }
        return fallbackVoiceId
    }

    /// Why a generate run would be rejected before any TTS call, or nil if it can run.
    public var generateBlocker: String? {
        if segments.isEmpty { return L("radioPlay.blocker.noLines") }
        if fallbackVoiceId == nil { return L("radioPlay.blocker.noVoice") }
        return nil
    }
}

/// Start times of the segments when played back to back.
public struct RadioPlaySchedule: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public var index: Int
        public var url: String
        public var start: Double
        public var duration: Double
        public var end: Double { start + duration }
    }

    public let items: [Item]
    public var duration: Double { items.last?.end ?? 0 }

    /// `measured` overrides the server's estimated durations (keyed by segment index).
    public init(segments: [RadioPlay.Segment], measured: [Int: Double] = [:], gap: Double = 0) {
        var t = 0.0
        var list: [Item] = []
        for (i, seg) in segments.enumerated() {
            guard let url = seg.audioUrl, !url.isEmpty else { continue }
            let d = max(0, measured[i] ?? seg.duration ?? 0)
            list.append(Item(index: i, url: url, start: t, duration: d))
            t += d + gap
        }
        items = list
    }

    public func item(at time: Double) -> Item? {
        items.first { time >= $0.start && time < $0.end }
    }
}

// MARK: - API

public extension APIClient {
    func radioPlays(projectId: String) async throws -> [RadioPlay] {
        try await get("/api/projects/\(projectId)/radio-plays")
    }

    /// Free. Segments are built from the dialogue of the scenes' shots.
    func createRadioPlay(projectId: String, name: String, sceneIds: [String],
                         voiceAssignments: [String: String] = [:]) async throws -> RadioPlay {
        struct Body: Encodable { let name: String; let sceneIds: [String]; let voiceAssignments: [String: String] }
        return try await post("/api/projects/\(projectId)/radio-play",
                              Body(name: name, sceneIds: sceneIds, voiceAssignments: voiceAssignments))
    }

    func radioPlay(_ id: String) async throws -> RadioPlay {
        try await get("/api/radio-plays/\(id)")
    }

    /// `voiceAssignments` replaces the whole map.
    func updateRadioPlay(_ id: String, name: String? = nil, voiceAssignments: [String: String]? = nil) async throws -> RadioPlay {
        struct Body: Encodable { let name: String?; let voiceAssignments: [String: String]? }
        return try await patch("/api/radio-plays/\(id)", Body(name: name, voiceAssignments: voiceAssignments))
    }

    /// The generated mp3s stay on the server.
    func deleteRadioPlay(_ id: String) async throws {
        try await delete("/api/radio-plays/\(id)")
    }

    /// Avbryt (a server with `ServerInfo.radioPlayResume`): the play goes back to
    /// `draft`, the line on its way is finished and saved, and no more are made. Answers the play.
    /// Send it with `RadioPlayFollow.cancel`, from a task that is not cancelled (the Stop rule).
    func cancelRadioPlay(_ id: String) async throws -> RadioPlay {
        try await post("/api/radio-plays/\(id)/cancel", timeout: RadioPlayFollow.cancelTimeout)
    }

    /// The server saves each line as it is made, recovers a play a stopped process left
    /// `generating`, and stops a run with `cancelRadioPlay` (`ServerInfo.radioPlayResume`). A yes is
    /// remembered for the client; a no is asked again next time, as `serverKeepsToolRuns`.
    func serverResumesRadioPlays() async -> Bool {
        if radioPlayResumeKnown == true { return true }
        guard let account = try? await account() else { return false }
        let resumes = account.server?.radioPlayResume == true
        if resumes { radioPlayResumeKnown = true }
        return resumes
    }

    /// **PAID** (ElevenLabs TTS for each line that has no current sound: `RadioPlay.linesToGenerate`).
    /// Only call on an explicit user action, after the paid question.
    ///
    /// The server answers only when every segment is done, which can take minutes, or with the
    /// play as a draft when Avbryt stopped it. If the request itself drops (client timeout), this
    /// polls `GET /radio-plays/:id` while the status is `generating` and returns the final state;
    /// it never re-sends the paid request.
    func generateRadioPlay(_ id: String, model: String? = nil, pollInterval: Duration = .seconds(3),
                           onStatus: (@Sendable (RadioPlay) -> Void)? = nil) async throws -> RadioPlay {
        do {
            // The voice model (the register's, `ModelCatalog.voiceModels`), when one is chosen;
            // without it the body stays empty as before, for a server without the choice.
            if let model { return try await post("/api/radio-plays/\(id)/generate", RadioPlayGenerateBody(model: model)) }
            return try await post("/api/radio-plays/\(id)/generate")
        } catch APIError.transport {
            while true {
                try Task.checkCancellation()
                let current = try await radioPlay(id)
                onStatus?(current)
                switch current.status {
                case .generating: try await Task.sleep(for: pollInterval)
                case .completed: return current
                case .draft, .failed:
                    throw APIError.server(status: 500, message: L("radioPlay.stoppedOnServer"))
                }
            }
        }
    }
}

/// Body of `POST /radio-plays/:id/generate` with a chosen voice model.
struct RadioPlayGenerateBody: Encodable, Sendable { var model: String }
