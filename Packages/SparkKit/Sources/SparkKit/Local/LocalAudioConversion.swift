import AVFoundation
import Foundation

/// Audio as 16-bit PCM WAV, made on this Mac.
///
/// A Flimmer server converts uploaded audio to WAV with ffmpeg and reads its length and
/// waveform from the result, and so does the local helper when the app has ffmpeg (a released
/// Flimmer bundles it). When the helper was started without ffmpeg (a development build that
/// was not staged with it), the app does the conversion itself (AVFoundation reads MP3,
/// AAC/M4A, AIFF, FLAC and more, but not Ogg) and uploads the WAV: the helper then gets the
/// exact length and a real waveform from the file, the same as on a server.
public enum LocalAudioConversion {
    public enum Failure: Error, LocalizedError, Equatable {
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let name): L("error.audioConversion.unreadable", name)
            }
        }
    }

    public static func isWAV(_ file: URL) -> Bool {
        ["wav", "wave"].contains(file.pathExtension.lowercased())
    }

    /// A WAV copy of `file` in a temporary folder, named `<name>.wav`. The caller removes the
    /// folder (`url.deletingLastPathComponent()`). 16-bit PCM, the source's sample rate and channels.
    public static func wavCopy(of file: URL) throws -> URL {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let name = file.lastPathComponent
        // Read as interleaved 16-bit samples, whatever the file holds.
        let source: AVAudioFile
        do { source = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: true) } catch { throw Failure.unreadable(name) }
        let format = source.processingFormat
        let channels = Int(format.channelCount)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-wav-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".wav")
        do {
            // The plain 44-byte header (RIFF, fmt, data and nothing else): the server reads the
            // length straight from it. AVAudioFile's own WAV writer adds filler chunks before
            // the samples, which that reading does not expect.
            guard FileManager.default.createFile(atPath: target.path, contents: header(sampleRate: Int(format.sampleRate), channels: channels, dataBytes: 0)),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else { throw Failure.unreadable(name) }
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            try out.seekToEnd()
            var dataBytes = 0
            while source.framePosition < source.length {
                try source.read(into: buffer)
                guard buffer.frameLength > 0, let samples = buffer.int16ChannelData?[0] else { break }
                let count = Int(buffer.frameLength) * channels * MemoryLayout<Int16>.size
                try out.write(contentsOf: Data(bytes: samples, count: count))
                dataBytes += count
            }
            guard dataBytes > 0, dataBytes <= Int(UInt32.max) - 44 else { throw Failure.unreadable(name) }
            try out.seek(toOffset: 0)
            try out.write(contentsOf: header(sampleRate: Int(format.sampleRate), channels: channels, dataBytes: dataBytes))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw (error as? Failure) ?? Failure.unreadable(name)
        }
        return target
    }

    /// The canonical 44-byte WAV header for 16-bit PCM.
    static func header(sampleRate: Int, channels: Int, dataBytes: Int) -> Data {
        var data = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(channels); u32(sampleRate)
        u32(sampleRate * channels * 2); u16(channels * 2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return data
    }
}
