import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import SparkKit

/// Starts from pause with an audio clip at the start position, in real time: the case the
/// measurements before 2026-11-16 did not have, and in which a clip under the playhead came
/// 37–97 ms late on a Bluetooth output that was asleep (and 164–325 ms late before the
/// output was woken at Play).
///
/// It drives the app's own `TimelinePlayback` as the timeline screen does, on a film with
/// its own sound, paused between the starts, from three positions:
///
/// - **in the middle of a clip** (the clip is under the playhead),
/// - **0.1 s before a clip** (inside `TimelinePlayback.startWindow`: the clock waits for it),
/// - **0.5 s before a clip** (outside it: the clock does not wait).
///
/// Before each start the default output is given a few seconds to go to sleep, and whether
/// it did is reported: a start on an output that is awake is the easy case. Per start, read
/// every 5 ms on the main thread: each clip's first sound against its place, the film's
/// clock against the playhead, and the longest gap between two readings from the Play
/// command through the run's first second (a main thread that waits for a player).
///
/// The first start of a process also pays what is paid once (the first use of the audio
/// output and of the players): run alone (`Tools/preview-timing.sh --starts`), the suite's
/// first start is that one.
///
/// Not measured: what is heard, and the window. Real time, with a 1 kHz tone at -48 dBFS on
/// the default output: opt-in with `FLIMMER_PREVIEW_TIMING=1`, inside `PreviewRealtimeTests`
/// so that it never runs at the same time as the other real-time suites.
extension PreviewRealtimeTests {
@Suite(.temporaryFolders)
@MainActor struct Starts {
    typealias Timing = PreviewRealtimeTests

    /// The picture may stand this long after the playhead has moved, and the main thread may
    /// be held this long: the bounds of the measurement in the running app.
    static let pictureBound = 0.1
    static let mainThreadBound = 0.1

    /// Whether the default output device is running, for anyone (read only).
    static func outputRunsSomewhere() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    struct Position { var name: String; var from: Double; var clip: String }

    /// A clip under the playhead at 4 s, one due 0.1 s after 10 s and one due 0.5 s after 14 s.
    static let clips: [AudioTrack] = [
        Timing.clip("under", at: 2, from: 1, length: 6),
        Timing.clip("in-0.1", at: 10.1, from: 0, length: 2),
        Timing.clip("in-0.5", at: 14.5, from: 3, length: 2, track: "T2"),
    ]
    static let positions = [
        Position(name: "in the middle of a clip", from: 4, clip: "under"),
        Position(name: "0.1 s before a clip", from: 10, clip: "in-0.1"),
        Position(name: "0.5 s before a clip", from: 14, clip: "in-0.5"),
    ]

    struct StartResult: Encodable {
        var position: String
        var round: Int
        /// The first start of this process's first playback (only when the suite runs alone).
        var firstOfTheProcess: Bool
        var outputAsleepBefore: Bool
        var waitedForSleepMs: Double
        /// From the Play command until the playhead moves.
        var startDelayMs: Double
        /// The clip's first sound against its place (+ = late) and how much of its head was not played.
        var clipOnsetMs: Double?
        var clipHeadLostMs: Double?
        var clipOffsetWorstMs: Double?
        /// How long after the playhead moved the film's clock ran within a frame of it, and
        /// the worst it was from the playhead after that.
        var pictureInStepAfterMs: Double?
        var pictureOffsetWorstMs: Double?
        /// The longest gap between two 5 ms readings on the main thread, from the Play command to a second after the playhead moved.
        var mainThreadGapMs: Double
        /// The playback's own notes about the main thread over the start (debug builds): a
        /// command that kept it ("… kept the main thread N ms") and late ticks.
        var notes: [String]
    }

    /// The notes of `playback` from `host` on that are about a held main thread.
    static func mainThreadNotes(of playback: TimelinePlayback, from host: Double) -> [String] {
        #if DEBUG
        guard case .array(let all)? = TimelinePlayback.debugState()["playbacks"],
              let own = all.first(where: { $0["owner"]?.stringValue == playback.debugOwner }),
              case .array(let events)? = own["events"] else { return [] }
        return events.compactMap { event in
            guard let at = event["host"]?.doubleValue, at >= host, let what = event["what"]?.stringValue,
                  what.contains("kept the main thread") || what.hasPrefix("tick ") || what.hasPrefix("the clock stops waiting") else { return nil }
            return "\(what) (\(Int(((at - host) * 1000).rounded())) ms after Play)"
        }
        #else
        return []
        #endif
    }

    struct Report: Encodable {
        var configuration: String
        var outputDevice: String
        var loadAverage: Double
        var starts: [StartResult]
    }

    @Test func startsFromPauseWithAClipAtTheStartPosition() async throws {
        let files = TestTemp.folder("preview-starts")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Timing.writeTone(to: files.appendingPathComponent("tone.wav"), seconds: 12)
        let film = Timing.Film(url: files.appendingPathComponent("film.mov"), start: 0, end: 20)
        try Cuts.writeFilm(to: film.url, seconds: 22)
        let cues = [FilmCue(start: film.start, end: film.end, url: film.url, offset: 0)]
        let layout = TimelineLayout(shots: [], tracks: Self.clips, lanes: Timing.lanes)
        let mix = TimelineMix(tracks: Timing.lanes)
        let playback = TimelinePlayback()
        defer { playback.stop() }

        var results: [StartResult] = []
        var first = true
        // Three rounds, or as many as `FLIMMER_PREVIEW_TIMING_ROUNDS` says (to chase something rare).
        let rounds = max(1, ProcessInfo.processInfo.environment["FLIMMER_PREVIEW_TIMING_ROUNDS"].flatMap(Int.init) ?? 3)
        for round in 1...rounds {
            for position in Self.positions {
                // Paused at the position, as the timeline screen draws it.
                playback.stop()
                _ = playback.videoPlayer(for: film.url, at: position.from - film.start, playing: false, muted: false)
                try await Task.sleep(for: .milliseconds(700))
                // The output is given its chance to go to sleep (not forever: something else on the Mac may be playing).
                let began = Timing.hostSeconds()
                for _ in 0..<600 where Self.outputRunsSomewhere() { try await Task.sleep(for: .milliseconds(10)) }
                let asleep = !Self.outputRunsSomewhere()
                let waited = (Timing.hostSeconds() - began) * 1000

                let run = try await Timing.run("start \(position.name)", playback: playback, layout: layout, mix: mix, files: files,
                                               films: [film], cues: cues, filmsMuted: false, from: position.from, seconds: 2.2)
                guard let entry = layout.audio.first(where: { $0.track.id == position.clip }) else { continue }
                let clip = Timing.analyse(run, entry: entry, mix: mix)
                // The picture: the film's clock against the playhead, from when the playhead moved.
                let moved = run.clock.first { $0.timeline > run.from }
                let readings = (run.video[film.url.lastPathComponent] ?? []).filter { $0.timeline > run.from }
                let offset: (Timing.Reading) -> Double = { $0.item - ($0.timeline - film.start) }
                let inStep = readings.first { $0.running && abs(offset($0)) <= Timing.frame }
                let worst = inStep.flatMap { s in readings.filter { $0.host >= s.host && $0.running }.map { abs(offset($0)) * 1000 }.max() }
                // The main thread: every reading's time, with the Play command before them.
                let until = (moved?.host ?? run.asked) + 1
                let hosts = [run.asked] + run.clock.map(\.host).filter { $0 <= until }
                let gap = (zip(hosts, hosts.dropFirst()).map { $1 - $0 }.max() ?? 0) * 1000
                results.append(StartResult(
                    position: position.name, round: round, firstOfTheProcess: first, outputAsleepBefore: asleep, waitedForSleepMs: waited,
                    startDelayMs: ((moved?.host ?? run.asked) - run.asked) * 1000,
                    clipOnsetMs: clip.onsetMs, clipHeadLostMs: clip.headLostMs, clipOffsetWorstMs: clip.offsetWorstMs,
                    pictureInStepAfterMs: inStep.map { ($0.timeline - run.from) * 1000 }, pictureOffsetWorstMs: worst,
                    mainThreadGapMs: gap, notes: Self.mainThreadNotes(of: playback, from: run.asked)))
                first = false
            }
        }
        playback.stop()

        #if DEBUG
        let configuration = "debug"
        #else
        let configuration = "release"
        #endif
        var load = [0.0, 0, 0]
        getloadavg(&load, 3)
        let report = Report(configuration: configuration, outputDevice: Cuts.deviceName(), loadAverage: load[0], starts: results)
        func f(_ v: Double?, _ digits: Int = 1) -> String { Timing.format(v, digits) }
        print("PREVIEW-TIMING starts (\(configuration), output \(report.outputDevice), load average \(String(format: "%.1f", load[0]))): position | round | output asleep before | playhead moves ms after Play | clip onset ms | head lost ms | clip worst ms from playhead | picture in step ms after the playhead moved | then worst ms | main thread's longest gap ms")
        for r in results {
            print("PREVIEW-TIMING start \(r.position) | \(r.round)\(r.firstOfTheProcess ? " (the process's first)" : "") | \(r.outputAsleepBefore ? "asleep" : "AWAKE") | \(f(r.startDelayMs)) | \(f(r.clipOnsetMs)) | \(f(r.clipHeadLostMs)) | \(f(r.clipOffsetWorstMs, 2)) | \(f(r.pictureInStepAfterMs)) | \(f(r.pictureOffsetWorstMs, 2)) | \(f(r.mainThreadGapMs))")
            for note in r.notes { print("PREVIEW-TIMING start     note: \(note)") }
        }
        if let out = ProcessInfo.processInfo.environment["FLIMMER_PREVIEW_TIMING_OUT"], !out.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: URL(fileURLWithPath: out).appendingPathComponent("preview-starts-\(configuration).json"))
        }

        // MARK: Tolerances
        #expect(results.count == rounds * Self.positions.count, "every start was read")
        let frameMs = Timing.frame * 1000
        for r in results {
            let what = "start \(r.position), round \(r.round)"
            #expect(r.clipOnsetMs != nil, "\(what): the clip never sounded")
            if let onset = r.clipOnsetMs { #expect(abs(onset) <= frameMs, "\(what): the clip's first sound \(f(onset)) ms from its place") }
            if let lost = r.clipHeadLostMs { #expect(abs(lost) <= frameMs, "\(what): \(f(lost)) ms of the clip's head not played") }
            if let worst = r.clipOffsetWorstMs { #expect(abs(worst) <= frameMs, "\(what): the clip \(f(worst)) ms from the playhead") }
            #expect((r.pictureInStepAfterMs ?? .infinity) <= Self.pictureBound * 1000, "\(what): the picture was not in step \(f(r.pictureInStepAfterMs)) ms after the playhead moved")
            #expect((r.pictureOffsetWorstMs ?? .infinity) <= frameMs, "\(what): the picture went out of step")
            #expect(r.mainThreadGapMs <= Self.mainThreadBound * 1000, "\(what): the main thread stood still \(f(r.mainThreadGapMs)) ms")
        }
    }
}
}
