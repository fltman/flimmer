import AVFoundation
import MediaToolbox

/// The preview's level as AVFoundation applies it: each clip's `TimelineMix.ramps` as volume
/// ramps on its audio track, sample-accurate. `TimelinePlayback` puts them on each clip's
/// player item (item time = the file's time, so the ramps start at the trim start); the
/// offline check (`renderOffline`) puts the same ramps on a composition of the timeline and
/// reads it with `AVAssetReaderAudioMixOutput`, the same mixing AVFoundation does when it plays.
/// A processing tap handed across tasks (the tap object itself is thread-safe).
struct PreviewTap: @unchecked Sendable {
    let tap: MTAudioProcessingTap
}

public enum PreviewAudioMix {
    static let timescale: CMTimeScale = 48_000

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: timescale) }

    /// Input parameters for `trackID` with `ramps` starting at `origin` seconds of item time.
    /// Before the first ramp the level is the first ramp's start level.
    public static func parameters(trackID: CMPersistentTrackID, ramps: [VolumeRamp], origin: Double) -> AVMutableAudioMixInputParameters {
        let p = AVMutableAudioMixInputParameters()
        p.trackID = trackID
        if let first = ramps.first { p.setVolume(Float(first.from), at: .zero) }
        for r in ramps where r.duration > 0 {
            p.setVolumeRamp(fromStartVolume: Float(r.from), toEndVolume: Float(r.to),
                            timeRange: CMTimeRange(start: time(origin + r.start), duration: time(r.duration)))
        }
        return p
    }

    /// The audio mix for one clip's player item: its file's (first) audio track with the ramps
    /// at the trim start. Nil when the file has no audio track (or can't be read yet).
    public static func itemMix(for clip: AudioTrack, mix: TimelineMix, asset: AVAsset) async -> AVAudioMix? {
        await itemMix(for: clip, mix: mix, asset: asset, tap: nil)
    }

    /// `tap`: a processing tap on the clip's audio (the real-time measurement listens there,
    /// after the ramps); the app passes none.
    static func itemMix(for clip: AudioTrack, mix: TimelineMix, asset: AVAsset, tap: PreviewTap?) async -> AVAudioMix? {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let audioMix = AVMutableAudioMix()
        let input = parameters(trackID: track.trackID, ramps: mix.ramps(for: clip), origin: clip.startTime)
        if let tap { input.audioTapProcessor = tap.tap }
        audioMix.inputParameters = [input]
        return audioMix
    }

    public enum OfflineError: Error { case noReader, readFailed(String) }

    /// The preview's mix of `layout` rendered offline: every audible clip's audible part at its
    /// place on the timeline (as the player seeks it), its ramps as the audio mix, mixed and
    /// read as mono float samples at `sampleRate` for `duration` seconds.
    public static func renderOffline(layout: TimelineLayout, mix: TimelineMix, resolveURL: (String) -> URL?,
                                     duration: Double, sampleRate: Double = 48_000) async throws -> [Float] {
        let composition = AVMutableComposition()
        var inputs: [AVMutableAudioMixInputParameters] = []
        for entry in layout.audio where mix.isAudible(entry.track) {
            guard let url = resolveURL(entry.track.url) else { continue }
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first,
                  let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let range = CMTimeRange(start: time(entry.track.startTime), duration: time(entry.track.playLength))
            try target.insertTimeRange(range, of: source, at: time(entry.start))
            inputs.append(parameters(trackID: target.trackID, ramps: mix.ramps(for: entry.track), origin: entry.start))
        }
        let length = Int((duration * sampleRate).rounded())
        guard !inputs.isEmpty else { return [Float](repeating: 0, count: length) }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = inputs
        let reader = try AVAssetReader(asset: composition)
        let tracks = try await composition.loadTracks(withMediaType: .audio)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.audioMix = audioMix
        guard reader.canAdd(output) else { throw OfflineError.noReader }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: time(duration))
        guard reader.startReading() else { throw OfflineError.readFailed(reader.error?.localizedDescription ?? "") }
        var samples: [Float] = []
        samples.reserveCapacity(length)
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
            }
            samples += chunk
        }
        if reader.status == .failed { throw OfflineError.readFailed(reader.error?.localizedDescription ?? "") }
        if samples.count < length { samples += [Float](repeating: 0, count: length - samples.count) }
        return Array(samples.prefix(length))
    }
}
