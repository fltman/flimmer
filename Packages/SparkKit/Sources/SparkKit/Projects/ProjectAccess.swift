import Foundation
import Observation

/// THE ONE OWNER OF "THIS USER NO LONGER REACHES THE OPEN PROJECT" (block 403→404).
///
/// The server answers somebody with no role in a project exactly as it answers an id that does
/// not exist (404 `not_found`, byte for byte), and tells a member who was taken out of a project
/// at once: `project:access-removed` on the event socket, and the frame `removed` on the canvas and
/// screenplay channels. The signals come in any order, and some never come (a channel that is
/// down). Every one of them is reported here, and here alone it is decided:
///  - the FIRST signal that says "gone" closes the project (`onLost`, once);
///  - a LATER one only refines why (`.unknown` → `.removed`/`.trashed`, a name filled in:
///    `onRefined`), as `projectTrashed` fills in who did it in a notice already shown. Nothing
///    closes twice and nothing counts the unsaved again.
///
/// A 404 for a THING in the project (a shot, a scene, a track, a comment, a file) does not say
/// whether the thing or the access is gone; the bytes are the same on purpose. Then this asks the
/// server once, `GET /api/projects/:id` (`probe`): 200, the thing is gone and the error is shown as
/// before; 404, the access is (`.lost(.unknown)`). One probe at a time: everyone who asks while
/// one is on its way gets its answer (continuations, no time). After a 200, a missing FILE does
/// not ask again for `mediaQuietSeconds` (a canvas can have many files that really are missing).
/// Nothing is decided on a thing's 404 alone, as `ProjectElsewhere` decides from what the app
/// knows and never guesses from an error.
@MainActor
@Observable
public final class ProjectAccess {
    /// Why the project was lost. The server says nothing about why it answers 404 (on purpose):
    /// `.unknown` until an event or a frame says it.
    public enum Reason: Sendable, Equatable {
        /// Taken out of the project; `byName` empty when only the channel said so.
        case removed(byName: String)
        /// The project went to the trash; `byName` empty when only the channel said so.
        case trashed(byName: String)
        /// The server answers 404 for the project itself and does not say why.
        case unknown

        /// The agent API's `error.reason` (AgentGuide: 404 `not_found`).
        public var agentReason: String {
            switch self {
            case .removed: "access_removed"
            case .trashed: "project_trashed"
            case .unknown: "no_access_or_gone"
            }
        }

        func sameKind(as other: Reason) -> Bool {
            switch (self, other) {
            case (.removed, .removed), (.trashed, .trashed), (.unknown, .unknown): true
            default: false
            }
        }

        /// How much it says: a later signal may say more, never less.
        var rank: Int {
            switch self {
            case .unknown: 0
            case .removed(let name), .trashed(let name): name.isEmpty ? 1 : 2
            }
        }
    }

    public enum State: Sendable, Equatable {
        case open
        case lost(Reason)
    }

    /// One of the signals (block 403→404, plan 3.1).
    public enum Signal: Sendable, Equatable {
        /// `project:access-removed`: the user was taken out of the project, by `byName`.
        case accessRemovedEvent(byName: String)
        /// The canvas or screenplay channel's frame `removed`.
        case removedFrame
        /// `project:trashed`, or the canvas channel's `trashed`.
        case trashed(byName: String)
        /// 404 for the project's own route (canvas save, its GET, the journal's replay), or 403
        /// `not_a_member` from an older server.
        case projectNotFound
        /// 404 for a thing in the project: probed.
        case thingNotFound
        /// 404 for one of the project's own files (a player, a sound's HEAD): probed, not again
        /// for `mediaQuietSeconds` after a 200.
        case mediaNotFound
        /// A channel's handshake was refused (404, or 403 from an older server): probed.
        case handshakeRefused
    }

    public private(set) var state: State = .open
    /// How many times the server was asked (`probe`): for the tests' "exactly one".
    public private(set) var probes = 0
    /// The first signal that said "gone": the project closes (called once).
    @ObservationIgnored public var onLost: (@MainActor (Reason) -> Void)?
    /// A later signal said more about why (the open notice changes its words).
    @ObservationIgnored public var onRefined: (@MainActor (Reason) -> Void)?

    public static let mediaQuietSeconds: TimeInterval = 30

    @ObservationIgnored private let probe: @Sendable () async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var waiting: [CheckedContinuation<Bool, Never>]?
    @ObservationIgnored private var lastReachable: Date?

    /// `probe`: asks the server for the project itself (`ProjectAccess.probe(api:projectId:)`);
    /// throws what the server answered.
    public init(now: @escaping @Sendable () -> Date = { Date() }, probe: @escaping @Sendable () async throws -> Void) {
        self.probe = probe
        self.now = now
    }

    /// The app's probe: `GET /api/projects/:id`.
    public nonisolated static func probe(api: APIClient, projectId: String) -> @Sendable () async throws -> Void {
        { let _: JSONValue = try await api.get("/api/projects/\(projectId)") }
    }

    public var isLost: Bool { if case .lost = state { true } else { false } }
    public var reason: Reason? { if case .lost(let reason) = state { reason } else { nil } }

    /// A signal. True when the project is lost now (by this one or an earlier one).
    @discardableResult
    public func report(_ signal: Signal) async -> Bool {
        switch signal {
        case .accessRemovedEvent(let name): lose(.removed(byName: name.trimmingCharacters(in: .whitespacesAndNewlines)))
        case .removedFrame: lose(.removed(byName: ""))
        case .trashed(let name): lose(.trashed(byName: name.trimmingCharacters(in: .whitespacesAndNewlines)))
        case .projectNotFound: lose(.unknown)
        case .thingNotFound, .handshakeRefused: return await probed(media: false)
        case .mediaNotFound: return await probed(media: true)
        }
        return true
    }

    /// An error from a request about the project: classified (`Classification`), and reported
    /// when it says "gone" or may. True when the project is lost now.
    @discardableResult
    public func report(error: Error, projectRoute: Bool) async -> Bool {
        switch Self.classify(error) {
        case .other: return isLost
        case .noAccess: return await report(.projectNotFound)
        case .notFound: return await report(projectRoute ? .projectNotFound : .thingNotFound)
        }
    }

    /// What an error says about the access (the classification lives here and nowhere else).
    public enum Classification: Sendable, Equatable {
        /// Not about the access: shown as it is.
        case other
        /// 404 `not_found` (not the media refusal of a canvas save, which names its nodes).
        case notFound
        /// 403 `not_a_member` ("Not a project member"): an older server's answer for no role.
        case noAccess
    }

    public nonisolated static func classify(_ error: Error) -> Classification {
        guard case APIError.server(let status, let message, let answer) = error else { return .other }
        // A canvas save refused for a file the user cannot reach is not "the project is gone".
        if CanvasMediaRefusal(error) != nil { return .other }
        if status == 404 { return .notFound }
        let lower = message.lowercased()
        // i18n:ok: the server's own English words (older servers)
        if status == 403, answer?.code == ServerErrorCode.notAMember.rawValue || lower.contains("not a project member") || lower.contains("not a workspace member") {
            return .noAccess
        }
        return .other
    }

    // MARK: Deciding

    private func lose(_ reason: Reason) {
        switch state {
        case .open:
            state = .lost(reason)
            onLost?(reason)
        case .lost(let known):
            // Only more: a channel's `removed` after the event's name, or a 404 after either, says
            // less and changes nothing. A kind once named stays; only its name can be added.
            guard reason.rank > known.rank, known == .unknown || known.sameKind(as: reason) else { return }
            state = .lost(reason)
            onRefined?(reason)
        }
    }

    /// Asks the server once for the project (everyone asking meanwhile gets the same answer).
    private func probed(media: Bool) async -> Bool {
        if isLost { return true }
        if media, let lastReachable, now().timeIntervalSince(lastReachable) < Self.mediaQuietSeconds { return false }
        if waiting != nil {
            return await withCheckedContinuation { waiting?.append($0) }
        }
        waiting = []
        probes += 1
        var lost = false
        do {
            try await probe()
            lastReachable = now()
        } catch {
            if Self.classify(error) != .other {
                lose(.unknown)
                lost = true
            }
            // Anything else (no network, a session that ended): nothing is decided.
        }
        lost = lost || isLost
        let all = waiting ?? []
        waiting = nil
        for each in all { each.resume(returning: lost) }
        return lost
    }
}
