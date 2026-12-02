import Foundation

/// How Flimmer runs: on this Mac alone, or against a Flimmer server.
///
/// - `local`: "Arbeta på den här Macen". Flimmer starts its own helper (`LocalServer`) with an
///   embedded database in the app's container. No account, no collaboration.
/// - `server`: "Anslut till en server". The user's own Flimmer server, with accounts.
public enum AppMode: String, Sendable, Hashable, CaseIterable, Codable {
    case local, server

    public var title: String {
        switch self {
        case .local: L("appMode.local.title")
        case .server: L("appMode.server.title")
        }
    }

    public var summary: String {
        switch self {
        case .local: L("appMode.local.detail")
        case .server: L("appMode.server.detail")
        }
    }

    /// What the helper and the server report in `GET /health` (`mode`), and the app in the
    /// agent API's `GET /api/v1/status`.
    public var wireName: String { rawValue }
}

/// Which mode Flimmer starts in, and whether the first-start question is shown.
public enum ModeSelection: Sendable, Equatable {
    /// Start in this mode.
    case use(AppMode)
    /// First start: ask ("Arbeta på den här Macen" is the default answer).
    case ask

    public static let defaultsKey = "appMode"
    /// The server address the sign-in card stores (`AppSession`).
    public static let serverURLKey = "serverURL"

    /// - `stored`: the mode chosen earlier, if any (`appMode` in the settings).
    /// - `storedServerURL`: a server address saved by an earlier version or sign-in.
    ///
    /// A stored choice always wins. Without one, someone who already has a server address keeps
    /// server mode (an existing user must not be moved to an empty local library); everyone
    /// else is asked.
    public static func resolve(stored: String?, storedServerURL: String?) -> ModeSelection {
        if let stored, let mode = AppMode(rawValue: stored) { return .use(mode) }
        if let url = storedServerURL?.trimmingCharacters(in: .whitespaces), !url.isEmpty { return .use(.server) }
        return .ask
    }

    public static func resolve(_ defaults: UserDefaults) -> ModeSelection {
        resolve(stored: defaults.string(forKey: defaultsKey), storedServerURL: defaults.string(forKey: serverURLKey))
    }

    public static func store(_ mode: AppMode, in defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: defaultsKey)
    }
}

/// What is hidden or marked in local mode: everything that needs other people or a server.
public enum CollaborationFeature: String, Sendable, CaseIterable {
    case presence, members, shareLinks, teamChat, emailInvites

    /// Shown where such a feature would be, in local mode.
    public static var localHint: String { L("collaboration.localHint") }

    public func isAvailable(in mode: AppMode) -> Bool { mode == .server }
}

public extension AppMode {
    /// The `mode` field of the agent API's `GET /api/v1/status`: "local" or "server".
    /// Before the first-start choice is made there is no mode yet (null).
    static func statusField(_ mode: AppMode?) -> JSONValue {
        mode.map { .string($0.wireName) } ?? .null
    }

    /// The `serverURL` field of the same answer: the Flimmer server the app works against, and
    /// null in local mode. The local helper's address is not for agents or sibling apps: the
    /// helper answers nobody but Flimmer.
    static func statusServerURL(_ mode: AppMode?, serverURL: String) -> JSONValue {
        mode == .server && !serverURL.isEmpty ? .string(serverURL) : .null
    }
}
