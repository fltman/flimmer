import Foundation

/// Which kind of build is running (the series' shared rules). Debug builds carry `.debug` on their bundle
/// id (`com.brattoo.flimmer.debug`), so a test copy has its own sandbox container, settings,
/// Keychain item and saved windows and never touches the user's real Flimmer. A debug build
/// also talks to the siblings' debug builds only, and a release build to release builds.
public enum AppFlavor: String, Sendable, Hashable, CaseIterable {
    case release, debug

    public static let debugSuffix = ".debug"
    /// A guest copy's suffix after `.debug` (the series' shared rules, "Gästkopior för prov"): a copy of
    /// the Debug build under an id of its own, `com.brattoo.flimmer.debug.guest`, made by
    /// `scripts/guest-copy.sh` for a visiting test.
    public static let guestSuffix = ".guest"

    /// The flavour a bundle id belongs to: `.debug` when it ends in `.debug`, or in
    /// `.debug.guest` (a guest copy IS a debug build: it looks for the siblings' debug builds
    /// and their guests, never for a release build). `.guest` alone is nothing: there is no
    /// guest of a release build.
    public init(bundleIdentifier: String?) {
        let id = bundleIdentifier ?? ""
        self = id.hasSuffix(Self.debugSuffix) || id.hasSuffix(Self.debugSuffix + Self.guestSuffix) ? .debug : .release
    }

    /// This process. (Under `swift test` the main bundle is the test runner: release.)
    public static let current = AppFlavor(bundleIdentifier: Bundle.main.bundleIdentifier)

    /// A family app's id in this flavour: `com.brattoo.glimmer` → `com.brattoo.glimmer.debug`.
    public func bundleIdentifier(release id: String) -> String {
        self == .debug ? id + Self.debugSuffix : id
    }
}

/// The SORT of a build of a family app (the series' shared rules): a release build, a Debug build, or a
/// guest copy of a Debug build (`….debug.guest`), read from its bundle id. A sibling is accepted
/// only when it is of exactly the same sort: release with release, debug with debug, guest with
/// guest. (`AppFlavor` says which builds share settings and updates: a guest is a debug build
/// there; for the siblings it is a sort of its own.)
public enum SiblingKind: String, Sendable, Hashable, CaseIterable {
    case release, debug, guest

    public init(bundleIdentifier id: String) {
        if id.hasSuffix(AppFlavor.debugSuffix + AppFlavor.guestSuffix) { self = .guest }
        else if id.hasSuffix(AppFlavor.debugSuffix) { self = .debug }
        else { self = .release }
    }

    /// This process. (Under `swift test` the main bundle is the test runner: release.)
    public static let current = SiblingKind(bundleIdentifier: Bundle.main.bundleIdentifier ?? "")

    /// A family app's id in this sort: `com.brattoo.jammer` → `com.brattoo.jammer.debug.guest`.
    public func bundleIdentifier(release id: String) -> String {
        switch self {
        case .release: id
        case .debug: id + AppFlavor.debugSuffix
        case .guest: id + AppFlavor.debugSuffix + AppFlavor.guestSuffix
        }
    }
}

/// Who handed Flimmer a file (an open event, `application(_:open:)`): a family app is accepted
/// only of Flimmer's own sort (the series' shared rules, as Glimmer does since f953965); anything else
/// (Finder, the Dock, another app) is the user opening it.
public enum HandoverSender {
    public static let familyPrefix = "com.brattoo."

    public static func accepts(senderBundleID: String?, own: SiblingKind = .current) -> Bool {
        guard let id = senderBundleID, id.hasPrefix(familyPrefix) else { return true }
        return SiblingKind(bundleIdentifier: id) == own
    }
}

/// Flimmer's own identity in this build.
public enum AppIdentity {
    /// The release build's bundle id. Release builds (and only they) are shipped.
    public static let releaseBundleIdentifier = "com.brattoo.flimmer"

    /// Flimmer's bundle id in a build of `flavor`.
    public static func bundleIdentifier(_ flavor: AppFlavor = .current) -> String {
        flavor.bundleIdentifier(release: releaseBundleIdentifier)
    }

    /// The guest copy's id (only of the debug build).
    public static let guestBundleIdentifier = releaseBundleIdentifier + AppFlavor.debugSuffix + AppFlavor.guestSuffix

    /// True for a guest copy of the Debug build.
    public static func isGuest(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> Bool {
        bundleIdentifier == guestBundleIdentifier
    }

    /// True for the bundle id of a copy of Flimmer: the release id itself, or any id that starts
    /// with it (`com.brattoo.flimmer.debug`, `….debug.guest`, `….rehearsal`, a test pass's own
    /// guest such as `com.brattoo.flimmer.site.debug.guest`, and `com.brattoo.flimmer-x` too).
    public static func isFlimmerCopy(bundleIdentifier id: String?) -> Bool {
        guard let id else { return false }
        return id.hasPrefix(releaseBundleIdentifier)
    }

    /// THE RUNNING PROGRAM'S OWN ID, for everything that must be this copy's alone (the Keychain
    /// service; the sandbox container, the settings and the offline cache follow the real id by
    /// themselves). For any copy of Flimmer (`isFlimmerCopy`) it is the copy's real bundle id,
    /// never one put together from the flavour:
    /// - the release build keeps `com.brattoo.flimmer`, the service its users' items are under;
    /// - every other copy (the Debug build, the guest copy, a test pass's own guest, the release
    ///   rehearsal's `com.brattoo.flimmer.rehearsal`) gets ITS OWN, so that no copy ever reads or
    ///   overwrites the release build's items, nor the Debug build's. A guest copy is a debug
    ///   build by flavour, and a rehearsal copy a release build: the id put together from the
    ///   flavour would hand them the Debug build's or the release build's items. (Until
    ///   2026-12-02 only the release, debug and guest ids were their own, and any other id of
    ///   Flimmer's got its flavour's.)
    /// Only a program that is not Flimmer at all (the test runner, a host app, no bundle id)
    /// gets the flavour's id.
    public static func ownBundleIdentifier(main: String? = Bundle.main.bundleIdentifier, flavor: AppFlavor? = nil) -> String {
        if let main, isFlimmerCopy(bundleIdentifier: main) { return main }
        return bundleIdentifier(flavor ?? AppFlavor(bundleIdentifier: main))
    }

    /// The Keychain service the sign-ins are stored under: this copy's own bundle id, so a
    /// debug build never reads or overwrites the release build's items, a guest copy never the
    /// debug build's, and a rehearsal copy never the release build's. With `flavor`: that
    /// flavour's (for tests of the rule).
    public static func keychainService(_ flavor: AppFlavor? = nil, main: String? = Bundle.main.bundleIdentifier) -> String {
        if let flavor { return bundleIdentifier(flavor) }
        return ownBundleIdentifier(main: main)
    }
}
