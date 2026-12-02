import AVFoundation
import Foundation
import Testing
@testable import SparkKit

// WHAT THE APP'S OWN LEVEL LEAVES OF EACH PLAYER (Sources/SparkKit/Support/PlaybackMute.swift):
// the read-out a silent run is judged by. A pass used to be able to say only "the muted flag is
// set"; the read-out now has, for every player the app has made, what its level lets through
// (0 when muted, else its volume), and a summary: how many play, how many of those can be heard.
// It is read back from the players, and says itself that it is not a measurement of the device.
@Suite struct PlaybackOutputTests {
    @Test func aMutedPlayerLeavesNothingWhateverItsVolume() {
        #expect(PlaybackMute.outputGain(muted: true, volume: 1) == 0)
        #expect(PlaybackMute.outputGain(muted: true, volume: 0.4) == 0)
        #expect(PlaybackMute.outputGain(muted: false, volume: 0) == 0)
        #expect(abs(PlaybackMute.outputGain(muted: false, volume: 0.4) - 0.4) < 0.0001)
        #expect(PlaybackMute.outputGain(muted: false, volume: -1) == 0)
        let muted = PlaybackMute.PlayerOutput(rate: 1, muted: true, volume: 1)
        #expect(muted.outputGain == 0 && !muted.audible)
        #expect(PlaybackMute.PlayerOutput(rate: 1, muted: false, volume: 0.5).audible)
        // Not playing: nothing is heard whatever its level.
        #expect(!PlaybackMute.PlayerOutput(rate: 0, muted: false, volume: 1).audible)
    }

    @Test func theSummarySaysWhetherAnythingIsLeftForTheOutput() {
        typealias P = PlaybackMute.PlayerOutput
        // A silent run with two clips playing and a film paused: nothing is left.
        let silent = PlaybackMute.OutputSummary([P(rate: 1, muted: true, volume: 1), P(rate: 1, muted: true, volume: 0.6), P(rate: 0, muted: true, volume: 1)], silentRun: true)
        #expect(silent.players == 3 && silent.playing == 2 && silent.audible == 0 && silent.maxOutputGain == 0)
        // One player that was not muted shows at once, with its level.
        let leak = PlaybackMute.OutputSummary([P(rate: 1, muted: true, volume: 1), P(rate: 1, muted: false, volume: 0.6)], silentRun: true)
        #expect(leak.audible == 1 && abs(leak.maxOutputGain - 0.6) < 0.0001)
        // A player that is not muted but does not play is not counted as heard.
        let paused = PlaybackMute.OutputSummary([P(rate: 0, muted: false, volume: 1)], silentRun: false)
        #expect(paused.playing == 0 && paused.audible == 0 && paused.maxOutputGain == 0)
        #expect(PlaybackMute.OutputSummary([], silentRun: true).players == 0)
        // The answer says what it is: read back from the players, not measured at the device.
        guard case .object(let json) = silent.json else { Issue.record("not an object"); return }
        #expect(json["measured"] == .bool(false) && json["silentRun"] == .bool(true) && json["audible"] == .number(0))
        #expect(json["basis"]?.stringValue?.contains("not a measurement of the output device") == true)
    }

    @Test func everyPlayerTheAppMakesIsInTheReadOutWhileItLives() async throws {
        weak var gone: AVPlayer?
        autoreleasepool {
            let before = PlaybackMute.livePlayers.count
            let player = PlaybackMute.player(item: nil)
            gone = player
            let listed = PlaybackMute.livePlayers.contains { $0 === player }
            #expect(listed)
            let read = PlaybackMute.output(of: player)
            #expect(read.rate == 0 && read.muted == PlaybackMute.isOn && read.volume == 1)
            #expect(PlaybackMute.outputNow().players.count >= before + 1)
        }
        // Held weakly: a player that is gone is not kept alive by the read-out. (AVFoundation lets
        // a player go a moment after its last owner did: wait for that, not for a fixed time.)
        var waited = 0
        while gone != nil, waited < 500 { try await Task.sleep(for: .milliseconds(10)); waited += 1 }
        #expect(gone == nil, "the read-out keeps a player alive")
    }

    @Test func theDebugReadOutHasTheOutputOfEveryPlayerAndTheKeepersLevel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let playback = try String(contentsOf: root.appendingPathComponent("Sources/SparkKit/Timeline/TimelinePlayback.swift"), encoding: .utf8)
        let state = try #require(playback.range(of: "public static func debugState(events: Bool = true) -> JSONValue {")).lowerBound
        let body = String(playback[state...])
        #expect(body.contains("\"outputGain\": .number(PlaybackMute.outputGain(muted: player.isMuted, volume: player.volume))"))
        #expect(body.contains("\"output\": output.summary.json, \"players\": .array(all)"))
        #expect(body.contains("\"mixerVolume\": p.keeper.mixerVolume.map"))
        // The keeper's level is read back from the engine after it is set, not assumed.
        let keeper = try String(contentsOf: root.appendingPathComponent("Sources/SparkKit/Timeline/PlaybackOutputKeeper.swift"), encoding: .utf8)
        #expect(keeper.contains("let read = engine.mainMixerNode.outputVolume"))
    }
}
