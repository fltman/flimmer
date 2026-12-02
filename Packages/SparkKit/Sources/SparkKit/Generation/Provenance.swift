import Foundation

// MARK: - What a canvas node says about how it was made

/// The generation details stored in a media node's `data`, with the same keys the web client
/// reads in its prompt information panel (`client/src/components/canvas/PromptInfoPanel.tsx`).
public struct PromptInfo: Sendable, Hashable {
    public var prompt: String
    public var negativePrompt: String
    public var stylePreset: String
    public var model: String
    public var provider: String
    /// A seed is a number on most nodes but a string on some; shown as text either way.
    public var seed: String?
    public var generationId: String?
    public var generatedByName: String
    public var createdAt: Date?
    /// Video length in seconds.
    public var duration: Double?
    public var filename: String
    public var referenceImageUrls: [String]
    public var aiDescription: String
    public var aiKeywords: [String]
    public var isVideo: Bool

    public init(node: CanvasNode) {
        func text(_ key: String) -> String { node.data[key]?.stringValue ?? "" }
        func strings(_ key: String) -> [String] {
            guard case .array(let values)? = node.data[key] else { return [] }
            return values.compactMap(\.stringValue).filter { !$0.isEmpty }
        }
        prompt = text("prompt")
        negativePrompt = text("negativePrompt")
        stylePreset = text("stylePreset")
        model = text("model")
        provider = text("provider")
        seed = Self.seedText(node.data["seed"])
        generationId = node.data["generationId"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        generatedByName = text("generatedByName")
        createdAt = node.data["createdAt"]?.stringValue.flatMap(Self.date)
        duration = node.data["duration"]?.doubleValue
        filename = text("filename")
        referenceImageUrls = strings("referenceImageUrls")
        aiDescription = text("aiDescription")
        aiKeywords = strings("aiKeywords")
        isVideo = node.type == .video
    }

    /// The web shows the panel only for nodes with generation data or an AI analysis.
    public var hasGenerationData: Bool { !prompt.isEmpty || !model.isEmpty || generationId != nil }
    public var hasAnalysis: Bool { !aiDescription.isEmpty || !aiKeywords.isEmpty }

    /// The prompt information panel's tabs: an uploaded picture or film, with no
    /// prompt, model or generation, shows only Detaljer, which says that it was uploaded and leaves
    /// out the prompt and the model it never had; Ursprung needs a generation on the server.
    public enum Tab: String, CaseIterable, Sendable, Identifiable {
        case details, workflow, provenance
        public var id: String { rawValue }
    }

    public var tabs: [Tab] {
        guard hasGenerationData else { return [.details] }
        return generationId == nil ? [.details, .workflow] : Tab.allCases
    }

    /// The style preset as the panel names it: the node keeps the preset's id
    /// (`ImageGenerationRequest.stylePreset`), so a built-in or custom preset is shown by its name
    /// ("Film Noir", "Mörk fantasy") and never by an id like `custom-1733…`. A custom preset that is
    /// not on this Mac (deleted, or made on another one) says so; any other unknown id, as an older
    /// client may have saved, is shown capitalized as before. Nil without a preset.
    public func stylePresetName(custom: [StylePreset]) -> String? {
        guard !stylePreset.isEmpty else { return nil }
        if let preset = (StylePreset.all + custom).first(where: { $0.id == stylePreset }) { return preset.name }
        if stylePreset.hasPrefix(Self.customPresetPrefix) { return L("promptInfo.style.customUnknown") }
        return stylePreset.capitalized
    }

    /// How `PromptPresetStore.addStyle` begins a custom preset's id.
    static let customPresetPrefix = "custom-" // i18n:ok: an id's prefix, never shown

    static func seedText(_ value: JSONValue?) -> String? {
        switch value {
        case .number(let n)?:
            return n.rounded() == n && abs(n) < 9e15 ? String(Int64(n)) : String(n)
        case .string(let s)? where !s.isEmpty:
            return s
        default:
            return nil
        }
    }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}

// MARK: - Provenance (`GET /api/generations/:id/provenance`)

/// One link in a generation's lineage, as the server returns it
/// (`server/src/routes/generation/history.ts`).
public struct ProvenanceNode: Decodable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Sendable { case generation, upscale, upload }

    public var id: String
    public var type: Kind
    public var prompt: String?
    public var model: String?
    public var provider: String?
    public var seed: String?
    public var imageUrl: String?
    /// The server's logged price in US dollars.
    public var cost: Double?
    /// `atMost`: `cost` is Flimmer's upper bound (the server's `costBound`).
    public var costBound: PriceBound? = nil
    public var createdAt: Date?
    public var referenceImageUrls: [String]

    public init(id: String, type: Kind, prompt: String? = nil, model: String? = nil, provider: String? = nil,
                seed: String? = nil, imageUrl: String? = nil, cost: Double? = nil, createdAt: Date? = nil,
                referenceImageUrls: [String] = []) {
        self.id = id; self.type = type; self.prompt = prompt; self.model = model; self.provider = provider
        self.seed = seed; self.imageUrl = imageUrl; self.cost = cost; self.createdAt = createdAt
        self.referenceImageUrls = referenceImageUrls
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, prompt, model, provider, seed, imageUrl, cost, createdAt, referenceImageUrls, costBound
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = (try? c.decode(String.self, forKey: .type)).flatMap(Kind.init(rawValue:)) ?? .generation
        prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        seed = PromptInfo.seedText(try? c.decodeIfPresent(JSONValue.self, forKey: .seed))
        imageUrl = try? c.decodeIfPresent(String.self, forKey: .imageUrl)
        cost = try? c.decodeIfPresent(Double.self, forKey: .cost)
        costBound = (try? c.decodeIfPresent(String.self, forKey: .costBound)).flatMap(PriceBound.init(rawValue:))
        createdAt = (try? c.decodeIfPresent(String.self, forKey: .createdAt)).flatMap(PromptInfo.date)
        referenceImageUrls = (try? c.decodeIfPresent([String].self, forKey: .referenceImageUrls)) ?? []
    }
}

/// The lineage laid out the way the web's provenance tab draws it: the generations this one
/// was made from, the generation itself, then its upscaled derivatives.
public struct ProvenanceChain: Sendable, Hashable {
    /// Parent generations, in the order the web shows them (the server's order reversed).
    public var ancestors: [ProvenanceNode]
    public var current: ProvenanceNode?
    public var upscales: [ProvenanceNode]
    /// Sum of every logged price in the chain (US dollars); nil when nothing was priced.
    public var totalCost: Double?
    /// `atMost` when a price in the sum is Flimmer's upper bound.
    public var totalBound: PriceBound?

    /// `nodes[0]` is the generation that was asked for; the rest are its relatives.
    public init(_ nodes: [ProvenanceNode]) {
        current = nodes.first
        ancestors = nodes.dropFirst().filter { $0.type == .generation }.reversed()
        upscales = nodes.filter { $0.type == .upscale }
        let priced = nodes.compactMap(\.cost).filter { $0 != 0 }
        totalCost = priced.isEmpty ? nil : priced.reduce(0, +)
        totalBound = LoggedCost.bound(nodes.filter { ($0.cost ?? 0) != 0 }.map(\.costBound))
    }

    public var isEmpty: Bool { current == nil }
}

// MARK: - Stored AI analysis of an asset

/// What `GET /api/assets/lookup` knows about a media file: its real pixel size and the
/// description the server's image analysis stored in `metadata`.
public struct AssetAnalysis: Decodable, Sendable, Hashable {
    public var id: String
    public var width: Double?
    public var height: Double?
    public var aiDescription: String?
    public var aiKeywords: [String]

    private enum CodingKeys: String, CodingKey { case id, width, height, metadata }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        width = try? c.decodeIfPresent(Double.self, forKey: .width)
        height = try? c.decodeIfPresent(Double.self, forKey: .height)
        let metadata = try? c.decodeIfPresent(JSONValue.self, forKey: .metadata)
        aiDescription = metadata?["aiDescription"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if case .array(let words)? = metadata?["aiKeywords"] {
            aiKeywords = words.compactMap(\.stringValue)
        } else {
            aiKeywords = []
        }
    }

    public var hasDescription: Bool { aiDescription != nil || !aiKeywords.isEmpty }
}

public extension APIClient {
    /// The full lineage of a generation: itself first, then parents and upscales.
    func provenance(generationId: String) async throws -> ProvenanceChain {
        let nodes: [ProvenanceNode] = try await get("/api/generations/\(generationId)/provenance")
        return ProvenanceChain(nodes)
    }

    /// The stored size and AI description of the asset behind a media URL. Reading is free.
    ///
    /// `startAnalysis: true` adds `analyze=1`, which makes the server run its (paid) image
    /// analysis in the background when the asset has no description yet; the answer to this
    /// call is still the stored state, so ask again a little later for the result. Only pass
    /// it after the user has confirmed a paid action.
    func assetAnalysis(url: String, startAnalysis: Bool = false) async throws -> AssetAnalysis {
        var query = ["url": url]
        if startAnalysis { query["analyze"] = "1" }
        return try await get("/api/assets/lookup", query: query)
    }
}
