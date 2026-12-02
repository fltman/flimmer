import AVFoundation
import Foundation
import Testing
@testable import SparkKit

/// Pause and seek while a run is still waiting for its clips (the time between Play and the
/// playhead's first move: until the clips are ready, at most `TimelinePlayback.startTimeout`
/// after the output is awake).
///
/// The timeline screen calls `stop()` for a pause and `play(from:)` for a click in the ruler,
/// whatever the run is doing: its players may be loading, ready but not yet told when to play,
/// or told to start a moment from now. After a stop nothing may play, and after a seek only
/// the new run's players may. The players are real `AVPlayer`s with generated media; whether
/// one plays is read from `TimelinePlayback.debugState` (every player the object has made that
/// is still alive, with its rate and its clock's rate), which exists in debug builds only.
///
/// The tracks are muted, so nothing sounds. The delays cover the wait and a little more; the
/// assertions do not depend on which side of the clock's start a delay falls.
#if DEBUG
@Suite(.serialized)
@MainActor struct PlaybackStartRaceTests {
    static let delays: [Double] = [0, 0.005, 0.02, 0.05, 0.1, 0.18, 0.25, 0.3]

    static let lanes = [
        TimelineTrack(id: "T1", name: "Ljud 1", position: 0, muted: true),
        TimelineTrack(id: "T2", name: "Ljud 2", position: 1, muted: true),
    ]
    /// Two clips under the playhead at 0.2 s, one that starts 0.1 s later and one further on.
    static let clips: [AudioTrack] = [
        PreviewRealtimeTests.clip("under", at: 0, from: 0, length: 6),
        PreviewRealtimeTests.clip("under2", at: 0.1, from: 1, length: 6, track: "T2"),
        PreviewRealtimeTests.clip("soon", at: 6.3, from: 0, length: 3),
        PreviewRealtimeTests.clip("later", at: 9.5, from: 0, length: 2, track: "T2"),
    ]

    /// The players that are playing, by what they are. `told`: the player has a rate (it plays,
    /// or has been told to at a host time still ahead); otherwise only those whose clock runs
    /// (a pause reaches the clock a moment after the call).
    static func playing(_ playback: TimelinePlayback, told: Bool = true) -> (current: [String], strays: [String], clockStarted: Bool) {
        var current: [String] = [], strays: [String] = [], started = false
        func list(_ v: JSONValue?) -> [JSONValue] { if case .array(let a)? = v { a } else { [] } }
        func runs(_ p: JSONValue) -> Bool { (told && (p["rate"]?.doubleValue ?? 0) != 0) || (!told && (p["clockRate"]?.doubleValue ?? 0) != 0) }
        // Other suites' playbacks may be alive too: this one is the one whose players we know.
        for p in list(TimelinePlayback.debugState(events: false)["playbacks"]) where p["owner"]?.stringValue == playback.debugOwner {
            started = p["clockStarted"]?.boolValue ?? false
            for a in list(p["audio"]) where runs(a) { current.append("audio \(a["id"]?.stringValue ?? "?")") }
            if let v = p["video"], !v.isNull, runs(v) { current.append("film") }
            for s in list(p["strays"]) where runs(s) { strays.append(s["label"]?.stringValue ?? "?") }
        }
        return (current, strays, started)
    }

    struct Media { var files: URL; var film: URL; var other: URL }

    static func media() async throws -> Media {
        let files = TestTemp.folder("start-race")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        // Removed here when making the media fails half-way; the test removes it once it has it.
        var handedOver = false
        defer { if !handedOver { try? FileManager.default.removeItem(at: files) } }
        try PreviewRealtimeTests.writeTone(to: files.appendingPathComponent("tone.wav"), seconds: 12)
        let media = Media(files: files, film: files.appendingPathComponent("a.mov"), other: files.appendingPathComponent("b.mov"))
        try await PreviewRealtimeTests.writeVideo(to: media.film, seconds: 6)
        try await PreviewRealtimeTests.writeVideo(to: media.other, seconds: 6)
        handedOver = true
        return media
    }

    @Test func aPauseWhileTheClockWaitsLeavesNothingPlaying() async throws {
        let media = try await Self.media()
        defer { try? FileManager.default.removeItem(at: media.files) }
        let layout = TimelineLayout(shots: [], tracks: Self.clips, lanes: Self.lanes)
        let mix = TimelineMix(tracks: Self.lanes)
        let playback = TimelinePlayback()
        defer { playback.stop() }
        _ = playback.videoPlayer(for: media.film, at: 0.2, playing: false, muted: true)
        try await Task.sleep(for: .milliseconds(400))
        for (i, delay) in Self.delays.enumerated() {
            // Every other round starts on a film that is not loaded (a cut right at the start).
            let film = i % 2 == 0 ? media.film : media.other
            var ticks = 0
            playback.play(from: 0.2, layout: layout, mix: mix, resolveURL: { media.files.appendingPathComponent($0) }) { t in
                ticks += 1
                _ = playback.videoPlayer(for: film, at: t, playing: true, muted: true)
            }
            _ = playback.videoPlayer(for: film, at: 0.2, playing: true, muted: true)
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            // Space: the screen stops the run, then draws the preview as paused.
            playback.stop()
            let atStop = Self.playing(playback)
            #expect(atStop.current.isEmpty && atStop.strays.isEmpty, "told to play right after a stop \(delay) s after play: \(atStop)")
            _ = playback.videoPlayer(for: film, at: 0.2, playing: false, muted: true)
            let ticksAtStop = ticks
            // Anything that was on its way (a start a moment ahead, a seek, a status change, a mix).
            for wait in [0.3, 0.4] {
                try await Task.sleep(for: .seconds(wait))
                let (after, clocks) = (Self.playing(playback), Self.playing(playback, told: false))
                #expect(after.current.isEmpty && after.strays.isEmpty, "told to play after a stop \(delay) s after play: \(after)")
                #expect(clocks.current.isEmpty && clocks.strays.isEmpty, "a clock runs \(wait) s or more after a stop \(delay) s after play: \(clocks)")
                #expect(!after.clockStarted, "the clock runs after a stop \(delay) s after play")
            }
            #expect(ticks == ticksAtStop, "the playhead moved after a stop \(delay) s after play")
        }
    }

    /// In the running app a film that was paused while it was still acting on its start
    /// (its sound not going yet, a Bluetooth output) reported its rate as 1 again some
    /// 40–400 ms after the stop. Here the late start is made by hand.
    @Test func aFilmThatStartsAfterAStopIsPausedAgain() async throws {
        let media = try await Self.media()
        defer { try? FileManager.default.removeItem(at: media.files) }
        let layout = TimelineLayout(shots: [], tracks: Self.clips, lanes: Self.lanes)
        let playback = TimelinePlayback()
        defer { playback.stop() }
        _ = playback.videoPlayer(for: media.film, at: 0.2, playing: false, muted: true)
        try await Task.sleep(for: .milliseconds(400))
        let player = try #require(playback.videoProbe)
        for delay in [0.0, 0.03, 0.15] {
            playback.play(from: 0.2, layout: layout, mix: TimelineMix(tracks: Self.lanes), resolveURL: { media.files.appendingPathComponent($0) }) { t in
                _ = playback.videoPlayer(for: media.film, at: t, playing: true, muted: true)
            }
            _ = playback.videoPlayer(for: media.film, at: 0.2, playing: true, muted: true)
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            playback.stop()
            _ = playback.videoPlayer(for: media.film, at: 0.2, playing: false, muted: true)
            // The start the player was working on arrives now.
            player.play()
            try await Task.sleep(for: .milliseconds(300))
            #expect(player.rate == 0, "the film runs after a stop \(delay) s after play")
            #expect(Self.playing(playback, told: false).current.isEmpty, "the film's clock runs after a stop \(delay) s after play")
        }
        // Before the preview has drawn the pause (the stop alone): still held.
        playback.play(from: 0.2, layout: layout, mix: TimelineMix(tracks: Self.lanes), resolveURL: { media.files.appendingPathComponent($0) }) { _ in }
        _ = playback.videoPlayer(for: media.film, at: 0.2, playing: true, muted: true)
        playback.stop()
        player.play()
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.rate == 0, "the film runs after a stop the preview has not drawn yet")
        // A preview asked to play without a run (no timeline behind it) is left to play.
        _ = playback.videoPlayer(for: media.film, at: 0.2, playing: true, muted: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.rate != 0, "a preview that was asked to play without a run was stopped")
        _ = playback.videoPlayer(for: media.film, at: 0.2, playing: false, muted: true)
        #expect(player.rate == 0)
    }

    /// Who started a film is looked up from the return addresses of the call that did, off
    /// the main thread (`cameThroughAVKit`): the lookup has to find AVKit's player controller
    /// when it is there, and not when it is not.
    @Test func aStartThroughAVKitIsToldFromTheReturnAddresses() throws {
        // This test's own stack: no AVKit in it.
        #expect(!TimelinePlayback.cameThroughAVKit(Thread.callStackReturnAddresses.map(\.uintValue)))
        #expect(!TimelinePlayback.cameThroughAVKit([]))
        #expect(!TimelinePlayback.cameThroughAVKit([0, 1]), "addresses that belong to nothing")
        // An address inside a method of AVKit's player controller, as a return address into it would be.
        guard dlopen("/System/Library/Frameworks/AVKit.framework/AVKit", RTLD_NOW) != nil,
              let controller = NSClassFromString("AVPlayerController"),
              let method = class_getInstanceMethod(controller, NSSelectorFromString("setPlaying:")) else {
            // (A system without that class or method: nothing to find, and nothing in the app that could start a film through it.)
            return
        }
        let inside = UInt(bitPattern: method_getImplementation(method)) + 4
        #expect(TimelinePlayback.cameThroughAVKit([inside]))
        #expect(TimelinePlayback.cameThroughAVKit(Thread.callStackReturnAddresses.map(\.uintValue) + [inside]))
    }

    @Test func aSeekWhileTheClockWaitsLeavesOnlyTheNewRunPlaying() async throws {
        let media = try await Self.media()
        defer { try? FileManager.default.removeItem(at: media.files) }
        let layout = TimelineLayout(shots: [], tracks: Self.clips, lanes: Self.lanes)
        let mix = TimelineMix(tracks: Self.lanes)
        let playback = TimelinePlayback()
        defer { playback.stop() }
        _ = playback.videoPlayer(for: media.film, at: 0.2, playing: false, muted: true)
        try await Task.sleep(for: .milliseconds(400))
        for delay in Self.delays {
            var last = 0.0
            let draw: @MainActor (Double) -> Void = { t in
                last = t
                // The first film until 3 s, the other after it.
                _ = t < 3 ? playback.videoPlayer(for: media.film, at: t, playing: true, muted: true)
                          : playback.videoPlayer(for: media.other, at: t - 3, playing: true, muted: true)
            }
            playback.play(from: 0.2, layout: layout, mix: mix, resolveURL: { media.files.appendingPathComponent($0) }, tick: draw)
            draw(0.2)
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            // A click in the ruler while playing: the run starts again there (in the other film).
            playback.play(from: 3.5, layout: layout, mix: mix, resolveURL: { media.files.appendingPathComponent($0) }, tick: draw)
            draw(3.5)
            try await Task.sleep(for: .milliseconds(1200))
            var during = Self.playing(playback, told: false)
            // The new run's players need a moment to start: 1.2 s is plenty on an idle machine,
            // not on a busy one (16 November 2026, load 20: "film" was not playing yet after
            // 1.2 s; the same run passed twice before). So the players are WAITED for, at most
            // 15 s, and what must hold then is checked as before. A stray of the replaced run
            // is still caught: it is looked for after the wait too.
            let wanted: Set<String> = ["audio under", "audio under2", "film"]
            let patience = ContinuousClock.now + .seconds(15)
            while !(during.clockStarted && last > 3.5 + 0.3 && Set(during.current).isSuperset(of: wanted)), ContinuousClock.now < patience {
                try await Task.sleep(for: .milliseconds(100))
                during = Self.playing(playback, told: false)
            }
            #expect(Self.playing(playback).strays.isEmpty && during.strays.isEmpty, "a player of the run that was replaced \(delay) s after play still plays: \(during.strays)")
            #expect(during.clockStarted && last > 3.5 + 0.3, "the new run's playhead does not move (\(last)) after a seek \(delay) s after play")
            // (The clips further on have been told when to play too: their clocks are set, ahead.)
            #expect(Set(during.current).isSuperset(of: ["audio under", "audio under2", "film"]), "playing 1.2 s after a seek \(delay) s after play: \(during.current)")
            playback.stop()
            _ = playback.videoPlayer(for: media.other, at: last - 3, playing: false, muted: true)
            try await Task.sleep(for: .milliseconds(400))
            let (after, clocks) = (Self.playing(playback), Self.playing(playback, told: false))
            #expect(after.current.isEmpty && after.strays.isEmpty && clocks.current.isEmpty && clocks.strays.isEmpty,
                    "playing after the stop that followed a seek \(delay) s after play: \(after) \(clocks)")
        }
    }
}
#endif
