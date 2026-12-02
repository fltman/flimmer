import Foundation

/// A full `scripts` row (the list in `Screenplay.swift` decodes only the header fields).
public struct ScriptDocument: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var storyId: String?
    public var name: String
    public var content: String
    public var format: String
    public var screenplayJson: JSONValue?
    public var createdAt: Date
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey { case id, projectId, storyId, name, content, format, screenplayJson, createdAt, updatedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        projectId = try c.decode(String.self, forKey: .projectId)
        storyId = try c.decodeIfPresent(String.self, forKey: .storyId)
        name = try c.decode(String.self, forKey: .name)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? "plain"
        screenplayJson = try c.decodeIfPresent(JSONValue.self, forKey: .screenplayJson)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    /// Editor blocks: TipTap JSON when present, else the text parsed as Fountain.
    public var blocks: [ScreenplayBlock] {
        if let json = screenplayJson, let blocks = ScreenplayJSON.blocks(from: json), !blocks.isEmpty { return blocks }
        return ScreenplayText.blocks(fromFountain: content)
    }
}

/// A script file as the import reads it (`POST /scripts/:s/import/preview`). Reading it writes
/// nothing: the question before an import shows this, and Cancel has nothing to undo.
public struct ScriptImportPreview: Decodable, Sendable, Hashable {
    public var filename: String
    public var content: String
    public var format: String
    /// The editor's document the server makes of the file (nil when it could not make one).
    public var screenplayJson: JSONValue?

    enum CodingKeys: String, CodingKey { case filename, content, format, screenplayJson }

    public init(filename: String, content: String, format: String, screenplayJson: JSONValue? = nil) {
        self.filename = filename
        self.content = content
        self.format = format
        self.screenplayJson = screenplayJson
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? ""
        content = try c.decode(String.self, forKey: .content)
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? "plain"
        screenplayJson = try c.decodeIfPresent(JSONValue.self, forKey: .screenplayJson)
    }

    /// The FILE as editor blocks: the server's document of it, else its text parsed as Fountain.
    /// (Never the screenplay's stored document: the import used to propose `ScriptDocument.blocks`
    /// of the row, whose `screenplayJson` was the old text, so the question showed "+0 −0".)
    public var blocks: [ScreenplayBlock] {
        if let json = screenplayJson, let blocks = ScreenplayJSON.blocks(from: json), !blocks.isEmpty { return blocks }
        return ScreenplayText.blocks(fromFountain: content)
    }
}

/// AI breakdown of a script (`script_breakdowns`).
public struct ScriptBreakdown: Codable, Sendable, Identifiable, Hashable {
    public struct Element: Codable, Sendable, Hashable {
        public var name: String
        public var description: String
        public var timeOfDay: String?
        public var sceneAppearances: [Int]

        public init(name: String, description: String = "", timeOfDay: String? = nil, sceneAppearances: [Int] = []) {
            self.name = name
            self.description = description
            self.timeOfDay = timeOfDay
            self.sceneAppearances = sceneAppearances
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            description = (try? c.decode(String.self, forKey: .description)) ?? ""
            timeOfDay = try? c.decodeIfPresent(String.self, forKey: .timeOfDay)
            sceneAppearances = (try? c.decode([Int].self, forKey: .sceneAppearances))
                ?? ((try? c.decode([Double].self, forKey: .sceneAppearances))?.map { Int($0) } ?? [])
        }
    }

    public struct Line: Codable, Sendable, Hashable {
        public var character: String
        public var line: String
        public var direction: String?

        public init(character: String, line: String, direction: String? = nil) {
            self.character = character
            self.line = line
            self.direction = direction
        }
    }

    public struct Scene: Codable, Sendable, Hashable {
        public var heading: String
        public var description: String
        public var locationName: String
        public var timeOfDay: String?
        public var charactersPresent: [String]
        public var dialogue: [Line]
        public var actionNotes: String?

        public init(heading: String, description: String = "", locationName: String = "", timeOfDay: String? = nil,
                    charactersPresent: [String] = [], dialogue: [Line] = [], actionNotes: String? = nil) {
            self.heading = heading
            self.description = description
            self.locationName = locationName
            self.timeOfDay = timeOfDay
            self.charactersPresent = charactersPresent
            self.dialogue = dialogue
            self.actionNotes = actionNotes
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            heading = (try? c.decode(String.self, forKey: .heading)) ?? ""
            description = (try? c.decode(String.self, forKey: .description)) ?? ""
            locationName = (try? c.decode(String.self, forKey: .locationName)) ?? ""
            timeOfDay = try? c.decodeIfPresent(String.self, forKey: .timeOfDay)
            charactersPresent = (try? c.decode([String].self, forKey: .charactersPresent)) ?? []
            dialogue = (try? c.decode([Line].self, forKey: .dialogue)) ?? []
            actionNotes = try? c.decodeIfPresent(String.self, forKey: .actionNotes)
        }
    }

    public struct Content: Codable, Sendable, Hashable {
        public var characters: [Element]
        public var locations: [Element]
        public var props: [Element]
        public var scenes: [Scene]

        public init(characters: [Element] = [], locations: [Element] = [], props: [Element] = [], scenes: [Scene] = []) {
            self.characters = characters
            self.locations = locations
            self.props = props
            self.scenes = scenes
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            characters = (try? c.decode([Element].self, forKey: .characters)) ?? []
            locations = (try? c.decode([Element].self, forKey: .locations)) ?? []
            props = (try? c.decode([Element].self, forKey: .props)) ?? []
            scenes = (try? c.decode([Scene].self, forKey: .scenes)) ?? []
        }
    }

    public var id: String
    public var scriptId: String
    public var projectId: String
    public var status: String
    public var appliedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var breakdown: Content

    public var isApplied: Bool { status == "applied" }

    enum CodingKeys: String, CodingKey { case id, scriptId, projectId, status, appliedAt, createdAt, updatedAt, breakdown }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        scriptId = try c.decode(String.self, forKey: .scriptId)
        projectId = try c.decode(String.self, forKey: .projectId)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "draft"
        appliedAt = try c.decodeIfPresent(Date.self, forKey: .appliedAt)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        breakdown = (try? c.decodeIfPresent(Content.self, forKey: .breakdown)) ?? Content()
    }
}

// MARK: Editing helpers

public extension ScriptBreakdown.Element {
    /// One-based, comma-separated scene numbers ("1, 3") for editing `sceneAppearances`.
    var scenesText: String { sceneAppearances.map { String($0 + 1) }.joined(separator: ", ") }

    /// Parses "1, 3" back to zero-based indices (sorted, unique; junk and 0 ignored).
    static func parseScenes(_ text: String) -> [Int] {
        let numbers = text.split(whereSeparator: { ",; ".contains($0) }).compactMap { Int($0) }.filter { $0 > 0 }
        return Array(Set(numbers)).sorted().map { $0 - 1 }
    }
}

public extension ScriptBreakdown.Content {
    /// Names trimmed and rows without a name dropped (what Save sends; apply matches by name).
    var cleaned: Self {
        func clean(_ items: [ScriptBreakdown.Element]) -> [ScriptBreakdown.Element] {
            items.compactMap { e in
                var e = e
                e.name = e.name.trimmingCharacters(in: .whitespacesAndNewlines)
                e.description = e.description.trimmingCharacters(in: .whitespacesAndNewlines)
                if let t = e.timeOfDay?.trimmingCharacters(in: .whitespaces) { e.timeOfDay = t.isEmpty ? nil : t }
                return e.name.isEmpty ? nil : e
            }
        }
        var c = self
        c.characters = clean(characters)
        c.locations = clean(locations)
        c.props = clean(props)
        return c
    }
}

/// What to create from a breakdown. `nil` selections mean "all" (server default).
public struct BreakdownApplySelection: Encodable, Sendable, Hashable {
    public var selectedCharacters: [String]?
    public var selectedLocations: [String]?
    public var selectedProps: [String]?
    public var selectedSceneIndices: [Int]?
    /// Scenes and shots are only created when a story is given.
    public var storyId: String?

    public init(selectedCharacters: [String]? = nil, selectedLocations: [String]? = nil, selectedProps: [String]? = nil,
                selectedSceneIndices: [Int]? = nil, storyId: String? = nil) {
        self.selectedCharacters = selectedCharacters
        self.selectedLocations = selectedLocations
        self.selectedProps = selectedProps
        self.selectedSceneIndices = selectedSceneIndices
        self.storyId = storyId
    }
}

public struct BreakdownApplyResult: Decodable, Sendable, Hashable {
    public struct Created: Decodable, Sendable, Hashable { public var characters, locations, props, scenes, shots: Int }
    public var success: Bool
    public var created: Created
}

/// The server has no "list breakdowns for script" endpoint, so the client remembers the ids
/// it created (newest first), per script.
public struct BreakdownHistory: Sendable {
    private let defaultsSuite: String?

    public init(suiteName: String? = nil) { defaultsSuite = suiteName }

    private var defaults: UserDefaults { defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }
    private func key(_ scriptId: String) -> String { "spark.breakdowns.\(scriptId)" }

    public func ids(scriptId: String) -> [String] { defaults.stringArray(forKey: key(scriptId)) ?? [] }

    public func remember(_ id: String, scriptId: String) {
        let list = [id] + ids(scriptId: scriptId).filter { $0 != id }
        defaults.set(Array(list.prefix(50)), forKey: key(scriptId))
    }

    public func forget(_ id: String, scriptId: String) {
        defaults.set(ids(scriptId: scriptId).filter { $0 != id }, forKey: key(scriptId))
    }
}

// MARK: - API

public extension APIClient {
    /// Formats `POST /scripts/:s/import` really parses. PDF is accepted by the server but read
    /// as UTF-8 text (garbage), so it is not offered.
    static let scriptImportTypes: [String: String] = [
        "fountain": "text/plain", "txt": "text/plain", "fdx": "application/xml",
    ]
    static let scriptImportMaxBytes = 10 << 20

    /// Full rows (content, format, TipTap JSON), newest first.
    func scriptDocuments(projectId: String) async throws -> [ScriptDocument] {
        try await get("/api/projects/\(projectId)/scripts")
    }

    func createScriptDocument(projectId: String, name: String, content: String = "", format: String = "plain") async throws -> ScriptDocument {
        struct Body: Encodable { let name: String; let content: String; let format: String }
        return try await post("/api/projects/\(projectId)/scripts", Body(name: name, content: content, format: format))
    }

    func renameScript(_ id: String, name: String) async throws -> ScriptDocument {
        struct Body: Encodable { let name: String }
        return try await patch("/api/scripts/\(id)", Body(name: name))
    }

    func deleteScript(_ id: String) async throws {
        try await delete("/api/scripts/\(id)")
    }

    /// Reads a .fountain/.txt/.fdx file as the import would, and WRITES NOTHING: the question
    /// before an import is built from this (`ScriptImportPreview.blocks`), and its yes goes
    /// through the screenplay session (`replaceAllSavingVersion`). A server from before this
    /// endpoint answers 404, and nothing is written there either.
    func previewScriptImport(_ scriptId: String, file: URL) async throws -> ScriptImportPreview {
        try checkScriptImportFile(file)
        return try await uploadMultipart(path: "/api/scripts/\(scriptId)/import/preview", fileField: "file", files: [file],
                                         fields: [:], allowedTypes: Self.scriptImportTypes)
    }

    /// Imports a .fountain/.txt/.fdx file at once, without a question (agents, scripts): the
    /// server saves the text before as the version "Före import av <file> <time>" and puts the
    /// file's text in `content`, `screenplayJson` and the open document. Flimmer's own import asks
    /// first (`previewScriptImport`) and is not this.
    func importScript(_ scriptId: String, file: URL) async throws -> ScriptDocument {
        try checkScriptImportFile(file)
        return try await uploadMultipart(path: "/api/scripts/\(scriptId)/import", fileField: "file", files: [file],
                                         fields: [:], allowedTypes: Self.scriptImportTypes)
    }

    private func checkScriptImportFile(_ file: URL) throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.scriptImportMaxBytes else { throw ScreenplayToolError.fileTooLarge(file.lastPathComponent, maxMB: 10) }
        guard Self.scriptImportTypes[file.pathExtension.lowercased()] != nil else {
            throw ScreenplayToolError.unsupportedFile(file.lastPathComponent, allowed: "Fountain, TXT, Final Draft (FDX)")
        }
    }

    /// **Paid** (one LLM call, up to 5 min). Creates a new breakdown row every time.
    func generateBreakdown(scriptId: String) async throws -> ScriptBreakdown {
        try await post("/api/scripts/\(scriptId)/breakdown")
    }

    func breakdown(_ id: String) async throws -> ScriptBreakdown {
        try await get("/api/breakdowns/\(id)")
    }

    /// Replaces the whole breakdown JSON (e.g. after editing names).
    func updateBreakdown(_ id: String, content: ScriptBreakdown.Content) async throws -> ScriptBreakdown {
        struct Body: Encodable { let breakdown: ScriptBreakdown.Content }
        return try await patch("/api/breakdowns/\(id)", Body(breakdown: content))
    }

    /// Free. Creates library entities (deduped by name) and, with a story, scenes + shots.
    /// Not idempotent: applying twice duplicates scenes.
    func applyBreakdown(_ id: String, selection: BreakdownApplySelection) async throws -> BreakdownApplyResult {
        try await post("/api/breakdowns/\(id)/apply", selection)
    }
}
