import AVFoundation
import Foundation

/// The audio of an episode (a story's timeline) mixed on this Mac the way the render mixes it,
/// for the cover's waveform (the series' shared rules: a 24-bit WAV).
///
/// The server's render (ffmpeg, `POST /api/projects/:id/render`) only makes a whole video and
/// needs shots with takes, so Flimmer builds the same mix itself from the timeline's audio
/// clips: each clip at its place on the timeline (a linked clip follows its shot), its
/// trimmed part, its volume and fades, and its track's volume; clips on muted tracks and clips
/// muted for everyone (`AudioTrack.isMutedForAll`, the original of a take) are left out, as the
/// render leaves them out. Solo and a clip's local mute are preview-only, as in the render. The sound inside
/// video takes is not part of it.
///
/// The mix is made in blocks, so a long episode never sits in memory as samples: each clip is
/// first brought to the output rate in a temporary file, then the blocks are summed from those.
public enum EpisodeAudioMix {
    /// One clip of the mix, with its audio as a local file.
    public struct Clip: Sendable {
        public var file: URL
        public var track: AudioTrack
        /// Where its audible part starts on the timeline, in seconds.
        public var start: Double
        /// The volume of the clip's track (1 without tracks).
        public var trackVolume: Double

        public init(file: URL, track: AudioTrack, start: Double, trackVolume: Double = 1) {
            self.file = file
            self.track = track
            self.start = start
            self.trackVolume = trackVolume
        }
    }

    /// What the render hears of a story's timeline: the clips on it whose track is not muted,
    /// that are not muted for everyone and that are not silent, with where they start and their
    /// track's volume.
    public static func audible(_ layout: TimelineLayout, mix: TimelineMix) -> [(track: AudioTrack, start: Double, trackVolume: Double)] {
        let render = mix.render
        return layout.audio.compactMap { entry in
            let volume = min(max(entry.track.volume ?? 1, 0), 1) * render.trackVolume(entry.track.trackId)
            guard !entry.track.isMutedForAll, render.isAudible(track: entry.track.trackId), volume > 0, entry.duration > 0 else { return nil }
            return (entry.track, max(0, entry.start), render.trackVolume(entry.track.trackId))
        }
    }

    /// The mix as a 24-bit WAV at the highest sample rate among the clips, stereo when any clip
    /// is (mono otherwise). The bytes are memory-mapped from a temporary file that is already
    /// removed, so a long episode costs no memory up front.
    public static func wav24(_ clips: [Clip], blockFrames: Int = 65_536) throws -> ClipAudio.WAV {
        let files: [AVAudioFile] = try clips.map {
            do { return try AVAudioFile(forReading: $0.file) } catch { throw ClipAudio.Failure.unreadable(error.localizedDescription) }
        }
        guard let rate = files.map(\.fileFormat.sampleRate).max(), rate > 0 else { throw ClipAudio.Failure.empty }
        let channels = min(2, files.map { Int($0.processingFormat.channelCount) }.max() ?? 1)

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-mix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // 1. Each clip's audible part at the output rate (its own channels, at most two).
        struct Part { var url: URL; var startFrame: Int64; var frames: Int64; var channels: Int; var clip: Clip }
        var parts: [Part] = []
        for (i, clip) in clips.enumerated() {
            let url = work.appendingPathComponent("part-\(i).caf")
            let frames = try resample(files[i], track: clip.track, rate: rate, to: url)
            guard frames > 0 else { continue }
            parts.append(Part(url: url, startFrame: Int64((clip.start * rate).rounded()), frames: frames,
                              channels: min(2, Int(files[i].processingFormat.channelCount)), clip: clip))
        }
        guard let total = parts.map({ $0.startFrame + $0.frames }).max(), total > 0 else { throw ClipAudio.Failure.empty }

        // 2. The blocks, summed with each clip's gain at each sample.
        let outURL = work.appendingPathComponent("mix.wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        guard let mixFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)),
              let mix = AVAudioPCMBuffer(pcmFormat: mixFormat, frameCapacity: AVAudioFrameCount(blockFrames)) else {
            throw ClipAudio.Failure.empty
        }
        do {
            let output = try AVAudioFile(forWriting: outURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let readers = try parts.map { try AVAudioFile(forReading: $0.url, commonFormat: .pcmFormatFloat32, interleaved: false) }
            let buffers = try readers.map {
                guard let b = AVAudioPCMBuffer(pcmFormat: $0.processingFormat, frameCapacity: AVAudioFrameCount(blockFrames)) else {
                    throw ClipAudio.Failure.empty
                }
                return b
            }
            var position: Int64 = 0
            while position < total {
                let n = Int(min(Int64(blockFrames), total - position))
                mix.frameLength = AVAudioFrameCount(n)
                let out = mix.floatChannelData!
                for c in 0..<channels { out[c].update(repeating: 0, count: n) }
                for (p, part) in parts.enumerated() {
                    let from = max(position, part.startFrame), to = min(position + Int64(n), part.startFrame + part.frames)
                    guard to > from else { continue }
                    readers[p].framePosition = from - part.startFrame
                    try readers[p].read(into: buffers[p], frameCount: AVAudioFrameCount(to - from))
                    let src = buffers[p].floatChannelData!
                    let gain = Gain(part.clip)
                    let offset = Int(from - position)
                    let first = Double(from - part.startFrame)
                    for i in 0..<Int(buffers[p].frameLength) {
                        let g = Float(gain.at((first + Double(i)) / rate))
                        guard g > 0 else { continue }
                        for c in 0..<channels {
                            out[c][offset + i] += src[part.channels == 1 ? 0 : min(c, part.channels - 1)][i] * g
                        }
                    }
                }
                for c in 0..<channels {
                    for i in 0..<n { out[c][i] = min(1, max(-1, out[c][i])) }
                }
                try output.write(from: mix)
                position += Int64(n)
            }
            output.close()
        } catch let failure as ClipAudio.Failure {
            throw failure
        } catch {
            throw ClipAudio.Failure.unreadable(error.localizedDescription)
        }
        let data = try Data(contentsOf: outURL, options: .alwaysMapped)
        return ClipAudio.WAV(data: data, sampleRate: rate, channels: channels, frames: total)
    }

    /// A clip's level at `elapsed` seconds into its audible part, as `TimelineMix.gain` gives
    /// it (volume, fades, the track's volume), with the fades worked out once.
    struct Gain {
        var base: Double
        var length: Double
        var fadeIn: Double
        var fadeOut: Double

        init(_ clip: Clip) {
            base = min(max(clip.track.volume ?? 1, 0), 1) * min(max(clip.trackVolume, 0), 1)
            length = clip.track.playLength
            (fadeIn, fadeOut) = clip.track.effectiveFades
        }

        func at(_ elapsed: Double) -> Double {
            var factor = 1.0
            if fadeIn > 0, elapsed < fadeIn { factor *= max(0, elapsed / fadeIn) }
            if fadeOut > 0, elapsed > length - fadeOut { factor *= max(0, (length - elapsed) / fadeOut) }
            return base * min(factor, 1)
        }
    }

    /// Feeds an `AVAudioConverter` from a file, a block at a time.
    private final class Feed: @unchecked Sendable {
        let file: AVAudioFile
        let buffer: AVAudioPCMBuffer
        var remaining: Int64
        var failed: Error?
        init(file: AVAudioFile, buffer: AVAudioPCMBuffer, remaining: Int64) {
            self.file = file
            self.buffer = buffer
            self.remaining = remaining
        }
    }

    /// Writes the clip's audible part (`startTime` to `trimEnd`) at `rate` as float samples to
    /// `url`, with the source's channels (at most two). Returns the frames written.
    static func resample(_ file: AVAudioFile, track: AudioTrack, rate: Double, to url: URL) throws -> Int64 {
        let source = file.processingFormat
        let sourceRate = file.fileFormat.sampleRate
        let first = AVAudioFramePosition(max(0, track.startTime) * sourceRate)
        let last = min(file.length, AVAudioFramePosition(track.trimEnd * sourceRate))
        guard last > first else { return 0 }
        file.framePosition = first
        let channels = AVAudioChannelCount(min(2, Int(source.channelCount)))
        guard let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels) else { throw ClipAudio.Failure.empty }
        let output = try AVAudioFile(forWriting: url, settings: target.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        defer { output.close() }
        let chunk: AVAudioFrameCount = 32_768
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: chunk) else { throw ClipAudio.Failure.empty }

        if sourceRate == rate, source.channelCount == channels, source.commonFormat == .pcmFormatFloat32, !source.isInterleaved {
            var remaining = last - first
            while remaining > 0 {
                try file.read(into: input, frameCount: AVAudioFrameCount(min(Int64(chunk), remaining)))
                guard input.frameLength > 0 else { break }
                try output.write(from: input)
                remaining -= Int64(input.frameLength)
            }
            return output.length
        }

        guard let converter = AVAudioConverter(from: source, to: target),
              let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(chunk) * rate / sourceRate) + 4_096)
        else { throw ClipAudio.Failure.unreadable(L("episodeMix.noConverter")) }
        converter.downmix = true
        let feed = Feed(file: file, buffer: input, remaining: last - first)
        while true {
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { wanted, status in
                guard feed.remaining > 0, feed.failed == nil else { status.pointee = .endOfStream; return nil }
                do {
                    try feed.file.read(into: feed.buffer, frameCount: min(wanted, feed.buffer.frameCapacity, AVAudioFrameCount(feed.remaining)))
                } catch {
                    feed.failed = error
                    status.pointee = .endOfStream
                    return nil
                }
                guard feed.buffer.frameLength > 0 else { status.pointee = .endOfStream; return nil }
                feed.remaining -= Int64(feed.buffer.frameLength)
                status.pointee = .haveData
                return feed.buffer
            }
            if let error { throw ClipAudio.Failure.unreadable(error.localizedDescription) }
            if let failed = feed.failed { throw ClipAudio.Failure.unreadable(failed.localizedDescription) }
            if converted.frameLength > 0 { try output.write(from: converted) }
            if status == .endOfStream || status == .error { break }
        }
        return output.length
    }
}
