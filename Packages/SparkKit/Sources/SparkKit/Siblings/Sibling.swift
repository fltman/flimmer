import Foundation

/// One app of the family (the series' shared rules): where its local agent API listens and how to call it.
public struct Sibling: Sendable, Hashable, Identifiable {
    /// `jammer`: the tool-name prefix and the value of `X-Sibling`.
    public var slug: String
    /// What `GET /api/v1/status` answers in `app.name` (ASCII: `Jammer`). Matched exactly.
    public var appName: String
    /// What the user reads (`Jämmer`).
    public var displayName: String
    /// The release build's bundle id (`com.brattoo.jammer`).
    public var releaseBundleIdentifier: String
    /// The first port, then the reserve range, in the order they are probed.
    public var ports: [Int]

    public var id: String { slug }

    /// The bundle id to look for from this build: the sibling of exactly this build's sort
    /// (the series' shared rules): a release Flimmer opens, launches and pairs with release builds, a
    /// debug Flimmer with debug builds (`com.brattoo.jammer.debug`), a guest copy with the
    /// siblings' guest copies (`com.brattoo.jammer.debug.guest`). The one place the sort picks
    /// a sibling's id.
    public var bundleIdentifier: String { bundleIdentifier(for: SiblingKind.current) }

    public func bundleIdentifier(for kind: SiblingKind) -> String {
        kind.bundleIdentifier(release: releaseBundleIdentifier)
    }

    /// A guest copy's suffix (the series' shared rules, "Gästkopior för prov"): a copy of a debug build
    /// with its own container, made by the sibling's own `scripts/guest-copy.sh` for a
    /// visiting test, so that the test never touches the owner's state.
    public static let guestSuffix = AppFlavor.guestSuffix

    /// The ids a build of `kind` pairs with: exactly one, the sibling's id in that sort. A debug
    /// build no longer accepts a guest, a guest never a debug build (2026-11-19: a Flimmer guest
    /// had chosen Jämmer's Debug build).
    public func acceptedBundleIdentifiers(for kind: SiblingKind) -> [String] { [bundleIdentifier(for: kind)] }

    /// Whether `id` is this sibling in exactly `kind`.
    public func accepts(_ id: String?, as kind: SiblingKind) -> Bool { id == bundleIdentifier(for: kind) }

    /// `X-Jammer-Agent`: required on every request that is not a GET.
    public var agentHeader: String { "X-\(slug.prefix(1).uppercased())\(slug.dropFirst())-Agent" }

    /// `bundleIdentifier`: the release build's id; debug builds add `.debug` themselves.
    public init(slug: String, appName: String, displayName: String, bundleIdentifier: String, ports: [Int]) {
        self.slug = slug
        self.appName = appName
        self.displayName = displayName
        self.releaseBundleIdentifier = bundleIdentifier
        self.ports = ports
    }

    public static let glimmer = Sibling(slug: "glimmer", appName: "Glimmer", displayName: "Glimmer",
                                        bundleIdentifier: "com.brattoo.glimmer", ports: [9001] + Array(9101...9119))
    public static let flimmer = Sibling(slug: "flimmer", appName: "Flimmer", displayName: "Flimmer",
                                        bundleIdentifier: "com.brattoo.flimmer", ports: [9002] + Array(9201...9219))
    public static let jammer = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer",   // i18n:ok the app's name
                                       bundleIdentifier: "com.brattoo.jammer", ports: [9003] + Array(9301...9319))

    /// The family, as in the table.
    public static let all: [Sibling] = [.glimmer, .flimmer, .jammer]

    /// This app.
    public static let me = Sibling.flimmer

    /// The siblings Flimmer calls.
    public static var others: [Sibling] { all.filter { $0.slug != me.slug } }

    public static func named(slug: String) -> Sibling? { all.first { $0.slug == slug } }

    /// "Jämmer kör inte."
    public var notRunningMessage: String { L("sibling.notRunning", displayName) }

    /// Operations Flimmer leaves out of the Copilot's tools because its own round trip does
    /// them: it exports the result itself (Jämmer's audio, Glimmer's cover), and each Glimmer
    /// turn works on a new cover document, where Glimmer's undo and redo have nothing to act on.
    public var operationsFlimmerRunsItself: Set<String> {
        switch slug {
        case "jammer": ["export"]
        case "glimmer": ["export", "image", "undo", "redo"]
        default: []
        }
    }
}

public enum SiblingError: Error, LocalizedError, Equatable, Sendable {
    /// No port answered with the right `app.name`.
    case notRunning(Sibling)
    /// The sibling answered with an error (`{"error": {"code", "message"}}`).
    case refused(status: Int, code: String, message: String)
    case transport(String)
    case badResponse(String)
    /// A job ended as `failed` or `cancelled`.
    case jobFailed(code: String, message: String)
    case unknownTool(String)
    case noClip
    case paidNotConfirmed(String)
    /// A paid operation without a known price, and the user has not said yes to an unknown
    /// price for that sibling: nothing was sent.
    case unknownPriceNotAccepted(operation: String, sibling: Sibling)
    /// The sibling refused because it does not know the price in advance (422, reason `unknown_price`).
    case unknownPriceRefused(message: String)
    /// An image export could not get under its byte limit (422 `unprocessable`, `over_byte_limit`).
    case overByteLimit(String)
    /// A request to a sibling held something that never leaves Flimmer (the local helper's
    /// address or secret, a session token); it was not sent. `what` names the kind, never the value.
    case privateData(Sibling, String)

    public var errorDescription: String? {
        switch self {
        case .notRunning(let s): s.notRunningMessage
        case .refused(_, let code, let message): "\(message) (\(code))"
        case .transport(let detail): L("error.sibling.transport", detail)
        case .badResponse(let detail): L("error.sibling.badResponse", detail)
        case .jobFailed(let code, let message): L("error.sibling.jobFailed", message, "\(code)")
        case .unknownTool(let name): L("error.sibling.unknownTool", name)
        case .noClip: L("error.sibling.noClip")
        case .paidNotConfirmed(let name): L("error.sibling.paidNotConfirmed", name)
        case .unknownPriceNotAccepted(let operation, let sibling): L("error.sibling.unknownPriceNotAccepted", operation, sibling.displayName)
        case .unknownPriceRefused(let message): L("error.sibling.unknownPriceRefused", message)
        case .overByteLimit(let message): L("error.sibling.overByteLimit", message)
        case .privateData(let sibling, let what): L("error.sibling.privateData", what, sibling.displayName)
        }
    }
}
