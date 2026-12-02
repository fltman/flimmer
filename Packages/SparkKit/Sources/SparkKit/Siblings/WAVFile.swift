import Foundation

/// What a WAV file's `fmt ` and `data` chunks say, read from the file without reading its
/// samples (a one-hour mix is about 1 GB). The same reading as the server's
/// (videoproducer `server/src/lib/wav.ts`, `readWavInfo`).
public struct WAVFileInfo: Sendable, Equatable {
    /// 1 = integer PCM, 3 = IEEE float; WAVE_FORMAT_EXTENSIBLE is read through to its sub-format.
    public var format: Int
    public var channels: Int
    public var sampleRate: Int
    public var bitsPerSample: Int
    /// Bytes per sample frame (all channels).
    public var blockAlign: Int
    public var dataStart: Int64
    /// Bytes of samples, never past the end of the file.
    public var dataBytes: Int64

    public var frames: Int64 { blockAlign > 0 ? dataBytes / Int64(blockAlign) : 0 }
    /// Seconds of sound.
    public var duration: Double { sampleRate > 0 ? Double(frames) / Double(sampleRate) : 0 }

    public static let pcm = 1
    public static let float = 3

    /// Reads the header of the WAV file at `url`; nil when it is not a WAV file with a `fmt `
    /// chunk before its `data` chunk.
    public static func read(_ url: URL) -> WAVFileInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        func bytes(_ offset: UInt64, _ count: Int) -> [UInt8]? {
            guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        }
        func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        guard let head = bytes(0, 12), head[0..<4] == [0x52, 0x49, 0x46, 0x46][...], head[8..<12] == [0x57, 0x41, 0x56, 0x45][...] else { return nil }
        var offset: UInt64 = 12
        var fmt: (format: Int, channels: Int, rate: Int, block: Int, bits: Int)?
        var walked = 0
        while walked < 64, offset + 8 <= size {
            walked += 1
            guard let chunk = bytes(offset, 8) else { return nil }
            let id = String(decoding: chunk[0..<4], as: UTF8.self)
            let length = UInt64(u32(chunk, 4))
            let body = offset + 8
            if id == "fmt " {
                guard length >= 16, let f = bytes(body, Int(min(length, 40))) else { return nil }
                var format = u16(f, 0)
                if format == 0xFFFE, f.count >= 26 { format = u16(f, 24) }
                fmt = (format, u16(f, 2), u32(f, 4), u16(f, 12), u16(f, 14))
            } else if id == "data" {
                guard let fmt, fmt.channels > 0, fmt.rate > 0, fmt.bits >= 8, fmt.bits % 8 == 0 else { return nil }
                let block = fmt.block > 0 ? fmt.block : fmt.channels * fmt.bits / 8
                let dataBytes = Int64(min(length, size - body))
                return WAVFileInfo(format: fmt.format, channels: fmt.channels, sampleRate: fmt.rate, bitsPerSample: fmt.bits,
                                   blockAlign: block, dataStart: Int64(body), dataBytes: dataBytes)
            }
            offset = body + length + (length % 2)
        }
        return nil
    }
}

/// What a sibling app may send Flimmer as sound (the series' Send to Flimmer contract): WAV, integer
/// PCM, 16 or 24 bit, mono or stereo, 44.1 or 48 kHz. Decided by the content, not the name.
public enum SiblingWAV {
    /// The bit depths Flimmer takes and keeps as they are: the server reads 16 and 24-bit
    /// samples for the waveform, ffprobe or the header for the length, and the render's ffmpeg
    /// reads both (videoproducer `test/audio-mute-wav-db.test.ts`).
    public static let bitDepths = [16, 24]
    public static let sampleRates = [44100, 48000]

    /// Why `info` is not a WAV Flimmer takes, in English (for the agent), or nil when it is.
    public static func refusal(_ info: WAVFileInfo?) -> String? {
        guard let info else { return "The file is not a WAV file (RIFF/WAVE with a fmt and a data chunk)." }
        if info.format != WAVFileInfo.pcm { return "The WAV file's samples are not integer PCM (format \(info.format)); send PCM." }
        if !bitDepths.contains(info.bitsPerSample) { return "The WAV file is \(info.bitsPerSample)-bit; send 16 or 24 bit." }
        if info.channels != 1 && info.channels != 2 { return "The WAV file has \(info.channels) channels; send mono or stereo." }
        if !sampleRates.contains(info.sampleRate) { return "The WAV file is \(info.sampleRate) Hz; send 44100 or 48000 Hz." }
        if info.frames < 1 { return "The WAV file has no samples." }
        return nil
    }
}

/// The audio clips this Mac's Flimmer has removed from a project's timeline, so that a sibling
/// that later sends a take of one is told it was removed in Flimmer (`clip_deleted`) instead of
/// "no such clip". Kept per project, the latest few hundred, in the app's defaults.
public final class DeletedAudioClips: @unchecked Sendable {
    public static let shared = DeletedAudioClips(defaults: .standard)
    public static let kept = 500

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults) { self.defaults = defaults }

    private static func key(_ projectId: String) -> String { "deletedAudioClips.\(projectId)" }

    public func record(_ id: String, projectId: String) {
        lock.withLock {
            var list = defaults.stringArray(forKey: Self.key(projectId)) ?? []
            list.removeAll { $0 == id }
            list.append(id)
            defaults.set(Array(list.suffix(Self.kept)), forKey: Self.key(projectId))
        }
    }

    /// The clip is on the timeline again with the same id (a redo).
    public func forget(_ id: String, projectId: String) {
        lock.withLock {
            var list = defaults.stringArray(forKey: Self.key(projectId)) ?? []
            guard list.contains(id) else { return }
            list.removeAll { $0 == id }
            defaults.set(list, forKey: Self.key(projectId))
        }
    }

    public func contains(_ id: String, projectId: String) -> Bool {
        lock.withLock { (defaults.stringArray(forKey: Self.key(projectId)) ?? []).contains(id) }
    }
}
