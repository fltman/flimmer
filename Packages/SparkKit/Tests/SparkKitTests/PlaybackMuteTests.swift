import AVFoundation
import Foundation
import Testing
@testable import SparkKit

// A SILENT TRIAL RUN (Sources/SparkKit/Support/PlaybackMute.swift): the rule, and that no
// player in the app or the package is made, or unmuted, anywhere but through it.
@Suite struct PlaybackMuteTests {
    @Test func onlyADebugBuildWithTheArgumentIsSilent() {
        #expect(PlaybackMute.argument == "muteAllPlayback")
        for yes in ["YES", "yes", "true", "1"] as [Any] + [true, NSNumber(value: 1)] {
            #expect(PlaybackMute.isOn(arguments: ["muteAllPlayback": yes], debugBuild: true), "\(yes)")
            #expect(!PlaybackMute.isOn(arguments: ["muteAllPlayback": yes], debugBuild: false), "a Release build ignores it")
        }
        for no in ["NO", "0", "false", ""] as [Any] + [false, NSNumber(value: 0), 3.5 as Any, [1] as Any] where !(no is Double) {
            #expect(!PlaybackMute.isOn(arguments: ["muteAllPlayback": no], debugBuild: true), "\(no)")
        }
        #expect(!PlaybackMute.isOn(arguments: [:], debugBuild: true))
        #expect(!PlaybackMute.isOn(arguments: ["muteAllPlaybacks": "YES"], debugBuild: true))
        // The tests themselves are never run with the argument.
        #expect(!PlaybackMute.isOn)
    }

    @Test func aSilentRunMutesWhateverThePlayerIsAskedFor() {
        #expect(PlaybackMute.muted(false, silent: true) && PlaybackMute.muted(true, silent: true))
        #expect(!PlaybackMute.muted(false, silent: false) && PlaybackMute.muted(true, silent: false))
        // A player from the one factory starts as the rule says (here: not silent).
        #expect(!PlaybackMute.player(item: nil).isMuted)
    }

    /// The app's own alert sound: heard in an ordinary run, never in a silent one.
    @Test func aSilentRunDoesNotSoundTheAlert() {
        #expect(PlaybackMute.soundsAlert(silent: false) && !PlaybackMute.soundsAlert(silent: true))
        var sounded = 0
        #expect(PlaybackMute.alert(silent: false) { sounded += 1 })
        #expect(sounded == 1)
        #expect(!PlaybackMute.alert(silent: true) { sounded += 1 })
        #expect(sounded == 1, "a silent run makes no sound")
    }

    /// Every Swift file of the app and of the package: an `AVPlayer` is made only in
    /// PlaybackMute.swift, a player's `isMuted` is set only through `PlaybackMute.muted(`, and
    /// nothing else that sounds (another kind of player) has been added without this test
    /// being told. Comments do not count.
    @Test func noPlayerIsMadeOrUnmutedOutsideTheOnePlace() throws {
        var found: [String] = []
        var players = 0
        var alerts = 0
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for file in SourceCorpus.urls(under: folder) {
                let name = file.lastPathComponent
                for (index, raw) in try SourceCorpus.text(at: file).components(separatedBy: "\n").enumerated() {
                    let line = raw.components(separatedBy: "//")[0]
                    let place = "\(name):\(index + 1)"
                    if line.contains("PlaybackMute.player(") { players += 1 }
                    if line.contains("PlaybackMute.alert(") { alerts += 1 }
                    if name == "PlaybackMute.swift" { continue }
                    // The system's alert sound, in any of its spellings: only through `PlaybackMute.alert()`.
                    for beep in ["NSSound.beep(", "NSBeep(", "AudioServicesPlayAlertSound(", "kSystemSoundID_UserPreferredAlert"] where line.contains(beep) {
                        found.append("\(place): \(beep) outside PlaybackMute.alert()")
                    }
                    if line.contains("AVPlayer(") || line.contains("AVQueuePlayer(") { found.append("\(place): a player made outside PlaybackMute") }
                    if line.contains(".isMuted = "), !line.contains(".isMuted = PlaybackMute.muted(") { found.append("\(place): isMuted set outside PlaybackMute") }
                    // Other ways to sound: none are used today (the output keeper's engine plays
                    // silence at volume 0; the system's alert sound is checked above).
                    for other in ["AVAudioPlayer(", "AVAudioPlayerNode(", "NSSound(", "AVSpeechSynthesizer(", "AudioServicesPlaySystemSound(", "AVSampleBufferAudioRenderer("] where line.contains(other) {
                        found.append("\(place): \(other) is not covered by PlaybackMute")
                    }
                    if line.contains("AVAudioEngine("), name != "PlaybackOutputKeeper.swift" { found.append("\(place): an audio engine outside the output keeper") }
                }
            }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        // The package alone (no app beside it) has the timeline's two; with the app there are more.
        #expect(players >= 2)
        // With the app beside the package: its alerts (the canvas, the screenplay) go through the one place.
        if FileManager.default.fileExists(atPath: SourceCorpus.repo.appendingPathComponent("App/Sources").path) { #expect(alerts >= 4) }
    }
}
