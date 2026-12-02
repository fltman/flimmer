import Foundation

/// A suggested action from the copilot. The server never runs these; the client does, when
/// the user clicks. Unknown types are kept so the UI can show them as disabled.
public enum CopilotAction: Decodable, Sendable, Hashable {
    case generateImage(prompt: String)
    case generateVideo(prompt: String)
    case createScene(name: String)
    case createShot(sceneId: String, description: String)
    case addStickyNote(text: String, color: String?)
    case switchView(String)
    case suggestPrompt(String)
    case extractPalette(imageURL: String)
    /// Open one of the tools: script_writer, voiceover, palette, suggestions, search, export, shortcuts.
    case openPanel(String)
    /// Open the AI shot suggestions (the analysis itself is paid and stays a click of its own).
    case analyzeStoryboard
    /// A path in the web app; nothing in Flimmer corresponds to it.
    case navigate(path: String)
    case autoLayout(layout: String)
    /// A tool of a sibling app (Jämmer) that Flimmer runs on this Mac (the series' shared rules). The
    /// server stopped its tool loop here; the results go back with `copilotChat(toolResults:)`.
    case siblingCall(id: String, tool: String, args: [String: JSONValue])
    /// The listening tool was refused because the workspace has not allowed sound to be sent
    /// to a cloud model. Nothing was sent; the panel shows the question (`AudioConsentQuestion`).
    case audioConsentRequired(AudioConsentRequest)
    /// The Copilot wants to listen to a segment of a clip: the panel asks the user about this
    /// call (`PaidAction.audioAnalysis`) and answers with the decision (`AudioAnalysisRequest.toolResult`).
    case audioAnalysisRequest(AudioAnalysisRequest)
    /// What Flimmer's checks held back of the reply (server `answer_checked`): sentences with a
    /// figure it could not find, claims of something not done, or the whole summary when nothing
    /// the model planned was done. Not a button: the panel says it in its own words.
    case answerChecked(AnswerChecked)
    case other(type: String)

    enum Keys: String, CodingKey {
        case type, prompt, name, sceneId, description, text, color, view, imageUrl, panel, path, layout, id, tool, args
        case service, model, modelProvider, paidBy, workspaceId, canAllow
        case ready, trackId, clipName, startTime, endTime, seconds, price
        case numbers, claims, summaryWithheld
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: .type)
        func s(_ k: Keys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
        switch type {
        case "generate_image": self = .generateImage(prompt: s(.prompt))
        case "generate_video": self = .generateVideo(prompt: s(.prompt))
        case "create_scene": self = .createScene(name: s(.name))
        case "create_shot": self = .createShot(sceneId: s(.sceneId), description: s(.description))
        case "add_sticky_note": self = .addStickyNote(text: s(.text), color: try? c.decode(String.self, forKey: .color))
        case "switch_view": self = .switchView(s(.view))
        case "suggest_prompt": self = .suggestPrompt(s(.prompt))
        case "extract_palette": self = .extractPalette(imageURL: s(.imageUrl))
        case "open_panel": self = .openPanel(s(.panel))
        case "analyze_storyboard": self = .analyzeStoryboard
        case "navigate": self = .navigate(path: s(.path))
        case "auto_layout": self = .autoLayout(layout: s(.layout))
        case "sibling_call":
            let args = (try? c.decode([String: JSONValue].self, forKey: .args)) ?? [:]
            self = .siblingCall(id: s(.id), tool: s(.tool), args: args)
        case "audio_consent_required":
            // Anything left out reads as the careful answer: this user cannot say yes here.
            self = .audioConsentRequired(AudioConsentRequest(
                service: s(.service), model: s(.model), modelProvider: s(.modelProvider), paidBy: s(.paidBy),
                workspaceId: try? c.decode(String.self, forKey: .workspaceId),
                canAllow: (try? c.decode(Bool.self, forKey: .canAllow)) ?? false))
        case "audio_analysis_request":
            func d(_ k: Keys) -> Double { (try? c.decode(Double.self, forKey: k)) ?? 0 }
            self = .audioAnalysisRequest(AudioAnalysisRequest(
                id: s(.id), args: (try? c.decode([String: JSONValue].self, forKey: .args)) ?? [:],
                ready: (try? c.decode(Bool.self, forKey: .ready)) ?? true, trackId: s(.trackId), clipName: s(.clipName),
                startTime: d(.startTime), endTime: d(.endTime), seconds: d(.seconds), service: s(.service), model: s(.model),
                modelProvider: s(.modelProvider), paidBy: s(.paidBy), price: try? c.decode(ListedPrice.self, forKey: .price)))
        case "answer_checked":
            self = .answerChecked(AnswerChecked(numbers: (try? c.decode(Int.self, forKey: .numbers)) ?? 0,
                                                claims: (try? c.decode(Int.self, forKey: .claims)) ?? 0,
                                                summaryWithheld: (try? c.decode(Bool.self, forKey: .summaryWithheld)) ?? false))
        default: self = .other(type: type)
        }
    }

    public var title: String {
        switch self {
        case .generateImage(let p): L("copilot.action.generateImage", p)
        case .generateVideo(let p): L("copilot.action.generateVideo", p)
        case .createScene(let n): L("copilot.action.createScene", n)
        case .createShot(_, let d): L("copilot.action.createShot", d)
        case .addStickyNote(let t, _): L("copilot.action.addStickyNote", t)
        case .switchView(let v): L("copilot.action.switchView", v)
        case .suggestPrompt(let p): L("copilot.action.suggestPrompt", p)
        case .extractPalette: L("copilot.action.extractPalette")
        case .openPanel(let panel):
            switch panel {
            case "script_writer": L("copilot.action.openScreenplay")
            case "voiceover": L("copilot.action.openVoiceover")
            case "palette": L("copilot.action.openPalette")
            case "suggestions": L("copilot.action.openSuggestions")
            case "search": L("copilot.action.openSearch")
            case "export": L("copilot.action.openExport")
            default: L("copilot.action.openPanel", panel)
            }
        case .analyzeStoryboard: L("copilot.action.openSuggestions")
        case .navigate(let path): L("copilot.action.navigate", path)
        case .autoLayout(let layout): L("copilot.action.autoLayout", layout)
        case .siblingCall(_, let tool, _): SiblingCallDescription.title(tool: tool)
        case .audioConsentRequired: AudioConsentTexts.questionTitle
        case .audioAnalysisRequest(let r): L("copilot.action.audioAnalysis", r.clipName)
        case .answerChecked: ""
        case .other(let t): t
        }
    }

    /// The command in Flimmer's catalogue (`WorkflowCommand` raw value) that carries out an
    /// `open_panel` / `analyze_storyboard` action; nil when there is none.
    public var commandName: String? {
        switch self {
        case .openPanel(let panel):
            switch panel {
            case "script_writer": "modeScreenplay"
            case "voiceover": "voiceover"
            case "palette": "lookDev"
            case "suggestions": "suggestions"
            case "search": "assetSearch"
            case "export": "exportPresets"
            default: nil
            }
        case .analyzeStoryboard: "suggestions"
        default: nil
        }
    }

    /// False for actions Flimmer cannot carry out (web paths, panels without a counterpart,
    /// types it does not know). Those are not shown at all rather than as dead buttons.
    public var isSupported: Bool {
        return switch self {
        case .openPanel, .analyzeStoryboard: commandName != nil
        case .navigate, .autoLayout, .other: false
        // Run together, from the sibling card above the buttons.
        case .siblingCall: false
        // Shown as a question of its own, not as a suggestion button.
        case .audioConsentRequired: false
        // Asked about by the panel as the reply arrives, never a button.
        case .audioAnalysisRequest: false
        // Said as a line of its own (`AnswerChecked.notice`).
        case .answerChecked: false
        default: true
        }
    }

    /// Image/video generation costs money; the UI only pre-fills the prompt bar for those.
    public var isPaid: Bool {
        switch self { case .generateImage, .generateVideo: true; default: false }
    }
}

public struct CopilotMessage: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var role: String
    public var content: String
    public var actions: [CopilotAction]
    public var executedActions: [Int]
    /// The actions the user's message did not ask for (server `proposal: true`): shown as a
    /// proposal with "Gör det" / "Låt bli" instead of as a plain button.
    public var proposals: Set<Int>
    /// When the server saved the turn (its history says; nil for a turn not read from it).
    public var timestamp: Date?
    /// The app's id of the turn: the same on the question and on its reply. Nil for a
    /// turn from before that, or from a server that does not keep it.
    public var clientTurnId: String?

    enum CodingKeys: String, CodingKey { case id, role, content, actions, executedActions, timestamp, clientTurnId }
    public init(id: String = UUID().uuidString, role: String, content: String, actions: [CopilotAction] = [], executedActions: [Int] = [],
                proposals: Set<Int> = [], timestamp: Date? = nil, clientTurnId: String? = nil) {
        self.id = id; self.role = role; self.content = content; self.actions = actions; self.executedActions = executedActions
        self.proposals = proposals
        self.timestamp = timestamp
        self.clientTurnId = clientTurnId
    }

    /// The server writes times with fractional seconds and a zone ("2026-11-25T10:00:00.000Z").
    static func serverDate(_ text: String) -> Date? {
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        actions = (try? c.decode([CopilotAction].self, forKey: .actions)) ?? []
        executedActions = (try? c.decode([Int].self, forKey: .executedActions)) ?? []
        proposals = CopilotActionFlags.proposals((try? c.decode([CopilotActionFlags].self, forKey: .actions)) ?? [])
        timestamp = (try? c.decode(String.self, forKey: .timestamp)).flatMap(Self.serverDate)
        clientTurnId = try? c.decodeIfPresent(String.self, forKey: .clientTurnId)
    }

    /// What the checks held back of this reply, if anything.
    public var answerChecked: AnswerChecked? {
        for action in actions { if case .answerChecked(let checked) = action { return checked } }
        return nil
    }

    /// Whether the action at `index` is a proposal (the user did not ask for it).
    public func isProposal(_ index: Int) -> Bool { proposals.contains(index) }
}

/// The flag an action carries beside its type: `proposal` (services/text/asked.ts on the server).
struct CopilotActionFlags: Decodable {
    let proposal: Bool?
    static func proposals(_ flags: [CopilotActionFlags]) -> Set<Int> {
        Set(flags.enumerated().compactMap { $0.element.proposal == true ? $0.offset : nil })
    }
}

/// What Flimmer's checks held back of an assistant's answer, said in Flimmer's own words
/// (`StatusLabel(.info, …)`): the same for the Copilot, the AI writer and the dramaturg.
public struct AnswerChecked: Sendable, Hashable, Codable {
    public var numbers: Int
    public var claims: Int
    public var summaryWithheld: Bool
    public init(numbers: Int = 0, claims: Int = 0, summaryWithheld: Bool = false) {
        self.numbers = numbers; self.claims = claims; self.summaryWithheld = summaryWithheld
    }

    public var isEmpty: Bool { numbers == 0 && claims == 0 && !summaryWithheld }

    /// The lines to show, in order; empty when nothing was held back.
    public var notices: [String] {
        var lines: [String] = []
        if summaryWithheld { lines.append(L("assistant.summaryWithheld")) }
        if numbers > 0 { lines.append(L("assistant.numbersWithheld", count: numbers)) }
        if claims > 0 { lines.append(L("assistant.claimsWithheld", count: claims)) }
        return lines
    }
}

/// Short Swedish titles for sibling calls ("Jämmer: echo").
public enum SiblingCallDescription {
    public static func title(tool: String) -> String {
        let parts = tool.split(separator: "_", maxSplits: 1).map(String.init)
        guard parts.count == 2, let sibling = Sibling.named(slug: parts[0]) else { return tool }
        return "\(sibling.displayName): \(parts[1].replacingOccurrences(of: "_", with: " "))"
    }
}

/// The audio clip selected on the timeline, which sibling tools act on.
public struct CopilotAudioClip: Encodable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var duration: Double
    public var timelineOffset: Double
    public var linkedShotId: String?

    public init(_ track: AudioTrack, start: Double? = nil) {
        id = track.id
        name = track.originalName
        duration = track.playLength
        timelineOffset = max(0, start ?? track.timelineOffset)
        linkedShotId = track.linkedShotId
    }
}

/// The episode the Copilot's context names: its title, and its story when it is one.
public struct CopilotEpisode: Encodable, Sendable, Equatable {
    public var title: String
    public var storyId: String?
    public init(_ episode: CoverEpisode) {
        title = episode.title
        storyId = episode.storyId
    }
}

public struct CopilotContext: Encodable, Sendable {
    public var projectId: String
    public var projectName: String?
    public var activeSceneId: String?
    public var activeSceneName: String?
    public var selectedNodeIds: [String]
    public var viewMode: String?
    public var shotCount: Int?
    public var sceneCount: Int?
    public var selectedAudioClip: CopilotAudioClip?
    /// "Det här avsnittet" (the selected story, else the project): what a cover is made for.
    public var episode: CopilotEpisode?
    /// What the app measured (lengths, starts, counts, pages): the figures an answer may use.
    public var facts: AssistantFacts?
    public init(projectId: String, projectName: String?, activeSceneId: String?, activeSceneName: String?,
                selectedNodeIds: [String], viewMode: String?, shotCount: Int?, sceneCount: Int?,
                selectedAudioClip: CopilotAudioClip? = nil, episode: CopilotEpisode? = nil, facts: AssistantFacts? = nil) {
        self.projectId = projectId; self.projectName = projectName; self.activeSceneId = activeSceneId
        self.activeSceneName = activeSceneName; self.selectedNodeIds = selectedNodeIds; self.viewMode = viewMode
        self.shotCount = shotCount; self.sceneCount = sceneCount; self.selectedAudioClip = selectedAudioClip
        self.episode = episode
        self.facts = facts
    }
}

/// One page of the Copilot's history, newest first on the server, here oldest first
/// as the window shows it. `nextCursor`: the id to read the next older page with, nil at the start.
public struct CopilotHistoryPage: Sendable, Equatable {
    public var messages: [CopilotMessage]
    public var nextCursor: String?
    public init(messages: [CopilotMessage], nextCursor: String?) { self.messages = messages; self.nextCursor = nextCursor }
}

/// What the chat answered: the reply, and (from a server that keeps turn ids) the server's id of
/// the question and the reply, and whether it was the kept turn answered again.
public struct CopilotChatAnswer: Sendable {
    public var reply: CopilotMessage
    public var userTurnId: String?
    public var clientTurnId: String?
    public var replayed: Bool
}

public extension APIClient {
    /// The history as an older server gives it (and as a new one does without a query): the
    /// oldest 100 turns, oldest first.
    func copilotHistory(projectId: String) async throws -> [CopilotMessage] {
        try await get("/api/projects/\(projectId)/copilot/history")
    }

    /// The newest `limit` turns older than `before` (`order=newest`), oldest first.
    func copilotHistoryPage(projectId: String, before: String? = nil, limit: Int = 100) async throws -> CopilotHistoryPage {
        struct Page: Decodable { let data: [CopilotMessage]; let nextCursor: String? }
        var query = ["order": "newest", "limit": String(limit)]
        if let before { query["before"] = before }
        let page: Page = try await getEnvelope("/api/projects/\(projectId)/copilot/history", query: query)
        return CopilotHistoryPage(messages: page.data.reversed(), nextCursor: page.nextCursor)
    }

    /// The server keeps Copilot turns by the app's id (`ServerInfo.copilotClientTurnId`). A yes is
    /// remembered for the client; a no is asked again next time, as `serverAsksBeforeListening`.
    func serverKeepsCopilotTurnIds() async -> Bool {
        if copilotTurnIdsKnown == true { return true }
        guard let account = try? await account() else { return false }
        let keeps = account.server?.copilotClientTurnId == true
        if keeps { copilotTurnIdsKnown = true }
        return keeps
    }

    /// **Paid**: one LLM round trip (plus server-side tool calls). Not streamed.
    ///
    /// `clientTools`: sibling apps' operations the model may call; such a call comes back as a
    /// `.siblingCall` action. Continue with `toolResults` (and no `message`) once they ran.
    ///
    /// `disableAudioAnalysis`: the listening (`analyze_audio`) is not offered in this turn
    /// (`CopilotListening.disables`), for a server that has not said that it asks first.
    func copilotChat(projectId: String, message: String?, context: CopilotContext, history: [CopilotMessage],
                     clientTools: [SiblingTool] = [], toolResults: [SiblingToolResult] = [],
                     disableAudioAnalysis: Bool = false) async throws -> CopilotMessage {
        try await copilotChatTurn(projectId: projectId, message: message, context: context, history: history, clientTools: clientTools,
                                  toolResults: toolResults, disableAudioAnalysis: disableAudioAnalysis).reply
    }

    /// The same, with the turn's id (`clientTurnId`, sent only when given: an older server refuses
    /// the field) and the server's ids of both turns in the answer when it gives them.
    func copilotChatTurn(projectId: String, message: String?, context: CopilotContext, history: [CopilotMessage],
                         clientTools: [SiblingTool] = [], toolResults: [SiblingToolResult] = [],
                         disableAudioAnalysis: Bool = false, clientTurnId: String? = nil) async throws -> CopilotChatAnswer {
        let r: CopilotReply = try await post("/api/projects/\(projectId)/copilot/chat",
                                             CopilotChatBody(message: message, context: context, history: history,
                                                             clientTools: clientTools, toolResults: toolResults,
                                                             disableAudioAnalysis: disableAudioAnalysis, clientTurnId: clientTurnId))
        let reply = CopilotMessage(id: r.turnIds?.assistant ?? UUID().uuidString, role: "assistant", content: r.message, actions: r.actions ?? [],
                                   proposals: CopilotActionFlags.proposals(r.flags ?? []), clientTurnId: r.clientTurnId)
        return CopilotChatAnswer(reply: reply, userTurnId: r.turnIds?.user, clientTurnId: r.clientTurnId, replayed: r.replayed == true)
    }

    /// The server asks the user before every listening call of the Copilot
    /// (`ServerInfo.audioAnalysisAsks`). A yes is remembered for the client; a no is asked again
    /// next time (cheap: `GET /api/auth/me`), so that a server restarted or updated meanwhile is
    /// seen at the next message. Nil when the answer could not be read; false from a server that
    /// does not say it.
    func serverAsksBeforeListening() async -> Bool? {
        if audioAnalysisAsksKnown == true { return true }
        guard let account = try? await account() else { return nil }
        let asks = account.server?.audioAnalysisAsks == true
        if asks { audioAnalysisAsksKnown = true }
        return asks
    }

    func clearCopilotHistory(projectId: String) async throws {
        try await delete("/api/projects/\(projectId)/copilot/history")
    }

    func markCopilotActions(projectId: String, messageId: String, executed: [Int]) async throws {
        struct Body: Encodable { let executedActions: [Int] }
        struct R: Decodable { let success: Bool }
        let _: R = try await patch("/api/projects/\(projectId)/copilot/messages/\(messageId)", Body(executedActions: executed))
    }
}

struct CopilotReply: Decodable {
    struct TurnIds: Decodable { let user: String?; let assistant: String? }
    let message: String
    let actions: [CopilotAction]?
    let flags: [CopilotActionFlags]?
    /// From a server that keeps turn ids; nil from an older one.
    let turnIds: TurnIds?
    let clientTurnId: String?
    let replayed: Bool?
    enum CodingKeys: String, CodingKey { case message, actions, turnIds, clientTurnId, replayed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = try c.decode(String.self, forKey: .message)
        actions = try? c.decode([CopilotAction].self, forKey: .actions)
        flags = try? c.decode([CopilotActionFlags].self, forKey: .actions)
        turnIds = try? c.decodeIfPresent(TurnIds.self, forKey: .turnIds)
        clientTurnId = try? c.decodeIfPresent(String.self, forKey: .clientTurnId)
        replayed = try? c.decodeIfPresent(Bool.self, forKey: .replayed)
    }
}

/// The chat request body. `clientTools` and `toolResults` are left out when empty.
public struct CopilotChatBody: Encodable, Sendable {
    struct Turn: Encodable, Sendable { let role: String; let content: String }
    let message: String?
    let context: CopilotContext
    let history: [Turn]
    let clientTools: [SiblingTool]
    let toolResults: [SiblingToolResult]
    /// Sent (as `true`) only when set: the listening is off in this turn (`CopilotListening`).
    let disableAudioAnalysis: Bool
    /// The turn's id, sent only when given: only to a server that said it keeps it.
    let clientTurnId: String?

    public init(message: String?, context: CopilotContext, history: [CopilotMessage],
                clientTools: [SiblingTool] = [], toolResults: [SiblingToolResult] = [], disableAudioAnalysis: Bool = false,
                clientTurnId: String? = nil) {
        self.message = message
        self.context = context
        self.history = history.suffix(20).map { Turn(role: $0.role, content: $0.content) }
        self.clientTools = clientTools
        self.toolResults = toolResults
        self.disableAudioAnalysis = disableAudioAnalysis
        self.clientTurnId = clientTurnId
    }

    enum CodingKeys: String, CodingKey { case message, context, history, clientTools, toolResults, disableAudioAnalysis, clientTurnId }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(message, forKey: .message)
        try c.encode(context, forKey: .context)
        try c.encode(history, forKey: .history)
        if !clientTools.isEmpty { try c.encode(clientTools, forKey: .clientTools) }
        if !toolResults.isEmpty { try c.encode(toolResults, forKey: .toolResults) }
        if disableAudioAnalysis { try c.encode(true, forKey: .disableAudioAnalysis) }
        try c.encodeIfPresent(clientTurnId, forKey: .clientTurnId)
    }
}

/// The Copilot's listening (`analyze_audio`) and a server that may not ask first. A server from
/// block T on says `server.audioAnalysisAsks: true`: it stops the turn at each listening call and
/// the app asks the user (`PaidAction.audioAnalysis`). An older server listens at once, without
/// a question, so with it the app turns the listening off in every request and says why. A new
/// server respects the flag; an older one ignores it, and then the line is what is left.
public enum CopilotListening {
    /// The request turns the listening off unless the server has said that it asks first
    /// (also when its answer could not be read: the flag is harmless on any server).
    public static func disables(serverAsks: Bool?) -> Bool { serverAsks != true }

    /// The line in the Copilot panel, only when the server answered without saying it:
    /// "Den här servern frågar inte före ljudanalys …".
    public static func line(serverAsks: Bool?) -> String? {
        serverAsks == false ? L("copilot.listening.serverDoesNotAsk") : nil
    }
}
