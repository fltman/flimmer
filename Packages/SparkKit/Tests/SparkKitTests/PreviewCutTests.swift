import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import SparkKit

/// Cuts from one film to the next in the timeline preview, in real time, with films that
/// have sound and no audio clip on the timeline: the case in which the whole window stood
/// still for about a second at every cut (2026-11-16).
///
/// It drives the app's own `TimelinePlayback` as the timeline screen does (the films given
/// as cues, the preview's player asked for on every tick) and reads, every 5 ms on the main
/// thread:
///
/// - **The main thread.** The longest time between two readings: a main thread that waits
///   for a player shows as a gap. (The app's window is not here; what AppKit and SwiftUI do
///   at a cut is measured in the running app.)
/// - **The picture.** The film's clock against the playhead: how long after each cut the
///   right film runs within a frame of where the playhead puts it.
/// - **The prepared film.** While a film waits for its cut it may not play and may not
///   sound: its rate and its clock's rate are 0 and it is muted at every reading. With
///   `FLIMMER_PREVIEW_TIMING_TAP=1` a tap on each film's own sound also notes when samples
///   are pulled from it; samples pulled before the cut are reported (pulled is not played:
///   a player that fills its buffers pulls them, see the result).
/// - **Memory.** How many film items are alive: never more than two.
/// - **The output.** Kept running during the run, let go at the stop: the keeper's own
///   state, and whether this process still runs the default output device afterwards.
///
/// Not measured: what is heard. Nothing here listens to the output.
///
/// Real time, with a 1 kHz tone at -48 dBFS on the default output: opt-in with
/// `FLIMMER_PREVIEW_TIMING=1`, run by `Tools/preview-timing.sh`. A suite inside
/// `PreviewRealtimeTests`, so that it is enabled with it and never runs at the same time as
/// it: suites run in parallel in one process, and two real-time measurements on one output
/// device disturb each other (run side by side, one's clip came 42 ms late while the other
/// was waking the output).
extension PreviewRealtimeTests {
@Suite(.temporaryFolders)
@MainActor struct Cuts {
    typealias Timing = PreviewRealtimeTests

    /// A film with a grey picture that steps with the frame number (24 fps, H.264) and the
    /// harness's tone (1 kHz at -48 dBFS, AAC) as the film's own sound.
    nonisolated static func writeFilm(to url: URL, seconds: Double) throws {
        let (width, height, fps, rate) = (320, 180, 24, 48_000.0)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        // Fed in step by hand below: neither track waits for the other.
        video.expectsMediaDataInRealTime = true
        audio.expectsMediaDataInRealTime = true
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        func wait(for input: AVAssetWriterInput) throws {
            var waited = 0
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, waited < 5_000 else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                usleep(1_000); waited += 1
            }
        }
        // Half a second of sound, then the frames of that half second, and so on.
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let chunk = Int(rate / 2), frames = Int(seconds * Double(fps))
        var written = 0, frame = 0
        while written < Int(seconds * rate) {
            let count = min(chunk, Int(seconds * rate) - written)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count { buffer.floatChannelData![0][i] = Float(0.004 * sin(2 * .pi * 1000 * Double(written + i) / rate)) }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                                            presentationTimeStamp: CMTime(value: CMTimeValue(written), timescale: CMTimeScale(rate)), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                       formatDescription: format.formatDescription, sampleCount: count, sampleTimingEntryCount: 1,
                                       sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr,
                  let sample,
                  CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
                                                                 flags: 0, bufferList: buffer.audioBufferList) == noErr else { throw CocoaError(.fileWriteUnknown) }
            try wait(for: audio)
            guard audio.append(sample) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            written += count
            while frame < frames, Double(frame) / Double(fps) < Double(written) / rate {
                var pixels: CVPixelBuffer?
                CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pixels)
                guard let pixels else { throw CocoaError(.fileWriteUnknown) }
                CVPixelBufferLockBaseAddress(pixels, [])
                memset(CVPixelBufferGetBaseAddress(pixels), Int32(40 + frame % 160), CVPixelBufferGetDataSize(pixels))
                CVPixelBufferUnlockBaseAddress(pixels, [])
                try wait(for: video)
                guard adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))) else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                frame += 1
            }
        }
        video.markAsFinished()
        audio.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// Whether this process is running the default output device.
    static func outputRunsHere() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        address.mSelector = kAudioDevicePropertyDeviceIsRunning
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    struct CutResult: Encodable {
        var at: Double
        var film: String
        /// The film was the prepared one, ready and parked, when the preview asked for it.
        var inStepAfterMs: Double?
        /// The longest gap between two 5 ms readings on the main thread from 0.2 s before the cut to 1 s after it.
        var mainThreadGapMs: Double
        /// Picture against playhead from the moment it is in step to the next cut, worst, ms.
        var offsetWorstMs: Double?
    }

    struct Report: Encodable {
        var configuration: String
        var outputDevice: String
        var cuts: [CutResult]
        var startMainThreadGapMs: Double
        var startInStepAfterMs: Double?
        var clockStartedAfterMs: Double
        var mostFilmItemsAlive: Int
        var preparedReadings: Int
        var preparedReadingsPlayingOrAudible: Int
        var outputKeptAliveDuringRun: Bool
        var outputKeptAliveAfterStop: Bool
        var outputRanHereDuringRun: Bool
        var outputStoppedHereAfterMs: Double?
        var tapChunksBeforeTheirCut: Int?
        var tapChunksInAll: Int?
    }

    static func deviceName() -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return "?" }
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "?" }
        return name.takeRetainedValue() as String
    }

    /// Something that sounds: an engine of the test's own, playing silence. (Not isolated to
    /// the main actor: its render block runs on the audio thread.)
    nonisolated static func waker() throws -> AVAudioEngine {
        let engine = AVAudioEngine()
        let format = engine.outputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        let source = AVAudioSourceNode(format: format) { @Sendable silence, _, _, buffers in
            silence.pointee = true
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
            return noErr
        }
        engine.attach(source)
        try engine.connectNode(source, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: format)
        try engine.start()
        return engine
    }

    /// The keeper alone, with no player in the process: it wakes the output when it is
    /// started, holds it when something else that sounded stops, and lets it go when it is
    /// stopped or goes away.
    @Test func theKeeperWakesTheOutputAtStartAndHoldsItOnlyUntilStop() async throws {
        // Whatever an earlier test left running has to be gone first.
        for _ in 0..<1500 where Self.outputRunsHere() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!Self.outputRunsHere(), "the output device is still running in this process before the test")
        func wait(_ seconds: Double, until done: () -> Bool) async throws -> Double? {
            let began = Timing.hostSeconds()
            while Timing.hostSeconds() - began < seconds {
                if done() { return (Timing.hostSeconds() - began) * 1000 }
                try await Task.sleep(for: .milliseconds(2))
            }
            return nil
        }
        var keeper: PlaybackOutputKeeper? = PlaybackOutputKeeper()
        #expect(keeper?.isRunning == false)
        #expect(keeper?.settledAt == nil, "a keeper that was never started says the output is awake")
        #expect(!Self.outputRunsHere(), "a keeper that was never started runs the output")
        // Started while nothing sounds: it wakes the output itself.
        keeper?.start()
        let woke = try await wait(3) { keeper?.isRunning == true }
        #expect(woke != nil, "the keeper did not start")
        // From now the output is awake: what the playhead's clock waits for.
        let awakeSince = keeper?.settledAt
        #expect(awakeSince.map { $0 <= Timing.hostSeconds() } == true, "the keeper is on and does not say since when the output is awake")
        #expect(Self.outputRunsHere(), "the keeper is on and the output does not run")
        // Something else sounds and stops: the keeper still holds the output.
        let sound = try Self.waker()
        try await Task.sleep(for: .milliseconds(300))
        sound.stop()
        try await Task.sleep(for: .milliseconds(500))
        #expect(keeper?.isRunning == true)
        #expect(Self.outputRunsHere(), "the output stopped although the keeper is on")
        // Asked for twice: still one engine, awake since the same moment, and one stop ends it.
        keeper?.start()
        keeper?.settle()
        #expect(keeper?.settledAt == awakeSince)
        keeper?.stop()
        keeper?.settle()
        #expect(keeper?.isRunning == false)
        let afterStop = try await wait(2) { !Self.outputRunsHere() }
        #expect(afterStop != nil, "the output device still runs 2 s after the keeper was stopped")
        // Started and stopped at once (Play and Pause in quick succession): it is off when
        // both have been done, and the output is let go.
        keeper?.start()
        keeper?.stop()
        keeper?.settle()
        #expect(keeper?.isRunning == false, "a keeper that was stopped is on")
        #expect(keeper?.settledAt == nil, "a keeper that was stopped says the output is awake")
        let afterQuickStop = try await wait(2) { !Self.outputRunsHere() }
        #expect(afterQuickStop != nil, "the output device still runs 2 s after a start and a stop")
        // Going away while on (a closed window): the output is let go too.
        keeper?.start()
        let again = try await wait(3) { keeper?.isRunning == true }
        #expect(again != nil)
        keeper = nil
        let afterRelease = try await wait(2) { !Self.outputRunsHere() }
        #expect(afterRelease != nil, "the output device still runs 2 s after the keeper went away")
        print("PREVIEW-TIMING keeper (output \(Self.deviceName())): on \(Timing.format(woke)) ms after start(); the device stopped running here \(Timing.format(afterStop)) ms after stop() and \(Timing.format(afterRelease)) ms after the keeper went away")
    }

    @Test func cutsBetweenFilmsWithSound() async throws {
        let files = TestTemp.folder("preview-cuts")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let urls = (0..<4).map { files.appendingPathComponent("film-\($0).mov") }
        for url in urls { try Self.writeFilm(to: url, seconds: 4) }
        // Ten stretches of 2 s, each another film than the one before; every other one starts
        // half a second into its film (a slip: the prepared film has to be parked there).
        let length = 2.0
        let cues = (0..<10).map { i in
            FilmCue(start: Double(i) * length, end: Double(i + 1) * length, url: urls[i % urls.count], offset: i % 2 == 1 ? 0.5 : 0)
        }
        let end = cues.last!.end
        let layout = TimelineLayout(shots: [], tracks: [], lanes: [])
        let playback = TimelinePlayback()
        defer { playback.stop() }

        // Film taps (opt-in): when samples are pulled from each film's own sound.
        final class Taps { var captures: [(url: URL, made: Double, capture: Timing.Capture)] = [] }
        let taps = Taps()
        if Timing.withTaps {
            playback.filmTapFactory = { url in
                let capture = Timing.Capture()
                taps.captures.append((url, Timing.hostSeconds(), capture))
                return Timing.makeTap(capture)
            }
        }

        // The preview view's body, on every move of the playhead.
        let view: @MainActor (Double, Bool) -> Void = { t, playing in
            if let cue = cues.cue(at: t) { _ = playback.videoPlayer(for: cue.url, at: cue.filmTime(at: t), playing: playing, muted: false) }
        }
        // The timeline is open and paused at 0: the preview shows the first film's first frame.
        view(0, false)
        try await Task.sleep(for: .milliseconds(800))
        playback.resetFilmItemCount()

        struct Reading { var host: Double; var timeline: Double; var film: URL?; var item: Double; var running: Bool }
        final class Box {
            var readings: [Reading] = []
            var ticks: [Double] = []
            var prepared = 0, preparedWrong = 0
            var keptAlive = false, ranHere = false
            var adopted: [(url: URL, host: Double)] = []
        }
        let box = Box()
        let asked = Timing.hostSeconds()
        playback.play(from: 0, layout: layout, mix: TimelineMix(tracks: []), films: cues, resolveURL: { _ in nil }) { t in
            if t < end { view(t, true) }
        }
        // The view is drawn again when playback starts, before the first tick.
        view(0, true)
        var last: URL?
        let sampler = DispatchSource.makeTimerSource(queue: .main)
        sampler.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        sampler.setEventHandler {
            MainActor.assumeIsolated {
                let host = Timing.hostSeconds()
                box.ticks.append(host)
                let timeline = playback.clock
                if let player = playback.videoProbe, let item = player.currentItem, let url = (item.asset as? AVURLAsset)?.url {
                    if url != last { box.adopted.append((url, host)); last = url }
                    if let timebase = item.timebase {
                        box.readings.append(Reading(host: host, timeline: timeline, film: url, item: CMTimebaseGetTime(timebase).seconds,
                                                    running: CMTimebaseGetRate(timebase) != 0))
                    }
                }
                // The film waiting for its cut: standing still and muted.
                if let waiting = playback.preparedProbe {
                    box.prepared += 1
                    let clock = waiting.currentItem?.timebase.map { CMTimebaseGetRate($0) } ?? 0
                    if waiting.rate != 0 || clock != 0 || !waiting.isMuted { box.preparedWrong += 1 }
                }
                _ = playback.filmItemsAlive
                if playback.keepsOutputAlive { box.keptAlive = true }
                if timeline > 1, Self.outputRunsHere() { box.ranHere = true }
            }
        }
        sampler.resume()
        try await Task.sleep(for: .seconds(end + 0.3))
        let most = playback.mostFilmItemsAlive
        // The end of the timeline, as the screen does it: stop.
        playback.stop()
        let stopped = Timing.hostSeconds()
        playback.settleOutput()
        let keptAfter = playback.keepsOutputAlive
        var stoppedHere: Double?
        for _ in 0..<1500 {
            if !Self.outputRunsHere() { stoppedHere = (Timing.hostSeconds() - stopped) * 1000; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        sampler.cancel()

        // MARK: Results
        // The host time of each timeline moment: the playhead is the host clock.
        guard let anchor = box.readings.first(where: { $0.timeline > 0 }) else { Issue.record("the playhead never moved"); return }
        func hostTime(_ timeline: Double) -> Double { anchor.host + (timeline - anchor.timeline) }
        func gap(from a: Double, to b: Double) -> Double {
            let ticks = box.ticks.filter { $0 >= a && $0 <= b }
            return (zip(ticks, ticks.dropFirst()).map { $1 - $0 }.max() ?? 0) * 1000
        }
        func inStep(_ cue: FilmCue) -> (after: Double?, worst: Double?) {
            let own = box.readings.filter { $0.film == cue.url && $0.timeline >= cue.start && $0.timeline < cue.end - 0.05 }
            guard let first = own.first(where: { $0.running && abs($0.item - cue.filmTime(at: $0.timeline)) <= Timing.frame }) else { return (nil, nil) }
            let offsets = own.filter { $0.host >= first.host && $0.running }.map { abs($0.item - cue.filmTime(at: $0.timeline)) * 1000 }
            return ((first.timeline - cue.start) * 1000, offsets.max())
        }
        var results: [CutResult] = []
        for cue in cues.dropFirst() {
            let step = inStep(cue)
            results.append(CutResult(at: cue.start, film: cue.url.lastPathComponent, inStepAfterMs: step.after,
                                     mainThreadGapMs: gap(from: hostTime(cue.start) - 0.2, to: hostTime(cue.start) + 1), offsetWorstMs: step.worst))
        }
        var before: Int?, all: Int?
        if Timing.withTaps {
            // A film's samples pulled before the preview took it over (its cut).
            var early = 0, total = 0
            for tap in taps.captures {
                let cut = box.adopted.first { $0.url == tap.url && $0.host >= tap.made }?.host ?? .infinity
                let chunks = tap.capture.chunks
                total += chunks.count
                early += chunks.filter { $0.host < cut - 0.005 }.count
            }
            before = early; all = total
        }
        #if DEBUG
        let configuration = "debug"
        #else
        let configuration = "release"
        #endif
        let start = inStep(cues[0])
        let report = Report(configuration: configuration, outputDevice: Self.deviceName(), cuts: results,
                            startMainThreadGapMs: gap(from: asked, to: hostTime(1)), startInStepAfterMs: start.after,
                            clockStartedAfterMs: (hostTime(0) - asked) * 1000, mostFilmItemsAlive: most,
                            preparedReadings: box.prepared, preparedReadingsPlayingOrAudible: box.preparedWrong,
                            outputKeptAliveDuringRun: box.keptAlive, outputKeptAliveAfterStop: keptAfter,
                            outputRanHereDuringRun: box.ranHere, outputStoppedHereAfterMs: stoppedHere,
                            tapChunksBeforeTheirCut: before, tapChunksInAll: all)
        func f(_ v: Double?, _ digits: Int = 1) -> String { Timing.format(v, digits) }
        print("PREVIEW-TIMING cuts (\(configuration), output \(report.outputDevice)): clock started \(f(report.clockStartedAfterMs)) ms after Play; first second: main thread's longest gap \(f(report.startMainThreadGapMs)) ms, picture in step after \(f(report.startInStepAfterMs)) ms")
        for cut in results {
            print("PREVIEW-TIMING cut at \(f(cut.at)) s to \(cut.film): main thread's longest gap \(f(cut.mainThreadGapMs)) ms, picture in step \(f(cut.inStepAfterMs)) ms after the cut, then at most \(f(cut.offsetWorstMs, 2)) ms from the playhead")
        }
        print("PREVIEW-TIMING cuts: film items alive at most \(most); prepared film read \(box.prepared) times, playing or unmuted in \(box.preparedWrong); output kept alive during the run \(box.keptAlive), after the stop \(keptAfter); this process ran the output during the run \(box.ranHere), stopped running it \(f(stoppedHere)) ms after the stop")
        if let before, let all { print("PREVIEW-TIMING cuts: film taps saw \(all) chunks, \(before) of them before the film's cut") }
        if let out = ProcessInfo.processInfo.environment["FLIMMER_PREVIEW_TIMING_OUT"], !out.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: URL(fileURLWithPath: out).appendingPathComponent("preview-cuts-\(configuration).json"))
        }

        // MARK: Tolerances
        #expect(most <= 2, "more than two films loaded at once: \(most)")
        #expect(box.prepared > 0, "no film was ever prepared before its cut")
        #expect(box.preparedWrong == 0, "a prepared film played or was unmuted before its cut")
        #expect(box.keptAlive, "the output was not kept alive during the run")
        #expect(!keptAfter, "the output is still kept alive after the stop")
        // (When this process lets the device go after the stop is reported, not required: a
        // paused player can hold it a few seconds more in a test process. The keeper's own
        // part is `theKeeperWakesTheOutputAtStartAndHoldsItOnlyUntilStop`.)
        for cut in results {
            #expect(cut.mainThreadGapMs <= 100, "cut at \(cut.at) s: the main thread stood still \(Int(cut.mainThreadGapMs)) ms")
            // In step within two frames of the cut, and the tick (1/30 s) in which the preview asks.
            #expect((cut.inStepAfterMs ?? .infinity) <= (2 * Timing.frame + 1.0 / 30) * 1000, "cut at \(cut.at) s: the picture was not in step \(f(cut.inStepAfterMs)) ms after the cut")
            #expect((cut.offsetWorstMs ?? .infinity) <= Timing.frame * 1000, "cut at \(cut.at) s: the picture went out of step")
        }
    }
}
}
