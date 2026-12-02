import Foundation

/// Speech made with a cloned voice, marked as such (the series' provider rules: "a cloned voice
/// is marked as cloned in the project and in exported files' metadata where the format allows it").
///
/// The mark is on the clip (videoproducer `lib/cloned-voice.ts`, the clips' JSON `clonedVoice`,
/// `ServerInfo.clonedVoice`): the app sets it when it puts a voice-over or a radio play's line
/// made with one of the user's own cloned voices on the timeline; the server gives a take its
/// original's, marks a WAV whose comment says so, and writes it in every export that has room.
/// The words are Jämmer's, from its Overdub ("gjort med en klonad röst" / "made with a cloned
/// voice"), and in metadata Jämmer's English line (`note`).
public struct ClonedVoiceMark: Codable, Sendable, Hashable {
    /// The voice's name, as the voice list said when the sound was made.
    public var voiceName: String
    /// The service that made the sound ("elevenlabs").
    public var provider: String
    /// The voice model, nil when not known (a voice-over does not keep its model).
    public var model: String?

    public init(voiceName: String, provider: String = ClonedVoiceMark.elevenLabs, model: String? = nil) {
        self.voiceName = voiceName
        self.provider = provider
        self.model = model
    }

    public static let elevenLabs = "elevenlabs"

    /// The line's beginning: Jämmer's own words (`Overdub.syntheticNote`), and the server's.
    public static let notePrefix = "Contains speech made with a cloned voice: "

    /// The line a file's metadata carries, in English as metadata is (Jämmer's words):
    /// "Contains speech made with a cloned voice: Påhittad röst (elevenlabs, eleven_multilingual_v2)."
    public var note: String {
        let how = model.map { "\(provider), \($0)" } ?? provider
        return "\(Self.notePrefix)\(voiceName) (\(how))."
    }

    /// The mark a file's comment says (Jämmer's Overdub writes the line in an exported WAV), or nil:
    /// the first voice the line names.
    public init?(note: String?) {
        guard let note, note.hasPrefix(Self.notePrefix) else { return nil }
        let rest = note.dropFirst(Self.notePrefix.count)
        guard let open = rest.range(of: " ("), let close = rest[open.upperBound...].firstIndex(of: ")") else { return nil }
        let name = rest[..<open.lowerBound].trimmingCharacters(in: .whitespaces)
        let inside = rest[open.upperBound..<close].split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !name.isEmpty, let provider = inside.first, !provider.isEmpty else { return nil }
        self.init(voiceName: name, provider: provider, model: inside.count > 1 && !inside[1].isEmpty ? inside[1] : nil)
    }

    /// As the agent API and the plan's answers carry it: `{"voiceName", "provider", "model"}`.
    public var json: JSONValue {
        .object(["voiceName": .string(voiceName), "provider": .string(provider), "model": model.map(JSONValue.string) ?? .null])
    }

    /// What the clip's details say, in the app's language: "Gjort med en klonad röst: Påhittad röst".
    public var detailText: String { L("clonedVoice.detail", voiceName) }
}
