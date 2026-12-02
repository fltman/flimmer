import Foundation
import os

// WHAT IS WRITTEN IN A PROJECT WINDOW IS SAVED ON THIS MAC.
//
// The window's drafts (`DraftBook`) and what the screenplay tools made (`ScreenplayToolShelf`)
// are written per user, workspace and project to
//
//     Application Support/Flimmer/Drafts/<user id>/<workspace id>/<project id>.json
//
// once a text has been quiet (`QuietCommit`), when the window closes and when Flimmer quits, and
// read again when the project opens. A sent and confirmed draft goes from the file, and a file
// with nothing in it is removed rather than written. Only the same user id reads its folder;
// files are the user's own (0600, folders 0700). No key or password is ever in a file: forms with
// secrets keep their drafts in memory only.
//
// Nothing removes a user's drafts but the user's own choice: Ta bort in the question at sign-out
// (`SignOutDrafts`), which is the one caller of `removeAll(userId:)`.

/// Whose drafts: the signed-in user, the project's workspace and the project.
public struct DraftOwner: Hashable, Sendable, Codable {
    public var userId: String
    public var workspaceId: String
    public var projectId: String
    public init(userId: String, workspaceId: String, projectId: String) {
        self.userId = userId; self.workspaceId = workspaceId; self.projectId = projectId
    }
}

/// One project's file.
public struct DraftFile: Codable, Sendable, Equatable {
    public var version = 1
    public var drafts: [SavedDraft] = []
    /// By script id.
    public var tools: [String: ToolMemorySnapshot] = [:]

    public init(drafts: [SavedDraft] = [], tools: [String: ToolMemorySnapshot] = [:]) {
        self.drafts = drafts
        self.tools = tools
    }

    enum CodingKeys: String, CodingKey { case version, drafts, tools }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        drafts = try c.decodeIfPresent([SavedDraft].self, forKey: .drafts) ?? []
        tools = try c.decodeIfPresent([String: ToolMemorySnapshot].self, forKey: .tools) ?? [:]
    }

    public var isEmpty: Bool { drafts.isEmpty && tools.values.allSatisfy(\.isEmpty) }
}

/// The files on disk.
public struct DraftArchive: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var root: URL?
    }
    private static let shared = Shared()

    /// The app's own: `Application Support/Flimmer/Drafts`, or where `useStandardRoot` put it.
    public static var standard: DraftArchive {
        if let root = shared.lock.withLock({ shared.root }) { return DraftArchive(root: root) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return DraftArchive(root: support.appendingPathComponent("Flimmer/Drafts", isDirectory: true))
    }

    /// `folder`: the app's data folder (`Application Support/Flimmer`; a debug build's
    /// `-localDataRoot` moves it); the drafts are `Drafts` in it.
    public static func useStandardRoot(in folder: URL) {
        shared.lock.withLock { shared.root = folder.appendingPathComponent("Drafts", isDirectory: true) }
    }

    /// An id as one path component of its own: letters, digits, "-" and "_" as they are,
    /// everything else (also "." and "/") escaped, so no id reaches outside its folder.
    static func component(_ id: String) -> String {
        guard !id.isEmpty else { return "_" }
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? "_"
    }

    public func userFolder(_ userId: String) -> URL {
        root.appendingPathComponent(Self.component(userId), isDirectory: true)
    }

    public func url(for owner: DraftOwner) -> URL {
        userFolder(owner.userId)
            .appendingPathComponent(Self.component(owner.workspaceId), isDirectory: true)
            .appendingPathComponent(Self.component(owner.projectId) + ".json")
    }

    public func read(_ owner: DraftOwner) -> DraftFile? {
        guard let data = try? Data(contentsOf: url(for: owner)) else { return nil }
        return try? JSONDecoder().decode(DraftFile.self, from: data)
    }

    /// Writes the project's file; one with nothing in it is not written, and the old one goes
    /// (its drafts were sent, its results put away by the user).
    public func write(_ file: DraftFile, for owner: DraftOwner) throws {
        let url = url(for: owner)
        let files = FileManager.default
        if file.isEmpty {
            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
            return
        }
        let folder = url.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The user's folder too, when it was made just now.
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: userFolder(owner.userId).path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(file).write(to: url, options: [.atomic])
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The user's projects that have a file.
    public func projectFiles(userId: String) -> [URL] {
        let folder = userFolder(userId)
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
    }

    /// Ta bort in the question at sign-out, and only there (`SignOutDrafts.answer`): every draft
    /// and every tool result of the user, on this Mac.
    public func removeAll(userId: String) throws {
        let folder = userFolder(userId)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
}

/// One project's drafts and tool results, live: the same objects for every window of the project
/// in this process, so a send or a paid run that lands after its window closed lands here and in
/// the file.
@MainActor
public final class ProjectDrafts {
    public let owner: DraftOwner
    public let book = DraftBook()
    public let tools = ScreenplayToolShelf()
    private let archive: DraftArchive
    private var quiet: QuietCommit<Int, Int>!
    /// Ta bort was chosen: nothing is written again.
    private(set) var retired = false
    private static let log = Logger(subsystem: "com.brattoo.flimmer", category: "drafts")

    init(owner: DraftOwner, archive: DraftArchive, quiet delay: Duration) {
        self.owner = owner
        self.archive = archive
        quiet = QuietCommit(delay: delay) { [weak self] _, _, _ in self?.writeNow() }
        if let file = archive.read(owner) {
            book.restore(file.drafts)
            tools.restore(file.tools)
        }
        book.onChange = { [weak self] in self?.changed() }
        tools.onChange = { [weak self] in self?.changed() }
    }

    private func changed() {
        guard !retired else { return }
        quiet.push(0, before: 0, after: 0)
    }

    /// Writes what is waiting now (the window closes, Flimmer quits, the sign-out question).
    public func flush() { quiet.flush() }

    var file: DraftFile { DraftFile(drafts: book.saved, tools: tools.snapshot) }

    private func writeNow() {
        guard !retired else { return }
        do { try archive.write(file, for: owner) } catch {
            // Kept in memory: the next change or close tries again.
            Self.log.error("drafts not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Ta bort: emptied in the open window too, and never written again.
    func retire() {
        retired = true
        book.removeAll()
        tools.removeAll()
    }
}

/// Every project's drafts in this process (`ProjectSession` takes its book and its tool shelf
/// from here).
@MainActor
public final class ProjectDraftStore {
    public static let shared = ProjectDraftStore(archive: .standard)

    public let archive: DraftArchive
    private let quiet: Duration
    private var open: [DraftOwner: ProjectDrafts] = [:]

    /// `quiet`: how long a text must rest before it is written (as `QuietCommit`'s).
    public init(archive: DraftArchive, quiet: Duration = .milliseconds(600)) {
        self.archive = archive
        self.quiet = quiet
    }

    /// The project's drafts: the live ones, or the file's when the project opens the first time
    /// in this run. Only `owner.userId`'s.
    public func drafts(for owner: DraftOwner) -> ProjectDrafts {
        if let drafts = open[owner], !drafts.retired { return drafts }
        let drafts = ProjectDrafts(owner: owner, archive: archive, quiet: quiet)
        open[owner] = drafts
        return drafts
    }

    /// Writes everything that is waiting (the quit's flush, before the sign-out question).
    public func flushAll() { for drafts in open.values { drafts.flush() } }

    /// How many of the user's projects have drafts or tool results on this Mac.
    public func projectCount(userId: String) -> Int {
        flushAll()
        return archive.projectFiles(userId: userId).count
    }

    /// Ta bort (only from `SignOutDrafts.answer`): the user's drafts go, also from the windows
    /// that are open, and a run that lands later writes nothing.
    func removeAll(userId: String) {
        for (owner, drafts) in open where owner.userId == userId { drafts.retire() }
        do { try archive.removeAll(userId: userId) } catch {
            Logger(subsystem: "com.brattoo.flimmer", category: "drafts").error("drafts not removed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Signing out never removes the drafts without asking: with drafts or tool results on this
/// Mac it asks "Det finns osparade utkast i 3 projekt." with Behåll (the default, and Esc) and
/// Ta bort (destructive). Behåll leaves them for the next sign-in of the same user; Ta bort
/// removes them, also the paid results.
public enum SignOutDrafts {
    public enum Answer: Sendable, Equatable { case keep, remove }

    public static let defaultAnswer = Answer.keep
    public static let escapeAnswer = Answer.keep

    /// Nil: nothing to ask, sign out at once. Else the number of projects.
    @MainActor
    public static func question(_ store: ProjectDraftStore, userId: String?) -> Int? {
        guard let userId, !userId.isEmpty else { return nil }
        let count = store.projectCount(userId: userId)
        return count > 0 ? count : nil
    }

    @MainActor
    public static func answer(_ answer: Answer, store: ProjectDraftStore, userId: String?) {
        guard let userId, !userId.isEmpty else { return }
        switch answer {
        case .keep: store.flushAll()
        case .remove: store.removeAll(userId: userId)
        }
    }

    public static func title(count: Int) -> String { L("drafts.signOut.title", count: count) }
    public static var message: String { L("drafts.signOut.message") }
    public static var keep: String { L("drafts.signOut.keep") }
    public static var remove: String { L("drafts.signOut.remove") }
}
