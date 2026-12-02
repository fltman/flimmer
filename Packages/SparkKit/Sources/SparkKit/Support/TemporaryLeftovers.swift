import Foundation

/// Flimmer's working folders in the temporary directory that can outlive the work they were
/// made for, removed when the app starts.
///
/// - `flimmer-timeline-undo` (the copies kept for the timeline's undo, which nothing else
///   removes), `SparkExternalEditUploads` and `SparkComfyUI` (copies made for an upload) hold
///   files for something that lives only in Flimmer's memory. None of that survives a restart,
///   so at start they are removed whole.
/// - `FlimmerGlimmer`, `FlimmerJammer` and `SparkPhotoshop` held the working copies of pictures
///   and sound being edited in ANOTHER app, in builds before those moved to
///   `Application Support` (`LinkedEditStore`, which has their records and its own clean-up:
///   `removeLinkedEdits`). What an older build left here has no record of what came back, so
///   it goes by the rule for a copy without one (`LinkedEditStore.decision`): once nothing in
///   it has been changed for `keepEditsFor` (a week), since the other app may still have the
///   file open.
///
/// Everything else Flimmer puts in the temporary directory is removed by the code that made it.
public enum TemporaryLeftovers {
    /// The folders, by name, directly in the temporary directory.
    public static let folders = ["flimmer-timeline-undo", "FlimmerGlimmer", "FlimmerJammer", "SparkPhotoshop",
                                 "SparkExternalEditUploads", "SparkComfyUI",
                                 // Uploads a sibling sent the agent API: none outlives a run (`AgentUploads`).
                                 "flimmer-agent-uploads"]
    /// The ones whose files another app may have open.
    public static let editorFolders: Set<String> = ["FlimmerGlimmer", "FlimmerJammer", "SparkPhotoshop"]
    /// How long an untouched working copy for another app is kept.
    public static let keepEditsFor: TimeInterval = 7 * 24 * 3600

    /// Removes the leftovers from `directory` (default: the temporary directory). Call it at
    /// start, and only when no other copy of the app is running: that copy's links and undo
    /// history use the same folders. Returns the names of the folders that were removed whole.
    @discardableResult
    public static func remove(in directory: URL = FileManager.default.temporaryDirectory, now: Date = Date()) -> [String] {
        let files = FileManager.default
        var removed: [String] = []
        for name in folders {
            let folder = directory.appendingPathComponent(name, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            if editorFolders.contains(name) {
                // One entry per working copy: the rule decides (without a record: a week untouched).
                LinkedEditStore.removeFinished(inBase: folder, now: now)
                guard ((try? files.contentsOfDirectory(atPath: folder.path)) ?? ["?"]).isEmpty else { continue }
            }
            if (try? files.removeItem(at: folder)) != nil { removed.append(name) }
        }
        return removed
    }

    /// The working copies being edited in another app, where they live now: removes the ones
    /// the rule lets go (`LinkedEditStore.decision`). A copy with work that never came back
    /// to Flimmer is never removed here, whatever its age. Call it with `remove`, at start.
    public static func removeLinkedEdits(in store: LinkedEditStore = .standard, now: Date = Date()) {
        store.removeFinished(now: now)
    }

    /// The latest modification of `url` or of anything inside it; "now" when it cannot be read,
    /// so that an unreadable entry is kept.
    static func lastChange(of url: URL) -> Date {
        let files = FileManager.default
        func modified(_ u: URL) -> Date? { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
        guard var latest = modified(url) else { return .distantFuture }
        if let walker = files.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let inner as URL in walker {
                guard let date = modified(inner) else { return .distantFuture }
                latest = max(latest, date)
            }
        }
        return latest
    }
}
