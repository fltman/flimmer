import Foundation

/// Lenient view over LLM-produced JSON: the analysis endpoints return "whatever the model
/// returned", so numbers may arrive as strings, arrays may be missing, and so on.
struct Loose: Sendable {
    let value: JSONValue?
    init(_ value: JSONValue?) { self.value = value }

    subscript(_ key: String) -> Loose { Loose(value?[key]) }

    var string: String? {
        switch value {
        case .string(let s): s.isEmpty ? nil : s
        case .number(let n): n == n.rounded() ? String(Int(n)) : String(n)
        case .bool(let b): b ? L("screenplayAnalysis.yes") : L("screenplayAnalysis.no")
        default: nil
        }
    }
    var text: String { string ?? "" }
    var double: Double? {
        switch value {
        case .number(let n): n
        case .string(let s): Double(s.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }
    var int: Int? { double.map { Int($0.rounded()) } }
    var bool: Bool? {
        switch value {
        case .bool(let b): b
        case .string(let s): ["true", "yes", "ja"].contains(s.lowercased())   // i18n:ok words the model may answer with, never shown
        case .number(let n): n != 0
        default: nil
        }
    }
    var array: [Loose] {
        if case .array(let a)? = value { return a.map(Loose.init) }
        return []
    }
    var strings: [String] { array.compactMap(\.string) }
    var ints: [Int] { array.compactMap(\.int) }
}

/// A result type built from loose JSON. Decoding never fails on shape, only on non-JSON.
public protocol LooseDecodable: Decodable, Sendable {
    init(loose: JSONValue)
}

extension LooseDecodable {
    public init(from decoder: Decoder) throws {
        self.init(loose: try JSONValue(from: decoder))
    }
}

/// A paid result that keeps the server's own JSON beside what was read from it: the
/// screenplay tools' memory writes that to disk and reads it again with `init(loose:)`, so what
/// is shown after a restart is read from the answer exactly as the first time (the space lens
/// joins fields as it reads them, and could not be written back from what it shows).
public protocol ServerJSONResult: LooseDecodable {
    var serverJSON: JSONValue { get }
}

// MARK: - Structure / characters / pacing (`/screenplay/analyze`)

public struct ScreenplayStructureAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Act: Sendable, Hashable { public var label, description: String; public var startScene, endScene: Int? }
    public struct Character: Sendable, Hashable {
        public var name: String
        public var lineCount, wordCount: Int?
        public var sceneAppearances: [Int]
        public var dialoguePercentage: Double?
    }
    public struct Pacing: Sendable, Hashable {
        public var sceneIndex: Int?
        public var sceneName: String
        public var lineCount: Int?
        public var dialogueRatio, actionRatio: Double?
    }
    public var acts: [Act]
    public var incitingIncident, midpoint, climax, resolution: String?
    public var characters: [Character]
    public var pacing: [Pacing]

    public init(loose json: JSONValue) {
        serverJSON = json
        let j = Loose(json), s = j["structure"]
        acts = s["acts"].array.map { Act(label: $0["label"].text, description: $0["description"].text,
                                          startScene: $0["startScene"].int, endScene: $0["endScene"].int) }
        incitingIncident = s["incitingIncident"].string
        midpoint = s["midpoint"].string
        climax = s["climax"].string
        resolution = s["resolution"].string
        characters = j["characters"].array.map {
            Character(name: $0["name"].text, lineCount: $0["lineCount"].int, wordCount: $0["wordCount"].int,
                      sceneAppearances: $0["sceneAppearances"].ints, dialoguePercentage: $0["dialoguePercentage"].double)
        }
        pacing = j["pacing"].array.map {
            Pacing(sceneIndex: $0["sceneIndex"].int, sceneName: $0["sceneName"].text, lineCount: $0["lineCount"].int,
                   dialogueRatio: $0["dialogueRatio"].double, actionRatio: $0["actionRatio"].double)
        }
    }
}

// MARK: - Arcs, relationships, voice, themes

public struct EmotionalArcsAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Point: Sendable, Hashable { public var scene, emotion: String; public var intensity: Double? }
    public struct Arc: Sendable, Hashable { public var name: String; public var points: [Point] }
    public var arcs: [Arc]

    public init(loose json: JSONValue) {
        serverJSON = json
        arcs = Loose(json)["arcs"].array.map { arc in
            Arc(name: arc["name"].text, points: arc["points"].array.map {
                Point(scene: $0["scene"].text, emotion: $0["emotion"].text, intensity: $0["intensity"].double)
            })
        }
    }
}

public struct RelationshipAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Relationship: Sendable, Hashable { public var from, to, type, description: String }
    public var characters: [String]
    public var relationships: [Relationship]

    public init(loose json: JSONValue) {
        serverJSON = json
        let j = Loose(json)
        characters = j["characters"].strings
        relationships = j["relationships"].array.map {
            Relationship(from: $0["from"].text, to: $0["to"].text, type: $0["type"].text, description: $0["description"].text)
        }
    }

    /// The app's label for the prompted relationship types (the model's own word for any other).
    public static func typeTitle(_ type: String) -> String {
        switch type.lowercased() {
        case "romantic": L("screenplayAnalysis.relation.romantic")
        case "antagonistic": L("screenplayAnalysis.relation.antagonistic")
        case "ally": L("screenplayAnalysis.relation.ally")
        case "mentor": L("screenplayAnalysis.relation.mentor")
        case "family": L("screenplayAnalysis.relation.family")
        case "rival": L("screenplayAnalysis.relation.rival")
        case "friend": L("screenplayAnalysis.relation.friend")
        case "colleague": L("screenplayAnalysis.relation.colleague")
        default: type
        }
    }
}

public struct DialogueVoiceAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Voice: Sendable, Hashable {
        public var name, vocabulary, tone, sample: String
        public var avgWordCount, distinctiveness: Double?
    }
    public struct Similarity: Sendable, Hashable { public var charA, charB, reason: String; public var similarity: Double? }
    public var characters: [Voice]
    public var similarities: [Similarity]
    public var overallScore: Double?
    public var suggestions: [String]

    public init(loose json: JSONValue) {
        serverJSON = json
        let j = Loose(json)
        characters = j["characters"].array.map {
            Voice(name: $0["name"].text, vocabulary: $0["vocabulary"].text, tone: $0["tone"].text, sample: $0["sample"].text,
                  avgWordCount: $0["avgWordCount"].double, distinctiveness: $0["distinctiveness"].double)
        }
        similarities = j["similarities"].array.map {
            Similarity(charA: $0["charA"].text, charB: $0["charB"].text, reason: $0["reason"].text, similarity: $0["similarity"].double)
        }
        overallScore = j["overallScore"].double
        suggestions = j["suggestions"].strings
    }
}

public struct ThemeAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Presence: Sendable, Hashable { public var scene, note: String; public var presence: Double? }
    public struct Theme: Sendable, Hashable { public var name: String; public var scenes: [Presence] }
    public var themes: [Theme]

    public init(loose json: JSONValue) {
        serverJSON = json
        themes = Loose(json)["themes"].array.map { t in
            Theme(name: t["name"].text, scenes: t["scenes"].array.map {
                Presence(scene: $0["scene"].text, note: $0["note"].text, presence: $0["presence"].double)
            })
        }
    }

    /// Scene labels in first-seen order across all themes (columns of a heat grid).
    public var sceneLabels: [String] {
        var seen = Set<String>(), out: [String] = []
        for t in themes { for s in t.scenes where seen.insert(s.scene).inserted { out.append(s.scene) } }
        return out
    }
}

// MARK: - Space lens

public struct SpaceLensAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Barrier: Sendable, Hashable { public var object, symbolism: String }
    public struct Threshold: Sendable, Hashable { public var description, crossedBy: String; public var crossed: Bool? }
    public struct Scene: Sendable, Hashable {
        public var sceneIndex: Int?
        public var sceneName, proximity, verticality, lightGeography, movement, subtextNote: String
        public var barriers: [Barrier]
        public var thresholds: [Threshold]
        public var spatialEnergy: Double?
    }
    public struct Callback: Sendable, Hashable { public var motif: String; public var variations: [String] }
    public struct ActProfile: Sendable, Hashable { public var act, profile, dominantProximity: String }
    public struct Diagnostic: Sendable, Hashable { public var severity, message: String; public var affectedScenes: [Int] }
    public var scenes: [Scene]
    public var visualCallbacks: [Callback]
    public var actSpatialProfile: [ActProfile]
    public var diagnostics: [Diagnostic]

    public init(loose json: JSONValue) {
        serverJSON = json
        let j = Loose(json)
        scenes = j["scenes"].array.map { s in
            let v = s["verticality"]
            let vert = [v["description"].string, v["highGround"].string.map { L("screenplayAnalysis.highGround", $0) }].compactMap { $0 }.joined(separator: " · ")
            return Scene(sceneIndex: s["sceneIndex"].int, sceneName: s["sceneName"].text, proximity: s["proximity"].text,
                         verticality: vert, lightGeography: s["lightGeography"].text, movement: s["movement"].text,
                         subtextNote: s["subtextNote"].text,
                         barriers: s["barriers"].array.map { Barrier(object: $0["object"].text, symbolism: $0["symbolism"].text) },
                         thresholds: s["thresholds"].array.map {
                             Threshold(description: $0["description"].text, crossedBy: $0["crossedBy"].text, crossed: $0["crossed"].bool)
                         },
                         spatialEnergy: s["spatialEnergy"].double)
        }
        visualCallbacks = j["visualCallbacks"].array.map { c in
            Callback(motif: c["motif"].text, variations: c["scenes"].array.map {
                [$0["sceneName"].string, $0["variation"].string].compactMap { $0 }.joined(separator: ": ")
            })
        }
        actSpatialProfile = j["actSpatialProfile"].array.map {
            ActProfile(act: $0["act"].text, profile: $0["profile"].text, dominantProximity: $0["dominantProximity"].text)
        }
        diagnostics = j["diagnostics"].array.map {
            Diagnostic(severity: $0["severity"].text, message: $0["message"].text, affectedScenes: $0["affectedScenes"].ints)
        }
    }
}

// MARK: - What if / genre

public struct WhatIfAnalysis: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Impact: Sendable, Hashable { public var area, description, severity: String }
    public var summary: String
    public var impacts: [Impact]

    public init(loose json: JSONValue) {
        serverJSON = json
        let j = Loose(json)
        summary = j["summary"].text
        impacts = j["impacts"].array.map { Impact(area: $0["area"].text, description: $0["description"].text, severity: $0["severity"].text.lowercased()) }
    }
}

public struct GenreComparison: ServerJSONResult {
    /// The answer as the server gave it (`ServerJSONResult`).
    public private(set) var serverJSON: JSONValue = .null
    public struct Film: Sendable, Hashable {
        public var title, notes: String
        /// As returned (often "85%" or 85); `similarityValue` parses it.
        public var similarity: String
        public var similarityValue: Double?
    }
    public var films: [Film]
    public var strengths: [String]
    public var gaps: [String]

    public init(loose json: JSONValue) {
        serverJSON = json
        let j = Loose(json)
        films = j["films"].array.map {
            Film(title: $0["title"].text, notes: $0["notes"].text, similarity: $0["similarity"].text, similarityValue: $0["similarity"].double)
        }
        strengths = j["strengths"].strings
        gaps = j["gaps"].strings
    }
}

// MARK: - Rewrite

public struct RewriteChatTurn: Codable, Sendable, Hashable, Identifiable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var id = UUID()
    public var role: Role
    public var content: String
    /// What Flimmer's checks held back of an answer (not sent back with the history).
    public var checked: AnswerChecked? = nil

    enum CodingKeys: String, CodingKey { case role, content }

    public init(role: Role, content: String, checked: AnswerChecked? = nil) {
        self.role = role
        self.content = content
        self.checked = checked
    }
}

// MARK: - API (all PAID: one LLM call each)

public enum ScreenplayAnalysisLimits {
    public static let content = 100_000
    public static let rewriteText = 10_000
    public static let instruction = 2_000
    public static let scenario = 2_000
    public static let rewriteChatScript = 200_000
    public static let rewriteChatMessage = 5_000
    public static let rewriteChatHistory = 20
}

public enum ScreenplayAnalysisError: Error, LocalizedError, Equatable {
    case empty
    case tooLong(limit: Int)

    public var errorDescription: String? {
        switch self {
        case .empty: L("error.screenplayAnalysis.empty")
        case .tooLong(let limit): L("error.screenplayAnalysis.tooLong", limit.formatted(.number.locale(Localization.locale)))
        }
    }
}

public extension APIClient {
    /// `clientRunId` is in the body only when given: `runId(_:)` gives it only to a server
    /// that keeps runs (an older one refuses the field).
    private struct ContentBody: Encodable { let content: String; var clientRunId: String? }

    /// The server keeps the screenplay tools' runs by the app's id (`ServerInfo.toolRunIds`). A yes
    /// is remembered for the client; a no is asked again next time, as `serverAsksBeforeListening`.
    func serverKeepsToolRuns() async -> Bool {
        if toolRunIdsKnown == true { return true }
        guard let account = try? await account() else { return false }
        let keeps = account.server?.toolRunIds == true
        if keeps { toolRunIdsKnown = true }
        return keeps
    }

    /// The id to send with a run: `clientRunId` for a server that keeps runs, else none.
    private func runId(_ clientRunId: String?) async -> String? {
        guard let clientRunId else { return nil }
        return await serverKeepsToolRuns() ? clientRunId : nil
    }

    /// What the server says of these runs (`GET …/screenplay/tool-runs?ids=`), by id: every one
    /// `.unknown` from a server that does not keep runs, or when it knows none of them (404). Nil
    /// when it could not be asked (no answer: try again later).
    func toolRunOutcomes(projectId: String, ids: [String]) async -> [String: ToolRunOutcome]? {
        guard !ids.isEmpty else { return [:] }
        let allUnknown = Dictionary(uniqueKeysWithValues: ids.map { ($0, ToolRunOutcome.unknown) })
        guard let account = try? await account() else { return nil }
        if account.server?.toolRunIds == true { toolRunIdsKnown = true }
        guard toolRunIdsKnown == true else { return allUnknown }
        struct Run: Decodable {
            let clientRunId: String
            let status: String
            let result: JSONValue?
            let error: JSONValue?
            let errorStatus: Int?
        }
        struct Answer: Decodable { let runs: [Run] }
        do {
            let answer: Answer = try await get("/api/projects/\(projectId)/screenplay/tool-runs", query: ["ids": ids.joined(separator: ",")])
            var out = allUnknown
            for run in answer.runs {
                switch run.status {
                case "done": out[run.clientRunId] = .done(run.result ?? .null)
                case "failed":
                    let data = (try? JSONEncoder().encode(run.error ?? .null)) ?? Data()
                    out[run.clientRunId] = .failed(APIClient.serverError(data, status: run.errorStatus ?? 500).localizedDescription)
                default: out[run.clientRunId] = .running
                }
            }
            return out
        } catch APIError.server(status: 404, _, _) {
            return allUnknown
        } catch {
            return nil
        }
    }

    private func checked(_ text: String, limit: Int) throws -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ScreenplayAnalysisError.empty }
        guard text.count <= limit else { throw ScreenplayAnalysisError.tooLong(limit: limit) }
        return text
    }

    /// **Paid.** Acts, turning points, character stats and pacing.
    func analyzeScreenplay(projectId: String, content: String, clientRunId: String? = nil) async throws -> ScreenplayStructureAnalysis {
        try await post("/api/projects/\(projectId)/screenplay/analyze",
                       ContentBody(content: checked(content, limit: ScreenplayAnalysisLimits.content), clientRunId: await runId(clientRunId)))
    }

    /// **Paid.**
    func analyzeArcs(projectId: String, content: String, clientRunId: String? = nil) async throws -> EmotionalArcsAnalysis {
        try await post("/api/projects/\(projectId)/screenplay/analyze-arcs",
                       ContentBody(content: checked(content, limit: ScreenplayAnalysisLimits.content), clientRunId: await runId(clientRunId)))
    }

    /// **Paid.**
    func analyzeRelationships(projectId: String, content: String, clientRunId: String? = nil) async throws -> RelationshipAnalysis {
        try await post("/api/projects/\(projectId)/screenplay/analyze-relationships",
                       ContentBody(content: checked(content, limit: ScreenplayAnalysisLimits.content), clientRunId: await runId(clientRunId)))
    }

    /// **Paid.**
    func analyzeDialogueVoice(projectId: String, content: String, clientRunId: String? = nil) async throws -> DialogueVoiceAnalysis {
        try await post("/api/projects/\(projectId)/screenplay/analyze-dialogue-voice",
                       ContentBody(content: checked(content, limit: ScreenplayAnalysisLimits.content), clientRunId: await runId(clientRunId)))
    }

    /// **Paid.**
    func analyzeThemes(projectId: String, content: String, clientRunId: String? = nil) async throws -> ThemeAnalysis {
        try await post("/api/projects/\(projectId)/screenplay/analyze-themes",
                       ContentBody(content: checked(content, limit: ScreenplayAnalysisLimits.content), clientRunId: await runId(clientRunId)))
    }

    /// **Paid** (larger model budget, up to 5 min).
    func analyzeSpaceLens(projectId: String, content: String, clientRunId: String? = nil) async throws -> SpaceLensAnalysis {
        try await post("/api/projects/\(projectId)/screenplay/analyze-space-lens",
                       ContentBody(content: checked(content, limit: ScreenplayAnalysisLimits.content), clientRunId: await runId(clientRunId)))
    }

    /// **Paid.**
    func whatIf(projectId: String, content: String, scenario: String, clientRunId: String? = nil) async throws -> WhatIfAnalysis {
        struct Body: Encodable { let content: String; let scenario: String; let clientRunId: String? }
        return try await post("/api/projects/\(projectId)/screenplay/what-if",
                              Body(content: checked(content, limit: ScreenplayAnalysisLimits.content),
                                   scenario: checked(scenario, limit: ScreenplayAnalysisLimits.scenario), clientRunId: await runId(clientRunId)))
    }

    /// **Paid.** `genre` nil lets the model infer it.
    func compareGenre(projectId: String, content: String, genre: String?, clientRunId: String? = nil) async throws -> GenreComparison {
        struct Body: Encodable { let content: String; let genre: String?; let clientRunId: String? }
        let g = genre?.trimmingCharacters(in: .whitespaces)
        return try await post("/api/projects/\(projectId)/screenplay/compare-genre",
                              Body(content: checked(content, limit: ScreenplayAnalysisLimits.content), genre: g?.isEmpty == false ? g : nil,
                                   clientRunId: await runId(clientRunId)))
    }

    /// **Paid.** Rewrites a passage; the server falls back to the input text.
    func rewriteScreenplay(projectId: String, text: String, instruction: String, clientRunId: String? = nil) async throws -> String {
        struct Body: Encodable { let text: String; let instruction: String; let clientRunId: String? }
        struct R: Decodable { let rewritten: String? }
        let r: R = try await post("/api/projects/\(projectId)/screenplay/rewrite",
                                  Body(text: checked(text, limit: ScreenplayAnalysisLimits.rewriteText),
                                       instruction: checked(instruction, limit: ScreenplayAnalysisLimits.instruction), clientRunId: await runId(clientRunId)))
        return r.rewritten ?? text
    }

    /// **Paid** (resends the whole script each turn). Stateless: pass the prior turns; the
    /// last 20 are sent. Rewritten parts come back in ```screenplay fences.
    func rewriteChat(projectId: String, scriptContent: String, userMessage: String, history: [RewriteChatTurn]) async throws -> String {
        try await rewriteChatTurn(projectId: projectId, scriptContent: scriptContent, userMessage: userMessage, history: history).content
    }

    /// The same, as a turn: the answer as checked (figures it could not find and claims of
    /// changes are held back on the server) and what was held back. `facts`: the app's own
    /// figures (AssistantFacts), which the answer may use.
    func rewriteChatTurn(projectId: String, scriptContent: String, userMessage: String, history: [RewriteChatTurn],
                         facts: AssistantFacts? = nil, clientRunId: String? = nil) async throws -> RewriteChatTurn {
        struct Body: Encodable { let scriptContent: String; let userMessage: String; let conversationHistory: [RewriteChatTurn]; let facts: AssistantFacts?; let clientRunId: String? }
        struct R: Decodable { let message: String; let withheld: WithheldCounts? }
        guard scriptContent.count <= ScreenplayAnalysisLimits.rewriteChatScript else {
            throw ScreenplayAnalysisError.tooLong(limit: ScreenplayAnalysisLimits.rewriteChatScript)
        }
        let r: R = try await post("/api/projects/\(projectId)/screenplay/rewrite-chat",
                                  Body(scriptContent: scriptContent,
                                       userMessage: checked(userMessage, limit: ScreenplayAnalysisLimits.rewriteChatMessage),
                                       conversationHistory: Array(history.suffix(ScreenplayAnalysisLimits.rewriteChatHistory)), facts: facts,
                                       clientRunId: await runId(clientRunId)))
        return RewriteChatTurn(role: .assistant, content: r.message, checked: AnswerChecked.decoded(withheld: r.withheld, summaryWithheld: false))
    }
}

// MARK: - Space lens chart

public extension SpaceLensAnalysis {
    /// The prompted proximities from closest to farthest (the chart's legend order).
    static let proximities = ["claustrophobic", "intimate", "neutral", "distant", "isolated"]

    /// The app's label for a proximity; an unknown value is shown as it came.
    static func proximityTitle(_ proximity: String) -> String {
        switch proximity.lowercased() {
        case "claustrophobic": L("screenplayAnalysis.proximity.claustrophobic")
        case "intimate": L("screenplayAnalysis.proximity.intimate")
        case "neutral": L("screenplayAnalysis.proximity.neutral")
        case "distant": L("screenplayAnalysis.proximity.distant")
        case "isolated": L("screenplayAnalysis.proximity.isolated")
        case "": L("screenplayAnalysis.proximity.unknown")
        default: proximity
        }
    }

    /// One bar per scene with a spatial energy (0–10), in scene order.
    struct EnergyBar: Sendable, Hashable, Identifiable {
        /// Position in `scenes`.
        public var id: Int
        public var label: String
        public var energy: Double
        public var proximity: String
    }

    var energyBars: [EnergyBar] {
        scenes.enumerated().compactMap { i, s in
            guard let e = s.spatialEnergy else { return nil }
            return EnergyBar(id: i, label: s.sceneName.isEmpty ? L("screenplayAnalysis.scene", Localization.number(Double(i + 1))) : s.sceneName,
                             energy: min(max(e, 0), 10), proximity: s.proximity.lowercased())
        }
    }
}

public extension RewriteChatTurn {
    /// The Dramaturg chat's answer as the server's JSON has it (`{ message, withheld }`, the `data`
    /// of `POST …/rewrite-chat`): a reply fetched from the server later. Nil when it is not one.
    static func reply(fromServer data: JSONValue) -> RewriteChatTurn? {
        guard let message = data["message"]?.stringValue else { return nil }
        let withheld = data["withheld"].map { WithheldCounts(numbers: $0["numbers"]?.doubleValue.map { Int($0) }, claims: $0["claims"]?.doubleValue.map { Int($0) }) }
        return RewriteChatTurn(role: .assistant, content: message, checked: AnswerChecked.decoded(withheld: withheld, summaryWithheld: false))
    }
}
