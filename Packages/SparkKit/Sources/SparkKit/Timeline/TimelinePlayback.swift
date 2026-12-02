import AVFoundation
import Foundation

/// Drives the playhead and plays audio clips (and the preview video) in sync.
///
/// **Level.** Each audio clip has its own player. Its level is the render's envelope, sample
/// for sample: `TimelineMix.ramps` (fades fitted into the clip, clip volume × track volume) as
/// volume ramps on the player item's audio mix (`PreviewAudioMix`), and the item stops exactly
/// at the trim end (`forwardPlaybackEndTime`). Until the item's audio track has loaded the
/// timer sets the player's volume instead. `PreviewRenderParityTests` renders the same ramps
/// offline and compares them with the server render's filter graph.
///
/// **Time.** The playhead is the host clock: `origin` at `hostBegan`. Every clip is started
/// with `setRate(_:time:atHostTime:)`, which tells its player which moment of the file belongs
/// to which moment of the host clock, so a clip sounds where the playhead is however long the
/// player took to get going. (Seeking and then calling `play()` starts the file from the seek
/// point whenever the player is ready, 70–115 ms behind the playhead when measured, and a clip
/// that was put back in step by seeking again fell just as far behind again.) A clip that is
/// not ready when its moment comes joins in step, without its first milliseconds. The clock
/// itself starts when the clips under the playhead are ready to play, so their first sound is
/// not lost. A clip is not ready before the audio output is awake, so the clock waits for the
/// output too (`clockMayStart`): on a Bluetooth output that was asleep, Play answers about a
/// quarter of a second later when a clip is under the playhead. In step goes before fast.
/// `PreviewRealtimeTests` measures all of this in real time.
///
/// **Cuts.** Three things keep a cut from one film to the next from holding anything up
/// (before them the whole window stood still for about a second at such a cut with a
/// Bluetooth output):
/// - the audio output is woken at Play and kept running until Stop
///   (`PlaybackOutputKeeper`), so the film after a cut does not have to wake it, and the
///   film under the playhead at Play does not wait long for it;
/// - the next film is loaded and parked on its first frame a few seconds before its cut
///   (`prepareNext`), muted and standing still, so the cut is a start of a player that is
///   ready. At most one film is prepared besides the one that shows;
/// - the main thread never asks a player where it is. What a tick needs is kept beside the
///   player (`Film`, `Playing`): whether its item is ready and its clock are pushed by
///   observers, the frame a film stands on is the one it was parked on, and a running
///   player's time is read from its item's clock, which does not wait for a busy player.
@MainActor
public final class TimelinePlayback {
    /// A film or sound of the window's own server (`mediaServer`) that fails (block 403→404): the
    /// window's `ProjectAccess` is told (`mediaNotFound`, which probes the project), once per item.
    public var onMediaFailed: (@MainActor () -> Void)?
    public var mediaServer: URL?
    private var accessWatches: [PlayerAccessWatch] = []

    private func watchAccess(_ item: AVPlayerItem?, _ url: URL) {
        guard let item, let onMediaFailed, PlayerAccessWatch.isOwn(url, server: mediaServer) else { return }
        accessWatches.removeAll { $0.isDone }
        accessWatches.append(PlayerAccessWatch(item: item, url: url, server: mediaServer, report: onMediaFailed))
    }

    public init() {
        #if DEBUG
        Self.debugInstances.append(DebugWeak(self))
        #endif
    }

    @MainActor private final class Playing {
        let player: AVPlayer
        let entry: TimelineLayout.AudioEntry
        /// Where in the file the clip starts in this run (its trim start, or further in when
        /// the run starts inside the clip), and how long after the run's start.
        let first: Double
        let delay: Double
        /// The item's audio mix carries the envelope (the player's own volume stays 1).
        var ramped = false
        /// The player has been told when to play, and the host time it was last told.
        var scheduled = false
        var scheduledAt = 0.0
        /// Its item is ready to play, and the item's clock: pushed by an observer, so a
        /// tick never asks the player.
        var ready = false
        var timebase: CMTimebase?
        var readiness: NSKeyValueObservation?
        /// Past its end and paused.
        var ended = false
        init(player: AVPlayer, entry: TimelineLayout.AudioEntry, first: Double, delay: Double) {
            self.player = player; self.entry = entry; self.first = first; self.delay = delay
        }
    }

    /// One film of the preview, and what is known about it without asking its player.
    @MainActor private final class Film {
        let url: URL
        let player: AVPlayer
        var ready = false
        var timebase: CMTimebase?
        /// The frame it stands on, in seconds: 0 for a new film, then the target of its last
        /// exact seek. Nil when that is not known (a seek is on its way, or it has played):
        /// then its clock says where it is.
        var standing: Double? = 0
        /// Seeks on their way are counted by number: only the last one's end counts.
        var seek = 0
        var seeking = false
        /// The last thing it was told was to play.
        var asked = false
        /// Its rate as last reported by the player.
        var rate: Float = 0
        var muted = false
        var prerolled = false
        var observers: [NSKeyValueObservation] = []
        init(url: URL, player: AVPlayer) { self.url = url; self.player = player }
    }

    private var timer: Timer?
    private var starter: DispatchSourceTimer?
    private var audioPlayers: [Playing] = []
    /// The film in the preview; the film that comes next, loaded and parked before its cut;
    /// and the film of the last cut, until the picture has left it. Never more than two of
    /// the three at once (`prepareNext` waits for the retired one to be let go).
    private var video: Film?
    private var prepared: Film?
    private var retired: Film?
    /// The films of the timeline being played, when the caller gave them.
    private var films: [FilmCue]?
    private let keeper = PlaybackOutputKeeper()
    /// The video player has been told when to play (in this run), and the host time it was
    /// told to start at.
    private var videoScheduled = false
    private var videoScheduledAt = 0.0
    /// The host time the film's clock was last seen running.
    private var videoRanAt = 0.0
    /// A run is on (between `play` and `stop`), and the host time at which the playhead was
    /// at `origin`: nil while the run waits for its first clips to be ready.
    private var running = false
    private var hostBegan: Double?
    private var origin = 0.0
    /// The playhead as last handed to `tick`: what the view's video offset was computed from.
    private var lastTick = 0.0
    /// Track mute, solo and volume and the clips' own mutes (preview only).
    private var mix = TimelineMix(tracks: [])
    /// Bumped by `play`/`stop`, so a mix that loads late never lands on a newer run.
    private var generation = 0

    /// Seconds a playing clip or the picture may be from the playhead before it is put back
    /// in step: one frame at 24 fps. Scheduled starts keep them well inside it; this catches a
    /// stall.
    public static let driftTolerance = 1.0 / 24
    /// How far ahead a start is scheduled, so the player has the moment in front of it.
    static let startLead = 0.03
    /// A player that was just told when to play is not told again for this long: it gets the
    /// time to act on it. And a film whose clock has stopped (it is buffering) is left alone for
    /// `stallPatience` before it is started again.
    static let settleTime = 0.25
    static let stallPatience = 1.0
    /// The longest the playhead waits for the clips under it to be ready, counted from when
    /// the audio output is awake. A clip that is still not ready joins in step when it is,
    /// without what has passed.
    static let startTimeout = 0.25
    /// The longest the playhead waits for the audio output to wake. (AirPods that were asleep:
    /// 0.17–0.38 s in the measured starts from pause, up to 1.1 s at cuts before the output
    /// was kept awake.)
    static let wakeTimeout = 2.0
    /// Clips starting within this of the run's start count as under the playhead.
    static let startWindow = 0.25
    /// How long before its cut the next film is loaded and parked.
    static let prepareLead = 3.0
    /// How long after a cut the film before it keeps its item: until the picture has moved
    /// to the new film.
    static let retireAfter = 0.15

    private static func hostNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }

    /// Starts a run at `start`. `films` are the stretches of the timeline that show a film
    /// (`TimelineLayout.filmCues`): with them the next film is prepared before its cut and a
    /// film is stopped when its stretch ends; without them the preview still plays, and each
    /// film is loaded when the preview first asks for it.
    public func play(from start: Double, layout: TimelineLayout, mix: TimelineMix, films: [FilmCue]? = nil,
                     resolveURL: (String) -> URL?, tick: @escaping @MainActor (Double) -> Void) {
        #if DEBUG
        // The Play command: taken before anything is stopped or loaded, so that whatever
        // holds the main thread from here to the run's first tick shows as a gap.
        let commanded = Self.hostNow()
        #endif
        stop()
        #if DEBUG
        debugWatch.play(at: commanded)
        #endif
        running = true
        hostBegan = nil
        origin = start
        lastTick = start
        videoShift = nil
        self.mix = mix
        self.films = films
        let run = generation
        // The output starts waking now, while the players load, and no later player has to
        // wake it.
        keeper.start()
        // The film under the playhead, if the preview is not showing it yet (a click in the
        // ruler into another film while playing): loaded from here, a moment before the
        // preview asks for it.
        if let cue = films?.cue(at: start), video?.url != cue.url { prepare(cue.url, at: cue.filmTime(at: start)) }
        #if DEBUG
        debugNote("play from \(start)", at: commanded)
        #endif
        for entry in layout.audio where entry.end > start {
            guard let url = resolveURL(entry.track.url) else { continue }
            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            watchAccess(item, url)
            // Exactly the trim, as the render's atrim: no sound past the clip's end.
            item.forwardPlaybackEndTime = Self.time(entry.track.trimEnd)
            let player = PlaybackMute.player(item: item)
            #if DEBUG
            debugTrack(player, "audio \(entry.track.originalName)")
            #endif
            // Needed for a start at a given host time; the files are short and local to the server.
            player.automaticallyWaitsToMinimizeStalling = false
            player.isMuted = PlaybackMute.muted(!mix.isAudible(entry.track))
            player.volume = Float(mix.gain(entry.track, at: max(0, start - entry.start)))
            let (first, delay) = Self.clipStart(of: entry, runFrom: start)
            // Ready at its first sample while it waits for its moment.
            player.seek(to: Self.time(first), toleranceBefore: .zero, toleranceAfter: .zero)
            let playing = Playing(player: player, entry: entry, first: first, delay: delay)
            // Ready, and the item's clock: read where the change is reported (not on the main
            // thread) and handed over, so that no tick has to ask the player.
            playing.readiness = item.observe(\.status, options: [.initial, .new]) { [weak self, weak playing] item, _ in
                let ready = item.status == .readyToPlay
                let timebase = ready ? item.timebase : nil
                Task { @MainActor in
                    guard let playing else { return }
                    playing.ready = ready
                    if let timebase { playing.timebase = timebase }
                    // Ready after the clock has started: told when to play at once, not at
                    // the next tick (up to 33 ms later, all of it lost from a clip's head).
                    if ready, !playing.scheduled, let self, self.generation == run, self.hostBegan != nil { self.schedule(playing) }
                }
            }
            audioPlayers.append(playing)
            let tap = tapFactory?(entry)
            Task { [weak self] in
                guard let audioMix = await PreviewAudioMix.itemMix(for: entry.track, mix: mix, asset: asset, tap: tap),
                      let self, self.generation == run else { return }
                item.audioMix = audioMix
                player.volume = 1
                playing.ramped = true
            }
        }
        // The clock starts when the clips under the playhead can play (or have had their chance).
        let asked = Self.hostNow()
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == run, self.hostBegan == nil else { return }
                let first = self.audioPlayers.filter { $0.delay <= Self.startWindow }
                let now = Self.hostNow()
                guard Self.clockMayStart(ready: first.allSatisfy(\.ready) && self.filmIsReady(at: start), waited: now - asked,
                                         outputAwakeFor: self.keeper.settledAt.map { now - $0 }) else { return }
                #if DEBUG
                if !(first.allSatisfy(\.ready) && self.filmIsReady(at: start)) {
                    self.debugNote("the clock stops waiting: \(first.filter { !$0.ready }.count) clip(s) under the playhead not ready, film ready: \(self.filmIsReady(at: start)), output awake: \(self.keeper.settledAt != nil)")
                }
                #endif
                self.begin()
            }
        }
        starter = source
        source.resume()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                #if DEBUG
                // Every firing is watched, also those before the clock has started (which
                // have nothing else to do): a main thread held at the start shows there.
                let began = Self.hostNow()
                if let gap = self.debugWatch.fired(at: began, playhead: self.now, clockStarted: self.hostBegan != nil) { self.debugNote(gap) }
                defer { if let long = self.debugWatch.done(at: Self.hostNow(), began: began, playhead: self.lastTick) { self.debugNote(long) } }
                #endif
                guard self.hostBegan != nil else { return }
                let t = self.now
                self.keepInStep(at: t)
                self.keepFilms(at: t)
                self.lastTick = t
                tick(t)
            }
        }
    }

    /// Starts the clock a moment from now and tells every ready clip when to play.
    private func begin() {
        starter?.cancel()
        starter = nil
        hostBegan = Self.hostNow() + Self.startLead
        #if DEBUG
        debugNote("clock starts (output kept alive: \(keeper.isRunning)\(keeper.lastStartTime.map { ", it took \(Int($0 * 1000)) ms to start" } ?? ""))")
        #endif
        for clip in audioPlayers { schedule(clip) }
        stepVideo()
    }

    /// The playhead: `origin` until the clock starts, then the host clock.
    private var now: Double {
        guard let hostBegan else { return origin }
        return origin + max(0, Self.hostNow() - hostBegan)
    }

    /// Tells the clip's player which moment of the file plays at which host time: its first
    /// sample at its place on the timeline or, when that moment has passed (the player was
    /// not ready, or it stalled), the sample that belongs to a moment from now.
    private func schedule(_ clip: Playing) {
        guard let hostBegan, clip.ready else { return }
        let start = Self.startPoint(first: clip.first, due: hostBegan + clip.delay, earliest: Self.hostNow() + Self.startLead)
        clip.scheduled = true
        clip.scheduledAt = Self.hostNow()
        guard start.item < clip.entry.track.trimEnd else { return }
        timed("an audio clip's start") { clip.player.setRate(1, time: Self.time(start.item), atHostTime: Self.time(start.host)) }
    }

    /// Whether the clock may start: the clips under the playhead and the film are `ready`,
    /// or they have had their chance.
    ///
    /// Their chance is `startTimeout` from when the audio output is awake (`outputAwakeFor`:
    /// for how long it has been, nil while it is still waking), not from the Play command: a
    /// clip's player does not report ready before the output runs. Measured 2026-11-16 on
    /// AirPods that were asleep: ready 50–95 ms after the output was running, which was
    /// 0.17–0.26 s after Play. With a quarter of a second counted from Play the clock gave
    /// up in the starts where the wake took 0.2 s or more, and the clip under the playhead
    /// then joined 37–97 ms late (4 of 12 such starts). An output that does not wake at all
    /// is given `wakeTimeout`, so Play never waits longer than that and `startTimeout`.
    static func clockMayStart(ready: Bool, waited: Double, outputAwakeFor: Double?) -> Bool {
        if ready { return true }
        guard let outputAwakeFor else { return waited >= wakeTimeout }
        return min(waited, outputAwakeFor) >= startTimeout
    }

    /// Where in its file a clip begins in a run that starts at `start` (its trim start, or
    /// as far into the clip as the run starts), and how long after the run's start.
    static func clipStart(of entry: TimelineLayout.AudioEntry, runFrom start: Double) -> (first: Double, delay: Double) {
        (entry.track.startTime + max(0, start - entry.start), max(0, entry.start - start))
    }

    /// Where in the file, and at which host time, a clip is started: its first moment `first`
    /// when it is due, or, when that is sooner than `earliest` (already past, or too close for
    /// the player), the moment that belongs to `earliest`. Either way the file's time minus
    /// the host's is the same, so the clip is in step with the playhead.
    static func startPoint(first: Double, due: Double, earliest: Double) -> (item: Double, host: Double) {
        due >= earliest ? (first, due) : (first + (earliest - due), earliest)
    }

    /// The host time at which the playhead reaches the frame a film stands on: now, plus how
    /// far that frame is ahead of where the film should be (`target`). Before `host`: the film
    /// is behind.
    static func videoDue(standingAt frame: Double, target: Double, host: Double) -> Double {
        host + (frame - target)
    }

    /// Whether a film due at `due` can be started on the frame it stands on: not more than
    /// `videoLateStart` late (it catches up) and not more than a second early.
    static func canStartVideo(due: Double, host: Double) -> Bool {
        due >= host - videoLateStart && due < host + 1
    }

    /// Clips that became ready late are started in step, clips past their end stop, clips
    /// whose audio mix has not loaded get their volume with fades from here, and a clip that
    /// has fallen out of step (a stall) is scheduled again.
    private func keepInStep(at t: Double) {
        for clip in audioPlayers {
            let (player, entry) = (clip.player, clip.entry)
            if t > entry.end {
                if !clip.ended { clip.ended = true; timed("an audio clip's pause") { player.pause() } }
                continue
            }
            if !clip.scheduled { schedule(clip) }
            guard t >= entry.start else { continue }
            if !clip.ramped { player.volume = Float(mix.gain(entry.track, at: t - entry.start)) }
            // The clip's place is read from its item's clock, never from the player: a player
            // that is busy (starting its sound) keeps whoever asks it waiting.
            guard clip.scheduled, clip.ready, let timebase = clip.timebase, CMTimebaseGetRate(timebase) != 0 else { continue }
            let expected = entry.track.startTime + (t - entry.start)
            if abs(CMTimebaseGetTime(timebase).seconds - expected) > Self.driftTolerance,
               Self.hostNow() - clip.scheduledAt >= Self.settleTime { schedule(clip) }
        }
    }

    /// Mute, solo or volume changed while playing: applies at once (a track's volume through
    /// new ramps on the clips' audio mixes).
    public func setMix(_ mix: TimelineMix) {
        let volumesChanged = mix.tracks.mapValues(\.volume) != self.mix.tracks.mapValues(\.volume)
        self.mix = mix
        let run = generation
        for clip in audioPlayers {
            clip.player.isMuted = PlaybackMute.muted(!mix.isAudible(clip.entry.track))
            guard volumesChanged, clip.ramped, let item = clip.player.currentItem else { continue }
            let track = clip.entry.track
            let tap = tapFactory?(clip.entry)
            Task { [weak self] in
                guard let audioMix = await PreviewAudioMix.itemMix(for: track, mix: mix, asset: item.asset, tap: tap),
                      let self, self.generation == run else { return }
                item.audioMix = audioMix
            }
        }
    }

    public func setVideoMuted(_ muted: Bool) { if let video { mute(video, muted) } }

    private func mute(_ film: Film, _ muted: Bool) {
        guard film.muted != muted else { return }
        film.muted = muted
        film.player.isMuted = PlaybackMute.muted(muted)
    }

    public func stop() {
        #if DEBUG
        if running { debugNote("stop at \(now)") }
        debugStopped = Self.hostNow()
        debugWatch.stop()
        #endif
        generation += 1
        running = false
        hostBegan = nil
        timer?.invalidate()
        timer = nil
        starter?.cancel()
        starter = nil
        audioPlayers.forEach { $0.readiness?.invalidate(); $0.player.pause() }
        audioPlayers = []
        if let video { timed("the film's pause at a stop") { video.player.pause() }; video.asked = false }
        videoScheduled = false
        // Until the preview asks again, the film stands still.
        videoMayPlay = false
        // Nothing is kept for a run that is over: not the film that was waiting for its cut,
        // and not the output (a running output keeps the Mac awake and a headset on).
        discardPrepared()
        letGo(retired); retired = nil
        films = nil
        keeper.stop()
    }

    /// A player for the clip's video, kept in step with the playhead. Its own sound plays
    /// unless `muted` (the timeline's switch for sound in video takes).
    ///
    /// The preview asks on every move of the playhead, with `offset` = where in the film the
    /// playhead it last got is. While a run is on, the film is started against the host clock
    /// like the audio clips, and put back when it is more than a frame out; a film that is
    /// still loading shows a frame and joins when it can (`stepVideo`). At a cut the film that
    /// was prepared for it is the one handed out.
    public func videoPlayer(for url: URL, at offset: Double, playing: Bool, muted: Bool) -> AVPlayer {
        if video?.url != url { show(url) }
        let film = video!
        mute(film, muted)
        videoMayPlay = playing
        guard playing, running else {
            // Paused (or played without a run): show the frame at the playhead.
            videoScheduled = false
            videoShift = nil
            if !playing || abs(position(of: film) - offset) > 0.3 { seek(film, to: offset) }
            if playing {
                if !film.asked { film.asked = true; film.standing = nil; timed("the film's play") { film.player.play() } }
            } else {
                pause(film)
            }
            return film.player
        }
        // The view's offset belongs to the playhead of the last tick.
        videoShift = offset - lastTick
        stepVideo()
        return film.player
    }

    /// The film that is loaded and waiting for the next cut, if any: for the preview, which
    /// gives it a layer under the picture (`PicturePlayerView.nextPlayer`) so that its first
    /// frame is there at the cut. It stands still and is muted until the preview asks for
    /// it as its own (`videoPlayer(for:at:playing:muted:)`).
    public var preparedPlayer: AVPlayer? { prepared?.player }

    // MARK: Films

    /// A film's player, with the observers that push what the main thread needs to know.
    private func makeFilm(_ url: URL, for what: String) -> Film {
        #if DEBUG
        let asked = Self.hostNow()
        #endif
        let player = PlaybackMute.player(url: url)
        player.automaticallyWaitsToMinimizeStalling = false
        let film = Film(url: url, player: player)
        watchAccess(player.currentItem, url)
        filmItems.append(WeakItem(player.currentItem))
        #if DEBUG
        debugTrack(player, "video \(url.lastPathComponent)")
        debugNote("film \(url.lastPathComponent) \(what) (player made in \(Int((Self.hostNow() - asked) * 1000)) ms) at \(now)")
        #endif
        if let item = player.currentItem, let tap = filmTapFactory?(url) {
            Task {
                guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
                let input = AVMutableAudioMixInputParameters(track: track)
                input.audioTapProcessor = tap.tap
                let audioMix = AVMutableAudioMix()
                audioMix.inputParameters = [input]
                item.audioMix = audioMix
            }
        }
        if let item = player.currentItem {
            // Ready, and its clock: read where the change is reported (not on the main
            // thread), handed over. A film that was loading starts the moment it can play.
            film.observers.append(item.observe(\.status, options: [.initial, .new]) { [weak self, weak film] item, _ in
                let ready = item.status == .readyToPlay
                let timebase = ready ? item.timebase : nil
                Task { @MainActor in
                    guard let self, let film else { return }
                    film.ready = ready
                    if let timebase { film.timebase = timebase }
                    if film === self.video { self.stepVideo() } else { self.preroll(film) }
                }
            })
        }
        // Nothing but a run may start a film. The moment is taken where the rate changes.
        //
        // This runs inside the call that changes the rate, on its thread: for a film's start
        // that is the main thread, in `setRate(_:time:atHostTime:)`. It must do next to
        // nothing there. (Until 2026-11-16 the debug build looked the whole call stack's
        // names up here, `Thread.callStackSymbols`, to see whether AVKit had started the
        // film. That is a search of every loaded library's symbol table: 20–40 ms each time,
        // 774 ms at the first Play after launch and 354 ms once later, all of it noted as
        // "the film's start kept the main thread".) The debug build now takes the return
        // addresses only, and their names are looked up later, off the main thread.
        film.observers.append(player.observe(\.rate, options: [.new]) { [weak self, weak film] player, change in
            let (rate, at) = (change.newValue ?? player.rate, CMClockGetTime(CMClockGetHostTimeClock()).seconds)
            #if DEBUG
            let stack = rate != 0 ? Thread.callStackReturnAddresses.map(\.uintValue) : []
            #else
            let stack: [UInt] = []
            #endif
            Task { @MainActor in
                guard let self, let film else { return }
                film.rate = rate
                guard rate != 0 else { return }
                self.hold(film, startedAt: at, stack: stack)
            }
        })
        return film
    }

    /// The preview shows another film: the one prepared for this cut if there is one, else a
    /// new one. The film it showed is paused and let go a moment later.
    private func show(_ url: URL) {
        let old = video
        if let old { pause(old) }
        if let ready = prepared, ready.url == url {
            prepared = nil
            video = ready
            #if DEBUG
            debugNote("film \(url.lastPathComponent) was prepared (ready: \(ready.ready), parked: \(!ready.seeking), prerolled: \(ready.prerolled)) at \(now)")
            #endif
        } else {
            // Not the film that was prepared (the playhead was moved somewhere else).
            discardPrepared()
            video = makeFilm(url, for: "for the preview")
        }
        videoScheduled = false
        videoSeekLead = Self.videoSeekLead
        retire(old)
    }

    /// The film of the cut just made keeps its item until the picture has moved to the new
    /// film (a display update or two), then lets it go: its buffers are not kept.
    private func retire(_ film: Film?) {
        letGo(retired)
        retired = film
        guard let film else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retireAfter) { [weak self] in
            guard let self, self.retired === film else { return }
            self.letGo(film)
            self.retired = nil
        }
    }

    private func letGo(_ film: Film?) {
        guard let film else { return }
        film.observers.forEach { $0.invalidate() }
        film.observers = []
        timed("letting a film's item go") { film.player.replaceCurrentItem(with: nil) }
    }

    private func discardPrepared() {
        guard let film = prepared else { return }
        prepared = nil
        timed("a prepared film's pause") { film.player.pause() }
        letGo(film)
    }

    /// Loads a film that is not showing yet and parks it on the frame it will start from:
    /// muted and standing still, so nothing of it is heard or seen before its cut.
    private func prepare(_ url: URL, at offset: Double) {
        discardPrepared()
        let film = makeFilm(url, for: "prepared for its cut")
        film.muted = true
        film.player.isMuted = PlaybackMute.muted(true)
        prepared = film
        if offset > 0 { seek(film, to: offset) }
    }

    /// Fills a prepared film's buffers for a start at normal speed, once it is ready and
    /// stands where it will start.
    private func preroll(_ film: Film) {
        guard film === prepared, film.ready, !film.seeking, !film.prerolled, !film.asked,
              film.player.status == .readyToPlay else { return }
        film.prerolled = true
        timed("a prepared film's preroll") { film.player.preroll(atRate: 1) { _ in } }
    }

    /// Whether the film under `time` can start with the clock: loaded, and parked.
    private func filmIsReady(at time: Double) -> Bool {
        guard let cue = films?.cue(at: time) else { return true }
        guard let film = [video, prepared].compactMap({ $0 }).first(where: { $0.url == cue.url }) else { return false }
        return film.ready && !film.seeking
    }

    /// On every tick of a run that knows its films: a film whose stretch has ended is
    /// stopped (nothing else stops it when a still follows: the preview only asks for
    /// films), and the film of the next cut is prepared when the cut is near.
    private func keepFilms(at t: Double) {
        _ = filmItemsAlive
        guard running, let films else { return }
        let under = films.cue(at: t)
        if let video, video.asked, under?.url != video.url {
            pause(video)
            videoScheduled = false
        }
        // One at a time: the film of the last cut is let go first, and the film under the
        // playhead is the one that shows (right at a cut the preview has not asked yet, and
        // the film prepared for that cut is still waiting to be taken).
        guard retired == nil, under == nil || under?.url == video?.url,
              let next = films.next(after: t, showing: under?.url), next.start - t <= Self.prepareLead,
              next.url != video?.url, prepared?.url != next.url else { return }
        prepare(next.url, at: next.offset)
    }

    /// Where a film is, in seconds, without asking its player (which keeps the caller waiting
    /// while it is busy): the frame it was parked on, or what its item's clock says.
    private func position(of film: Film) -> Double {
        if let standing = film.standing { return standing }
        if let timebase = film.timebase { return CMTimebaseGetTime(timebase).seconds }
        return 0
    }

    private func pause(_ film: Film) {
        guard film.asked || film.rate != 0 else { return }
        film.asked = false
        timed("a film's pause") { film.player.pause() }
    }

    /// A film's player started, and it should not have: the film in the preview while no run
    /// is on and the preview is paused, or a film that is not showing at all. It is stopped.
    ///
    /// A stop that comes while the player is still acting on its start (a film told to start
    /// a moment ago, its sound not going yet) pauses it, and the player can report its rate
    /// as 1 again afterwards, when the start it was working on is done: seen in the running
    /// app 2026-11-16 at 3 of 41 pauses, 39–416 ms after the stop, each time a pause within
    /// 0.2 s of the film's start with a Bluetooth output. Nothing here starts the film then,
    /// so whatever did is undone.
    private func hold(_ film: Film, startedAt at: Double, stack: [UInt]) {
        if film === video {
            #if DEBUG
            // Started after the last stop (and not by a run since): by someone else.
            let stray = !running && at > debugStopped
            if stray { debugNote("FILM STARTED WITHOUT A RUN (rate \(film.rate)) \(Int((at - debugStopped) * 1000)) ms after the stop", at: at) }
            // Whether AVKit did it: the names behind the addresses, looked up off the main thread.
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard Self.cameThroughAVKit(stack) else { return }
                Task { @MainActor in self?.debugNote(stray ? "the film that started without a run was started by AVKit" : "film started by AVKit during a run", at: at) }
            }
            #endif
            guard !running, !videoMayPlay else { return }
        } else {
            #if DEBUG
            debugNote("A FILM THAT IS NOT SHOWING STARTED (\(film === prepared ? "prepared" : "let go"), rate \(film.rate))", at: at)
            #endif
        }
        film.asked = false
        timed("a film's pause (held)") { film.player.pause() }
        #if DEBUG
        debugNote("film held: its player started without a run and was paused again")
        #endif
    }

    #if DEBUG
    /// Whether a call stack (return addresses) passes through AVKit's player controller. A
    /// search of the loaded libraries' symbol tables: slow, never on the main thread.
    nonisolated static func cameThroughAVKit(_ stack: [UInt]) -> Bool {
        stack.contains { address in
            var info = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_sname else { return false }
            return String(cString: name).contains("AVPlayerController")
        }
    }
    #endif

    /// Film time minus playhead for the film in the preview, from the view's last call in
    /// this run; nil until it has asked.
    private var videoShift: Double?
    /// What the preview last asked for: a playing picture, or a paused one.
    private var videoMayPlay = false
    private var videoSeekLead = TimelinePlayback.videoSeekLead
    /// How far ahead of the playhead a film that has to jump is parked, to begin with.
    static let videoSeekLead = 0.1
    /// A film may be this late for its moment and still be started at it: the player catches
    /// up to the playhead by itself. (A film that was loading at a cut is late by its loading
    /// time; parking it ahead instead would only keep the picture standing still longer.)
    static let videoLateStart = 0.5

    /// Starts the film in step with the playhead, or brings it back in step.
    ///
    /// A film is never started "from here, now": it is parked on a frame (an exact seek) and
    /// told at which host time that frame is due, without a new seek (`time: .invalid`), so
    /// nothing is rounded to a frame boundary on the way. Standing where the playhead is, it
    /// starts with the clock; a little behind (a cut, where the preview asks a tick after the
    /// playhead passed it), it starts at once and catches up. Far from the playhead (the
    /// playhead was moved, a long stall), it is first parked a little ahead and waits there
    /// for the playhead.
    ///
    /// Nothing here asks the player anything: see `position(of:)`.
    private func stepVideo() {
        guard running, let videoShift, let film = video else { return }
        let host = Self.hostNow()
        #if DEBUG
        if !videoScheduled, hostBegan != nil, film.seeking || !film.ready {
            debugNote("film cannot be started yet (\(film.seeking ? "a seek is on its way" : "not ready")), playhead \(now)")
        }
        #endif
        if let hostBegan {
            // Where the film should be now (before the clock's start: on its way to the origin).
            let target = origin + (host - hostBegan) + videoShift
            if videoScheduled {
                let clockRuns = film.timebase.map { CMTimebaseGetRate($0) != 0 } ?? false
                if clockRuns { videoRanAt = host }
                // In step, or still acting on its start, or buffering: leave it.
                if clockRuns ? abs(position(of: film) - target) <= Self.driftTolerance || host < videoScheduledAt + Self.settleTime
                             : host < max(videoScheduledAt, videoRanAt) + Self.stallPatience { return }
                videoScheduled = false
            }
            pause(film)
            guard !film.seeking else { return }
            // The host time at which the playhead reaches the frame the film stands on.
            let standing = position(of: film)
            let due = Self.videoDue(standingAt: standing, target: target, host: host)
            if Self.canStartVideo(due: due, host: host) {
                // (Before it is ready the player refuses a start at a host time.)
                guard film.ready else { return }
                film.asked = true
                film.standing = nil
                timed("the film's start") { film.player.setRate(1, time: .invalid, atHostTime: Self.time(due)) }
                #if DEBUG
                debugNote("film told to start \(Int((due - host) * 1000)) ms from now, standing at \(standing), playhead \(now)")
                #endif
                videoScheduled = true
                videoScheduledAt = max(due, host)
                videoSeekLead = Self.videoSeekLead
            } else {
                #if DEBUG
                debugNote("film parked at \(target + videoSeekLead) (was at \(standing), due \(Int((due - host) * 1000)) ms from now), playhead \(now)")
                #endif
                seek(film, to: target + videoSeekLead)
                videoSeekLead = min(videoSeekLead * 2, 1)
            }
        } else if !film.seeking, abs(position(of: film) - (origin + videoShift)) > 0.002 {
            // The clock has not started: the frame at the playhead, standing still.
            pause(film)
            #if DEBUG
            debugNote("film put on the playhead's frame before the clock starts: \(origin + videoShift)")
            #endif
            seek(film, to: origin + videoShift)
        }
    }

    /// An exact seek. When it is done the film stands on that frame, which is then known
    /// without asking the player; the film in the preview goes on from there (`stepVideo`),
    /// a prepared one fills its buffers.
    private func seek(_ film: Film, to time: Double) {
        film.seek += 1
        let (number, target) = (film.seek, Self.filmTime(time))
        film.seeking = true
        film.standing = nil
        film.prerolled = false
        timed("a film's seek") {
            film.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak film] finished in
                Task { @MainActor in
                    // Only the last seek's end says where the film stands.
                    guard let self, let film, film.seek == number else { return }
                    film.seeking = false
                    if finished, !film.asked { film.standing = target.seconds }
                    if film === self.video { self.stepVideo() } else { self.preroll(film) }
                }
            }
        }
    }

    /// A moment in a film, for a seek: to the nearest 1/240000 s, in which a frame of every
    /// project rate starts on a whole number (24, 25, 30, 50, 60 and the 1001 rates).
    ///
    /// `CMTime(seconds:preferredTimescale:)` cuts the fraction off. Where in the film the
    /// playhead is, is a difference of two timeline times: frame 25 of a shot that starts at
    /// 32 s is 1.0416666666666643 s in, which at 1/600 s became 624 (1.04 s, still frame 24).
    /// The paused preview then showed the frame before the one in the timecode, at 400 of the
    /// 1440 frame positions of shots starting at 12, 22, 32, 38 and 52 s (seen in the running
    /// app while stepping frames).
    static func filmTime(_ seconds: Double) -> CMTime {
        CMTime(value: CMTimeValue((max(0, seconds) * 240_000).rounded()), timescale: 240_000)
    }

    /// Runs something that tells a player what to do. DEBUG builds note when it kept the
    /// main thread (a player that is busy can): the live checks read those notes.
    private func timed(_ what: String, _ body: () -> Void) {
        #if DEBUG
        let began = Self.hostNow()
        body()
        let took = Self.hostNow() - began
        if took >= 0.02 { debugNote("\(what) kept the main thread \(Int(took * 1000)) ms") }
        #else
        body()
        #endif
    }

    /// Every film item this object has made, weakly: how many are alive is the measure of
    /// what the preview holds in memory (`filmItemsAlive`).
    private final class WeakItem {
        weak var item: AVPlayerItem?
        init(_ item: AVPlayerItem?) { self.item = item }
    }
    private var filmItems: [WeakItem] = []

    // MARK: Debug read-out

    #if DEBUG
    private final class DebugWeak<T: AnyObject> {
        weak var value: T?
        init(_ value: T) { self.value = value }
    }
    private static var debugInstances: [DebugWeak<TimelinePlayback>] = []
    /// Every player this object has made and that is still alive, with what it was made for.
    private var debugPlayers: [(player: DebugWeak<AVPlayer>, label: String)] = []
    private var debugEvents: [(host: Double, what: String)] = []
    /// The notes about a main thread that was held during a run (`PlaybackTickWatch`).
    private var debugWatch = PlaybackTickWatch()
    private var debugStopped = 0.0
    /// Tells this object's entry in `debugState` from another's.
    var debugOwner: String { String(UInt(bitPattern: ObjectIdentifier(self).hashValue), radix: 16) }

    private func debugTrack(_ player: AVPlayer, _ label: String) {
        debugPlayers.removeAll { $0.player.value == nil }
        debugPlayers.append((DebugWeak(player), label))
    }

    private func debugNote(_ what: String, at host: Double? = nil) {
        debugEvents.append((host ?? Self.hostNow(), what))
        if debugEvents.count > 600 { debugEvents.removeFirst(debugEvents.count - 600) }
    }

    /// DEBUG builds only: what every live `TimelinePlayback` and every player it has made is
    /// doing right now, read in one go on the main actor. A live check cannot hear whether a
    /// clip is still sounding after a stop; this says whether any player's clock is running.
    /// `strays` are players that are no longer part of a run (dropped at a stop, or the film
    /// of an earlier cut) but are still alive: none of them may be playing.
    public static func debugState(events: Bool = true) -> JSONValue {
        debugInstances.removeAll { $0.value == nil }
        func describe(_ player: AVPlayer) -> [String: JSONValue] {
            let item = player.currentItem
            let clock = item?.timebase.map { CMTimebaseGetRate($0) } ?? 0
            // From the item's clock, read at once: `currentTime()` can wait for a busy player, and
            // a read-out must not hold the main thread up.
            let time = item?.timebase.map { CMTimebaseGetTime($0).seconds } ?? .nan
            return [
                "rate": .number(Double(player.rate)), "clockRate": .number(clock),
                "time": time.isFinite ? .number(time) : .null,
                "ready": .bool(item?.status == .readyToPlay),
                "muted": .bool(player.isMuted), "volume": .number(Double(player.volume)),
                // What the app's own level leaves of this player: 0 when muted, else its volume.
                "outputGain": .number(PlaybackMute.outputGain(muted: player.isMuted, volume: player.volume)),
                "waiting": .bool(player.timeControlStatus == .waitingToPlayAtSpecifiedRate),
            ]
        }
        let host = hostNow()
        let instances: [JSONValue] = debugInstances.compactMap(\.value).map { p in
            let playhead = p.now
            var current: [ObjectIdentifier] = []
            let audio: [JSONValue] = p.audioPlayers.map { clip in
                current.append(ObjectIdentifier(clip.player))
                // The playhead at the moment this player is read.
                let playhead = p.now
                var d = describe(clip.player)
                d["id"] = .string(clip.entry.id)
                d["name"] = .string(clip.entry.track.originalName)
                d["start"] = .number(clip.entry.start)
                d["end"] = .number(clip.entry.end)
                d["expected"] = .number(clip.entry.track.startTime + (playhead - clip.entry.start))
                d["scheduled"] = .bool(clip.scheduled)
                d["ramped"] = .bool(clip.ramped)
                return .object(d)
            }
            var video: JSONValue = .null
            if let v = p.video {
                current.append(ObjectIdentifier(v.player))
                let playhead = p.now
                var d = describe(v.player)
                d["file"] = .string(v.url.lastPathComponent)
                d["expected"] = p.videoShift.map { .number(playhead + $0) } ?? .null
                d["scheduled"] = .bool(p.videoScheduled)
                d["seeking"] = .bool(v.seeking)
                video = .object(d)
            }
            // The film waiting for its cut: it may not play (rate and clock 0) and is muted.
            var prepared: JSONValue = .null
            if let v = p.prepared {
                current.append(ObjectIdentifier(v.player))
                var d = describe(v.player)
                d["file"] = .string(v.url.lastPathComponent)
                d["seeking"] = .bool(v.seeking)
                d["prerolled"] = .bool(v.prerolled)
                prepared = .object(d)
            }
            if let v = p.retired { current.append(ObjectIdentifier(v.player)) }
            let strays: [JSONValue] = p.debugPlayers.compactMap { entry in
                guard let player = entry.player.value, !current.contains(ObjectIdentifier(player)) else { return nil }
                var d = describe(player)
                d["label"] = .string(entry.label)
                return .object(d)
            }
            var d: [String: JSONValue] = [
                "owner": .string(p.debugOwner), "running": .bool(p.running), "clockStarted": .bool(p.hostBegan != nil),
                "playhead": .number(playhead), "origin": .number(p.origin),
                "audio": .array(audio), "video": video, "strays": .array(strays),
                "prepared": prepared,
                // The silence that keeps the output running: only while a run is on.
                "outputKeptAlive": .bool(p.keeper.isRunning),
                // The engine that keeps the output awake: its level read back from it (0), and what it renders.
                "keeper": .object(["running": .bool(p.keeper.isRunning), "mixerVolume": p.keeper.mixerVolume.map { .number(Double($0)) } ?? .null,
                                   "renders": "silence"]),
                "filmItemsAlive": .number(Double(p.filmItemsAlive)), "mostFilmItemsAlive": .number(Double(p.mostFilmItemsAlive)),
            ]
            if events {
                d["events"] = .array(p.debugEvents.map { .object(["host": .number($0.host), "what": .string($0.what)]) })
            }
            return .object(d)
        }
        // EVERY player the app has made that is alive (not only the timeline's: the lightbox's,
        // the canvas's sounds, the audio tools' previews…), and what is left of them together.
        let output = PlaybackMute.outputNow()
        let all: [JSONValue] = output.players.map { p in
            .object(["rate": .number(p.rate), "muted": .bool(p.muted), "volume": .number(p.volume), "outputGain": .number(p.outputGain)])
        }
        return .object(["host": .number(host), "playbacks": .array(instances), "output": output.summary.json, "players": .array(all)])
    }
    #endif

    // MARK: Measurement

    /// The clips' players and the playhead's clock, for the real-time measurement
    /// (`PreviewRealtimeTests`); nothing in the app reads these.
    var probes: [(entry: TimelineLayout.AudioEntry, player: AVPlayer, ramped: Bool)] {
        audioPlayers.map { ($0.entry, $0.player, $0.ramped) }
    }
    var videoProbe: AVPlayer? { video?.player }
    /// The film waiting for its cut, and whether the output is kept running.
    var preparedProbe: AVPlayer? { prepared?.player }
    var keepsOutputAlive: Bool { keeper.isRunning }
    func settleOutput() { keeper.settle() }
    /// The items of films (made by this object) that are alive now, and the most there have
    /// been at once since `resetFilmItemCount()`: counted on every tick and every time it is
    /// asked. Never more than two: the film that shows, and the one prepared or just left.
    var filmItemsAlive: Int {
        filmItems.removeAll { $0.item == nil }
        mostFilmItemsAlive = max(mostFilmItemsAlive, filmItems.count)
        return filmItems.count
    }
    private(set) var mostFilmItemsAlive = 0
    func resetFilmItemCount() { mostFilmItemsAlive = 0; _ = filmItemsAlive }
    var clock: Double { now }
    /// A tap on a clip's audio after its ramps, to capture what plays. The app sets none.
    var tapFactory: ((TimelineLayout.AudioEntry) -> PreviewTap?)?
    /// A tap on a film's own sound, for the measurement of cuts: whether anything of a
    /// prepared film is rendered before its cut. The app sets none.
    var filmTapFactory: ((URL) -> PreviewTap?)?
}
