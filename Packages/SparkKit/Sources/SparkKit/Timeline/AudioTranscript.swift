import Foundation

// A PLACE FOR TRANSCRIPTS.
//
// The words spoken in one audio clip's FILE, with times in that file (never on the timeline),
// stored on the server (videoproducer `server/src/lib/transcript.ts`, `GET/PUT/DELETE
// …/audio/:id/transcript`). `source` always says whether the sound left the Mac and, if it did,
// to which provider; that is shown beside the transcript. A person's correction sets `edited`,
// and a machine transcript never silently replaces it (`replaceEdited`). Search is local: the
// words are matched here and nothing is sent anywhere. Transcripts go in the project package,
// not on the share page (v1).

/// One stored transcript.
public struct AudioTranscript: Codable, Sendable, Equatable {
    public struct Word: Codable, Sendable, Equatable {
        public var text: String
        public var start: Double
        public var end: Double
        public var confidence: Double?
        public var speaker: String?

        public init(text: String, start: Double, end: Double, confidence: Double? = nil, speaker: String? = nil) {
            self.text = text; self.start = start; self.end = end; self.confidence = confidence; self.speaker = speaker
        }
    }

    public struct Speaker: Codable, Sendable, Equatable {
        public var id: String?
        public var name: String
        public init(id: String? = nil, name: String) { self.id = id; self.name = name }
    }

    /// Who made it, and whether the sound left the Mac (`local`) and to which `provider`.
    public struct Source: Codable, Sendable, Equatable {
        public var app: String?
        public var appVersion: String?
        public var engine: String?
        public var model: String?
        public var local: Bool
        public var provider: String?

        public init(app: String? = nil, appVersion: String? = nil, engine: String? = nil, model: String? = nil, local: Bool, provider: String? = nil) {
            self.app = app; self.appVersion = appVersion; self.engine = engine; self.model = model; self.local = local; self.provider = provider
        }
    }

    public struct Media: Codable, Sendable, Equatable {
        public var duration: Double?
        public var bytes: Double?
        public init(duration: Double?, bytes: Double? = nil) { self.duration = duration; self.bytes = bytes }
    }

    public var id: String?
    public var clipId: String?
    public var language: String?
    public var text: String
    public var words: [Word]
    public var speakers: [Speaker]
    public var source: Source
    public var edited: Bool
    public var media: Media

    public init(id: String? = nil, clipId: String? = nil, language: String? = nil, text: String = "", words: [Word], speakers: [Speaker] = [],
                source: Source, edited: Bool = false, media: Media) {
        self.id = id; self.clipId = clipId; self.language = language; self.text = text; self.words = words
        self.speakers = speakers; self.source = source; self.edited = edited; self.media = media
    }

    enum CodingKeys: String, CodingKey { case id, clipId, language, text, words, speakers, source, edited, media }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        clipId = try c.decodeIfPresent(String.self, forKey: .clipId)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        words = try c.decodeIfPresent([Word].self, forKey: .words) ?? []
        speakers = try c.decodeIfPresent([Speaker].self, forKey: .speakers) ?? []
        source = try c.decodeIfPresent(Source.self, forKey: .source) ?? Source(local: true)
        edited = try c.decodeIfPresent(Bool.self, forKey: .edited) ?? false
        media = try c.decodeIfPresent(Media.self, forKey: .media) ?? Media(duration: nil)
    }

    /// At most this many words (`transcripts.maxWords` in `GET /api/v1/operations`).
    public static let maxWords = 50_000
    /// How far the clip's file may be from the length the transcript was made for.
    public static let durationTolerance = 0.05

    /// The text as the words say it, after a correction.
    public var wordsText: String {
        words.map(\.text).joined(separator: " ").replacingOccurrences(of: #"\s+([,.!?;:])"#, with: "$1", options: .regularExpression)
    }

    /// The transcript no longer fits its clip's file (a replaced file): said, and not exported.
    public func isStale(for clip: AudioTrack) -> Bool {
        guard let made = media.duration, clip.duration > 0 else { return false }
        return abs(made - clip.duration) > Self.durationTolerance + 0.001
    }

    /// Who made it and where the sound went, as one line beside the transcript.
    public var sourceLine: String {
        let who = [source.engine, source.model.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        let by = source.app.map { SiblingRequestText.name($0) } ?? ""
        if source.local {
            if who.isEmpty { return by.isEmpty ? L("transcript.source.local") : L("transcript.source.local.by", by) }
            return by.isEmpty ? L("transcript.source.local.engine", who) : L("transcript.source.local.engineBy", who, by)
        }
        let provider = source.provider?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? L("transcript.source.unknownProvider")
        return L("transcript.source.cloud", provider)
    }

    /// The words that match `query` (case and diacritics folded), with their place: local, nothing sent.
    public func search(_ query: String) -> [(index: Int, word: Word)] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return words.enumerated().map { ($0.offset, $0.element) } }
        let parts = q.split(whereSeparator: \.isWhitespace).map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        var out: [(Int, Word)] = []
        for (i, _) in words.enumerated() {
            guard i + parts.count <= words.count else { break }
            let matches = parts.enumerated().allSatisfy { k, part in
                words[i + k].text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                    .trimmingCharacters(in: .punctuationCharacters).hasPrefix(part.trimmingCharacters(in: .punctuationCharacters))
            }
            if matches { out.append((i, words[i])) }
        }
        return out
    }

    /// The body of a PUT that stores this transcript as it is.
    public func body(replaceEdited: Bool) -> AudioTranscriptBody {
        AudioTranscriptBody(language: language, text: text.isEmpty ? nil : text, words: words, speakers: speakers, source: source,
                            media: AudioTranscriptBody.Media(duration: media.duration ?? 0, bytes: media.bytes), edited: edited,
                            replaceEdited: replaceEdited)
    }
}

/// What a PUT sends.
public struct AudioTranscriptBody: Encodable, Sendable, Equatable {
    public struct Media: Encodable, Sendable, Equatable { public var duration: Double; public var bytes: Double? }
    public var timeBase = "file"
    public var language: String?
    public var text: String?
    public var words: [AudioTranscript.Word]
    public var speakers: [AudioTranscript.Speaker]
    public var source: AudioTranscript.Source
    public var media: Media
    public var edited: Bool
    public var replaceEdited: Bool
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

public extension APIClient {
    /// The clip's transcript, or nil when it has none. A server without transcripts answers a
    /// plain 404 too: `ServerInfo.transcripts` says whether to ask.
    func transcript(clipId: String, projectId: String) async throws -> AudioTranscript? {
        do { return try await get("/api/projects/\(projectId)/audio/\(clipId)/transcript") }
        catch APIError.server(let status, _, _) where status == 404 { return nil }
    }

    struct TranscriptStored: Decodable, Sendable { public var transcript: AudioTranscript; public var replaced: Bool; public var replacedEdited: Bool? }

    func putTranscript(clipId: String, projectId: String, _ body: AudioTranscriptBody) async throws -> TranscriptStored {
        try await put("/api/projects/\(projectId)/audio/\(clipId)/transcript", body)
    }

    func deleteTranscript(clipId: String, projectId: String) async throws {
        do { try await delete("/api/projects/\(projectId)/audio/\(clipId)/transcript") }
        catch APIError.server(let status, _, _) where status == 404 {}
    }
}

// MARK: - The agent API's `audio.setTranscript`

public enum AgentTranscript {
    public static let fields = ["clipId", "projectId", "language", "timeBase", "words", "speakers", "text", "source", "media", "edited", "replaceEdited"]

    static func bad(_ message: String) -> AgentAPIError { AgentAPIError(.badRequest, message) }
    static func refuse(_ reason: String, _ message: String, fields: [String: JSONValue] = [:]) -> AgentAPIError {
        var e = AgentAPIError(.unprocessable, message, reason: reason)
        e.fields = fields
        return e
    }

    /// The body as sent, checked against the clip (`clip`, nil when the project has no such
    /// clip) before anything is stored: the error table of §3b, in its order.
    public static func check(_ params: [String: JSONValue], openProjectId: String, clip: AudioTrack?, clipDeleted: Bool,
                             existing: AudioTranscript?) throws(AgentAPIError) -> AudioTranscriptBody {
        let clipId = params["clipId"]?.stringValue ?? ""
        if let p = params["projectId"]?.stringValue, p != openProjectId {
            throw refuse("wrong_project", "The transcript is for project \(p), but the project open in Flimmer is \(openProjectId).")
        }
        guard let clip else {
            if clipDeleted { throw refuse("clip_deleted", "The clip \(clipId) was removed in Flimmer.") }
            throw refuse("unknown_clip", "There is no audio clip \(clipId) in the open project.")
        }
        guard params["timeBase"]?.stringValue == "file" else {
            throw refuse("wrong_time_base", "timeBase must be \"file\": seconds in the file Flimmer holds for the clip.")
        }
        let decoded: AudioTranscriptBody
        do {
            func value<T: Decodable>(_ key: String, _ type: T.Type) throws -> T? {
                guard let v = params[key], v != .null else { return nil }
                return try JSONDecoder().decode(T.self, from: AgentHTTPResponse.encodeJSON(v))
            }
            guard let words = try value("words", [AudioTranscript.Word].self) else { throw bad("words is required (a list of {text, start, end}).") }
            guard let source = try value("source", AudioTranscript.Source.self) else {
                throw bad("source is required: {engine?, model?, local: true|false, provider?} (whether the sound left the Mac, and to which provider).")
            }
            guard case .object(let media)? = params["media"], let duration = media["duration"]?.doubleValue else {
                throw bad("media.duration is required: the length of the file the words belong to.")
            }
            if let stranger = media.keys.first(where: { $0 != "duration" && $0 != "bytes" }) { throw bad("Unknown field media.\(stranger).") }
            decoded = AudioTranscriptBody(language: params["language"]?.stringValue, text: params["text"]?.stringValue, words: words,
                                          speakers: try value("speakers", [AudioTranscript.Speaker].self) ?? [], source: source,
                                          media: .init(duration: duration, bytes: media["bytes"]?.doubleValue),
                                          edited: params["edited"]?.boolValue ?? false, replaceEdited: params["replaceEdited"]?.boolValue ?? false)
        } catch let error as AgentAPIError { throw error } catch {
            throw bad("The transcript's words, speakers or source are not in the documented form: \(error.localizedDescription)")
        }
        if !decoded.source.local, (decoded.source.provider ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            throw bad("source.provider is required when the sound left the Mac (source.local false).")
        }
        if decoded.words.count > AudioTranscript.maxWords {
            throw AgentAPIError(.tooLarge, "A transcript has at most \(AudioTranscript.maxWords) words.")
        }
        if abs(decoded.media.duration - clip.duration) > AudioTranscript.durationTolerance {
            throw refuse("duration_mismatch", "media.duration is \(decoded.media.duration) s; Flimmer's file for the clip is \(clip.duration) s.",
                         fields: ["expected": .number(clip.duration)])
        }
        var last = 0.0
        for (i, w) in decoded.words.enumerated() {
            if w.start < 0 || w.end < w.start || w.end > clip.duration + AudioTranscript.durationTolerance {
                throw refuse("words_out_of_range", "Word \(i) (\(w.start)–\(w.end) s) is outside 0…\(clip.duration) s or ends before it starts.", fields: ["word": .number(Double(i))])
            }
            if w.start < last - 1e-6 { throw refuse("words_not_ordered", "Word \(i) starts before the word before it.", fields: ["word": .number(Double(i))]) }
            last = w.start
        }
        if existing?.edited == true, !decoded.replaceEdited {
            throw AgentAPIError(.notAvailable, "The clip has a transcript a person corrected in Flimmer; send replaceEdited: true to replace it.", reason: "edited_exists")
        }
        return decoded
    }

    /// The answer: `{"transcript": {id, words: <count>, language, replaced, replacedEdited}}`.
    public static func answer(_ stored: APIClient.TranscriptStored) -> JSONValue {
        .object(["transcript": .object([
            "id": stored.transcript.id.map(JSONValue.string) ?? .null, "words": .number(Double(stored.transcript.words.count)),
            "language": stored.transcript.language.map(JSONValue.string) ?? .null, "replaced": .bool(stored.replaced),
            "replacedEdited": .bool(stored.replacedEdited ?? false),
        ])])
    }

    /// `audio.getTranscript`'s answer.
    public static func json(_ t: AudioTranscript) -> JSONValue {
        (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(t))).map { .object(["transcript": $0]) } ?? .null
    }

    /// The published schema of `words`, `speakers`, `source` and `media` (closed).
    public static var wordsSchema: JSONValue {
        .object(["type": "array", "items": .object(["type": "object", "additionalProperties": false, "required": .array(["text", "start", "end"]),
            "properties": .object(["text": .object(["type": "string"]), "start": .object(["type": "number", "minimum": 0, "description": "Seconds in the clip's file."]),
                                   "end": .object(["type": "number", "minimum": 0]), "confidence": .object(["type": "number", "minimum": 0, "maximum": 1]),
                                   "speaker": .object(["type": "string", "description": "The speaker's name."])])])])
    }
    public static var speakersSchema: JSONValue {
        .object(["type": "array", "items": .object(["type": "object", "additionalProperties": false, "required": .array(["name"]),
            "properties": .object(["id": .object(["type": "string"]), "name": .object(["type": "string"])])])])
    }
    public static var sourceSchema: JSONValue {
        .object(["type": "object", "additionalProperties": false, "required": .array(["local"]),
            "properties": .object(["app": .object(["type": "string"]), "appVersion": .object(["type": "string"]), "engine": .object(["type": "string"]),
                                   "model": .object(["type": "string"]),
                                   "local": .object(["type": "boolean", "description": "true: the sound never left the Mac. false: it went to `provider`."]),
                                   "provider": .object(["type": "string", "description": "Where the sound went (required when local is false)."])])])
    }
    public static var mediaSchema: JSONValue {
        .object(["type": "object", "additionalProperties": false, "required": .array(["duration"]),
            "properties": .object(["duration": .object(["type": "number", "description": "The file's length in seconds; within 0.05 s of Flimmer's."]),
                                   "bytes": .object(["type": "number"])])])
    }
}
