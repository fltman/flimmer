import Foundation
import os

// SCREENPLAY TEXT THE SERVER HAS NOT STORED IS KEPT ON THIS MAC.
//
// Before, text typed in Manus lived only in `ScreenplaySession`'s memory until the bridge acked
// it: a crash, a quit, a window closed offline or with a batch on its way, the conflict frame, a
// reconnect after the server moved, or a lost access took what had not been confirmed. Now every
// open session writes a journal of its own,
//
//     Application Support/Flimmer/ScriptJournal/<user>/<workspace>/<project>/<script>/<session>.log
//                                                                              <session>.checkpoint.json
//
// (never under `Journal/`, which the canvas journal walks and Släng removes whole). The unit is
// the block list the bridge speaks (`ScreenplayBlock`), not Yjs.
//
//  - The CHECKPOINT holds `base` (what the server last confirmed), `wanted` (this Mac's text),
//    `upTo` (the last log line it covers) and `held` (this Mac's text while it waits for the
//    user's choice, after a conflict or a replaced document). It is written atomically (a
//    temporary file, F_FULLFSYNC, rename, the folder synced) when the file starts, at compaction
//    and when `held` or the base from a merge changes.
//  - The LOG is one line per write: `<crc32 hex> <json>\n`, with `{"n","at","ops"}` (the change
//    from the previous line's text, without `old`) or `{"n","confirmed":m}` (the server stored
//    the text of line m). Each line is written and F_FULLFSYNCed before anything that depends
//    on it is sent. A last line without its newline or with a wrong CRC was never sent and is
//    skipped; a bad line in the middle keeps what reads up to it, and the file is moved aside
//    (`.unreadable-<time>`), never deleted.
//  - WHEN: at most 250 ms after the first change since the last write (a fixed cap, not a delay
//    that starts again), and always before a batch is sent (`writeBeforeSend`, awaited by the
//    session, on a serial queue off the main thread), at close, quit, sign-out and when the
//    access goes (`writeAgain`). A crash takes at most 250 ms of typing; nothing sent is lost.
//  - WHEN AN ENTRY GOES: only when the server confirms it (`confirmed`, an ack whose `stored` is
//    not false). A journal whose text is the confirmed text and that holds nothing is removed. In
//    local mode (PGlite never fsyncs) the confirmed file stays `linger` (60 s) more, and the next
//    open finds the server has the text and removes it without sending.
//  - LOCK: a live journal holds flock(LOCK_EX|LOCK_NB) on its log. A file whose lock can be taken
//    and that no live journal in this process has was left by a crash and may be replayed; a
//    locked file belongs to another Flimmer process and is left alone.
//  - Files are 0600, folders 0700; no key, no password. Nothing is removed by age: never silently.

/// Which script, whose.
public struct ScriptJournalKey: Hashable, Sendable, Codable {
    public var userId: String
    public var workspaceId: String
    public var projectId: String
    public var scriptId: String
    public init(userId: String, workspaceId: String, projectId: String, scriptId: String) {
        self.userId = userId; self.workspaceId = workspaceId; self.projectId = projectId; self.scriptId = scriptId
    }
    public init(_ owner: DraftOwner, scriptId: String) {
        self.init(userId: owner.userId, workspaceId: owner.workspaceId, projectId: owner.projectId, scriptId: scriptId)
    }
    public var project: DraftOwner { DraftOwner(userId: userId, workspaceId: workspaceId, projectId: projectId) }
}

/// This Mac's text while it waits for the user's choice (plan 6.4).
public struct ScriptJournalHeld: Codable, Sendable, Equatable {
    public enum Reason: String, Codable, Sendable { case conflict, replaced, scriptGone }
    public var reason: Reason
    /// "Din text": this Mac's whole text when it began to wait.
    public var mine: [ScreenplayBlock]
    /// "På servern": the server's text then.
    public var theirs: [ScreenplayBlock]
    public var conflicts: [ScriptJournalConflict]
    public var since: Date
    public init(reason: Reason, mine: [ScreenplayBlock], theirs: [ScreenplayBlock], conflicts: [ScriptJournalConflict] = [], since: Date = Date()) {
        self.reason = reason; self.mine = mine; self.theirs = theirs; self.conflicts = conflicts; self.since = since
    }
}

public struct ScriptJournalCheckpoint: Codable, Sendable, Equatable {
    public var version = 1
    public var scriptId: String
    public var scriptName: String
    public var projectName: String
    public var serverHost: String
    public var base: [ScreenplayBlock]
    public var wanted: [ScreenplayBlock]
    public var upTo: Int
    public var held: ScriptJournalHeld?
    public var writtenAt: Date
}

/// A change in a log line: an op as the bridge's, without `old` (the journal has `base`).
struct ScriptJournalOp: Codable, Equatable {
    var op: String
    var index: Int
    var block: ScreenplayBlock?

    init(_ op: ScreenplayOp) {
        switch op {
        case .set(let i, _, let b): self.op = "set"; index = i; block = b
        case .insert(let i, let b): self.op = "insert"; index = i; block = b
        case .delete(let i, _): self.op = "delete"; index = i; block = nil
        }
    }

    /// Applied to `blocks`; nil when it does not fit (a damaged line).
    func apply(_ blocks: inout [ScreenplayBlock]) -> Bool {
        switch op {
        case "set": guard let block, blocks.indices.contains(index) else { return false }; blocks[index] = block
        case "insert": guard let block, index >= 0, index <= blocks.count else { return false }; blocks.insert(block, at: index)
        case "delete": guard blocks.indices.contains(index) else { return false }; blocks.remove(at: index)
        default: return false
        }
        return true
    }
}

struct ScriptJournalLine: Codable, Equatable {
    var n: Int
    var at: Date?
    var ops: [ScriptJournalOp]?
    var confirmed: Int?
}

enum ScriptJournalCRC {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
    static func hex(_ data: Data) -> String { String(format: "%08x", crc32(data)) }
}

/// What a journal on disk holds, read back.
public struct ScriptJournalContents: Sendable, Equatable {
    public var key: ScriptJournalKey
    public var sessionId: String
    public var checkpoint: ScriptJournalCheckpoint
    /// The text as of the last good line.
    public var base: [ScreenplayBlock]
    public var wanted: [ScreenplayBlock]
    public var lastLine: Int
    /// A bad line in the middle: the file was moved aside here (what read up to it is above).
    public var movedAside: URL?
    /// Nothing waits: the text is the confirmed text and nothing is held.
    public var isSettled: Bool { wanted == base && checkpoint.held == nil }
}

/// A journal on disk that no live session in this process has and whose lock is free.
public struct ScriptJournalRecovered: Sendable, Equatable {
    public var contents: ScriptJournalContents
    public var logURL: URL
    public var checkpointURL: URL
    public var key: ScriptJournalKey { contents.key }
    public var scriptName: String { contents.checkpoint.scriptName }
}

/// A journal whose project the server no longer lists for this user (plan 5.4).
public struct ScriptJournalOrphan: Sendable, Equatable {
    public var key: ScriptJournalKey
    public var sessionId: String
    public var projectName: String
    public var scriptName: String
    public var blocks: [ScreenplayBlock]
    public var files: [URL]
}

/// Test seams of the writer (a crash between two steps).
public struct ScriptJournalHooks: Sendable {
    /// Between a log line's write and its sync.
    public var betweenWriteAndSync: @Sendable () throws -> Void = {}
    /// Between the checkpoint's rename and the log's truncation (compaction).
    public var betweenCheckpointAndTruncate: @Sendable () throws -> Void = {}
    /// Before the checkpoint's rename.
    public var beforeCheckpointRename: @Sendable () throws -> Void = {}
    public init() {}
}

/// The 250 ms cap and the local mode's 60 s: a real clock in the app, a gate in tests.
public protocol ScriptJournalTimer: Sendable {
    func sleep(_ duration: Duration) async
}

public struct ScriptJournalClock: ScriptJournalTimer {
    public init() {}
    public func sleep(_ duration: Duration) async { try? await Task.sleep(for: duration) }
}

// MARK: - Store

public struct ScriptJournalStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }
    static let log = Logger(subsystem: "com.brattoo.flimmer", category: "scriptJournal")

    private final class Shared: @unchecked Sendable { let lock = NSLock(); var root: URL? }
    private static let shared = Shared()

    /// `Application Support/Flimmer/ScriptJournal`, or where `useStandardRoot` put it.
    public static var standard: ScriptJournalStore {
        if let root = shared.lock.withLock({ shared.root }) { return ScriptJournalStore(root: root) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return ScriptJournalStore(root: support.appendingPathComponent("Flimmer/ScriptJournal", isDirectory: true))
    }

    /// `folder`: the app's data folder; the script journals are `ScriptJournal` in it, beside `Journal`.
    public static func useStandardRoot(in folder: URL) {
        shared.lock.withLock { shared.root = folder.appendingPathComponent("ScriptJournal", isDirectory: true) }
    }

    public func userFolder(_ userId: String) -> URL { root.appendingPathComponent(DraftArchive.component(userId), isDirectory: true) }

    public func projectFolder(_ owner: DraftOwner) -> URL {
        userFolder(owner.userId)
            .appendingPathComponent(DraftArchive.component(owner.workspaceId), isDirectory: true)
            .appendingPathComponent(DraftArchive.component(owner.projectId), isDirectory: true)
    }

    public func folder(_ key: ScriptJournalKey) -> URL {
        projectFolder(key.project).appendingPathComponent(DraftArchive.component(key.scriptId), isDirectory: true)
    }

    public func logURL(_ key: ScriptJournalKey, session: String) -> URL { folder(key).appendingPathComponent("\(session).log") }
    public func checkpointURL(_ key: ScriptJournalKey, session: String) -> URL { folder(key).appendingPathComponent("\(session).checkpoint.json") }

    func makeFolder(_ key: ScriptJournalKey) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder(key), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var url = folder(key)
        while url.path.count > root.path.count {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            url.deleteLastPathComponent()
        }
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    /// One log line as written: `<crc32 hex> <json>\n`.
    static func lineData(_ line: ScriptJournalLine) throws -> Data {
        let json = try encode(line)
        var out = Data(ScriptJournalCRC.hex(json).utf8)
        out.append(0x20)
        out.append(json)
        out.append(0x0A)
        return out
    }

    /// Every session on disk under a project: (script id, session id), oldest checkpoint first.
    public func sessions(in owner: DraftOwner) -> [(key: ScriptJournalKey, session: String)] {
        let files = FileManager.default
        let project = projectFolder(owner)
        var out: [(ScriptJournalKey, String, Date)] = []
        for scriptFolder in (try? files.contentsOfDirectory(atPath: project.path)) ?? [] {
            guard let scriptId = scriptFolder.removingPercentEncoding else { continue }
            let key = ScriptJournalKey(owner, scriptId: scriptId)
            guard folder(key).lastPathComponent == scriptFolder else { continue }
            for name in (try? files.contentsOfDirectory(atPath: folder(key).path)) ?? [] where name.hasSuffix(".checkpoint.json") && !name.hasPrefix(".") {
                let session = String(name.dropLast(".checkpoint.json".count))
                guard UUID(uuidString: session) != nil else { continue }
                let date = (try? Data(contentsOf: checkpointURL(key, session: session))).flatMap { try? Self.decode(ScriptJournalCheckpoint.self, $0) }?.writtenAt ?? .distantPast
                out.append((key, session, date))
            }
        }
        return out.sorted { ($0.2, $0.1) < ($1.2, $1.1) }.map { ($0.0, $0.1) }
    }

    /// The user's projects that have a journal with waiting text, as (workspace, project).
    public func projectsWithWaitingText(userId: String) -> Set<DraftOwner> {
        let files = FileManager.default
        var out = Set<DraftOwner>()
        let user = userFolder(userId)
        for ws in (try? files.contentsOfDirectory(atPath: user.path)) ?? [] {
            for project in (try? files.contentsOfDirectory(atPath: user.appendingPathComponent(ws).path)) ?? [] {
                guard let wsId = ws.removingPercentEncoding, let projectId = project.removingPercentEncoding else { continue }
                let owner = DraftOwner(userId: userId, workspaceId: wsId, projectId: projectId)
                if sessions(in: owner).contains(where: { read($0.key, session: $0.session).map { !$0.isSettled } ?? false }) { out.insert(owner) }
            }
        }
        return out
    }

    /// Reads a journal back (plan 4): the checkpoint, then the log's lines after `upTo`, in order.
    /// Nil when there is no checkpoint. A bad line in the middle: what read up to it, and the
    /// log moved aside. Reading never changes anything else.
    public func read(_ key: ScriptJournalKey, session: String) -> ScriptJournalContents? {
        let cpURL = checkpointURL(key, session: session), logURL = logURL(key, session: session)
        guard let cpData = try? Data(contentsOf: cpURL) else { return nil }
        guard let checkpoint = try? Self.decode(ScriptJournalCheckpoint.self, cpData) else {
            let aside = moveAside(cpURL, keep: false)
            Self.log.warning("script journal checkpoint unreadable, moved aside to \(aside?.lastPathComponent ?? "nowhere", privacy: .public)")
            return nil
        }
        let data = (try? Data(contentsOf: logURL)) ?? Data()
        // Every complete line in order. A bad line with only bad lines after it was being written
        // when the Mac stopped (never synced, so never sent): skipped. A bad line with a good one
        // after it is damage in the middle: what came before it is kept, and the log is copied aside.
        var lines: [ScriptJournalLine] = []
        var sawBad = false, middleDamage = false
        var rest = data[...]
        while let newline = rest.firstIndex(of: 0x0A) {
            let raw = Data(rest[rest.startIndex..<newline])
            rest = rest[(newline + 1)...]
            if let line = Self.parse(raw) {
                if sawBad { middleDamage = true; break }
                lines.append(line)
            } else {
                sawBad = true
            }
        }
        lines = lines.filter { $0.n > checkpoint.upTo }
        // `confirmed: m` says the server stored line m's text; the base is the text after the last
        // such m that is in this log. One that names a line the checkpoint already covers keeps
        // the checkpoint's base: an older base only makes more conflicts, never a loss.
        let lastConfirmed = lines.compactMap(\.confirmed).filter { $0 > checkpoint.upTo }.max()
        var wanted = checkpoint.wanted
        var base = checkpoint.base
        var last = checkpoint.upTo
        for line in lines {
            if let ops = line.ops {
                var next = wanted
                guard ops.allSatisfy({ $0.apply(&next) }) else { middleDamage = true; break }
                wanted = next
            }
            last = line.n
            if line.n == lastConfirmed { base = wanted }
        }
        var contents = ScriptJournalContents(key: key, sessionId: session, checkpoint: checkpoint, base: base, wanted: wanted, lastLine: last)
        if middleDamage {
            contents.movedAside = moveAside(logURL, keep: true)
            Self.log.warning("script journal log damaged in the middle; kept up to line \(last), copied aside")
        }
        return contents
    }

    static func parse(_ raw: Data) -> ScriptJournalLine? {
        guard raw.count > 9, raw[raw.startIndex + 8] == 0x20 else { return nil }
        let crc = String(decoding: raw.prefix(8), as: UTF8.self)
        let json = Data(raw.dropFirst(9))
        guard ScriptJournalCRC.hex(json) == crc else { return nil }
        return try? decode(ScriptJournalLine.self, json)
    }

    /// `<name>.unreadable-<time>` beside it: kept, never deleted. `keep`: a copy (the original is
    /// compacted from what could be read), else moved.
    func moveAside(_ url: URL, keep: Bool) -> URL? {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        var target = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).unreadable-\(stamp)")
        var n = 1
        while FileManager.default.fileExists(atPath: target.path) {
            n += 1
            target = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).unreadable-\(stamp)-\(n)")
        }
        do {
            if keep { try FileManager.default.copyItem(at: url, to: target) } else { try FileManager.default.moveItem(at: url, to: target) }
            return target
        } catch { return nil }
    }

    /// Removes one session's files, then the folders left empty. Only after a confirmation that
    /// left nothing waiting, or the user's own choice.
    func remove(_ key: ScriptJournalKey, session: String) {
        for url in [logURL(key, session: session), checkpointURL(key, session: session)] where FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        var folder = folder(key)
        while folder.path.count > root.path.count, (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
            folder.deleteLastPathComponent()
        }
    }

    /// Släng at sign-out only (`SignOutJournals`).
    func removeUserFolder(userId: String) throws {
        let folder = userFolder(userId)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// True when the log's lock can be taken now (nobody holds it); the lock is let go at once.
    func lockIsFree(_ url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return !FileManager.default.fileExists(atPath: url.path) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return false }
        flock(fd, LOCK_UN)
        return true
    }
}

// MARK: - Writer (a serial queue, off the main thread)

/// One session's files: the log's descriptor (locked while it lives) and its writes, all on one
/// serial queue. Nothing here runs on the main thread.
final class ScriptJournalWriter: @unchecked Sendable {
    let store: ScriptJournalStore
    let key: ScriptJournalKey
    let session: String
    let hooks: ScriptJournalHooks
    private let queue: DispatchQueue
    // Only on `queue`:
    private var fd: Int32 = -1
    private var logBytes = 0
    private var logLines = 0
    /// A hook threw (a simulated crash): nothing more is written.
    private var dead = false

    init(store: ScriptJournalStore, key: ScriptJournalKey, session: String, hooks: ScriptJournalHooks) {
        self.store = store
        self.key = key
        self.session = session
        self.hooks = hooks
        queue = DispatchQueue(label: "com.brattoo.flimmer.scriptJournal.\(session)", qos: .userInitiated)
    }

    var logURL: URL { store.logURL(key, session: session) }
    var checkpointURL: URL { store.checkpointURL(key, session: session) }

    /// Runs `work` on the queue and hands back its result.
    func run<T: Sendable>(_ work: @escaping @Sendable (ScriptJournalWriter) -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work(self)) }
        }
    }

    /// Queue only: opens (creating) the log and takes its lock. False: another process has it.
    func openLog() -> Bool {
        if fd >= 0 { return true }
        guard !dead else { return false }
        do { try store.makeFolder(key) } catch { return false }
        let d = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard d >= 0 else { return false }
        guard flock(d, LOCK_EX | LOCK_NB) == 0 else { close(d); return false }
        fd = d
        var info = stat()
        if fstat(d, &info) == 0 { logBytes = Int(info.st_size) }
        return true
    }

    struct Written: Sendable { var ok: Bool; var bytes: Int; var syncNanos: UInt64 }

    /// Queue only: appends lines and syncs them to the disk itself.
    func append(_ data: Data, lines: Int) -> Written {
        guard !dead, openLog() else { return Written(ok: false, bytes: 0, syncNanos: 0) }
        guard DurableFile.writeAll(fd, data) else { return Written(ok: false, bytes: 0, syncNanos: 0) }
        do { try hooks.betweenWriteAndSync() } catch { dead = true; return Written(ok: false, bytes: data.count, syncNanos: 0) }
        let start = DispatchTime.now().uptimeNanoseconds
        let synced = DurableFile.fullSync(fd)
        let nanos = DispatchTime.now().uptimeNanoseconds - start
        logBytes += data.count
        logLines += lines
        return Written(ok: synced, bytes: data.count, syncNanos: nanos)
    }

    /// Queue only: the checkpoint, atomically. With `truncate`, the log is emptied after it
    /// (compaction: the checkpoint covers every line, `upTo`).
    func writeCheckpoint(_ checkpoint: ScriptJournalCheckpoint, truncate: Bool) -> Bool {
        guard !dead, openLog() else { return false }
        do {
            let data = try ScriptJournalStore.encode(checkpoint)
            try DurableFile.writeAtomically(data, to: checkpointURL, beforeRename: hooks.beforeCheckpointRename)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: checkpointURL.path)
        } catch {
            if error is ScriptJournalCrash { dead = true }
            return false
        }
        guard truncate else { return true }
        do { try hooks.betweenCheckpointAndTruncate() } catch { dead = true; return false }
        guard ftruncate(fd, 0) == 0, DurableFile.fullSync(fd) else { return false }
        logBytes = 0
        logLines = 0
        return true
    }

    var needsCompaction: Bool { logBytes > 256 * 1024 || logLines > 1000 }
    var sizeNow: Int { logBytes }

    /// Queue only: lets go of the lock (the files stay).
    func closeLog() {
        if fd >= 0 { flock(fd, LOCK_UN); close(fd); fd = -1 }
    }

    /// Queue only: removes the files (after a confirmation or the user's choice) and lets go.
    func removeFiles() {
        closeLog()
        store.remove(key, session: session)
        logBytes = 0
        logLines = 0
    }

    /// Queue only: as a process that ends (a test's crash): the descriptor closes, nothing else.
    func die() {
        dead = true
        if fd >= 0 { close(fd); fd = -1 }
    }

    deinit { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
}

/// What a test's hook throws to stop the writer where a crash would.
public struct ScriptJournalCrash: Error { public init() {} }

// MARK: - Journal (one per session)

/// One open session's journal, on the main actor; its disk work is on its writer's queue.
@MainActor
public final class ScriptJournal {
    public let key: ScriptJournalKey
    public let sessionId: String
    public var scriptName: String
    public var projectName: String
    public let serverHost: String
    let writer: ScriptJournalWriter
    private let timer: ScriptJournalTimer
    private let cap: Duration
    private let linger: Duration?
    private weak var registry: ScriptJournals?

    /// What the server last confirmed.
    public private(set) var base: [ScreenplayBlock]
    /// This Mac's text as the journal has it (written, or queued to be).
    public private(set) var wanted: [ScreenplayBlock]
    /// The newest text, not yet in a line (written within `cap`).
    private var pending: [ScreenplayBlock]?
    public private(set) var held: ScriptJournalHeld?
    private var n = 0
    private var upTo = 0
    /// The files exist (a checkpoint has been written).
    public private(set) var hasFile = false
    private var scheduled: Task<Void, Never>?
    private var lingering: Task<Void, Never>?
    /// The last write did not reach the disk (the close and quit questions then offer Exportera manuset…).
    public private(set) var lastWriteFailed = false
    /// Lines written (tests count them), the bytes of the last change line and the last sync's time.
    public private(set) var writes = 0
    public private(set) var lastLineBytes = 0
    public private(set) var lastSyncNanos: UInt64 = 0
    /// When the text that waits began to wait (the agent's `since`); nil while nothing waits.
    public private(set) var waitingSince: Date?
    /// Let go by Släng: nothing that was not sent is ever sent.
    public private(set) var discarded = false
    /// Let go by the user's choice or a read-back: nothing is written again.
    public private(set) var retired = false
    /// Every write in order (`writeBeforeSend` returns the line its text is in).
    private var lastWrite: Task<Void, Never>?

    init(key: ScriptJournalKey, sessionId: String, scriptName: String, projectName: String, serverHost: String,
         base: [ScreenplayBlock], wanted: [ScreenplayBlock], held: ScriptJournalHeld?, upTo: Int, hasFile: Bool,
         store: ScriptJournalStore, timer: ScriptJournalTimer, cap: Duration, linger: Duration?, hooks: ScriptJournalHooks,
         registry: ScriptJournals?) {
        self.key = key
        self.sessionId = sessionId
        self.scriptName = scriptName
        self.projectName = projectName
        self.serverHost = serverHost
        self.base = base
        self.wanted = wanted
        self.held = held
        self.n = upTo
        self.upTo = upTo
        self.hasFile = hasFile
        self.timer = timer
        self.cap = cap
        self.linger = linger
        self.registry = registry
        writer = ScriptJournalWriter(store: store, key: key, session: sessionId, hooks: hooks)
    }

    /// The newest text this journal keeps (the pending one, else the written one).
    public var text: [ScreenplayBlock] { pending ?? wanted }
    /// Nothing waits: the text is the confirmed text and nothing is held.
    public var isSettled: Bool { text == base && held == nil }
    /// What waits is on this Mac (written, and not let go).
    public var isKeptOnThisMac: Bool { !lastWriteFailed && !retired && pending == nil }
    public var logURL: URL { writer.logURL }

    // MARK: From the session

    /// The server's text while nothing waits (no file, no write): what the next change starts from.
    public func serverState(_ blocks: [ScreenplayBlock]) {
        guard !retired, isSettled, !hasFile else { return }
        base = blocks
        wanted = blocks
    }

    /// A local change (the editor, `replaceAll`). Written within `cap`: the FIRST change after a
    /// write starts the wait, later ones ride along (a cap, never a delay that starts again).
    public func changed(_ blocks: [ScreenplayBlock]) {
        guard !retired, blocks != text else { return }
        isClosed = false
        if isSettled { waitingSince = Date() }
        pending = blocks
        lingering?.cancel()
        lingering = nil
        guard scheduled == nil else { return }
        scheduled = Task { [weak self, timer, cap] in
            await timer.sleep(cap)
            guard !Task.isCancelled, let self else { return }
            self.scheduled = nil
            self.writePending()
        }
    }

    /// A mark of the line a text is in: what `confirmed` names when the server stored it.
    public struct Mark: Sendable, Equatable { public let line: Int }

    /// Before a batch is sent: the journal has `target` on disk (F_FULLFSYNC, off the main thread)
    /// when this returns. Nil when nothing may be sent (let go by Släng). The batch is sent also
    /// when the write failed (the server is better than nothing): `lastWriteFailed` says so.
    public func writeBeforeSend(_ target: [ScreenplayBlock]) async -> Mark? {
        guard !discarded else { return nil }
        if retired { return Mark(line: n) }
        if pending == target {
            pending = nil
            scheduled?.cancel()
            scheduled = nil
        }
        if target != wanted || !hasFile { appendChange(to: target) }
        let mark = Mark(line: n)
        await lastWrite?.value
        return mark
    }

    /// The server stored the text of `mark` (an ack whose `stored` is not false): the base follows,
    /// and a journal with nothing left goes (in local mode after `linger`).
    public func confirmed(_ target: [ScreenplayBlock], mark: Mark?) {
        guard !retired else { return }
        base = target
        if hasFile, let mark { appendLine(ScriptJournalLine(n: n + 1, at: nil, ops: nil, confirmed: mark.line)) }
        if !hasFile, pending == nil, held == nil { wanted = target }
        settleIfDone()
    }

    /// An ack from a server without block S (no `stored`; its snapshots have no `fp`): it acks also
    /// when its store failed or the screenplay was deleted, so nothing is retired and the base is
    /// NOT moved (a moved base would make the next open's check take a lost batch for a stored
    /// one). The file stays through `settleIfDone` and `close`, with no time limit; the next open
    /// merges it with the server's snapshot, and only `.same` removes it, without sending (A6).
    public func acknowledgedWithoutStored() {
        guard !retired else { return }
        keepUntilChecked = true
    }
    /// Set by `acknowledgedWithoutStored` for the rest of this session (a check in this session is
    /// against the old server's memory); a journal adopted at the next open starts without it.
    public private(set) var keepUntilChecked = false

    /// A merge took the server's text as the new base (and `mine` as the text): written now.
    public func takeTheirs(base newBase: [ScreenplayBlock], mine: [ScreenplayBlock]) {
        guard !retired else { return }
        base = newBase
        pending = mine == wanted && hasFile ? nil : mine
        compact()
        settleIfDone()
    }

    /// This Mac's text waits for the user's choice (a conflict, a replaced document, a script gone).
    public func hold(_ held: ScriptJournalHeld) {
        guard !retired else { return }
        self.held = held
        compact()
    }

    /// The user chose, and what had to be read back was read back: nothing is held any more.
    public func releaseHold() {
        guard held != nil, !retired else { return }
        held = nil
        compact()
        settleIfDone()
    }

    /// Writes what waits now (the window closes, quit, sign-out, the access goes) and waits for
    /// the disk. True when it is kept on this Mac.
    @discardableResult
    public func writeAgain() async -> Bool {
        guard !retired else { return true }
        // Closed (the session stopped, which wrote everything): only what is new is written.
        if isClosed, pending == nil { await lastWrite?.value; return !lastWriteFailed }
        writePending()
        if !hasFile, !isSettled { compact() }
        if lastWriteFailed { compact() }
        await lastWrite?.value
        return !lastWriteFailed
    }

    /// The user's choice let the text go (it went into a branch, a new script or project that was
    /// read back; Behåll serverns; Släng min text): the files go.
    public func retire() {
        guard !retired else { return }
        retired = true
        scheduled?.cancel(); scheduled = nil
        lingering?.cancel(); lingering = nil
        pending = nil
        held = nil
        let previous = lastWrite
        lastWrite = Task { [writer] in
            await previous?.value
            await writer.run { $0.removeFiles() }
        }
        registry?.forget(self)
    }

    /// Släng at sign-out: retired, and nothing that was not sent is ever sent.
    func discard() {
        discarded = true
        retire()
    }

    /// The session closed: the lock is let go, the files stay for the next open when text waits.
    public func close() async {
        await writeAgain()
        let previous = lastWrite
        await previous?.value
        if isSettled, hasFile, linger == nil, !keepUntilChecked { removeNow() }
        await lastWrite?.value
        await writer.run { $0.closeLog() }
        isClosed = true
        registry?.forget(self)
    }
    private var isClosed = false

    /// Waits for every write queued so far.
    public func waitForDisk() async { await lastWrite?.value }

    /// The write the 250 ms cap has scheduled, and local mode's wait (tests await them after
    /// opening their gate).
    var scheduledTask: Task<Void, Never>? { scheduled }
    var lingerTask: Task<Void, Never>? { lingering }

    /// A crash, for tests: the writer stops where it is, its descriptor goes as the process's
    /// would (the lock with it), nothing more is written and nothing is cleaned up.
    func simulateCrash() async {
        scheduled?.cancel()
        lingering?.cancel()
        await lastWrite?.value
        await writer.run { $0.die() }
        retired = true
        registry?.forget(self)
    }

    // MARK: Writing

    private func writePending() {
        scheduled?.cancel()
        scheduled = nil
        guard let next = pending else { return }
        pending = nil
        guard next != wanted || !hasFile else { return }
        appendChange(to: next)
    }

    private func appendChange(to target: [ScreenplayBlock]) {
        if !hasFile { startFile() }
        let ops = ScreenplayDiff.ops(from: wanted, to: target).map(ScriptJournalOp.init)
        wanted = target
        appendLine(ScriptJournalLine(n: n + 1, at: Date(), ops: ops, confirmed: nil))
    }

    private func appendLine(_ line: ScriptJournalLine) {
        n = line.n
        guard let data = try? ScriptJournalStore.lineData(line) else { lastWriteFailed = true; return }
        let isChange = line.ops != nil
        writes += 1
        let previous = lastWrite
        lastWrite = Task { [weak self, writer] in
            await previous?.value
            let written = await writer.run { $0.append(data, lines: 1) }
            let needsCompaction = await writer.run { $0.needsCompaction }
            guard let self else { return }
            self.lastWriteFailed = !written.ok
            if isChange { self.lastLineBytes = written.bytes; self.lastSyncNanos = written.syncNanos }
            if needsCompaction { self.compact() }
        }
    }

    /// The first write: the checkpoint with the base (and the held text), then the log.
    private func startFile() {
        hasFile = true
        let checkpoint = makeCheckpoint(wanted: wanted, upTo: n)
        upTo = n
        let previous = lastWrite
        lastWrite = Task { [weak self, writer] in
            await previous?.value
            let ok = await writer.run { $0.writeCheckpoint(checkpoint, truncate: true) }
            if !ok { self?.lastWriteFailed = true }
        }
    }

    /// A new checkpoint covering every line so far, then an empty log (the checkpoint first: a
    /// crash in between reads the old lines as covered).
    func compact() {
        guard !retired else { return }
        if let next = pending { pending = nil; if next != wanted || !hasFile { appendChange(to: next) } }
        hasFile = true
        let checkpoint = makeCheckpoint(wanted: wanted, upTo: n)
        upTo = n
        let previous = lastWrite
        lastWrite = Task { [weak self, writer] in
            await previous?.value
            let ok = await writer.run { $0.writeCheckpoint(checkpoint, truncate: true) }
            self?.lastWriteFailed = !ok
        }
    }

    private func makeCheckpoint(wanted: [ScreenplayBlock], upTo: Int) -> ScriptJournalCheckpoint {
        ScriptJournalCheckpoint(scriptId: key.scriptId, scriptName: scriptName, projectName: projectName, serverHost: serverHost,
                                base: base, wanted: wanted, upTo: upTo, held: held, writtenAt: Date())
    }

    private func settleIfDone() {
        guard isSettled, hasFile, !keepUntilChecked else { return }
        if let linger {
            // Local mode: PGlite never fsyncs; the confirmed text stays a while (plan 3.2).
            lingering?.cancel()
            lingering = Task { [weak self, timer] in
                await timer.sleep(linger)
                guard !Task.isCancelled, let self, self.isSettled, !self.retired else { return }
                self.removeNow()
            }
        } else {
            removeNow()
        }
    }

    /// Nothing waits: the files go (the journal lives on, and starts a new file at the next change).
    private func removeNow() {
        hasFile = false
        waitingSince = nil
        upTo = n
        let previous = lastWrite
        lastWrite = Task { [writer] in
            await previous?.value
            await writer.run { $0.removeFiles() }
        }
    }
}

// MARK: - Registry

/// Every script journal of this process, by session: the live ones (never replayed by anyone
/// else), the ones a crash left (replayed when the project opens), the counts for the sign-out
/// question and the project list's banner.
@MainActor
public final class ScriptJournals {
    public static let shared = ScriptJournals(store: .standard)

    public let store: ScriptJournalStore
    let timer: ScriptJournalTimer
    let cap: Duration
    /// Local mode keeps a confirmed journal this long (plan 3.2); nil in server mode.
    public var linger: Duration?
    public var hooks = ScriptJournalHooks()
    private var live: [String: ScriptJournal] = [:]

    public init(store: ScriptJournalStore, timer: ScriptJournalTimer = ScriptJournalClock(), cap: Duration = .milliseconds(250), linger: Duration? = nil) {
        self.store = store
        self.timer = timer
        self.cap = cap
        self.linger = linger
    }

    /// The 60 s of local mode.
    public static let localLinger: Duration = .seconds(60)

    /// A new journal for a session that opens `key` (its own file: two windows never share one).
    public func open(_ key: ScriptJournalKey, scriptName: String, projectName: String, serverHost: String) -> ScriptJournal {
        let journal = ScriptJournal(key: key, sessionId: UUID().uuidString, scriptName: scriptName, projectName: projectName, serverHost: serverHost,
                                    base: [], wanted: [], held: nil, upTo: 0, hasFile: false, store: store, timer: timer, cap: cap,
                                    linger: linger, hooks: hooks, registry: self)
        live[journal.sessionId] = journal
        return journal
    }

    /// The live journals of a script (two windows).
    public func liveJournals(_ key: ScriptJournalKey) -> [ScriptJournal] { live.values.filter { $0.key == key } }
    public func liveJournals(project owner: DraftOwner) -> [ScriptJournal] { live.values.filter { $0.key.project == owner } }

    /// Journals a crash (or a closed window with text that waited) left in a project: not live in
    /// this process, lock free, oldest first.
    public func recoverable(in owner: DraftOwner) -> [ScriptJournalRecovered] {
        store.sessions(in: owner).compactMap { item in
            guard live[item.session] == nil else { return nil }
            let logURL = store.logURL(item.key, session: item.session)
            guard store.lockIsFree(logURL), let contents = store.read(item.key, session: item.session) else { return nil }
            return ScriptJournalRecovered(contents: contents, logURL: logURL, checkpointURL: store.checkpointURL(item.key, session: item.session))
        }
    }

    /// Takes a recovered journal over (its lock, its text) for a replay or a session. Nil when
    /// another process took it meanwhile, or it is live here.
    public func adopt(_ recovered: ScriptJournalRecovered) async -> ScriptJournal? {
        guard live[recovered.contents.sessionId] == nil else { return nil }
        let c = recovered.contents
        let journal = ScriptJournal(key: c.key, sessionId: c.sessionId, scriptName: c.checkpoint.scriptName, projectName: c.checkpoint.projectName,
                                    serverHost: c.checkpoint.serverHost, base: c.base, wanted: c.wanted, held: c.checkpoint.held,
                                    upTo: c.lastLine, hasFile: true, store: store, timer: timer, cap: cap, linger: linger, hooks: hooks, registry: self)
        guard await journal.writer.run({ $0.openLog() }) else { return nil }
        live[journal.sessionId] = journal
        journal.compact()
        await journal.waitForDisk()
        return journal
    }

    func forget(_ journal: ScriptJournal) {
        if live[journal.sessionId] === journal { live[journal.sessionId] = nil }
    }

    /// Writes what waits in every live journal (quit, sign-out), and waits for the disk.
    public func flushAll() async {
        for journal in live.values { await journal.writeAgain() }
    }

    /// The user's projects with script text waiting on this Mac (the sign-out question).
    public func projects(userId: String) async -> Set<DraftOwner> {
        await flushAll()
        return store.projectsWithWaitingText(userId: userId)
    }

    /// Journals of projects in `workspaceId` that are not in `listed` (plan 5.4).
    public func orphans(userId: String, workspaceId: String, listed: Set<String>) async -> [ScriptJournalOrphan] {
        await flushAll()
        let workspace = store.userFolder(userId).appendingPathComponent(DraftArchive.component(workspaceId), isDirectory: true)
        var out: [ScriptJournalOrphan] = []
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: workspace.path)) ?? []).sorted() {
            guard let projectId = name.removingPercentEncoding, !listed.contains(projectId) else { continue }
            let owner = DraftOwner(userId: userId, workspaceId: workspaceId, projectId: projectId)
            for item in store.sessions(in: owner) {
                guard let c = store.read(item.key, session: item.session), !c.isSettled else { continue }
                out.append(ScriptJournalOrphan(key: item.key, sessionId: item.session, projectName: c.checkpoint.projectName,
                                               scriptName: c.checkpoint.scriptName, blocks: c.checkpoint.held?.mine ?? c.wanted,
                                               files: [store.logURL(item.key, session: item.session), store.checkpointURL(item.key, session: item.session)]))
            }
        }
        return out
    }

    /// An orphan's text went to a new project (read back) or the user let it go: its files go.
    public func retire(_ orphan: ScriptJournalOrphan) {
        if let journal = live[orphan.sessionId] { journal.retire(); return }
        store.remove(orphan.key, session: orphan.sessionId)
    }

    /// Släng at sign-out: every journal of the user; nothing of them is sent after this.
    func discardAll(userId: String) {
        for journal in live.values where journal.key.userId == userId { journal.discard() }
        do { try store.removeUserFolder(userId: userId) } catch {
            ScriptJournalStore.log.error("script journals not removed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
