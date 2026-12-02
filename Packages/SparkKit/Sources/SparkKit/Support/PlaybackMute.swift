import AVFoundation
import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// A SILENT TRIAL RUN: `-muteAllPlayback YES` (Debug builds only).
///
/// A look run plays the timeline, the lightbox and the canvas's sounds on a Mac where someone
/// may be sitting. With this launch argument the app's OWN output level is zero for everything
/// it plays; the system volume and the output device are never touched, and other apps sound
/// as before. A Release build ignores the argument.
///
/// ONE place, so that no player can be missed: every `AVPlayer` in the app and in SparkKit is
/// made by `PlaybackMute.player(…)` (which mutes it when the argument is on), and every later
/// change of a player's `isMuted` goes through `PlaybackMute.muted(_:)`. `PlaybackMuteTests`
/// reads the sources and fails on an `AVPlayer(` or an `.isMuted =` anywhere else. A muted
/// player is muted whatever its `volume` or its audio mix says, so the timeline's own levels
/// and fades (which set `volume`) need no change.
///
/// THE APP'S OWN ALERT SOUND goes the same way: `PlaybackMute.alert()` is the one place that
/// sounds the system's alert (a key that does nothing here, an edit in a read-only project),
/// and it says nothing in a silent run. `PlaybackMuteTests` fails on an `NSSound.beep()` or an
/// `NSBeep()` anywhere else. What AppKit sounds by itself (a key no view takes, a click
/// beside a sheet) is the system's and is not ours to silence: no system setting is touched.
public enum PlaybackMute {
    /// The launch argument's name (given as `-muteAllPlayback YES`).
    public static let argument = "muteAllPlayback"

    /// The rule, pure: on only in a Debug build, and only when the launch argument says yes
    /// (`arguments` is the process's argument domain: a value stored in the app's settings
    /// under the same name does not count, so a trial run cannot leave the app silent).
    public static func isOn(arguments: [String: Any], debugBuild: Bool) -> Bool {
        guard debugBuild, let value = arguments[argument] else { return false }
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["yes", "true", "1"].contains(text.lowercased()) }
        return false
    }

    /// Whether this run of the app is silent.
    public static let isOn: Bool = {
        #if DEBUG
        let debug = true
        #else
        let debug = false
        #endif
        return isOn(arguments: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain), debugBuild: debug)
    }()

    /// What a player's `isMuted` is set to when the app wants `wanted`.
    public static func muted(_ wanted: Bool, silent: Bool = isOn) -> Bool { silent || wanted }

    /// Whether the app's own alert sound is heard: not in a silent run.
    public static func soundsAlert(silent: Bool = isOn) -> Bool { !silent }

    /// THE way the app sounds the system's alert. `sound` is what makes the sound (the tests
    /// hand in their own, so that no test beeps).
    @discardableResult
    public static func alert(silent: Bool = isOn, sound: () -> Void = systemAlert) -> Bool {
        guard soundsAlert(silent: silent) else { return false }
        sound()
        return true
    }

    /// The system's alert sound, at the level the user has set for it.
    public static func systemAlert() {
        #if canImport(AppKit)
        NSSound.beep()
        #endif
    }

    /// THE way a player is made.
    public static func player(url: URL) -> AVPlayer { prepared(AVPlayer(url: url)) }
    public static func player(item: AVPlayerItem?) -> AVPlayer { prepared(AVPlayer(playerItem: item)) }

    private static func prepared(_ player: AVPlayer) -> AVPlayer {
        player.isMuted = muted(false)
        // An HDR film is shown in SDR the way the render makes it (`HDRVideo`): every player.
        let box = PlayerBox(player)
        Task { @MainActor in HDRVideo.prepare(box.player.currentItem) }
        made.add(player)
        return player
    }

    // MARK: What the app's own level leaves of each player

    /// Every player the app has made that is still alive (held weakly). Because `player(…)` is
    /// the one way a player is made, this is every `AVPlayer` in the app: the timeline's, the
    /// lightbox's, the canvas's sounds, the previews in the audio tools, the animatic's.
    private static let made = LivePlayers()

    public static var livePlayers: [AVPlayer] { made.all }

    /// What the app's own level leaves of a player's sound: nothing when it is muted, else its
    /// volume (0…1). This is the factor AVFoundation applies after the item's own audio mix; it
    /// is what the player is SET to, read back from the player, not a measurement of the device.
    public static func outputGain(muted: Bool, volume: Float) -> Double { muted ? 0 : Double(max(0, volume)) }

    /// One player's part of the read-out.
    public struct PlayerOutput: Equatable, Sendable {
        public var rate: Double
        public var muted: Bool
        public var volume: Double
        public var outputGain: Double
        /// Playing (rate above 0) with a gain above 0: the only players that can be heard.
        public var audible: Bool { rate > 0 && outputGain > 0 }

        public init(rate: Double, muted: Bool, volume: Double) {
            self.rate = rate; self.muted = muted; self.volume = volume
            outputGain = PlaybackMute.outputGain(muted: muted, volume: Float(volume))
        }
    }

    /// The whole app's output, summed up for a silent run: how many players there are, how many
    /// play, how many of those the app's own level lets through, and the highest gain among the
    /// playing ones. "0 left for the output device" is `audible == 0` and `maxOutputGain == 0`.
    public struct OutputSummary: Equatable, Sendable {
        public var silentRun: Bool
        public var players: Int
        public var playing: Int
        public var audible: Int
        public var maxOutputGain: Double

        public init(_ players: [PlayerOutput], silentRun: Bool) {
            self.silentRun = silentRun
            self.players = players.count
            let playing = players.filter { $0.rate > 0 }
            self.playing = playing.count
            audible = playing.filter(\.audible).count
            maxOutputGain = playing.map(\.outputGain).max() ?? 0
        }

        public var json: JSONValue {
            .object([
                "silentRun": .bool(silentRun), "players": .number(Double(players)), "playing": .number(Double(playing)),
                "audible": .number(Double(audible)), "maxOutputGain": .number(maxOutputGain),
                // Said in the answer itself, so that nobody reads it as more than it is.
                "measured": .bool(false),
                "basis": "each live AVPlayer's isMuted and volume, read back from the player; not a measurement of the output device",
            ])
        }
    }

    public static func output(of player: AVPlayer) -> PlayerOutput {
        PlayerOutput(rate: Double(player.rate), muted: player.isMuted, volume: Double(player.volume))
    }

    /// Every live player's output now, and the summary.
    public static func outputNow() -> (players: [PlayerOutput], summary: OutputSummary) {
        let players = livePlayers.map(output(of:))
        return (players, OutputSummary(players, silentRun: isOn))
    }
}

/// The players the app has made, held weakly.
final class LivePlayers: @unchecked Sendable {
    private let lock = NSLock()
    private let table = NSHashTable<AVPlayer>.weakObjects()
    func add(_ player: AVPlayer) { lock.withLock { table.add(player) } }
    var all: [AVPlayer] { lock.withLock { table.allObjects } }
}
