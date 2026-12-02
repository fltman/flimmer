import Foundation

/// The copies of a sibling on this Mac, with their sort taken from what LaunchServices and the
/// running apps say, not from each bundle's Info.plist (the series' shared rules). A sandboxed Flimmer (a
/// guest copy) may see another app's bundle but not read the files inside it, so
/// `SiblingAppCopy.read` has no bundle id there and every copy would count for no sort. The
/// lookups are by exact id already: a running instance says its own id, and
/// `urlsForApplications(withBundleIdentifier:)` returns only that id's copies. `read` gives only
/// the build and the date, which are empty when the plist can't be read (the chooser takes that).
public enum SiblingAppLookup {
    /// A running instance as `NSRunningApplication` sees it: its `bundleIdentifier` and `bundleURL`.
    public struct Running: Sendable, Equatable {
        public var bundleID: String?
        public var url: URL
        public init(bundleID: String?, url: URL) {
            self.bundleID = bundleID
            self.url = url
        }
    }

    /// `running`: the instances found for the sibling's id in `kind`; `installed`: LaunchServices'
    /// URLs for that id. `debugPath` (a debug build's `-glimmerAppPath` / `-jammerAppPath`) keeps
    /// the id of its plist when it can be read; when it can't, it is of the sort only if
    /// LaunchServices or a running instance has that very bundle for the id, else it is refused.
    public static func resolve(_ sibling: Sibling, kind: SiblingKind, debugPath: URL? = nil,
                               running: [Running], installed: [URL]) -> SiblingAppResolution {
        let id = sibling.bundleIdentifier(for: kind)
        let runningCopies = running.map { copy(at: $0.url, bundleID: $0.bundleID) }
        let installedCopies = installed.map { copy(at: $0, bundleID: id) }
        let given = debugPath.map { url -> SiblingAppCopy in
            var given = SiblingAppCopy.read(url)
            if given.bundleID == nil {
                let known = installed + running.filter { $0.bundleID == id }.map(\.url)
                if known.contains(where: { sameBundle($0, url) }) { given.bundleID = id }
            }
            return given
        }
        return SiblingAppResolver.resolve(sibling, kind: kind, debugPath: given, running: runningCopies, installed: installedCopies)
    }

    /// The copy at `url` with the build and date its plist gives (empty when unreadable) and
    /// the bundle id from the lookup.
    static func copy(at url: URL, bundleID: String?) -> SiblingAppCopy {
        let read = SiblingAppCopy.read(url)
        return SiblingAppCopy(url: url, build: read.build, modified: read.modified, bundleID: bundleID)
    }

    /// The same bundle: equal paths once standardized, without a trailing slash and through symlinks.
    static func sameBundle(_ a: URL, _ b: URL) -> Bool {
        func place(_ url: URL) -> String {
            var text = url.standardizedFileURL.resolvingSymlinksInPath().path
            while text.count > 1, text.hasSuffix("/") { text.removeLast() }
            return text
        }
        return place(a) == place(b)
    }
}
