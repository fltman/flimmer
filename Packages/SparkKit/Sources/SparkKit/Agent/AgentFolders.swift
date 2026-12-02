import Foundation
import Observation

/// Where an agent may read and write project packages (`project.exportPackage`,
/// `project.importPackage`): only inside folders the user has approved in Flimmer
/// (Inställningar › Agenter › Mappar för projektpaket). Everything else is refused before
/// anything runs, with 422 `unprocessable` and the reason `folder_not_allowed`.
///
/// A path must be absolute and written out: no `~`, no `.` or `..` part (refused, not
/// resolved), and the folder it is in, once every symbolic link is followed, must be an
/// approved folder or inside one (followed too). The file itself may not be a symbolic link.
/// So a path outside, a `..` that climbs out, and a link inside an approved folder that points
/// out are all refused.
public struct AgentFolderAccess: Sendable {
    /// The approved folders.
    public var folders: [URL]

    public init(folders: [URL]) { self.folders = folders }

    public enum Use: Sendable, Equatable {
        /// A new file (an export); one that is there is replaced only with `overwrite`.
        case write(overwrite: Bool)
        /// A file that is there (an import).
        case read
    }

    /// The file `path` names, if an agent may use it so. `fileExtension`: what its name must end with.
    public func file(_ path: String, for use: Use, fileExtension: String) throws(AgentAPIError) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else {
            throw AgentAPIError(.badRequest, "`path` must be an absolute path (starting with /) to a .\(fileExtension) file in a folder the user approved in Flimmer.")
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        if parts.contains(where: { $0 == ".." || $0 == "." }) {
            throw Self.notAllowed(trimmed, "it has a `.` or `..` part; write the path out")
        }
        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        guard url.pathExtension.lowercased() == fileExtension else {
            throw AgentAPIError(.badRequest, "`path` must name a .\(fileExtension) file.")
        }
        guard !folders.isEmpty else {
            throw Self.notAllowed(trimmed, "the user has approved no folder for agents (Flimmer › Settings › Agents)")
        }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let parent = url.deletingLastPathComponent()
        guard fm.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AgentAPIError.unprocessable("no_such_folder", "There is no folder \(parent.path).")
        }
        let realParent = parent.resolvingSymlinksInPath()
        guard folders.contains(where: { Self.isInside(realParent, $0.resolvingSymlinksInPath()) }) else {
            throw Self.notAllowed(trimmed, "it is not in a folder the user approved (symbolic links are followed)")
        }
        let target = realParent.appendingPathComponent(url.lastPathComponent)
        let attributes = try? fm.attributesOfItem(atPath: target.path)
        if (attributes?[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw Self.notAllowed(trimmed, "the file is a symbolic link")
        }
        switch use {
        case .read:
            guard let attributes else { throw AgentAPIError(.notFound, "There is no file at \(trimmed).") }
            guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
                throw AgentAPIError.unprocessable("not_a_file", "\(trimmed) is not a file.")
            }
        case .write(let overwrite):
            if let attributes {
                guard (attributes[.type] as? FileAttributeType) == .typeRegular else {
                    throw AgentAPIError.unprocessable("not_a_file", "\(trimmed) is not a file.")
                }
                guard overwrite else {
                    throw AgentAPIError.unprocessable("file_exists", "A file is already at \(trimmed). Flimmer never writes over a file unless the request says \"overwrite\": true.")
                }
            }
        }
        return target
    }

    /// The approved folder that holds `url` (followed), for its security-scoped access.
    public func folder(holding url: URL) -> URL? {
        let real = url.deletingLastPathComponent().resolvingSymlinksInPath()
        return folders.first { Self.isInside(real, $0.resolvingSymlinksInPath()) }
    }

    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let a = url.standardizedFileURL.path, f = folder.standardizedFileURL.path
        return a == f || a.hasPrefix(f.hasSuffix("/") ? f : f + "/")
    }

    static func notAllowed(_ path: String, _ why: String) -> AgentAPIError {
        AgentAPIError.unprocessable("folder_not_allowed", "Flimmer does not let an agent use \(path): \(why). Ask the user to approve the folder in Flimmer › Settings › Agents › Folders for Project Packages.")
    }
}

/// The approved folders, kept as security-scoped bookmarks in the app's own settings, so that
/// an approval outlives a restart in the sandbox. Opening a bookmark gives access to the folder
/// for as long as the app runs.
@MainActor
@Observable
public final class AgentFolderStore {
    public static let shared = AgentFolderStore()
    static let key = "agent.packageFolders"

    public private(set) var folders: [URL] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var opened: Set<URL> = []
    /// Each folder's bookmark (one that does not open now, a volume that is not there, stays saved).
    @ObservationIgnored private var bookmarks: [String: Data] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    public var access: AgentFolderAccess { AgentFolderAccess(folders: folders) }

    private func load() {
        let saved = defaults.array(forKey: Self.key) as? [Data] ?? []
        var urls: [URL] = []
        for data in saved {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            if url.startAccessingSecurityScopedResource() { opened.insert(url) }
            bookmarks[url.standardizedFileURL.path] = data
            urls.append(url)
        }
        folders = urls
    }

    /// Approves a folder the user picked (an open panel's answer).
    public func add(_ url: URL) throws {
        let folder = url.standardizedFileURL
        guard !folders.contains(where: { $0.standardizedFileURL.path == folder.path }) else { return }
        let data = try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        var saved = defaults.array(forKey: Self.key) as? [Data] ?? []
        saved.append(data)
        defaults.set(saved, forKey: Self.key)
        bookmarks[folder.path] = data
        if folder.startAccessingSecurityScopedResource() { opened.insert(folder) }
        folders.append(folder)
    }

    /// Takes the approval away: agents can no longer use the folder.
    public func remove(_ url: URL) {
        guard let index = folders.firstIndex(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) else { return }
        let removed = folders.remove(at: index)
        if let data = bookmarks.removeValue(forKey: removed.standardizedFileURL.path) {
            let saved = (defaults.array(forKey: Self.key) as? [Data] ?? []).filter { $0 != data }
            defaults.set(saved, forKey: Self.key)
        }
        if opened.remove(removed) != nil { removed.stopAccessingSecurityScopedResource() }
    }
}
