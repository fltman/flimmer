import AVFoundation
import Foundation

/// The audio of a timeline clip as the sibling round trip sends it (the series' shared rules): a 24-bit
/// PCM WAV at the clip's own sample rate and channel count, of the audible (trimmed) part.
public enum ClipAudio {
    public struct WAV: Sendable, Equatable {
        public var data: Data
        public var sampleRate: Double
        public var channels: Int
        public var frames: Int64
        public var duration: Double { sampleRate > 0 ? Double(frames) / sampleRate : 0 }
    }

    public enum Failure: Error, LocalizedError, Equatable {
        case unreadable(String)
        case empty
        public var errorDescription: String? {
            switch self {
            case .unreadable(let why): L("error.clipAudio.unreadable", why)
            case .empty: L("error.clipAudio.empty")
            }
        }
    }

    /// Reads `source` from `start` to `end` seconds (nil: the end of the file) and writes it as a
    /// 24-bit integer WAV at the source's sample rate.
    public static func wav24(source: URL, start: Double = 0, end: Double? = nil) throws -> WAV {
        try wav(source: source, start: start, end: end, bitDepth: 24)
    }

    /// As `wav24`, in `bitDepth` (16 or 24) bits.
    public static func wav(source: URL, start: Double = 0, end: Double? = nil, bitDepth: Int) throws -> WAV {
        let input: AVAudioFile
        do { input = try AVAudioFile(forReading: source) } catch { throw Failure.unreadable(error.localizedDescription) }
        let format = input.processingFormat
        let rate = input.fileFormat.sampleRate
        let channels = Int(format.channelCount)
        let first = AVAudioFramePosition(max(0, start) * rate)
        let last = min(input.length, end.map { AVAudioFramePosition($0 * rate) } ?? input.length)
        guard last > first else { throw Failure.empty }
        input.framePosition = first

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-clip-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: out) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: bitDepth == 16 ? 16 : 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        do {
            let output = try AVAudioFile(forWriting: out, settings: settings, commonFormat: format.commonFormat,
                                         interleaved: format.isInterleaved)
            let chunk: AVAudioFrameCount = 32_768
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw Failure.empty }
            var remaining = last - first
            while remaining > 0 {
                let n = AVAudioFrameCount(min(Int64(chunk), remaining))
                try input.read(into: buffer, frameCount: n)
                guard buffer.frameLength > 0 else { break }
                try output.write(from: buffer)
                remaining -= Int64(buffer.frameLength)
            }
            output.close()
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreadable(error.localizedDescription)
        }
        let data = try Data(contentsOf: out)
        return WAV(data: data, sampleRate: rate, channels: channels, frames: last - first)
    }

    /// The WAV's bytes with a LIST/INFO comment (`ICMT`) after its chunks, the RIFF size set to
    /// match. A clip made with a cloned voice goes to Jämmer with `ClonedVoiceMark.note` in it,
    /// Jämmer's own line (the series' provider rules). Bytes that are not a RIFF WAVE come back as they are.
    public static func withComment(_ data: Data, comment: String) -> Data {
        guard data.count >= 12, data.prefix(4) == Data("RIFF".utf8), data.subdata(in: 8..<12) == Data("WAVE".utf8) else { return data }
        func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        var text = Data(comment.utf8)
        text.append(0)
        var list = Data("INFO".utf8) + Data("ICMT".utf8) + u32(text.count) + text
        if text.count % 2 == 1 { list.append(0) }
        var out = data
        // Chunks are word-aligned: a last chunk of odd length without its pad byte gets one.
        if out.count % 2 == 1 { out.append(0) }
        out += Data("LIST".utf8) + u32(list.count) + list
        out.replaceSubrange(4..<8, with: u32(out.count - 8))
        return out
    }

    /// The LIST/INFO comment (`ICMT`) a WAV's bytes carry, or nil.
    public static func comment(of data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count > 12, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], bytes[8..<12] == [0x57, 0x41, 0x56, 0x45] else { return nil }
        func u32(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24 }
        var i = 12
        while i + 8 <= bytes.count {
            let size = u32(i + 4)
            let body = i + 8
            if bytes[i..<(i + 4)] == [0x4c, 0x49, 0x53, 0x54], size >= 4, body + size <= bytes.count,   // "LIST"
               bytes[body..<(body + 4)] == [0x49, 0x4e, 0x46, 0x4f] {                                 // "INFO"
                var j = body + 4
                while j + 8 <= body + size {
                    let n = u32(j + 4)
                    guard j + 8 + n <= body + size else { break }
                    if bytes[j..<(j + 4)] == [0x49, 0x43, 0x4d, 0x54] {                                // "ICMT"
                        let raw = bytes[(j + 8)..<(j + 8 + n)].prefix { $0 != 0 }
                        return String(decoding: raw, as: UTF8.self)
                    }
                    j += 8 + n + (n & 1)
                }
            }
            i = body + size + (size & 1)
        }
        return nil
    }

    /// The format of a WAV file's bytes (for checks): sample rate, channels, bits per sample.
    public static func header(of data: Data) -> (sampleRate: Int, channels: Int, bitsPerSample: Int)? {
        let bytes = [UInt8](data.prefix(4096))
        guard bytes.count > 12, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], bytes[8..<12] == [0x57, 0x41, 0x56, 0x45] else { return nil }
        func u32(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24 }
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        var i = 12
        while i + 8 <= bytes.count {
            let size = u32(i + 4)
            if bytes[i..<(i + 4)] == [0x66, 0x6d, 0x74, 0x20], i + 24 <= bytes.count {  // "fmt "
                return (u32(i + 12), u16(i + 10), u16(i + 22))
            }
            i += 8 + size + (size & 1)
        }
        return nil
    }
}
