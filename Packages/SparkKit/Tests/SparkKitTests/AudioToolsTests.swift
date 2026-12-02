import Foundation
import Testing
@testable import SparkKit

// MARK: - Stub that can also fail requests (for the radio-play poll fallback)

final class AudioStubProtocol: URLProtocol, @unchecked Sendable {
    enum Reply: Sendable { case json(Int, String); case bytes(Int, Data); case fail(URLError.Code) }
    typealias Handler = @Sendable (URLRequest) -> Reply
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    nonisolated(unsafe) private static var logs: [String: [String]] = [:]

    static func setHandler(_ handler: @escaping Handler, host: String) {
        lock.withLock { handlers[host] = handler; logs[host] = [] }
    }
    static func log(_ host: String) -> [String] { lock.withLock { logs[host] ?? [] } }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AudioStubProtocol.self]
        return URLSession(configuration: config)
    }()

    static func api(_ host: String) -> APIClient {
        APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                  session: session)
    }

    static func body(_ r: URLRequest) -> [String: Any] {
        guard let data = FakeShotServer.bodyData(r) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host() ?? ""
        let entry = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
        let handler = Self.lock.withLock { () -> Handler? in
            Self.logs[host, default: []].append(entry)
            return Self.handlers[host]
        } ?? { _ in .json(500, "") }
        switch handler(request) {
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .json(let status, let text):
            respond(status, Data(text.utf8), type: "application/json")
        case .bytes(let status, let data):
            respond(status, data, type: "audio/mpeg")
        }
    }
    private func respond(_ status: Int, _ data: Data, type: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: Data(json.utf8))
}

private let radioPlayJSON = #"""
{"id":"rp-1","projectId":"p-1","name":"Hörspel 1","sceneIds":["s-1","s-2"],
 "voiceAssignments":{"ANNA":"voice-anna","Narrator":"voice-narr"},
 "status":"completed","audioAssetId":null,
 "segments":[
   {"characterName":"ANNA","line":"Hej!","audioUrl":"/uploads/voiceover/a.mp3","duration":1.2},
   {"characterName":"Narrator","line":"Det regnar.","audioUrl":"/uploads/voiceover/b.mp3","duration":2},
   {"characterName":"BO","line":"Tjena","audioUrl":"/uploads/voiceover/c.mp3","duration":0.8},
   {"characterName":"ANNA","line":"Kom in."}
 ],
 "createdById":"u-1","createdAt":"2026-11-13T10:00:00.123Z","updatedAt":"2026-11-13T10:05:00.000Z"}
"""#

private let animaticJSON = #"""
{"id":"an-1","projectId":"p-1","name":"Animatic 1","sceneIds":["s-1"],"fps":24,"status":"draft","videoAssetId":null,
 "timeline":[{"shotId":"sh-1","thumbnailUrl":"/uploads/a.png","duration":2.5},
             {"shotId":"sh-2","duration":3,"transition":"fade"},
             {"shotId":"sh-3","thumbnailUrl":"/uploads/c.png","duration":1}],
 "radioPlayId":"rp-1","createdById":null,"createdAt":"2026-11-13T10:00:00Z","updatedAt":"2026-11-13T10:00:00Z"}
"""#

// MARK: - Voice-over

@Suite struct VoiceoverTests {
    @Test func decodesVoicesAndClips() throws {
        let voices = try decode([Voice].self, #"""
        [{"voiceId":"v1","name":"Rachel","category":"premade","previewUrl":"https://el.io/p.mp3"},{"voiceId":"v2","name":"Egen"}]
        """#)
        #expect(voices.map(\.id) == ["v1", "v2"])
        #expect(voices[1].category == "custom" && voices[1].previewUrl.isEmpty)

        // List row (DB) and generate response (no projectId, sceneId omitted).
        let row = try decode(Voiceover.self, #"""
        {"id":"vo-1","projectId":"p-1","url":"/uploads/voiceover/vo-1.mp3","duration":3.4,"text":"Hej","voiceId":"v1",
         "voiceName":"Rachel","sceneId":null,"createdAt":"2026-11-13T10:00:00.000Z"}
        """#)
        #expect(row.projectId == "p-1" && row.sceneId == nil && row.duration == 3.4)
        let generated = try decode(Voiceover.self, #"""
        {"id":"vo-2","url":"/uploads/voiceover/vo-2.mp3","duration":1,"text":"Hej","voiceId":"v1","voiceName":"Rachel","createdAt":"2026-11-13T10:00:00.000Z"}
        """#)
        #expect(generated.projectId == nil && generated.voiceName == "Rachel")
    }

    @Test func requestClampsAndValidates() throws {
        let r = VoiceoverRequest(text: "Hej världen", voiceId: "v1", workspaceId: "w", stability: 1.4, similarityBoost: -1)
        #expect(r.stability == 1 && r.similarityBoost == 0)
        #expect(r.billableCharacters == 11 && r.isValid)
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(r)) as? [String: Any])
        #expect(json["sceneId"] == nil)          // optional omitted, not null
        #expect(json["text"] as? String == "Hej världen" && json["workspaceId"] as? String == "w")
        #expect(!VoiceoverRequest(text: "  ", voiceId: "v", workspaceId: "w").isValid)
        #expect(!VoiceoverRequest(text: String(repeating: "a", count: 5001), voiceId: "v", workspaceId: "w").isValid)
        #expect(!VoiceoverRequest(text: "a", voiceId: "", workspaceId: "w").isValid)
    }

    /// The paid call is only exercised against a stub.
    @Test func generateSendsContractBody() async throws {
        AudioStubProtocol.setHandler({ r in
            let b = AudioStubProtocol.body(r)
            guard r.httpMethod == "POST", r.url?.path() == "/api/projects/p-1/voiceover/generate",
                  b["voiceId"] as? String == "v1", b["workspaceId"] as? String == "w-1", b["sceneId"] as? String == "s-1",
                  b["stability"] as? Double == 0.3, b["similarityBoost"] as? Double == 0.75 else { return .json(400, #"{"error":"bad"}"#) }
            return .json(200, #"{"data":{"id":"vo","url":"/uploads/voiceover/vo.mp3","duration":2.1,"text":"Hej","voiceId":"v1","voiceName":"Rachel","sceneId":"s-1","createdAt":"2026-11-13T10:00:00.000Z"}}"#)
        }, host: "vo-gen")
        let api = AudioStubProtocol.api("vo-gen")
        let clip = try await api.generateVoiceover(projectId: "p-1", VoiceoverRequest(text: "Hej", voiceId: "v1", workspaceId: "w-1", sceneId: "s-1", stability: 0.3))
        #expect(clip.url == "/uploads/voiceover/vo.mp3" && clip.sceneId == "s-1")
        #expect(AudioStubProtocol.log("vo-gen") == ["POST /api/projects/p-1/voiceover/generate"])
    }

    @Test func voicesQueryAndElevenLabsErrorSurface() async throws {
        AudioStubProtocol.setHandler({ r in
            r.url?.query()?.contains("workspaceId=w-9") == true
                ? .json(500, #"{"error":"ELEVENLABS_API_KEY not configured. Add it in Settings > API Keys."}"#)
                : .json(400, #"{"error":"Missing workspace reference"}"#)
        }, host: "vo-voices")
        let api = AudioStubProtocol.api("vo-voices")
        await #expect(throws: APIError.server(status: 500, message: "ELEVENLABS_API_KEY not configured. Add it in Settings > API Keys.")) {
            _ = try await api.voices(workspaceId: "w-9")
        }
    }
}

// MARK: - Radio play

@Suite struct RadioPlayTests {
    @Test func decodesAndDerives() throws {
        let rp = try decode(RadioPlay.self, radioPlayJSON)
        #expect(rp.status == .completed && rp.segments.count == 4)
        #expect(rp.characters == ["ANNA", "Narrator", "BO"])
        #expect(rp.billableCharacters == 4 + 11 + 5 + 7)
        #expect(!rp.isGenerated)                   // last segment has no audio
        // jsonb key order: shorter keys first, so "ANNA" (4) beats "Narrator" (8).
        #expect(rp.fallbackVoiceId == "voice-anna")
        #expect(rp.voiceId(for: "BO") == "voice-anna")
        #expect(rp.voiceId(for: "Narrator") == "voice-narr")
        #expect(rp.generateBlocker == nil)
    }

    @Test func toleratesNullsAndUnknownStatus() throws {
        let rp = try decode(RadioPlay.self, #"""
        {"id":"r","projectId":"p","name":"x","sceneIds":null,"voiceAssignments":null,"status":"weird","segments":null,
         "createdById":null,"createdAt":"2026-11-13T10:00:00Z","updatedAt":"2026-11-13T10:00:00Z"}
        """#)
        #expect(rp.sceneIds.isEmpty && rp.voiceAssignments.isEmpty && rp.status == .draft)
        #expect(rp.generateBlocker != nil && rp.fallbackVoiceId == nil)
    }

    @Test func fallbackFollowsJsonbOrdering() {
        #expect(RadioPlay.fallbackVoice(in: ["Zed": "z", "Bertil": "b", "Al": "a"]) == "a")
        #expect(RadioPlay.fallbackVoice(in: ["BB": "2", "AB": "1"]) == "1")
        #expect(RadioPlay.fallbackVoice(in: ["Åsa": "å", "Olle": "o"]) == "o")   // "Åsa" is 4 bytes in UTF-8, "Olle" too; "O" < "Å"
        #expect(RadioPlay.fallbackVoice(in: [:]) == nil)
    }

    @Test func scheduleUsesMeasuredDurationsAndSkipsSilentSegments() throws {
        let rp = try decode(RadioPlay.self, radioPlayJSON)
        let s = RadioPlaySchedule(segments: rp.segments, measured: [1: 2.5])
        #expect(s.items.map(\.index) == [0, 1, 2])
        #expect(s.items.map(\.start) == [0, 1.2, 3.7])
        #expect(abs(s.duration - 4.5) < 1e-9)
        #expect(s.item(at: 2)?.index == 1 && s.item(at: 10) == nil)
        let gapped = RadioPlaySchedule(segments: rp.segments, gap: 0.5)
        #expect(gapped.items.map(\.start) == [0, 1.7, 4.2])
    }

    @Test func crudRequestsMatchContract() async throws {
        AudioStubProtocol.setHandler({ r in
            let path = r.url?.path() ?? "", b = AudioStubProtocol.body(r)
            switch (r.httpMethod ?? "", path) {
            case ("POST", "/api/projects/p-1/radio-play"):
                guard b["name"] as? String == "Hörspel 1", (b["sceneIds"] as? [String]) == ["s-1", "s-2"],
                      (b["voiceAssignments"] as? [String: String]) == [:] else { return .json(400, #"{"error":"bad create"}"#) }
                return .json(200, #"{"data":\#(radioPlayJSON)}"#)
            case ("PATCH", "/api/radio-plays/rp-1"):
                guard b["name"] == nil, (b["voiceAssignments"] as? [String: String]) == ["ANNA": "v9"] else { return .json(400, #"{"error":"bad patch"}"#) }
                return .json(200, #"{"data":\#(radioPlayJSON)}"#)
            case ("GET", "/api/projects/p-1/radio-plays"): return .json(200, #"{"data":[\#(radioPlayJSON)]}"#)
            case ("DELETE", "/api/radio-plays/rp-1"): return .json(200, #"{"data":{"success":true}}"#)
            default: return .json(404, #"{"error":"Not found"}"#)
            }
        }, host: "rp-crud")
        let api = AudioStubProtocol.api("rp-crud")
        _ = try await api.createRadioPlay(projectId: "p-1", name: "Hörspel 1", sceneIds: ["s-1", "s-2"])
        _ = try await api.updateRadioPlay("rp-1", voiceAssignments: ["ANNA": "v9"])
        #expect(try await api.radioPlays(projectId: "p-1").count == 1)
        try await api.deleteRadioPlay("rp-1")
    }

    @Test func generateReturnsCompletedPlay() async throws {
        AudioStubProtocol.setHandler({ r in
            r.httpMethod == "POST" && r.url?.path() == "/api/radio-plays/rp-1/generate" && FakeShotServer.bodyData(r) == nil
                ? .json(200, #"{"data":\#(radioPlayJSON)}"#) : .json(400, #"{"error":"bad"}"#)
        }, host: "rp-gen")
        let rp = try await AudioStubProtocol.api("rp-gen").generateRadioPlay("rp-1")
        #expect(rp.status == .completed)
        #expect(AudioStubProtocol.log("rp-gen") == ["POST /api/radio-plays/rp-1/generate"])
    }

    /// A dropped generate request is never re-sent (it would re-bill); the client polls instead.
    @Test func generateTimeoutFallsBackToPolling() async throws {
        let polls = Counter()
        AudioStubProtocol.setHandler({ r in
            if r.httpMethod == "POST" { return .fail(.timedOut) }
            let n = polls.next()
            let status = n < 2 ? "generating" : "completed"
            return .json(200, #"{"data":\#(radioPlayJSON.replacingOccurrences(of: #""status":"completed""#, with: #""status":"\#(status)""#))}"#)
        }, host: "rp-poll")
        let seen = Counter()
        let rp = try await AudioStubProtocol.api("rp-poll").generateRadioPlay("rp-1", pollInterval: .milliseconds(10)) { _ in _ = seen.next() }
        #expect(rp.status == .completed)
        #expect(seen.value == 3)
        let log = AudioStubProtocol.log("rp-poll")
        #expect(log.filter { $0.hasPrefix("POST") }.count == 1)
        #expect(log.filter { $0 == "GET /api/radio-plays/rp-1" }.count == 3)
    }

    @Test func generateTimeoutThenRevertedToDraftThrows() async throws {
        AudioStubProtocol.setHandler({ r in
            if r.httpMethod == "POST" { return .fail(.timedOut) }
            return .json(200, #"{"data":\#(radioPlayJSON.replacingOccurrences(of: #""status":"completed""#, with: #""status":"draft""#))}"#)
        }, host: "rp-revert")
        await #expect(throws: APIError.self) {
            _ = try await AudioStubProtocol.api("rp-revert").generateRadioPlay("rp-1", pollInterval: .milliseconds(10))
        }
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func next() -> Int { lock.withLock { defer { n += 1 }; return n } }
}

final class BodyLog: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [[String: Any]] = []
    var all: [[String: Any]] { lock.withLock { bodies } }
    func append(_ b: [String: Any]) { lock.withLock { bodies.append(b) } }
}

// MARK: - Animatic

@Suite struct AnimaticTests {
    @Test func decodesAndSchedules() throws {
        let a = try decode(Animatic.self, animaticJSON)
        #expect(a.fps == 24 && a.radioPlayId == "rp-1" && a.timeline.count == 3)
        #expect(a.timeline[1].thumbnailUrl == nil && a.timeline[1].transition == "fade")
        #expect(a.duration == 6.5)
        let s = AnimaticSchedule(a.timeline)
        #expect(s.items.map(\.start) == [0, 2.5, 5.5])
        #expect(s.item(at: 0)?.index == 0 && s.item(at: 2.5)?.index == 1 && s.item(at: 6)?.index == 2)
        #expect(s.item(at: 99)?.index == 2)       // holds the last frame
        #expect(AnimaticSchedule.frame(at: 1.5, fps: 24) == 36)
    }

    @Test func zeroDurationsFallBackToDefault() {
        let s = AnimaticSchedule([.init(shotId: "a", duration: 0), .init(shotId: "b", duration: 1)])
        #expect(s.items.map(\.start) == [0, 3])
        #expect(AnimaticSchedule([]).item(at: 0) == nil)
    }

    @Test func dissolveTiming() {
        let s = AnimaticSchedule([.init(shotId: "a", duration: 2, transition: "dissolve"),   // first: nothing to fade from
                                  .init(shotId: "b", duration: 2, transition: "dissolve"),
                                  .init(shotId: "c", duration: 0.6, transition: "fade"),
                                  .init(shotId: "d", duration: 1, transition: "cut"),
                                  .init(shotId: "e", duration: 1)])
        #expect(s.items.map { s.fadeIn(of: $0) } == [0, 0.5, 0.3, 0, 0])
        #expect(AnimaticSchedule.dissolveOpacity(elapsed: 0.25, fade: 0.5) == 0.5)
        #expect(AnimaticSchedule.dissolveOpacity(elapsed: -1, fade: 0.5) == 0)
        #expect(AnimaticSchedule.dissolveOpacity(elapsed: 3, fade: 0.5) == 1)
        #expect(AnimaticSchedule.dissolveOpacity(elapsed: 0, fade: 0) == 1)

        let mid = s.blend(at: 2.25)
        #expect(mid?.incoming.index == 1 && mid?.outgoing?.index == 0 && mid?.opacity == 0.5)
        #expect(s.blend(at: 2)?.opacity == 0 && s.blend(at: 2)?.outgoing?.index == 0)
        #expect(s.blend(at: 2.5) == AnimaticSchedule.Blend(incoming: s.items[1], outgoing: nil, opacity: 1))
        #expect(s.blend(at: 1)?.outgoing == nil && s.blend(at: 1)?.opacity == 1)
        #expect(s.blend(at: 4.6)?.outgoing == nil)       // cut into "d"
        #expect(abs((s.blend(at: 4.15)?.opacity ?? 0) - 0.5) < 1e-9 && s.blend(at: 4.15)?.outgoing?.index == 1)
        #expect(AnimaticSchedule([]).blend(at: 0) == nil)
    }

    @Test func videoFramesBlendDuringDissolvesWithoutChangingLength() {
        typealias F = AnimaticSchedule.VideoFrame
        let s = AnimaticSchedule([.init(shotId: "a", duration: 1), .init(shotId: "b", duration: 1, transition: "dissolve")])
        let plan = s.videoFrames(fps: 10)
        #expect(plan.totalFrames == 20)
        let fades = (0..<5).map { F(frame: 10 + $0, shot: 1, previous: 0, opacity: Double($0) / 5) }
        #expect(plan.frames == [F(frame: 0, shot: 0)] + fades + [F(frame: 15, shot: 1), F(frame: 19, shot: 1)])

        // Cuts only: one image per shot; no duplicate final frame when the last shot is one frame long.
        let cuts = AnimaticSchedule([.init(shotId: "a", duration: 1), .init(shotId: "b", duration: 0.1)]).videoFrames(fps: 10)
        #expect(cuts.totalFrames == 11 && cuts.frames == [F(frame: 0, shot: 0), F(frame: 10, shot: 1)])
        // Same length with and without the dissolve.
        let noFade = AnimaticSchedule([.init(shotId: "a", duration: 1), .init(shotId: "b", duration: 1)]).videoFrames(fps: 10)
        #expect(noFade.totalFrames == plan.totalFrames && noFade.frames == [F(frame: 0, shot: 0), F(frame: 10, shot: 1), F(frame: 19, shot: 1)])
        // Fractional fade (0.5 s at 25 fps = 12.5 frames → 13 blended frames, the last one nearly opaque).
        let odd = AnimaticSchedule([.init(shotId: "a", duration: 1), .init(shotId: "b", duration: 2, transition: "dissolve")]).videoFrames(fps: 25)
        #expect(odd.totalFrames == 75 && odd.frames.filter { $0.previous == 0 }.count == 13)
        #expect(odd.frames.allSatisfy { $0.opacity >= 0 && $0.opacity <= 1 })
        #expect(Set(odd.frames.map(\.frame)).count == odd.frames.count && odd.frames.map(\.frame) == odd.frames.map(\.frame).sorted())
    }

    @Test func patchRelinksRadioPlayWithExplicitNull() async throws {
        let bodies = BodyLog()
        AudioStubProtocol.setHandler({ r in
            bodies.append(AudioStubProtocol.body(r))
            return .json(200, #"{"data":\#(animaticJSON)}"#)
        }, host: "an-relink")
        let api = AudioStubProtocol.api("an-relink")
        _ = try await api.updateAnimatic("an-1", radioPlay: .link("rp-2"))
        _ = try await api.updateAnimatic("an-1", radioPlay: .unlink)
        _ = try await api.updateAnimatic("an-1", name: "N")
        _ = try await api.updateAnimatic("an-1", radioPlay: .to(""))
        let b = bodies.all
        #expect(b.count == 4)
        #expect(b[0]["radioPlayId"] as? String == "rp-2" && Set(b[0].keys) == ["radioPlayId"])
        #expect(b[1]["radioPlayId"] is NSNull && Set(b[1].keys) == ["radioPlayId"])   // explicit JSON null
        #expect(Set(b[2].keys) == ["name"])                                           // untouched link: key omitted
        #expect(b[3]["radioPlayId"] is NSNull)
        #expect(Animatic.RadioPlayChange.to("x") == .link("x") && Animatic.RadioPlayChange.to(nil) == .unlink)
    }

    @Test func entryEncodingOmitsEmptyOptionals() throws {
        let data = try APIClient.encoder.encode([Animatic.Entry(shotId: "a", thumbnailUrl: nil, duration: 2),
                                                 Animatic.Entry(shotId: "b", thumbnailUrl: "", duration: -1, transition: "cut")])
        let list = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(Set(list[0].keys) == ["shotId", "duration"])
        #expect(list[1]["duration"] as? Double == 3 && list[1]["transition"] as? String == "cut" && list[1]["thumbnailUrl"] == nil)
    }

    @Test func entryFromShotPrefersSelectedTakeImage() throws {
        var shot = Shot(id: "sh", sceneId: "s", name: "A", thumbnailUrl: "/uploads/old.png", duration: 4.5)
        #expect(Animatic.Entry(shot: shot).thumbnailUrl == "/uploads/old.png")
        #expect(Animatic.Entry(shot: shot).duration == 4.5)
        let takes = try decode([Take].self, #"""
        [{"id":"t1","shotId":"sh","assetId":"a1","version":1,"isSelected":true,
          "asset":{"id":"a1","type":"video","url":"/uploads/clip.mp4","thumbnailUrl":null}}]
        """#)
        shot.takes = takes
        shot.duration = nil
        let e = Animatic.Entry(shot: shot)
        #expect(e.thumbnailUrl == "/uploads/old.png" && e.duration == 3)    // video take without thumbnail
        shot.takes?[0].asset?.url = "/uploads/new.png"
        let old = Animatic.Entry(shotId: "sh", thumbnailUrl: "/x.png", duration: 7, transition: "fade")
        #expect(old.refreshed(from: shot) == Animatic.Entry(shotId: "sh", thumbnailUrl: "/uploads/new.png", duration: 7, transition: "fade"))
    }

    @Test func crudRequestsMatchContract() async throws {
        AudioStubProtocol.setHandler({ r in
            let path = r.url?.path() ?? "", b = AudioStubProtocol.body(r)
            switch (r.httpMethod ?? "", path) {
            case ("POST", "/api/projects/p-1/animatic"):
                guard b["radioPlayId"] as? String == "rp-1", (b["sceneIds"] as? [String]) == ["s-1"] else { return .json(400, #"{"error":"bad"}"#) }
                return .json(200, #"{"data":\#(animaticJSON)}"#)
            case ("PATCH", "/api/animatics/an-1"):
                let tl = b["timeline"] as? [[String: Any]]
                guard b["fps"] as? Int == 120, tl?.count == 1, tl?[0]["shotId"] as? String == "sh-3", b["name"] == nil
                else { return .json(400, #"{"error":"bad patch"}"#) }
                return .json(200, #"{"data":\#(animaticJSON)}"#)
            case ("POST", "/api/animatics/an-1/generate"):
                return .json(200, #"{"data":\#(animaticJSON.replacingOccurrences(of: #""status":"draft""#, with: #""status":"completed""#))}"#)
            case ("DELETE", "/api/animatics/an-1"): return .json(200, #"{"data":{"success":true}}"#)
            default: return .json(404, #"{"error":"Not found"}"#)
            }
        }, host: "an-crud")
        let api = AudioStubProtocol.api("an-crud")
        _ = try await api.createAnimatic(projectId: "p-1", name: "A", sceneIds: ["s-1"], radioPlayId: "rp-1")
        _ = try await api.updateAnimatic("an-1", timeline: [.init(shotId: "sh-3", duration: 1)], fps: 500)
        #expect(try await api.markAnimaticCompleted("an-1").status == .completed)
        try await api.deleteAnimatic("an-1")
    }
}

// MARK: - Placing clips on the audio track

@Suite struct AudioPlacementTests {
    @Test func linkSendsExplicitNullWhenUnlinking() async throws {
        AudioStubProtocol.setHandler({ r in
            guard let data = FakeShotServer.bodyData(r) else { return .json(400, "") }
            return String(decoding: data, as: UTF8.self).contains(#""linkedShotId":null"#)
                ? .json(200, #"{"data":{"success":true}}"#) : .json(400, #"{"error":"no null"}"#)
        }, host: "link")
        try await AudioStubProtocol.api("link").linkAudio("a", projectId: "p", to: nil)
    }

    @Test func downloadsUploadsAndLinks() async throws {
        let audioTrack = #"{"id":"tr-1","projectId":"p-1","sceneId":"s-1","filename":"tr-1.wav","originalName":"Rachel - Hej.mp3","url":"/uploads/audio/tr-1.wav","duration":2,"waveform":[0.1,0.5],"startTime":0,"endTime":2,"timelineOffset":0}"#
        AudioStubProtocol.setHandler({ r in
            switch (r.httpMethod ?? "", r.url?.path() ?? "") {
            case ("GET", "/uploads/voiceover/vo.mp3"): return .bytes(200, Data("ID3fake".utf8))
            case ("POST", "/api/projects/p-1/audio/upload"):
                let text = String(decoding: FakeShotServer.bodyData(r) ?? Data(), as: UTF8.self)
                guard text.contains(#"filename="Rachel - Hej.mp3""#), text.contains("ID3fake"), text.contains(#"name="sceneId""#)
                else { return .json(400, #"{"error":"bad upload"}"#) }
                return .json(200, #"{"data":\#(audioTrack)}"#)
            case ("PATCH", "/api/projects/p-1/audio/tr-1"):
                let b = AudioStubProtocol.body(r)
                return b["linkedShotId"] as? String == "sh-1" && b["clipRelativeOffset"] as? Double == 0.5
                    ? .json(200, #"{"data":{"success":true}}"#) : .json(400, #"{"error":"bad patch"}"#)
            default: return .json(404, #"{"error":"Not found"}"#)
            }
        }, host: "place")
        let track = try await AudioStubProtocol.api("place").placeAudioOnTimeline(
            sourceURL: "/uploads/voiceover/vo.mp3", fileName: "Rachel / Hej", projectId: "p-1", sceneId: "s-1",
            placement: .linked(shotId: "sh-1", offset: 0.5), downloader: AudioStubProtocol.session)
        #expect(track.linkedShotId == "sh-1" && track.clipRelativeOffset == 0.5)
        #expect(AudioStubProtocol.log("place").count == 3)
    }

    @Test func failedDownloadDoesNotUpload() async {
        AudioStubProtocol.setHandler({ _ in .json(404, #"{"error":"Not found"}"#) }, host: "place-404")
        await #expect(throws: AudioPlacementError.download("HTTP 404")) {
            _ = try await AudioStubProtocol.api("place-404").placeAudioOnTimeline(
                sourceURL: "/uploads/voiceover/gone.mp3", fileName: "x", projectId: "p", sceneId: nil,
                placement: .offset(0), downloader: AudioStubProtocol.session)
        }
        #expect(AudioStubProtocol.log("place-404") == ["GET /uploads/voiceover/gone.mp3"])
    }

    @Test(.swedish) func safeFileNames() {
        #expect(APIClient.safeFileName("Rachel / \"Hej\"") == "Rachel - -Hej-")
        #expect(APIClient.safeFileName("   ") == "ljud")
    }
}

// MARK: - Live (free endpoints only; never the paid generate calls)

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveAudioToolsTests {
    @Test func radioPlayAndAnimaticLifecycleAgainstRealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live audio tools test")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene1 = try await api.createScene(storyId: story.id, name: "Sc1")
        let scene2 = try await api.createScene(storyId: story.id, name: "Sc2")
        let a = try await api.createShot(sceneId: scene1.id, name: "A", sortOrder: 0)
        let b = try await api.createShot(sceneId: scene1.id, name: "B", sortOrder: 1)
        let c = try await api.createShot(sceneId: scene2.id, name: "C", sortOrder: 0)
        _ = try await api.updateShot(a.id, ShotPatch(dialogue: "ANNA: Hej, är du där?", duration: 2))
        _ = try await api.updateShot(b.id, ShotPatch(dialogue: "Regnet smattrar mot rutan."))
        _ = try await api.updateShot(c.id, ShotPatch(dialogue: "BO: Ja."))

        // Radio play (create/list/get/patch/delete, all free).
        var rp = try await api.createRadioPlay(projectId: project.id, name: "Live hörspel", sceneIds: [scene1.id, scene2.id])
        #expect(rp.status == .draft && rp.segments.count == 3)
        #expect(Set(rp.characters) == ["ANNA", "Narrator", "BO"])
        #expect(rp.segments.first { $0.characterName == "ANNA" }?.line == "Hej, är du där?")
        #expect(rp.generateBlocker != nil)            // no voices yet; we never call generate
        rp = try await api.updateRadioPlay(rp.id, name: "Omdöpt", voiceAssignments: ["ANNA": "voice-a", "Narrator": "voice-n"])
        #expect(rp.name == "Omdöpt" && rp.voiceAssignments["ANNA"] == "voice-a")
        #expect(rp.fallbackVoiceId == "voice-a" && rp.generateBlocker == nil)
        #expect(try await api.radioPlay(rp.id).voiceAssignments.count == 2)
        #expect(try await api.radioPlays(projectId: project.id).map(\.id) == [rp.id])

        // Animatic (create/list/get/patch/generate/delete, all free).
        var an = try await api.createAnimatic(projectId: project.id, name: "Live animatic", sceneIds: [scene1.id, scene2.id], radioPlayId: rp.id)
        #expect(an.timeline.map(\.shotId) == [a.id, b.id, c.id])
        #expect(an.timeline.map(\.duration) == [2, 3, 3] && an.radioPlayId == rp.id && an.fps == 24)
        let reordered = [an.timeline[2], an.timeline[0]].map { e -> Animatic.Entry in var e = e; e.duration = 1.5; return e }
        an = try await api.updateAnimatic(an.id, name: "Klippt", timeline: reordered, fps: 12)
        #expect(an.timeline.map(\.shotId) == [c.id, a.id] && an.duration == 3 && an.fps == 12 && an.name == "Klippt")
        #expect(try await api.markAnimaticCompleted(an.id).status == .completed)
        #expect(try await api.animatic(an.id).timeline.count == 2)
        #expect(try await api.animatics(projectId: project.id).map(\.id) == [an.id])

        // Relink the soundtrack: switch to another play, clear (explicit null), set again.
        let rp2 = try await api.createRadioPlay(projectId: project.id, name: "Andra hörspelet", sceneIds: [scene2.id])
        an = try await api.updateAnimatic(an.id, radioPlay: .link(rp2.id))
        #expect(an.radioPlayId == rp2.id && an.name == "Klippt" && an.timeline.count == 2)   // other fields untouched
        #expect(try await api.animatic(an.id).radioPlayId == rp2.id)
        an = try await api.updateAnimatic(an.id, radioPlay: .unlink)
        #expect(an.radioPlayId == nil)
        #expect(try await api.animatic(an.id).radioPlayId == nil)
        an = try await api.updateAnimatic(an.id, fps: 25)                                    // no key: stays unlinked
        #expect(an.radioPlayId == nil && an.fps == 25)
        an = try await api.updateAnimatic(an.id, radioPlay: .link(rp.id))
        #expect(an.radioPlayId == rp.id)
        // Another project's radio play is refused and the link is kept.
        let other = try await api.createProject(in: workspace.id, name: "Live audio tools test (annat)")
        let otherStory = try await api.createStory(projectId: other.id, name: "S")
        let otherScene = try await api.createScene(storyId: otherStory.id, name: "Sc")
        let foreign = try await api.createRadioPlay(projectId: other.id, name: "Främmande", sceneIds: [otherScene.id])
        do {
            _ = try await api.updateAnimatic(an.id, radioPlay: .link(foreign.id))
            Issue.record("a radio play from another project was accepted")
        } catch let APIError.server(status, _, _) {
            #expect(status == 403 || status == 404)
        }
        #expect(try await api.animatic(an.id).radioPlayId == rp.id)
        try await api.deleteRadioPlay(foreign.id)
        try await api.deleteRadioPlay(rp2.id)

        // Voice-over list is free (and empty for a fresh project).
        #expect(try await api.voiceovers(projectId: project.id).isEmpty)
        // The voice list is free but needs an ElevenLabs key; without one the server says so.
        do { _ = try await api.voices(workspaceId: workspace.id) } catch let APIError.server(status, message, _) {
            #expect(status >= 500 && message.contains("ELEVENLABS") || message.contains("ElevenLabs"))
        }

        try await api.deleteAnimatic(an.id)
        try await api.deleteRadioPlay(rp.id)
        #expect(try await api.radioPlays(projectId: project.id).isEmpty)
        #expect(try await api.animatics(projectId: project.id).isEmpty)
    }

    @Test func placeClipOnAudioTrackAgainstRealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live audio placement test")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Sc")
        let shot = try await api.createShot(sceneId: scene.id, name: "A", sortOrder: 0)

        // A source clip under public /uploads (stands in for a generated voice-over).
        let wav = try makeWAV(seconds: 1)
        defer { try? FileManager.default.removeItem(at: wav) }
        let source = try await api.uploadAudio(wav, projectId: project.id, sceneId: nil)
        let placed = try await api.placeAudioOnTimeline(sourceURL: source.url, fileName: "Röst – test", projectId: project.id,
                                                        sceneId: scene.id, placement: .linked(shotId: shot.id, offset: 0.25))
        let tracks = try await api.audioTracks(projectId: project.id)
        let stored = try #require(tracks.first { $0.id == placed.id })
        #expect(stored.linkedShotId == shot.id && stored.clipRelativeOffset == 0.25 && stored.sceneId == scene.id)
        #expect(abs(stored.duration - 1) < 0.2)
        let unlinked = try await api.placeAudioOnTimeline(sourceURL: source.url, fileName: "Röst 2", projectId: project.id,
                                                          sceneId: nil, placement: .offset(4))
        #expect(try await api.audioTracks(projectId: project.id).first { $0.id == unlinked.id }?.timelineOffset == 4)

        for id in [source.id, placed.id, unlinked.id] { try await api.deleteAudio(id, projectId: project.id) }
    }
}
