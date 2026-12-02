import Foundation

// MARK: - Export presets and batch export (§11)

public enum ExportFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case fcpxml, edl, csv, pdf, pngSequence = "png_sequence", json
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fcpxml: "Final Cut Pro XML"
        case .edl: "EDL"
        case .csv: "CSV"
        case .pdf: "PDF"
        case .pngSequence: L("exportFormat.pngSequence")
        case .json: "JSON"
        }
    }

    /// Batch export only renders text formats; PDF and PNG sequences come back as errors.
    public var supportsBatch: Bool { self != .pdf && self != .pngSequence }
}

public struct ExportResolution: Codable, Sendable, Hashable {
    public var width: Int
    public var height: Int
    public var label: String
    public init(width: Int, height: Int, label: String? = nil) {
        self.width = width; self.height = height; self.label = label ?? "\(width)x\(height)"
    }
}

public struct ExportWatermark: Codable, Sendable, Hashable {
    public enum Position: String, Codable, Sendable, CaseIterable {
        case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right", center
        public var title: String {
            switch self {
            case .topLeft: L("watermarkPosition.topLeft")
            case .topRight: L("watermarkPosition.topRight")
            case .bottomLeft: L("watermarkPosition.bottomLeft")
            case .bottomRight: L("watermarkPosition.bottomRight")
            case .center: L("watermarkPosition.center")
            }
        }
    }
    public var enabled: Bool
    public var text: String?
    public var imageUrl: String?
    public var position: Position
    /// 0–1.
    public var opacity: Double
    /// 0.1–1.
    public var scale: Double

    public init(enabled: Bool = false, text: String? = nil, imageUrl: String? = nil, position: Position = .bottomRight,
                opacity: Double = 0.5, scale: Double = 0.3) {
        self.enabled = enabled; self.text = text; self.imageUrl = imageUrl; self.position = position
        self.opacity = min(max(opacity, 0), 1); self.scale = min(max(scale, 0.1), 1)
    }
}

public struct ExportSettings: Codable, Sendable, Hashable {
    public enum Quality: String, Codable, Sendable, CaseIterable {
        case draft, standard, high
        public var title: String { switch self { case .draft: L("exportQuality.draft"); case .standard: L("exportQuality.standard"); case .high: L("exportQuality.high") } }
    }
    public var includeDialogue: Bool?
    public var includeShotDetails: Bool?
    /// 1–6.
    public var columns: Int?
    /// Placeholders `{project}`, `{scene}`, `{shot}`, `{take}`, `{date}`; ≤ 200 characters.
    public var fileNameTemplate: String?
    public var quality: Quality?

    public init(includeDialogue: Bool? = nil, includeShotDetails: Bool? = nil, columns: Int? = nil,
                fileNameTemplate: String? = nil, quality: Quality? = nil) {
        self.includeDialogue = includeDialogue; self.includeShotDetails = includeShotDetails
        self.columns = columns.map { min(max($0, 1), 6) }; self.fileNameTemplate = fileNameTemplate; self.quality = quality
    }
}

public struct ExportPreset: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var workspaceId: String?
    public var name: String
    public var format: ExportFormat
    public var resolution: ExportResolution
    public var watermark: ExportWatermark?
    public var settings: ExportSettings
    public var isDefault: Bool?
    public var createdAt: Date?

    /// Built-ins (`builtin-*`) cannot be edited or deleted.
    public var isBuiltIn: Bool { id.hasPrefix("builtin-") || isDefault == true }
}

/// Body for create (all fields) and update (only non-nil fields; settings are shallow-merged).
public struct ExportPresetInput: Encodable, Sendable, Hashable {
    public var name: String?
    public var format: ExportFormat?
    public var resolution: ExportResolution?
    public var watermark: ExportWatermark?
    public var settings: ExportSettings?

    public init(name: String? = nil, format: ExportFormat? = nil, resolution: ExportResolution? = nil,
                watermark: ExportWatermark? = nil, settings: ExportSettings? = nil) {
        self.name = name; self.format = format; self.resolution = resolution; self.watermark = watermark; self.settings = settings
    }
}

public struct BatchExportResult: Decodable, Sendable, Hashable {
    public struct Item: Decodable, Sendable, Hashable, Identifiable {
        public var sceneId: String
        public var format: String
        public var fileName: String
        /// `/uploads/exports/<file>` (served without auth).
        public var url: String?
        public var status: String
        public var error: String?
        /// Media files left out of this file because they are not the user's files (`SkippedMedia`).
        public var skippedMedia: Int?
        public var id: String { sceneId + fileName }
        public var succeeded: Bool { status == "success" && url != nil }
    }
    public var projectId: String
    public var presetId: String
    public var presetName: String
    public var totalScenes: Int
    public var succeeded: Int
    public var exports: [Item]
    /// Media files left out of the files that were made (`SkippedMedia`), all together.
    public var skippedMedia: Int { exports.filter(\.succeeded).reduce(0) { $0 + max(0, $1.skippedMedia ?? 0) } }
}

public extension APIClient {
    /// Five built-ins first, then the workspace's own presets.
    func exportPresets(workspaceId: String) async throws -> [ExportPreset] {
        try await get("/api/workspaces/\(workspaceId)/export-presets")
    }

    func createExportPreset(workspaceId: String, name: String, format: ExportFormat, resolution: ExportResolution,
                            watermark: ExportWatermark? = nil, settings: ExportSettings = ExportSettings()) async throws -> ExportPreset {
        try await post("/api/workspaces/\(workspaceId)/export-presets",
                       ExportPresetInput(name: name, format: format, resolution: resolution, watermark: watermark, settings: settings))
    }

    func updateExportPreset(workspaceId: String, id: String, _ input: ExportPresetInput) async throws -> ExportPreset {
        try await put("/api/workspaces/\(workspaceId)/export-presets/\(id)", input)
    }

    func deleteExportPreset(workspaceId: String, id: String) async throws {
        try await delete("/api/workspaces/\(workspaceId)/export-presets/\(id)")
    }

    /// One file per scene (text formats only). Free.
    func batchExport(projectId: String, presetId: String, sceneIds: [String]) async throws -> BatchExportResult {
        struct Body: Encodable { let presetId: String; let sceneIds: [String] }
        return try await post("/api/projects/\(projectId)/batch-export", Body(presetId: presetId, sceneIds: sceneIds))
    }

    /// Absolute URL for a server media path, percent-encoding characters (spaces, å/ä/ö)
    /// that export file names may contain.
    nonisolated func mediaURL(encoding path: String) -> URL? {
        if let url = resolveMediaURL(path) { return url }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        return resolveMediaURL(encoded)
    }

    /// Downloads an `/uploads/...` file (public, no auth) into `directory`, keeping `fileName`
    /// and adding " 2", " 3"… if a file with that name exists. Returns the written file.
    nonisolated func downloadMedia(_ path: String, fileName: String, to directory: URL,
                                   session: URLSession = SecretSession.media) async throws -> URL {
        guard let url = mediaURL(encoding: path) else { throw APIError.transport(L("exportPresets.badAddress", path)) }
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(from: url) } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError.server(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }
        let target = Self.uniqueFile(named: fileName, in: directory)
        try data.write(to: target, options: .atomic)
        return target
    }

    nonisolated static func uniqueFile(named fileName: String, in directory: URL) -> URL {
        let safe = ExportFileName.safe(fileName, fallback: L("savePanel.fallback.file"))
        let base = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
        var candidate = directory.appendingPathComponent(safe)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
