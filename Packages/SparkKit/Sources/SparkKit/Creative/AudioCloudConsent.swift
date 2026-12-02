import Foundation

// Consent to send sound to a cloud model.
//
// The Copilot's listening tool is the one place where a clip's sound leaves the server (or, in
// local mode, this Mac) as sound: a segment of it goes to OpenRouter and through it to Google's
// model, which answers in text. The server runs the tool only in a workspace where an owner or
// admin has said yes; until then it sends nothing and its reply carries one
// `audio_consent_required` action, which the Copilot panel shows as a question.
//
// Scope: the workspace. The answer is stored on the server (in local mode: in the database on
// this Mac) with who said yes and when, and is withdrawn in the workspace's settings.

/// The workspace's consent as the server reports it (`audioCloudConsent` in the workspace
/// settings, and the answer of `PUT /api/workspaces/:id/audio-consent`).
public struct AudioCloudConsent: Codable, Sendable, Hashable {
    public var allowed: Bool
    /// The name of who allowed it, and when (ISO 8601); nil when it is not allowed.
    public var grantedBy: String?
    public var grantedAt: String?
    /// Where a segment goes: the service ("OpenRouter"), the model and the model's provider ("Google").
    public var service: String
    public var model: String
    public var modelProvider: String
    /// `server`: the server's own key (its owner pays). `own_key`: local mode, the user's own key.
    public var paidBy: String

    public init(allowed: Bool, grantedBy: String? = nil, grantedAt: String? = nil, service: String, model: String,
                modelProvider: String, paidBy: String) {
        self.allowed = allowed; self.grantedBy = grantedBy; self.grantedAt = grantedAt
        self.service = service; self.model = model; self.modelProvider = modelProvider; self.paidBy = paidBy
    }
}

/// The question a Copilot reply carries when the listening tool was refused: where the sound
/// would go, who pays, and whether this user is one who can say yes.
public struct AudioConsentRequest: Sendable, Hashable {
    public var service: String
    public var model: String
    public var modelProvider: String
    public var paidBy: String
    public var workspaceId: String?
    /// False for someone who is not an owner or admin of the workspace.
    public var canAllow: Bool

    public init(service: String, model: String, modelProvider: String, paidBy: String, workspaceId: String?, canAllow: Bool) {
        self.service = service; self.model = model; self.modelProvider = modelProvider
        self.paidBy = paidBy; self.workspaceId = workspaceId; self.canAllow = canAllow
    }
}

public enum AudioConsentAnswer: Sendable, Equatable { case allow, notNow }

/// The words: the question in the Copilot panel and the row in the workspace's settings.
public enum AudioConsentTexts {
    public static var questionTitle: String { L("audioConsent.question.title") }
    public static var allowButton: String { L("audioConsent.allow") }
    public static var notNowButton: String { L("audioConsent.notNow") }
    /// Where it is withdrawn (and allowed) afterwards.
    public static var settingsPlace: String { L("audioConsent.settingsPlace") }
    public static var settingsTitle: String { L("audioConsent.settingsTitle") }

    /// Who pays, by how Flimmer works: the server's owner, or the user's own key.
    public static func payer(_ paidBy: String, service: String) -> String {
        paidBy == "own_key" ? L("audioConsent.payer.ownKey", service) : L("audioConsent.payer.server", service)
    }

    /// What is sent, where, and who pays. The body of the question: "… till OpenRouter och
    /// därifrån till modellen google/gemini-3.1-pro-preview hos Google …". No word is bent
    /// after an inserted value (no "Googles modell"): the names stand as they are.
    public static func question(_ request: AudioConsentRequest) -> String {
        L("audioConsent.question.message", request.service, request.model, request.modelProvider,
          payer(request.paidBy, service: request.service), settingsPlace)
    }

    /// Under the question for someone who cannot say yes.
    public static var cannotAllow: String { L("audioConsent.cannotAllow", settingsPlace) }

    public static func answered(_ answer: AudioConsentAnswer) -> String {
        switch answer {
        case .allow: L("audioConsent.answered.allow")
        case .notNow: L("audioConsent.answered.notNow")
        }
    }

    /// A question from an earlier session that was already answered.
    public static var answeredEarlier: String { L("audioConsent.answeredEarlier", settingsPlace) }
    /// A question that a later reply has asked again.
    public static var askedAgainLater: String { L("audioConsent.askedAgainLater") }

    /// The settings row's state: "Tillåtet av Anna 16 nov. 2026 11:00" or "Inte tillåtet".
    public static func settingsStatus(_ consent: AudioCloudConsent, locale: Locale = Localization.locale, timeZone: TimeZone = .current) -> String {
        guard consent.allowed else { return L("audioConsent.status.notAllowed") }
        let who = consent.grantedBy.flatMap { $0.isEmpty ? nil : $0 }
        let when = consent.grantedAt.flatMap(date).map { at -> String in
            var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
            style.locale = locale
            style.timeZone = timeZone
            return at.formatted(style)
        }
        // Four whole texts: nothing is joined from parts.
        switch (who, when) {
        case (let who?, let when?): return L("audioConsent.status.allowedByAt", who, when)
        case (let who?, nil): return L("audioConsent.status.allowedBy", who)
        case (nil, let when?): return L("audioConsent.status.allowedAt", when)
        case (nil, nil): return L("audioConsent.status.allowed")
        }
    }

    /// Under the row: what allowing means.
    public static func settingsDetail(_ consent: AudioCloudConsent) -> String {
        L("audioConsent.settingsDetail", consent.service, consent.model, consent.modelProvider, payer(consent.paidBy, service: consent.service))
    }

    private static func date(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }
}

/// Which question the Copilot panel shows, and what an answer does.
public enum AudioConsentQuestion {
    /// The question to show: in which message, at which action index.
    public struct Open: Sendable, Equatable {
        public var messageId: String
        public var index: Int
        public var request: AudioConsentRequest
    }

    /// A message's question (its first `audio_consent_required` action; the server sends at
    /// most one per reply), whether answered or not.
    public static func question(in message: CopilotMessage) -> (index: Int, request: AudioConsentRequest)? {
        for (index, action) in message.actions.enumerated() {
            if case .audioConsentRequired(let request) = action { return (index, request) }
        }
        return nil
    }

    /// The one question that waits for an answer: that of the latest reply that asked, unless
    /// it has been answered. Earlier ones are over; a conversation never shows two.
    public static func open(in messages: [CopilotMessage]) -> Open? {
        guard let message = messages.last(where: { question(in: $0) != nil }), let found = question(in: message),
              !message.executedActions.contains(found.index) else { return nil }
        return Open(messageId: message.id, index: found.index, request: found.request)
    }

    public enum Failure: Error, Equatable {
        /// Someone who is not an owner or admin pressed "Tillåt" (the button is not shown to them).
        case cannotAllow
        /// The question names no workspace (a reply from an older server).
        case noWorkspace
    }

    /// Carries out an answer. "Tillåt" stores the yes on the server (who and when) and returns
    /// the new state; "Inte nu" stores nothing and asks the server for nothing.
    @discardableResult
    public static func answer(_ answer: AudioConsentAnswer, to open: Open, api: APIClient) async throws -> AudioCloudConsent? {
        guard answer == .allow else { return nil }
        guard open.request.canAllow else { throw Failure.cannotAllow }
        guard let workspaceId = open.request.workspaceId, !workspaceId.isEmpty else { throw Failure.noWorkspace }
        return try await api.setAudioCloudConsent(workspaceId, allowed: true)
    }
}

public extension APIClient {
    /// Allows (`true`) or withdraws (`false`) the workspace's consent to send sound to the cloud
    /// model. Owners and admins only; the server stores who and when. Returns the new state.
    func setAudioCloudConsent(_ workspaceId: String, allowed: Bool) async throws -> AudioCloudConsent {
        struct Body: Encodable { let allowed: Bool }
        return try await put("/api/workspaces/\(workspaceId)/audio-consent", Body(allowed: allowed))
    }
}

// MARK: - The local agent API

/// The rule for an agent and the Copilot's listening, in one place.
///
/// Today no operation of the agent API sends a Copilot message or starts the listening tool,
/// so nothing calls this yet; an operation that ever does must ask here before it sends
/// anything. The rule is the one for everything paid, plus the consent: without
/// `"allowPaid": true` it does not run (402), and with it the workspace must still have
/// allowed it (422 `unprocessable`, reason `audio_consent_required`). An agent cannot give
/// the consent: there is no operation for it, and none may be added. Only the user can, in
/// Flimmer.
public enum AudioConsentAgentGate {
    public static let reason = "audio_consent_required"

    /// Nil when the listening may run for an agent; else the typed refusal. `consent`: the
    /// workspace's state as the server reports it (nil when unknown, which is not a yes).
    public static func refusal(allowPaid: Bool, consent: AudioCloudConsent?, operation: String) -> AgentAPIError? {
        guard allowPaid else {
            return AgentAPIError(.paidNotAllowed,
                "\(operation) calls a paid AI service and costs the user money. Send \"allowPaid\": true only if the user asked for it.")
        }
        guard consent?.allowed == true else {
            let where_ = consent.map { " (\($0.service), and through it \($0.modelProvider)'s model \($0.model))" } ?? ""
            return .unprocessable(reason,
                "\(operation) would send a segment of a clip's sound to a cloud model\(where_), and the workspace has not allowed that. Only the user can allow it, in Flimmer (Workspace Settings › General, or when the Copilot asks). An agent cannot. Nothing was sent.")
        }
        return nil
    }
}

/// One listening call the Copilot wants to make (server `audio_analysis_request`): the user is
/// asked before EVERY call (Flimmer block T, a design decision of 2026-11-25: sound of
/// people's voices is closer to a transcription, which always asks, and its price is not in the
/// message's estimate). Only after a yes does the server cut the segment and send it.
public struct AudioAnalysisRequest: Sendable, Hashable {
    /// The tool call's id: echoed in the answer.
    public var id: String
    public var args: [String: JSONValue]
    /// False for a call that cannot run (no such clip, a wrong range): not asked about, the
    /// server answers why without reading or sending anything.
    public var ready: Bool
    public var trackId: String
    /// The clip's name as the user knows it.
    public var clipName: String
    public var startTime: Double
    public var endTime: Double
    /// The segment's length in seconds.
    public var seconds: Double
    public var service: String
    public var model: String
    public var modelProvider: String
    /// `server` (the server's own key) or `own_key` (the user's own OpenRouter key on this Mac).
    public var paidBy: String
    /// The listed price, when there is one; nil: not known in advance (OpenRouter bills the sound
    /// by tokens counted from it), and the question says so.
    public var price: ListedPrice?

    public init(id: String, args: [String: JSONValue] = [:], ready: Bool = true, trackId: String = "", clipName: String = "",
                startTime: Double = 0, endTime: Double = 0, seconds: Double = 0, service: String = "", model: String = "",
                modelProvider: String = "", paidBy: String = "", price: ListedPrice? = nil) {
        self.id = id; self.args = args; self.ready = ready; self.trackId = trackId; self.clipName = clipName
        self.startTime = startTime; self.endTime = endTime; self.seconds = seconds; self.service = service
        self.model = model; self.modelProvider = modelProvider; self.paidBy = paidBy; self.price = price
    }

    /// The server tool's name, which the answer goes back under.
    public static let tool = "analyze_audio"

    /// The user's answer. Never a result of the app's own: the server runs the call on `run`, and
    /// on `declined` tells the model that the user declined and sends nothing.
    public enum Decision: String, Sendable { case run, declined }

    /// The tool result that goes back with the next request (`copilotChat(toolResults:)`).
    public func toolResult(_ decision: Decision) -> SiblingToolResult {
        SiblingToolResult(id: id, tool: Self.tool, args: args, result: .object(["decision": .string(decision.rawValue)]))
    }
}
