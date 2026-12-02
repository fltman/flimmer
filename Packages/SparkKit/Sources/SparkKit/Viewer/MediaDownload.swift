import Foundation

/// Saving a canvas picture or video to a file the user chose.
public enum MediaDownload {
    public enum Failure: Error, Equatable {
        case server(status: Int)
    }

    /// A file name to propose in the save dialogue: the node's own file name when it has one,
    /// else the name in its URL, always with the extension of what is actually downloaded.
    public static func suggestedFilename(for node: CanvasNode, url: URL) -> String {
        let urlName = url.lastPathComponent
        let urlExtension = url.pathExtension.lowercased()
        let fallbackExtension = urlExtension.isEmpty ? (node.type == .video ? "mp4" : "png") : urlExtension
        var name = (node.data["filename"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = urlName.isEmpty || urlName == "/" ? (node.type == .video ? L("mediaDownload.defaultName.video") : L("mediaDownload.defaultName.image")) : urlName }
        // A file name must not carry a path, nor be hidden (`ExportFileName.safe`).
        name = ExportFileName.safe(name, fallback: node.type == .video ? L("mediaDownload.defaultName.video") : L("mediaDownload.defaultName.image"))
        let given = (name as NSString).pathExtension.lowercased()
        if given.isEmpty { return "\(name).\(fallbackExtension)" }
        if !urlExtension.isEmpty, given != urlExtension, !(Set([given, urlExtension]) == ["jpg", "jpeg"]) {
            return "\((name as NSString).deletingPathExtension).\(urlExtension)"
        }
        return name
    }

    /// Downloads `source` (the original file, not a thumbnail) and puts it at `destination`,
    /// replacing a file that is already there.
    public static func save(from source: URL, to destination: URL, session: URLSession = SecretSession.media) async throws {
        try await save(from: source, to: destination) { try await session.download(from: $0) }
    }

    /// The same with the download itself given (`URLSession.download(from:)`: a temporary file
    /// and the response). The temporary file never outlives the call: it becomes the
    /// destination, or it is removed (the server said no, or the file could not be put there).
    static func save(from source: URL, to destination: URL, fetch: (URL) async throws -> (URL, URLResponse)) async throws {
        let (temporary, response) = try await fetch(source)
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.server(status: http.statusCode)
        }
        let files = FileManager.default
        if files.fileExists(atPath: destination.path) {
            do {
                _ = try files.replaceItemAt(destination, withItemAt: temporary)
            } catch {
                // Replacing in one step needs both files on one volume; a film saved to
                // another disk than the temporary directory's is replaced in two.
                try files.removeItem(at: destination)
                try files.moveItem(at: temporary, to: destination)
            }
        } else {
            try files.moveItem(at: temporary, to: destination)
        }
    }
}
