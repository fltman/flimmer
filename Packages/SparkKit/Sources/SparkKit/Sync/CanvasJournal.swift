import Foundation
import os

// CANVAS CHANGES THE SERVER HAS NOT CONFIRMED ARE KEPT ON THIS MAC.
//
// Before, a change on the canvas lived only in `CanvasModel`'s memory until a save went through:
// a save the server refused or never answered was lost when Flimmer quit, crashed, or the window
// was closed anyway (fix1b asked first, but kept nothing). Now every pending change is written,
// per user, workspace and project, to
//
//     Application Support/Flimmer/Journal/<user id>/<workspace id>/<project id>.json
//
// as one entry per node, `{nodeId, op, node, base}`: what the node should be (`node`, nil for a
// removal) and what it was on the server when the change began (`base`, nil for a new node).
// Entries for the same node are merged: the latest change wins and the FIRST base stays.
//
// When it is written: a change schedules a write at most every 200 ms (a drag is many changes),
// and the journal is written before every save is sent (`CanvasSaver`), when a project window
// closes, at quit and at sign-out (`flush`). A write is atomic: a temporary file in the same
// folder, fsync, then rename over the old one, so a crash leaves the old journal or the new one,
// never half of either. The paced write and the one before a save run off the main actor
// (`flushOffMain`, block stall fix: the fsync held the main thread 50–100 ms a write), and the
// save is sent only once its write is on disk, as before; `flush` still writes at once and
// returns when the file is on disk. Every write of a journal's files, either way, goes through
// that journal's own serial queue, so they land in the order they were made. The file is the user's own (0600, folders 0700) in the app's own
// container; no key or password is ever in it (a node's `data` holds none).
//
// Beside it, `<project>.base.json`: the whole canvas as the server had it when the
// first change began to wait (`CanvasBaseFile`), so that a project the server no longer has can
// be saved as a new project with all of its canvas, also after a sign-out has removed the offline
// copy. It is written once, when the first pending change comes, and again only when the server
// has confirmed a save (the confirmed nodes are the server's now), never with each write of the
// journal, so a drag on a large canvas still writes the small journal only. It is written
// atomically too, removed together with the journal and on the same conditions, and moved aside
// when it cannot be read.
//
// Collaborators' changes follow it too: what the bridge brings (a snapshot, an
// upsert, a removal; `CanvasModel.apply`) goes into the base for every node the journal does NOT
// have, while something waits, and is written at the confirmations' pace: at most once per
// `basePace` (2 s, the window's save loop), and at once by `flushBase` (quit, sign-out: `flushAll`)
// or with a confirmed save's base. The base of a node in the journal is never touched from the
// bridge: its entry's base, the node as it was when this Mac's change began, is what the replay's
// conflict check compares with.
//
// When entries go: ONLY when the server has confirmed the save that carried them (`confirmed`),
// or when the user chose so (`takeServers`: Ta serverns in the conflict sheet; `retire`: Släng at
// sign-out, or Spara som nytt projekt for a project the server no longer has, once the new
// project's canvas has been read back). Exportera takes nothing away. A journal with no entries
// left is removed, its base with it. A journal that cannot be read is moved aside
// (`<project>.unreadable-<time>.json`) with a warning and never deleted.
//
// At the next open the journal is replayed (`CanvasJournalReplay`): the server's canvas is read
// and each entry's base compared with the server's node now.

/// One pending change of one node.
public struct CanvasJournalEntry: Codable, Sendable, Hashable, Identifiable {
    public enum Op: String, Codable, Sendable { case upsert, remove }

    public var nodeId: String
    public var op: Op
    /// The node as this Mac wants it (nil for a removal).
    public var node: CanvasNode?
    /// The node as the app last got it from the server when the change began (nil: new here).
    public var base: CanvasNode?

    public init(nodeId: String, op: Op, node: CanvasNode?, base: CanvasNode?) {
        self.nodeId = nodeId
        self.op = op
        self.node = node
        self.base = base
    }

    public var id: String { nodeId }

    /// What the server has once this entry is applied (nil: no such node).
    public var wanted: CanvasNode? { op == .upsert ? node : nil }
}

/// One project's journal file.
public struct CanvasJournalFile: Codable, Sendable, Equatable {
    public var version = 1
    /// For the sheet of a project the server no longer has: its name is in no list any more.
    public var projectName: String
    public var entries: [CanvasJournalEntry]

    public init(projectName: String, entries: [CanvasJournalEntry]) {
        self.projectName = projectName
        self.entries = entries
    }
}

/// The canvas as the server had it when the first change began to wait.
public struct CanvasBaseFile: Codable, Sendable, Equatable {
    public var version = 1
    public var nodes: [CanvasNode]

    public init(nodes: [CanvasNode]) { self.nodes = nodes }
}

/// The files on disk.
public struct CanvasJournalStore: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var root: URL?
    }
    private static let shared = Shared()
    static let log = Logger(subsystem: "com.brattoo.flimmer", category: "canvasJournal")

    /// The app's own: `Application Support/Flimmer/Journal`, or where `useStandardRoot` put it.
    public static var standard: CanvasJournalStore {
        if let root = shared.lock.withLock({ shared.root }) { return CanvasJournalStore(root: root) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return CanvasJournalStore(root: support.appendingPathComponent("Flimmer/Journal", isDirectory: true))
    }

    /// `folder`: the app's data folder (`Application Support/Flimmer`; a debug build's
    /// `-localDataRoot` moves it); the journals are `Journal` in it.
    public static func useStandardRoot(in folder: URL) {
        shared.lock.withLock { shared.root = folder.appendingPathComponent("Journal", isDirectory: true) }
    }

    public func userFolder(_ userId: String) -> URL {
        root.appendingPathComponent(DraftArchive.component(userId), isDirectory: true)
    }

    public func url(for owner: DraftOwner) -> URL {
        userFolder(owner.userId)
            .appendingPathComponent(DraftArchive.component(owner.workspaceId), isDirectory: true)
            .appendingPathComponent(DraftArchive.component(owner.projectId) + ".json")
    }

    /// `<project>.base.json`, beside the journal. A project id never has a literal "." in its
    /// file name (`DraftArchive.component` escapes it), so this is never another project's journal.
    public func baseURL(for owner: DraftOwner) -> URL {
        url(for: owner).deletingLastPathComponent().appendingPathComponent(DraftArchive.component(owner.projectId) + ".base.json")
    }

    public enum ReadResult: Equatable, Sendable {
        case none
        case file(CanvasJournalFile)
        /// It could not be read: moved aside to this file (nil if even that failed), never deleted.
        case unreadable(movedTo: URL?)
    }

    public func read(_ owner: DraftOwner) -> ReadResult {
        switch readFile(CanvasJournalFile.self, at: url(for: owner)) {
        case .none: .none
        case .file(let file): .file(file)
        case .unreadable(let aside): .unreadable(movedTo: aside)
        }
    }

    public enum BaseReadResult: Equatable, Sendable {
        case none
        case file(CanvasBaseFile)
        /// It could not be read: moved aside, never deleted.
        case unreadable(movedTo: URL?)
    }

    public func readBase(_ owner: DraftOwner) -> BaseReadResult {
        switch readFile(CanvasBaseFile.self, at: baseURL(for: owner)) {
        case .none: .none
        case .file(let file): .file(file)
        case .unreadable(let aside): .unreadable(movedTo: aside)
        }
    }

    private enum Read<T> { case none, file(T), unreadable(URL?) }

    /// A file that cannot be read is moved aside (`moveAside`) with a warning, never deleted.
    private func readFile<T: Decodable>(_ type: T.Type, at url: URL) -> Read<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        do {
            let data = try Data(contentsOf: url)
            return .file(try JSONDecoder().decode(T.self, from: data))
        } catch {
            let aside = moveAside(url)
            Self.log.warning("canvas journal file unreadable, moved aside to \(aside?.lastPathComponent ?? "nowhere", privacy: .public): \(error.localizedDescription, privacy: .public)")
            return .unreadable(aside)
        }
    }

    /// `<project>.unreadable-<time>.json` beside it: kept for whoever wants to look, never deleted.
    private func moveAside(_ url: URL) -> URL? {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        let stem = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent()
        var target = folder.appendingPathComponent("\(stem).unreadable-\(stamp).json")
        var n = 1
        while FileManager.default.fileExists(atPath: target.path) {
            n += 1
            target = folder.appendingPathComponent("\(stem).unreadable-\(stamp)-\(n).json")
        }
        do { try FileManager.default.moveItem(at: url, to: target); return target } catch { return nil }
    }

    /// Writes the journal atomically: a temporary file in the same folder, written whole and
    /// fsynced, then renamed over the old one (`rename(2)` replaces it in one step). A crash at
    /// any moment leaves the old journal or the new one, never half of either. `beforeRename`
    /// is the moment between the two (a test interrupts the write there).
    public func write(_ file: CanvasJournalFile, for owner: DraftOwner, beforeRename: () throws -> Void = {}) throws {
        try writeAtomically(file, to: url(for: owner), owner: owner, beforeRename: beforeRename)
    }

    /// The base, the same way.
    public func writeBase(_ file: CanvasBaseFile, for owner: DraftOwner, beforeRename: () throws -> Void = {}) throws {
        try writeAtomically(file, to: baseURL(for: owner), owner: owner, beforeRename: beforeRename)
    }

    private func writeAtomically<T: Encodable>(_ value: T, to url: URL, owner: DraftOwner, beforeRename: () throws -> Void) throws {
        let files = FileManager.default
        let folder = url.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: userFolder(owner.userId).path)
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // A temporary file, F_FULLFSYNC, rename, the folder synced (shared with the script journal).
        try DurableFile.writeAtomically(try encoder.encode(value), to: url, beforeRename: beforeRename)
    }

    /// Removes the project's journal and its base. Called ONLY by `CanvasJournal.writeNow` when no
    /// entry is left (every entry was confirmed by the server or taken away by the user's choice),
    /// and by `CanvasJournals.retire` after the user's own choice.
    func remove(_ owner: DraftOwner) throws {
        for url in [url(for: owner), baseURL(for: owner)] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Släng in the question at sign-out, and only there (`SignOutCanvasJournals.answer`).
    func removeAllJournals(userId: String) throws {
        let folder = userFolder(userId)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// The user's journals (not a base, not one moved aside, not a temporary file).
    public func projectFiles(userId: String) -> [URL] {
        let folder = userFolder(userId)
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { Self.isJournalName($0.lastPathComponent) }.sorted { $0.path < $1.path }
    }

    static func isJournalName(_ name: String) -> Bool {
        name.hasSuffix(".json") && !name.hasPrefix(".") && !name.contains(".unreadable-") && !name.hasSuffix(".base.json")
    }

    /// The journals of the user in a workspace, by project id.
    public func journals(userId: String, workspaceId: String) -> [(owner: DraftOwner, file: CanvasJournalFile, base: [CanvasNode])] {
        let folder = userFolder(userId).appendingPathComponent(DraftArchive.component(workspaceId), isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().compactMap { name in
            guard Self.isJournalName(name), let projectId = String(name.dropLast(5)).removingPercentEncoding else { return nil }
            let owner = DraftOwner(userId: userId, workspaceId: workspaceId, projectId: projectId)
            guard url(for: owner).lastPathComponent == name, case .file(let file) = read(owner) else { return nil }
            let base: [CanvasNode] = if case .file(let base) = readBase(owner) { base.nodes } else { [] }
            return (owner, file, base)
        }
    }
}

/// One project's journal, live: the canvas records every local change here (`CanvasModel.journal`),
/// the saver writes it before it sends and confirms what the server took (`CanvasSaver`).
@MainActor
public final class CanvasJournal {
    public let owner: DraftOwner
    public var projectName: String
    let store: CanvasJournalStore
    private let coalesce: Duration
    /// By node id.
    public private(set) var entries: [String: CanvasJournalEntry] = [:]
    /// The file could not be read when the project opened: moved here (a warning says so).
    public private(set) var movedAside: URL?
    public private(set) var wasUnreadable = false
    /// The last write did not go through (the close question then does not say "kept on this Mac").
    public private(set) var lastWriteFailed = false
    /// How many times the file was written (a drag is coalesced: tests count it).
    public private(set) var writes = 0
    /// Retired by the user's choice (Släng, or the changes went to a new project): nothing is
    /// recorded or written again.
    public private(set) var retired = false
    /// Let go by Släng (`CanvasJournals.discardAll`, block discard), not by Spara som nytt
    /// projekt: what has not been sent yet is never sent (`CanvasSaver`'s saves that wait for the
    /// one on its way, the replay's, a closed window's last save not begun). A save already on
    /// its way cannot be called back: `CanvasJournals.discardWait` follows it.
    public private(set) var discarded = false
    /// The whole canvas as the server had it when the first change began to wait, by node id,
    /// with what the server has confirmed since (`<project>.base.json`). Nil: none
    /// yet (nothing waits, or the file could not be read).
    public private(set) var base: [String: CanvasNode]?
    /// How many times the base was written: once when the first change comes, once per
    /// confirmed save while changes still wait, and at most once per `basePace` for what the
    /// bridge brought; never per write of the journal (tests count it).
    public private(set) var baseWrites = 0
    /// The base could not be read when the project opened: moved here.
    public private(set) var baseMovedAside: URL?
    private var dirty = false
    private var scheduled: Task<Void, Never>?
    /// The base has what the bridge brought, not yet on disk.
    private var baseDirty = false
    private var baseScheduled: Task<Void, Never>?
    private let basePace: Duration
    /// The saves of this project's canvas on their way to the server now, by number, from every
    /// window's saver in this process (`CanvasSaver`) and a closed window's last save about to go
    /// (`ProjectSession`'s teardown): a project opened again waits for them before it reads the
    /// server's canvas (`PreviousCanvasSaveWait`, block reopen).
    public private(set) var savesOnTheirWay: Set<Int> = []
    private var lastSaveNumber = 0
    private var landingWatchers: [Int: @MainActor (CanvasSaveLanding) -> Void] = [:]
    private var lastWatcher = 0
    /// Every write and removal of this journal's files, in the order they were made: `flush`
    /// waits on it, `flushOffMain` is resumed from it.
    private let writer = DispatchQueue(label: "com.brattoo.flimmer.canvasJournal.writer", qos: .userInitiated)
    /// Writes begun, for an off-main write to know whether a newer one has decided since.
    private var writeGeneration = 0
    /// Off-main writes not yet back: `flush` writes again behind them, so it returns with the
    /// newest state on disk whatever they come back with.
    private var writesOnTheirWay = 0
    /// Tests only: runs on the writer's queue right before an off-main write (a gate holds it).
    var beforeOffMainWrite: (@Sendable () -> Void)?

    init(owner: DraftOwner, projectName: String, store: CanvasJournalStore, coalesce: Duration, basePace: Duration) {
        self.owner = owner
        self.projectName = projectName
        self.store = store
        self.coalesce = coalesce
        self.basePace = basePace
        switch store.read(owner) {
        case .none: break
        case .file(let file):
            entries = Dictionary(file.entries.map { ($0.nodeId, $0) }, uniquingKeysWith: { _, new in new })
        case .unreadable(let moved):
            wasUnreadable = true
            movedAside = moved
        }
        switch store.readBase(owner) {
        case .none: break
        case .file(let file): base = Dictionary(file.nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        case .unreadable(let moved): baseMovedAside = moved
        }
    }

    public var isEmpty: Bool { entries.isEmpty }
    /// The entries, in a stable order.
    public var pending: [CanvasJournalEntry] { entries.values.sorted { $0.nodeId < $1.nodeId } }
    /// The changes are on this Mac (written, or nothing to write).
    public var isKeptOnThisMac: Bool { !lastWriteFailed && !retired }

    /// A local change of the canvas: `after` nil for a removed node. The first change of a node
    /// takes its `base` from `before` (the node as it was here, which is the server's: anything
    /// changed here since the last confirmed save has an entry already, whose base stays).
    /// `canvas`: every node on the canvas now, read only when there is no base yet: the base is
    /// then the canvas with this change taken back (`before`), which is the server's canvas, since
    /// nothing else waits.
    public func record(before: [String: CanvasNode?], after: [String: CanvasNode?], canvas: () -> [CanvasNode] = { [] }) {
        guard !retired, !after.isEmpty else { return }
        if base == nil {
            var nodes = Dictionary(canvas().map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            for (id, node) in before { nodes[id] = node }
            base = nodes
            writeBase()
        }
        for (id, node) in after {
            let op: CanvasJournalEntry.Op = node == nil ? .remove : .upsert
            if var entry = entries[id] {
                entry.op = op
                entry.node = node
                entries[id] = entry
            } else {
                entries[id] = CanvasJournalEntry(nodeId: id, op: op, node: node, base: before[id] ?? nil)
            }
        }
        changed()
    }

    /// The server confirmed a save that carried `upserts` and `removals` (`CanvasSaver`). An entry
    /// whose change is exactly what was sent goes; one changed again since keeps its newer change,
    /// and its base is now what the server has.
    public func confirmed(upserts: [CanvasNode], removals: [String]) {
        guard !upserts.isEmpty || !removals.isEmpty else { return }
        for node in upserts {
            guard var entry = entries[node.id] else { continue }
            if entry.op == .upsert, entry.node == node {
                entries[node.id] = nil
            } else {
                entry.base = node
                entries[node.id] = entry
            }
        }
        for id in removals {
            guard var entry = entries[id] else { continue }
            if entry.op == .remove {
                entries[id] = nil
            } else {
                entry.base = nil
                entries[id] = entry
            }
        }
        // What the server took is its canvas now: the base follows, once per confirmed save (the
        // journal's own write below removes both files when nothing waits any more).
        if base != nil, !entries.isEmpty {
            for node in upserts { base?[node.id] = node }
            for id in removals { base?.removeValue(forKey: id) }
            writeBase()
        }
        dirty = true
        flush()
    }

    /// Collaborators' changes over the bridge (`CanvasModel.apply`): the base follows
    /// them for every node the journal does not have. A node in the journal keeps its base (and its
    /// entry's base) as it was, so the replay still finds a conflict there. Only while something
    /// waits (there is a base and an entry); written at the confirmations' pace (`baseFollows`).
    public func serverChanged(upserts: [CanvasNode], removals: [String]) {
        guard !retired, !entries.isEmpty, var nodes = base else { return }
        for node in upserts where entries[node.id] == nil { nodes[node.id] = node }
        let gone = Set(removals.filter { entries[$0] == nil })
        if !gone.isEmpty { nodes = nodes.filter { !gone.contains($0.key) } }
        baseFollows(nodes)
    }

    /// A snapshot over the bridge (connect, reconnect): the whole canvas as the server has it now.
    /// Every node the journal does not have is as the snapshot says (one it lacks is gone); the
    /// journal's nodes keep their base. `CanvasModel` passes no empty snapshot (the seeding case).
    public func serverCanvas(_ snapshot: [CanvasNode]) {
        guard !retired, !entries.isEmpty, let current = base else { return }
        var nodes = Dictionary(snapshot.filter { entries[$0.id] == nil }.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for id in entries.keys { if let node = current[id] { nodes[id] = node } }
        baseFollows(nodes)
    }

    /// The base as the bridge has made it: on disk at most once per `basePace`, the last change in it.
    private func baseFollows(_ nodes: [String: CanvasNode]) {
        guard nodes != base else { return }
        base = nodes
        baseDirty = true
        guard baseScheduled == nil else { return }
        baseScheduled = Task { [weak self, basePace] in
            try? await Task.sleep(for: basePace)
            guard !Task.isCancelled else { return }
            self?.baseScheduled = nil
            self?.flushBase()
        }
    }

    /// Writes the base now if the bridge changed it since it was last written (quit, sign-out:
    /// `CanvasJournals.flushAll`; the pace's own write).
    public func flushBase() {
        if baseDirty { writeBase() }
    }

    /// Ta serverns in the conflict sheet (the user's own choice, never automatic): these changes
    /// go, and the server's nodes stay. `server`: the server's node for each (nil: it has none),
    /// which the base then has too.
    public func takeServers(_ ids: Set<String>, server: [String: CanvasNode?] = [:]) {
        for id in ids { entries[id] = nil }
        if base != nil, !entries.isEmpty, !server.isEmpty {
            for (id, node) in server where ids.contains(id) { base?[id] = node }
            writeBase()
        }
        dirty = true
        flush()
    }

    // MARK: Saves on their way

    /// A save of this canvas sets off (or is about to): the number its landing gives back.
    public func saveSetsOff() -> Int {
        lastSaveNumber += 1
        savesOnTheirWay.insert(lastSaveNumber)
        return lastSaveNumber
    }

    /// The save came back: `taken`, what the server took (after `confirmed`), or nil when it was
    /// refused, never answered, or sent nothing. Every watcher hears it, at once.
    public func saveLanded(_ number: Int, taken: CanvasSaveLanding.Taken? = nil) {
        guard savesOnTheirWay.remove(number) != nil else { return }
        let landing = CanvasSaveLanding(save: number, taken: taken)
        for watcher in Array(landingWatchers.values) { watcher(landing) }
    }

    /// Every landing from now on, until `stopWatching` with the number this gives.
    func watchLandings(_ watcher: @escaping @MainActor (CanvasSaveLanding) -> Void) -> Int {
        lastWatcher += 1
        landingWatchers[lastWatcher] = watcher
        return lastWatcher
    }

    func stopWatching(_ number: Int) { landingWatchers = landingWatchers.filter { $0.key != number } }

    /// Writes what is waiting now (the window closes, Flimmer quits, signing out), and returns
    /// when it is on disk, behind any off-main write still on its way.
    public func flush() {
        scheduled?.cancel()
        scheduled = nil
        if dirty || writesOnTheirWay > 0 { writeNow() }
    }

    /// `flush`, with the file written off the main actor: returns when what waited is on disk
    /// (or its write failed, as `flush` says it). With nothing new to write it still waits for a
    /// write on its way (the paced one), whose changes a save may carry.
    public func flushOffMain() async { await finish(startFlushOffMain()) }

    /// Begins `flushOffMain`'s write at once, on the writer's queue (no task has to run first);
    /// `finish` it before anything that needs the file on disk. `CanvasSaver` begins it when a
    /// save is asked for and sends only after `finish`, so the rule stays: on disk before it is
    /// sent. Nil: nothing to wait for. Every write begun is finished exactly once.
    public func startFlushOffMain() -> OffMainWrite? {
        scheduled?.cancel()
        scheduled = nil
        guard !retired else { return nil }
        guard dirty else {
            guard writesOnTheirWay > 0 else { return nil }
            let done = OffMainWrite.Done()
            writer.async { done.finish(nil) }
            return OffMainWrite(generation: nil, done: done)
        }
        // Nothing waits any more: the files go, which is quick (no fsync), as `flush` does it.
        guard !entries.isEmpty else { writeNow(); return nil }
        dirty = false
        writeGeneration += 1
        writesOnTheirWay += 1
        let done = OffMainWrite.Done()
        let (store, owner, file, hold) = (store, owner, file, beforeOffMainWrite)
        writer.async {
            hold?()
            do { try store.write(file, for: owner); done.finish(nil) } catch { done.finish(error.localizedDescription) }
        }
        return OffMainWrite(generation: writeGeneration, done: done)
    }

    /// Waits for a write `startFlushOffMain` began, and takes its outcome.
    public func finish(_ write: OffMainWrite?) async {
        guard let write else { return }
        let failure = await write.done.wait()
        guard let generation = write.generation else { return }
        writesOnTheirWay -= 1
        writes += 1
        // A newer write (a flush, a later one of these) has decided what is on disk since.
        guard generation == writeGeneration, !retired else { return }
        if let failure {
            dirty = true
            lastWriteFailed = true
            CanvasJournalStore.log.error("canvas journal not written: \(failure, privacy: .public)")
        } else {
            lastWriteFailed = false
        }
    }

    /// Before the close question and the quit's: what waits is written once more,
    /// also after a write that did not go through. True when it is kept on this Mac now.
    public func writeAgain() -> Bool {
        flush()
        return isKeptOnThisMac
    }

    /// Släng: let go as `retire`, and nothing that has not been sent yet is ever sent.
    func discard() {
        discarded = true
        retire()
    }

    /// The user chose to let the changes go from this Mac (`CanvasJournals.retire`). A write on
    /// its way lands first, so that the files removed after this are not written again.
    func retire() {
        waitForWrites()
        retired = true
        scheduled?.cancel()
        scheduled = nil
        baseScheduled?.cancel()
        baseScheduled = nil
        baseDirty = false
        dirty = false
        entries = [:]
        base = nil
    }

    /// Returns when every write begun on the writer's queue has landed.
    private func waitForWrites() { writer.sync {} }

    private func changed() {
        dirty = true
        guard scheduled == nil else { return }
        // At most one write per `coalesce` while a drag goes on; the last change is in it.
        scheduled = Task { [weak self, coalesce] in
            try? await Task.sleep(for: coalesce)
            guard !Task.isCancelled else { return }
            self?.scheduled = nil
            await self?.flushOffMain()
        }
    }

    var file: CanvasJournalFile { CanvasJournalFile(projectName: projectName, entries: pending) }

    /// The base, written now (atomically, as the journal). Only from `record` (no base yet),
    /// `confirmed`, `takeServers` and `flushBase` (what the bridge brought): never from the
    /// journal's own write. It has what the bridge brought too, so a paced write still to come
    /// is not needed any more.
    private func writeBase() {
        baseDirty = false
        baseScheduled?.cancel()
        baseScheduled = nil
        guard !retired, let base else { return }
        baseWrites += 1
        let (store, owner) = (store, owner)
        let file = CanvasBaseFile(nodes: base.values.sorted { $0.id < $1.id })
        do {
            try writer.sync { try store.writeBase(file, for: owner) }
        } catch {
            // The journal is what keeps the changes; the base is for a project the server loses.
            CanvasJournalStore.log.error("canvas journal base not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func writeNow() {
        guard !retired else { return }
        dirty = false
        writes += 1
        writeGeneration += 1
        let (store, owner, file, empty) = (store, owner, file, entries.isEmpty)
        do {
            // Empty only after confirmed saves and the user's choices: then the file goes, its base with it.
            // On the writer's queue, behind any off-main write still on its way.
            try writer.sync { if empty { try store.remove(owner) } else { try store.write(file, for: owner) } }
            if empty { base = nil }
            lastWriteFailed = false
        } catch {
            // Kept in memory: the next change or flush tries again.
            dirty = true
            lastWriteFailed = true
            CanvasJournalStore.log.error("canvas journal not written: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// A journal write begun off the main actor (`CanvasJournal.startFlushOffMain`, block stall
/// fix): `finish` it with the journal before what needs it on disk.
public struct OffMainWrite: Sendable {
    /// Nil: no write of its own, only the wait for the ones on their way.
    let generation: Int?
    let done: Done

    /// The write's outcome (nil: on disk; else why not), for one waiter, whichever comes first.
    final class Done: @unchecked Sendable {
        private let lock = NSLock()
        private var outcome: String??
        private var waiter: CheckedContinuation<String?, Never>?

        func finish(_ failure: String?) {
            let waiting = lock.withLock { () -> CheckedContinuation<String?, Never>? in
                if let waiter { self.waiter = nil; return waiter }
                outcome = .some(failure)
                return nil
            }
            waiting?.resume(returning: failure)
        }

        func wait() async -> String? {
            await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                let ready = lock.withLock { () -> String?? in
                    if let outcome { return outcome }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }
}

/// One save of a canvas that came back (`CanvasJournal.saveLanded`, block reopen).
public struct CanvasSaveLanding: Sendable, Equatable {
    /// What the server took.
    public struct Taken: Sendable, Equatable {
        public var upserts: [CanvasNode]
        public var removals: [String]
        public init(upserts: [CanvasNode], removals: [String]) {
            self.upserts = upserts
            self.removals = removals
        }
    }
    /// The save's number (`CanvasJournal.saveSetsOff`).
    public var save: Int
    /// Nil: refused, never answered, or nothing was sent.
    public var taken: Taken?
}

/// Every project's journal in this process: one live object per user, workspace and project, so
/// a window closed and opened again (or a closed window's last save still on its way) writes to
/// the same entries.
@MainActor
public final class CanvasJournals {
    public static let shared = CanvasJournals(store: .standard)

    public let store: CanvasJournalStore
    private let coalesce: Duration
    private let basePace: Duration
    private var open: [DraftOwner: CanvasJournal] = [:]
    /// Släng's saves already on their way: followed until each came back, and
    /// what the server took of them is told ("N ändringar hann sparas innan du slängde").
    public let discardWait = CanvasDiscardWait()

    /// `coalesce`: the shortest time between two writes while changes go on (200 ms).
    /// `basePace`: the shortest time between two writes of the base for what the bridge brought,
    /// the confirmations' pace (2 s; the project window's save loop).
    public init(store: CanvasJournalStore, coalesce: Duration = .milliseconds(200), basePace: Duration = .seconds(2)) {
        self.store = store
        self.coalesce = coalesce
        self.basePace = basePace
    }

    /// The project's journal: the live one, or the file's when the project opens the first time
    /// in this run. Only `owner.userId`'s, in `owner.workspaceId`.
    public func journal(for owner: DraftOwner, projectName: String) -> CanvasJournal {
        if let journal = open[owner], !journal.retired {
            journal.projectName = projectName
            return journal
        }
        let journal = CanvasJournal(owner: owner, projectName: projectName, store: store, coalesce: coalesce, basePace: basePace)
        open[owner] = journal
        return journal
    }

    /// The project's live journal in this run, if it has one (never made here): what a project
    /// opened again asks for the saves still on their way from a window that closed
    /// (`PreviousCanvasSaveWait`, block reopen). Nil when the project has not been open in this
    /// run, or its journal was let go: then nothing of it can be on its way.
    public func liveJournal(for owner: DraftOwner) -> CanvasJournal? {
        guard let journal = open[owner], !journal.retired else { return nil }
        return journal
    }

    /// Writes everything that is waiting (quit, sign-out), the base's changes from the bridge too.
    public func flushAll() {
        for journal in open.values {
            journal.flush()
            journal.flushBase()
        }
    }

    /// How many of the user's projects have canvas changes waiting on this Mac.
    public func projectCount(userId: String) -> Int {
        flushAll()
        return store.projectFiles(userId: userId).count
    }

    /// Journals of projects in `workspaceId` that are not in `listed` (the workspace's list as
    /// the server gave it just now): the server no longer has them for this user.
    public func orphans(userId: String, workspaceId: String, listed: Set<String>) -> [CanvasJournalOrphan] {
        flushAll()
        return store.journals(userId: userId, workspaceId: workspaceId)
            .filter { !listed.contains($0.owner.projectId) && !$0.file.entries.isEmpty }
            .map { CanvasJournalOrphan(owner: $0.owner, projectName: $0.file.projectName, entries: $0.file.entries, base: $0.base,
                                       files: [store.url(for: $0.owner), store.baseURL(for: $0.owner)]) }
    }

    /// The user chose to let one project's changes go from this Mac: they went to a new project,
    /// whose canvas was read back (`CanvasJournalRescue.saveAsNewProject`). The journal and its
    /// base go, and the live journal writes no more.
    func retire(_ owner: DraftOwner) throws {
        open[owner]?.retire()
        open[owner] = nil
        try store.remove(owner)
    }

    /// Släng at sign-out (only from `SignOutCanvasJournals.answer`): every journal of the user.
    func discardAll(userId: String) {
        // A save already on its way cannot be called back: followed from here, before anything is
        // let go, so that what the server takes of it is told, never a silent late write (block
        // discard). What has not been sent yet never is: a discarded journal's saver sends nothing.
        discardWait.follow(open.filter { $0.key.userId == userId }.map(\.value))
        for (owner, journal) in open where owner.userId == userId { journal.discard() }
        open = open.filter { $0.key.userId != userId }
        do { try store.removeAllJournals(userId: userId) } catch {
            CanvasJournalStore.log.error("canvas journals not removed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Signing out never removes waiting canvas changes without asking, as the saved drafts: with
/// journals on this Mac it asks "Ändringar på canvasen i 2 projekt har inte sparats på servern."
/// with Behåll (the default, and Esc: they are sent after the next sign-in of the same user) and
/// Släng (destructive).
public enum SignOutCanvasJournals {
    public enum Answer: Sendable, Equatable { case keep, discard }

    public static let defaultAnswer = Answer.keep
    public static let escapeAnswer = Answer.keep

    /// Nil: nothing to ask. Else the number of projects.
    @MainActor
    public static func question(_ journals: CanvasJournals, userId: String?) -> Int? {
        guard let userId, !userId.isEmpty else { return nil }
        let count = journals.projectCount(userId: userId)
        return count > 0 ? count : nil
    }

    @MainActor
    public static func answer(_ answer: Answer, journals: CanvasJournals, userId: String?) {
        guard let userId, !userId.isEmpty else { return }
        switch answer {
        case .keep: journals.flushAll()
        case .discard: journals.discardAll(userId: userId)
        }
    }

    public static func title(count: Int) -> String { L("canvasJournal.signOut.title", count: count) }
    public static var message: String { L("canvasJournal.signOut.message") }
    public static var keep: String { L("canvasJournal.signOut.keep") }
    public static var discard: String { L("canvasJournal.signOut.discard") }
}

extension CanvasNode {
    /// The same node as the server stores it: its position, size and rotation are 32-bit floats
    /// there (`real`) and its stacking an integer, so a node read back is not bit for bit what
    /// was sent. Everything else (type, lock, group, `data`) must be equal.
    public func matchesStored(_ other: CanvasNode) -> Bool {
        func near(_ a: Double, _ b: Double) -> Bool {
            a == b || Float(a) == Float(b) || abs(a - b) <= max(1, abs(a), abs(b)) * 1e-5
        }
        return id == other.id && type == other.type && locked == other.locked && groupId == other.groupId && data == other.data
            && near(x, other.x) && near(y, other.y) && near(width, other.width) && near(height, other.height)
            && near(rotation, other.rotation) && zIndex.rounded() == other.zIndex.rounded()
    }
}

/// Two node states (nil: no such node) as the server stores them.
func sameAsStored(_ a: CanvasNode?, _ b: CanvasNode?) -> Bool {
    switch (a, b) {
    case (nil, nil): true
    case let (a?, b?): a.matchesStored(b)
    default: false
    }
}
