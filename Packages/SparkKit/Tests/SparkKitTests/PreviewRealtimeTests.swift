import AVFoundation
import CoreVideo
import Foundation
import MediaToolbox
import Testing
@testable import SparkKit

/// What the timeline preview does in real time, measured without anyone listening.
///
/// `PreviewRenderParityTests` checks the preview's envelope as values, offline. This drives the
/// app's own `TimelinePlayback` in real time, with generated media, and reads every player
/// every 5 ms, next to the playhead's clock:
///
/// - **When it sounds.** Each player's timebase says which moment of the file is at the output
///   now (AVFoundation keeps it on the audio device's clock). From that: when each clip's first
///   sound comes on the timeline and how much of its head was skipped, how far the clip is from
///   the playhead while it plays, and how that changes over the run (drift).
/// - **How loud.** The gain in force for the moment of the file at the output (the volume ramp
///   of the item's audio mix, or the player's volume before the mix has loaded), against the
///   envelope the playhead's position calls for: level in dB, and each fade's length on the
///   playhead's clock.
/// - **The picture.** `videoPlayer(for:at:playing:muted:)` is called on every tick, as the
///   preview view does when the playhead moves; the video player's timebase is read the same way.
///
/// The players are `AVPlayer`s, whose output cannot be captured without a recording permission
/// (a process tap or ScreenCaptureKit, both behind a system dialog). A processing tap on the
/// player item can be: with `FLIMMER_PREVIEW_TIMING_TAP=1` every clip gets one and the samples
/// it sees are counted. It sits *before* the volume ramps (also when created "post effects"),
/// so it shows that the right stretch of the file was rendered, once, not the envelope; and it
/// slows the players' start, so the timing is measured without it by default.
///
/// Not measured: the output device's own latency after AVFoundation's clock, the samples after
/// the ramps, and SwiftUI's drawing of the frame.
///
/// It runs in real time (about a minute) and plays a 1 kHz tone at -48 dBFS on the default
/// output, so it is opt-in: `FLIMMER_PREVIEW_TIMING=1 swift test --filter PreviewRealtimeTests`.
/// With `FLIMMER_PREVIEW_TIMING_OUT=<folder>` it also writes `preview-timing.json` and the raw
/// readings there. Its numbers depend on the machine and its load; it is not part of the
/// ordinary suite, and `Tools/preview-timing.sh` runs it.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["FLIMMER_PREVIEW_TIMING"] == "1",
                "real-time measurement: set FLIMMER_PREVIEW_TIMING=1 (takes a minute, plays a very quiet tone)"),
       .serialized)
@MainActor struct PreviewRealtimeTests {
    static let rate = 48_000.0
    /// -48 dBFS: measurable in float samples, practically inaudible.
    static let amplitude = 0.004
    static let toneHz = 1000.0

    // MARK: Tolerances

    /// One frame at 24 fps: a clip's first sound, sound against playhead and picture against
    /// playhead within a frame. (Lip sync is commonly held to about -125…+45 ms, sound late to
    /// early; a frame is well inside that and is the unit the timeline is cut in.)
    static let frame = 1.0 / 24
    /// Readings are 5 ms apart and a fade is a straight line between them.
    static let fadeLengthTolerance = 0.005
    /// 0.5 dB is below what is heard as a change of level.
    static let levelToleranceDB = 0.5
    /// A frame per ten minutes: never noticed before the next cut, seek or pause.
    static let driftTolerancePerMinute = frame / 10

    // MARK: Capture

    /// The samples a tap saw: chunks of channel 0 with their time in the item.
    final class Capture: @unchecked Sendable {
        struct Chunk { var itemTime: Double; var host: Double; var samples: [Float] }
        private let lock = NSLock()
        private var stored: [Chunk] = []
        private var format = AudioStreamBasicDescription()
        func prepared(_ f: AudioStreamBasicDescription) { lock.withLock { format = f } }
        func add(_ c: Chunk) { lock.withLock { stored.append(c) } }
        var chunks: [Chunk] { lock.withLock { stored } }
        var sampleRate: Double { lock.withLock { format.mSampleRate } }
        var isFloat32: Bool {
            lock.withLock { format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32 }
        }
    }

    static func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    static func makeTap(_ capture: Capture) -> PreviewTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(capture).toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in Unmanaged<Capture>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                Unmanaged<Capture>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepared(format.pointee)
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                var range = CMTimeRange()
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) == noErr else { return }
                let capture = Unmanaged<Capture>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let list = UnsafeMutableAudioBufferListPointer(buffers)
                guard let first = list.first, let data = first.mData else { return }
                let count = min(Int(framesOut.pointee), Int(first.mDataByteSize) / MemoryLayout<Float>.size)
                let samples = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count))
                capture.add(.init(itemTime: range.start.seconds, host: PreviewRealtimeTests.hostSeconds(), samples: samples))
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let tap else { return nil }
        return PreviewTap(tap: tap)
    }

    /// One reading of a player next to the playhead.
    struct Reading {
        var host: Double
        /// The playhead (`TimelinePlayback`'s clock).
        var timeline: Double
        /// The item time at the output now, and whether the player's clock runs.
        var item: Double
        var running: Bool
        /// The gain in force for that item time (audio), and whether the audio mix carries it.
        var gain = 0.0
        var ramped = false
    }

    /// The gain the player applies to the moment `time` of its item: the audio mix's ramp
    /// there, or the player's own volume while the mix has not loaded; 0 when muted.
    static func gain(of player: AVPlayer, at time: CMTime) -> Double {
        guard !player.isMuted else { return 0 }
        guard let input = player.currentItem?.audioMix?.inputParameters.first else { return Double(player.volume) }
        var from: Float = 0, to: Float = 0
        var range = CMTimeRange.invalid
        guard input.getVolumeRamp(for: time, startVolume: &from, endVolume: &to, timeRange: &range) else { return Double(player.volume) }
        let length = range.duration.seconds
        guard length.isFinite, length > 0 else { return Double(from) * Double(player.volume) }
        let fraction = min(max((time - range.start).seconds / length, 0), 1)
        return (Double(from) + (Double(to) - Double(from)) * fraction) * Double(player.volume)
    }

    // MARK: Media

    static func writeTone(to url: URL, seconds: Double) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let n = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        buffer.frameLength = n
        for i in 0..<Int(n) { buffer.floatChannelData![0][i] = Float(amplitude * sin(2 * .pi * toneHz * Double(i) / rate)) }
        try file.write(from: buffer)
    }

    /// A silent H.264 film, 24 fps, whose grey level steps with the frame number.
    nonisolated static func writeVideo(to url: URL, seconds: Double) async throws {
        let (width, height, fps) = (320, 180, 24)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        let frames = Int(seconds * Double(fps))
        for frame in 0..<frames {
            guard let buffer = grey(UInt8(40 + frame % 160), width: width, height: height) else { throw CocoaError(.fileWriteUnknown) }
            try await receiver.append(CVReadOnlyPixelBuffer(unsafeBuffer: buffer), with: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
        }
        receiver.finish()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps)))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    nonisolated private static func grey(_ level: UInt8, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(level), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    // MARK: The timeline

    struct Film { var url: URL; var start: Double; var end: Double }

    static func clip(_ id: String, at offset: Double, from start: Double, length: Double, volume: Double = 1,
                     fadeIn: Double = 0, fadeOut: Double = 0, track: String = "T1") -> AudioTrack {
        var t = AudioTrack(id: id, url: "tone.wav", duration: 45, startTime: start, endTime: start + length,
                           timelineOffset: offset, trackId: track)
        t.volume = volume; t.fadeIn = fadeIn; t.fadeOut = fadeOut
        return t
    }

    /// A long clip for drift, clips with fades (one whose fades are fitted into it), and eight
    /// short ones for onsets, on two tracks (the second at 80 %).
    static let clips: [AudioTrack] = [
        clip("long", at: 0.5, from: 0, length: 38),
        clip("fades", at: 2, from: 3, length: 6, volume: 0.5, fadeIn: 1.5, fadeOut: 2, track: "T2"),
        clip("fitted", at: 10, from: 1, length: 1, fadeIn: 0.8, fadeOut: 0.8, track: "T2"),
    ] + (0..<8).map { i in
        clip("onset\(i + 1)", at: 4 + 4.25 * Double(i), from: Double(i), length: 1.5, fadeOut: 0.25)
    }

    static let lanes = [
        TimelineTrack(id: "T1", projectId: "p", name: "Ljud 1", position: 0),
        TimelineTrack(id: "T2", projectId: "p", name: "Ljud 2", position: 1, volume: 0.8),
    ]

    // MARK: A run

    /// What one `play(from:)` produced.
    struct Run {
        var name: String
        var from: Double
        /// Host time when `play` was called.
        var asked = 0.0
        var captures: [String: Capture] = [:]
        var audio: [String: [Reading]] = [:]
        var video: [String: [Reading]] = [:]
        /// The playhead against the host clock: (host, playhead).
        var clock: [(host: Double, timeline: Double)] = []
    }

    static let withTaps = ProcessInfo.processInfo.environment["FLIMMER_PREVIEW_TIMING_TAP"] == "1"

    /// Plays from `start` for `seconds`, as the timeline screen does (the video player asked
    /// for when playback starts and on every tick), reading every player every 5 ms. With
    /// `cues` the run knows its films, as the screen's runs do; `filmsMuted` is the
    /// timeline's switch for the sound in the films.
    static func run(_ name: String, playback: TimelinePlayback, layout: TimelineLayout, mix: TimelineMix, files: URL,
                    films: [Film], cues: [FilmCue]? = nil, filmsMuted: Bool = true, from start: Double, seconds: Double) async throws -> Run {
        final class Box { var run: Run; init(_ r: Run) { run = r } }
        let box = Box(Run(name: name, from: start))
        playback.tapFactory = !withTaps ? nil : { entry in
            let capture = Capture()
            box.run.captures[entry.track.id] = capture
            return makeTap(capture)
        }
        let film: (Double) -> Film? = { t in films.first { t >= $0.start && t < $0.end } }
        box.run.asked = hostSeconds()
        playback.play(from: start, layout: layout, mix: mix, films: cues, resolveURL: { files.appendingPathComponent($0) }) { t in
            // The preview view's body, on every move of the playhead.
            if let f = film(t) { _ = playback.videoPlayer(for: f.url, at: t - f.start, playing: true, muted: filmsMuted) }
        }
        // The view is drawn again when playback starts (`isPlaying` changed), before the first tick.
        if let f = film(start) { _ = playback.videoPlayer(for: f.url, at: start - f.start, playing: true, muted: filmsMuted) }
        let sampler = DispatchSource.makeTimerSource(queue: .main)
        sampler.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        sampler.setEventHandler {
            MainActor.assumeIsolated {
                // The playhead and a player's clock, read within 0.2 ms of each other; a reading
                // the thread was interrupted in is dropped (it would look like a jump).
                @MainActor func read(_ timebase: CMTimebase) -> (host: Double, timeline: Double, time: CMTime, running: Bool)? {
                    let before = hostSeconds()
                    let timeline = playback.clock
                    let time = CMTimebaseGetTime(timebase)
                    let running = CMTimebaseGetRate(timebase) != 0
                    let after = hostSeconds()
                    return after - before <= 0.0002 ? ((before + after) / 2, timeline, time, running) : nil
                }
                let timeline = playback.clock
                box.run.clock.append((hostSeconds(), timeline))
                for (entry, player, ramped) in playback.probes {
                    guard let timebase = player.currentItem?.timebase, let r = read(timebase) else { continue }
                    box.run.audio[entry.track.id, default: []].append(Reading(
                        host: r.host, timeline: r.timeline, item: r.time.seconds, running: r.running,
                        gain: gain(of: player, at: r.time), ramped: ramped))
                }
                if let f = film(timeline), let player = playback.videoProbe, let timebase = player.currentItem?.timebase,
                   (player.currentItem?.asset as? AVURLAsset)?.url == f.url, let r = read(timebase) {
                    box.run.video[f.url.lastPathComponent, default: []].append(Reading(
                        host: r.host, timeline: r.timeline, item: r.time.seconds, running: r.running))
                }
            }
        }
        sampler.resume()
        try await Task.sleep(for: .seconds(seconds))
        sampler.cancel()
        return box.run
    }

    // MARK: Analysis

    struct Stats: Encodable {
        var count = 0, mean = 0.0, worst = 0.0
        init(_ values: [Double]) {
            count = values.count
            guard !values.isEmpty else { return }
            mean = values.reduce(0, +) / Double(values.count)
            worst = values.max { abs($0) < abs($1) } ?? 0
        }
    }

    /// Least-squares slope of y over x.
    static func slope(_ points: [(x: Double, y: Double)]) -> Double {
        guard points.count > 2 else { return 0 }
        let n = Double(points.count)
        let mx = points.reduce(0) { $0 + $1.x } / n, my = points.reduce(0) { $0 + $1.y } / n
        let sxx = points.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) }
        return sxx > 0 ? points.reduce(0) { $0 + ($1.x - mx) * ($1.y - my) } / sxx : 0
    }

    struct ClipResult: Encodable {
        var run: String
        var clip: String
        /// The clip's first sound against its place on the timeline (+ = late), in ms, and how
        /// much of the clip's head was never played.
        var onsetMs: Double?
        var headLostMs: Double?
        /// Clip against playhead while it plays (+ = the sound is ahead), ms.
        var offsetMeanMs: Double?
        var offsetWorstMs: Double?
        var driftMsPerMinute: Double?
        /// Times the clip jumped against the playhead (a correction, or a stall).
        var jumps: Int?
        /// The gain in force against the envelope at the playhead, where the envelope is above a
        /// quarter of the clip's level (-12 dB; further down a fade a millisecond is decibels), in
        /// dB; and the largest difference anywhere, in % of the level.
        var levelMeanDB: Double?
        var levelWorstDB: Double?
        var levelWorstPercent: Double?
        /// Each fade's length on the playhead's clock against the clip's, ms.
        var fadeInErrorMs: Double?
        var fadeOutErrorMs: Double?
        /// When the audio mix with the ramps was in place, against the clip's first sound (- = before;
        /// readings start with the run, so a mix in place from the start reads as minus the onset).
        var envelopeReadyMs: Double?
        /// With taps: tone rendered for the clip, against the length that should play, ms; and
        /// its level against the file's (0 dB: the tap is before the ramps).
        var renderedErrorMs: Double?
        var tapLevelDB: Double?
    }

    static func analyse(_ run: Run, entry: TimelineLayout.AudioEntry, mix: TimelineMix) -> ClipResult {
        let track = entry.track
        var result = ClipResult(run: run.name, clip: track.id)
        let all = run.audio[track.id] ?? []
        // The clip's part in this run: from its place (or the run's start) to its end.
        let scheduled = max(entry.start, run.from)
        let first = track.startTime + (scheduled - entry.start)
        let offset: (Reading) -> Double = { ($0.item - track.startTime) - ($0.timeline - entry.start) }
        // While the playhead is on the clip (the clock holds at the run's start until it starts).
        let playing = all.filter { $0.running && $0.timeline > scheduled && $0.timeline < entry.end - 0.02 }

        // The first sound.
        if let started = all.first(where: \.running) {
            if started.timeline <= scheduled {
                // Its clock ran before its moment: the first sample comes where the offset puts it.
                // (Nothing to say about a clip the run ended before.)
                if let onset = playing.first {
                    result.onsetMs = -offset(onset) * 1000
                    result.headLostMs = 0
                }
            } else if started.item >= first - 0.0005 {
                // It started after its moment, from `started.item`: what lies before was not played.
                result.onsetMs = (started.timeline - scheduled) * 1000
                result.headLostMs = (started.item - first) * 1000
            } else {
                result.onsetMs = (started.timeline + (first - started.item) - scheduled) * 1000
                result.headLostMs = 0
            }
        }
        if !playing.isEmpty {
            let offsets = playing.map { (x: $0.host, y: offset($0)) }
            let stats = Stats(offsets.map { $0.y * 1000 })
            result.offsetMeanMs = stats.mean
            result.offsetWorstMs = stats.worst
            if let a = offsets.first, let b = offsets.last, b.x - a.x > 20 { result.driftMsPerMinute = slope(offsets) * 1000 * 60 }
            result.jumps = zip(offsets, offsets.dropFirst()).filter { abs($1.y - $0.y) > 0.01 }.count
        }

        // The level: what is in force against what the playhead's position calls for.
        let ramps = mix.ramps(for: track)
        let level = mix.renderVolume(track)
        // (While the clip's clock runs; a clip that is not sounding yet is the onset's business.)
        let heard = all.filter { $0.running && $0.timeline > scheduled && $0.timeline < entry.end - 0.005 }
        if level > 0, !heard.isEmpty {
            let pairs = heard.map { (actual: $0.gain, expected: ramps.level(at: $0.timeline - entry.start)) }
            let loud = pairs.filter { $0.expected >= 0.25 * level }
            let db = Stats(loud.map { 20 * log10(max($0.actual, 1e-6) / $0.expected) })
            result.levelMeanDB = db.mean
            result.levelWorstDB = db.worst
            result.levelWorstPercent = pairs.map { abs($0.actual - $0.expected) / level * 100 }.max()
        }
        // A fade's length: between the gain's crossings of 10 % and 90 % of the level, on the playhead's clock.
        func crossing(_ readings: [Reading], _ fraction: Double) -> Double? {
            for (a, b) in zip(readings, readings.dropFirst())
            where (a.gain - fraction * level) * (b.gain - fraction * level) <= 0 && a.gain != b.gain {
                return a.timeline + (b.timeline - a.timeline) * (fraction * level - a.gain) / (b.gain - a.gain)
            }
            return nil
        }
        let (fadeIn, fadeOut) = track.effectiveFades
        let audible = all.filter { $0.running && $0.timeline > entry.start - 0.05 && $0.timeline < entry.end + 0.05 }
        if fadeIn > 0, run.from <= entry.start {
            let part = audible.filter { $0.timeline < entry.start + fadeIn + 0.05 }
            if let lo = crossing(part, 0.1), let hi = crossing(part, 0.9) { result.fadeInErrorMs = ((hi - lo) / 0.8 - fadeIn) * 1000 }
        }
        if fadeOut > 0, run.from <= entry.end - fadeOut {
            let part = audible.filter { $0.timeline > entry.end - fadeOut - 0.05 }
            if let hi = crossing(part, 0.9), let lo = crossing(part, 0.1) { result.fadeOutErrorMs = ((lo - hi) / 0.8 - fadeOut) * 1000 }
        }
        if let ready = all.first(where: \.ramped), let onset = result.onsetMs {
            result.envelopeReadyMs = (ready.timeline - scheduled) * 1000 - onset
        }

        // With taps: how much tone was rendered for the clip, and at what level.
        if let capture = run.captures[track.id] {
            let rate = capture.sampleRate
            let samples = capture.chunks.flatMap(\.samples)
            let period = max(1, Int((rate / toneHz).rounded()))
            var tone = 0
            var peaks: [Double] = []
            for i in stride(from: 0, to: samples.count - period + 1, by: period) {
                let peak = samples[i..<i + period].reduce(Float(0)) { max($0, abs($1)) }
                if peak > Float(amplitude) * 0.01 { tone += period; peaks.append(Double(peak)) }
            }
            // (For a clip that played to its end within the run.)
            if rate > 0, let last = all.last, last.timeline > entry.end + 0.2 {
                result.renderedErrorMs = (Double(tone) / rate - (entry.end - scheduled)) * 1000
            }
            if !peaks.isEmpty { result.tapLevelDB = 20 * log10(peaks.sorted()[peaks.count / 2] / amplitude) }
        }
        return result
    }

    struct VideoResult: Encodable {
        var run: String
        var film: String
        /// How long the picture stood still after its moment (a film that had to load or jump), ms.
        var frozenMs: Double?
        /// Picture against playhead while it runs (+ = the picture is ahead), ms.
        var offsetMeanMs: Double?
        var offsetWorstMs: Double?
        var driftMsPerMinute: Double?
        var jumps: Int?
    }

    static func analyse(_ run: Run, film: Film) -> VideoResult {
        var result = VideoResult(run: run.name, film: film.url.lastPathComponent)
        let scheduled = max(film.start, run.from)
        let all = (run.video[film.url.lastPathComponent] ?? []).filter { $0.timeline < film.end - 0.05 }
        // The frame the film stood on before its clock ran, and when the clock passed it.
        let parked = all.last(where: { !$0.running && $0.timeline <= scheduled + 1 })?.item
        let moving = all.filter { r in r.running && r.timeline > scheduled && r.item >= (parked ?? -.infinity) - 0.001 }
        guard let first = moving.first else { return result }
        result.frozenMs = (first.timeline - scheduled) * 1000
        let offsets = moving.map { (x: $0.host, y: $0.item - ($0.timeline - film.start)) }
        let stats = Stats(offsets.map { $0.y * 1000 })
        result.offsetMeanMs = stats.mean
        result.offsetWorstMs = stats.worst
        if let a = offsets.first, let b = offsets.last, b.x - a.x > 15 { result.driftMsPerMinute = slope(offsets) * 1000 * 60 }
        result.jumps = zip(offsets, offsets.dropFirst()).filter { abs($1.y - $0.y) > 0.01 }.count
        return result
    }

    struct RunResult: Encodable {
        var run: String
        /// From the call to `play` until the playhead moves, ms.
        var startDelayMs: Double
    }

    struct Report: Encodable {
        var date: String
        var system: String
        var loadAverage: Double
        var taps: Bool
        var runs: [RunResult]
        var clips: [ClipResult]
        var video: [VideoResult]
        /// The playhead's clock against the host clock over the long run, ms per minute.
        var playheadDriftMsPerMinute: Double
    }

    static func format(_ v: Double?, _ digits: Int = 1) -> String {
        v.map { String(format: "%+.\(digits)f", $0) } ?? "–"
    }

    // MARK: The measurement

    static let folderPrefix = "flimmer-preview-timing-"

    /// Removes this test's own folders from earlier runs that never finished: only folders
    /// with its prefix followed by a UUID, directly in the temporary directory, not a link,
    /// and last changed more than `olderThan` seconds ago.
    static func removeLeftoverFolders(in directory: URL = FileManager.default.temporaryDirectory,
                                      olderThan age: TimeInterval = 3600, now: Date = Date()) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix(folderPrefix) && UUID(uuidString: String(name.dropFirst(folderPrefix.count))) != nil {
            let url = directory.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let changed = values.contentModificationDate, now.timeIntervalSince(changed) > age else { continue }
            try? files.removeItem(at: url)
        }
    }

    @Test func leftoverFoldersOfInterruptedRunsAreRemovedAndNothingElse() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("flimmer-leftover-test-\(UUID().uuidString)")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let old = root.appendingPathComponent("\(Self.folderPrefix)\(UUID().uuidString)")
        let fresh = root.appendingPathComponent("\(Self.folderPrefix)\(UUID().uuidString)")
        let other = root.appendingPathComponent("\(Self.folderPrefix)not-a-uuid")
        let foreign = root.appendingPathComponent("somebody-elses-folder")
        for folder in [old, fresh, other, foreign] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("tone.wav"))
        }
        let twoHoursAgo = Date().addingTimeInterval(-7200)
        for folder in [old, other, foreign] { try files.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: folder.path) }
        Self.removeLeftoverFolders(in: root)
        #expect(!files.fileExists(atPath: old.path), "an old folder of this test is removed")
        #expect(files.fileExists(atPath: fresh.path), "a run going on now is left alone")
        #expect(files.fileExists(atPath: other.path) && files.fileExists(atPath: foreign.path), "nothing else is touched")
    }

    @Test func thePreviewInRealTime() async throws {
        // A run that is killed never reaches its `defer`, and its folder (a 45-second tone and
        // two films) stayed in the temporary directory: two such folders were found days later,
        // and their files had been opened by another app. So each run first removes what an
        // earlier, interrupted run left behind (older than an hour: not a run going on now).
        Self.removeLeftoverFolders()
        let files = FileManager.default.temporaryDirectory.appendingPathComponent("\(Self.folderPrefix)\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: files) }
        try Self.writeTone(to: files.appendingPathComponent("tone.wav"), seconds: 45)
        let films = [Film(url: files.appendingPathComponent("film-a.mov"), start: 0, end: 20),
                     Film(url: files.appendingPathComponent("film-b.mov"), start: 20, end: 40)]
        for film in films { try await Self.writeVideo(to: film.url, seconds: 24) }

        let layout = TimelineLayout(shots: [], tracks: Self.clips, lanes: Self.lanes)
        let mix = TimelineMix(tracks: Self.lanes)
        let playback = TimelinePlayback()
        defer { playback.stop() }

        // The timeline is open and paused at 0: the preview shows the first film's first frame.
        _ = playback.videoPlayer(for: films[0].url, at: 0, playing: false, muted: true)
        try await Task.sleep(for: .milliseconds(800))

        var runs: [Run] = []
        // 1. From the start, to the end of the long clip.
        runs.append(try await Self.run("play from 0", playback: playback, layout: layout, mix: mix, files: files, films: films, from: 0, seconds: 39.5))
        // 2. A click in the ruler while playing (TimelineScreen.seek): playback restarts there,
        //    in the middle of the long clip and of the first film.
        runs.append(try await Self.run("seek to 11.3 while playing", playback: playback, layout: layout, mix: mix, files: files, films: films, from: 11.3, seconds: 7))
        // 3. Pause, a second's rest, play again from where the playhead stopped.
        let paused = playback.clock
        playback.stop()
        _ = films.first { paused >= $0.start && paused < $0.end }.map { playback.videoPlayer(for: $0.url, at: paused - $0.start, playing: false, muted: true) }
        try await Task.sleep(for: .seconds(1))
        runs.append(try await Self.run("pause and resume at \(String(format: "%.1f", paused))", playback: playback, layout: layout, mix: mix, files: files, films: films, from: paused, seconds: 7))
        playback.stop()

        // MARK: Results
        var clips: [ClipResult] = []
        var video: [VideoResult] = []
        var starts: [RunResult] = []
        for run in runs {
            for entry in layout.audio where run.audio[entry.track.id] != nil && entry.end > run.from + 0.1 {
                let r = Self.analyse(run, entry: entry, mix: mix)
                if r.onsetMs != nil { clips.append(r) }
            }
            for film in films where run.video[film.url.lastPathComponent] != nil { video.append(Self.analyse(run, film: film)) }
            let moved = run.clock.first { $0.timeline > run.from }
            starts.append(RunResult(run: run.name, startDelayMs: ((moved?.host ?? run.asked) - run.asked) * 1000))
        }
        let long = runs[0].clock.filter { $0.timeline > runs[0].from }
        let clockDrift = Self.slope(long.map { (x: $0.host, y: $0.timeline - $0.host) }) * 1000 * 60
        var load = [0.0, 0, 0]
        getloadavg(&load, 3)
        let report = Report(date: ISO8601DateFormatter().string(from: .now), system: ProcessInfo.processInfo.operatingSystemVersionString,
                            loadAverage: load[0], taps: Self.withTaps, runs: starts, clips: clips, video: video,
                            playheadDriftMsPerMinute: clockDrift)

        print("PREVIEW-TIMING run | clip | onset ms | head lost ms | offset mean/worst ms | drift ms/min | jumps | level dB mean/worst | level worst % | fade in/out error ms | envelope ready ms | rendered error ms | tap level dB")
        for c in clips {
            print("PREVIEW-TIMING \(c.run) | \(c.clip) | \(Self.format(c.onsetMs)) | \(Self.format(c.headLostMs)) | \(Self.format(c.offsetMeanMs, 2))/\(Self.format(c.offsetWorstMs, 2)) | \(Self.format(c.driftMsPerMinute, 2)) | \(c.jumps ?? 0) | \(Self.format(c.levelMeanDB, 3))/\(Self.format(c.levelWorstDB, 3)) | \(Self.format(c.levelWorstPercent, 2)) | \(Self.format(c.fadeInErrorMs, 2))/\(Self.format(c.fadeOutErrorMs, 2)) | \(Self.format(c.envelopeReadyMs)) | \(Self.format(c.renderedErrorMs)) | \(Self.format(c.tapLevelDB, 2))")
        }
        for v in video {
            print("PREVIEW-TIMING-VIDEO \(v.run) | \(v.film) | stood still \(Self.format(v.frozenMs)) ms | offset mean/worst \(Self.format(v.offsetMeanMs, 2))/\(Self.format(v.offsetWorstMs, 2)) ms | drift \(Self.format(v.driftMsPerMinute, 2)) ms/min | jumps \(v.jumps ?? 0)")
        }
        for r in starts { print("PREVIEW-TIMING-START \(r.run): playhead moves \(Self.format(r.startDelayMs)) ms after play") }
        print("PREVIEW-TIMING-CLOCK playhead against host clock: \(Self.format(clockDrift, 3)) ms/min; load average \(String(format: "%.1f", load[0])); taps \(Self.withTaps)")
        if let out = ProcessInfo.processInfo.environment["FLIMMER_PREVIEW_TIMING_OUT"] {
            // The raw material: every reading (and tap chunk), per run.
            for (i, run) in runs.enumerated() {
                var readings = "player,host,timeline,item,running,gain,ramped\n"
                for (id, list) in run.audio.merging(run.video, uniquingKeysWith: { a, _ in a }).sorted(by: { $0.key < $1.key }) {
                    for r in list { readings += "\(id),\(r.host),\(r.timeline),\(r.item),\(r.running ? 1 : 0),\(r.gain),\(r.ramped ? 1 : 0)\n" }
                }
                try readings.write(toFile: "\(out)/run\(i + 1)-readings.csv", atomically: true, encoding: .utf8)
                guard Self.withTaps else { continue }
                var chunks = "clip,itemTime,host,frames,peak\n"
                for (id, capture) in run.captures.sorted(by: { $0.key < $1.key }) {
                    for c in capture.chunks {
                        chunks += "\(id),\(c.itemTime),\(c.host),\(c.samples.count),\(c.samples.map(abs).max() ?? 0)\n"
                    }
                }
                try chunks.write(toFile: "\(out)/run\(i + 1)-chunks.csv", atomically: true, encoding: .utf8)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: URL(fileURLWithPath: out).appendingPathComponent("preview-timing.json"))
        }

        // MARK: Tolerances
        #expect(clips.filter { $0.run == runs[0].name }.count == Self.clips.count, "every clip of the first run was read")
        let frameMs = Self.frame * 1000
        for c in clips {
            let what = "\(c.run), \(c.clip)"
            if let onset = c.onsetMs { #expect(abs(onset) <= frameMs, "\(what): first sound \(onset) ms from its place") }
            if let lost = c.headLostMs { #expect(abs(lost) <= frameMs, "\(what): \(lost) ms of the head not played") }
            if let worst = c.offsetWorstMs { #expect(abs(worst) <= frameMs, "\(what): \(worst) ms from the playhead") }
            if let drift = c.driftMsPerMinute { #expect(abs(drift) <= Self.driftTolerancePerMinute * 1000, "\(what): drifts \(drift) ms/min") }
            #expect((c.jumps ?? 0) == 0, "\(what): jumped \(c.jumps ?? 0) times")
            if let level = c.levelWorstDB { #expect(abs(level) <= Self.levelToleranceDB, "\(what): level off by \(level) dB") }
            for fade in [c.fadeInErrorMs, c.fadeOutErrorMs].compactMap({ $0 }) {
                #expect(abs(fade) <= Self.fadeLengthTolerance * 1000, "\(what): a fade is \(fade) ms off")
            }
            if let ready = c.envelopeReadyMs { #expect(ready <= 5, "\(what): the envelope was in place \(ready) ms after the first sound") }
            if let rendered = c.renderedErrorMs { #expect(abs(rendered) <= frameMs, "\(what): \(rendered) ms more tone rendered than the clip is long") }
        }
        for v in video {
            let what = "\(v.run), \(v.film)"
            if let worst = v.offsetWorstMs { #expect(abs(worst) <= frameMs, "\(what): picture \(worst) ms from the playhead") }
            if let drift = v.driftMsPerMinute { #expect(abs(drift) <= Self.driftTolerancePerMinute * 1000, "\(what): drifts \(drift) ms/min") }
            #expect((v.jumps ?? 0) == 0, "\(what): jumped \(v.jumps ?? 0) times")
        }
        #expect(video.count >= 4, "the picture was read in every run")
        #expect(abs(clockDrift) <= Self.driftTolerancePerMinute * 1000)
    }
}

/// The arithmetic of a scheduled start (no clock, no players): a clip or a film that is late
/// starts further in by exactly as much as it is late, so it is in step from its first sample.
@Suite @MainActor struct PlaybackScheduleTests {
    @Test func aClipThatIsDueLaterStartsOnItsFirstSampleAtItsMoment() {
        let start = TimelinePlayback.startPoint(first: 3, due: 1_000.5, earliest: 1_000.03)
        #expect(start.item == 3 && start.host == 1_000.5)
        // Exactly at the earliest moment still counts as on time.
        #expect(TimelinePlayback.startPoint(first: 3, due: 1_000.03, earliest: 1_000.03) == (3, 1_000.03))
    }

    @Test func aLateClipJoinsInStep() {
        for late in [0.001, 0.02, 0.25, 4.0] {
            let due = 1_000.0, earliest = due + late
            let start = TimelinePlayback.startPoint(first: 3, due: due, earliest: earliest)
            #expect(start.host == earliest)
            // File time minus host time is what it would have been on time.
            #expect(abs((start.item - start.host) - (3 - due)) < 1e-9)
            #expect(abs(start.item - (3 + late)) < 1e-9, "the head that is skipped is the lateness, no more")
        }
    }

    /// A start from pause in the middle of a clip (the case of `PreviewRealtimeTests.Starts`,
    /// without time): the clip under the playhead begins at the sample under the playhead,
    /// and a clip that is ready when the clock starts is told to play on the very host time
    /// the clock starts at, with nothing of it skipped.
    @Test func aClipUnderThePlayheadStartsWithTheClockOnTheSampleUnderThePlayhead() {
        // A clip at 6–14 s of the timeline that plays its file from 1.5 s; the run starts at 10 s.
        var track = AudioTrack(id: "c", url: "tone.wav", duration: 30, startTime: 1.5, endTime: 9.5, timelineOffset: 6, trackId: "T1")
        track.volume = 1
        let layout = TimelineLayout(shots: [], tracks: [track], lanes: [TimelineTrack(id: "T1", projectId: "p", name: "Ljud", position: 0)])
        let entry = layout.audio[0]
        let inside = TimelinePlayback.clipStart(of: entry, runFrom: 10)
        #expect(inside.first == 5.5 && inside.delay == 0, "4 s into the clip: 4 s further into the file, due at once")
        // The clock starts a lead from now; a clip that is ready is scheduled in the same breath.
        let now = 5_000.0, clockStarts = now + TimelinePlayback.startLead
        let start = TimelinePlayback.startPoint(first: inside.first, due: clockStarts + inside.delay, earliest: now + TimelinePlayback.startLead)
        #expect(start.host == clockStarts && start.item == inside.first, "on the clock's own host time, from the sample under the playhead")
        // Ready only 80 ms after the clock started: it joins in step, and those 80 ms (and the lead) are not played.
        let late = TimelinePlayback.startPoint(first: inside.first, due: clockStarts + inside.delay, earliest: clockStarts + 0.08 + TimelinePlayback.startLead)
        #expect(abs((late.item - late.host) - (inside.first - clockStarts)) < 1e-9, "in step")
        #expect(abs(late.item - inside.first - (0.08 + TimelinePlayback.startLead)) < 1e-9, "its first sound is that much late: why the clock waits for the clip")
        // The run's start on the clip's first moment, and before it.
        #expect(TimelinePlayback.clipStart(of: entry, runFrom: 6) == (1.5, 0))
        let before = TimelinePlayback.clipStart(of: entry, runFrom: 5.9)
        #expect(before.first == 1.5 && abs(before.delay - 0.1) < 1e-9)
        #expect(before.delay <= TimelinePlayback.startWindow, "0.1 s ahead counts as under the playhead: the clock waits for it")
        #expect(TimelinePlayback.clipStart(of: entry, runFrom: 5.5).delay > TimelinePlayback.startWindow, "0.5 s ahead does not")
    }

    /// When the clock starts (no clock here: the times are handed in). The case behind it: a
    /// Bluetooth output that takes 0.2 s or more to wake, and a clip under the playhead that
    /// is ready some 50–95 ms after it has.
    @Test func theClockWaitsForTheClipsUnderThePlayheadUntilTheOutputHasBeenAwakeAQuarterOfASecond() {
        // Ready: at once, whatever the output does.
        #expect(TimelinePlayback.clockMayStart(ready: true, waited: 0, outputAwakeFor: nil))
        #expect(TimelinePlayback.clockMayStart(ready: true, waited: 0.004, outputAwakeFor: 0.001))
        // Not ready, the output still waking: a quarter of a second from Play is not the end of the wait.
        for waited in [0.0, 0.1, 0.25, 0.254, 0.5, 1.0, 1.99] {
            #expect(!TimelinePlayback.clockMayStart(ready: false, waited: waited, outputAwakeFor: nil), "gave up \(waited) s after Play with the output still waking")
        }
        // The measured starts that went wrong: the output awake 206–255 ms after Play, the clip ready 50–95 ms later.
        for woke in [0.206, 0.231, 0.255] {
            for ready in [0.05, 0.095] {
                let justBefore = woke + ready - 0.004
                #expect(!TimelinePlayback.clockMayStart(ready: false, waited: justBefore, outputAwakeFor: justBefore - woke),
                        "the clock would start \(Int(justBefore * 1000)) ms after Play, before the clip is ready")
            }
        }
        // Still not ready a quarter of a second after the output woke: the clock starts, and the clip joins in step.
        #expect(!TimelinePlayback.clockMayStart(ready: false, waited: 0.43, outputAwakeFor: 0.249))
        #expect(TimelinePlayback.clockMayStart(ready: false, waited: 0.431, outputAwakeFor: 0.25))
        // An output that was awake from the start (or there is none to wake): a quarter of a second from Play, as before.
        #expect(!TimelinePlayback.clockMayStart(ready: false, waited: 0.2, outputAwakeFor: 0.2))
        #expect(TimelinePlayback.clockMayStart(ready: false, waited: 0.25, outputAwakeFor: 0.25))
        #expect(!TimelinePlayback.clockMayStart(ready: false, waited: 0.1, outputAwakeFor: 5), "awake since before Play: still counted from Play")
        // An output that never wakes: two seconds, no more.
        #expect(TimelinePlayback.clockMayStart(ready: false, waited: TimelinePlayback.wakeTimeout, outputAwakeFor: nil))
    }

    @Test func aFilmIsDueWhenThePlayheadReachesTheFrameItStandsOn() {
        // Standing 0.1 s ahead of where it should be: due in 0.1 s. Standing where it should be: now.
        #expect(abs(TimelinePlayback.videoDue(standingAt: 5.1, target: 5.0, host: 200) - 200.1) < 1e-9)
        #expect(TimelinePlayback.videoDue(standingAt: 5, target: 5, host: 200) == 200)
        // Behind the playhead: its moment has passed.
        #expect(abs(TimelinePlayback.videoDue(standingAt: 4.5, target: 5, host: 200) - 199.5) < 1e-9)
    }

    @Test func aFilmStartsWhereItStandsOnlyWhenItsMomentIsNear() {
        #expect(TimelinePlayback.canStartVideo(due: 200.1, host: 200))
        #expect(TimelinePlayback.canStartVideo(due: 200, host: 200))
        #expect(TimelinePlayback.canStartVideo(due: 200 - TimelinePlayback.videoLateStart, host: 200), "a little late: it catches up")
        #expect(!TimelinePlayback.canStartVideo(due: 199.4, host: 200), "more than half a second behind: it is parked ahead instead")
        #expect(!TimelinePlayback.canStartVideo(due: 201, host: 200), "a second ahead: the playhead was moved back")
    }

    /// Paused, the preview seeks the film to where the playhead is in it. Stepping frames puts
    /// the playhead on a frame's start; the film must then stand on that frame's start too, not
    /// a hair before it (which is the frame before).
    @Test func aPausedFilmStandsOnTheFrameTheTimecodeShows() {
        for rate in [FrameRate(num: 24000, den: 1001), .fps24, FrameRate(num: 25), FrameRate(num: 30000, den: 1001),
                     FrameRate(num: 30), FrameRate(num: 50), FrameRate(num: 60000, den: 1001), FrameRate(num: 60)] {
            var wrong = 0, cutOff = 0
            for shotStart in [0, 1, 288, 301, 528, 768, 912, 1249] {
                for frame in shotStart..<(shotStart + 400) {
                    // As the preview computes it: playhead minus the shot's start.
                    let offset = rate.seconds(ofFrame: frame) - rate.seconds(ofFrame: shotStart)
                    let exact = CMTime(value: CMTimeValue(frame - shotStart) * CMTimeValue(rate.den) * 240_000 / CMTimeValue(rate.num), timescale: 240_000)
                    if TimelinePlayback.filmTime(offset) != exact { wrong += 1 }
                    if CMTime(seconds: offset, preferredTimescale: 240_000) < exact { cutOff += 1 }
                }
            }
            #expect(wrong == 0, "\(rate.num)/\(rate.den): \(wrong) frame positions seek off the frame's start")
            // What this guards against: cutting the fraction off lands before the frame.
            #expect(cutOff > 0, "\(rate.num)/\(rate.den): the truncating conversion was never short")
        }
        #expect(TimelinePlayback.filmTime(-1) == .zero || TimelinePlayback.filmTime(-1).value == 0)
    }

    @Test func theTolerancesAreAFrameAndTheLeadsAreShorterThanOne() {
        #expect(TimelinePlayback.driftTolerance == 1.0 / 24)
        #expect(TimelinePlayback.startLead < TimelinePlayback.driftTolerance)
        #expect(TimelinePlayback.startTimeout <= 0.25, "once the output is awake, pressing play never waits longer than a quarter of a second")
        #expect(TimelinePlayback.wakeTimeout <= 2, "and never longer than two seconds for an output that does not wake")
    }
}
