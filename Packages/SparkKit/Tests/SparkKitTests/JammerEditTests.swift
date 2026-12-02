import AVFoundation
import Foundation
import Testing
@testable import SparkKit

/// A short sine written by AVAudioFile in `format` (WAV/AIFF 16 or 24 bit, FLAC, AAC).
func toneFile(_ ext: String, seconds: Double = 0.3, rate: Double = 22_050, channels: AVAudioChannelCount = 1,
              bits: Int = 16, level: Float = 0.5, in dir: URL? = nil) throws -> URL {
    let folder = dir ?? TestTemp.root
    let url = folder.appendingPathComponent("tone-\(UUID().uuidString).\(ext)")
    var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
    switch ext {
    case "wav", "aiff", "aif":
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        settings[AVLinearPCMBitDepthKey] = bits
        settings[AVLinearPCMIsFloatKey] = false
        settings[AVLinearPCMIsBigEndianKey] = ext != "wav"
    case "flac":
        settings[AVFormatIDKey] = kAudioFormatFLAC
        settings[AVEncoderBitDepthHintKey] = bits
    default:
        settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
        settings[AVSampleRateKey] = 44_100.0
    }
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let frames = AVAudioFrameCount(seconds * file.processingFormat.sampleRate)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
    buffer.frameLength = frames
    for ch in 0..<Int(channels) {
        for i in 0..<Int(frames) { buffer.floatChannelData![ch][i] = level * Float(sin(2 * .pi * 440 * Double(i) / file.processingFormat.sampleRate)) }
    }
    try file.write(from: buffer)
    file.close()
    return url
}

private func scratch(_ name: String) throws -> URL {
    let dir = TestTemp.root.appendingPathComponent("spark-je-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// MARK: - Format and the complete-file check

@Suite struct JammerWorkingCopyTests {
    @Test func keepsWAVAIFFAndFLACAndConvertsTheRestToWAV() throws {
        let dir = try scratch("fmt")
        defer { try? FileManager.default.removeItem(at: dir) }
        for (ext, format) in [("wav", LinkedAudioFormat.wav), ("aiff", .aiff), ("flac", .flac)] {
            let data = try Data(contentsOf: try toneFile(ext, in: dir))
            #expect(LinkedAudioFormat.sniff(data) == format, "\(ext)")
            #expect(LinkedAudioFormat.workingCopy(for: data) == (format, false), "\(ext)")
        }
        let aac = try Data(contentsOf: try toneFile("m4a", in: dir))
        #expect(LinkedAudioFormat.sniff(aac) == nil)
        #expect(LinkedAudioFormat.workingCopy(for: aac) == (.wav, true))
        #expect(LinkedAudioFormat.workingCopy(for: Data("ID3\u{3}junk mp3".utf8)) == (.wav, true))
        #expect(LinkedAudioFormat.workingCopy(for: Data()) == (.wav, true))
        #expect(LinkedAudioFormat.aiff.fileExtension == "aiff" && LinkedAudioFormat.flac.fileExtension == "flac")
    }

    @Test func workingCopyKeepsTheSourceBytesOrBecomesA16BitWAV() async throws {
        let dir = try scratch("copy")
        defer { try? FileManager.default.removeItem(at: dir) }
        let base = dir.appendingPathComponent("copies")

        // The server's WAV, served under its upload name: the same bytes, the clip's own name.
        let wavURL = dir.appendingPathComponent("3f2a.wav")
        try FileManager.default.moveItem(at: try toneFile("wav", bits: 24, in: dir), to: wavURL)
        let wav = try await JammerEdit.prepareWorkingCopy(clipId: "clip/1", from: wavURL, baseDirectory: base)
        #expect(wav.pathExtension == "wav" && wav.deletingLastPathComponent().lastPathComponent == "clip_1")
        let wavBytes = try Data(contentsOf: wav), wavSource = try Data(contentsOf: wavURL)
        #expect(wavBytes == wavSource, "24-bit stays 24-bit: Jämmer writes the same back")

        // AIFF and FLAC stay as they are, under the right extension even when the name lies.
        let aiffURL = dir.appendingPathComponent("odd.wav")
        try FileManager.default.moveItem(at: try toneFile("aiff", in: dir), to: aiffURL)
        let aiff = try await JammerEdit.prepareWorkingCopy(clipId: "c2", from: aiffURL, baseDirectory: base)
        let aiffBytes = try Data(contentsOf: aiff), aiffSource = try Data(contentsOf: aiffURL)
        #expect(aiff.pathExtension == "aiff" && aiffBytes == aiffSource)
        let flacURL = try toneFile("flac", in: dir)
        let flac = try await JammerEdit.prepareWorkingCopy(clipId: "c3", from: flacURL, baseDirectory: base)
        let flacBytes = try Data(contentsOf: flac), flacSource = try Data(contentsOf: flacURL)
        #expect(flac.pathExtension == "flac" && flacBytes == flacSource)

        // AAC (the server could not convert it): a 16-bit WAV at its rate, which Jämmer can save back.
        let aac = try await JammerEdit.prepareWorkingCopy(clipId: "c4", from: try toneFile("m4a", in: dir), baseDirectory: base)
        let converted = try Data(contentsOf: aac)
        #expect(aac.pathExtension == "wav" && LinkedAudioFormat.sniff(converted) == .wav)
        #expect(ClipAudio.header(of: converted)?.bitsPerSample == 16 && ClipAudio.header(of: converted)?.sampleRate == 44_100)
        #expect(LinkedAudioFile.isComplete(converted, file: aac))
        #expect(try FileManager.default.contentsOfDirectory(atPath: aac.deletingLastPathComponent().path) == [aac.lastPathComponent],
                "the downloaded source is not left next to the copy")

        // Not audio: no working copy, and no folder left.
        let junk = dir.appendingPathComponent("junk.wav")
        try Data("nope".utf8).write(to: junk)
        await #expect(throws: (any Error).self) { try await JammerEdit.prepareWorkingCopy(clipId: "c5", from: junk, baseDirectory: base) }
        #expect(!FileManager.default.fileExists(atPath: base.appendingPathComponent("c5").path))
        #expect(JammerEdit.takeFileName(for: original(), fileExtension: "aiff") == "Repliken (Jämmer).aiff")
        // The clip's own name instead of the upload id: Jämmer shows it.
        let named = try await JammerEdit.prepareWorkingCopy(clipId: "c6", from: wavURL, name: "Repliken: tagning 2", baseDirectory: base)
        #expect(named.lastPathComponent == "Repliken- tagning 2.wav")
    }

    @Test func truncatedWAVAndAIFFAreNotComplete() throws {
        let dir = try scratch("check")
        defer { try? FileManager.default.removeItem(at: dir) }
        for (ext, bits) in [("wav", 16), ("wav", 24), ("aiff", 16), ("aiff", 24)] {
            let url = try toneFile(ext, seconds: 0.5, channels: 2, bits: bits, in: dir)
            let whole = try Data(contentsOf: url)
            #expect(LinkedAudioFile.isConsistent(whole), "\(ext) \(bits)")
            #expect(LinkedAudioFile.isComplete(whole, file: url), "\(ext) \(bits)")
            for cut in [0, 4, 12, 44, 60, whole.count / 3, whole.count / 2, whole.count - 2] {
                let part = Data(whole.prefix(cut))
                let partURL = dir.appendingPathComponent("part-\(cut).\(ext)")
                try part.write(to: partURL)
                #expect(!LinkedAudioFile.isComplete(part, file: partURL), "\(ext) \(bits) cut at \(cut) of \(whole.count)")
            }
            // The header already says the new length but the samples are not all there.
            var short = whole
            short.removeLast(64)
            let shortURL = dir.appendingPathComponent("short.\(ext)")
            try short.write(to: shortURL)
            #expect(!LinkedAudioFile.isComplete(short, file: shortURL))
        }
    }

    @Test func aTruncatedFLACIsNotCompleteAndNeitherIsAnythingElse() throws {
        let dir = try scratch("flac")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try toneFile("flac", seconds: 1, channels: 2, in: dir)
        let whole = try Data(contentsOf: url)
        #expect(LinkedAudioFile.isComplete(whole, file: url))
        for cut in [3, 20, 42, whole.count / 2, whole.count - 40] {
            let part = Data(whole.prefix(cut))
            let partURL = dir.appendingPathComponent("part-\(cut).flac")
            try part.write(to: partURL)
            #expect(!LinkedAudioFile.isComplete(part, file: partURL), "flac cut at \(cut) of \(whole.count)")
        }
        let aacURL = try toneFile("m4a", in: dir)
        #expect(!LinkedAudioFile.isComplete(try Data(contentsOf: aacURL), file: aacURL), "only what Jämmer writes back")
        #expect(!LinkedAudioFile.isConsistent(Data()))
    }
}

// MARK: - The take's placement

@Suite struct JammerTakePlacementTests {
    @Test func aTakeOfTheWholeFileKeepsTheTrimInsideTheTake() throws {
        var clip = original()
        clip.duration = 4
        clip.startTime = 1
        clip.endTime = 3
        // The round trip's take (the audible part only): no trim sent.
        let plain = TakePlacement(clip)
        #expect(plain.startTime == nil && plain.endTime == nil)
        // A linked edit of the whole file: the same part plays.
        let same = TakePlacement(clip, trimWithin: 4)
        #expect(same.startTime == 1 && same.endTime == 3)
        // Jämmer made it shorter: the part ends at the take's end.
        let shorter = TakePlacement(clip, trimWithin: 2.5)
        #expect(shorter.startTime == 1 && shorter.endTime == 2.5)
        // So short the part is gone: the whole take plays.
        #expect(TakePlacement(clip, trimWithin: 1.02).startTime == nil)
        // An untrimmed original: the whole take, however long it is now.
        var whole = original()
        whole.duration = 4
        whole.endTime = 4
        #expect(TakePlacement(whole, trimWithin: 6).startTime == nil)
        // Sent only when there is a trim.
        let body = String(decoding: try JSONEncoder().encode(same), as: UTF8.self)
        #expect(body.contains("\"startTime\":1") && body.contains("\"endTime\":3"))
        let plainBody = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!plainBody.contains("startTime"))
    }
}

// MARK: - A fake server and a scripted file-event stream

/// Flimmer's audio endpoints as the take import uses them: the free upload (placed at the
/// source's offset and shot link when `sourceTrackId` is given, in the first track with room),
/// the PATCH that places it, and DELETE. Every clip here sits at the same place, so "room"
/// means a track without a clip.
final class FakeAudioServer: @unchecked Sendable {
    struct Clip: Equatable {
        var id: String
        var name: String
        var bytes: Data
        var trackId: String
        var timelineOffset: Double
        var linkedShotId: String?
        var clipRelativeOffset: Double
        var volume: Double = 1
        var fadeIn: Double = 0
        var fadeOut: Double = 0
        var startTime: Double = 0
        var endTime: Double
        var duration: Double
        var sourceTrackId: String?
        var muted = false
        var group: String?
        var active = false
    }

    private let lock = NSLock()
    var clips: [String: Clip] = [:]
    var tracks = ["T1"]
    var log: [String] = []
    private var counter = 0
    var failNextUpload = false

    init() {
        clips["orig"] = Clip(id: "orig", name: "Repliken.wav", bytes: Data(), trackId: "T1", timelineOffset: 2.5, linkedShotId: "shot-7",
                             clipRelativeOffset: 0.5, volume: 0.8, fadeIn: 0.3, fadeOut: 0.4, startTime: 0.25, endTime: 1.5, duration: 2)
    }

    var snapshot: [String: Clip] { lock.withLock { clips } }
    var requests: [String] { lock.withLock { log } }
    func take(_ id: String) -> Clip? { lock.withLock { clips[id] } }
    /// A clip the server already has (a take from an upload the test did not make).
    func put(_ clip: Clip) { lock.withLock { clips[clip.id] = clip } }
    func change(_ id: String, _ body: (inout Clip) -> Void) { lock.withLock { if var c = clips[id] { body(&c); clips[id] = c } } }

    private func json(_ c: Clip) -> String {
        var o: [String: Any] = ["id": c.id, "projectId": "p1", "url": "/uploads/audio/\(c.id).wav", "filename": "\(c.id).wav",
                                "originalName": c.name, "duration": c.duration, "startTime": c.startTime, "endTime": c.endTime,
                                "timelineOffset": c.timelineOffset, "clipRelativeOffset": c.clipRelativeOffset, "volume": c.volume,
                                "fadeIn": c.fadeIn, "fadeOut": c.fadeOut, "trackId": c.trackId, "sceneId": "scene-1"]
        if let s = c.linkedShotId { o["linkedShotId"] = s }
        if let s = c.sourceTrackId { o["sourceTrackId"] = s }
        o["muted"] = c.muted
        if let g = c.group { o["takeGroupId"] = g }
        o["takeActive"] = c.active
        return String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self)
    }

    static func multipart(_ body: Data) -> (fields: [String: String], fileName: String, file: Data) {
        var fields: [String: String] = [:]
        let text = String(decoding: body, as: UTF8.self)
        for part in text.components(separatedBy: "Content-Disposition: form-data; name=\"").dropFirst() {
            guard let q = part.firstIndex(of: "\""), !part[part.index(after: q)...].hasPrefix(";") else { continue }
            let name = String(part[..<q])
            if let start = part.range(of: "\r\n\r\n"), let end = part.range(of: "\r\n", range: start.upperBound..<part.endIndex) {
                fields[name] = String(part[start.upperBound..<end.lowerBound])
            }
        }
        // RFC 5987 `filename*=UTF-8''…` when the name is not ASCII, else `filename="…"`.
        let fileName = text.range(of: "filename*=UTF-8''").flatMap { r in
            text[r.upperBound...].prefix { $0 != "\r\n" && $0 != "\r" }.removingPercentEncoding
        } ?? text.range(of: "filename=\"").flatMap { r in text[r.upperBound...].split(separator: "\"").first.map(String.init) } ?? ""
        let marker = Data("Content-Type: ".utf8)
        guard let typeAt = body.range(of: marker), let start = body.range(of: Data("\r\n\r\n".utf8), in: typeAt.upperBound..<body.endIndex),
              let end = body.range(of: Data("\r\n--SparkBoundary".utf8), options: .backwards) else { return (fields, fileName, Data()) }
        return (fields, fileName, body.subdata(in: start.upperBound..<end.lowerBound))
    }

    func handle(_ r: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        let path = r.url!.path
        let method = r.httpMethod!
        let body = FakeShotServer.bodyData(r) ?? Data()
        switch method {
        case "POST" where path == "/api/projects/p1/audio/upload":
            if failNextUpload { failNextUpload = false; log.append("upload failed"); return (500, #"{"error":"disk full"}"#) }
            let part = Self.multipart(body)
            counter += 1
            let id = "take-\(counter)"
            let source = part.fields["sourceTrackId"].flatMap { clips[$0] }
            let track = tracks.first { t in !clips.values.contains { $0.trackId == t } } ?? {
                tracks.append("T\(tracks.count + 1)"); return tracks.last!
            }()
            let clip = Clip(id: id, name: part.fileName, bytes: part.file, trackId: track, timelineOffset: source?.timelineOffset ?? 0,
                            linkedShotId: source?.linkedShotId, clipRelativeOffset: source?.clipRelativeOffset ?? 0,
                            endTime: 1.75, duration: 1.75, sourceTrackId: part.fields["sourceTrackId"])
            clips[id] = clip
            log.append("upload \(id) \(part.fileName) source=\(part.fields["sourceTrackId"] ?? "-")")
            return (200, json(clip))
        case "GET" where path == "/api/projects/p1/audio":
            log.append("list")
            let all = clips.values.sorted { $0.id < $1.id }.map { c -> Any in
                (try! JSONSerialization.jsonObject(with: Data(json(c).utf8)) as! [String: Any])["data"]!
            }
            return (200, String(decoding: try! JSONSerialization.data(withJSONObject: ["data": all]), as: UTF8.self))
        case "PATCH" where path.hasPrefix("/api/projects/p1/audio/"):
            let id = String(path.dropFirst("/api/projects/p1/audio/".count))
            guard var c = clips[id] else { return (404, #"{"error":"Audio track not found"}"#) }
            let o = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            if let v = o["timelineOffset"] as? Double { c.timelineOffset = v }
            if let v = o["linkedShotId"] as? String { c.linkedShotId = v }
            if let v = o["clipRelativeOffset"] as? Double { c.clipRelativeOffset = v }
            if let v = o["volume"] as? Double { c.volume = v }
            if let v = o["fadeIn"] as? Double { c.fadeIn = v }
            if let v = o["fadeOut"] as? Double { c.fadeOut = v }
            if let v = o["startTime"] as? Double { c.startTime = v }
            if let v = o["endTime"] as? Double { c.endTime = v }
            if let v = o["muted"] as? Bool { c.muted = v }
            clips[id] = c
            log.append("patch \(id) \(o.keys.sorted().joined(separator: ","))")
            return (200, #"{"data":{"success":true}}"#)
        case "PUT" where path.hasPrefix("/api/projects/p1/take-groups/"):
            let groupId = String(path.dropFirst("/api/projects/p1/take-groups/".count))
            guard let put = try? JSONDecoder().decode(TakeGroupBody.self, from: body) else { return (400, #"{"error":"bad body"}"#) }
            let rows = clips.values.sorted { $0.id < $1.id }.map { FakeTakeGroups.Row(id: $0.id, group: $0.group, active: $0.active, muted: $0.muted) }
            do {
                let (answer, written) = try FakeTakeGroups.put(groupId, put, rows: rows)
                for w in written { clips[w.id]?.group = w.group; clips[w.id]?.active = w.active; clips[w.id]?.muted = w.muted }
                log.append("group \(groupId) active=\(put.activeId ?? "-")")
                let enc = JSONEncoder()
                let before = String(decoding: try! enc.encode(answer.before), as: UTF8.self)
                let members = String(decoding: try! enc.encode(put.members), as: UTF8.self)
                let active = put.activeId.map { "\"\($0)\"" } ?? "null"
                return (200, #"{"data":{"group":{"id":"\#(groupId)","activeId":\#(active),"members":\#(members)},"before":\#(before)}}"#)
            } catch let APIError.server(status, _, answer) {
                return (status, #"{"error":"refused","code":"\#(answer?.code ?? "x")"}"#)
            } catch { return (500, "{}") }
        case "DELETE" where path.hasPrefix("/api/projects/p1/audio/"):
            let id = String(path.dropFirst("/api/projects/p1/audio/".count))
            guard clips.removeValue(forKey: id) != nil else { return (404, #"{"error":"Audio track not found"}"#) }
            log.append("delete \(id)")
            return (200, #"{"data":{"success":true}}"#)
        default:
            return (404, #"{"error":"not found"}"#)
        }
    }

    /// The original as the timeline has it.
    var original: AudioTrack {
        let c = take("orig")!
        var t = AudioTrack(id: c.id, projectId: "p1", url: "/uploads/audio/orig.wav", duration: c.duration, startTime: c.startTime,
                           endTime: c.endTime, timelineOffset: c.timelineOffset, linkedShotId: c.linkedShotId,
                           clipRelativeOffset: c.clipRelativeOffset, sceneId: "scene-1", trackId: c.trackId)
        t.originalName = c.name
        t.volume = c.volume
        t.fadeIn = c.fadeIn
        t.fadeOut = c.fadeOut
        return t
    }
}

@MainActor
@Suite(.serialized) struct JammerLinkedEditTests {
    final class ScriptedEvents: FileEventSource, @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable () -> Void)?
        private(set) var stops = 0
        func start(_ handler: @escaping @Sendable () -> Void) throws { lock.withLock { self.handler = handler } }
        func stop() { lock.withLock { handler = nil; stops += 1 } }
        var isStarted: Bool { lock.withLock { handler != nil } }
        func fire() { lock.withLock { handler }?() }
    }

    final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [ExternalEditLink.Event] = []
        func record(_ e: ExternalEditLink.Event) { lock.withLock { list.append(e) } }
        var all: [ExternalEditLink.Event] { lock.withLock { list } }
        var skipped: [ExternalEditLink.SkipReason] { all.compactMap { if case .skipped(let r) = $0 { r } else { nil } } }
        var updated: [String] { all.compactMap { if case .updated(let u) = $0 { u } else { nil } } }
    }

    struct Setup {
        let server: FakeAudioServer
        let edit: LinkedAudioEdit
        let events: ScriptedEvents
        let recorded: Events
        let undo: UndoManager
        let dir: URL
        var updates: [LinkedAudioTakes.Update] { box.value }
        let box: EditRef<[LinkedAudioTakes.Update]>
    }

    /// Waits for `condition`, at most `timeout` seconds, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    private func waitFor(_ condition: () -> Bool, timeout: Double = 10, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        if !condition() { Issue.record("waitFor: the condition did not hold within \(timeout) s", sourceLocation: sourceLocation) }
    }

    /// Writes in place like Jämmer's Save Back: same inode, truncated, then the bytes.
    private func writeInPlace(_ data: Data, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: data)
    }

    private func setUp(_ host: String, debounce: DispatchTimeInterval = .milliseconds(150)) async throws -> Setup {
        let server = FakeAudioServer()
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let dir = try scratch(host)
        // Removed here when the set-up fails half-way; the test removes it once it has it.
        var handedOver = false
        defer { if !handedOver { try? FileManager.default.removeItem(at: dir) } }
        let source = try toneFile("wav", seconds: 0.4, in: dir)
        let file = try await JammerEdit.prepareWorkingCopy(clipId: "orig", from: source, baseDirectory: dir.appendingPathComponent("copies"))
        let events = ScriptedEvents(), recorded = Events()
        let undo = UndoManager()
        let edit = LinkedAudioEdit(clip: server.original, file: file, projectId: "p1", editing: api, undoManager: undo,
                                   events: { _ in events }, onEvent: { recorded.record($0) })
        let box = EditRef<[LinkedAudioTakes.Update]>([])
        edit.takes.onUpdate = { box.value.append($0) }
        edit.takes.currentOriginal = { server.original }
        edit.takes.isOnTimeline = { server.take($0) != nil }
        try await edit.start(debounce: debounce)
        #expect(events.isStarted)
        handedOver = true
        return Setup(server: server, edit: edit, events: events, recorded: recorded, undo: undo, dir: dir, box: box)
    }

    @Test func savesAreDebouncedCheckedAndPlacedLikeTheOriginal() async throws {
        // A long pause (1 s) against the 60 ms this test waits before saying "nothing yet": on a
        // loaded machine a 60 ms sleep can overrun a 150 ms pause, and the test then failed with
        // nothing wrong (it did, at load 19). The margin is now sixteen times, not two and a half.
        let s = try await setUp("je-place", debounce: .seconds(1))
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let file = s.edit.file
        let inode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int

        // A partial write (truncated, half the file), with a burst of events: one check, no upload.
        let first = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.9, in: s.dir))
        try writeInPlace(first.prefix(first.count / 2), to: file)
        for _ in 0..<6 { s.events.fire() }
        let fired = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(60))
        // Only when the test is back before the pause could have ended: a main actor busy for
        // over a second (the full suite, 2026-11-26) brought it back after the check had run, and
        // "nothing yet" then failed with nothing wrong.
        if ContinuousClock.now - fired < .milliseconds(900) {
            #expect(s.recorded.all.isEmpty, "nothing before the pause")
        }
        try await waitFor { !s.recorded.skipped.isEmpty }
        try await Task.sleep(for: .milliseconds(250))
        #expect(s.recorded.skipped == [.notCompleteAudio])
        #expect(!s.server.requests.contains { $0.hasPrefix("upload") })

        // The rest of the save, again a burst: one take.
        try writeInPlace(first, to: file)
        s.events.fire(); s.events.fire(); s.events.fire()
        try await waitFor { s.recorded.updated.count == 1 }
        try await Task.sleep(for: .milliseconds(250))
        #expect(s.recorded.updated == ["take-1"])
        let take = try #require(s.server.take("take-1"))
        #expect(take.bytes == first)
        #expect(take.name == "Repliken (Jämmer).wav")
        #expect(take.sourceTrackId == "orig")
        // Where the original is, with its mix, its fades and its trim; in a track of its own.
        #expect(take.timelineOffset == 2.5 && take.linkedShotId == "shot-7" && take.clipRelativeOffset == 0.5)
        #expect(take.fadeIn == 0.3 && take.fadeOut == 0.4 && take.volume == 0.8)
        #expect(take.startTime == 0.25 && take.endTime == 1.5)
        #expect(take.trackId == "T2")
        #expect(s.server.take("orig")?.volume == 0, "the original is muted")
        #expect(s.updates.last == LinkedAudioTakes.Update(removed: nil, added: s.edit.takes.live?.take.newTrack, originalId: "orig", originalVolume: 0))
        #expect(s.edit.covers("take-1") && s.edit.covers("orig") && !s.edit.covers("other"))

        // ⌘S without changes: no new take.
        try await Task.sleep(for: .milliseconds(20))
        try writeInPlace(first, to: file)
        s.events.fire()
        try await waitFor { s.recorded.skipped.count == 2 }
        #expect(s.recorded.skipped.last == .unchanged && s.recorded.updated.count == 1)
        let inodeAfter = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        #expect(inodeAfter == inode)
        await s.edit.unlink()
    }

    /// the series' shared rules point 5 and §6 point 4: every ⌘S home is a NEW take, never an overwrite.
    /// (Pass 5 found that the second save REPLACED the first take: 2 clips afterwards, not 3.)
    @Test func everySaveIsANewTakeTheEarlierOneStaysMutedAndEachSaveIsOneUndoStep() async throws {
        let s = try await setUp("je-replace")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let first = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.9, in: s.dir))
        let second = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.2, in: s.dir))
        let third = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.5, in: s.dir))
        try writeInPlace(first, to: s.edit.file)
        s.events.fire()
        try await waitFor { s.recorded.updated.count == 1 }
        try writeInPlace(second, to: s.edit.file)
        s.events.fire()
        try await waitFor { s.recorded.updated.count == 2 }
        await s.edit.takes.idle()

        // THREE clips now: the original (untouched but for its volume), the first take, still
        // there with its own bytes and MUTED, and the second take, which sounds.
        #expect(s.server.snapshot.keys.sorted() == ["orig", "take-1", "take-2"])
        let take1 = try #require(s.server.take("take-1")), take2 = try #require(s.server.take("take-2"))
        #expect(take1.bytes == first && take1.volume == 0, "the first save is still a take, muted")
        #expect(take2.bytes == second && take2.volume == 0.8 && take2.timelineOffset == 2.5 && take2.fadeIn == 0.3)
        #expect(s.server.take("orig")?.volume == 0)
        // Nothing was deleted from the server by the second save.
        #expect(!s.server.requests.contains { $0.hasPrefix("delete") })
        #expect(Array(s.server.requests.suffix(4)) == ["upload take-2 Repliken (Jämmer 2).wav source=orig",
                                                       "patch take-2 clipRelativeOffset,endTime,fadeIn,fadeOut,linkedShotId,startTime,timelineOffset,volume",
                                                       "patch orig volume", "patch take-1 volume"])
        #expect(s.updates.last == LinkedAudioTakes.Update(removed: nil, added: s.edit.takes.live?.take.newTrack, originalId: "orig", originalVolume: 0,
                                                          volumes: ["take-1": 0]))
        #expect(s.edit.takes.live?.take.newTrack.id == "take-2")
        #expect(s.edit.covers("take-1") && s.edit.covers("take-2") && s.edit.covers("orig") && !s.edit.covers("someone-else"))
        #expect(s.undo.undoActionName == LinkedAudioTakes.actionName)

        // A third save: four clips, the first two muted.
        try writeInPlace(third, to: s.edit.file)
        s.events.fire()
        try await waitFor { s.recorded.updated.count == 3 }
        await s.edit.takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig", "take-1", "take-2", "take-3"])
        #expect(s.server.take("take-1")?.volume == 0 && s.server.take("take-2")?.volume == 0 && s.server.take("take-3")?.volume == 0.8)
        #expect(s.server.take("take-3")?.bytes == third && s.server.take("take-2")?.bytes == second && s.server.take("take-1")?.bytes == first)
        // The name says WHICH save it is, so that the muted ones can be told apart: the first
        // without a number, then 2, 3.
        #expect(["take-1", "take-2", "take-3"].map { s.server.take($0)?.name } == ["Repliken (Jämmer).wav", "Repliken (Jämmer 2).wav", "Repliken (Jämmer 3).wav"])
        #expect(s.edit.takes.savesNamed == 3)

        // ⌘Z: ONE step takes the third save back; the second take sounds again, as it was.
        s.undo.undo()
        await s.edit.takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig", "take-1", "take-2"])
        #expect(s.server.take("take-2")?.volume == 0.8 && s.server.take("take-1")?.volume == 0 && s.server.take("orig")?.volume == 0)
        #expect(s.edit.takes.live?.take.newTrack.id == "take-2")
        #expect(s.updates.last?.removed?.id == "take-3" && s.updates.last?.volumes == ["take-2": 0.8])

        // ⌘Z twice more: the second and the first save go, and the original has its volume back.
        s.undo.undo()
        await s.edit.takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig", "take-1"] && s.server.take("take-1")?.volume == 0.8)
        s.undo.undo()
        await s.edit.takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig"])
        #expect(s.server.take("orig")?.volume == 0.8)
        #expect(s.edit.takes.live == nil)
        #expect(!s.undo.canUndo)
        #expect(s.updates.last == LinkedAudioTakes.Update(removed: s.updates.last?.removed, added: nil, originalId: "orig", originalVolume: 0.8))

        // Redo all three (one step each): three takes again, the newest audible, the original muted.
        s.undo.redo()
        s.undo.redo()
        s.undo.redo()
        await s.edit.takes.idle()
        let takes = s.server.snapshot.values.filter { $0.id != "orig" }
        #expect(takes.count == 3)
        #expect(takes.filter { ($0.volume ?? 1) > 0 }.map(\.bytes) == [third], "only the newest sounds")
        #expect(Set(takes.map(\.bytes)) == [first, second, third])
        #expect(s.server.take("orig")?.volume == 0)
        #expect(s.undo.groupingLevel == 0 && s.undo.groupsByEvent)
        await s.edit.unlink()
    }

    /// The server's calls, with take groups and the clip's own mute (`ServerInfo.takeGroups`).
    struct GroupedEditing: AudioTakeEditing {
        let api: APIClient
        func uploadAudio(_ file: URL, projectId: String, sceneId: String?, sourceTrackId: String?) async throws -> AudioTrack {
            try await api.uploadAudio(file, projectId: projectId, sceneId: sceneId, sourceTrackId: sourceTrackId)
        }
        func placeTake(_ id: String, projectId: String, _ placement: TakePlacement) async throws { try await api.placeTake(id, projectId: projectId, placement) }
        func updateAudio(_ id: String, projectId: String, _ patch: AudioPatch) async throws { try await api.updateAudio(id, projectId: projectId, patch) }
        func deleteAudio(_ id: String, projectId: String) async throws { try await api.deleteAudio(id, projectId: projectId) }
        func supportsClipMute() async -> Bool { true }
        func supportsTakeGroups() async -> Bool { true }
        func audioClips(projectId: String) async throws -> [AudioTrack] { try await api.audioTracks(projectId: projectId) }
        func putTakeGroup(_ groupId: String, projectId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer {
            try await api.putTakeGroup(groupId, projectId: projectId, body)
        }
    }

    /// Collapsed takes: each ⌘S puts the whole line in one take group with ONE write (the new
    /// take active, the original and the earlier takes muted, no volume touched), and ⌘Z writes
    /// the group back as it was before that save; ⇧⌘Z writes it again.
    @Test func withTakeGroupsEverySaveIsOneGroupWriteAndUndoPutsTheGroupBack() async throws {
        let host = "je-groups"
        let server = FakeAudioServer()
        StubProtocol.setHandler({ server.handle($0) }, host: host)
        let api = APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let dir = try scratch(host)
        defer { try? FileManager.default.removeItem(at: dir) }
        let undo = UndoManager()
        let takes = LinkedAudioTakes(original: server.original, projectId: "p1", editing: GroupedEditing(api: api), undoManager: undo)
        let updates = EditRef<[LinkedAudioTakes.Update]>([])
        takes.onUpdate = { updates.value.append($0) }
        takes.currentOriginal = { server.original }
        takes.isOnTimeline = { server.take($0) != nil }
        struct Row: Equatable { var muted: Bool; var group: String?; var active: Bool; var volume: Double }
        func rows() -> [String: Row] { server.snapshot.mapValues { Row(muted: $0.muted, group: $0.group, active: $0.active, volume: $0.volume) } }
        let start = rows()

        try await takes.save(try toneFile("wav", seconds: 0.4, level: 0.9, in: dir))
        let afterFirst = rows()
        #expect(afterFirst["orig"] == Row(muted: true, group: "orig", active: false, volume: 0.8), "muted with the flag, its volume kept")
        #expect(afterFirst["take-1"] == Row(muted: false, group: "orig", active: true, volume: 0.8))
        try await takes.save(try toneFile("wav", seconds: 0.4, level: 0.2, in: dir))
        let afterSecond = rows()
        #expect(afterSecond["take-1"] == Row(muted: true, group: "orig", active: false, volume: 0.8), "the earlier take muted by the group's write")
        #expect(afterSecond["take-2"] == Row(muted: false, group: "orig", active: true, volume: 0.8))
        #expect(server.requests.filter { $0.hasPrefix("group ") } == ["group orig active=take-1", "group orig active=take-2"], "one PUT per ⌘S")
        #expect(!server.requests.contains { $0.hasPrefix("patch orig") || $0.hasPrefix("patch take-1 volume") || $0.hasPrefix("patch take-1 muted") },
                "no mute of its own: the group's write did it")
        #expect(updates.value.last?.groupStates["take-1"] == TakeClipState(muted: true, takeGroupId: "orig", takeActive: false))

        undo.undo()
        await takes.idle()
        #expect(rows() == afterFirst, "⌘Z: the second take gone, the first active and heard again")
        undo.undo()
        await takes.idle()
        #expect(rows() == start, "⌘Z: the original heard again, in no group")
        undo.redo()
        await takes.idle()
        undo.redo()
        await takes.idle()
        let again = rows()
        #expect(again.count == 3 && again.values.filter { !$0.muted }.count == 1, "⇧⌘Z ×2: one take heard")
        #expect(again.values.filter(\.active).count == 1 && again["orig"]?.muted == true)

        // Someone else changes the group: ⌘Z writes nothing, and the step goes.
        let active = try #require(again.first { $0.value.active }?.key)
        let other = try #require(again.keys.first { $0 != active && $0 != "orig" })
        server.change(other) { $0.active = true; $0.muted = false }
        server.change(active) { $0.active = false; $0.muted = true }
        let theirs = rows()
        let messages = EditRef<[String]>([])
        takes.onError = { messages.value.append($0) }
        undo.undo()
        await takes.idle()
        #expect(rows() == theirs, "nothing written over their change")
        #expect(!undo.canRedo, "the step left the history")
        #expect(messages.value.count == 1)
    }

    @Test func aFailedUploadLeavesTheEarlierTakeAsItWasAndNoStep() async throws {
        let s = try await setUp("je-fail")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let first = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.9, in: s.dir))
        try writeInPlace(first, to: s.edit.file)
        s.events.fire()
        try await waitFor { s.recorded.updated.count == 1 }
        let before = s.server.requests.count
        s.server.failNextUpload = true
        try writeInPlace(try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.1, in: s.dir)), to: s.edit.file)
        s.events.fire()
        try await waitFor { s.recorded.all.contains { if case .failed = $0 { true } else { false } } }
        await s.edit.takes.idle()
        // The first take was never touched: still there, still the one that sounds.
        #expect(s.server.snapshot.keys.sorted() == ["orig", "take-1"])
        #expect(s.server.take("take-1")?.bytes == first && s.server.take("take-1")?.volume == 0.8)
        #expect(!s.server.requests.dropFirst(before).contains { $0.hasPrefix("delete") || $0.hasPrefix("patch") })
        #expect(s.edit.takes.live?.take.newTrack.id == "take-1")
        #expect(s.server.take("orig")?.volume == 0)
        // Only the first save is a step: ⌘Z takes it back, then nothing is left.
        s.undo.undo()
        await s.edit.takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig"] && !s.undo.canUndo)
        await s.edit.unlink()
    }

    @Test func unlinkStopsWatchingDeletesTheWorkingCopyAndKeepsTheTakes() async throws {
        let s = try await setUp("je-unlink")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let first = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.9, in: s.dir))
        try writeInPlace(first, to: s.edit.file)
        s.events.fire()
        try await waitFor { s.recorded.updated.count == 1 }

        await s.edit.unlink()
        #expect(!s.edit.isLinked && !s.events.isStarted && s.events.stops >= 1)
        #expect(!(await s.edit.link.isWatching))
        #expect(!FileManager.default.fileExists(atPath: s.edit.file.deletingLastPathComponent().path))

        // A late ⌘S in Jämmer (its window still open): nothing comes back.
        try FileManager.default.createDirectory(at: s.edit.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: try toneFile("wav", level: 0.3, in: s.dir)).write(to: s.edit.file)
        s.events.fire()
        await s.edit.link.fileSaved()
        try await Task.sleep(for: .milliseconds(400))
        #expect(s.recorded.updated.count == 1 && s.server.snapshot.count == 2)
        // The take stays, and its undo step still works.
        s.undo.undo()
        await s.edit.takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig"] && s.server.take("orig")?.volume == 0.8)
        s.edit.takes.forgetUndo()
        #expect(!s.undo.canUndo && !s.undo.canRedo)
    }

    /// The real `DispatchSource` path with an in-place write, as Jämmer's ⌘S: one take.
    @Test func dispatchEventsSeeAnInPlaceSave() async throws {
        let server = FakeAudioServer()
        StubProtocol.setHandler({ server.handle($0) }, host: "je-dispatch")
        let api = APIClient(baseURL: URL(string: "http://je-dispatch")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let dir = try scratch("dispatch")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = try await JammerEdit.prepareWorkingCopy(clipId: "orig", from: try toneFile("aiff", in: dir),
                                                           baseDirectory: dir.appendingPathComponent("c"))
        let edit = LinkedAudioEdit(clip: server.original, file: file, projectId: "p1", editing: api, undoManager: nil)
        try await edit.start()
        let edited = try Data(contentsOf: try toneFile("aiff", level: 0.1, in: dir))
        try writeInPlace(edited, to: file)
        try await waitFor { server.take("take-1") != nil }
        await edit.takes.idle()
        #expect(server.take("take-1")?.bytes == edited && server.take("take-1")?.name == "Repliken (Jämmer).aiff")
        await edit.unlink()
    }
}
