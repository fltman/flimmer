import Foundation

/// A transcript as subtitles: SRT and WebVTT, built here from the
/// stored words; nothing is sent anywhere.
///
/// Cues are made from the words that fall inside the clip's own part of its file
/// (`startTime…endTime`), in TIMELINE time (`timelineOffset + (t − startTime)`), so the file can
/// be laid beside the film. A new cue starts at a pause longer than 0.6 s, at a change of
/// speaker, or when the cue would be longer than 2 lines of 42 characters or last longer than
/// 7 s. A stale transcript (made for a file of another length) is not exported.
public enum TranscriptSubtitles {
    public enum Format: String, Sendable, CaseIterable {
        case srt, vtt
        public var fileExtension: String { rawValue }
    }

    public struct Cue: Sendable, Equatable {
        public var start: Double
        public var end: Double
        /// One or two lines.
        public var lines: [String]
    }

    public static let maxPause = 0.6
    public static let maxLineCharacters = 42
    public static let maxLines = 2
    public static let maxSeconds = 7.0

    /// Where the clip's part of its file lies on the timeline.
    public struct Placement: Sendable, Equatable {
        public var startTime: Double
        public var endTime: Double
        public var timelineOffset: Double
        public init(startTime: Double, endTime: Double, timelineOffset: Double) {
            self.startTime = startTime; self.endTime = endTime; self.timelineOffset = timelineOffset
        }
        public init(_ clip: AudioTrack) {
            self.init(startTime: clip.startTime, endTime: clip.endTime, timelineOffset: clip.timelineOffset)
        }
    }

    public static func cues(_ transcript: AudioTranscript, placement: Placement) -> [Cue] {
        let words = transcript.words.filter { $0.start >= placement.startTime - 1e-6 && $0.end <= placement.endTime + 1e-6 && !$0.text.isEmpty }
        func at(_ t: Double) -> Double { max(0, placement.timelineOffset + (t - placement.startTime)) }
        var cues: [Cue] = []
        var current: [AudioTranscript.Word] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            cues.append(Cue(start: at(first.start), end: at(max(last.end, first.start)), lines: lines(of: current.map(\.text))))
            current = []
        }
        for word in words {
            if let last = current.last, let first = current.first {
                let pause = word.start - last.end > maxPause
                let speaker = word.speaker != last.speaker
                let tooLong = word.end - first.start > maxSeconds
                let tooMuch = lines(of: current.map(\.text) + [word.text]).count > maxLines
                if pause || speaker || tooLong || tooMuch { flush() }
            }
            current.append(word)
        }
        flush()
        return cues
    }

    /// The words as lines of at most 42 characters (a word longer than that stands alone).
    static func lines(of words: [String]) -> [String] {
        var out: [String] = []
        var line = ""
        for word in words {
            if line.isEmpty { line = word }
            else if line.count + 1 + word.count <= maxLineCharacters { line += " " + word }
            else { out.append(line); line = word }
        }
        if !line.isEmpty { out.append(line) }
        return out
    }

    /// The file's text, or nil when there is nothing to export (no words in the clip's part, or stale).
    public static func file(_ transcript: AudioTranscript, clip: AudioTrack, format: Format) -> String? {
        guard !transcript.isStale(for: clip) else { return nil }
        let list = cues(transcript, placement: Placement(clip))
        guard !list.isEmpty else { return nil }
        return render(list, format: format)
    }

    public static func render(_ cues: [Cue], format: Format) -> String {
        switch format {
        case .srt:
            return cues.enumerated().map { i, cue in
                "\(i + 1)\n\(stamp(cue.start, separator: ",")) --> \(stamp(cue.end, separator: ","))\n\(cue.lines.joined(separator: "\n"))\n"
            }.joined(separator: "\n")
        case .vtt:
            // A cue's text may not hold "-->"; "<" and "&" are written as entities.
            let body = cues.map { cue in
                let text = cue.lines.map { $0.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "-->", with: "→") }
                return "\(stamp(cue.start, separator: ".")) --> \(stamp(cue.end, separator: "."))\n\(text.joined(separator: "\n"))\n"
            }.joined(separator: "\n")
            return "WEBVTT\n\n" + body
        }
    }

    /// `HH:MM:SS,mmm` (SRT) or `HH:MM:SS.mmm` (WebVTT).
    static func stamp(_ seconds: Double, separator: String) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, separator, ms % 1000)
    }
}

/// A clip split in two: the new part is a copy of the same file, so the transcript is copied to
/// it as it is (its words' times are in that file, which is the same), and each part shows and
/// exports the words of its own range (`startTime…endTime`).
public enum TranscriptSplit {
    /// Copies the transcript of `from` to `to`, if `from` has one. Returns whether one was copied.
    @discardableResult
    public static func copy(api: APIClient, projectId: String, from: String, to: String) async -> Bool {
        guard let transcript = try? await api.transcript(clipId: from, projectId: projectId) else { return false }
        return (try? await api.putTranscript(clipId: to, projectId: projectId, transcript.body(replaceEdited: true))) != nil
    }
}

/// The words of a clip drawn under it on the timeline, when the zoom leaves room for them.
public enum TranscriptOnTimeline {
    /// Below this many points per second the words are not drawn (they would not be readable).
    public static let minPixelsPerSecond = 60.0
    /// Roughly how wide a character of the caption font is, for leaving out words that would overlap.
    public static let characterWidth = 6.0

    public struct Placed: Sendable, Equatable {
        /// Points from the clip's left edge.
        public var x: Double
        public var text: String
    }

    /// The words inside the clip's part, at their place; a word that would run into the one
    /// before it is left out (it is still in `spokenText`).
    public static func layout(_ transcript: AudioTranscript, clip: AudioTrack, pixelsPerSecond: Double) -> [Placed] {
        guard pixelsPerSecond >= minPixelsPerSecond, !transcript.isStale(for: clip) else { return [] }
        var out: [Placed] = []
        var freeFrom = -Double.infinity
        for word in transcript.words where word.start >= clip.startTime - 1e-6 && word.start < clip.endTime && !word.text.isEmpty {
            let x = (word.start - clip.startTime) * pixelsPerSecond
            guard x >= freeFrom else { continue }
            out.append(Placed(x: x, text: word.text))
            freeFrom = x + Double(word.text.count) * characterWidth + characterWidth
        }
        return out
    }

    /// Everything said in the clip's part, as text (what a screen reader is told).
    public static func spokenText(_ transcript: AudioTranscript, clip: AudioTrack) -> String {
        transcript.words.filter { $0.start >= clip.startTime - 1e-6 && $0.start < clip.endTime }.map(\.text).joined(separator: " ")
    }
}
