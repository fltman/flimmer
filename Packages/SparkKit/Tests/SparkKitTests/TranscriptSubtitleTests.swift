import Foundation
import Testing
@testable import SparkKit

/// A transcript as SRT and WebVTT, and its words under the clip on the timeline (made-up words).
@Suite struct TranscriptSubtitleTests {
    static func word(_ text: String, _ start: Double, _ end: Double, speaker: String? = nil) -> AudioTranscript.Word {
        .init(text: text, start: start, end: end, speaker: speaker)
    }

    static let transcript = AudioTranscript(words: [
        word("God", 0.4, 0.6), word("morgon.", 0.62, 1.1),
        // A pause of more than 0.6 s: a new cue.
        word("Båten", 2.0, 2.3), word("går", 2.35, 2.6), word("klockan", 2.7, 3.1), word("sju.", 3.15, 3.5),
        // Another speaker: a new cue.
        word("Jag", 3.6, 3.8, speaker: "s2"), word("vet.", 3.85, 4.2, speaker: "s2"),
    ], source: .init(local: true), media: .init(duration: 6))

    static func clip(start: Double = 0, end: Double = 6, offset: Double = 10, duration: Double = 6) -> AudioTrack {
        AudioTrack(id: "c1", url: "/uploads/audio/a.wav", duration: duration, startTime: start, endTime: end, timelineOffset: offset)
    }

    @Test func cuesBreakAtAPauseAndASpeakerInTimelineTime() {
        let cues = TranscriptSubtitles.cues(Self.transcript, placement: .init(Self.clip()))
        #expect(cues.map(\.lines) == [["God morgon."], ["Båten går klockan sju."], ["Jag vet."]])
        #expect(cues.first?.start == 10.4)
        #expect(abs((cues.last?.end ?? 0) - 14.2) < 1e-9)
    }

    @Test func aTrimmedClipExportsItsOwnPartOnly() {
        // The clip plays 2.0…3.5 of its file from 20 s on the timeline.
        let cues = TranscriptSubtitles.cues(Self.transcript, placement: .init(Self.clip(start: 2, end: 3.5, offset: 20)))
        #expect(cues.map(\.lines) == [["Båten går klockan sju."]])
        #expect(cues.first?.start == 20)
    }

    @Test func longCuesWrapAtFortyTwoCharactersAndTwoLines() {
        let many = (0..<30).map { Self.word("ordet\($0)", Double($0) * 0.2, Double($0) * 0.2 + 0.15) }
        let cues = TranscriptSubtitles.cues(AudioTranscript(words: many, source: .init(local: true), media: .init(duration: 6)), placement: .init(Self.clip()))
        #expect(cues.count > 1)
        for cue in cues {
            #expect(cue.lines.count <= 2)
            #expect(cue.lines.allSatisfy { $0.count <= 42 })
            #expect(cue.end - cue.start <= 7)
        }
        #expect(cues.flatMap(\.lines).joined(separator: " ").split(separator: " ").count == 30, "no word is lost")
    }

    @Test func srtAndWebVTT() throws {
        let srt = try #require(TranscriptSubtitles.file(Self.transcript, clip: Self.clip(), format: .srt))
        #expect(srt.hasPrefix("1\n00:00:10,400 --> 00:00:11,100\nGod morgon.\n\n2\n00:00:12,000 --> 00:00:13,500\nBåten går klockan sju.\n"))
        let vtt = try #require(TranscriptSubtitles.file(Self.transcript, clip: Self.clip(), format: .vtt))
        #expect(vtt.hasPrefix("WEBVTT\n\n00:00:10.400 --> 00:00:11.100\nGod morgon.\n"))
        let odd = TranscriptSubtitles.render([.init(start: 3725.5, end: 3726, lines: ["a < b & c --> d"])], format: .vtt)
        #expect(odd.contains("01:02:05.500 --> 01:02:06.000\na &lt; b &amp; c → d"))
    }

    @Test func aStaleTranscriptOrNoWordsExportsNothing() {
        #expect(TranscriptSubtitles.file(Self.transcript, clip: Self.clip(duration: 9), format: .srt) == nil, "made for another file")
        #expect(TranscriptSubtitles.file(Self.transcript, clip: Self.clip(start: 4.5, end: 6), format: .srt) == nil)
    }

    @Test func wordsUnderTheClipWhenTheZoomLeavesRoom() {
        let clip = Self.clip(start: 2, end: 6)
        #expect(TranscriptOnTimeline.layout(Self.transcript, clip: clip, pixelsPerSecond: 30).isEmpty, "too far out")
        let placed = TranscriptOnTimeline.layout(Self.transcript, clip: clip, pixelsPerSecond: 100)
        #expect(placed.first == .init(x: 0, text: "Båten"))
        // "går" at 35 pt would run into "Båten" (5 characters) and "sju." at 115 into "klockan": left out.
        #expect(placed.map(\.text) == ["Båten", "klockan", "Jag", "vet."])
        #expect(TranscriptOnTimeline.spokenText(Self.transcript, clip: clip) == "Båten går klockan sju. Jag vet.")
    }
}
