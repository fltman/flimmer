import Foundation
import Testing
@testable import SparkKit

/// A radio play that is being generated (the server's side is videoproducer
/// test/radio-play-resume-db.test.ts). While it is `generating` the sheet reads it again (after 2,
/// 4 and 8 s, then every 15 s) and says how far it has come; Avbryt is offered only by a server
/// that has it (`server.radioPlayResume`) and is sent from a task of its own, so that it reaches
/// the server even when the sheet's own task is cancelled (the Stop rule); and Generera asks with
/// only the lines that are missing and the price of just those. A fake server (StubProtocol)
/// counts every request; nothing leaves the process, and the voices and models are made up or the
/// register's names with a stubbed answer.
@MainActor
@Suite(.swedish) struct RadioPlayResumeTests {
    /// The radio play's server: `reads` are the GETs to answer in order (then the last again).
    final class PlayServer: @unchecked Sendable {
        private let lock = NSLock()
        let host: String
        let old: Bool
        var reads: [String] = []
        var readCount = 0
        var cancels = 0
        var cancelTimeouts: [TimeInterval] = []
        var cancelAnswer = ""

        init(_ host: String, old: Bool = false) {
            self.host = host
            self.old = old
            StubProtocol.setHandler({ [unowned self] request in self.handle(request) }, host: host)
        }

        func call<T>(_ body: () -> T) -> T { lock.withLock(body) }

        private func handle(_ request: URLRequest) -> (Int, String) {
            let path = request.url?.path() ?? ""
            return lock.withLock {
                if path == "/api/auth/me" {
                    let user = #"{"id":"u1","email":"a@b.test","name":"Anna","avatarUrl":null}"#
                    return (200, old ? #"{"data":\#(user)}"# : #"{"data":\#(user),"server":{"radioPlayResume":true}}"#)
                }
                if path == "/api/radio-plays/rp1/cancel", request.httpMethod == "POST" {
                    if old { return (404, #"{"error":"Not found","code":"not_found"}"#) }
                    cancels += 1
                    cancelTimeouts.append(request.timeoutInterval)
                    return (200, cancelAnswer)
                }
                if path == "/api/radio-plays/rp1", request.httpMethod == "GET" {
                    let answer = reads.isEmpty ? "" : reads[min(readCount, reads.count - 1)]
                    readCount += 1
                    return (200, answer)
                }
                return (404, #"{"error":"Not found","code":"not_found"}"#)
            }
        }

        var api: APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: StubProtocol.session)
        }
    }

    /// A play of five lines, ANNA and BO in turn, `done` of them with current sound.
    static func playJSON(status: String, done: Int) -> String {
        let lines = ["Båten går klockan sju.", "Jag hinner inte.", "Då får du simma.", "Mycket roligt.", "Vi ses vid kajen."]
        let segments = lines.enumerated().map { i, line -> String in
            let who = i % 2 == 0 ? "ANNA" : "BO"
            let voice = i % 2 == 0 ? "made-up-voice-a" : "made-up-voice-b"
            guard i < done else { return #"{"characterName":"\#(who)","line":"\#(line)"}"# }
            return #"{"characterName":"\#(who)","line":"\#(line)","audioUrl":"/uploads/voiceover/\#(i).mp3","duration":1.2,"voiceId":"\#(voice)","voiceModel":"eleven_multilingual_v2","audioLine":"\#(line)","voiceSettings":{"stability":0.5,"similarity":0.75}}"#
        }
        return #"{"data":{"id":"rp1","projectId":"p1","name":"Avsnitt 1","sceneIds":[],"voiceAssignments":{"ANNA":"made-up-voice-a","BO":"made-up-voice-b"},"status":"\#(status)","segments":[\#(segments.joined(separator: ","))]}}"#
    }

    static func play(_ json: String) throws -> RadioPlay {
        struct Envelope: Decodable { var data: RadioPlay }
        return try JSONDecoder().decode(Envelope.self, from: Data(json.utf8)).data
    }

    /// The waits `follow` asked for (it never sleeps here).
    final class Waits: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Duration] = []
        func add(_ d: Duration) { lock.withLock { list.append(d) } }
        var all: [Duration] { lock.withLock { list } }
    }

    // MARK: - Generating: read again, and how far it has come

    @Test func whileGeneratingThePlayIsReadAgainWithTheBackoffAndSaysHowFarItHasCome() async throws {
        let server = PlayServer("fix1-radio-follow")
        server.call {
            server.reads = [Self.playJSON(status: "generating", done: 1), Self.playJSON(status: "generating", done: 2),
                            Self.playJSON(status: "generating", done: 4), Self.playJSON(status: "draft", done: 4)]
        }
        let waits = Waits()
        var seen: [String] = []
        let last = await RadioPlayFollow.follow("rp1", api: server.api, sleep: { waits.add($0) }) { play in
            seen.append(RadioPlayFollow.progress(play))
        }
        #expect(waits.all == [.seconds(2), .seconds(4), .seconds(8), .seconds(15)], "2, 4 and 8 s, then every 15 s")
        #expect(seen == ["Repliker klara: 1 av 5.", "Repliker klara: 2 av 5.", "Repliker klara: 4 av 5.", "Repliker klara: 4 av 5."])
        // A play a stopped helper left `generating` comes back as the draft it is, with its lines.
        #expect(last?.status == .draft && last?.linesDone() == 4)
        #expect(server.call { server.readCount } == 4, "it stops reading once the play is not generating")
        #expect((0..<6).map { RadioPlayFollow.delay(read: $0) } == [.seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(15), .seconds(15)])
    }

    @Test func aFollowWhoseTaskIsCancelledStopsReading() async throws {
        let server = PlayServer("fix1-radio-follow-cancelled")
        server.call { server.reads = [Self.playJSON(status: "generating", done: 1)] }
        // The third wait lasts until the sheet closes, so the cancel always comes during a wait,
        // with no read on its way. (Cancelled at a moment of its own, a read sent just before the
        // cancel could reach the stub after `follow` had returned, also after
        // `StubProtocol.inFlight` was 0: block paths and block filmfix saw one read more than had
        // been read back, under load.)
        let waits = Counter()
        let task = Task { @MainActor in
            await RadioPlayFollow.follow("rp1", api: server.api, sleep: { _ in
                if waits.next() >= 2 { try await Task.sleep(for: .seconds(60)) } else { try await Task.sleep(for: .milliseconds(5)) }
            }) { _ in }
        }
        await TestWait.until { waits.value >= 3 }
        #expect(server.call { server.readCount } == 2, "a read after each of the two waits that ended")
        task.cancel()
        #expect(await task.value == nil)
        try await Task.sleep(for: .milliseconds(60))
        #expect(server.call { server.readCount } == 2, "no read after the sheet closed")
    }

    /// The sheet, by its source (the app target has no unit tests): Generera is off while the play
    /// is being generated, the line under it says so and how far it has come, the reads follow the
    /// status, and Avbryt is shown only by a server that has it, sent through `RadioPlayFollow.cancel`.
    @Test @concurrent nonisolated func theSheetIsOffWhileGeneratingAndOffersAvbrytOnlyFromAServerThatHasIt() async throws {
        let sheet = try HitTargetTests.source("AudioTools/RadioPlaySheet.swift")
        #expect(sheet.contains(".disabled(effective.generateBlocker != nil || busy != nil || status == .generating || cost.lines == 0 || !session.canEdit)"))
        #expect(sheet.contains(#"Text(verbatim: [L("radioPlaySheet.inProgress"), RadioPlayFollow.progress(play)].joined(separator: " "))"#))
        #expect(sheet.contains(".task(id: status == .generating)") && sheet.contains("await RadioPlayFollow.follow(play.id, api: session.api)"))
        #expect(sheet.contains("if status == .generating, resumable {"))
        #expect(sheet.contains("resumes = session.api.serverResumesRadioPlays()"))
        #expect(sheet.contains("let request = RadioPlayFollow.cancel(play.id, api: session.api)"))
        #expect(!sheet.contains("session.api.cancelRadioPlay("), "the cancel is never sent from the sheet's own task")
    }

    // MARK: - Avbryt (the Stop rule)

    @Test func avbrytReachesTheServerEvenWhenTheSheetsTaskIsCancelled() async throws {
        let server = PlayServer("fix1-radio-cancel")
        server.call { server.cancelAnswer = Self.playJSON(status: "draft", done: 2) }
        let api = server.api
        // The sheet's task: cancelled (the sheet is closing) when Avbryt is pressed in it.
        let sheetTask = Task { () -> Result<RadioPlay, Error> in
            while !Task.isCancelled { await Task.yield() }
            #expect(Task.isCancelled, "the press comes from a task that is cancelled")
            return await RadioPlayFollow.cancel("rp1", api: api).result
        }
        sheetTask.cancel()
        let stopped = try await sheetTask.value.get()
        #expect(server.call { server.cancels } == 1, "the cancel reached the server")
        #expect(stopped.status == .draft && stopped.linesDone() == 2, "the answer is the play, with the lines made so far")
        // The server waits up to 30 s for the line on its way: the request's own limit is longer.
        #expect(server.call { server.cancelTimeouts } == [RadioPlayFollow.cancelTimeout])
        #expect(RadioPlayFollow.cancelTimeout > RadioPlayFollow.serverCancelWait + 10)
    }

    // MARK: - An older server

    @Test func anOlderServerGivesNoAvbrytAndANewerOneIsRemembered() async {
        let old = PlayServer("fix1-radio-old", old: true)
        #expect(await old.api.serverResumesRadioPlays() == false, "no flag: no Avbryt")
        let new = PlayServer("fix1-radio-new")
        let api = new.api
        #expect(await api.serverResumesRadioPlays() == true)
        #expect(await api.serverResumesRadioPlays() == true)
        #expect(ServerInfo(radioPlayResume: true).radioPlayResume == true)
        let decoded = try? JSONDecoder().decode(ServerInfo.self, from: Data(#"{"radioPlayResume":true}"#.utf8))
        #expect(decoded?.radioPlayResume == true)
        let missing = try? JSONDecoder().decode(ServerInfo.self, from: Data(#"{}"#.utf8))
        #expect(missing?.radioPlayResume == nil)
    }

    // MARK: - Generera asks with only the missing lines (1c)

    static let catalogJSON = #"""
    {"models":[],"videoModels":[],
     "voiceModels":[{"id":"eleven_multilingual_v2","name":"Eleven Multilingual v2","provider":"elevenlabs","tried":false,
       "price":{"amount":0.08,"currency":"USD","per":"1000 characters","rule":"Text to Speech $0.08 per 1,000 characters (multilingual models)","endpoint":"text-to-speech","source":"https://elevenlabs.io/pricing/api","asOf":"2026-11-19","quote":"…"}},
      {"id":"eleven_v4","name":"Eleven v4","provider":"elevenlabs","tried":false,"price":null,
       "priceUnknown":{"why":"billed through Text to Dialogue, which has no listed price: …","source":{"url":"https://elevenlabs.io/pricing/api","date":"2026-11-19","quote":"…"}}}]}
    """#

    @Test func theCostIsOnlyTheLinesThatAreMissingOrHaveChanged() throws {
        let play = try Self.play(Self.playJSON(status: "draft", done: 2))
        let lines = play.segments.map(\.line)
        // Two lines have their sound: three are made, and only their characters are billed.
        let cost = RadioPlayGenerateCost(play, chosen: nil, catalog: nil)
        #expect(cost.lines == 3 && cost.kept == 2)
        #expect(cost.characters == lines[2...].reduce(0) { $0 + $1.count })
        #expect(cost.characters < play.billableCharacters, "not every line, as before")
        #expect(play.linesToGenerate() == [2, 3, 4])

        // A line whose text changed after it was made is made again.
        var changed = play
        changed.segments[1].line = "Jag hinner, ändå."
        #expect(changed.linesToGenerate() == [1, 2, 3, 4])
        // Another voice for ANNA: her line with sound is made again.
        var recast = play
        recast.voiceAssignments["ANNA"] = "made-up-voice-c"
        #expect(recast.linesToGenerate() == [0, 2, 3, 4])
        // A line from before the key (no audioLine): kept unless its voice changed, as before.
        var legacy = play
        legacy.segments[0].audioLine = nil
        legacy.segments[0].line = "Något annat."
        #expect(legacy.linesToGenerate() == [2, 3, 4])

        // Another model chosen (a server that offers the choice): the lines made in the first are made again.
        let catalog = try APIClient.decoder.decode(ModelCatalog.self, from: Data(Self.catalogJSON.utf8))
        #expect(RadioPlayGenerateCost(play, chosen: "eleven_multilingual_v2", catalog: catalog).lines == 3)
        #expect(RadioPlayGenerateCost(play, chosen: nil, catalog: catalog).lines == 3, "nil is the default, the first")
        let v4 = RadioPlayGenerateCost(play, chosen: "eleven_v4", catalog: catalog)
        #expect(v4.lines == 5 && v4.kept == 0)
        // The price rule as before: the model's price for those characters, or unknown for Eleven v4.
        #expect(VoiceModels.price("eleven_multilingual_v2", in: catalog) != nil)
        #expect(VoiceModels.price("eleven_v4", in: catalog) == nil && VoiceModels.statedUnknown("eleven_v4", in: catalog) == "Eleven v4")
        #expect(!VoiceModels.ownPriceApplies("eleven_v4", in: catalog), "an unknown price stays unknown")

        // All made: nothing to make, and nothing billed.
        let done = try Self.play(Self.playJSON(status: "completed", done: 5))
        let none = RadioPlayGenerateCost(done, chosen: nil, catalog: nil)
        #expect(none.lines == 0 && none.characters == 0 && none.kept == 5)
    }

    /// The sheet asks with the cost's lines and characters (not every line's).
    @Test @concurrent nonisolated func theSheetsPaidQuestionUsesTheMissingLines() async throws {
        let sheet = try HitTargetTests.source("AudioTools/RadioPlaySheet.swift")
        #expect(sheet.contains("characters: now.characters"))
        #expect(sheet.contains(#"verb: L("radioPlaySheet.paid.verb", count: now.lines)"#))
        #expect(!sheet.contains("characters: play.billableCharacters"), "never every line's characters")
    }
}
