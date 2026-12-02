import Foundation
import Testing
@testable import SparkKit

// The question about sending a clip's sound to a cloud model: it is shown once, "Tillåt" is
// stored on the server and "Inte nu" is not, the settings row says what the server says, and an
// agent is refused. The server is `StubProtocol` with a consent it keeps between requests;
// nothing reaches a real server or a provider, and no file is written.

/// A workspace's settings and consent as the server keeps them, and what was asked of it.
private final class ConsentServer: @unchecked Sendable {
    private let lock = NSLock()
    private var allowed = false
    private var log: [String] = []
    let host: String

    init(host: String, admin: Bool = true) {
        self.host = host
        StubProtocol.setHandler({ [self] request in
            let path = request.url!.path()
            let method = request.httpMethod ?? "GET"
            let body = Self.body(of: request)
            lock.withLock { log.append("\(method) \(path)\(body.isEmpty ? "" : " \(body)")") }
            switch (method, path) {
            case ("GET", "/api/workspaces/w1/settings"):
                return (200, #"{"data":{"name":"Studio","audioCloudConsent":\#(consentJSON())}}"#)
            case ("PUT", "/api/workspaces/w1/audio-consent"):
                guard admin else { return (403, #"{"error":"Admin access required"}"#) }
                guard body == #"{"allowed":true}"# || body == #"{"allowed":false}"# else { return (400, #"{"error":"bad"}"#) }
                lock.withLock { allowed = body.contains("true") }
                return (200, #"{"data":\#(consentJSON())}"#)
            default:
                return (404, #"{"error":"Not found"}"#)
            }
        }, host: host)
    }

    private func consentJSON() -> String {
        let on = lock.withLock { allowed }
        return #"{"allowed":\#(on),"grantedBy":\#(on ? #""Anna""# : "null"),"grantedAt":\#(on ? #""2026-06-16T10:00:00.000Z""# : "null"),"service":"OpenRouter","model":"google/gemini-3.1-pro-preview","modelProvider":"Google","paidBy":"server"}"#
    }

    var requests: [String] { lock.withLock { log } }
    var api: APIClient {
        APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                  session: StubProtocol.session)
    }

    /// URLSession hands URLProtocol the body as a stream, not `httpBody`.
    private static func body(of request: URLRequest) -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

@Suite(.swedish) struct AudioCloudConsentTests {
    private static let actionJSON = #"{"type":"audio_consent_required","service":"OpenRouter","model":"google/gemini-3.1-pro-preview","modelProvider":"Google","paidBy":"server","workspaceId":"w1","canAllow":true}"#

    private func request(paidBy: String = "server", canAllow: Bool = true) -> AudioConsentRequest {
        AudioConsentRequest(service: "OpenRouter", model: "google/gemini-3.1-pro-preview", modelProvider: "Google",
                            paidBy: paidBy, workspaceId: "w1", canAllow: canAllow)
    }

    private func reply(_ id: String, asks: Int = 1, executed: [Int] = [], canAllow: Bool = true) -> CopilotMessage {
        CopilotMessage(id: id, role: "assistant", content: "Jag har inte lyssnat än.",
                       actions: [.suggestPrompt("x")] + Array(repeating: .audioConsentRequired(request(canAllow: canAllow)), count: asks),
                       executedActions: executed)
    }

    // MARK: The reply's action

    @Test func theServersActionDecodesAsTheQuestionAndIsNotASuggestionButton() throws {
        let actions = try JSONDecoder().decode([CopilotAction].self, from: Data("[\(Self.actionJSON)]".utf8))
        #expect(actions == [.audioConsentRequired(request())])
        #expect(!actions[0].isSupported && !actions[0].isPaid)
        // What is left out reads as the careful answer.
        let bare = try JSONDecoder().decode(CopilotAction.self, from: Data(#"{"type":"audio_consent_required"}"#.utf8))
        guard case .audioConsentRequired(let r) = bare else { Issue.record("not the question"); return }
        #expect(!r.canAllow && r.workspaceId == nil)
    }

    // MARK: The question's words

    @Test func theQuestionNamesTheDestinationWhatIsSentAndWhoPays() {
        let server = AudioConsentTexts.question(request())
        #expect(server.contains("ett utsnitt av klippets ljud"))
        #expect(server.contains("OpenRouter") && server.contains("modellen google/gemini-3.1-pro-preview hos Google") && !server.contains("Googles"))
        #expect(server.contains("Inget har skickats än"))
        #expect(server.contains("serverns nyckel för OpenRouter, alltså av den som driver servern"))
        #expect(server.contains("Inställningar för arbetsytan › Allmänt"))
        let local = AudioConsentTexts.question(request(paidBy: "own_key"))
        #expect(local.contains("din egen nyckel för OpenRouter") && !local.contains("driver servern"))
        #expect(AudioConsentTexts.allowButton == "Tillåt för den här arbetsytan")
        #expect(AudioConsentTexts.notNowButton == "Inte nu")
    }

    // MARK: Once

    @Test func theQuestionIsShownOnce() {
        let user = CopilotMessage(id: "u", role: "user", content: "Vad sägs i klippet?")
        // No reply asked: no question.
        #expect(AudioConsentQuestion.open(in: [user, CopilotMessage(id: "a", role: "assistant", content: "Hej")]) == nil)
        // One reply, even if it carried the action twice: one question, at the first.
        let twice = reply("a1", asks: 2)
        #expect(AudioConsentQuestion.open(in: [user, twice]) == AudioConsentQuestion.Open(messageId: "a1", index: 1, request: request()))
        // Asked again in a later reply: only the latest is open; the earlier one has no buttons.
        let open = AudioConsentQuestion.open(in: [user, reply("a1"), user, reply("a2")])
        #expect(open?.messageId == "a2")
        // Answered (the action is marked as carried out): no question, and an older one does not come back.
        #expect(AudioConsentQuestion.open(in: [user, reply("a1"), user, reply("a2", executed: [1])]) == nil)
        // Messages after it do not close it.
        #expect(AudioConsentQuestion.open(in: [user, reply("a1"), user, CopilotMessage(id: "a3", role: "assistant", content: "Okej")])?.messageId == "a1")
    }

    // MARK: The choice

    @Test func allowIsStoredOnTheServerAndTheSettingsRowSaysSo() async throws {
        let server = ConsentServer(host: "consent-allow")
        let api = server.api
        var settings = try await api.workspaceSettings("w1")
        var consent = try #require(settings.audioCloudConsent)
        #expect(!consent.allowed)
        #expect(AudioConsentTexts.settingsStatus(consent) == "Inte tillåtet")

        let open = try #require(AudioConsentQuestion.open(in: [reply("a1")]))
        let stored = try await AudioConsentQuestion.answer(.allow, to: open, api: api)
        #expect(stored?.allowed == true && stored?.grantedBy == "Anna")
        #expect(server.requests.last == #"PUT /api/workspaces/w1/audio-consent {"allowed":true}"#)

        // The settings read it from the server, not from what the panel remembers.
        settings = try await api.workspaceSettings("w1")
        consent = try #require(settings.audioCloudConsent)
        #expect(consent.allowed)
        let status = AudioConsentTexts.settingsStatus(consent, timeZone: TimeZone(identifier: "Europe/Stockholm")!)
        #expect(status.hasPrefix("Tillåtet av Anna 16 ") && status.contains("2026") && status.contains("12:00"), "\(status)")
        let detail = AudioConsentTexts.settingsDetail(consent)
        #expect(detail.contains("ett utsnitt av klippets ljud") && detail.contains("OpenRouter") && detail.contains("modellen google/gemini-3.1-pro-preview hos Google"))
        #expect(detail.contains("dras tillbaka"))

        // Withdrawn in the settings: the row says so again.
        let withdrawn = try await api.setAudioCloudConsent("w1", allowed: false)
        #expect(!withdrawn.allowed && withdrawn.grantedBy == nil)
        #expect(server.requests.last == #"PUT /api/workspaces/w1/audio-consent {"allowed":false}"#)
        settings = try await api.workspaceSettings("w1")
        #expect(AudioConsentTexts.settingsStatus(try #require(settings.audioCloudConsent)) == "Inte tillåtet")
    }

    @Test func notNowStoresNothingAndAsksTheServerForNothing() async throws {
        let server = ConsentServer(host: "consent-not-now")
        let open = try #require(AudioConsentQuestion.open(in: [reply("a1")]))
        let stored = try await AudioConsentQuestion.answer(.notNow, to: open, api: server.api)
        #expect(stored == nil)
        #expect(server.requests.isEmpty)
        let settings = try await server.api.workspaceSettings("w1")
        #expect(settings.audioCloudConsent?.allowed == false)
    }

    @Test func someoneWhoCannotAllowIsNotAskedToAndCannot() async throws {
        let server = ConsentServer(host: "consent-viewer", admin: false)
        let open = try #require(AudioConsentQuestion.open(in: [reply("a1", canAllow: false)]))
        #expect(!open.request.canAllow)
        await #expect(throws: AudioConsentQuestion.Failure.cannotAllow) {
            _ = try await AudioConsentQuestion.answer(.allow, to: open, api: server.api)
        }
        #expect(server.requests.isEmpty)
        // And the server refuses whatever the app believed.
        await #expect(throws: (any Error).self) { _ = try await server.api.setAudioCloudConsent("w1", allowed: true) }
        let settings = try await server.api.workspaceSettings("w1")
        #expect(settings.audioCloudConsent?.allowed == false)
        #expect(AudioConsentTexts.cannotAllow.contains("ägare och administratörer"))
    }

    @Test func settingsFromAServerThatDoesNotAskHaveNoRow() throws {
        let old = try JSONDecoder().decode(WorkspaceSettings.self, from: Data(#"{"name":"Studio"}"#.utf8))
        #expect(old.audioCloudConsent == nil)
    }

    // MARK: The agent API

    private func consent(_ allowed: Bool) -> AudioCloudConsent {
        AudioCloudConsent(allowed: allowed, service: "OpenRouter", model: "google/gemini-3.1-pro-preview", modelProvider: "Google", paidBy: "server")
    }

    @Test func anAgentWithoutAllowPaidIsRefusedWhateverTheConsent() {
        for state in [consent(true), consent(false), nil] {
            let refusal = AudioConsentAgentGate.refusal(allowPaid: false, consent: state, operation: "copilot.listen")
            #expect(refusal?.code == .paidNotAllowed && refusal?.status == 402)
        }
    }

    @Test func anAgentWithAllowPaidStillNeedsTheWorkspacesConsent() throws {
        for state in [consent(false), nil] {
            let refusal = try #require(AudioConsentAgentGate.refusal(allowPaid: true, consent: state, operation: "copilot.listen"))
            #expect(refusal.code == .unprocessable && refusal.status == 422)
            #expect(refusal.reason == "audio_consent_required")
            #expect(refusal.message.contains("An agent cannot") && refusal.message.contains("Nothing was sent"))
            guard case .object(let json) = refusal.json, case .object(let error)? = json["error"] else { Issue.record("no error object"); return }
            #expect(error["code"] == .string("unprocessable") && error["reason"] == .string("audio_consent_required"))
        }
        #expect(AudioConsentAgentGate.refusal(allowPaid: true, consent: consent(true), operation: "copilot.listen") == nil)
    }

    @Test func noAgentOperationSendsACopilotMessageOrGivesTheConsent() {
        // Today the agent API cannot reach the listening tool at all, and it has no operation
        // that could say yes for the user. An operation that changes that must go through
        // `AudioConsentAgentGate` (and this test then names it).
        for op in AgentOperations.all {
            let text = "\(op.name) \(op.path)".lowercased()
            let reachesIt = text.contains("copilot") || text.contains("consent")
            #expect(!reachesIt, Comment(rawValue: op.name))
        }
    }
}
