import Foundation
import CryptoKit

/// The id a paid JSON run is sent with (`clientRunId`), kept until the run has its
/// answer: the shot suggestions and the relationship graph. A try after a lost answer (the app's
/// time limit, a lost network, the window closed) sends the SAME id, and a server that keeps runs
/// answers it with the saved answer: the model is not paid twice. The server's side is
/// videoproducer lib/tool-runs.ts; 409 `run_in_progress` while the first try is
/// still on its way is waited out here, and only then given up on.
///
/// `key` names the tool and what it is asked about (the scenes); `input` is what the call sends
/// the model (the scenes and their shots as they are now, the screenplay's text), kept as its
/// SHA-256 beside the id. The id holds only for the same input: when the input has changed
/// since the try that lost its answer (a shot was edited meanwhile), the run gets a new id and
/// the paid call asks the model as usual, so a saved answer is never given for other input.
@MainActor
public final class PaidRunIds {
    /// The id of each key's run that has no answer yet, with the digest of the input it was sent with.
    private var ids: [String: (id: String, input: String)] = [:]
    /// The pauses between two tries while the server says the run is still on its way (2, 4, 8,
    /// 16 and 30 s, as the Copilot's wait); tests make them short.
    public var waits: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30)]
    /// How a pause is waited (tests replace it).
    public var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    public init() {}

    /// The id for a run of `key` with `input`: the one of the last try that got no answer when
    /// it was sent with the same input, else a new one.
    public func id(for key: String, input: String) -> String {
        let digest = PaidRunInput.digest(input)
        if let kept = ids[key], kept.input == digest { return kept.id }
        let id = UUID().uuidString.lowercased()
        ids[key] = (id, digest)
        return id
    }

    /// The run of `key` has its answer: the next run of it is a new one (and paid again).
    public func landed(_ key: String) { ids[key] = nil }

    /// Runs `work` with the id of `key` and `input`. An answer, or a refusal of the server (which is the run's
    /// answer too, and kept under the id), lets the id go; a lost answer (no answer at all) keeps
    /// it for the next try. 409 `run_in_progress` is tried again with the same id after each of
    /// `waits`, which costs nothing; after the last it is thrown.
    public func run<T: Sendable>(_ key: String, input: String, _ work: @Sendable (String) async throws -> T) async throws -> T {
        let id = id(for: key, input: input)
        var pauses = waits[...]
        while true {
            do {
                let value = try await work(id)
                landed(key)
                return value
            } catch {
                guard case APIError.server(let status, _, let answer) = error else { throw error }   // no answer: the id stays
                if status == 409, answer?.code == ServerErrorCode.runInProgress.rawValue {
                    // Still on its way at the server: asked again for nothing; after the last
                    // pause the id stays, and the next try gets the answer the server keeps.
                    guard let pause = pauses.popFirst() else { throw error }
                    try await sleep(pause)
                    continue
                }
                landed(key)
                throw error
            }
        }
    }
}

/// What a paid run sends the model, as text to compare (`PaidRunIds`): two inputs are the same
/// question only when this text is the same.
public enum PaidRunInput {
    /// The SHA-256 of `input`, in hex: what is kept beside a run's id.
    public static func digest(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// What the shot suggestions send (videoproducer routes/suggestions.ts reads it from the
    /// database): the chosen scenes (all when nil) with their story, name and description, and
    /// each shot's name, description, dialogue, type, camera movement, length, order and status.
    @MainActor
    public static func shotSuggestions(_ store: ProjectStore, sceneIds: [String]?) -> String {
        let scenes = store.scenes.filter { sceneIds?.contains($0.id) ?? true }
        return scenes.map { ref in
            let shots = store.shots(in: ref.id).sorted { $0.sortOrder < $1.sortOrder }.map { shot in
                [shot.id, shot.name, shot.description ?? "", shot.dialogue ?? "", shot.shotType?.rawValue ?? "",
                 shot.cameraMovement ?? "", shot.duration.map { "\($0)" } ?? "", "\(shot.sortOrder)", shot.status.rawValue]
                    .joined(separator: "\u{1F}")
            }
            return ([ref.story.name, ref.id, ref.scene.name, ref.scene.description ?? ""] + shots).joined(separator: "\u{1E}")
        }.joined(separator: "\u{1D}")
    }
}
