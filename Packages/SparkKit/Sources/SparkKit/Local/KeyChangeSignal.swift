import Foundation
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "local-server")

/// "The AI keys behind the model lists changed": raised once for each change
/// that reached the place the lists come from, and followed by every open project
/// (`ProjectSession`), whatever mode its window shows, which reads its prompt bar's models and
/// its prices again.
///
/// Before it, a key added in Flimmer › Inställningar while a project was open in local mode was
/// handed to the running helper (`PUT /local/keys`, no restart), but nothing read the helper's
/// model lists again: the prompt bar stayed at "ingen vald" with an empty menu until the project
/// was opened again. The only reloads were the project's opening, the in-window settings sheet
/// closing and a helper restart, and the last two only on the canvas.
///
/// - Local mode: `handOver(to:)` after the keys changed in the settings. Raised only when the
///   helper took keys that differ from those it held (`LocalKeyHandoverOutcome.handed`): the same
///   keys again raise nothing, and neither does a hand-over the helper did not take (said in the
///   log; the helper keeps the keys it had, and the next launch reads them from the Keychain).
/// - Against a server: `workspaceKeysChanged(_:)` after a workspace's key was saved or removed
///   in its settings. Only that workspace's projects follow it.
///
/// Never a key, a key's name or a fingerprint: only that something changed, and for which workspace.
@MainActor
public final class KeyChangeSignal {
    /// The app's one signal; tests make their own.
    public static let shared = KeyChangeSignal()

    /// One change.
    public struct Change: Sendable, Equatable {
        /// The change's number (`count` when it was raised).
        public let number: Int
        /// The workspace whose keys changed; nil in local mode, where every project is concerned.
        public let workspaceId: String?

        /// Whether a project of `workspaceId` follows this change.
        public func concerns(workspaceId: String) -> Bool { self.workspaceId == nil || self.workspaceId == workspaceId }
    }

    /// How many times it has been raised.
    public private(set) var count = 0
    private var listeners: [UUID: AsyncStream<Change>.Continuation] = [:]

    public init() {}

    /// The changes from now on. A listener that does not read at once keeps the newest change
    /// only (one reload covers any number of changes). The stream ends when its reader stops.
    public func changes() -> AsyncStream<Change> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Change>.makeStream(bufferingPolicy: .bufferingNewest(1))
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.listeners[id] = nil } }
        return stream
    }

    /// Local mode: the running helper is handed the keys as they are stored now
    /// (`LocalServer.handOverKeys`), and the signal is raised when it took a change.
    @discardableResult
    public func handOver(to server: LocalServer) async -> LocalKeyHandoverOutcome {
        let outcome = await server.handOverKeys()
        switch outcome {
        case .handed:
            raise(workspaceId: nil)
        case .unchanged:
            break
        case .notRunning:
            log.info("the AI keys changed while no helper was running: its next start reads them from the Keychain")
        case .refused:
            log.error("the running helper did not take the changed AI keys: it keeps the keys it had, the model lists are not read again, and its next start reads the keys from the Keychain")
        }
        return outcome
    }

    /// Against a server: a key of `workspaceId` was saved or removed in its settings.
    public func workspaceKeysChanged(_ workspaceId: String) {
        raise(workspaceId: workspaceId)
    }

    private func raise(workspaceId: String?) {
        count += 1
        let change = Change(number: count, workspaceId: workspaceId)
        for (id, listener) in listeners {
            if case .terminated = listener.yield(change) { listeners[id] = nil }
        }
    }
}
