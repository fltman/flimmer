import Foundation
import Testing
@testable import SparkKit

/// A clip's transcript: the agent API's checks in
/// the table's order, the source said in words (whether the sound left the Mac, and where), a
/// local search, and a transcript that no longer fits its file. Every word is made up.
@Suite struct TranscriptTests {
    let clip = AudioTrack(id: "clip-1", duration: 6.249)
    let fine: [String: JSONValue] = [
        "clipId": "clip-1", "projectId": "p1", "timeBase": "file", "language": "sv-SE",
        "words": .array([.object(["text": "God", "start": 0.42, "end": 0.61, "speaker": "Berättaren"]), .object(["text": "morgon.", "start": 0.62, "end": 1.1])]),
        "source": .object(["app": "jammer", "engine": "whisper", "model": "kb-whisper-large", "local": true]),
        "media": .object(["duration": 6.25]),
    ]

    func reason(_ change: (inout [String: JSONValue]) -> Void, clip: AudioTrack?? = nil, deleted: Bool = false, existing: AudioTranscript? = nil) -> (String?, Int) {
        var p = fine
        change(&p)
        do { _ = try AgentTranscript.check(p, openProjectId: "p1", clip: clip ?? self.clip, clipDeleted: deleted, existing: existing); return (nil, 200) }
        catch { return (error.reason ?? error.code.rawValue, error.status) }
    }

    @Test func everyRefusalOfTheTable() {
        #expect(reason { _ in } == (nil, 200))
        #expect(reason { $0["projectId"] = "other" } == ("wrong_project", 422))
        #expect(reason({ _ in }, clip: .some(nil)) == ("unknown_clip", 422))
        #expect(reason({ _ in }, clip: .some(nil), deleted: true) == ("clip_deleted", 422))
        #expect(reason { $0["timeBase"] = "timeline" } == ("wrong_time_base", 422))
        #expect(reason { $0["media"] = .object(["duration": 7.5]) } == ("duration_mismatch", 422))
        #expect(reason { $0["words"] = .array([.object(["text": "x", "start": 6.9, "end": 7.2])]) } == ("words_out_of_range", 422))
        #expect(reason { $0["words"] = .array([.object(["text": "a", "start": 2, "end": 2.5]), .object(["text": "b", "start": 1, "end": 1.5])]) } == ("words_not_ordered", 422))
        #expect(reason { $0["source"] = .object(["engine": "scribe", "local": false]) } == ("bad_request", 400), "the provider is required when the sound left the Mac")
        #expect(reason { $0["source"] = .object(["engine": "scribe", "local": false, "provider": "elevenlabs"]) } == (nil, 200))
        let corrected = AudioTranscript(words: [], source: .init(local: true), edited: true, media: .init(duration: 6.25))
        #expect(reason({ _ in }, existing: corrected) == ("edited_exists", 409))
        #expect(reason({ $0["replaceEdited"] = true }, existing: corrected) == (nil, 200))
        let many = JSONValue.array((0...AudioTranscript.maxWords).map { i in .object(["text": "ord", "start": .number(Double(i) * 0.0001), "end": .number(Double(i) * 0.0001)]) })
        #expect(reason { $0["words"] = many } == ("too_large", 413))
        do { _ = try AgentTranscript.check(fine.merging(["media": .object(["duration": 7.5])]) { $1 }, openProjectId: "p1", clip: clip, clipDeleted: false, existing: nil) }
        catch { #expect(error.json["error"]?["expected"] == .number(6.249)) }
    }

    @Test(.swedish) func theSourceSaysWhetherTheSoundLeftTheMacAndWhere() {
        let local = AudioTranscript(words: [], source: .init(app: "jammer", engine: "whisper", model: "kb-whisper-large", local: true), media: .init(duration: 1))
        #expect(local.sourceLine == "Gjort på den här Macen med whisper (kb-whisper-large) av Jämmer: ljudet lämnade aldrig datorn.")
        let cloud = AudioTranscript(words: [], source: .init(engine: "scribe", local: false, provider: "ElevenLabs"), media: .init(duration: 1))
        #expect(cloud.sourceLine == "Ljudet skickades till ElevenLabs för att skrivas ut.")
    }

    @Test func searchIsLocalAndFindsPhrases() {
        let t = AudioTranscript(words: [.init(text: "Båten", start: 0, end: 0.4), .init(text: "går", start: 0.5, end: 0.7),
                                        .init(text: "klockan", start: 0.8, end: 1.2), .init(text: "sju.", start: 1.3, end: 1.6)],
                                source: .init(local: true), media: .init(duration: 2))
        #expect(t.search("baten").map(\.index) == [0], "case and diacritics folded")
        #expect(t.search("klockan sju").map(\.index) == [2])
        #expect(t.search("").count == 4)
        #expect(t.wordsText == "Båten går klockan sju.")
        #expect(!t.isStale(for: AudioTrack(id: "a", duration: 2.03)) && t.isStale(for: AudioTrack(id: "a", duration: 2.5)))
    }

    @Test func theOperationsAndTheListing() {
        for name in ["audio.getTranscript", "audio.setTranscript", "audio.deleteTranscript"] { #expect(AgentOperations.named(name) != nil, "\(name)") }
        #expect(AgentOperations.named("audio.setTranscript")?.undoable == true && AgentOperations.named("audio.setTranscript")?.method == .PUT)
        #expect(AgentAPI.defaultListingExtras["transcripts"]?["maxWords"] == .number(50_000))
    }
}
