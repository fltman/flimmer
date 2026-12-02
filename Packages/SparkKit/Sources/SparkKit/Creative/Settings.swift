import Foundation

/// Providers whose keys a workspace can store (`PUT /workspaces/:id/api-keys`). Replicate is
/// not one since 2026-11-17 (the series' provider rules: removed): a key a workspace stored for it
/// stays on the server untouched, and is neither shown nor used. Since the common text
/// interface (2026-11-17) Google's key is the Gemini API's, for text, and Anthropic, xAI, Berget
/// and Grunden are text services (the register, `ServiceRegistry`).
public enum APIProvider: String, CaseIterable, Sendable, Identifiable {
    case fal, openai, openrouter, elevenlabs, googleAI = "google_ai", anthropic, xai, berget, grunden, hedra
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .fal: "fal.ai"
        case .openai: "OpenAI"
        case .openrouter: "OpenRouter"
        case .elevenlabs: "ElevenLabs"
        case .googleAI: "Google (Gemini)" // i18n:ok: a product name
        case .anthropic: "Anthropic"
        case .xai: "xAI"
        case .berget: "Berget" // i18n:ok: a company's name
        case .grunden: "Grunden" // i18n:ok: a company's name
        case .hedra: "Hedra" // i18n:ok: a company's name
        }
    }
    /// What a key stored in the WORKSPACE is used for on the server, by kind. This is the table
    /// the settings row is written from, and it says what the server does today
    /// (`server/src/services/workspace-keys.ts` and its callers; `WorkspaceKeyCoverageTests` reads
    /// those files and fails when they and this table part):
    ///
    ///  - fal: image and video models, upscaling, lip sync
    ///  - OpenRouter: image models (Gemini) and text
    ///  - OpenAI: image models (GPT Image) and text
    ///  - Google (the Gemini API): image models (Nano Banana), video (Gemini Omni) and text
    ///  - Anthropic, xAI, Berget, Grunden: text
    ///  - ElevenLabs: the voice list, voice-over and radio plays
    ///  - Hedra: talking portraits (2026-11-17; its picture model was removed the same day: the same
    ///    models are at OpenAI and OpenRouter)
    ///
    /// Text is the Copilot, the AI writer, the dramaturg, the screenplay tools and the analyses,
    /// through the common text interface (`server/src/services/llm.ts`, 2026-11-17): the
    /// workspace's key for the service its model is at, else the server's own.
    public var workspaceKeyUses: [WorkspaceKeyUse] {
        switch self {
        case .fal: [.image, .video, .upscale, .lipsync]
        case .openai: [.image, .text]
        case .openrouter: [.image, .text]
        case .elevenlabs: [.voices]
        case .googleAI: [.image, .video, .text]
        case .anthropic, .xai, .berget, .grunden: [.text]
        case .hedra: [.portrait]
        }
    }

    /// The settings row's line under the provider's name: what the workspace's key covers.
    public var usedFor: String {
        switch self {
        case .fal: L("provider.usedFor.fal.lipsync")
        case .openrouter: L("provider.usedFor.openrouter.text")
        case .elevenlabs: L("provider.usedFor.elevenlabs")
        case .openai: L("provider.usedFor.openai")
        case .googleAI: L("provider.usedFor.google")
        case .hedra: L("provider.usedFor.hedra")
        case .anthropic, .xai, .berget, .grunden: L("provider.usedFor.text")
        }
    }

    /// What the provider does with what is sent to it, said where its key is entered: short,
    /// only what has been read, with links to the provider's own terms. Nil: nothing read yet
    /// (OpenRouter's and OpenAI's terms have not been read by any session; see `docs/RELEASE.md`).
    public var termsNote: ProviderTermsNote? {
        switch self {
        case .fal:
            ProviderTermsNote(text: FalPrivacyText.keyNote, accessibilityLabel: FalPrivacyText.keyNoteAccessibilityLabel,
                              links: [.init(title: FalPrivacyText.termsLinkTitle, url: FalPrivacyText.termsURL),
                                      .init(title: FalPrivacyText.privacyLinkTitle, url: FalPrivacyText.privacyURL)])
        case .elevenlabs: ElevenLabsTermsText.note
        case .googleAI, .berget, .grunden: TextServiceTermsText.note(self)
        case .hedra: HedraTermsText.note
        default: nil
        }
    }
}

/// A kind of paid work a workspace's stored key is used for (`APIProvider.workspaceKeyUses`).
public enum WorkspaceKeyUse: String, Sendable, Hashable, CaseIterable {
    case image, video, upscale, lipsync, voices, text, portrait
}

/// The words about Hedra where its key is entered (the series' provider rules: "bara material
/// av dig själv får laddas upp, och Hedra får en licens till resultatet"; the register's
/// `terms`, from Hedra's Terms of Use 3.3, its Acceptable Use Policy and its files page as read
/// on 2026-11-16).
public enum HedraTermsText {
    public static let termsURL = URL(string: "https://www.hedra.com/terms")!
    public static let acceptableUseURL = URL(string: "https://www.hedra.com/acceptable-use")!

    public static var note: ProviderTermsNote {
        ProviderTermsNote(text: L("hedra.keyNote"), accessibilityLabel: L("hedra.keyNote.spoken", L("hedra.keyNote")),
                          links: [.init(title: L("hedra.termsLink"), url: termsURL),
                                  .init(title: L("hedra.acceptableUseLink"), url: acceptableUseURL)])
    }
}

/// The words about a text service where its key is entered (rule 8: short, only what was read,
/// with a link to the service's own terms; the register's `terms`, from the series' provider rules and
/// Glimmer's reading of 2026-11-16).
public enum TextServiceTermsText {
    public static func termsURL(_ provider: APIProvider) -> URL? {
        switch provider {
        case .googleAI: URL(string: "https://ai.google.dev/gemini-api/terms")
        case .berget: URL(string: "https://berget.ai/en/terms")
        case .grunden: URL(string: "https://grunden.ai/terms")
        default: nil
        }
    }

    public static func note(_ provider: APIProvider) -> ProviderTermsNote? {
        let text: String
        switch provider {
        case .googleAI: text = L("textTerms.google")
        case .berget: text = L("textTerms.berget")
        case .grunden: text = L("textTerms.grunden")
        default: return nil
        }
        guard let url = termsURL(provider) else { return nil }
        return ProviderTermsNote(text: text, accessibilityLabel: L("textTerms.spoken", provider.title, text),
                                 links: [.init(title: L("textTerms.link", provider.title), url: url)])
    }
}

/// A provider's note at its key field (`APIProvider.termsNote`).
public struct ProviderTermsNote: Sendable, Hashable {
    public struct Link: Sendable, Hashable, Identifiable {
        public var title: String
        public var url: URL
        public var id: URL { url }
        /// What VoiceOver says: where the link goes and that it leaves the app.
        public var accessibilityLabel: String { L("link.opensInBrowser", title) }
    }
    public var text: String
    public var accessibilityLabel: String
    public var links: [Link]
}

/// A model the workspace's keys give access to (`GET /workspaces/:id/models/discover`).
public struct DiscoveredModel: Decodable, Sendable, Identifiable, Hashable {
    public struct Pricing: Decodable, Sendable, Hashable {
        public var prompt: Double?
        public var completion: Double?
        public var image: Double?
        public var unitPrice: Double?
        public var unit: String?
    }
    public var id: String
    public var name: String
    public var provider: String
    public var description: String?
    public var type: String
    public var pricing: Pricing?
}

public struct CustomModel: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var modelId: String
    /// Nil for a reader of the workspace: the server leaves the address out (videoproducer
    /// `routes/custom-models.ts`).
    public var baseUrl: String?
    public var apiKeyMasked: String?
    /// Set when the server cannot read the model's stored key: `wrong_key` or `no_key`
    /// (`KeyStorageNotice.problem(reason:)`).
    public var keyProblem: String?
    public var type: String
}

public struct ProjectMember: Decodable, Sendable, Identifiable, Hashable {
    /// `email` is nil for everyone but oneself unless the reader of the list is the project's
    /// owner or an administrator of the workspace (videoproducer `lib/member-email.ts`).
    public struct User: Decodable, Sendable, Hashable {
        public var id: String; public var email: String?; public var name: String?; public var avatarUrl: String?
        /// The name, else the address, else "Okänd": what a row and a menu show.
        public var displayName: String { MemberName.display(name: name, email: email) }
    }
    public var id: String
    public var role: String
    public var user: User
}

/// Fields of `PATCH /workspaces/:id/settings`; `nil` leaves a value unchanged and `.clear`
/// removes a default model (the server then has none for that kind).
public struct WorkspaceSettingsPatch: Encodable, Sendable {
    public var name: String?
    public var defaultModel: PatchField<String>?
    public var defaultVideoModel: PatchField<String>?
    public var defaultChatModel: PatchField<String>?
    public var defaultScriptModel: PatchField<String>?
    public var defaultVisionModel: PatchField<String>?
    public var defaultLipsyncModel: PatchField<String>?
    public var defaultContinuityModel: PatchField<String>?
    /// How lip sync uploads to fal (`FalUploadAccess`); nil leaves it as it is.
    public var falUploadAccess: FalUploadAccess?
    /// "Använd vår nyckel för automatisk bildanalys"; nil leaves it as it is. Owners and administrators only.
    public var autoAnalyzeOwnKey: Bool?
    public init(name: String? = nil, defaultModel: PatchField<String>? = nil, defaultVideoModel: PatchField<String>? = nil,
                defaultChatModel: PatchField<String>? = nil, defaultScriptModel: PatchField<String>? = nil,
                defaultVisionModel: PatchField<String>? = nil, defaultLipsyncModel: PatchField<String>? = nil,
                defaultContinuityModel: PatchField<String>? = nil, falUploadAccess: FalUploadAccess? = nil,
                autoAnalyzeOwnKey: Bool? = nil) {
        self.defaultContinuityModel = defaultContinuityModel
        self.falUploadAccess = falUploadAccess
        self.autoAnalyzeOwnKey = autoAnalyzeOwnKey
        self.name = name; self.defaultModel = defaultModel; self.defaultVideoModel = defaultVideoModel
        self.defaultChatModel = defaultChatModel; self.defaultScriptModel = defaultScriptModel
        self.defaultVisionModel = defaultVisionModel; self.defaultLipsyncModel = defaultLipsyncModel
    }

    /// What to send for one model field that was `old` and is now `new` (blank means none):
    /// nothing when unchanged, `.clear` when emptied, else the new id.
    public static func change(from old: String?, to new: String) -> PatchField<String>? {
        let o = old?.trimmingCharacters(in: .whitespaces) ?? "", n = new.trimmingCharacters(in: .whitespaces)
        if o == n { return nil }
        return n.isEmpty ? .clear : .set(n)
    }
}

public extension APIClient {
    func updateWorkspaceSettings(_ workspaceId: String, _ changes: WorkspaceSettingsPatch) async throws {
        struct R: Decodable { let success: Bool }
        let _: R = try await patch("/api/workspaces/\(workspaceId)/settings", changes)
    }

    /// Stores a provider key for the workspace; returns the masked key.
    func setAPIKey(_ workspaceId: String, provider: APIProvider, key: String) async throws -> String {
        struct Body: Encodable { let provider: String; let apiKey: String }
        struct R: Decodable { let maskedKey: String }
        let r: R = try await put("/api/workspaces/\(workspaceId)/api-keys", Body(provider: provider.rawValue, apiKey: key))
        return r.maskedKey
    }

    /// Removes the workspace's stored key for a provider (`DELETE …/api-keys/:provider`): the
    /// server's own key, if it has one, is then what the workspace's calls run on. Also the
    /// way out for a stored key the server can no longer read.
    func removeAPIKey(_ workspaceId: String, provider: APIProvider) async throws {
        try await delete("/api/workspaces/\(workspaceId)/api-keys/\(provider.rawValue)")
    }

    /// The models the workspace's keys reach: the list under Modeller, where models are switched on.
    func discoverModels(_ workspaceId: String, type: String? = nil, search: String? = nil) async throws -> [DiscoveredModel] {
        var q: [String: String] = [:]
        if let type { q["type"] = type }
        if let search, !search.isEmpty { q["search"] = search }
        return try await get("/api/workspaces/\(workspaceId)/models/discover", query: q)
    }

    func enabledModels(_ workspaceId: String) async throws -> [String] {
        try await get("/api/workspaces/\(workspaceId)/models/enabled")
    }

    func setEnabledModels(_ workspaceId: String, _ ids: [String]) async throws {
        struct Body: Encodable { let modelIds: [String] }
        struct R: Decodable { let enabled: [String] }
        let _: R = try await put("/api/workspaces/\(workspaceId)/models/enabled", Body(modelIds: ids))
    }

    func addWorkspaceMember(_ workspaceId: String, email: String, role: String) async throws {
        struct Body: Encodable { let email: String; let role: String }
        let _: JSONValue = try await post("/api/workspaces/\(workspaceId)/members", Body(email: email, role: role))
    }

    func setWorkspaceMemberRole(_ workspaceId: String, memberId: String, role: String) async throws {
        struct Body: Encodable { let role: String }
        let _: JSONValue = try await patch("/api/workspaces/\(workspaceId)/members/\(memberId)/role", Body(role: role))
    }

    func customModels(_ workspaceId: String) async throws -> [CustomModel] {
        try await get("/api/workspaces/\(workspaceId)/custom-models")
    }

    func addCustomModel(_ workspaceId: String, name: String, modelId: String, baseUrl: String, apiKey: String) async throws -> CustomModel {
        struct Body: Encodable { let name: String; let modelId: String; let baseUrl: String; let apiKey: String; let type = "image" }
        return try await post("/api/workspaces/\(workspaceId)/custom-models", Body(name: name, modelId: modelId, baseUrl: baseUrl, apiKey: apiKey))
    }

    func deleteCustomModel(_ workspaceId: String, id: String) async throws {
        try await delete("/api/workspaces/\(workspaceId)/custom-models/\(id)")
    }

    func projectMembers(_ projectId: String) async throws -> [ProjectMember] {
        try await get("/api/projects/\(projectId)/members")
    }

    func addProjectMember(_ projectId: String, email: String, role: String) async throws {
        struct Body: Encodable { let email: String; let role: String }
        let _: JSONValue = try await post("/api/projects/\(projectId)/members", Body(email: email, role: role))
    }

    func removeProjectMember(_ projectId: String, memberId: String) async throws {
        try await delete("/api/projects/\(projectId)/members/\(memberId)")
    }
}
