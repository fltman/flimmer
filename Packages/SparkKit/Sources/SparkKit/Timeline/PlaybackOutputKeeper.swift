import AVFoundation
import Foundation

/// Keeps the default audio output running while the timeline plays, by playing silence.
///
/// A player that starts when nothing else is sounding has to wake the output first. With a
/// Bluetooth output that took about a second in the running app (2026-11-16), at every cut
/// from one film to the next: the film before the cut is paused, the output stops at once,
/// and the film after it starts it again. While a player is busy with that, anything that
/// asks it something waits, the main thread included. With the output kept running from Play
/// to Stop no film has to wake it at a cut.
///
/// The silence is an `AVAudioEngine` with one source that renders nothing (it marks every
/// buffer as silence) into the main mixer, at volume 0: no file, no player, nothing that the
/// system lists as playing media, and the real players' level and timing are untouched (each
/// is its own client of the device). Only the output is touched: the engine's input node is
/// never asked for, so no microphone is opened and a Bluetooth headset is not put into its
/// call mode.
///
/// **It wakes the output at Play.** `start()` brings the engine up at once, whether the
/// output is running or asleep, so the device is already waking while the run's players
/// load. Waking a Bluetooth output takes 0.2–0.3 s; a film's clock is the device's, so with
/// a keeper that only joined an output the run's first sound had woken, the picture stood
/// 0.12–0.24 s at a start from pause on a sleeping Bluetooth output. Confirmed in the
/// running app 2026-11-16 (docs/DEVELOPMENT.md, "Uppmätt i den körande appen"): no clip
/// started more than a frame late. (An earlier measurement in which a clip came 42 ms late
/// had two test suites, each with an engine of its own, waking the output at the same time.)
///
/// It runs only between `start()` and `stop()`: a running output keeps the Mac from idle
/// sleep and a headset awake, so `TimelinePlayback` stops it at every stop (pause, the end of
/// the timeline, a closed window) and when it goes away. Everything here happens on a queue
/// of its own; `isRunning` is a stored value that never waits.
final class PlaybackOutputKeeper: Sendable {
    /// The engine and its state, used on `queue` only. Apart from the keeper so that the
    /// keeper's `deinit` can hand it a last `stop` without touching itself.
    private final class Core: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.brattoo.flimmer.playback-output", qos: .userInitiated)
        private var engine: AVAudioEngine?
        private var observer: NSObjectProtocol?
        private var wanted = false
        private let lock = NSLock()
        private var running = false
        private var startTime: Double?
        private var asked = false
        private var settled: Double?
        /// The engine's own output level as it was read back after it was set (0), or nil
        /// when there is no engine.
        private var level: Float?
        var mixerVolume: Float? { lock.withLock { level } }

        var isRunning: Bool { lock.withLock { running } }
        var lastStartTime: Double? { lock.withLock { startTime } }
        var settledAt: Double? { lock.withLock { settled } }

        /// What was last asked for is noted at once; the queue then does what is wanted when
        /// it gets there. A start that is overtaken by a stop while it waits its turn (Play
        /// and Pause in quick succession, the device still waking from the time before)
        /// never starts the output.
        func want(_ on: Bool) {
            lock.withLock { asked = on; if !on { settled = nil } }
            queue.async {
                self.wanted = self.lock.withLock { self.asked }
                if self.wanted { self.bringUp() } else { self.tearDown() }
            }
        }

        /// Starts the silence, which wakes the output when it sleeps. Returns when the
        /// output runs (a sleeping Bluetooth output: a few tenths of a second, on this queue).
        private func bringUp() {
            guard wanted else { return }
            // Already up (a stop that a new start overtook before it was acted on).
            guard engine == nil else { return settle() }
            let began = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            let engine = AVAudioEngine()
            let output = engine.outputNode.outputFormat(forBus: 0)
            // No output device (a headless machine): nothing to keep alive.
            guard output.sampleRate > 0, output.channelCount > 0,
                  let format = AVAudioFormat(standardFormatWithSampleRate: output.sampleRate, channels: min(2, output.channelCount)) else { return settle() }
            let silence = AVAudioSourceNode(format: format) { isSilence, _, _, buffers in
                isSilence.pointee = true
                for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                return noErr
            }
            engine.attach(silence)
            do {
                try engine.connectNode(silence, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: format)
                engine.mainMixerNode.outputVolume = 0
                try engine.start()
            } catch { return settle() }
            self.engine = engine
            // Read back from the engine, for the Debug read-out: what it IS, not what was asked.
            let read = engine.mainMixerNode.outputVolume
            lock.withLock { level = read }
            // The output device changed (another one was chosen, a headset went away): the
            // engine has stopped itself. Keep the new one alive instead.
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                guard let core = self else { return }
                core.queue.async {
                    guard core.engine != nil else { return }
                    core.tearDown()
                    core.bringUp()
                }
            }
            let took = CMClockGetTime(CMClockGetHostTimeClock()).seconds - began
            // (In one go: whoever sees it running also sees since when.)
            lock.withLock { running = true; startTime = took; if asked, settled == nil { settled = began + took } }
            // Stopped meanwhile: let it go again at once.
            if !lock.withLock({ asked }) { wanted = false; tearDown() }
        }

        /// The start that was asked for has been done: the output runs, or there is none to
        /// run (no device, or it would not start). Not noted for a start that a stop has
        /// overtaken.
        private func settle() {
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            lock.withLock { if asked, settled == nil { settled = now } }
        }

        private func tearDown() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            lock.withLock { running = false; settled = nil; level = nil }
            engine?.stop()
            engine = nil
        }
    }

    private let core = Core()

    init() {}

    deinit { core.want(false) }

    /// The output is running because of this keeper. A stored value: it never waits.
    var isRunning: Bool { core.isRunning }

    /// The level of the engine that plays the silence, read back from it (0), or nil when it
    /// is not running. The engine's one source renders silence whatever this is.
    var mixerVolume: Float? { core.mixerVolume }

    /// How long the last start took, in seconds (waking the output when it slept); nil before one.
    var lastStartTime: Double? { core.lastStartTime }

    /// The host time at which the start last asked for was done: from then the output runs
    /// (it is awake), or it is known that there is none to wake. Nil before that, while the
    /// output is still waking, and after a stop. A stored value: it never waits.
    var settledAt: Double? { core.settledAt }

    /// Asks for the silence, waking the output (returns at once; `isRunning` says when it
    /// is on).
    func start() { core.want(true) }

    /// Stops it and lets the output go.
    func stop() { core.want(false) }

    /// Waits until everything asked of the keeper so far has been done (tests).
    func settle() { core.queue.sync {} }
}
