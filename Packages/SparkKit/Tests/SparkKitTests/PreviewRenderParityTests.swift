import AVFoundation
import Foundation
import Testing
@testable import SparkKit

/// The timeline preview plays what the server's render will contain: fade shapes (also
/// fitted fades on a short clip), clip volume × track volume, muted tracks silent, solo in
/// the preview, and offsets and trims. The preview's audio mix is rendered offline through
/// AVFoundation (the same ramps the player gets) and compared, segment by segment, with the
/// render's filter graph: its filter strings against the ones the server's own code wrote
/// (Fixtures/render-mix.json), its gain against the samples.
///
/// With `FLIMMER_PARITY_DIR` set to a folder with `timeline.json` and the tone files, the test
/// also writes `preview-full.wav`, `preview-solo-T3.wav` and the old timer-driven preview
/// (`preview-old-full.wav`) for comparing with an ffmpeg render of the same timeline.
@Suite struct PreviewRenderParityTests {
    static let rate = 48_000.0

    struct Fixture: Decodable {
        struct Shot: Decodable { var id: String; var duration: Double? }
        struct Clip: Decodable {
            var id: String; var file: String; var trackId: String?; var linkedShotId: String?; var clipRelativeOffset: Double?
            var startTime: Double; var endTime: Double; var timelineOffset: Double; var volume: Double; var fadeIn: Double; var fadeOut: Double
        }
        var shots: [Shot]
        var tracks: [TimelineTrack]
        var clips: [Clip]
        /// The server's output for this timeline (render-filters.ts), when present.
        var server: [String: [String]]?
    }

    static func load() throws -> Fixture {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/render-mix", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func tone(_ name: String) -> Double { Double(name.filter(\.isNumber)) ?? 440 }

    /// Writes 6 s tones (the files the fixture names) as 16-bit WAV, like the ffmpeg ones.
    static func writeTones(_ fixture: Fixture, to dir: URL) throws {
        for clip in fixture.clips {
            let url = dir.appendingPathComponent(clip.file)
            if FileManager.default.fileExists(atPath: url.path) { continue }
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                                                  AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                                                  AVLinearPCMIsFloatKey: false],
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            let n = AVAudioFrameCount(6 * rate)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
            buffer.frameLength = n
            let f = tone(clip.file)
            for i in 0..<Int(n) { buffer.floatChannelData![0][i] = Float(0.0625 * sin(2 * .pi * f * Double(i) / rate)) }
            try file.write(from: buffer)
        }
    }

    static func layout(_ f: Fixture) -> (TimelineLayout, [AudioTrack], [String: Double]) {
        let shots = f.shots.enumerated().map { i, s in Shot(id: s.id, sceneId: "A", name: s.id, duration: s.duration, sortOrder: i) }
        let clips = f.clips.map { c -> AudioTrack in
            var t = AudioTrack(id: c.id, url: c.file, duration: 6, startTime: c.startTime, endTime: c.endTime,
                               timelineOffset: c.timelineOffset, linkedShotId: c.linkedShotId,
                               clipRelativeOffset: c.clipRelativeOffset, trackId: c.trackId)
            t.volume = c.volume; t.fadeIn = c.fadeIn; t.fadeOut = c.fadeOut
            return t
        }
        let layout = TimelineLayout(shots: shots, tracks: clips, lanes: f.tracks)
        let starts = Dictionary(uniqueKeysWithValues: layout.shots.map { ($0.shot.id, $0.start) })
        return (layout, clips, starts)
    }

    /// The render's mix of the same timeline from its gain formula and the source samples.
    static func renderMix(_ f: Fixture, clips: [AudioTrack], starts: [String: Double], request: [RenderRequest.Track],
                          duration: Double, files: [String: [Float]]) throws -> [Float] {
        var out = [Float](repeating: 0, count: Int(duration * rate))
        let byId = Dictionary(uniqueKeysWithValues: f.clips.map { ($0.id, $0) })
        for c in RenderMix.clips(clips, tracks: f.tracks, request: request, shotStarts: starts) {
            let clip = try #require(byId[c.id])
            let source = try #require(files[clip.file])
            let delay = Int((c.timelineOffset * 1000).rounded()) * Int(rate) / 1000
            let first = Int((c.startTime * rate).rounded())
            let count = Int(((c.endTime - c.startTime) * rate).rounded())
            for i in 0..<count where delay + i < out.count && first + i < source.count {
                out[delay + i] += source[first + i] * Float(RenderMix.gain(c, at: Double(delay + i) / rate))
            }
        }
        return out
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    /// RMS per `window` seconds.
    static func rms(_ s: [Float], window: Double = 0.05) -> [Double] {
        let n = Int(window * rate)
        return stride(from: 0, to: s.count - n + 1, by: n).map { i in
            (s[i..<i + n].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(n)).squareRoot()
        }
    }

    static func request(_ clips: [AudioTrack], mutedBesides track: String? = nil) -> [RenderRequest.Track] {
        clips.map { clip in
            RenderRequest.Track(id: clip.id, timelineOffset: clip.timelineOffset, volume: clip.volume ?? 1,
                                muted: track.map { clip.trackId != $0 } ?? false)
        }
    }

    // MARK: Tests

    @Test func theEnvelopeIsTheRendersFilterGraph() throws {
        let f = try Self.load()
        let (layout, clips, starts) = Self.layout(f)
        let mix = TimelineMix(tracks: f.tracks)
        let rendered = RenderMix.clips(clips, tracks: f.tracks, request: Self.request(clips), shotStarts: starts)
        // The same filters, string for string, as the server's render-filters.ts wrote them.
        let server = try #require(f.server)
        #expect(Set(rendered.map(\.id)) == Set(server.keys), "the muted track's clip is left out of both")
        for c in rendered { #expect(RenderMix.filters(c) == server[c.id], "filters of \(c.id)") }
        // And the preview's ramps give the render's gain at every millisecond of every clip.
        for entry in layout.audio where mix.isAudible(entry.track) {
            let ramps = mix.ramps(for: entry.track)
            let c = try #require(rendered.first { $0.id == entry.id })
            #expect(abs(entry.start - c.timelineOffset) < 1e-9, "\(entry.id) starts where the render puts it")
            for ms in 0..<Int(entry.duration * 1000) {
                let elapsed = Double(ms) / 1000
                #expect(abs(ramps.level(at: elapsed) - RenderMix.gain(c, at: c.timelineOffset + elapsed)) < 1e-6,
                        "\(entry.id) at \(elapsed) s")
                #expect(abs(ramps.level(at: elapsed) - mix.gain(entry.track, at: elapsed)) < 1e-4, "the waveform's envelope too")
            }
        }
        // The short clip's fades overlap (0.5 + 0.5 on 0.6 s): fitted to 0.3 + 0.3, a triangle.
        let short = try #require(layout.audio.first { $0.id == "b" })
        #expect(mix.ramps(for: short.track).map { ($0.duration * 1000).rounded() } == [300, 300])
        // Muted tracks are silent in the preview too; solo silences the other tracks.
        #expect(!mix.isAudible(try #require(clips.first { $0.id == "c" })))
        let solo = TimelineMix(tracks: f.tracks, soloed: ["T3"])
        #expect(layout.audio.filter { solo.isAudible($0.track) }.map(\.id).sorted() == ["d", "e"])
    }

    @Test func thePreviewRenderedOfflineMatchesTheRenderSegmentBySegment() async throws {
        let f = try Self.load()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-parity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.writeTones(f, to: dir)
        let (layout, clips, starts) = Self.layout(f)
        let files = try Dictionary(uniqueKeysWithValues: Set(f.clips.map(\.file)).map { ($0, try Self.read(dir.appendingPathComponent($0))) })
        let duration = layout.duration
        for (mix, request) in [(TimelineMix(tracks: f.tracks), Self.request(clips)),
                               (TimelineMix(tracks: f.tracks, soloed: ["T3"]), Self.request(clips, mutedBesides: "T3"))] {
            let preview = try await PreviewAudioMix.renderOffline(layout: layout, mix: mix, resolveURL: { dir.appendingPathComponent($0) },
                                                                 duration: duration)
            let render = try Self.renderMix(f, clips: clips, starts: starts, request: request, duration: duration, files: files)
            let a = Self.rms(preview), b = Self.rms(render)
            #expect(a.count == b.count)
            let worst = zip(a, b).map { abs($0 - $1) }.max() ?? 0
            // 16-bit sources: well under a quantisation step of difference per 50 ms.
            print("parity: largest RMS difference per 50 ms \(worst) (solo: \(mix.anySoloed)), loudest segment \(b.max() ?? 0)")
            #expect(worst < 1e-4, "largest RMS difference per 50 ms: \(worst) (solo: \(mix.anySoloed))")
            #expect(b.contains { $0 > 0.01 }, "there is sound to compare")
        }
    }

    /// Writes the preview's mix (and the old timer-driven preview) for the ffmpeg comparison.
    @Test func exportsForTheFFmpegComparison() async throws {
        guard let path = ProcessInfo.processInfo.environment["FLIMMER_PARITY_DIR"] else { return }
        let dir = URL(fileURLWithPath: path)
        var f = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: dir.appendingPathComponent("timeline.json")))
        f.server = nil
        let (layout, _, _) = Self.layout(f)
        let duration = layout.duration
        let files = try Dictionary(uniqueKeysWithValues: Set(f.clips.map(\.file)).map { ($0, try Self.read(dir.appendingPathComponent($0))) })
        for (name, mix) in [("full", TimelineMix(tracks: f.tracks)), ("solo-T3", TimelineMix(tracks: f.tracks, soloed: ["T3"]))] {
            let samples = try await PreviewAudioMix.renderOffline(layout: layout, mix: mix, resolveURL: { dir.appendingPathComponent($0) },
                                                                 duration: duration)
            try Self.write(samples, to: dir.appendingPathComponent("preview-\(name).wav"))
            try Self.write(Self.oldPreview(layout: layout, mix: mix, files: files, fileNames: Dictionary(uniqueKeysWithValues: f.clips.map { ($0.id, $0.file) }),
                                           duration: duration), to: dir.appendingPathComponent("preview-old-\(name).wav"))
        }
    }

    /// The preview before the ramps: one player per clip, its volume set to `TimelineMix.gain`
    /// by a 30 Hz timer (held between ticks), the player paused at the first tick after the
    /// clip's end, started exactly on time (an ideal player: no start latency, no drift).
    static func oldPreview(layout: TimelineLayout, mix: TimelineMix, files: [String: [Float]], fileNames: [String: String],
                           duration: Double) throws -> [Float] {
        var out = [Float](repeating: 0, count: Int(duration * rate))
        let tick = 1.0 / 30
        for entry in layout.audio where mix.isAudible(entry.track) {
            let name = try #require(fileNames[entry.id])
            let source = try #require(files[name])
            let firstTickAfterEnd = (entry.end / tick).rounded(.up) * tick
            let from = Int((entry.start * rate).rounded()), to = min(out.count, Int((firstTickAfterEnd * rate).rounded()))
            guard from < to else { continue }
            for i in from..<to {
                let t = Double(i) / rate
                let lastTick = (t / tick).rounded(.down) * tick
                let volume = mix.gain(entry.track, at: max(0, lastTick - entry.start))
                let j = Int(((entry.track.startTime + t - entry.start) * rate).rounded())
                if j < source.count { out[i] += source[j] * Float(volume) }
            }
        }
        return out
    }

    static func write(_ samples: [Float], to url: URL) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
    }
}
