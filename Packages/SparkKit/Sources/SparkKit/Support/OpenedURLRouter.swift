import Foundation

/// Every URL Flimmer is asked to open from outside, whichever way it arrives: a `.flimmerproject`
/// (a double-click in Finder, Öppna med, a file dropped on the Dock icon, `open -a`) and an
/// invite link (`flimmer://invite?…`, from a mail or a browser).
///
/// SwiftUI and AppKit both deliver them, and which of them does is SwiftUI's choice: with an
/// `.onOpenURL` on a window's view, SwiftUI hands that handler EVERY opened URL, files included,
/// and then calls the app delegate's `application(_:open:)` with an empty list; with no window
/// that has one, the delegate gets them. Until block openfile the `.onOpenURL` kept only invite
/// links, so a package opened from Finder never reached the package inbox and nothing happened
/// (since 64d1f9d). Both entry points now call `receive`, so both kinds arrive by either path:
///
/// - an invite link goes to the invite inbox, from any sender, as before (this type logs nothing:
///   a link is never logged);
/// - a package goes to the package inbox if the open event's sender is accepted
///   (`HandoverSender`: a family app only of Flimmer's own sort; Finder, the Dock and every other
///   sender are the user opening it), else it is dropped and the refusal reported;
/// - anything else (another file, another scheme) is ignored.
///
/// The same package delivered again within `repeatWindow` (both paths for one open event) is
/// routed once. The invite inbox already opens one sheet for the same link twice.
@MainActor
public final class OpenedURLRouter {
    /// What one batch of URLs came to.
    public struct Routing: Equatable, Sendable {
        public var invites: [URL] = []
        public var packages: [URL] = []
        /// Packages dropped because of who sent the open event.
        public var refused: [URL] = []
        public var ignored: [URL] = []

        public init(invites: [URL] = [], packages: [URL] = [], refused: [URL] = [], ignored: [URL] = []) {
            self.invites = invites; self.packages = packages; self.refused = refused; self.ignored = ignored
        }
    }

    /// Sorts the URLs. `senderBundleID` is the open event's sender; it decides only for packages.
    public nonisolated static func route(_ urls: [URL], senderBundleID: String?, own: SiblingKind = .current) -> Routing {
        var routing = Routing()
        var accepted: Bool?
        for url in urls {
            if InviteLink.isInviteScheme(url) {
                routing.invites.append(url)
            } else if url.isFileURL, ProjectPackage.isPackage(url) {
                let ok = accepted ?? HandoverSender.accepts(senderBundleID: senderBundleID, own: own)
                accepted = ok
                if ok { routing.packages.append(url) } else { routing.refused.append(url) }
            } else {
                routing.ignored.append(url)
            }
        }
        return routing
    }

    public static let repeatWindow: TimeInterval = 2

    private let invite: (URL) -> Void
    private let packages: ([URL]) -> Void
    private let refused: (_ sender: String?) -> Void
    private let sender: () -> String?
    private let own: SiblingKind
    private let now: () -> Date
    private var recentPackages: [URL: Date] = [:]

    /// - Parameters:
    ///   - invite: the invite inbox, one link at a time.
    ///   - packages: the package inbox, the accepted packages of one batch.
    ///   - refused: told the sender when a batch's packages were dropped (the app logs it).
    ///   - sender: the bundle id of the app that sent the open event being handled, if it says;
    ///     asked only when the batch has a package.
    public init(invite: @escaping (URL) -> Void, packages: @escaping ([URL]) -> Void,
                refused: @escaping (_ sender: String?) -> Void, sender: @escaping () -> String?,
                own: SiblingKind = .current, now: @escaping () -> Date = Date.init) {
        self.invite = invite
        self.packages = packages
        self.refused = refused
        self.sender = sender
        self.own = own
        self.now = now
    }

    /// The one entry point for opened URLs: `.onOpenURL` and `application(_:open:)` both call it.
    @discardableResult
    public func receive(_ urls: [URL]) -> Routing {
        let hasPackage = urls.contains { !InviteLink.isInviteScheme($0) && $0.isFileURL && ProjectPackage.isPackage($0) }
        let senderID = hasPackage ? sender() : nil
        var routing = Self.route(urls, senderBundleID: senderID, own: own)
        for url in routing.invites { invite(url) }
        if !routing.refused.isEmpty { refused(senderID) }
        let time = now()
        recentPackages = recentPackages.filter { time.timeIntervalSince($0.value) < Self.repeatWindow }
        var fresh: [URL] = []
        for url in routing.packages {
            let key = url.standardizedFileURL
            guard recentPackages[key] == nil else { continue }
            recentPackages[key] = time
            fresh.append(url)
        }
        routing.packages = fresh
        if !fresh.isEmpty { packages(fresh) }
        return routing
    }
}
