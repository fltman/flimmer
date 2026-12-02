import AVFoundation
import Foundation
import Testing
@testable import SparkKit

/// Speech made with a cloned voice is marked as such (the series' provider rules): the mark on
/// the clip, its words (Jämmer's: "gjort med en klonad röst" / "made with a cloned voice", and in
/// metadata "Contains speech made with a cloned voice: …"), what a voice-over and a radio play's
/// line are marked with, the comment in the WAV that goes to Jämmer, the undo of a delete that
/// puts the mark back, and the plan's answer. The voice is made up ("Påhittad röst").
@Suite struct ClonedVoiceTests {
    static let mark = ClonedVoiceMark(voiceName: "Påhittad röst", provider: "elevenlabs", model: "eleven_multilingual_v2")
    static let jammerLine = "Contains speech made with a cloned voice: Påhittad röst (elevenlabs, eleven_multilingual_v2). Made by Jammer's Overdub with the voice owner's consent recorded in the project."

    @Test func theMarksWordsAreJammersAndReadBack() {
        #expect(Self.mark.note == "Contains speech made with a cloned voice: Påhittad röst (elevenlabs, eleven_multilingual_v2).")
        #expect(ClonedVoiceMark(voiceName: "Påhittad röst").note == "Contains speech made with a cloned voice: Påhittad röst (elevenlabs).")
        #expect(ClonedVoiceMark(note: Self.jammerLine) == Self.mark, "Jämmer's own line")
        #expect(ClonedVoiceMark(note: Self.mark.note) == Self.mark, "and Flimmer's")
        #expect(ClonedVoiceMark(note: "Contains speech made with a cloned voice: A (elevenlabs, m1); B (elevenlabs, m2).") == ClonedVoiceMark(voiceName: "A", model: "m1"))
        for other in [nil, "", "Recorded in Jämmer", "contains speech made with a cloned voice: A (p).", "Contains speech made with a cloned voice: A."] {
            #expect(ClonedVoiceMark(note: other) == nil, "\(other ?? "nil")")
        }
        let detail = bothLanguages { Self.mark.detailText }
        #expect(detail.sv == "Gjort med en klonad röst: Påhittad röst")
        #expect(detail.en == "Made with a cloned voice: Påhittad röst")
        #expect(Self.mark.json == .object(["voiceName": "Påhittad röst", "provider": "elevenlabs", "model": "eleven_multilingual_v2"]))
    }

    @Test func theClipCarriesTheMarkAndAPatchSetsIt() throws {
        let marked = try JSONDecoder().decode(AudioTrack.self, from: Data(#"""
            {"id":"a","projectId":"p","url":"/u/a.wav","clonedVoice":{"voiceName":"Påhittad röst","provider":"elevenlabs","model":null}}
            """#.utf8))
        #expect(marked.clonedVoice == ClonedVoiceMark(voiceName: "Påhittad röst"))
        let plain = try JSONDecoder().decode(AudioTrack.self, from: Data(#"{"id":"b","projectId":"p","url":"/u/b.wav"}"#.utf8))
        #expect(plain.clonedVoice == nil)
        let odd = try JSONDecoder().decode(AudioTrack.self, from: Data(#"{"id":"c","projectId":"p","url":"/u/c.wav","clonedVoice":true}"#.utf8))
        #expect(odd.clonedVoice == nil, "a value that is not a mark is no mark, and the clip still reads")

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let patch = String(decoding: try encoder.encode(AudioPatch(clonedVoice: Self.mark)), as: UTF8.self)
        #expect(patch == #"{"clonedVoice":{"model":"eleven_multilingual_v2","provider":"elevenlabs","voiceName":"Påhittad röst"}}"#)
        #expect(String(decoding: try encoder.encode(AudioPatch(volume: 0.5)), as: UTF8.self) == #"{"volume":0.5}"#, "nothing about the mark otherwise")
        let info = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"clonedVoice":true}"#.utf8))
        #expect(info.clonedVoice == true)
    }

    @Test func aVoiceOverAndARadioPlaysLineAreMarkedByTheServersWordElseTheVoiceList() throws {
        let voices = [Voice(voiceId: "clone-1", name: "Påhittad röst", category: "cloned"), Voice(voiceId: "stock-1", name: "Berättaren", category: "premade")]
        func voiceover(_ json: String) throws -> Voiceover { try JSONDecoder().decode(Voiceover.self, from: Data(json.utf8)) }
        #expect(try voiceover(#"{"id":"v","url":"/v.mp3","voiceId":"clone-1","voiceName":"Påhittad röst","voiceCloned":true}"#).clonedVoice(voices: [])
                == ClonedVoiceMark(voiceName: "Påhittad röst"))
        #expect(try voiceover(#"{"id":"v","url":"/v.mp3","voiceId":"clone-1","voiceName":"Påhittad röst","voiceCloned":false}"#).clonedVoice(voices: voices) == nil,
                "the server's word wins")
        #expect(try voiceover(#"{"id":"v","url":"/v.mp3","voiceId":"clone-1","voiceName":"Påhittad röst"}"#).clonedVoice(voices: voices)
                == ClonedVoiceMark(voiceName: "Påhittad röst"), "a row from before the field: the voice list")
        #expect(try voiceover(#"{"id":"v","url":"/v.mp3","voiceId":"stock-1","voiceName":"Berättaren"}"#).clonedVoice(voices: voices) == nil)

        var line = RadioPlay.Segment(characterName: "ANNA", line: "Hej.", audioUrl: "/l.mp3")
        line.voiceId = "clone-1"; line.voiceCloned = true; line.voiceName = "Påhittad röst"; line.voiceModel = "eleven_v4"
        #expect(line.clonedVoice(voices: []) == ClonedVoiceMark(voiceName: "Påhittad röst", model: "eleven_v4"))
        var old = RadioPlay.Segment(characterName: "ANNA", line: "Hej.", audioUrl: "/l.mp3")
        old.voiceId = "clone-1"
        #expect(old.clonedVoice(voices: voices) == ClonedVoiceMark(voiceName: "Påhittad röst"), "a line from before the field")
        old.voiceId = "stock-1"
        #expect(old.clonedVoice(voices: voices) == nil)
    }

    /// A short made-up 24-bit mono WAV with `frames` frames (silence; an odd count leaves the data chunk odd).
    static func wav(frames: Int) -> Data {
        func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        let samples = Data(count: frames * 3)
        let fmt = Data("fmt ".utf8) + u32(16) + u16(1) + u16(1) + u32(48_000) + u32(48_000 * 3) + u16(3) + u16(24)
        let body = Data("WAVE".utf8) + fmt + Data("data".utf8) + u32(samples.count) + samples
        return Data("RIFF".utf8) + u32(body.count) + body
    }

    @Test func theWAVThatGoesToJammerSaysSoInItsCommentAndStillPlays() throws {
        for frames in [480, 481] {
            let plain = Self.wav(frames: frames)
            #expect(ClipAudio.comment(of: plain) == nil)
            let marked = ClipAudio.withComment(plain, comment: Self.mark.note)
            #expect(ClipAudio.comment(of: marked) == Self.mark.note, "\(frames) frames")
            #expect(marked.count % 2 == 0, "word-aligned")
            let riff = marked.subdata(in: 4..<8).withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
            #expect(riff == marked.count - 8, "the RIFF size matches")
            #expect(ClipAudio.header(of: marked)?.bitsPerSample == 24)
            let dir = TestTemp.folder("cloned-wav")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("marked.wav")
            try marked.write(to: file)
            let audio = try AVAudioFile(forReading: file)
            #expect(audio.length == AVAudioFramePosition(frames), "the samples are as they were")
        }
        #expect(ClipAudio.withComment(Data("not a wav".utf8), comment: "x") == Data("not a wav".utf8))
    }

    @Test func aWAVWorkingCopyForRedigeraIJammerCarriesTheComment() async throws {
        let dir = TestTemp.folder("cloned-copy")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("3f2a.wav")
        try Self.wav(frames: 4800).write(to: source)
        let base = dir.appendingPathComponent("copies")
        let copy = try await JammerEdit.prepareWorkingCopy(clipId: "c1", from: source, name: "Repliken", comment: Self.mark.note, baseDirectory: base)
        let first = try Data(contentsOf: copy)
        #expect(ClipAudio.comment(of: first) == Self.mark.note)
        // Handed off again: the same bytes, the comment once.
        let again = try await JammerEdit.prepareWorkingCopy(clipId: "c1", from: source, name: "Repliken", comment: Self.mark.note, baseDirectory: base)
        let againBytes = try Data(contentsOf: again)
        #expect(again == copy && againBytes == first)
        let unmarked = try await JammerEdit.prepareWorkingCopy(clipId: "c2", from: source, name: "Musiken", baseDirectory: base)
        let unmarkedBytes = try Data(contentsOf: unmarked)
        #expect(ClipAudio.comment(of: unmarkedBytes) == nil)
    }

    final class RestoreServer: DeletedAudioRestoring, @unchecked Sendable {
        let keepsIds = true
        let inherit: Bool
        let lock = NSLock()
        var marked: [String: ClonedVoiceMark] = [:]
        init(inherit: Bool) { self.inherit = inherit }
        func uploadAudio(_ file: URL, sceneId: String?, sourceTrackId: String?, timelineOffset: Double?, trackId: String?) async throws -> AudioTrack {
            AudioTrack(id: "new", duration: 2)
        }
        func uploadWAV(_ file: URL, name: String, sceneId: String?, sourceTrackId: String?, trackId: String?, timelineOffset: Double?, id: String) async throws -> AudioTrack {
            var t = AudioTrack(id: id, duration: 2)
            t.sourceTrackId = sourceTrackId
            if inherit, sourceTrackId != nil { t.clonedVoice = ClonedVoiceTests.mark }   // the server gives a take its original's
            return t
        }
        func setAudioState(_ id: String, _ state: AudioClipState) async throws {}
        func markClonedVoice(_ id: String, _ mark: ClonedVoiceMark) async throws { lock.withLock { marked[id] = mark } }
    }

    @Test func undoingADeletePutsTheMarkBack() async {
        var clip = AudioTrack(id: "vo", duration: 2)
        clip.clonedVoice = Self.mark
        let deleted = DeletedAudioClip(clip, name: "Påhittad röst – Hej.wav")
        #expect(deleted.clonedVoice == Self.mark)
        let server = RestoreServer(inherit: false)
        let file = URL(fileURLWithPath: "/nowhere/vo.wav")
        let restored = await DeletedAudioRestore.restoreAll([.init(clip: deleted, file: file)], on: server, exists: { _ in false })
        #expect(restored.failure == nil && server.marked == ["vo": Self.mark])
        // A take the server marked already (from its original) is not marked again.
        var take = AudioTrack(id: "take", duration: 2)
        take.sourceTrackId = "orig"; take.clonedVoice = Self.mark
        let inheriting = RestoreServer(inherit: true)
        _ = await DeletedAudioRestore.restoreAll([.init(clip: DeletedAudioClip(take, name: "t.wav"), file: file)], on: inheriting, exists: { $0 == "orig" })
        #expect(inheriting.marked.isEmpty)
        // An unmarked clip stays unmarked.
        let plain = RestoreServer(inherit: false)
        _ = await DeletedAudioRestore.restoreAll([.init(clip: DeletedAudioClip(AudioTrack(id: "m", duration: 2), name: "m.wav"), file: file)], on: plain, exists: { _ in false })
        #expect(plain.marked.isEmpty)
    }

    @Test func thePlanSaysATakeOfAMarkedClipIsMarkedToo() throws {
        var g = PlanFixture()
        g.freeClip.clonedVoice = Self.mark
        let items: [JSONValue] = [.object(["kind": "take", "clipId": "clip-free", "uploadId": "up_c"]),
                                  .object(["kind": "take", "clipId": "clip-linked", "uploadId": "up_b"])]
        let dry = try g.resolve(PlanFixture.params(dryRun: true, items: items)).dryRunJSON
        guard case .array(let would)? = dry["wouldCreate"] else { Issue.record("no wouldCreate"); return }
        #expect(would.first?["clonedVoice"] == Self.mark.json)
        #expect(would.last?["clonedVoice"] == nil, "a take of an unmarked clip has no field")
    }
}
