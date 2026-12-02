import Foundation

/// The local copies of audio files that the timeline's undo steps keep: a deleted clip's
/// file (so ⌘Z can upload it again), an added file (so a redo can), the file of a clip that
/// is cut in two.
///
/// Each copy lies in a folder of its own, `flimmer-timeline-undo/<uuid>/<name>`, in the
/// temporary directory. A copy that never becomes part of an undo step is removed where that
/// is found out, and so is the download's own temporary file when the download is no good.
public enum TimelineUndoCopy {
    public static let folderName = "flimmer-timeline-undo"

    /// Puts `file` in a new folder of its own under `root`, as `name` (made safe as a file
    /// name), moving or copying it. If that fails nothing is left: not the folder either.
    public static func stash(_ file: URL, named name: String, move: Bool,
                             in root: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let files = FileManager.default
        let dir = root.appendingPathComponent("\(folderName)/\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(APIClient.safeFileName((name as NSString).deletingPathExtension))
            .appendingPathExtension((name as NSString).pathExtension)
        do {
            if move { try files.moveItem(at: file, to: target) } else { try files.copyItem(at: file, to: target) }
        } catch {
            try? files.removeItem(at: dir)
            throw error
        }
        return target
    }

    /// Removes a copy made by `stash`, with its folder. Anything else is left alone: only a
    /// file directly inside a folder inside `flimmer-timeline-undo` is a copy.
    public static func discard(_ copy: URL) {
        let dir = copy.deletingLastPathComponent()
        guard dir.deletingLastPathComponent().lastPathComponent == folderName else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    /// Downloads `remote` and keeps it as a copy named `name`; nil when the server did not
    /// answer with the file or the copy could not be made. The download's own temporary file
    /// never outlives the call: it becomes the copy, or it is removed.
    public static func download(_ remote: URL, named name: String, in root: URL = FileManager.default.temporaryDirectory,
                                fetch: (URL) async throws -> (URL, URLResponse) = { try await SecretSession.media.download(from: $0) }) async -> URL? {
        guard let (temporary, response) = try? await fetch(remote) else { return nil }
        // After a move there is nothing at `temporary`, and removing nothing is no error.
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard ((response as? HTTPURLResponse)?.statusCode ?? 200) < 300 else { return nil }
        return try? stash(temporary, named: name, move: true, in: root)
    }

    /// A copy for every item, in order, or none: when one cannot be made, the copies already
    /// made are removed (they will never belong to an undo step) and the result is the item
    /// that failed.
    public static func all<Item: Sendable>(_ items: [Item], isolation: isolated (any Actor)? = #isolation,
                                           copy: (Item) async -> URL?) async -> Result<[URL], CopyFailure<Item>> {
        var made: [URL] = []
        for item in items {
            guard let file = await copy(item) else {
                made.forEach(discard)
                return .failure(CopyFailure(item: item))
            }
            made.append(file)
        }
        return .success(made)
    }

    public struct CopyFailure<Item: Sendable>: Error { public var item: Item }
}
