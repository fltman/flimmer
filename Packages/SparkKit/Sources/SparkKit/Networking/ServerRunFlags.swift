import Foundation

/// What a server says about the paid runs it stops and keeps, beside `ServerInfo`
/// in `server` of `GET /api/auth/me` (videoproducer `lib/run-flags.ts`). Read on its own, so that
/// `ServerInfo` stays as it is.
public struct ServerRunFlags: Decodable, Sendable, Equatable {
    /// `DELETE /api/jobs/wf-…` cancels a running workflow: no step after the stop starts, and
    /// nothing that answers after it is stored. Nil: a server from before that (the DELETE is 404);
    /// a stop of a workflow then says that the server cannot cancel it.
    public var workflowCancel: Bool?
    /// `POST …/suggestions/analyze` takes `clientRunId` and keeps the answer under it: the same id
    /// again gets the saved answer and the model is not paid twice. Nil: a server from before
    /// that, which refuses the field; the shot suggestions then send no id.
    public var suggestionRunIds: Bool?

    public init(workflowCancel: Bool? = nil, suggestionRunIds: Bool? = nil) {
        self.workflowCancel = workflowCancel
        self.suggestionRunIds = suggestionRunIds
    }

    enum CodingKeys: String, CodingKey { case workflowCancel, suggestionRunIds }

    /// Anything but a JSON boolean counts as not said.
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        workflowCancel = (try? c?.decodeIfPresent(Bool.self, forKey: .workflowCancel)) ?? nil
        suggestionRunIds = (try? c?.decodeIfPresent(Bool.self, forKey: .suggestionRunIds)) ?? nil
    }
}

public extension APIClient {
    /// A yes is remembered for the server (by its address) for as long as the app runs; a no is
    /// asked again next time, as `serverKeepsToolRuns`.
    private static let knownRunFlags = RunFlagsMemory()

    /// What the server says about the runs it stops and keeps; nil when it could not be asked.
    func serverRunFlags() async -> ServerRunFlags? {
        if let known = Self.knownRunFlags.flags(for: baseURL) { return known }
        struct Me: Decodable {
            let server: ServerRunFlags?
            enum CodingKeys: String, CodingKey { case server }
            init(from decoder: Decoder) throws {
                // A `server` that is not an object is a server that says nothing.
                server = try? decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(ServerRunFlags.self, forKey: .server)
            }
        }
        guard let me: Me = try? await getEnvelope("/api/auth/me") else { return nil }
        let flags = me.server ?? ServerRunFlags()
        Self.knownRunFlags.remember(flags, for: baseURL)
        return flags
    }

    /// The shot suggestions keep their answer by the app's id (`ServerRunFlags.suggestionRunIds`).
    func serverKeepsSuggestionRuns() async -> Bool {
        await serverRunFlags()?.suggestionRunIds == true
    }
}

/// The run flags a server has said yes to, by its address (only a full yes is kept: a server that
/// is updated while the app runs is asked again until it says it).
final class RunFlagsMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [URL: ServerRunFlags] = [:]

    func flags(for url: URL) -> ServerRunFlags? { lock.withLock { known[url] } }

    func remember(_ flags: ServerRunFlags, for url: URL) {
        guard flags.workflowCancel == true, flags.suggestionRunIds == true else { return }
        lock.withLock { known[url] = flags }
    }
}
