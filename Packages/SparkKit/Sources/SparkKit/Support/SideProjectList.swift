import Foundation
import Observation

/// The project browser's list, tied to the side its API works on: a server, or the helper on
/// this Mac.
///
/// Before, a switch from a server to Work on This Mac left the browser with the server's
/// workspaces and projects (it read them once, and the phase never left signed-in), so every
/// project clicked in it was the server's. Now the browser follows the side of `AppSession.api`
/// (`follow(side:…)`, on the change itself, never a timer):
/// - the old side's list is forgotten at once, and nothing of it is shown again: the browser is
///   in its loading state (`loaded` false) until the new side's list has been read;
/// - a list read for the old side that comes back after the switch is dropped (`received`);
/// - a selection from the old side is closed; when it is the project that was opening, the list
///   says where it is (`ProjectElsewhere`, block export B3), and the reload keeps that line until
///   the user opens another project (it does not reopen the last project over it).
///
/// The switch from this Mac to a server does not need it: that switch leaves the signed-in
/// phase at once (`.restoring`), so the browser is made anew and reads the server's lists. The
/// same follow covers it should that change.
@MainActor
@Observable
public final class SideProjectList {
    /// The projects of the current workspace, as read from `listedOn`.
    public var projects: [Project] = []
    /// The list of the API's side now has been read at least once (until then the agent API's
    /// `projects.open` answers "loading", never a wrong 404).
    public var loaded = false
    /// The side the list was read from; nil while the new side's is being read.
    public private(set) var listedOn: AppMode?
    /// The list was the offline copy (the server did not answer).
    public private(set) var fromCache = false
    /// The side the API works on now; nil until the browser has said.
    public private(set) var side: AppMode?

    public init() {}

    /// What a change of side leaves to the browser.
    public struct SideChange: Sendable, Equatable {
        /// The side it came from and the side it goes to.
        public var from: AppMode
        public var to: AppMode
        /// The selected project (from the old side) to close, if one was.
        public var closes: String?
        /// The line about it: where it is, and the way back (B3).
        public var elsewhere: ProjectElsewhere?
    }

    /// The API works on `new` now. The first call only notes it (nil). A change forgets the old
    /// side's list (empty, not loaded, side not known) and returns what the browser must do with
    /// the selection, which is from the old side. `serverReachable`/`serverSignedIn`: what the app
    /// knows of the server it left (`ProjectElsewhere.check`). Nil: no change.
    @discardableResult
    public func follow(side new: AppMode, selection: String?, serverReachable: Bool, serverSignedIn: Bool) -> SideChange? {
        guard let old = side else { side = new; return nil }
        guard old != new else { return nil }
        let selected = selection.flatMap { id in projects.first { $0.id == id } }
        let elsewhere = selected.flatMap {
            ProjectElsewhere.check(projectId: $0.id, projectName: $0.name, listedOn: listedOn ?? old, workingOn: new,
                                   serverReachable: serverReachable && !fromCache, serverSignedIn: serverSignedIn)
        }
        side = new
        projects = []
        loaded = false
        listedOn = nil
        fromCache = false
        return SideChange(from: old, to: new, closes: selection, elsewhere: elsewhere)
    }

    /// A list read for `readFor` (the side when its read began). Kept only when that is still the
    /// side the API works on: a read that began before a switch is dropped. True: kept.
    @discardableResult
    public func received(_ list: [Project], readFor: AppMode?, fromCache cached: Bool) -> Bool {
        guard readFor == side else { return false }
        projects = list
        listedOn = readFor
        fromCache = cached
        loaded = true
        return true
    }

    /// The read for `readFor` may still be used (the side has not changed since it began).
    public func isCurrent(_ readFor: AppMode?) -> Bool { readFor == side }
}
