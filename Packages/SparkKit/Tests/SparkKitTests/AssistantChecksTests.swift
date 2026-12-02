import Foundation
import Testing
@testable import SparkKit

/// What the app sends and shows for the assistants' checks (videoproducer
/// `server/src/services/text/`): the facts it measures, what the server held back, and the
/// proposals the user's message did not ask for. Nothing here calls the network.
@Suite struct AssistantChecksTests {
    // MARK: The facts

    @Test func theFactsAreTheTimelinesAsItLaysItOut() throws {
        let shots = [Shot(id: "a", sceneId: "s1", name: "Båten", duration: 4.5), Shot(id: "b", sceneId: "s1", name: "Kajen"),
                     Shot(id: "c", sceneId: "s2", name: "Utsikten", duration: 5)]
        let names = ["s1": "Hamnen", "s2": "Taket"]
        let facts = AssistantFacts.make(shots: shots, sceneName: { names[$0] ?? "" }, stories: 1, sceneCount: 3, rate: FrameRate(num: 25),
                                        missingFiles: 2, screenplay: .init(pages: 12, words: 2400))
        // A shot without a length is the timeline's default length (TimelineLayout).
        #expect(facts.film == .init(duration: 4.5 + TimelineLayout.defaultShotDuration + 5))
        #expect(facts.scenes == [.init(name: "Hamnen", start: 0, duration: 4.5 + TimelineLayout.defaultShotDuration, shots: 2),
                                 .init(name: "Taket", start: 4.5 + TimelineLayout.defaultShotDuration, duration: 5, shots: 1)])
        #expect(facts.shots?.map(\.start) == [0, 4.5, 4.5 + TimelineLayout.defaultShotDuration])
        #expect(facts.counts == .init(stories: 1, scenes: 3, shots: 3, takes: nil, missingFiles: 2), "a scene without shots still counts")
        #expect(facts.fps == 25)
        // The shape the server takes (its schema is closed: an unknown field is refused there).
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(facts)) as? [String: Any])
        #expect(Set(json.keys) == ["fps", "film", "scenes", "shots", "counts", "screenplay"])
        #expect((json["screenplay"] as? [String: Any])?["pages"] as? Double == 12)
        let empty = AssistantFacts.make(shots: [], sceneName: { _ in "" })
        #expect(empty.film == nil && empty.scenes == nil && empty.shots == nil)
    }

    @Test func theFactsGoWithEveryMessageOfTheThreeAssistants() throws {
        let facts = AssistantFacts(film: .init(duration: 192))
        let context = CopilotContext(projectId: "p", projectName: nil, activeSceneId: nil, activeSceneName: nil, selectedNodeIds: [],
                                     viewMode: nil, shotCount: 1, sceneCount: 1, facts: facts)
        let copilot = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CopilotChatBody(message: "hej", context: context, history: []))) as? [String: Any]
        #expect(((copilot?["context"] as? [String: Any])?["facts"] as? [String: Any])?["film"] != nil)
        let writer = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ScriptChatBody(message: "hej", imageIds: nil, facts: facts))) as? [String: Any]
        #expect(writer?["facts"] != nil)
        let request = try APIClient(baseURL: URL(string: "http://x")!, tokenStore: MemoryTokenStore()).scriptChatStreamRequest(projectId: "p", message: "hej", imageIds: [], token: "t", facts: facts)
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("\"facts\""))
    }

    // MARK: What was held back

    @Test(.swedish) func whatWasHeldBackIsSaidInFlimmersOwnWords() {
        #expect(AnswerChecked().notices.isEmpty)
        #expect(AnswerChecked(numbers: 1).notices == ["Flimmer höll tillbaka en mening med en siffra som inte gick att belägga."])
        #expect(AnswerChecked(numbers: 3).notices == ["Flimmer höll tillbaka 3 meningar med siffror som inte gick att belägga."])
        #expect(AnswerChecked(claims: 1, summaryWithheld: true).notices
                == ["Flimmer visar inte svarets sammanfattning: inget av det som planerades blev gjort.",
                    "Flimmer höll tillbaka en mening som sa att något var gjort som inte var det."])
    }

    @Test(.english) func andInEnglish() {
        #expect(AnswerChecked(numbers: 2).notices == ["Flimmer held back 2 sentences with figures it couldn’t verify."])
    }

    @Test func aCopilotReplyCarriesItsProposalsAndWhatWasHeldBack() throws {
        let json = #"""
        {"id":"m1","role":"assistant","content":"Slutet kommer hastigt.","executedActions":[],"actions":[
          {"type":"create_scene","name":"Taket","proposal":true},
          {"type":"switch_view","view":"storyboard"},
          {"type":"answer_checked","numbers":1,"claims":0,"summaryWithheld":false}]}
        """#
        let message = try JSONDecoder().decode(CopilotMessage.self, from: Data(json.utf8))
        #expect(message.proposals == [0])
        #expect(message.isProposal(0) && !message.isProposal(1))
        #expect(message.answerChecked == AnswerChecked(numbers: 1))
        #expect(!message.actions[2].isSupported, "not a button")
        let reply = try JSONDecoder().decode(CopilotReply.self, from: Data(#"{"message":"","actions":[{"type":"sibling_call","id":"c","tool":"jammer_gain","args":{"db":3},"proposal":true}]}"#.utf8))
        #expect(CopilotActionFlags.proposals(reply.flags ?? []) == [0])
    }

    @Test func theWritersProposalsAndWhatWasHeldBackAreOnItsAnswer() throws {
        let json = #"""
        [{"id":"u","role":"user","content":"Vad tycker du om slutet?","timestamp":"2026-11-17T10:00:00.000Z"},
         {"id":"a","role":"assistant","content":"","timestamp":"2026-11-17T10:00:01.000Z","changes":[],"refused":[],
          "proposals":[{"id":"p1","tool":"update_scene","kind":"scene","args":{"id":"s"},"title":"Takterrassen","state":"pending"}],
          "withheld":{"numbers":0,"claims":0},"summaryWithheld":true}]
        """#
        let messages = try APIClient.decoder.decode([ScriptChatMessage].self, from: Data(json.utf8))
        let items = ScriptChatTranscript.items(messages)
        let answer = try #require(items.last)
        #expect(answer.role == .assistant, "an answer whose text was held back is still shown, with its proposal")
        #expect(answer.proposals.map(\.id) == ["p1"] && answer.proposals[0].state == .pending)
        #expect(answer.checked == AnswerChecked(summaryWithheld: true))
        #expect(answer.proposals[0].line.hasSuffix(": Takterrassen"))
    }
}
