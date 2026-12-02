import Foundation
import Testing
@testable import SparkKit

private let film = FrameRate(num: 24000, den: 1001)
private let ntsc = FrameRate(num: 30000, den: 1001)

/// The project's frame rate as an exact rational: the timecode, frame stepping, the ruler's
/// frame ticks and the grid shot lengths snap to all come from these functions.
@Suite(.swedish) struct FrameRateTests {
    @Test func theSupportedRatesAndSizes() {
        #expect(FrameRate.all.map(\.id) == ["24000/1001", "24/1", "25/1", "30000/1001", "30/1", "50/1", "60/1"])
        #expect(FrameRate.all.map(\.label) == ["23,976", "24", "25", "29,97", "30", "50", "60"])
        #expect(FrameRate.all.map(\.timebase) == [24, 24, 25, 30, 30, 50, 60])
        #expect(film.isNTSC && ntsc.isNTSC && !FrameRate.fps24.isNTSC)
        #expect(film.title == "23,976 bilder/s" && film.spoken == "23,976 bilder per sekund")
        // The render sheet's four sizes are kept; vertical 1080×1920 is new.
        #expect(FrameSize.all.map(\.id) == ["1280x720", "1920x1080", "2560x1440", "3840x2160", "1080x1920"])
        #expect(FrameSize.hd.menuTitle == "1080p (1920×1080)")
    }

    @Test func framesAndSecondsAreExact() {
        #expect(film.seconds(ofFrame: 24000) == 1001)
        #expect(ntsc.seconds(ofFrame: 30000) == 1001)
        #expect(film.frameIndex(1.0) == 23 && film.frameIndex(1.001) == 24)
        #expect(film.nearestFrame(1.0) == 24)
        #expect(film.nearestFrame(3600) == 86314, "an hour is 86 313.69 frames at 23.976, not 86 400")
        #expect(FrameRate.fps24.frameIndex(0.5) == 12)
        #expect(FrameRate(num: 30).frameIndex(1.0 / 3.0) == 10)
        #expect(abs(film.frameDuration - 1001.0 / 24000) < 1e-15)
    }

    @Test func everyFrameOfThreeHoursIsItsOwnFrame() {
        // The time of frame k falls in frame k, and one step further is frame k+1: no frame is
        // skipped or shown twice anywhere on a long timeline, at any rate.
        for rate in FrameRate.all {
            let last = rate.nearestFrame(3 * 3600)
            var k = 0
            while k <= last {
                let t = rate.seconds(ofFrame: k)
                #expect(rate.frameIndex(t) == k, "\(rate.id) frame \(k)")
                #expect(Timecode.stepped(t, frames: 1, rate: rate) == rate.seconds(ofFrame: k + 1), "\(rate.id) step from \(k)")
                if k > 0 { #expect(Timecode.stepped(t, frames: -1, rate: rate) == rate.seconds(ofFrame: k - 1)) }
                k += k < 2000 ? 1 : 997   // every frame at the start, then a spread to the end
            }
        }
    }

    @Test func steppingAThousandFramesLandsOnFrameAThousand() {
        for rate in [film, ntsc, FrameRate(num: 25)] {
            var t = 0.0
            for _ in 0..<1000 { t = Timecode.stepped(t, frames: 1, rate: rate) }
            #expect(t == rate.seconds(ofFrame: 1000), "no drift: each step is computed from the frame number")
            for _ in 0..<1000 { t = Timecode.stepped(t, frames: -1, rate: rate) }
            #expect(t == 0)
            #expect(Timecode.stepped(0, frames: -1, rate: rate) == 0)
            // From inside a frame, a step goes to the neighbouring frame's start.
            let inside = rate.seconds(ofFrame: 24) + rate.frameDuration * 0.4
            #expect(Timecode.stepped(inside, frames: -1, rate: rate) == rate.seconds(ofFrame: 23))
            #expect(Timecode.stepped(inside, frames: 1, rate: rate) == rate.seconds(ofFrame: 25))
        }
    }

    @Test func timecodeIsNonDropAtNTSCRates() {
        #expect(Timecode.frames(0, rate: film) == "0:00:00")
        #expect(Timecode.frames(film.seconds(ofFrame: 23), rate: film) == "0:00:23")
        #expect(Timecode.frames(film.seconds(ofFrame: 24), rate: film) == "0:01:00")
        #expect(Timecode.frames(1.0, rate: film) == "0:00:23", "one second on the clock is not yet 24 frames")
        // 86 400 frames are an hour of timecode: 3603.6 s on the clock.
        #expect(Timecode.frames(3603.6, rate: film) == "60:00:00")
        #expect(Timecode.frames(ntsc.seconds(ofFrame: 1799), rate: ntsc) == "0:59:29")
        #expect(Timecode.frames(ntsc.seconds(ofFrame: 1800), rate: ntsc) == "1:00:00", "no numbers dropped at the minute")
        // Whole rates read as they always did.
        #expect(Timecode.frames(19.7, rate: .fps24) == "0:19:16" && Timecode.frames(19.7, fps: 24) == "0:19:16")
        #expect(Timecode.frames(62.04, rate: FrameRate(num: 25)) == "1:02:01")
        #expect(Timecode.frames(0.5, rate: FrameRate(num: 50)) == "0:00:25")
        // Changing the rate changes what the same moment reads as.
        #expect(Timecode.frames(10.5, rate: .fps24) == "0:10:12" && Timecode.frames(10.5, rate: FrameRate(num: 25)) == "0:10:12"
                && Timecode.frames(10.5, rate: FrameRate(num: 60)) == "0:10:30" && Timecode.frames(10.5, rate: film) == "0:10:11")
    }

    @Test func shotLengthsSnapToWholeFrames() {
        // A drag to 2.5 s: 60 frames at 24, 59.94 → 60 frames at 23.976 (2.5025 s), 62.5 → 63 at 25.
        #expect(FrameRate.fps24.snapped(2.5) == 2.5)
        #expect(film.snapped(2.5) == film.seconds(ofFrame: 60) && abs(film.snapped(2.5) - 2.5025) < 1e-12)
        #expect(FrameRate(num: 25).snapped(2.51) == 63.0 / 25)
        #expect(ntsc.snapped(1.0) == ntsc.seconds(ofFrame: 30))
        for rate in FrameRate.all {
            for length in [0.5, 0.74, 1.0, 2.55, 3.0, 61.3] {
                let snapped = rate.snapped(length)
                let frames = snapped * Double(rate.num) / Double(rate.den)
                #expect(abs(frames - frames.rounded()) < 1e-9, "\(rate.id): \(length) → \(snapped)")
                #expect(abs(snapped - length) <= rate.frameDuration / 2 + 1e-12)
                #expect(rate.snapped(snapped) == snapped, "snapping twice changes nothing")
            }
        }
    }

    @Test func cumulativeFramesOverALongTimelineNeverDrift() {
        // Shots snapped to the grid one after the other: the end of shot n is on a frame, and
        // it is the frame the server's render cuts on (cumulative rounding of the same sum).
        for rate in [film, ntsc] {
            var seed: UInt64 = 7
            var t = 0.0
            var frames = 0
            for _ in 0..<3000 {
                seed = (seed &* 1103515245 &+ 12345) % 2147483648
                let length = rate.snapped(0.2 + Double(seed) / 2147483648 * 9.8)
                frames += rate.nearestFrame(length)
                t += length
                #expect(rate.nearestFrame(t) == frames)
                #expect(abs(t - rate.seconds(ofFrame: frames)) < 1e-6)
            }
            #expect(t > 4 * 3600)
        }
    }
}

@Suite(.swedish) struct ProjectFormatModelTests {
    @Test func aProjectWithoutFormatIs24Fps1080p() throws {
        let old = try APIClient.decoder.decode(ProjectDetail.self, from: Data(#"{"id":"p","workspaceId":"w","name":"P","stories":[]}"#.utf8))
        #expect(old.format == .standard && old.format.rate == .fps24 && old.format.size == .hd)
        let row = #"{"id":"p","workspaceId":"w","name":"P","createdById":"u","createdAt":"2026-11-15T09:12:00.000Z","updatedAt":"2026-11-15T09:12:00.000Z""#
        let listed = try APIClient.decoder.decode(Project.self, from: Data((row + "}").utf8))
        #expect(listed.format == .standard)
        let set = try APIClient.decoder.decode(Project.self, from: Data((row + #","fpsNum":24000,"fpsDen":1001,"frameWidth":3840,"frameHeight":2160}"#).utf8))
        #expect(set.format.rate == film && set.format.size.title == "4K")
        #expect(set.format.summary == "23,976 bilder/s · 4K (3840×2160)")
    }

    @Test func impossibleOrUnknownValues() {
        #expect(ProjectFormat(fpsNum: 0, fpsDen: 1, frameWidth: 0, frameHeight: 0) == .standard)
        #expect(ProjectFormat(fpsNum: 24, fpsDen: nil, frameWidth: 1920, frameHeight: nil) == .standard)
        // A value the app does not list (set by another client) is kept and offered.
        let odd = ProjectFormat(fpsNum: 48, fpsDen: 1, frameWidth: 2048, frameHeight: 858)
        #expect(odd.rate.label == "48" && odd.size.menuTitle == "2048×858 (2048×858)")
        #expect(odd.rateChoices.count == FrameRate.all.count + 1 && odd.sizeChoices.last == odd.size)
        #expect(ProjectFormat.standard.rateChoices == FrameRate.all)
    }

    @Test func thePatchSendsTheRateAndTheSizeAsPairs() throws {
        let patch = ProjectFormatPatch(ProjectFormat(rate: film, size: FrameSize.all[4]))
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(patch)) as? [String: Int])
        #expect(json == ["fpsNum": 24000, "fpsDen": 1001, "frameWidth": 1080, "frameHeight": 1920])
    }

    @Test func theAgentAPIReadsTheFormat() {
        let fields = ProjectFormat(rate: film, size: .hd).agentFields
        #expect(fields["frameRate"] == .object(["num": .number(24000), "den": .number(1001), "label": .string("23.976")]))
        #expect(fields["resolution"] == .object(["width": .number(1920), "height": .number(1080)]))
        // Read-only: no operation of the agent API changes a project's format.
        #expect(!AgentOperations.all.contains { $0.name.lowercased().contains("format") || $0.name.lowercased().contains("fps") })
        let status = AgentOperations.all.first { $0.name == "status.get" }
        #expect(status?.summary.contains("project.frameRate") == true)
    }

    @Test func theRenderRequestStatesTheProjectsFormat() throws {
        let format = ProjectFormat(rate: film, size: FrameSize.all[3])
        let request = RenderRequest(settings: RenderSettings(), format: format, sceneIds: ["sc1"], tracks: [])
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(request)) as? [String: Any])
        // `fps` for a server from before the exact rate, `fpsNum`/`fpsDen` for the others.
        #expect(json["fps"] as? Int == 24 && json["fpsNum"] as? Int == 24000 && json["fpsDen"] as? Int == 1001)
        #expect(json["width"] as? Int == 3840 && json["height"] as? Int == 2160)
        let plain = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(
            RenderRequest(settings: RenderSettings(), sceneIds: [], tracks: []))) as? [String: Any])
        #expect(plain["fps"] as? Int == 24 && plain["fpsNum"] as? Int == 24 && plain["fpsDen"] as? Int == 1 && plain["width"] as? Int == 1920)
        // The size estimate follows the format.
        let hd = RenderSettings().estimatedMegabytes(duration: 60, format: .standard)
        let uhd50 = RenderSettings().estimatedMegabytes(duration: 60, format: ProjectFormat(rate: FrameRate(num: 50), size: FrameSize.all[3]))
        #expect(abs(uhd50 / hd - 4 * 50.0 / 24) < 1e-9)
    }

    @Test func projectUpdatedCarriesTheFormat() {
        let frame = #"{"type":"project:updated","payload":{"projectId":"p1","project":{"id":"p1","name":"P","fpsNum":25,"fpsDen":1,"frameWidth":1280,"frameHeight":720}}}"#
        guard case .projectUpdated(let id, let format)? = EventSocket.decode(Data(frame.utf8)) else {
            Issue.record("project:updated was not decoded"); return
        }
        #expect(id == "p1" && format == ProjectFormat(rate: FrameRate(num: 25), size: FrameSize.all[0]))
        // A server from before the setting sends the row without it: no format, nothing to apply.
        let old = #"{"type":"project:updated","payload":{"projectId":"p1","project":{"id":"p1","name":"Nytt namn"}}}"#
        guard case .projectUpdated(_, let none)? = EventSocket.decode(Data(old.utf8)) else { Issue.record("not decoded"); return }
        #expect(none == nil)
    }
}

/// The store's format: read from the project, changed at once and saved, followed from events.
@MainActor
@Suite(.swedish) struct ProjectStoreFormatTests {
    final class Server: @unchecked Sendable {
        let lock = NSLock()
        var row: [String: Any] = ["id": "p1", "workspaceId": "w", "name": "P", "createdById": "u",
                                  "createdAt": "2026-11-15T09:12:00.000Z", "updatedAt": "2026-11-15T09:12:00.000Z"]
        var patches: [[String: Any]] = []
        var status = 200
        /// A server from before the setting: it ignores the fields.
        var ignoresFormat = false

        func handle(_ r: URLRequest) -> (Int, String) {
            lock.lock(); defer { lock.unlock() }
            func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self) }
            switch (r.httpMethod!, r.url!.path) {
            case ("GET", "/api/projects/p1"):
                var detail = row
                detail["myRole"] = "editor"
                detail["stories"] = [[String: Any]]()
                return (200, json(detail))
            case ("PATCH", "/api/projects/p1"):
                let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                patches.append(body)
                guard status == 200 else { return (status, #"{"error":"You have view access to this project"}"#) }
                if !ignoresFormat { for (k, v) in body { row[k] = v } }
                return (200, json(row))
            default:
                return (404, #"{"error":"not found"}"#)
            }
        }
    }

    func make(_ host: String, _ server: Server) -> ProjectStore {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        return ProjectStore(api: api, projectId: "p1")
    }

    @Test func theFormatIsTheProjectsAndIsSaved() async {
        let server = Server()
        let store = make("format-save", server)
        #expect(store.format == .standard, "before the project has loaded")
        await store.load()
        #expect(store.format == .standard, "a project that never set one")

        let chosen = ProjectFormat(rate: film, size: FrameSize.all[3])
        let saved = await store.setFormat(chosen)
        #expect(saved && store.format == chosen && store.lastError == nil)
        #expect(server.patches.count == 1)
        #expect(server.patches[0] as? [String: Int] == ["fpsNum": 24000, "fpsDen": 1001, "frameWidth": 3840, "frameHeight": 2160])
        // The same format again asks the server nothing.
        #expect(await store.setFormat(chosen))
        #expect(server.patches.count == 1)
        // It is in the project (and so in the offline cache), and a reload reads it back.
        #expect(store.snapshot?.project.format == chosen)
        await store.load()
        #expect(store.format == chosen)
    }

    @Test func aRefusedChangeGoesBack() async {
        let server = Server()
        let store = make("format-refused", server)
        await store.load()
        server.status = 403
        let saved = await store.setFormat(ProjectFormat(rate: FrameRate(num: 25), size: .hd))
        #expect(!saved && store.format == .standard)
        #expect(store.lastError?.contains("view access") == true)
    }

    @Test(.swedish) func aServerWithoutTheSettingSaysSo() async {
        let server = Server()
        server.ignoresFormat = true
        let store = make("format-old-server", server)
        await store.load()
        let saved = await store.setFormat(ProjectFormat(rate: FrameRate(num: 25), size: .hd))
        #expect(!saved && store.format == .standard, "nothing pretends to be 25 fps when the server renders 24")
        #expect(store.lastError?.contains("Uppdatera servern") == true)
    }

    @Test func anotherClientsChangeArrivesAsAnEvent() async {
        let server = Server()
        let store = make("format-event", server)
        await store.load()
        let theirs = ProjectFormat(rate: ntsc, size: FrameSize.all[4])
        store.apply(.projectUpdated(projectId: "another", format: theirs))
        #expect(store.format == .standard, "another project's event")
        store.apply(.projectUpdated(projectId: "p1", format: nil))
        #expect(store.format == .standard, "an event without a format changes none")
        store.apply(.projectUpdated(projectId: "p1", format: theirs))
        #expect(store.format == theirs)
        #expect(Timecode.frames(10.5, rate: store.format.rate) == "0:10:14", "the timecode follows at once")
        #expect(server.patches.isEmpty)
    }
}
