import Foundation

// MARK: - Models (`voiceover.ts`)

/// An ElevenLabs voice as listed by `GET /voiceover/voices`: every voice of the account, the
/// user's own cloned ones included (the series' provider rules: they may be shown and used,
/// and a cloned voice is marked as one).
public struct Voice: Codable, Sendable, Identifiable, Hashable {
    /// ElevenLabs' categories for a voice the user cloned: an instant clone and a professional
    /// one (videoproducer `services/elevenlabs.ts`, `CLONED_VOICE_CATEGORIES`).
    public static let clonedCategories: Set<String> = ["cloned", "professional"]

    public var voiceId: String
    public var name: String
    public var category: String
    /// Absolute ElevenLabs URL (may be empty).
    public var previewUrl: String
    /// The user's own cloned voice: the server's `cloned`, or (from a server from before it)
    /// the category.
    public var cloned: Bool
    public var id: String { voiceId }

    public init(voiceId: String, name: String, category: String = "custom", previewUrl: String = "", cloned: Bool? = nil) {
        self.voiceId = voiceId
        self.name = name
        self.category = category
        self.previewUrl = previewUrl
        self.cloned = cloned ?? Self.clonedCategories.contains(category)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voiceId = try c.decode(String.self, forKey: .voiceId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? voiceId
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "custom"
        previewUrl = try c.decodeIfPresent(String.self, forKey: .previewUrl) ?? ""
        cloned = try c.decodeIfPresent(Bool.self, forKey: .cloned) ?? Self.clonedCategories.contains(category)
    }

    /// The row in a voice list: the name, marked when it is the user's own cloned voice
    /// ("Min röst (klonad röst)"), else with ElevenLabs' category unless it is a stock voice.
    public var listTitle: String {
        if cloned { return L("voice.cloned", name) }
        return category == "premade" ? name : "\(name) (\(category))"
    }

    /// What VoiceOver says for the row.
    public var spokenTitle: String { cloned ? L("voice.cloned.spoken", name) : listTitle }
}

/// A generated voice-over clip (an mp3 under public `/uploads/voiceover/`).
public struct Voiceover: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    /// Missing in the generate response, present in the list.
    public var projectId: String?
    public var url: String
    /// Server estimate (bytes / 16000); read the real length from the file when it matters.
    public var duration: Double
    public var text: String
    public var voiceId: String
    public var voiceName: String
    public var sceneId: String?
    public var createdAt: Date
    /// Made with one of the user's own cloned voices (the server's `voiceCloned`); nil from a
    /// server or a row from before the field (the voice list then says it, `voiceCloned(in:)`).
    public var voiceCloned: Bool?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decodeIfPresent(String.self, forKey: .projectId)
        url = try c.decode(String.self, forKey: .url)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        voiceId = try c.decodeIfPresent(String.self, forKey: .voiceId) ?? ""
        voiceName = try c.decodeIfPresent(String.self, forKey: .voiceName) ?? voiceId
        sceneId = try c.decodeIfPresent(String.self, forKey: .sceneId)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        voiceCloned = try? c.decodeIfPresent(Bool.self, forKey: .voiceCloned)
    }

    private enum CodingKeys: String, CodingKey {
        case id, projectId, url, duration, text, voiceId, voiceName, sceneId, createdAt, voiceCloned
    }

    /// The mark its clip gets on the timeline (rule 9), or nil when the voice is not a cloned one:
    /// the server's word, else (a row from before it) the voice list's.
    public func clonedVoice(voices: [Voice]) -> ClonedVoiceMark? {
        let cloned = voiceCloned ?? voices.first { $0.voiceId == voiceId }?.cloned ?? false
        return cloned ? ClonedVoiceMark(voiceName: voiceName) : nil
    }
}

/// Body of the **paid** `POST /projects/:p/voiceover/generate`.
public struct VoiceoverRequest: Encodable, Sendable, Equatable {
    public static let maxCharacters = 5000

    public var text: String
    public var voiceId: String
    public var workspaceId: String
    public var sceneId: String?
    public var stability: Double
    public var similarityBoost: Double
    /// The register's voice model (`ModelCatalog.voiceModels`); nil: the server's default
    /// (Eleven Multilingual v2), and for a server from before the choice.
    public var model: String?

    public init(text: String, voiceId: String, workspaceId: String, sceneId: String? = nil,
                stability: Double = 0.5, similarityBoost: Double = 0.75, model: String? = nil) {
        self.text = text
        self.voiceId = voiceId
        self.workspaceId = workspaceId
        self.sceneId = sceneId
        self.model = model
        self.stability = min(1, max(0, stability))
        self.similarityBoost = min(1, max(0, similarityBoost))
    }

    /// Characters ElevenLabs bills for (the text is sent as is).
    public var billableCharacters: Int { text.count }

    /// The server rejects empty text, text over 5 000 characters and an empty voice id.
    public var isValid: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.count <= Self.maxCharacters && !voiceId.isEmpty && !workspaceId.isEmpty
    }
}

// MARK: - API

public extension APIClient {
    /// Free (ElevenLabs `/v1/voices`), but fails with 500 when no ElevenLabs key is configured.
    func voices(workspaceId: String) async throws -> [Voice] {
        try await get("/api/voiceover/voices", query: ["workspaceId": workspaceId])
    }

    /// Newest first.
    func voiceovers(projectId: String) async throws -> [Voiceover] {
        try await get("/api/projects/\(projectId)/voiceover")
    }

    /// **PAID** (ElevenLabs TTS, billed per character, up to 5 000 per call). Only call on an
    /// explicit user action.
    func generateVoiceover(projectId: String, _ request: VoiceoverRequest) async throws -> Voiceover {
        try await post("/api/projects/\(projectId)/voiceover/generate", request)
    }

    /// Also deletes the mp3 on the server.
    func deleteVoiceover(projectId: String, id: String) async throws {
        try await delete("/api/projects/\(projectId)/voiceover/\(id)")
    }
}
