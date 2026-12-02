import Foundation

// MARK: - The asset record behind a media URL (`GET /api/assets/lookup`)

/// What the server's asset table knows about a media file: who added it and when, its file
/// details, and the generation details that the image routes store in `metadata`
/// (`server/src/routes/generation/image.ts`). Reading it is free.
public struct AssetDetails: Decodable, Sendable, Hashable {
    public var id: String
    public var url: String
    public var filename: String?
    public var mimeType: String?
    public var fileSize: Int?
    public var width: Double?
    public var height: Double?
    public var createdById: String?
    public var createdAt: Date?
    public var generationId: String?
    public var prompt: String?
    public var negativePrompt: String?
    public var model: String?
    public var provider: String?
    public var seed: String?
    /// Set on upscaled files: the picture this one was made from, and by how much.
    public var originalUrl: String?
    public var scale: Double?

    public init(id: String, url: String, filename: String? = nil, mimeType: String? = nil, fileSize: Int? = nil,
                width: Double? = nil, height: Double? = nil, createdById: String? = nil, createdAt: Date? = nil,
                generationId: String? = nil, prompt: String? = nil, negativePrompt: String? = nil,
                model: String? = nil, provider: String? = nil, seed: String? = nil,
                originalUrl: String? = nil, scale: Double? = nil) {
        self.id = id; self.url = url; self.filename = filename; self.mimeType = mimeType; self.fileSize = fileSize
        self.width = width; self.height = height; self.createdById = createdById; self.createdAt = createdAt
        self.generationId = generationId; self.prompt = prompt; self.negativePrompt = negativePrompt
        self.model = model; self.provider = provider; self.seed = seed
        self.originalUrl = originalUrl; self.scale = scale
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, filename, mimeType, fileSize, width, height, createdById, createdAt, metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        filename = try? c.decodeIfPresent(String.self, forKey: .filename)
        mimeType = try? c.decodeIfPresent(String.self, forKey: .mimeType)
        fileSize = try? c.decodeIfPresent(Int.self, forKey: .fileSize)
        width = try? c.decodeIfPresent(Double.self, forKey: .width)
        height = try? c.decodeIfPresent(Double.self, forKey: .height)
        createdById = try? c.decodeIfPresent(String.self, forKey: .createdById)
        createdAt = (try? c.decodeIfPresent(String.self, forKey: .createdAt)).flatMap(PromptInfo.date)
        let meta = try? c.decodeIfPresent(JSONValue.self, forKey: .metadata)
        func text(_ key: String) -> String? { meta?[key]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        generationId = text("generationId")
        prompt = text("prompt")
        negativePrompt = text("negativePrompt")
        model = text("model")
        provider = text("provider")
        seed = PromptInfo.seedText(meta?["seed"])
        originalUrl = text("originalUrl")
        scale = meta?["scale"]?.doubleValue
    }
}

public extension APIClient {
    /// The asset record behind a media URL (free; never starts an analysis).
    func assetDetails(url: String) async throws -> AssetDetails {
        try await get("/api/assets/lookup", query: ["url": url])
    }
}

// MARK: - Generating from a shot

/// How a shot's picture was made, as far as the canvas or the asset library knows.
public struct GenerationSource: Sendable, Hashable {
    public var prompt: String?
    public var negativePrompt: String?
    public var model: String?

    public init(prompt: String? = nil, negativePrompt: String? = nil, model: String? = nil) {
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        self.prompt = clean(prompt)
        self.negativePrompt = clean(negativePrompt)
        self.model = clean(model)
    }

    public init(_ info: PromptInfo) {
        self.init(prompt: info.prompt, negativePrompt: info.negativePrompt, model: info.model)
    }

    public init(_ asset: AssetDetails) {
        self.init(prompt: asset.prompt, negativePrompt: asset.negativePrompt, model: asset.model)
    }

    public var isEmpty: Bool { prompt == nil && negativePrompt == nil && model == nil }

    /// The media URLs of a shot that may lead to its generation: the selected take's file
    /// (and its poster), then the shot's own thumbnail.
    public static func candidateURLs(for shot: Shot) -> [String] {
        var urls: [String] = []
        for url in [shot.selectedTake?.asset?.url, shot.selectedTake?.asset?.thumbnailUrl, shot.thumbnailUrl] {
            if let url, !url.isEmpty, !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    /// The generation details of the canvas node that shows the shot's media, if any.
    public static func onCanvas(for shot: Shot, nodes: [CanvasNode]) -> GenerationSource? {
        for url in candidateURLs(for: shot) {
            for node in nodes where node.url == url || node.thumbnailUrl == url {
                let source = GenerationSource(PromptInfo(node: node))
                if !source.isEmpty { return source }
            }
        }
        return nil
    }
}

/// What the prompt bar is filled with when the user asks to generate from a shot (the web's
/// "Generate" in the shot detail). Nothing is sent: the user reviews the prompt, model and
/// price in the prompt bar and sends from there.
public struct ShotGenerationPrefill: Sendable, Hashable {
    public enum Mode: String, Sendable { case image, video }

    public var prompt: String
    public var negativePrompt: String?
    /// The model that made the shot's media, when known. The caller only selects it when
    /// the workspace still offers it.
    public var modelId: String?
    public var mode: Mode

    /// The shot's description leads (it says what the shot is), followed by its shot type and
    /// camera movement. Without a description the prompt that made the shot's picture is
    /// reused as it was. A shot with a video take prefills a video.
    public init(shot: Shot, source: GenerationSource?) {
        let description = shot.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if description.isEmpty {
            prompt = source?.prompt ?? ""
        } else {
            var parts = [description]
            let lower = description.lowercased()
            if let framing = shot.shotType.flatMap(Self.framing), !lower.contains(framing.lowercased()) {
                parts.append(framing)
            }
            if let move = shot.cameraMovement?.trimmingCharacters(in: .whitespacesAndNewlines), !move.isEmpty,
               !lower.contains(move.lowercased()) {
                parts.append(move)
            }
            // "…mot rutan., medium shot" reads badly: the description's closing full stop
            // goes when more follows it.
            if parts.count > 1 {
                parts[0] = String(description.reversed().drop { ".;,".contains($0) || $0.isWhitespace }.reversed())
            }
            prompt = parts.joined(separator: ", ")
        }
        negativePrompt = source?.negativePrompt
        modelId = source?.model
        mode = shot.selectedTake?.isVideo == true ? .video : .image
    }

    /// The framing in the words image models know best.
    static func framing(_ type: ShotType) -> String? {
        switch type {
        case .wide: "wide shot"
        case .medium: "medium shot"
        case .closeUp: "close-up"
        case .extremeCloseUp: "extreme close-up"
        case .overShoulder: "over-the-shoulder shot"
        case .pov: "POV shot"
        case .aerial: "aerial shot"
        case .custom: nil
        }
    }
}
