import Foundation
import Testing
@testable import SparkKit

private func asset(_ id: String, video: Bool, url: String? = nil) -> Asset {
    Asset(id: id, type: video ? "video" : "image", url: url ?? "/uploads/\(id).\(video ? "mp4" : "png")",
          thumbnailUrl: video ? "/uploads/\(id).jpg" : nil, filename: nil, mimeType: nil, width: nil, height: nil)
}

private func take(_ id: String, shot: String = "s", clip: String? = nil, version: Int = 1, selected: Bool = false,
                  video: Bool = false) -> Take {
    Take(id: id, shotId: shot, clipId: clip, assetId: "a-\(id)", version: version, isSelected: selected, notes: nil,
         asset: asset("a-\(id)", video: video))
}

private func shot(_ id: String = "s", duration: Double?, clips: [Clip]? = nil, takes: [Take]? = nil) -> Shot {
    var s = Shot(id: id, sceneId: "sc", name: id)
    s.duration = duration
    s.clips = clips
    s.takes = takes
    return s
}

@Suite struct ClipLayoutTests {
    @Test func clipsWithoutDurationShareTheShotEvenly() {
        let clips = [Clip(id: "a", shotId: "s", sortOrder: 0), Clip(id: "b", shotId: "s", sortOrder: 1)]
        #expect(ClipLayout.durations(of: clips, shotDuration: 6) == [3, 3])
    }

    @Test func lastClipAbsorbsTheDifferenceLikeTheServerRender() {
        let clips = [Clip(id: "a", shotId: "s", duration: 1.5, sortOrder: 0), Clip(id: "b", shotId: "s", duration: 1, sortOrder: 1)]
        #expect(ClipLayout.durations(of: clips, shotDuration: 4) == [1.5, 2.5])
        // Clips longer than the shot never produce a negative length.
        let long = [Clip(id: "a", shotId: "s", duration: 5, sortOrder: 0), Clip(id: "b", shotId: "s", duration: 1, sortOrder: 1)]
        #expect(ClipLayout.durations(of: long, shotDuration: 4).last == 0.05)
    }

    @Test func eachClipPlaysItsOwnSelectedTake() {
        // The bug this closes: the second clip used to preview the shot's first selected take.
        let clips = [
            Clip(id: "c2", shotId: "s", duration: 2, clipStartOffset: 1.25, sortOrder: 1,
                 takes: [take("t3", clip: "c2", selected: false, video: true), take("t4", clip: "c2", version: 2, selected: true, video: true)]),
            Clip(id: "c1", shotId: "s", duration: 2, sortOrder: 0, takes: [take("t1", clip: "c1", selected: true)]),
        ]
        let s = shot(duration: 4, clips: clips, takes: clips.flatMap { $0.takes ?? [] })
        let segments = ClipLayout.segments(for: s, shotDuration: 4)
        #expect(segments.map(\.id) == ["c1", "c2"])
        #expect(segments.map(\.start) == [0, 2])
        #expect(ClipLayout.segment(at: 1.9, in: segments)?.take?.id == "t1")
        let second = ClipLayout.segment(at: 2, in: segments)
        #expect(second?.take?.id == "t4")
        #expect(second?.sourceOffset == 1.25, "a video clip starts at its slip offset")
        #expect(segments[0].sourceOffset == 0, "stills have no in-point")
        #expect(ClipLayout.segment(at: 99, in: segments)?.id == "c2")
    }

    @Test func clipTakesFallBackToTheShotsTakes() {
        // `shot:updated` and older responses carry takes only on the shot.
        let clips = [Clip(id: "c1", shotId: "s", sortOrder: 0), Clip(id: "c2", shotId: "s", sortOrder: 1)]
        let s = shot(duration: 4, clips: clips, takes: [take("t1", clip: "c1", selected: true), take("t2", clip: "c2", selected: true)])
        #expect(ClipLayout.segments(for: s, shotDuration: 4).map { $0.take?.id } == ["t1", "t2"])
        // One clip: takes without a clip belong to it.
        let single = shot(duration: 4, clips: [clips[0]], takes: [take("old", selected: true)])
        #expect(ClipLayout.segments(for: single, shotDuration: 4).first?.take?.id == "old")
        #expect(single.takes(for: clips[0]).map(\.id) == ["old"])
        // No clips at all: the whole shot is one segment with the selected take.
        let bare = shot(duration: nil, takes: [take("x", selected: true)])
        let segments = ClipLayout.segments(for: bare, shotDuration: 3)
        #expect(segments.count == 1 && segments[0].duration == 3 && segments[0].take?.id == "x" && segments[0].clip == nil)
    }

    @Test func evenDurationsRoundToTenthsAndSumToTheShot() {
        let d = ClipLayout.evenDurations(count: 3, shotDuration: 5)
        #expect(d == [1.7, 1.7, 1.6])
        #expect(abs(d.reduce(0, +) - 5) < 0.0001)
        #expect(ClipLayout.evenDurations(count: 1, shotDuration: 4) == [4])
        #expect(ClipLayout.evenDurations(count: 0, shotDuration: 4).isEmpty)
    }

    @Test func dividerDragMovesTimeBetweenNeighboursWithinLimits() {
        #expect(ClipLayout.movingDivider(after: 0, by: 0.5, in: [2, 2, 1]) == [2.5, 1.5, 1])
        #expect(ClipLayout.movingDivider(after: 0, by: 10, in: [2, 2, 1]) == [3.5, 0.5, 1], "the right clip keeps the minimum")
        #expect(ClipLayout.movingDivider(after: 1, by: -10, in: [2, 2, 1]) == [2, 0.5, 2.5])
        #expect(ClipLayout.movingDivider(after: 2, by: 1, in: [2, 2, 1]) == [2, 2, 1], "no clip after the last")
        #expect(ClipLayout.movingDivider(after: 0, by: 1, in: [0.4, 0.4]) == [0.4, 0.4], "too short to move")
    }

    @Test func slipStaysInsideTheSource() {
        #expect(ClipLayout.slipOffset(from: 1, by: 0.5, clipDuration: 2, mediaDuration: 5) == 1.5)
        #expect(ClipLayout.slipOffset(from: 1, by: 9, clipDuration: 2, mediaDuration: 5) == 3)
        #expect(ClipLayout.slipOffset(from: 1, by: -9, clipDuration: 2, mediaDuration: 5) == 0)
        #expect(ClipLayout.slipOffset(from: 1, by: 9, clipDuration: 2, mediaDuration: nil) == 10)
        #expect(ClipLayout.slipOffset(from: 0, by: 1, clipDuration: 6, mediaDuration: 5) == 0, "source shorter than the clip")
    }

    @Test func splitPlanFindsTheClipUnderThePlayhead() {
        let clips = [Clip(id: "a", shotId: "s", duration: 2, sortOrder: 0), Clip(id: "b", shotId: "s", duration: 2, sortOrder: 1)]
        let s = shot(duration: 4, clips: clips)
        #expect(ClipLayout.splitPlan(for: s, shotDuration: 4, at: 3) == .init(clipId: "b", clipDuration: nil, splitTime: 1))
        #expect(ClipLayout.splitPlan(for: s, shotDuration: 4, at: 2.1) == nil, "too close to the clip's start")
        #expect(ClipLayout.splitPlan(for: s, shotDuration: 4, at: 0) == nil && ClipLayout.splitPlan(for: s, shotDuration: 4, at: 4) == nil)
        // The default clip has no duration: it must get the shot's before the server can split it.
        let fresh = shot(duration: 5, clips: [Clip(id: "d", shotId: "s", sortOrder: 0)])
        #expect(ClipLayout.splitPlan(for: fresh, shotDuration: 5, at: 2) == .init(clipId: "d", clipDuration: 5, splitTime: 2))
        // No clip at all: one is created with the shot's duration.
        #expect(ClipLayout.splitPlan(for: shot(duration: nil), shotDuration: 3, at: 1) == .init(clipId: nil, clipDuration: 3, splitTime: 1))
    }

    @Test func decodesClipStartOffsetAndPriority() throws {
        let json = ##"{"id":"s","sceneId":"sc","name":"S","status":"done","sortOrder":0,"priority":3,"assigneeId":"u1","clips":[{"id":"c","shotId":"s","name":null,"duration":1.5,"clipStartOffset":0.75,"sortOrder":0,"takes":[]}]}"##
        let s = try APIClient.decoder.decode(Shot.self, from: Data(json.utf8))
        #expect(s.clips?.first?.clipStartOffset == 0.75 && s.priority == 3 && s.assigneeId == "u1")
        #expect(ShotPriority(s.priority) == .high && ShotPriority(nil) == ShotPriority.none && ShotPriority(42) == ShotPriority.none)
    }
}

@Suite struct TimelineEditingTests {
    @Test func layoutCarriesClipSegmentsAndSceneSpans() {
        var a = Shot(id: "a", sceneId: "sc1", name: "a"); a.duration = 2
        var b = Shot(id: "b", sceneId: "sc1", name: "b"); b.duration = 4
        b.clips = [Clip(id: "c1", shotId: "b", duration: 1, sortOrder: 0), Clip(id: "c2", shotId: "b", duration: 3, sortOrder: 1)]
        var c = Shot(id: "c", sceneId: "sc2", name: "c"); c.duration = 1
        let layout = TimelineLayout(shots: [a, b, c], tracks: [])
        #expect(layout.scenes.map(\.sceneId) == ["sc1", "sc2"])
        #expect(layout.scenes.map(\.start) == [0, 6] && layout.scenes.map(\.duration) == [6, 1] && layout.scenes[0].shotCount == 2)
        let entry = layout.shot(at: 3.5)
        #expect(entry?.id == "b" && entry?.segment(at: 2.5)?.id == "c1" && entry?.segment(at: 3.5)?.id == "c2")
    }

    @Test func gainFollowsVolumeAndFades() {
        var t = AudioTrack(id: "t", duration: 10)
        t.volume = 0.8
        #expect(t.gain(at: 5) == 0.8)
        t.fadeIn = 2; t.fadeOut = 4
        #expect(abs(t.gain(at: 1) - 0.4) < 0.0001)
        #expect(t.gain(at: 0) == 0)
        #expect(abs(t.gain(at: 8) - 0.4) < 0.0001)
        #expect(t.gain(at: 10) == 0)
        #expect(t.gain(at: 4) == 0.8)
    }

    @Test func overlappingFadesShareAShortClip() {
        // 3 s clip with 2 s in and 4 s out: scaled to 1 s + 2 s, meeting at 1 s.
        var t = AudioTrack(id: "t", duration: 3)
        t.fadeIn = 2; t.fadeOut = 4
        let fades = t.effectiveFades
        #expect(abs(fades.fadeIn - 1) < 0.0001 && abs(fades.fadeOut - 2) < 0.0001)
        #expect(abs(t.gain(at: 0.5) - 0.5) < 0.0001)
        #expect(abs(t.gain(at: 1) - 1) < 0.0001, "full volume only at the meeting point")
        #expect(abs(t.gain(at: 2) - 0.5) < 0.0001)
        #expect(t.gain(at: 3) == 0 && t.gain(at: 0) == 0)
        // Never above the volume, never below zero, outside the clip too.
        for x in stride(from: -1.0, through: 4, by: 0.25) { #expect((0...1).contains(t.gain(at: x))) }
    }

    @Test func fadesKeepTheirLengthWhenTheClipIsTrimmed() {
        var t = AudioTrack(id: "t", duration: 10)
        t.fadeIn = 1; t.fadeOut = 2
        t.startTime = 3; t.endTime = 8      // 5 s left: fades unchanged
        #expect(t.effectiveFades == (1, 2))
        #expect(abs(t.gain(at: 0.5) - 0.5) < 0.0001 && abs(t.gain(at: 4) - 0.5) < 0.0001)
        t.endTime = 4.5                     // 1.5 s left: shared 0.5 + 1
        #expect(abs(t.effectiveFades.fadeIn - 0.5) < 0.0001 && abs(t.effectiveFades.fadeOut - 1) < 0.0001)
        t.endTime = 0                       // back to the whole file: the stored fades return
        #expect(t.effectiveFades == (1, 2) && t.fadeIn == 1)
        #expect(AudioTrack.fitFades(fadeIn: -1, fadeOut: 9, length: 2) == (0, 2))
        #expect(AudioTrack.fitFades(fadeIn: 1, fadeOut: 1, length: 0) == (0, 0))
        #expect(t.maximumFade == 7)
    }

    @Test func trimIsClampedToTheFile() {
        #expect(AudioTrack.clampedTrim(start: -1, end: 99, duration: 10) == (0, 10))
        #expect(AudioTrack.clampedTrim(start: 4, end: 3, duration: 10) == (4, 4.1))
        #expect(AudioTrack.clampedTrim(start: 9.99, end: 10, duration: 10) == (9.9, 10))
        var t = AudioTrack(id: "t", duration: 10, startTime: 2)
        #expect(t.trimEnd == 10)
        t.endTime = 6
        #expect(t.trimEnd == 6 && t.playLength == 4)
    }

    @Test func decodesFades() throws {
        let json = ##"{"id":"1","projectId":"p","url":"/u","duration":4,"waveform":[],"startTime":0,"endTime":4,"timelineOffset":2,"volume":0.5,"fadeIn":1.5,"fadeOut":0}"##
        let t = try JSONDecoder().decode(AudioTrack.self, from: Data(json.utf8))
        #expect(t.fadeIn == 1.5 && t.fadeOut == 0 && t.volume == 0.5)
    }

    @Test func followKeepsThePlayheadInView() {
        #expect(TimelineLayout.followOffset(playheadX: 300, currentOffset: 100, viewportWidth: 800, contentWidth: 4000) == 100)
        #expect(TimelineLayout.followOffset(playheadX: 880, currentOffset: 100, viewportWidth: 800, contentWidth: 4000) == 820, "turns the page")
        #expect(TimelineLayout.followOffset(playheadX: 50, currentOffset: 500, viewportWidth: 800, contentWidth: 4000) == 0)
        #expect(TimelineLayout.followOffset(playheadX: 3990, currentOffset: 0, viewportWidth: 800, contentWidth: 4000) == 3200, "never past the end")
        #expect(TimelineLayout.zoomed(200, by: 2) == 240 && TimelineLayout.zoomed(12, by: 0.5) == 10)
    }
}

@Suite struct RenderTests {
    @Test func requestMatchesTheServerSchema() throws {
        var settings = RenderSettings()
        // The frame rate and size are the project's.
        let format = ProjectFormat(rate: FrameRate(num: 25), size: FrameSize.all[0])
        settings.includeVideoAudio = false
        var music = AudioTrack(id: "m", duration: 30, timelineOffset: 2)
        music.volume = 0.4
        let request = RenderRequest(settings: settings, format: format, sceneIds: ["sc1"], tracks: [music, AudioTrack(id: "x", duration: 1)], muted: ["x"])
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(request)) as? [String: Any])
        #expect(json["width"] as? Int == 1280 && json["height"] as? Int == 720 && json["fps"] as? Int == 25)
        #expect(json["codec"] as? String == "h264" && json["audioCodec"] as? String == "aac" && json["audioBitrate"] as? Int == 192)
        #expect(json["includeAudio"] as? Bool == true && json["videoAudioMuted"] as? Bool == true)
        #expect(json["videoBitrate"] == nil, "auto bitrate is left out")
        #expect(json["sceneIds"] as? [String] == ["sc1"])
        let tracks = try #require(json["audioTracks"] as? [[String: Any]])
        #expect(tracks[0]["volume"] as? Double == 0.4 && tracks[0]["timelineOffset"] as? Double == 2 && tracks[0]["muted"] as? Bool == false)
        #expect(tracks[1]["muted"] as? Bool == true && tracks[1]["volume"] as? Double == 1)

        settings.audioCodec = .pcm
        settings.codec = .prores422
        settings.videoBitrate = 30
        let pcm = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(RenderRequest(settings: settings, sceneIds: [], tracks: []))) as? [String: Any])
        #expect(pcm["audioBitrate"] == nil && pcm["sceneIds"] == nil && pcm["videoBitrate"] as? Int == 30)
        #expect(settings.codec.fileExtension == "mov" && RenderSettings.Codec.h264.fileExtension == "mp4")
        #expect(settings.estimatedMegabytes(duration: 8) == 30)
    }

    @Test func audioFromOtherStoriesIsMutedInTheRender() throws {
        // The server mixes every audio clip of the project that the request does not mute.
        let here = AudioTrack(id: "here", duration: 4, timelineOffset: 1)
        let request = RenderRequest(settings: RenderSettings(), sceneIds: ["sc1"], tracks: [here],
                                    otherTrackIds: ["here", "otherStory", "otherStory"])
        #expect(request.audioTracks.map(\.id) == ["here", "otherStory"])
        #expect(request.audioTracks.map(\.muted) == [false, true])
    }

    @Test func decodesAudioAndClipEvents() {
        func event(_ json: String) -> ServerEvent? { EventSocket.decode(Data(json.utf8)) }
        guard case .audioChanged(let p)? = event(##"{"type":"audio:changed","payload":{"projectId":"p","trackId":"t"}}"##) else {
            Issue.record("audio:changed not decoded"); return
        }
        #expect(p == "p")
        guard case .clipsChanged(let project, let shot, let scene)? =
                event(##"{"type":"clips:changed","payload":{"projectId":"p","shotId":"s","sceneId":"sc"}}"##) else {
            Issue.record("clips:changed not decoded"); return
        }
        #expect(project == "p" && shot == "s" && scene == "sc")
    }

    @Test func decodesRenderEvents() {
        func event(_ json: String) -> ServerEvent? { EventSocket.decode(Data(json.utf8)) }
        guard case .render(let progress)? = event(##"{"type":"render:progress","payload":{"projectId":"p","progress":42}}"##) else {
            Issue.record("progress not decoded"); return
        }
        #expect(progress == .progress(projectId: "p", percent: 42))
        guard case .render(let done)? = event(##"{"type":"render:complete","payload":{"projectId":"p","assetId":"a","url":"/uploads/generated/p_render_1.mp4","filename":"p_render_1.mp4"}}"##) else {
            Issue.record("complete not decoded"); return
        }
        #expect(done == .complete(projectId: "p", url: "/uploads/generated/p_render_1.mp4", filename: "p_render_1.mp4"))
        guard case .render(let failed)? = event(##"{"type":"render:error","payload":{"projectId":"p","error":"ffmpeg exited 1"}}"##) else {
            Issue.record("error not decoded"); return
        }
        #expect(failed == .failed(projectId: "p", error: "ffmpeg exited 1"))
    }

    /// `render:error` carries a code and a sentence (no ffmpeg text): the app's own words for
    /// each code it knows, the server's sentence for one it does not, the old text without one.
    @Test(.swedish) func aFailedRenderIsSaidInTheAppsWordsForEachCode() {
        func failure(_ payload: String) -> String? {
            guard case .render(.failed(_, let error))? = EventSocket.decode(Data(##"{"type":"render:error","payload":{"projectId":"p",\##(payload)}}"##.utf8)) else { return nil }
            return error
        }
        let english = "A file in the timeline could not be read. Check that every clip and sound still plays."
        #expect(failure(##""code":"source_unreadable","error":"\##(english)""##)
            == "En fil i tidslinjen gick inte att läsa. Kontrollera att alla klipp och ljud går att spela upp, byt ut det som inte gör det och rendera igen.")
        #expect(failure(##""code":"disk_full","error":"The server ran out of disk space while rendering.""##)
            == "Disken tog slut under renderingen. Frigör utrymme där filmen renderas och rendera igen.")
        #expect(failure(##""code":"ffmpeg_missing","error":"The server could not start ffmpeg.""##)
            == "ffmpeg, som renderingen behöver, gick inte att starta. På en server behöver den som driver servern installera det.")
        #expect(failure(##""code":"unknown","error":"The render failed. The details are in the server's log.""##)
            == "Renderingen misslyckades. Detaljerna finns i serverns logg.")
        // The refused format names the file when the server does.
        #expect(failure(##""code":"format_refused","error":"\"list.txt\" is an ffmpeg concat script (a list of other files), which this server does not open.""##)
            == "Filen ”list.txt” har ett format som servern inte öppnar. Konvertera den till MP4 eller MOV (film) eller till WAV, MP3, M4A eller FLAC (ljud) och rendera igen.")
        #expect(failure(##""code":"format_refused","error":"A file in the timeline is in a format the server does not open.""##)?.hasPrefix("En fil i tidslinjen har ett format") == true)
        // Every code the server has is known here (server/src/lib/client-errors.ts, `RenderFailureCode`).
        for code in ["source_unreadable", "disk_full", "format_refused", "ffmpeg_missing", "unknown"] {
            #expect(RenderFailureText.message(code: code, serverSentence: english) != english, "\(code)")
        }
        // A code this app does not know: the server's sentence. No sentence either: the generic one.
        #expect(failure(##""code":"gpu_on_fire","error":"The server's graphics card is busy. Try again later.""##) == "The server's graphics card is busy. Try again later.")
        #expect(failure(##""code":"gpu_on_fire""##) == "Renderingen misslyckades")
        // An older server: no code, its text as before.
        #expect(failure(##""error":"ffmpeg exited 1""##) == "ffmpeg exited 1")
        #expect(failure(##""x":1"##) == "Renderingen misslyckades")
    }

    @Test func stateFollowsOnlyItsOwnProjectsRender() {
        let start = RenderState.rendering(percent: 0, skipped: ["Shot 3"])
        let mid = start.applying(.progress(projectId: "p", percent: 40), projectId: "p")
        #expect(mid == .rendering(percent: 40, skipped: ["Shot 3"]))
        #expect(mid.applying(.progress(projectId: "p", percent: 10), projectId: "p") == mid, "progress never goes backwards")
        #expect(mid.applying(.complete(projectId: "other", url: "/x", filename: nil), projectId: "p") == mid)
        #expect(mid.applying(.complete(projectId: "p", url: "/x.mp4", filename: "x.mp4"), projectId: "p")
                == .finished(url: "/x.mp4", filename: "x.mp4", skipped: ["Shot 3"]))
        #expect(mid.applying(.failed(projectId: "p", error: "boom"), projectId: "p") == .failed("boom"))
        #expect(RenderState.idle.applying(.progress(projectId: "p", percent: 5), projectId: "p") == .idle, "someone else's render")
    }
}

/// In-memory fake of the clip, take and shot endpoints, with the server's rules.
private final class FakeClipServer: @unchecked Sendable {
    let lock = NSLock()
    var shot: [String: Any] = ["id": "s", "sceneId": "sc1", "name": "Shot", "status": "none", "sortOrder": 0, "duration": 6]
    var clips: [[String: Any]] = []
    var takes: [[String: Any]] = []
    var calls: [String] = []
    var created: [[String: Any]] = []
    var nextId = 0

    private func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self) }

    private func shotRow() -> [String: Any] {
        var row = shot
        row["takes"] = takes
        row["clips"] = clips.sorted { ($0["sortOrder"] as! Int) < ($1["sortOrder"] as! Int) }.map { clip -> [String: Any] in
            var c = clip
            c["takes"] = takes.filter { $0["clipId"] as? String == clip["id"] as? String }
            return c
        }
        return row
    }

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let path = r.url!.path
        let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let parts = path.split(separator: "/").map(String.init)
        if r.httpMethod != "GET" { calls.append("\(r.httpMethod!) \(path)") }
        switch (r.httpMethod!, path) {
        case ("GET", "/api/projects/p1"):
            return (200, json(["id": "p1", "workspaceId": "w", "name": "P", "myRole": "owner", "stories": [
                ["id": "st1", "projectId": "p1", "name": "Story", "sortOrder": 0, "scenes": [
                    ["id": "sc1", "storyId": "st1", "name": "Ett", "sortOrder": 0]]]]]))
        case ("GET", "/api/scenes/sc1"):
            var rows = [shotRow()]
            rows += created
            return (200, json(["id": "sc1", "shots": rows]))
        case ("POST", "/api/scenes/sc1/shots"):
            var row = body
            row["id"] = "copy"; row["sceneId"] = "sc1"; row["status"] = "none"
            created.append(row)
            return (201, json(row))
        case ("PATCH", "/api/shots/copy"):
            for (k, v) in body { created[0][k] = v }
            return (200, json(created[0]))
        case ("POST", "/api/shots/copy/takes"):
            created[0]["takes"] = [["id": "tc", "shotId": "copy", "assetId": "a", "version": 1, "isSelected": true,
                                    "asset": ["id": "a", "type": "image", "url": body["url"]!]]]
            return (201, json((created[0]["takes"] as! [[String: Any]])[0]))
        case ("POST", "/api/shots/s/clips"):
            nextId += 1
            var clip: [String: Any] = ["id": "new\(nextId)", "shotId": "s", "sortOrder": clips.count, "clipStartOffset": 0]
            if let d = body["duration"] { clip["duration"] = d }
            if let n = body["name"] { clip["name"] = n }
            clips.append(clip)
            return (201, json(clip))
        case ("PATCH", _) where parts.count == 3 && parts[1] == "clips":
            guard let i = clips.firstIndex(where: { $0["id"] as? String == parts[2] }) else { return (404, #"{"error":"Clip not found"}"#) }
            for (k, v) in body { clips[i][k] = v }
            return (200, json(clips[i]))
        case ("DELETE", _) where parts.count == 3 && parts[1] == "clips":
            if clips.count <= 1 { return (400, #"{"error":"Cannot delete the last clip in a shot"}"#) }
            clips.removeAll { $0["id"] as? String == parts[2] }
            takes.removeAll { $0["clipId"] as? String == parts[2] }   // the server cascades
            return (200, json(["success": true]))
        case ("POST", _) where parts.count == 4 && parts[1] == "clips" && parts[3] == "split":
            guard let i = clips.firstIndex(where: { $0["id"] as? String == parts[2] }) else { return (404, #"{"error":"Clip not found"}"#) }
            let duration = clips[i]["duration"] as? Double ?? 0
            let time = body["splitTime"] as! Double
            if duration <= 0 { return (400, #"{"error":"Clip has no duration"}"#) }
            if time < 0.2 || time > duration - 0.2 { return (400, #"{"error":"splitTime out of range"}"#) }
            let order = clips[i]["sortOrder"] as! Int
            for j in clips.indices where (clips[j]["sortOrder"] as! Int) > order { clips[j]["sortOrder"] = (clips[j]["sortOrder"] as! Int) + 1 }
            clips[i]["duration"] = time
            nextId += 1
            clips.append(["id": "right\(nextId)", "shotId": "s", "sortOrder": order + 1, "duration": duration - time,
                          "clipStartOffset": (clips[i]["clipStartOffset"] as? Double ?? 0) + time])
            return (200, json(["shotId": "s", "clips": shotRow()["clips"]!]))
        case ("POST", "/api/shots/s/takes"):
            nextId += 1
            for j in takes.indices where takes[j]["clipId"] as? String == body["clipId"] as? String { takes[j]["isSelected"] = false }
            let take: [String: Any] = ["id": "take\(nextId)", "shotId": "s", "clipId": body["clipId"] ?? NSNull(), "assetId": "a\(nextId)",
                                       "version": takes.count + 1, "isSelected": true,
                                       "asset": ["id": "a\(nextId)", "type": "image", "url": body["url"]!]]
            takes.append(take)
            return (201, json(take))
        case ("PATCH", _) where parts.count == 4 && parts[1] == "takes" && parts[3] == "select":
            return (200, json(["id": parts[2]]))
        case ("DELETE", _) where parts.count == 3 && parts[1] == "takes":
            guard let i = takes.firstIndex(where: { $0["id"] as? String == parts[2] }) else { return (404, #"{"error":"Take not found"}"#) }
            let wasSelected = takes[i]["isSelected"] as? Bool == true
            takes.remove(at: i)
            if wasSelected, !takes.isEmpty { takes[takes.count - 1]["isSelected"] = true }
            return (200, json(["success": true]))
        default:
            return (404, #"{"error":"not found"}"#)
        }
    }

    func clip(_ id: String, duration: Double?, order: Int) {
        var c: [String: Any] = ["id": id, "shotId": "s", "sortOrder": order, "clipStartOffset": 0]
        if let duration { c["duration"] = duration }
        clips.append(c)
    }

    func take(_ id: String, clip: String, version: Int, selected: Bool) {
        takes.append(["id": id, "shotId": "s", "clipId": clip, "assetId": "a-\(id)", "version": version, "isSelected": selected,
                      "asset": ["id": "a-\(id)", "type": "image", "url": "/uploads/\(id).png"]])
    }
}

@MainActor
@Suite struct ClipStoreTests {
    private func make(_ host: String, _ server: FakeClipServer) async -> ProjectStore {
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        return store
    }

    @Test func deletingTheSelectedTakeShowsTheServersNewSelection() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: nil, order: 0)
        server.take("t1", clip: "c1", version: 1, selected: false)
        server.take("t2", clip: "c1", version: 2, selected: true)
        let store = await make("clip-take-delete", server)
        let selected = try #require(store.shot("s")?.takes?.first { $0.id == "t2" })
        #expect(await store.deleteTake(selected))
        #expect(store.shot("s")?.takes?.map(\.id) == ["t1"])
        #expect(store.shot("s")?.selectedTake?.isSelected == true)
        #expect(server.calls == ["DELETE /api/takes/t2"])
        // A take that is already gone: the error is reported, nothing changes.
        #expect(await store.deleteTake(selected) == false)
        #expect(store.lastError == "Take not found")
    }

    @Test func selectingATakeOnlyChangesItsOwnClip() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 3, order: 0); server.clip("c2", duration: 3, order: 1)
        server.take("a1", clip: "c1", version: 1, selected: true)
        server.take("b1", clip: "c2", version: 1, selected: true)
        server.take("b2", clip: "c2", version: 2, selected: false)
        let store = await make("clip-select", server)
        let b2 = try #require(store.shot("s")?.takes?.first { $0.id == "b2" })
        await store.selectTake(b2)
        let shot = try #require(store.shot("s"))
        let segments = ClipLayout.segments(for: shot, shotDuration: 6)
        #expect(segments.map { $0.take?.id } == ["a1", "b2"], "the first clip keeps its take")
        #expect(shot.takes?.filter(\.isSelected).map(\.id).sorted() == ["a1", "b2"])
        #expect(server.calls == ["PATCH /api/takes/b2/select"])
    }

    @Test func addingAClipSharesTheShotEvenly() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: nil, order: 0)
        let store = await make("clip-add", server)
        let id = await store.addClip(to: "s")
        #expect(id == "new1")
        let clips = try #require(store.shot("s")?.sortedClips)
        #expect(clips.map(\.id) == ["c1", "new1"] && clips.map(\.duration) == [3, 3])
        #expect(server.calls == ["POST /api/shots/s/clips", "PATCH /api/clips/c1"])
    }

    @Test func deletingAClipRedistributesAndNeverRemovesTheLast() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 2, order: 0); server.clip("c2", duration: 2, order: 1); server.clip("c3", duration: 2, order: 2)
        let store = await make("clip-delete", server)
        #expect(await store.deleteClip("c2"))
        let remaining = try #require(store.shot("s")?.sortedClips)
        #expect(remaining.map(\.id) == ["c1", "c3"])
        #expect(remaining.map(\.duration) == [3, 3])
        #expect(await store.deleteClip("c1"))
        server.calls = []
        #expect(await store.deleteClip("c3") == false, "the last clip stays")
        #expect(server.calls.isEmpty, "and the server is not even asked")
    }

    @Test func splittingTheDefaultClipFirstGivesItTheShotsDuration() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: nil, order: 0)
        let store = await make("clip-split", server)
        #expect(await store.splitShot("s", at: 2))
        #expect(server.calls == ["PATCH /api/clips/c1", "POST /api/clips/c1/split"])
        let clips = try #require(store.shot("s")?.sortedClips)
        #expect(clips.map(\.duration) == [2, 4])
        #expect(clips[1].clipStartOffset == 2, "the right half continues where the left half ends")
        // Second split, inside the right half.
        server.calls = []
        #expect(await store.splitShot("s", at: 5))
        #expect(server.calls == ["POST /api/clips/\(clips[1].id)/split"])
        let after = try #require(store.shot("s")?.sortedClips)
        #expect(after.map(\.duration) == [2, 3, 1])
        #expect(after.last?.clipStartOffset == 5)
        // Too close to a cut: nothing is sent.
        server.calls = []
        #expect(await store.splitShot("s", at: 2.1) == false)
        #expect(server.calls.isEmpty)
    }

    @Test func aCollaboratorsClipChangeIsReadAgain() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 6, order: 0)
        let store = await make("clip-event", server)
        store.refreshDelay = .milliseconds(1)
        server.clips[0]["duration"] = 2
        server.clip("c2", duration: 4, order: 1)
        store.apply(.clipsChanged(projectId: "other", shotId: "s", sceneId: "sc1"))
        try await Task.sleep(for: .milliseconds(80))
        let ignored = try #require(store.shot("s")?.sortedClips)
        #expect(ignored.count == 1, "events of other projects are ignored")
        store.apply(.clipsChanged(projectId: "p1", shotId: "s", sceneId: "sc1"))
        store.apply(.clipsChanged(projectId: "p1", shotId: "s", sceneId: "sc1"))
        // Waits for the reread instead of a fixed time: a busy machine can take far longer.
        for _ in 0 ..< 250 where store.shot("s")?.sortedClips.count != 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        let reread = try #require(store.shot("s")?.sortedClips)
        #expect(reread.map(\.duration) == [2, 4])
    }

    @Test func aSplitCanBeUndoneAndRedone() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 2, order: 0); server.clip("c2", duration: 4, order: 1)
        let store = await make("clip-unsplit", server)
        guard let split = await store.split("s", at: 3) else { Issue.record("no split"); return }
        #expect(split.leftClipId == "c2" && split.rightClipId.hasPrefix("right") && split.originalDuration == 4)
        let halves = try #require(store.shot("s")?.sortedClips)
        #expect(halves.map(\.duration) == [2, 1, 3])
        server.calls = []
        #expect(await store.unsplit(split))
        #expect(server.calls == ["DELETE /api/clips/\(split.rightClipId)", "PATCH /api/clips/c2"])
        let joined = try #require(store.shot("s")?.sortedClips)
        #expect(joined.map(\.id) == ["c1", "c2"])
        #expect(joined.map(\.duration) == [2, 4])
        let again = await store.split("s", at: 3)
        #expect(again != nil && again?.rightClipId != split.rightClipId)
    }

    @Test func addingAClipCanBeUndone() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 4, order: 0); server.clip("c2", duration: 2, order: 1)
        let store = await make("clip-add-undo", server)
        let before = store.clipLengths(of: "s")
        guard let id = await store.addClip(to: "s") else { Issue.record("no clip"); return }
        let added = try #require(store.shot("s")?.sortedClips)
        #expect(added.map(\.duration) == [2, 2, 2])
        #expect(await store.removeClip(id, restoring: before))
        let removed = try #require(store.shot("s")?.sortedClips)
        #expect(removed.map(\.id) == ["c1", "c2"])
        #expect(removed.map(\.duration) == [4, 2], "the uneven lengths come back")
    }

    @Test func aDeletedClipComesBackInPlaceWithItsTakes() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 1, order: 0); server.clip("c2", duration: 3, order: 1); server.clip("c3", duration: 2, order: 2)
        server.clips[1]["name"] = "Mitten"; server.clips[1]["clipStartOffset"] = 1.5
        server.take("t1", clip: "c2", version: 1, selected: true)
        server.take("t2", clip: "c2", version: 2, selected: false)
        let store = await make("clip-restore", server)
        guard let snap = store.snapshot(ofClip: "c2") else { Issue.record("no snapshot"); return }
        #expect(await store.deleteClip("c2"))
        guard let id = await store.restoreClip(snap) else { Issue.record("not restored"); return }
        let clips = try #require(store.shot("s")?.sortedClips)
        #expect(clips.map(\.id) == ["c1", id, "c3"])
        #expect(clips.map(\.duration) == [1, 3, 2])
        #expect(clips[1].name == "Mitten" && clips[1].clipStartOffset == 1.5)
        let takes = try #require(store.shot("s")?.takes(for: clips[1]))
        #expect(takes.count == 2)
        #expect(takes.first(where: \.isSelected)?.asset?.url == snap.takes.first(where: \.isSelected)?.asset?.url)
    }

    @Test func splittingAShotWithoutClipsCreatesOneFirst() async throws {
        let server = FakeClipServer()
        let store = await make("clip-split-bare", server)
        #expect(await store.splitShot("s", at: 4))
        #expect(server.calls == ["POST /api/shots/s/clips", "POST /api/clips/new1/split"])
        let clips = try #require(store.shot("s")?.sortedClips)
        #expect(clips.map(\.duration) == [4, 2])
    }

    @Test func dividerDragSendsOnlyChangedClips() async throws {
        let server = FakeClipServer()
        server.clip("c1", duration: 2, order: 0); server.clip("c2", duration: 2, order: 1); server.clip("c3", duration: 2, order: 2)
        let store = await make("clip-divider", server)
        await store.setClipDurations([2.5, 1.5, 2], in: "s")
        #expect(server.calls == ["PATCH /api/clips/c1", "PATCH /api/clips/c2"])
        let dragged = try #require(store.shot("s")?.sortedClips)
        #expect(dragged.map(\.duration) == [2.5, 1.5, 2])
        await store.updateClip("c3", ClipPatch(clipStartOffset: 1.25))
        let slipped = try #require(store.shot("s")?.sortedClips)
        #expect(slipped.last?.clipStartOffset == 1.25)
        #expect((server.clips.first { $0["id"] as? String == "c3" })?["clipStartOffset"] as? Double == 1.25)
    }

    @Test func duplicateCopiesFactsAndTheSelectedTake() async {
        let server = FakeClipServer()
        server.shot["description"] = "Vid bild"; server.shot["dialogue"] = "Hej"; server.shot["shotType"] = "wide"
        server.shot["cameraMovement"] = "pan"; server.shot["priority"] = 2
        server.clip("c1", duration: nil, order: 0)
        server.take("t1", clip: "c1", version: 1, selected: true)
        let store = await make("shot-duplicate", server)
        let copy = await store.duplicateShot("s")
        #expect(copy?.name == L("shot.copyName", "Shot") && copy?.description == "Vid bild" && copy?.dialogue == "Hej" && copy?.shotType == .wide)
        #expect(copy?.duration == 6 && copy?.cameraMovement == "pan" && copy?.priority == 2)
        #expect(copy?.takes?.first?.asset?.url == "/uploads/t1.png")
        #expect(copy?.sortOrder == 1, "placed after the original")
        #expect(store.neighbour(of: "s", offset: 1)?.id == "copy" && store.neighbour(of: "copy", offset: -1)?.id == "s")
        #expect(store.neighbour(of: "copy", offset: 1) == nil)
    }
}
