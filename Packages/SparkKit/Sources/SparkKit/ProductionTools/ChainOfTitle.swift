import Foundation

// MARK: - Chain of title (§15)

public struct ChainOfTitle: Decodable, Sendable, Hashable {
    public struct ProjectRef: Decodable, Sendable, Hashable { public var id: String; public var name: String }
    public struct StyleRef: Decodable, Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var promptFragment: String?
        public var isActive: Bool?
        public var createdAt: Date?
    }
    public struct Generation: Decodable, Sendable, Hashable, Identifiable {
        public var id: String
        public var timestamp: Date?
        public var prompt: String?
        public var model: String?
        public var provider: String?
        public var seed: JSONValue?
        public var status: String?
        public var resultAssetIds: [String]?
        public var styleReferenceId: String?
    }

    public var project: ProjectRef
    public var activeStyleReference: StyleRef?
    public var styleReferences: [StyleRef]
    public var generations: [Generation]
    public var totalGenerations: Int

    public var withStyleReference: Int { generations.filter { $0.styleReferenceId != nil }.count }
    public var withoutStyleReference: Int { generations.count - withStyleReference }

    public func styleName(for generation: Generation) -> String? {
        generation.styleReferenceId.flatMap { id in styleReferences.first { $0.id == id }?.name }
    }
}

public struct IPScanResult: Decodable, Sendable, Hashable {
    public struct Flag: Decodable, Sendable, Hashable {
        public var text: String
        public var reason: String
        public var suggestion: String?
    }
    public struct Item: Decodable, Sendable, Hashable, Identifiable {
        public var generationId: String
        public var prompt: String?
        public var clean: Bool
        public var flags: [Flag]
        public var id: String { generationId }
    }
    public struct Summary: Decodable, Sendable, Hashable { public var total: Int; public var clean: Int; public var flagged: Int }
    public var results: [Item]
    public var summary: Summary
}

public extension APIClient {
    func chainOfTitle(projectId: String) async throws -> ChainOfTitle {
        try await get("/api/projects/\(projectId)/chain-of-title")
    }

    /// The raw JSON proof document (pretty-printed), for saving to a file.
    func chainOfTitleExport(projectId: String) async throws -> Data {
        let raw: JSONValue = try await getEnvelope("/api/projects/\(projectId)/chain-of-title/export/json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(raw)
    }

    /// **Paid (LLM)**: one call **per generation** in the project, sequentially in one
    /// request. Expensive and slow on large projects; nothing is stored.
    func scanChainOfTitle(projectId: String) async throws -> IPScanResult {
        try await post("/api/projects/\(projectId)/chain-of-title/scan")
    }
}
