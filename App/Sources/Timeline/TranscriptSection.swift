import SwiftUI
import SparkKit
import UniformTypeIdentifiers

/// The clip's transcript in its mixer, and a film's in its shot's takes (v1): where it came
/// from (and whether the sound left the Mac), whether it is corrected or no longer fits the
/// file, a local search over its words (nothing is sent anywhere), and a correction of one word
/// at a time (text only; the times stay), which marks the transcript corrected. A correction is
/// one undo step.
struct TranscriptSection: View {
    struct Context {
        let api: APIClient
        let projectId: String
        let canEdit: Bool
        weak var undoManager: UndoManager?
    }

    /// Whose words: an audio clip's, or a film's own sound (the take's asset).
    enum Owner {
        case clip(AudioTrack)
        case film(assetId: String, name: String)

        var target: TranscriptTarget {
            switch self {
            case .clip(let track): .clip(track.id)
            case .film(let id, _): .asset(id)
            }
        }
        var clip: AudioTrack? { if case .clip(let track) = self { track } else { nil } }
    }

    let owner: Owner
    let context: Context

    init(track: AudioTrack, context: Context) { self.owner = .clip(track); self.context = context }
    init(film assetId: String, name: String, context: Context) { self.owner = .film(assetId: assetId, name: name); self.context = context }

    enum Loaded: Equatable { case loading, none, unavailable, some(AudioTranscript) }
    @State private var loaded: Loaded = .loading
    /// A take of another clip (`sourceTrackId`) without words of its own, whose original has some.
    @State private var originalHasOne = false
    @State private var query = ""
    @State private var editing: Int?
    @State private var draft = ""
    @State private var failure: String?

    /// At most this many words are listed at once (a search narrows them).
    static let shownWords = 200

    var body: some View {
        Section {
            switch loaded {
            case .loading:
                ProgressView().controlSize(.small)
            case .unavailable:
                Text(L("transcript.unavailable")).font(.caption).foregroundStyle(.secondary)
            case .none:
                if originalHasOne {
                    // Nothing is copied: the take may be cut differently from its original.
                    StatusLabel(.info, L("transcript.none.originalHasOne"), prominent: false).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("timeline.audio.transcript.originalHasOne")
                } else {
                    Text(L("transcript.none")).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("timeline.audio.transcript.none")
                }
            case .some(let transcript):
                content(transcript)
            }
            if let failure { StatusLabel(.error, failure).font(.caption) }
        } header: {
            Text(L("transcript.title"))
        }
        .task(id: TranscriptChanges.shared.generation[owner.target.id, default: 0]) { await load() }
    }

    @ViewBuilder
    private func content(_ transcript: AudioTranscript) -> some View {
        StatusLabel(.info, transcript.sourceLine, prominent: false).font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("timeline.audio.transcript.source")
        if transcript.edited {
            Text(L("transcript.edited")).font(.caption).foregroundStyle(.secondary)
        }
        if let track = owner.clip {
            if transcript.isStale(for: track) {
                StatusLabel(.warning, L("transcript.stale")).font(.caption)
            }
            // Subtitles of the clip's part, in timeline time (built here; nothing is sent anywhere).
            // A film's words are in the story's subtitles (the timeline's Export menu).
            Menu(L("transcript.export")) {
                ForEach(TranscriptSubtitles.Format.allCases, id: \.self) { format in
                    // action: timeline.klippetsUndertexterSrtVtt
                    Button(format == .srt ? L("transcript.export.srt") : L("transcript.export.vtt")) { export(transcript, clip: track, as: format) }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(transcript.isStale(for: track))
            .help(L("transcript.export.help"))
            .accessibilityIdentifier("timeline.audio.transcript.export")
        }
        // action: timeline.sokITranskriptet
        TextField(L("transcript.search"), text: $query)
            .followsAccessibilityValue($query)
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("timeline.audio.transcript.search")
        let hits = transcript.search(query)
        if hits.isEmpty {
            Text(L("transcript.noHits")).font(.caption).foregroundStyle(.secondary)
        }
        ForEach(hits.prefix(Self.shownWords), id: \.index) { hit in
            HStack(alignment: .firstTextBaseline) {
                Text(TimelineScreen.timecode(hit.word.start)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .leading)
                if editing == hit.index {
                    // action: timeline.rattaEttOrd
                    TextField(L("transcript.word"), text: $draft)
                        .followsAccessibilityValue($draft)
                        .onSubmit { Task { await correct(transcript, at: hit.index) } }
                        .accessibilityIdentifier("timeline.audio.transcript.wordField")
                } else {
                    Text(verbatim: hit.word.text)
                    Spacer()
                    // action: timeline.rattaEttOrd
                    Button(L("transcript.correct")) { editing = hit.index; draft = hit.word.text }
                        .buttonStyle(.borderless).font(.caption)
                        .disabled(!context.canEdit)
                }
            }
        }
        if hits.count > Self.shownWords {
            Text(L("transcript.more", count: hits.count - Self.shownWords)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func export(_ transcript: AudioTranscript, clip track: AudioTrack, as format: TranscriptSubtitles.Format) {
        guard let text = TranscriptSubtitles.file(transcript, clip: track, format: format) else {
            failure = L("transcript.export.nothing")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        let base = (track.originalName as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(base.isEmpty ? L("transcript.title") : base).\(format.fileExtension)"
        guard let url = panel.chosenURL() else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            failure = nil
        } catch {
            failure = L("transcript.export.failed", UserFacingError.message(for: error))
        }
    }

    private func load() async {
        // A server without transcripts says so once; the clip's own 404 means "none".
        guard (try? await context.api.account())?.server?.transcripts == true else { loaded = .unavailable; return }
        do { loaded = try await context.api.transcript(owner.target, projectId: context.projectId).map(Loaded.some) ?? .none }
        catch { failure = UserFacingError.message(for: error); loaded = .none }
        // A take without words whose original has them: said, never copied.
        if loaded == .none, let track = owner.clip, let original = track.sourceTrackId {
            let theirs = try? await context.api.transcript(.clip(original), projectId: context.projectId)
            originalHasOne = TranscriptOrigin.originalHasOne(clip: track, own: nil, original: theirs)
        } else {
            originalHasOne = false
        }
    }

    /// One word's text, the times as they were: the transcript is corrected from now on.
    private func correct(_ transcript: AudioTranscript, at index: Int) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = nil
        guard !text.isEmpty, transcript.words.indices.contains(index), text != transcript.words[index].text else { return }
        var next = transcript
        next.words[index].text = text
        next.text = next.wordsText
        next.edited = true
        do {
            let stored = try await context.api.putTranscript(owner.target, projectId: context.projectId, next.body(replaceEdited: true))
            loaded = .some(stored.transcript)
            failure = nil
            if let undoManager = context.undoManager {
                TranscriptUndo.register(on: undoManager, name: L("transcript.undo.correct"), api: context.api, projectId: context.projectId,
                                        target: owner.target, back: transcript, forth: stored.transcript)
            }
        } catch {
            failure = UserFacingError.message(for: error)
        }
    }
}

/// The clip's words under it on the timeline, when the zoom leaves
/// room (`TranscriptOnTimeline.minPixelsPerSecond`): each word at its place, following the trim.
/// A screen reader gets everything said in the clip's part as text. The transcript is fetched
/// once per clip (again after a change), only while the words can be shown.
struct TimelineClipWords: View {
    let track: AudioTrack
    let pixelsPerSecond: Double
    let api: APIClient
    let projectId: String
    @State private var transcript: AudioTranscript?

    var body: some View {
        let show = pixelsPerSecond >= TranscriptOnTimeline.minPixelsPerSecond
        ZStack(alignment: .bottomLeading) {
            if show, let transcript {
                ForEach(Array(TranscriptOnTimeline.layout(transcript, clip: track, pixelsPerSecond: pixelsPerSecond).enumerated()), id: \.offset) { _, word in
                    Text(verbatim: word.text)
                        .font(.caption2).lineLimit(1).fixedSize()
                        .padding(.horizontal, 2)
                        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6), in: .rect(cornerRadius: 2))
                        .offset(x: word.x)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(transcript.map { L("timeline.audio.words.spoken", TranscriptOnTimeline.spokenText($0, clip: track)) } ?? "")
        .accessibilityHidden(transcript == nil)
        .task(id: show ? TranscriptChanges.shared.generation[track.id, default: 0] : -1) {
            guard show else { return }
            transcript = try? await api.transcript(clipId: track.id, projectId: projectId)
        }
    }
}
