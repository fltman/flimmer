import Foundation
import Testing
@testable import SparkKit

/// The Copilot's listening and a server that may not ask first (an addition to block
/// T): a server that says `server.audioAnalysisAsks: true` in `GET /api/auth/me` asks the user
/// before every listening call; with any other server the app turns the listening off in every
/// request (`disableAudioAnalysis: true`) and the Copilot panel says why. The server's side is
/// videoproducer test/audio-consent.test.ts.
@Suite(.swedish) struct CopilotListeningTests {
    private let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#

    private func api(_ host: String, server: String?, calls: Counter? = nil) -> APIClient {
        let body = server.map { #"{"data":\#(user),"server":\#($0)}"# } ?? #"{"data":\#(user)}"#
        StubProtocol.setHandler({ r in
            guard r.url?.path() == "/api/auth/me" else { return (404, #"{"error":"Not found"}"#) }
            _ = calls?.next()
            return (200, body)
        }, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    @Test func theServerSaysThatItAsks() async throws {
        let new = try await api("listen-new", server: #"{"audioAnalysisAsks":true,"invites":true}"#).account()
        #expect(new.server?.audioAnalysisAsks == true)
        let old = try await api("listen-old", server: #"{"invites":true}"#).account()
        #expect(old.server != nil && old.server?.audioAnalysisAsks == nil)
        // Anything but a JSON true is not said.
        for (i, odd) in [#"{"audioAnalysisAsks":"true"}"#, #"{"audioAnalysisAsks":1}"#, #"{"audioAnalysisAsks":null}"#].enumerated() {
            #expect(try await api("listen-odd-\(i)", server: odd).account().server?.audioAnalysisAsks == nil, "\(odd)")
        }
    }

    @Test func theListeningIsOffUnlessTheServerSaidItAsks() async {
        #expect(CopilotListening.disables(serverAsks: true) == false)
        #expect(CopilotListening.disables(serverAsks: false))
        #expect(CopilotListening.disables(serverAsks: nil), "an answer that could not be read: off, which is harmless anywhere")
        // The line only when the server answered without saying it.
        #expect(CopilotListening.line(serverAsks: true) == nil)
        #expect(CopilotListening.line(serverAsks: nil) == nil)
        #expect(CopilotListening.line(serverAsks: false)
                == "Den här servern frågar inte före ljudanalys, så Copilot lyssnar inte på klipp här. Starta om eller uppdatera servern.")

        #expect(await api("listen-a", server: #"{"audioAnalysisAsks":true}"#).serverAsksBeforeListening() == true)
        #expect(await api("listen-b", server: #"{"invites":true}"#).serverAsksBeforeListening() == false)
        #expect(await api("listen-c", server: nil).serverAsksBeforeListening() == false, "a server that sends no `server`")
        StubProtocol.setHandler({ _ in (500, "") }, host: "listen-d")
        let failing = APIClient(baseURL: URL(string: "http://listen-d")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                                session: StubProtocol.session)
        #expect(await failing.serverAsksBeforeListening() == nil)
    }

    /// A yes is remembered for the client; a no is asked again, so that a server restarted or
    /// updated meanwhile is seen at the next message.
    @Test func aYesIsRememberedAndANoIsAskedAgain() async {
        let yes = Counter(), no = Counter()
        let new = api("listen-yes", server: #"{"audioAnalysisAsks":true}"#, calls: yes)
        for _ in 0..<3 { #expect(await new.serverAsksBeforeListening() == true) }
        #expect(yes.value == 1)
        let old = api("listen-no", server: #"{}"#, calls: no)
        for _ in 0..<3 { #expect(await old.serverAsksBeforeListening() == false) }
        #expect(no.value == 3)
    }

    @Test func theRequestSaysSoOnlyWhenTheListeningIsOff() throws {
        let context = CopilotContext(projectId: "p", projectName: nil, activeSceneId: nil, activeSceneName: nil,
                                     selectedNodeIds: [], viewMode: nil, shotCount: nil, sceneCount: nil)
        func json(_ body: CopilotChatBody) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        }
        let on = try json(CopilotChatBody(message: "Vad hörs?", context: context, history: []))
        #expect(on["disableAudioAnalysis"] == nil, "nothing new for a server that asks")
        let off = try json(CopilotChatBody(message: "Vad hörs?", context: context, history: [], disableAudioAnalysis: true))
        #expect(off["disableAudioAnalysis"] as? Bool == true)
        #expect(off["message"] as? String == "Vad hörs?")
    }

    /// Both of the panel's requests carry the decision, and the panel shows the line.
    @Test @concurrent nonisolated func everyCopilotRequestCarriesTheDecisionAndThePanelShowsTheLine() async throws {
        // The model is SparkKit's now (CopilotModel.swift); the panel shows its line.
        let model = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Creative/CopilotModel.swift")
        let panel = try HitTargetTests.source("Creative/CopilotPanel.swift")
        #expect(model.components(separatedBy: "api.copilotChatTurn(").count - 1 == 2, "a new Copilot request (with the turn id): decide the listening for it too")
        #expect(model.components(separatedBy: "disableAudioAnalysis: CopilotListening.disables(serverAsks: serverAsksBeforeListening)").count - 1 == 2)
        #expect(model.components(separatedBy: "await checkListening()").count - 1 == 2, "asked again before each request")
        #expect(panel.contains("CopilotListening.line(serverAsks: model.serverAsksBeforeListening)"))
        #expect(panel.contains(".task { await model.checkListening() }"))
    }
}
