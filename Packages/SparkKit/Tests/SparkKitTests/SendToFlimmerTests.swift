import CryptoKit
import Foundation
import Testing
@testable import SparkKit

// Send to Flimmer (the series' Send to Flimmer contract): uploads of raw WAV, streamed to disk; the
// sibling plan checked whole (every reason), its dry run, all or nothing, undo and redo; and a
// take's original muted with its own flag. Every sound is a made-up tone; no network but loopback.

/// A PCM WAV of a tone: `bits` 16 or 24, `channels`, `rate`, with a LIST chunk before `fmt `
/// when `extra`. `format` 3 writes a float header (for the refusal).
func toneWAV(seconds: Double, rate: Int = 48000, channels: Int = 1, bits: Int = 16, format: Int = 1, extra: Bool = false) -> Data {
    let frames = Int((seconds * Double(rate)).rounded()), bytes = bits / 8
    var samples = Data(capacity: frames * channels * bytes)
    for i in 0..<frames {
        let v = 0.5 * sin(2 * Double.pi * 330 * Double(i) / Double(rate))
        for _ in 0..<channels {
            let n = Int((v * Double((1 << (bits - 1)) - 1)).rounded())
            for b in 0..<bytes { samples.append(UInt8(truncatingIfNeeded: n >> (8 * b))) }
        }
    }
    func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
    func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
    var fmt = Data("fmt ".utf8) + u32(16) + u16(format) + u16(channels) + u32(rate)
    fmt += u32(rate * channels * bytes) + u16(channels * bytes) + u16(bits)
    let list = extra ? Data("LIST".utf8) + u32(4) + Data("INFO".utf8) : Data()
    let body = Data("WAVE".utf8) + list + fmt + Data("data".utf8) + u32(samples.count) + samples
    return Data("RIFF".utf8) + u32(body.count) + body
}

// Literals for plans in these tests ([…] and ["key": …] as JSON).
extension JSONValue: ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements, uniquingKeysWith: { a, _ in a })) }
}

private extension JSONValue {
    var list: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
}

/// A folder of the test's own, under the temporary directory the test run was given.
func uploadFolder() -> URL {
    let dir = TestTemp.root.appendingPathComponent("send-to-flimmer-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func write(_ data: Data, in dir: URL, _ name: String = UUID().uuidString) -> URL {
    let url = dir.appendingPathComponent(name)
    try? data.write(to: url)
    return url
}

/// A clock a test moves.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { value } }
    func advance(_ s: TimeInterval) { lock.withLock { value += s } }
}

@Suite struct WAVContentTests {
    @Test func readsSixteenAndTwentyFourBitHeadersAlsoWithAChunkBeforeTheSamples() {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = WAVFileInfo.read(write(toneWAV(seconds: 1, rate: 44100, bits: 16), in: dir))
        #expect(a?.bitsPerSample == 16 && a?.sampleRate == 44100 && a?.channels == 1 && a?.duration == 1)
        let b = WAVFileInfo.read(write(toneWAV(seconds: 0.5, channels: 2, bits: 24, extra: true), in: dir))
        #expect(b?.bitsPerSample == 24 && b?.blockAlign == 6 && b?.duration == 0.5)
        #expect(SiblingWAV.refusal(a) == nil && SiblingWAV.refusal(b) == nil)
    }

    /// Decided by the content: a float WAV, 96 kHz, six channels, an MP3 named .wav, an empty one.
    @Test func refusesWhatIsNotAWAVFlimmerTakes() {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let read = { (data: Data) in SiblingWAV.refusal(WAVFileInfo.read(write(data, in: dir, "x.wav"))) }
        #expect(read(toneWAV(seconds: 0.1, bits: 32, format: 3))?.contains("not integer PCM") == true)
        #expect(read(toneWAV(seconds: 0.1, rate: 96000))?.contains("96000 Hz") == true)
        #expect(read(toneWAV(seconds: 0.1, channels: 6))?.contains("6 channels") == true)
        #expect(read(toneWAV(seconds: 0.1, bits: 8))?.contains("8-bit") == true)
        #expect(read(Data("ID3\u{4} an mp3 named .wav".utf8))?.contains("not a WAV") == true)
        #expect(read(toneWAV(seconds: 0))?.contains("no samples") == true)
        #expect(SiblingWAV.bitDepths == [16, 24], "24 bit is taken as it is (the server reads both)")
    }
}

@Suite struct AgentUploadsTests {
    func store(_ dir: URL, free: Int64? = nil, clock: TestClock = TestClock(),
               limits: AgentUploads.Limits = .init(maxBytes: 10_000_000, maxChunkBytes: 400_000, keep: 3600, margin: 0)) -> AgentUploads {
        AgentUploads(directory: dir.appendingPathComponent("uploads"), limits: limits, now: { clock.now }, freeSpace: { _ in free })
    }

    @Test func aWholeFileIsCompleteWithItsHashAndFormat() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let uploads = store(dir)
        let bytes = toneWAV(seconds: 1, channels: 2, bits: 24)
        let upload = try await uploads.create(name: "berättare-jammer.wav", bytes: nil, body: write(bytes, in: dir))
        #expect(upload.status == .complete && upload.received == Int64(bytes.count))
        #expect(upload.sha256 == SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        #expect(upload.wav?.bitsPerSample == 24 && upload.wav?.channels == 2)
        #expect(try Data(contentsOf: upload.file) == bytes)
        let json = upload.json
        #expect(json["upload"]?["status"] == "complete" && json["upload"]?["name"] == "berättare-jammer.wav")
        #expect(json["upload"]?["format"]?["bitDepth"] == 24)
        #expect(json["upload"]?["id"]?.stringValue?.hasPrefix("up_") == true)
    }

    /// Pass 8, J1: that the chunks arrived showed only in the result. The debug log says each
    /// chunk (id, offset, length) and the complete upload (how many chunks), never the file's
    /// bytes or its name.
    @Test func eachChunkAndTheCompleteUploadAreLoggedWithoutTheContent() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        final class Lines: @unchecked Sendable {
            private let lock = NSLock()
            private var value: [String] = []
            var all: [String] { lock.withLock { value } }
            func add(_ line: String) { lock.withLock { value.append(line) } }
        }
        let lines = Lines()
        let uploads = AgentUploads(directory: dir.appendingPathComponent("uploads"),
                                   limits: .init(maxBytes: 10_000_000, maxChunkBytes: 400_000, keep: 3600, margin: 0),
                                   freeSpace: { _ in nil }, log: { lines.add($0) })
        let bytes = toneWAV(seconds: 1)   // 96 044 bytes
        let open = try await uploads.create(name: "hemlig-replik.wav", bytes: Int64(bytes.count), body: nil)
        let half = bytes.count / 2
        _ = try await uploads.append(open.id, offset: 0, body: write(bytes.prefix(half), in: dir))
        _ = try await uploads.append(open.id, offset: Int64(half), body: write(bytes.suffix(from: half), in: dir))
        _ = try await uploads.complete(open.id)
        let logged = lines.all
        #expect(logged.count == 4, "\(logged)")
        #expect(logged[1] == "upload \(open.id) chunk 1 taken: offset 0, length \(half), \(half) of \(bytes.count) bytes")
        #expect(logged[2] == "upload \(open.id) chunk 2 taken: offset \(half), length \(bytes.count - half), \(bytes.count) of \(bytes.count) bytes")
        #expect(logged[3] == "upload \(open.id) complete: 2 chunks, \(bytes.count) bytes")
        #expect(!logged.contains { $0.contains("hemlig") || $0.contains("RIFF") }, "never the name or the content")
    }

    @Test func aFileWithTheWrongContentIsRefusedAndNothingIsKept() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let uploads = store(dir)
        let body = write(Data("ID3 not a wav".utf8), in: dir)
        await #expect(throws: AgentAPIError.self) { try await uploads.create(name: "a.wav", bytes: nil, body: body) }
        do { _ = try await uploads.create(name: "b.wav", bytes: nil, body: write(toneWAV(seconds: 0.1, bits: 32, format: 3), in: dir)) }
        catch { #expect(error.code == .unsupportedMedia && error.status == 415) }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("uploads").path)) ?? []
        #expect(left.isEmpty, "\(left)")
    }

    @Test func inChunksAtTheRightOffsetThenComplete() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let uploads = store(dir)
        let bytes = toneWAV(seconds: 2)   // 192 044 bytes
        let open = try await uploads.create(name: "mix.wav", bytes: Int64(bytes.count), body: nil)
        #expect(open.status == .open && open.json["upload"]?["bytes"] == .number(Double(bytes.count)))
        let half = bytes.count / 2
        _ = try await uploads.append(open.id, offset: 0, body: write(bytes.prefix(half), in: dir))
        // A chunk at the wrong offset changes nothing.
        do { _ = try await uploads.append(open.id, offset: 10, body: write(bytes.suffix(from: half), in: dir)); Issue.record("accepted") }
        catch { #expect(error.reason == "wrong_offset" && error.json["error"]?["expected"] == .number(Double(half))) }
        do { _ = try await uploads.complete(open.id); Issue.record("completed half a file") }
        catch { #expect(error.reason == "upload_incomplete") }
        _ = try await uploads.append(open.id, offset: Int64(half), body: write(bytes.suffix(from: half), in: dir))
        let done = try await uploads.complete(open.id)
        #expect(done.status == .complete && done.sha256 == SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        #expect(try Data(contentsOf: done.file) == bytes)
    }

    @Test func limitsAndRoomAreCheckedBeforeTheBodyIsRead() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let uploads = store(dir)
        func head(_ method: String, _ path: String, length: Int, agent: Bool = true) -> AgentHTTPRequest {
            var headers = ["host": "127.0.0.1:9002", "content-length": "\(length)"]
            if agent { headers["x-flimmer-agent"] = "1" }
            return AgentHTTPRequest(method: method, target: path, path: path, headers: headers)
        }
        guard case .refuse(let big) = await uploads.streamPlan(for: head("POST", "/api/v1/uploads", length: 500_000), port: 9002) else { Issue.record("not refused"); return }
        #expect(big.status == 413)
        guard case .refuse(let noAgent) = await uploads.streamPlan(for: head("POST", "/api/v1/uploads", length: 10, agent: false), port: 9002) else { Issue.record("not refused"); return }
        #expect(noAgent.status == 403, "the security checks come first")
        guard case .file = await uploads.streamPlan(for: head("POST", "/api/v1/uploads", length: 1000), port: 9002) else { Issue.record("not streamed"); return }
        #expect(await uploads.streamPlan(for: head("GET", "/api/v1/status", length: 0), port: 9002) == .buffer)
        guard case .refuse(let unknown) = await uploads.streamPlan(for: head("PUT", "/api/v1/uploads/up_nothing", length: 10), port: 9002) else { Issue.record("not refused"); return }
        #expect(unknown.status == 404)
        do { _ = try await uploads.create(name: "big.wav", bytes: 20_000_000, body: nil); Issue.record("too large accepted") }
        catch { #expect(error.status == 413 && error.code == .tooLarge) }

        let full = store(dir, free: 1000)
        guard case .refuse(let noRoom) = await full.streamPlan(for: head("POST", "/api/v1/uploads", length: 5000), port: 9002) else { Issue.record("not refused"); return }
        #expect(noRoom.status == 507)
        do { _ = try await full.create(name: "a.wav", bytes: 5000, body: nil); Issue.record("no room accepted") }
        catch { #expect(error.status == 507 && error.code == .noSpace) }
    }

    @Test func anUnusedUploadGoesAfterAnHourAndAllGoWhenFlimmerQuits() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock()
        let uploads = store(dir, clock: clock)
        let a = try await uploads.create(name: "a.wav", bytes: nil, body: write(toneWAV(seconds: 0.1), in: dir))
        clock.advance(3000)
        let b = try await uploads.create(name: "b.wav", bytes: nil, body: write(toneWAV(seconds: 0.1), in: dir))
        clock.advance(700)
        #expect(await uploads.lookup(a.id) == nil, "an hour after it was written")
        #expect(!FileManager.default.fileExists(atPath: a.file.path))
        #expect(await uploads.lookup(b.id) != nil)
        // Used by a plan: kept for redo, then gone too; released (a failed plan): usable again.
        await uploads.markUsed([b.id])
        let used = await uploads.lookup(b.id)?.status
        let kept = await uploads.keptFile(b.id)
        #expect(used == .used && kept != nil)
        await uploads.release([b.id])
        #expect(await uploads.lookup(b.id)?.status == .complete)
        await uploads.removeAll()
        let gone = await uploads.lookup(b.id)
        #expect(gone == nil && !FileManager.default.fileExists(atPath: dir.appendingPathComponent("uploads").path))
    }

    @Test func theListingSaysTheLimits() {
        let listing = AgentAPI.defaultListingExtras["uploads"]
        #expect(listing?["wavBitDepths"] == .array([16, 24]))
        #expect(listing?["wavSampleRates"] == .array([44100, 48000]))
        #expect(listing?["maxBytes"] == .number(Double(2 * 1024 * 1024 * 1024)))
        #expect(listing?["maxChunkBytes"] == .number(Double(64 * 1024 * 1024)))
    }
}

/// The real loopback server: a body larger than the 1 MB a request may have in memory is
/// streamed to a file, in one piece and in chunks, and reaches the upload as it was sent.
@Suite(.serialized) struct AgentUploadServerTests {
    func serve(_ uploads: AgentUploads) async throws -> (AgentHTTPServer, Int) {
        let ports = try TestPorts.block(3)
        let server = AgentHTTPServer(streamer: { request, port in await uploads.streamPlan(for: request, port: Int(port)) }, handler: TestServerMark.marking { request, port in
            let api = AgentAPI(port: Int(port), perform: { op, params in
                try await AgentUploadOperations.perform(op.name, params, store: uploads, body: AgentCaller.bodyFile)
            }, listingExtras: ["uploads": uploads.listing])
            return await api.handle(request)
        })
        let port = try await server.start(ports: ports)
        return (server, Int(port))
    }

    func send(_ method: String, _ url: String, body: Data? = nil, type: String = "audio/wav") async throws -> (Int, JSONValue) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("1", forHTTPHeaderField: "X-Flimmer-Agent")
        request.setValue("jammer", forHTTPHeaderField: "X-Sibling")
        if let body { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        let data: Data, response: URLResponse
        if let body { (data, response) = try await URLSession.shared.upload(for: request, from: body) }
        else { (data, response) = try await URLSession.shared.data(for: request) }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null)
    }

    @Test func aLargeBodyIsStreamedWholeAndInChunks() async throws {
        let dir = uploadFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let uploads = AgentUploads(directory: dir.appendingPathComponent("uploads"),
                                   limits: .init(maxBytes: 50_000_000, maxChunkBytes: 4_000_000, keep: 3600, margin: 0), freeSpace: { _ in nil })
        let (server, port) = try await serve(uploads)
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)/api/v1/uploads"
        let wav = toneWAV(seconds: 20, channels: 2, bits: 24)   // 5.76 MB: more than the 1 MB a request may carry otherwise
        // Whole: over maxChunkBytes, refused before it is read.
        let (refused, why) = try await send("POST", "\(base)?name=mix.wav", body: wav)
        #expect(refused == 413 && why["error"]?["code"] == "too_large")
        // In chunks of 3 MB (each over 1 MB, streamed).
        let (opened, open) = try await send("POST", "\(base)?name=mix.wav&bytes=\(wav.count)")
        #expect(opened == 201)
        let id = open["upload"]?["id"]?.stringValue ?? ""
        var offset = 0
        while offset < wav.count {
            let piece = wav.subdata(in: offset..<min(wav.count, offset + 3_000_000))
            let (status, answer) = try await send("PUT", "\(base)/\(id)?offset=\(offset)", body: piece, type: "application/octet-stream")
            #expect(status == 200, "\(answer)")
            offset += piece.count
        }
        let (completed, done) = try await send("POST", "\(base)/\(id)/complete")
        #expect(completed == 200 && done["upload"]?["status"] == "complete")
        #expect(done["upload"]?["sha256"]?.stringValue == SHA256.hash(data: wav).map { String(format: "%02x", $0) }.joined())
        // A file sent whole, 1.9 MB (over the in-memory limit, under maxChunkBytes): 201, complete.
        let small = toneWAV(seconds: 10, bits: 16, extra: true)
        let (created, one) = try await send("POST", "\(base)?name=berattare.wav", body: small)
        #expect(created == 201 && one["upload"]?["status"] == "complete" && one["upload"]?["received"] == .number(Double(small.count)))
        // Wrong content, by content: 415.
        let (unsupported, bad) = try await send("POST", "\(base)?name=x.wav", body: Data(repeating: 7, count: 1_500_000))
        #expect(unsupported == 415 && bad["error"]?["code"] == "unsupported_media")
        // GET and DELETE.
        #expect(try await send("GET", "\(base)/\(id)").0 == 200)
        #expect(try await send("DELETE", "\(base)/\(id)").0 == 200)
        #expect(try await send("GET", "\(base)/\(id)").0 == 404)
        // Nothing half-written is left in the folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("uploads").path)
        #expect(!left.contains { $0.hasPrefix("incoming-") }, "\(left)")
        // The operations listing says the limits beside the list.
        let (_, ops) = try await send("GET", "http://127.0.0.1:\(port)/api/v1/operations")
        #expect(ops["uploads"]?["maxChunkBytes"] == .number(4_000_000) && ops["uploads"]?["wavBitDepths"] == .array([16, 24]))
    }
}

// MARK: - The plan

/// What a plan did on the "server", in order, with failures on demand.
actor FakePlanServer: SiblingPlanEditing {
    var log: [String] = []
    var clips: [String: AudioTrack] = [:]
    var tracks: [String: TimelineTrack] = [:]
    var failUploadNumber: Int?
    var failTrackUpdate = false
    /// Uploads from this one on take a while (half a second): long enough to cancel the plan
    /// meanwhile. The upload under way is carried through all the same, as a real request is
    /// (`SiblingPlanRun.shielded`).
    var holdFrom: Int?
    private var counter = 0

    init(clips: [AudioTrack], tracks: [TimelineTrack]) {
        for c in clips { self.clips[c.id] = c }
        for t in tracks { self.tracks[t.id] = t }
    }

    func set(failUpload n: Int? = nil, failTrackUpdate: Bool = false, holdFrom: Int? = nil) {
        failUploadNumber = n; self.failTrackUpdate = failTrackUpdate; self.holdFrom = holdFrom
    }

    func addTrack(name: String, id: String?) async throws -> TimelineTrack {
        counter += 1
        if let id, tracks[id] != nil { throw APIError.server(status: 409, message: "A timeline track with this id exists") }
        // At the end, as the server puts it (after the highest place).
        let t = TimelineTrack(id: id ?? "track-new-\(counter)", name: name, position: (tracks.values.map(\.position).max() ?? -1) + 1)
        tracks[t.id] = t
        log.append("addTrack \(name)")
        return t
    }
    func deleteTrack(_ id: String) async throws { tracks[id] = nil; log.append("deleteTrack \(id)") }
    /// The tracks' ids in their order.
    var order: [String] { tracks.values.sorted { ($0.position, $0.id) < ($1.position, $1.id) }.map(\.id) }
    func updateTrack(_ id: String, _ patch: TrackPatch) async throws {
        if failTrackUpdate { throw APIError.server(status: 500, message: "boom") }
        if let v = patch.volume { tracks[id]?.volume = v }
        if let m = patch.muted { tracks[id]?.muted = m }
        if let p = patch.position, tracks[id] != nil {
            // 0-based place among the tracks; the others are renumbered (as the server does).
            var ids = order.filter { $0 != id }
            ids.insert(id, at: min(p, ids.count))
            for (n, other) in ids.enumerated() { tracks[other]?.position = n }
            log.append("moveTrack \(id) to \(p)")
            return
        }
        log.append("updateTrack \(id) volume=\(patch.volume.map { String($0) } ?? "-") muted=\(patch.muted.map { String($0) } ?? "-")")
    }
    func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String?) async throws -> AudioTrack {
        counter += 1
        if let holdFrom, counter >= holdFrom { try? await Task.sleep(for: .milliseconds(500)) }
        if failUploadNumber == counter { throw APIError.server(status: 500, message: "upload failed") }
        if let id, clips[id] != nil { throw APIError.server(status: 409, message: "An audio clip with this id exists") }
        var clip = AudioTrack(id: id ?? "made-\(counter)", duration: 2, trackId: trackId)
        clip.originalName = name
        clip.sourceTrackId = sourceTrackId
        if let source = sourceTrackId.flatMap({ clips[$0] }), timelineOffset == nil {
            clip.timelineOffset = source.timelineOffset; clip.linkedShotId = source.linkedShotId; clip.clipRelativeOffset = source.clipRelativeOffset
        } else if let timelineOffset { clip.timelineOffset = timelineOffset }
        clips[clip.id] = clip
        log.append("upload \(name) source=\(sourceTrackId ?? "-") track=\(trackId ?? "-") offset=\(timelineOffset.map { String($0) } ?? "-")")
        return clip
    }
    func updateAudio(_ id: String, _ patch: AudioPatch) async throws {
        if let m = patch.muted { clips[id]?.muted = m }
        if let r = patch.clipRelativeOffset { clips[id]?.clipRelativeOffset = r }
        if patch.volume != nil { log.append("VOLUME CHANGED \(id)") }
        log.append("audio \(id) muted=\(patch.muted.map { String($0) } ?? "-")\(patch.clipRelativeOffset.map { " rel=\($0)" } ?? "")")
    }
    func deleteAudio(_ id: String) async throws {
        clips[id] = nil
        transcripts[id] = nil   // as on the server: a clip's transcript goes with it
        log.append("delete \(id)")
    }

    // The transcripts, as the server keeps them (one per clip).
    var transcripts: [String: AudioTranscript] = [:]
    func storeTranscript(_ transcript: AudioTranscript, clipId: String) throws {
        guard clips[clipId] != nil else { throw APIError.server(status: 404, message: "no such clip") }
        transcripts[clipId] = transcript
    }

    // A server with `redoKeepsFiles`: an undo's delete keeps the clip's file, a redo puts the
    // clip back from it with its id (no upload), and a discard deletes it.
    var keepsFiles = false
    /// The clips whose files are kept, with what each was.
    var kept: [String: AudioTrack] = [:]
    var discarded: [String] = []
    func set(keepsFiles: Bool) { self.keepsFiles = keepsFiles }
    /// Planted: the server no longer has the kept file (swept, or lost).
    func loseKeptFile(_ id: String) { kept[id] = nil }

    func deleteAudioKeepingFile(_ id: String) async throws -> Bool {
        let clip = clips[id]
        try await deleteAudio(id)
        guard keepsFiles, let clip else { return false }
        kept[id] = clip
        log.append("kept \(id)")
        return true
    }
    func restoreKeptAudio(id: String, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?,
                          timelineOffset: Double?) async throws -> AudioTrack? {
        guard keepsFiles else { return nil }
        guard var clip = kept.removeValue(forKey: id) else { throw APIError.server(status: 410, message: "The file of audio clip \(id) is no longer kept on the server") }
        if clips[id] != nil { throw APIError.server(status: 409, message: "An audio clip with this id exists") }
        clip.trackId = trackId
        // Recorded again as a new row: in no take group, not muted (as the server does).
        clip.takeGroupId = nil; clip.takeActive = false; clip.muted = false
        clips[id] = clip
        log.append("restore \(id)")
        return clip
    }
    func discardKeptAudio(_ ids: [String]) async {
        for id in ids where kept.removeValue(forKey: id) != nil { discarded.append(id) }
    }

    // Take groups, as the server writes them (`FakeTakeGroups`).
    var groupWrites: [String] = []
    func putTakeGroup(_ groupId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer {
        let rows = clips.values.sorted { $0.id < $1.id }.map { FakeTakeGroups.Row(id: $0.id, group: $0.takeGroupId, active: $0.takeActive == true, muted: $0.isMutedForAll) }
        let (answer, written) = try FakeTakeGroups.put(groupId, body, rows: rows)
        for row in written { clips[row.id]?.apply(TakeClipState(muted: row.muted, takeGroupId: row.group, takeActive: row.active)) }
        groupWrites.append(groupId)
        log.append("group \(groupId) active=\(body.activeId ?? "-")")
        return answer
    }
    /// Several groups in one transaction (`PUT …/take-groups`), when `batch` is on: one refused
    /// and none is written (the clips as they were), the error that group's.
    var batch = false
    func supportsTakeGroupBatch() async -> Bool { batch }
    func putTakeGroups(_ writes: [TakeGroupWrite]) async throws -> [TakeGroupAnswer] {
        let saved = clips, savedWrites = groupWrites, savedLog = log
        var answers: [TakeGroupAnswer] = []
        do {
            for w in writes { answers.append(try await putTakeGroup(w.groupId, w.body)) }
        } catch {
            clips = saved; groupWrites = savedWrites; log = savedLog
            log.append("groups refused \(writes.map(\.groupId).joined(separator: ","))")
            throw error
        }
        log = savedLog + ["groups \(writes.map(\.groupId).joined(separator: ","))"]
        return answers
    }
    /// A colleague's change of a group: `id` becomes its active take (heard), the rest muted.
    func colleagueActivates(_ id: String) {
        guard let g = clips[id]?.takeGroupId else { return }
        for key in clips.keys where clips[key]?.takeGroupId == g {
            clips[key]?.takeActive = key == id
            clips[key]?.muted = key != id
        }
    }
}

/// The server's take group write (videoproducer `lib/take-groups.ts`), for made-up servers:
/// 409 `stale` when the active take is another than `ifActiveId`, 422 when a current member is
/// left out, the rows after the write, and `before`, the body that undoes it.
enum FakeTakeGroups {
    struct Row: Equatable { var id: String; var group: String?; var active: Bool; var muted: Bool }

    static func put(_ groupId: String, _ body: TakeGroupBody, rows: [Row]) throws -> (TakeGroupAnswer, [Row]) {
        let current = rows.filter { $0.group == groupId }
        let activeNow = current.first { $0.active }?.id
        if body.ifActiveId != activeNow {
            throw APIError.server(status: 409, message: "The take group changed since it was read", answer: ServerAnswer(code: "stale"))
        }
        let named = body.members + body.released
        guard current.allSatisfy({ c in named.contains { $0.id == c.id } }) else {
            throw APIError.server(status: 422, message: "Every clip in the group now must be in members or released", answer: ServerAnswer(code: "unlisted_member"))
        }
        guard named.allSatisfy({ m in rows.contains { $0.id == m.id } }) else {
            throw APIError.server(status: 404, message: "Audio clip not in this project", answer: ServerAnswer(code: "not_found"))
        }
        let lone = current.count < 2
        let was = { (r: Row) in TakeGroupMember(id: r.id, muted: r.muted) }
        let before = TakeGroupBody(activeId: lone ? nil : activeNow, members: lone ? [] : current.map(was),
                                   released: (lone ? current : []).map(was) + named.compactMap { m in rows.first { $0.id == m.id && $0.group != groupId } }.map(was),
                                   ifActiveId: body.activeId)
        let written = body.members.map { Row(id: $0.id, group: groupId, active: $0.id == body.activeId, muted: $0.muted) }
            + body.released.map { Row(id: $0.id, group: nil, active: false, muted: $0.muted) }
        return (TakeGroupAnswer(group: .init(id: groupId, activeId: body.activeId, members: body.members), before: before), written)
    }
}

extension FakePlanServer: SiblingPlanTranscripts {
    func put(_ transcript: AudioTranscript, clipId: String) async throws { try storeTranscript(transcript, clipId: clipId) }
}

/// A project: one story with two shots (4 s and 3 s), a Dialog track with a linked clip and a
/// free one, a locked track, and a Musik track.
struct PlanFixture {
    var dialog = TimelineTrack(id: "t-dialog", name: "Dialog", position: 0)
    var locked = TimelineTrack(id: "t-locked", name: "Låst", position: 1, locked: true)
    var musik = TimelineTrack(id: "t-musik", name: "Musik", position: 2, volume: 0.9)
    var linkedClip: AudioTrack
    var freeClip: AudioTrack
    var nextClip: AudioTrack
    var lockedClip: AudioTrack
    var shots: [Shot]
    var uploads: [String: AgentUpload] = [:]
    var deleted: Set<String> = ["gone-clip"]
    /// More clips (an older take of a clip, a take group).
    var more: [AudioTrack] = []
    /// The server has take groups.
    var takeGroups = false

    init() {
        shots = [Shot(id: "shot-1", sceneId: "scene-1", name: "Dimma", duration: 4), Shot(id: "shot-2", sceneId: "scene-1", name: "Måsen", duration: 3)]
        linkedClip = AudioTrack(id: "clip-linked", duration: 6, linkedShotId: "shot-2", clipRelativeOffset: 0.5, sceneId: "scene-1", trackId: "t-dialog")
        linkedClip.volume = 0.6; linkedClip.fadeIn = 0.25; linkedClip.muted = false
        freeClip = AudioTrack(id: "clip-free", duration: 2, timelineOffset: 1, trackId: "t-musik")
        freeClip.muted = false
        nextClip = AudioTrack(id: "clip-next", duration: 2, timelineOffset: 3.5, trackId: "t-musik")
        lockedClip = AudioTrack(id: "clip-locked", duration: 2, timelineOffset: 0, trackId: "t-locked")
        for (id, status, seconds) in [("up_a", AgentUpload.Status.complete, 3.0), ("up_b", .complete, 2.0), ("up_c", .complete, 4.0),
                                      ("up_open", .open, 0), ("up_used", .used, 1)] {
            uploads[id] = AgentUpload(id: id, name: "\(id)-jammer.wav", status: status, received: 100, declared: nil, sha256: nil,
                                      wav: WAVFileInfo(format: 1, channels: 1, sampleRate: 48000, bitsPerSample: 24, blockAlign: 3, dataStart: 44,
                                                       dataBytes: Int64(seconds * 48000 * 3)),
                                      expiresAt: .distantFuture, file: URL(fileURLWithPath: "/nonexistent/\(id).wav"))
        }
    }

    var clips: [AudioTrack] { [linkedClip, freeClip, nextClip, lockedClip] + more }
    var tracks: [TimelineTrack] { [dialog, locked, musik] }

    var context: SiblingPlanContext {
        let deleted = deleted
        return SiblingPlanContext(projectId: "proj-1", storyIds: ["story-1"],
                                  layout: TimelineLayout(shots: shots, tracks: clips, lanes: tracks),
                                  clips: clips, tracks: tracks, uploads: uploads,
                                  wasDeleted: { deleted.contains($0) }, mixTrackName: "Jämmer-mix", takeGroups: takeGroups)
    }

    static func params(mode: String = "takes", dryRun: Bool = true, items: [JSONValue] = [], trackSettings: [JSONValue] = [],
                       listed: [JSONValue] = [], project: String = "proj-1", story: String = "story-1") -> [String: JSONValue] {
        ["projectId": .string(project), "storyId": .string(story), "exportVersion": 2, "mode": .string(mode), "dryRun": .bool(dryRun),
         "items": .array(items), "trackSettings": .array(trackSettings), "listed": .array(listed)]
    }

    func resolve(_ params: [String: JSONValue]) throws(AgentAPIError) -> SiblingPlanResolved {
        try context.resolve(try SiblingPlanRequest.parse(params))
    }
}

@Suite struct SiblingPlanCheckTests {
    let f = PlanFixture()

    func reason(_ params: [String: JSONValue]) -> (String?, Int?, Int) {
        do { _ = try f.resolve(params); return (nil, nil, 200) } catch { return (error.reason, error.item, error.status) }
    }

    @Test func everyReasonOfTheTableWithTheItItIsAbout() {
        let take: (String, String) -> JSONValue = { clip, up in .object(["kind": "take", "clipId": .string(clip), "uploadId": .string(up)]) }
        let ok = take("clip-free", "up_a")
        #expect(reason(PlanFixture.params(items: [ok], project: "other")).0 == "wrong_project")
        #expect(reason(PlanFixture.params(items: [ok], story: "story-9")).0 == "wrong_story")
        #expect(reason(PlanFixture.params(items: [ok, take("no-such", "up_b")])) == ("unknown_clip", 1, 422))
        #expect(reason(PlanFixture.params(items: [ok, take("gone-clip", "up_b")])) == ("clip_deleted", 1, 422))
        #expect(reason(PlanFixture.params(items: [ok, .object(["kind": "new", "uploadId": "up_b", "trackId": "t-none", "position": ["timelineOffset": 1]])])) == ("unknown_track", 1, 422))
        #expect(reason(PlanFixture.params(trackSettings: [["trackId": "t-none", "volume": 0.5]])).0 == "unknown_track")
        #expect(reason(PlanFixture.params(items: [take("clip-free", "up_nothing")])) == ("unknown_upload", 0, 422))
        #expect(reason(PlanFixture.params(items: [take("clip-free", "up_open")])) == ("upload_open", 0, 422))
        #expect(reason(PlanFixture.params(items: [take("clip-free", "up_used")])) == ("upload_used", 0, 422))
        #expect(reason(PlanFixture.params(items: [ok, take("clip-free", "up_b")])) == ("duplicate_clip", 1, 422))
        #expect(reason(PlanFixture.params(items: [.object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_a", "position": ["timelineOffset": 2]])])) == ("wrong_position_kind", 0, 422))
        #expect(reason(PlanFixture.params(items: [.object(["kind": "take", "clipId": "clip-free", "uploadId": "up_a", "position": ["clipRelativeOffset": 2]])])) == ("wrong_position_kind", 0, 422))
        #expect(reason(PlanFixture.params(items: [take("clip-locked", "up_a")])) == ("locked_track", 0, 422))
        #expect(reason(PlanFixture.params(items: [.object(["kind": "new", "uploadId": "up_b", "trackId": "t-locked", "position": ["timelineOffset": 1]])])) == ("locked_track", 0, 422))
        #expect(reason(PlanFixture.params()).0 == "nothing_to_change")
        // Only track settings: allowed.
        #expect(reason(PlanFixture.params(trackSettings: [["trackId": "t-musik", "muted": true]])).2 == 200)
    }

    @Test func theReasonAndTheItemAreInsideTheError() {
        do { _ = try f.resolve(PlanFixture.params(items: [.object(["kind": "take", "clipId": "clip-free", "uploadId": "up_a"]),
                                                          .object(["kind": "take", "clipId": "no-such", "uploadId": "up_b"])])) }
        catch {
            #expect(error.json["error"]?["code"] == "unprocessable" && error.json["error"]?["reason"] == "unknown_clip")
            #expect(error.json["error"]?["item"] == 1)
        }
    }

    /// The shape is checked first: an unknown name anywhere, a wrong type, another export version.
    @Test func anUnknownFieldOrAWrongVersionIsABadRequest() {
        func bad(_ params: [String: JSONValue]) -> String? {
            do { _ = try SiblingPlanRequest.parse(params); return nil } catch { return error.code == .badRequest ? error.message : "not 400" }
        }
        #expect(bad(PlanFixture.params(items: [["kind": "take", "clipId": "c", "uploadId": "u", "gain": 2]]))?.contains("items[0].gain") == true)
        #expect(bad(PlanFixture.params(items: [["kind": "take", "clipId": "c", "uploadId": "u", "position": ["seconds": 1]]]))?.contains("position.seconds") == true)
        #expect(bad(PlanFixture.params(trackSettings: [["trackId": "t", "pan": 0]]))?.contains("trackSettings[0].pan") == true)
        #expect(bad(PlanFixture.params(trackSettings: [["trackId": "t", "volume": 1.5]])) != nil)
        var old = PlanFixture.params(items: [["kind": "take", "clipId": "c", "uploadId": "u"]])
        old["exportVersion"] = 1
        #expect(bad(old)?.contains("exportVersion 1") == true)
        #expect(bad(PlanFixture.params(mode: "mix", items: [["kind": "mix", "uploadId": "u"], ["kind": "mix", "uploadId": "v"]])) != nil)
        #expect(bad(PlanFixture.params(mode: "mix", items: [["kind": "take", "clipId": "c", "uploadId": "u"]])) != nil)
        #expect(bad(PlanFixture.params(items: [["kind": "new", "uploadId": "u"]]))?.contains("timelineOffset") == true)
        #expect(bad(PlanFixture.params(items: [["kind": "take", "clipId": "c", "uploadId": "u"], ["kind": "take", "clipId": "d", "uploadId": "u"]])) == nil,
                "the same upload twice is the plan's check, below")
    }

    @Test func aDryRunSaysWhatWouldBeMadeMutedAndSetAndTheOverlaps() throws {
        let plan = try f.resolve(PlanFixture.params(items: [
            .object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_a"]),
            .object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c", "name": "Stråke (Jämmer)"]),
            .object(["kind": "new", "uploadId": "up_b", "name": "Ny stråke", "position": ["timelineOffset": 9]]),
        ], trackSettings: [["trackId": "t-musik", "volume": 0.7, "muted": false]], listed: [["kind": "deleted", "clipId": "x"]]))
        let json = plan.dryRunJSON
        #expect(json["dryRun"] == true)
        let made = json["wouldCreate"]?.list ?? []
        #expect(made.count == 3)
        // The linked take: at its original's place, shot 2 starts at 4, + 0.5.
        #expect(made[0]["timelineOffset"] == 4.5 && made[0]["takeOf"] == "clip-linked" && made[0]["trackId"] == "t-dialog"
                && made[0]["name"] == "up_a-jammer" && made[0]["duration"] == 3 && made[0]["linkedShotId"] == "shot-2")
        #expect(made[1]["name"] == "Stråke (Jämmer)" && made[1]["trackName"] == "Musik")
        #expect(made[2]["newTrack"] == true && made[2]["trackName"] == "Ny stråke" && made[2]["trackId"] == .null)
        #expect(json["wouldMute"] == .array(["clip-linked", "clip-free"]))
        #expect(json["wouldSetTracks"]?.list?.first?["volume"] == 0.7)
        // The free take is 4 s from 1 s: it reaches 1.5 s into the next clip at 3.5 on its track.
        #expect(json["overlaps"] == .array([.object(["item": 1, "with": "clip-next", "seconds": 1.5])]))
        #expect(json["listed"] == .array([["kind": "deleted", "clipId": "x"]]))
        #expect(json["warnings"]?.list?.count == 2, "both takes differ from their originals' length")
    }

    @Test func aMixIsOneClipAtZeroOnANewTrack() throws {
        let plan = try f.resolve(PlanFixture.params(mode: "mix", items: [["kind": "mix", "uploadId": "up_c"]]))
        let made = plan.dryRunJSON["wouldCreate"]?.list?.first
        #expect(made?["timelineOffset"] == 0 && made?["trackName"] == "Jämmer-mix" && made?["newTrack"] == true)
        #expect(plan.dryRunJSON["wouldMute"] == .array([]))
    }
}

@Suite struct SiblingPlanRunTests {
    let f = PlanFixture()

    func plan() throws -> SiblingPlanResolved {
        try f.resolve(PlanFixture.params(dryRun: false, items: [
            .object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_a", "position": ["clipRelativeOffset": 0.4]]),
            .object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"]),
            .object(["kind": "new", "uploadId": "up_b", "name": "Ny stråke", "position": ["timelineOffset": 9]]),
        ], trackSettings: [["trackId": "t-musik", "volume": 0.7, "muted": true]]))
    }

    let file: @Sendable (String) async -> URL? = { URL(fileURLWithPath: "/kept/\($0).wav") }

    @Test func takesGoOnTheirOriginalsTrackLinkedAndTheOriginalsAreMutedWithTheFlag() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let resolved = try plan()
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        let log = await server.log
        #expect(log == [
            "upload up_a-jammer.wav source=clip-linked track=t-dialog offset=-",
            "audio made-1 muted=- rel=0.4",
            "upload up_c-jammer.wav source=clip-free track=t-musik offset=-",
            "addTrack Ny stråke",
            "upload Ny stråke.wav source=- track=track-new-3 offset=9.0",
            "audio clip-linked muted=true", "audio clip-free muted=true",
            "updateTrack t-musik volume=0.7 muted=true",
        ])
        #expect(!log.contains { $0.hasPrefix("VOLUME") }, "no volume is touched")
        let original = await server.clips["clip-linked"]
        #expect(original?.muted == true && original?.volume == 0.6 && original?.fadeIn == 0.25, "muted with the flag; volume and fades untouched")
        let take = await server.clips["made-1"]
        #expect(take?.linkedShotId == "shot-2" && take?.clipRelativeOffset == 0.4 && take?.sourceTrackId == "clip-linked")
        let result = resolved.resultJSON(applied)
        #expect(result["created"]?.list?.map { $0["clipId"] } == ["made-1", "made-2", "made-4"])
        #expect(result["muted"] == .array(["clip-linked", "clip-free"]))
    }

    /// All or nothing: an upload fails, or a track setting does, and what was made goes again.
    @Test func aFailureTakesAwayWhatWasMadeAndMutesNothing() async throws {
        for failure in ["upload", "track"] {
            let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
            if failure == "upload" { await server.set(failUpload: 4) } else { await server.set(failTrackUpdate: true) }
            await #expect(throws: (any Error).self) { _ = try await SiblingPlanRun.apply(try plan(), editing: server, file: file) }
            let clips = await server.clips
            #expect(Set(clips.keys) == Set(f.clips.map(\.id)), "\(failure): no new clip is left: \(clips.keys.sorted())")
            #expect(clips.values.allSatisfy { $0.muted != true }, "\(failure): nothing stays muted")
            let tracks = await server.tracks
            #expect(tracks.keys.sorted() == ["t-dialog", "t-locked", "t-musik"], "\(failure): the new track went again")
            #expect(tracks["t-musik"]?.volume == 0.9, "\(failure): the track is as it was")
        }
    }

    @Test func aCancelTakesAwayWhatWasMade() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let resolved = try plan()
        // The first take goes up; the second upload takes a while, and the plan is canceled
        // meanwhile: that upload is done all the same, and then both takes are taken back.
        await server.set(holdFrom: 2)
        let first = Task { try await SiblingPlanRun.apply(resolved, editing: server, file: file) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await server.clips["made-1"] != nil, "the first take was made")
        first.cancel()
        let outcome = await first.result
        if case .success = outcome { Issue.record("a canceled plan succeeded") }
        if case .failure(let error) = outcome { #expect((error as? SiblingPlanRun.Stopped)?.isCancel == true) }
        let clips = await server.clips
        // (Under load the cancel can come before the second upload starts; then it is never made.)
        let log = await server.log
        if log.contains(where: { $0.hasPrefix("upload up_c") }) { #expect(log.contains("delete made-2"), "the upload under way was done, and taken back") }
        #expect(Set(clips.keys) == Set(f.clips.map(\.id)))
        #expect(clips.values.allSatisfy { $0.muted != true })
    }

    /// ⌘Z: every new take goes, every original is unmuted, the tracks are as before; ⇧⌘Z: again.
    @Test func undoAndRedo() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        let resolved = try plan()
        let applied = try await SiblingPlanRun.apply(resolved, editing: server, file: file)
        try await applied.undo(server)
        let clips = await server.clips, tracks = await server.tracks
        #expect(Set(clips.keys) == Set(f.clips.map(\.id)), "every new take is gone")
        #expect(clips["clip-linked"]?.muted == false && clips["clip-free"]?.muted == false, "the originals are unmuted")
        #expect(tracks["t-musik"]?.volume == 0.9 && tracks["t-musik"]?.muted == false, "the track settings are back")
        #expect(tracks["track-new-3"] == nil, "the plan's new track is gone")
        let again = try await SiblingPlanRun.apply(resolved, editing: server, file: file, again: applied)
        let muted = await server.clips["clip-linked"]?.muted
        #expect(again.created.count == 3 && muted == true)
        #expect(again.created.map(\.clip.id) == applied.created.map(\.clip.id), "the redo's clips have the ids they had")
        #expect(again.createdTracks == applied.createdTracks, "and the plan's new track too")
    }

    @Test func aRedoAfterTheFilesAreGoneSaysSo() async throws {
        let server = FakePlanServer(clips: f.clips, tracks: f.tracks)
        do {
            _ = try await SiblingPlanRun.apply(try plan(), editing: server, file: { _ in nil })
            Issue.record("the plan ran without its files")
        } catch let stopped as SiblingPlanRun.Stopped {
            #expect(stopped.cause is SiblingPlanRun.Failure && stopped.left.isEmpty)
        }
        let clips = await server.clips
        #expect(Set(clips.keys) == Set(f.clips.map(\.id)))
    }
}

/// The round trip's and the linked edit's take mute their original with the flag where the
/// server has it (volume untouched), and give it back by turning the flag off.
@Suite struct TakeMuteFlagTests {
    actor FlagServer: AudioTakeEditing {
        var patches: [(String, AudioPatch)] = []
        func uploadAudio(_ file: URL, projectId: String, sceneId: String?, sourceTrackId: String?) async throws -> AudioTrack {
            AudioTrack(id: "take-1", duration: 1)
        }
        func placeTake(_ id: String, projectId: String, _ placement: TakePlacement) async throws {}
        func updateAudio(_ id: String, projectId: String, _ patch: AudioPatch) async throws { patches.append((id, patch)) }
        func deleteAudio(_ id: String, projectId: String) async throws {}
        func supportsClipMute() async -> Bool { true }
    }

    @Test func theOriginalIsMutedWithTheFlagAndUnmutedOnUndo() async throws {
        let server = FlagServer()
        var original = AudioTrack(id: "orig", duration: 2)
        original.volume = 0.7
        let take = try await SiblingTake(original: original, newTrack: original, previousVolume: 0.7, wav: toneWAV(seconds: 0.1),
                                         fileName: "orig (Jämmer).wav", projectId: "p").apply(server)
        #expect(take.mutedWithFlag)
        try await take.undo(server)
        let patches = await server.patches
        #expect(patches.map(\.0) == ["orig", "orig"])
        #expect(patches.map(\.1) == [AudioPatch(muted: true), AudioPatch(muted: false)], "never a volume")
    }

    @Test func aServerWithoutTheFlagGetsVolumeZeroAsBefore() async throws {
        let server = FakeTimeline()
        var original = AudioTrack(id: "orig", duration: 2)
        original.volume = 0.7
        let take = try await SiblingTake(original: original, newTrack: original, previousVolume: 0.7, wav: toneWAV(seconds: 0.1),
                                         fileName: "orig (Jämmer).wav", projectId: "p").apply(server)
        let volume = await server.volumes["orig"]
        #expect(!take.mutedWithFlag && volume == 0)
    }

    @Test func theMixFollowsTheFlag() throws {
        var clip = AudioTrack(id: "a", duration: 1, trackId: "t")
        let mix = TimelineMix(tracks: [TimelineTrack(id: "t", name: "Dialog", position: 0)])
        #expect(mix.isAudible(clip))
        clip.muted = true
        #expect(!mix.isAudible(clip) && !mix.render.isAudible(clip), "silent in the preview and in what the render does")
        var state = clip.clipState
        #expect(state.muted == true)
        state.muted = false
        let body = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        #expect(body.contains("\"muted\":false"))
        let old = AudioTrack(id: "b", duration: 1)
        let oldBody = String(decoding: try JSONEncoder().encode(old.clipState), as: UTF8.self)
        #expect(!oldBody.contains("muted"), "never sent to a server without the flag")
    }
}

@Suite struct SiblingPlanAPITests {
    @Test func aDryRunAnswers200AndARealPlan202AndAnUpload201() throws {
        let plan = try #require(AgentOperations.named("audio.applySiblingPlan"))
        #expect(AgentAPI.status(of: plan, ["dryRun": true]) == 200)
        #expect(AgentAPI.status(of: plan, ["dryRun": false]) == 202 && AgentAPI.status(of: plan) == 202)
        let upload = try #require(AgentOperations.named("uploads.create"))
        #expect(AgentAPI.status(of: upload) == 201)
        #expect(plan.tier == .advanced && plan.undoable && plan.startsJob && !plan.paid)
        #expect(!plan.changesData(with: ["dryRun": true]), "a dry run says nothing to the user")
        #expect(AgentOperation.saidWhenJobEnds.contains(plan.name))
        for name in AgentUploadOperations.names {
            #expect(AgentOperations.named(name) != nil, "\(name)")
            #expect(!(AgentOperations.named(name)?.changesData ?? true), "\(name) changes nothing in the project")
        }
    }

    /// Every nested object in the plan's schema is closed.
    @Test func theNestedSchemasAreClosed() throws {
        func closed(_ v: JSONValue, _ path: String) {
            guard case .object(let o) = v else { return }
            if o["type"] == "object", o["properties"] != nil { #expect(o["additionalProperties"] == false, "\(path)") }
            for (k, child) in o { closed(child, "\(path).\(k)") }
        }
        closed(try #require(AgentOperations.named("audio.applySiblingPlan")).paramsSchema, "params")
    }
}
