import Foundation

// MARK: - Prompt history (§12)

public struct PromptEntry: Decodable, Sendable, Identifiable, Hashable {
    public struct Dimensions: Codable, Sendable, Hashable { public var width: Double; public var height: Double }
    public var id: String
    public var workspaceId: String
    public var projectId: String?
    public var userId: String?
    public var prompt: String
    public var negativePrompt: String?
    public var model: String
    public var provider: String
    public var dimensions: Dimensions?
    public var resultUrl: String?
    public var resultThumbnail: String?
    public var favorited: Bool
    public var rating: Int?
    public var tags: [String]?
    public var usageCount: Int
    public var createdAt: Date
}

public struct PromptHistoryPage: Decodable, Sendable {
    public struct Pagination: Decodable, Sendable, Hashable {
        public var page: Int
        public var total: Int
        public var totalPages: Int
        public var limit: Int
    }
    public var data: [PromptEntry]
    public var pagination: Pagination
}

public struct PromptHistoryQuery: Sendable, Hashable {
    public enum Sort: String, Sendable, CaseIterable {
        case recent, popular, rated
        public var title: String { switch self { case .recent: L("promptSort.recent"); case .popular: L("promptSort.popular"); case .rated: L("promptSort.rated") } }
    }
    public var text: String
    public var model: String?
    public var favoritesOnly: Bool
    /// Minimum rating 1–5, or nil.
    public var minRating: Int?
    public var sort: Sort
    public var page: Int
    public var limit: Int

    public init(text: String = "", model: String? = nil, favoritesOnly: Bool = false, minRating: Int? = nil,
                sort: Sort = .recent, page: Int = 1, limit: Int = 30) {
        self.text = text; self.model = model; self.favoritesOnly = favoritesOnly; self.minRating = minRating
        self.sort = sort; self.page = page; self.limit = limit
    }

    public var items: [String: String] {
        var q = ["page": "\(max(1, page))", "limit": "\(min(max(limit, 1), 100))", "sort": sort.rawValue]
        let t = text.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { q["q"] = t }
        if let model, !model.isEmpty { q["model"] = model }
        if favoritesOnly { q["favorited"] = "true" }
        if let minRating, minRating > 0 { q["rating"] = "\(minRating)" }
        return q
    }
}

public struct PromptTemplate: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    /// Contains `[placeholders]`.
    public var template: String
    public var category: String?
}

public struct PromptEntryInput: Encodable, Sendable {
    public var workspaceId: String
    public var projectId: String?
    public var prompt: String
    public var negativePrompt: String?
    public var model: String
    public var provider: String
    public var dimensions: PromptEntry.Dimensions
    public var resultUrl: String?
    public var resultThumbnail: String?
    public var tags: [String]

    public init(workspaceId: String, projectId: String?, prompt: String, negativePrompt: String? = nil, model: String,
                provider: String, width: Double, height: Double, resultUrl: String? = nil, resultThumbnail: String? = nil,
                tags: [String] = []) {
        self.workspaceId = workspaceId; self.projectId = projectId; self.prompt = prompt; self.negativePrompt = negativePrompt
        self.model = model; self.provider = provider; self.dimensions = .init(width: width, height: height)
        self.resultUrl = resultUrl; self.resultThumbnail = resultThumbnail; self.tags = tags
    }
}

public extension APIClient {
    /// Shared by the whole workspace.
    func promptHistory(workspaceId: String, _ query: PromptHistoryQuery = PromptHistoryQuery()) async throws -> PromptHistoryPage {
        try await getEnvelope("/api/workspaces/\(workspaceId)/prompt-history", query: query.items)
    }

    func promptTemplates(workspaceId: String) async throws -> [PromptTemplate] {
        try await get("/api/workspaces/\(workspaceId)/prompt-templates")
    }

    /// Records a prompt (the same prompt + model bumps `usageCount` instead).
    @discardableResult
    func savePrompt(_ input: PromptEntryInput) async throws -> PromptEntry {
        try await post("/api/prompt-history", input)
    }

    /// Toggles `favorited`.
    func toggleFavoritePrompt(_ id: String) async throws -> PromptEntry {
        try await post("/api/prompt-history/\(id)/favorite")
    }

    func ratePrompt(_ id: String, rating: Int) async throws -> PromptEntry {
        struct Body: Encodable { let rating: Int }
        return try await post("/api/prompt-history/\(id)/rate", Body(rating: min(max(rating, 1), 5)))
    }

    /// Bumps `usageCount`.
    @discardableResult
    func reusePrompt(_ id: String) async throws -> PromptEntry {
        try await post("/api/prompt-history/\(id)/reuse")
    }

    func deletePrompt(_ id: String) async throws { try await delete("/api/prompt-history/\(id)") }
}
