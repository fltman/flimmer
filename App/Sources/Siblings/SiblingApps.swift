import AppKit
import SparkKit

/// Finds the copy of a sibling app to open, launch or hand a file to (the series' shared rules): a
/// running instance, else the installed copy with the highest build, /Applications first on
/// a tie (`SiblingAppChooser`). The bundle id is the sibling's in this build's flavour, so a
/// debug Flimmer only ever finds `com.brattoo.glimmer.debug` and `com.brattoo.jammer.debug`.
@MainActor
enum SiblingApps {
    /// The copy of `sibling` of exactly this build's sort (the series' shared rules): a running one, else
    /// the best installed one (`SiblingAppChooser`), never one of another sort as a fallback. A
    /// guest copy of Flimmer finds only Jämmer's and Glimmer's guest copies. `debugPath` (a debug
    /// build's `-jammerAppPath`) must be of the sort too, or it is refused.
    ///
    /// The sort comes from the lookups, never from the sibling's Info.plist, which a sandboxed
    /// Flimmer (a guest copy) may not read (`SiblingAppLookup`): a running copy's id from
    /// `NSRunningApplication.bundleIdentifier`, an installed copy's from the id LaunchServices
    /// was asked for.
    static func resolution(for sibling: Sibling, debugPath: URL? = nil, kind: SiblingKind = .current) -> SiblingAppResolution {
        let id = sibling.bundleIdentifier(for: kind)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { !$0.isTerminated }
            .compactMap { app in app.bundleURL.map { SiblingAppLookup.Running(bundleID: app.bundleIdentifier, url: $0) } }
        let installed = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
        return SiblingAppLookup.resolve(sibling, kind: kind, debugPath: debugPath, running: running, installed: installed)
    }

    static func url(for sibling: Sibling) -> URL? { resolution(for: sibling).url }

    static func isInstalled(_ sibling: Sibling) -> Bool { url(for: sibling) != nil }

    /// What the user is told when there is no copy to open (`StatusLabel`): nil when there is one.
    static func notice(_ resolution: SiblingAppResolution, name: String, notInstalled: String) -> (text: String, kind: StatusKind)? {
        switch resolution {
        case .found: nil
        case .missing(.guest): (L("siblingKind.guestMissing", name), .warning)
        case .missing: (notInstalled, .warning)
        case .refusedPath(let path, _): (L("siblingKind.wrongPath", path), .error)
        }
    }
}
