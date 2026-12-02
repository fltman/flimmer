import Foundation

/// One copy of a sibling app on this Mac (the series' shared rules): from LaunchServices'
/// `urlsForApplications(withBundleIdentifier:)`, or a running instance.
public struct SiblingAppCopy: Sendable, Equatable {
    public var url: URL
    /// `CFBundleVersion` ("2", "1.4.12"); empty when unreadable.
    public var build: String
    /// When the bundle was last built or installed, for copies of the same build.
    public var modified: Date?
    /// Its sort (the series' shared rules): the id the copy was looked up by (`SiblingAppLookup`), or
    /// `CFBundleIdentifier` from `read`, which is nil when the plist can't be read (in a sandbox).
    public var bundleID: String?

    public init(url: URL, build: String, modified: Date? = nil, bundleID: String? = nil) {
        self.url = url
        self.build = build
        self.modified = modified
        self.bundleID = bundleID
    }

    /// Directly in /Applications (not ~/Applications, not a build folder).
    public var isInApplications: Bool {
        url.standardizedFileURL.deletingLastPathComponent().path == "/Applications"
    }

    /// Reads `CFBundleVersion` and the modification date from the bundle on disk. Read fresh
    /// every time (not through `Bundle(url:)`, which caches the first Info.plist it saw, so a
    /// copy rebuilt in place would keep its old build).
    public static func read(_ url: URL) -> SiblingAppCopy {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        let info = NSDictionary(contentsOf: plist) as? [String: Any]
        let modified = (try? plist.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return SiblingAppCopy(url: url, build: info?["CFBundleVersion"] as? String ?? "", modified: modified,
                              bundleID: info?["CFBundleIdentifier"] as? String)
    }
}

/// Which copy "Redigera i …" and "Starta …" open, by sort (the series' shared rules): only a copy whose
/// bundle id is the sibling's in exactly this build's sort, never another sort as a fallback.
public enum SiblingAppResolution: Sendable, Equatable {
    case found(URL)
    /// No copy of the sibling in this sort, running or installed. Nothing is started.
    case missing(SiblingKind)
    /// The debug build's `-glimmerAppPath` / `-jammerAppPath` copy is of another sort (its id,
    /// nil when it has none): refused, nothing is started.
    case refusedPath(path: String, bundleID: String?)

    public var url: URL? { if case .found(let url) = self { url } else { nil } }
}

public enum SiblingAppResolver {
    /// `debugPath`: the copy a debug build was pointed at (it must be of the sort too);
    /// `running` and `installed`: copies with their bundle ids. The rules of `SiblingAppChooser`
    /// choose among the copies of the right sort.
    public static func resolve(_ sibling: Sibling, kind: SiblingKind, debugPath: SiblingAppCopy? = nil,
                               running: [SiblingAppCopy], installed: [SiblingAppCopy]) -> SiblingAppResolution {
        if let debugPath {
            return sibling.accepts(debugPath.bundleID, as: kind) ? .found(debugPath.url)
                : .refusedPath(path: debugPath.url.path, bundleID: debugPath.bundleID)
        }
        let ofKind = { (copies: [SiblingAppCopy]) in copies.filter { sibling.accepts($0.bundleID, as: kind) } }
        if let chosen = SiblingAppChooser.choose(running: ofKind(running), installed: ofKind(installed)) { return .found(chosen.url) }
        return .missing(kind)
    }
}

/// Which copy of a sibling to open or start (the series' shared rules). LaunchServices' own default
/// can be any stale build with the same bundle id (an old CI build once took "Redigera i
/// Glimmer" to a Glimmer without linked mode), so:
///
/// 1. a running instance, if there is one (several: the best of them by the rules below);
/// 2. otherwise the installed copy with the highest `CFBundleVersion`;
/// 3. when versions tie, the one in /Applications;
/// 4. then the most recently built or installed one; then LaunchServices' order.
public enum SiblingAppChooser {
    public static func choose(running: [SiblingAppCopy], installed: [SiblingAppCopy]) -> SiblingAppCopy? {
        best(running) ?? best(installed)
    }

    public static func best(_ copies: [SiblingAppCopy]) -> SiblingAppCopy? {
        // `max` keeps the first of equal elements only with a strict `<`, so walk explicitly:
        // the first copy wins every full tie (LaunchServices' order).
        var winner: SiblingAppCopy?
        for copy in copies where winner == nil || isBetter(copy, than: winner!) { winner = copy }
        return winner
    }

    /// True when `a` should be chosen over `b`.
    public static func isBetter(_ a: SiblingAppCopy, than b: SiblingAppCopy) -> Bool {
        switch compareBuilds(a.build, b.build) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        case .orderedSame: break
        }
        if a.isInApplications != b.isInApplications { return a.isInApplications }
        switch (a.modified, b.modified) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        default: return false
        }
    }

    /// Compares `CFBundleVersion`s numerically, part by part ("10" > "9", "1.10" > "1.9",
    /// "2" == "2.0"). A part that isn't a number counts as 0; an empty version is the lowest.
    public static func compareBuilds(_ a: String, _ b: String) -> ComparisonResult {
        if a.isEmpty || b.isEmpty { return a.isEmpty == b.isEmpty ? .orderedSame : (a.isEmpty ? .orderedAscending : .orderedDescending) }
        func parts(_ s: String) -> [Int] {
            s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}
