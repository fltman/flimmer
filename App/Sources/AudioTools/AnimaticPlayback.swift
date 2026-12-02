import AppKit
import AVFoundation
import SparkKit

/// Client-side animatic player: a timer-driven slideshow of the shots' images, with the
/// linked radio play's lines played back to back underneath (the server renders nothing).
@MainActor
@Observable
final class AnimaticPlayback {
    private(set) var time: Double = 0
    private(set) var isPlaying = false
    private(set) var isPreparing = false
    private(set) var images: [String: NSImage] = [:]
    private(set) var schedule = AnimaticSchedule([])
    private(set) var audio = RadioPlaySchedule(segments: [])
    /// What the viewer draws now, and the shot the list marks: the clock's shot under the flash
    /// rule (`AnimaticPacedViewer`): at most three changes a second, shorter shots
    /// skipped. The clock, the sound and the export are not changed by it.
    private(set) var shown: AnimaticSchedule.Blend?
    var shownIndex: Int? { shown?.incoming.index }
    @ObservationIgnored private var viewer = AnimaticPacedViewer(AnimaticSchedule([]))
    /// Shows the due shot when a hold ends while the clock is not ticking (paused, after a seek).
    @ObservationIgnored private var catchUp: Task<Void, Never>?

    var duration: Double { max(schedule.duration, audio.duration) }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var began = Date.now
    @ObservationIgnored private var startTime = 0.0
    /// Keyed by audio path, so a different radio play never reuses another play's player.
    @ObservationIgnored private var players: [String: AVPlayer] = [:]
    @ObservationIgnored private var currentAudio: Int?
    @ObservationIgnored private var measured: [String: Double] = [:]
    @ObservationIgnored private var resolve: (String) -> URL? = { _ in nil }

    /// Loads images and measures audio. Cheap to call again after edits (results are cached).
    func prepare(timeline: [Animatic.Entry], radioPlay: RadioPlay?, resolveURL: @escaping (String) -> URL?) async {
        resolve = resolveURL
        let next = AnimaticSchedule(timeline)
        if next != schedule {
            schedule = next
            // An edit is the user's own change: the viewer starts again from it.
            viewer = AnimaticPacedViewer(next)
        }
        let segments = radioPlay?.segments ?? []
        setAudio(RadioPlaySchedule(segments: segments, measured: measuredDurations(segments)))
        if time > duration { time = duration }
        present()

        let missingImages = Set(timeline.compactMap(\.thumbnailUrl)).filter { images[$0] == nil }
        let missingAudio = Set(segments.compactMap(\.audioUrl)).filter { measured[$0] == nil }
        guard !missingImages.isEmpty || !missingAudio.isEmpty else { return }
        isPreparing = true
        defer { isPreparing = false }

        await withTaskGroup(of: (String, Data?).self) { group in
            for path in missingImages {
                guard let url = resolveURL(path) else { continue }
                group.addTask { (path, await Self.loadImageData(url)) }
            }
            for await (path, data) in group { if let data, let image = NSImage(data: data) { images[path] = image } }
        }
        await withTaskGroup(of: (String, Double?).self) { group in
            for path in missingAudio {
                guard let url = resolveURL(path) else { continue }
                group.addTask { (path, await Self.measure(url)) }
            }
            for await (path, seconds) in group { if let seconds { measured[path] = seconds } }
        }
        setAudio(RadioPlaySchedule(segments: segments, measured: measuredDurations(segments)))
    }

    /// Swaps the soundtrack (e.g. after the radio play was changed) and, while playing,
    /// restarts the right line at the current time.
    private func setAudio(_ new: RadioPlaySchedule) {
        guard new != audio else { return }
        stopAudio()
        audio = new
        if isPlaying { syncAudio(force: true) }
    }

    private func measuredDurations(_ segments: [RadioPlay.Segment]) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for (i, seg) in segments.enumerated() { if let url = seg.audioUrl, let d = measured[url] { out[i] = d } }
        return out
    }

    nonisolated private static func loadImageData(_ url: URL) async -> Data? {
        guard let (data, response) = try? await SecretSession.media.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
        return data
    }

    nonisolated private static func measure(_ url: URL) async -> Double? {
        guard let d = try? await AVURLAsset(url: url).load(.duration), d.isNumeric else { return nil }
        let s = d.seconds
        return s.isFinite && s > 0 ? s : nil
    }

    // MARK: Transport

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard duration > 0 else { return }
        if time >= duration - 0.01 { time = 0 }
        isPlaying = true
        startTime = time
        began = .now
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        syncAudio(force: true)
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        isPlaying = false
        stopAudio()
    }

    func seek(to t: Double) {
        time = min(max(0, t), duration)
        present()
        if isPlaying {
            startTime = time
            began = .now
            syncAudio(force: true)
        }
    }

    func stop() {
        pause()
        time = 0
        present()
    }

    private func tick() {
        time = startTime + Date.now.timeIntervalSince(began)
        if time >= duration {
            time = duration
            present()
            pause()
            return
        }
        present()
        syncAudio(force: false)
    }

    /// The viewer's picture for the clock's time (`shown`). When the due shot has to wait for its
    /// hold and nothing ticks (paused), it is shown when the hold is over.
    private func present() {
        let now = ProcessInfo.processInfo.systemUptime
        let next = viewer.blend(at: time, now: now)
        if next != shown { shown = next }
        catchUp?.cancel()
        catchUp = nil
        guard !isPlaying, let due = schedule.item(at: time), viewer.shownIndex != due.index else { return }
        let wait = viewer.wait(at: now)
        catchUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.present()
        }
    }

    /// Starts the line that should sound at `time` (and keeps it within 0.25 s of the clock).
    private func syncAudio(force: Bool) {
        guard let item = audio.item(at: time) else {
            stopAudio()
            return
        }
        let offset = time - item.start
        if currentAudio != item.index {
            stopAudio()
            guard let url = resolve(item.url) else { return }
            let player = players[item.url] ?? PlaybackMute.player(url: url)
            players[item.url] = player
            currentAudio = item.index
            player.seek(to: CMTime(seconds: offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        } else if let player = players[item.url] {
            let drift = abs(player.currentTime().seconds - offset)
            if force || drift > 0.25 {
                player.seek(to: CMTime(seconds: offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            if player.rate == 0 { player.play() }
        }
    }

    private func stopAudio() {
        for player in players.values { player.pause() }
        currentAudio = nil
    }

    /// Releases players (call when leaving the screen).
    func tearDown() {
        pause()
        catchUp?.cancel()
        catchUp = nil
        players = [:]
    }
}
