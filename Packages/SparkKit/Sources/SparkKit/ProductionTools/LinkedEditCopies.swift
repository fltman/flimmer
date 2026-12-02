import CoreGraphics
import CryptoKit
import Foundation

// MARK: - What a working copy held when it was last sent to Flimmer

/// The content of a file at one moment: its SHA-256, with its size and modification time.
/// Two fingerprints are the same content when the hashes are (`sameContent`); the time is
/// kept for the user to read, never compared: it can change without the content changing,
/// and content can change without it.
public struct FileFingerprint: Codable, Sendable, Equatable {
    public var sha256: String
    public var size: Int
    public var modified: Date

    public init(sha256: String, size: Int, modified: Date) {
        self.sha256 = sha256
        self.size = size
        self.modified = modified
    }

    /// Reads `file` in pieces (an audio file can be large) and hashes it.
    public static func of(_ file: URL) throws -> FileFingerprint {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        var size = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
            size += chunk.count
        }
        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        return FileFingerprint(sha256: hasher.finalize().map { String(format: "%02x", $0) }.joined(), size: size,
                               modified: modified ?? Date(timeIntervalSince1970: 0))
    }

    public func sameContent(as other: FileFingerprint) -> Bool { size == other.size && sha256 == other.sha256 }

    /// The SHA-256 of `data`, as `sha256` is written.
    public static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - The record beside a working copy

/// What Flimmer remembers on disk about one working copy that is being edited in another app
/// ("Redigera i Glimmer", "Redigera i Jämmer", "Redigera i Photoshop"), so that work in it
/// that never came back can be found after Flimmer has quit, crashed or closed the project.
///
/// Written when the link starts and again after every upload that succeeded. It holds ids, a
/// name and a local path: no server address, no secret, no token and no media URL. Nothing
/// of it is sent anywhere, to the other apps least of all.
public struct LinkedEditRecord: Codable, Sendable, Equatable {
    public enum Editor: String, Codable, Sendable, CaseIterable {
        case glimmer, jammer, photoshop

        /// The folder's name, the same as it had in the temporary directory.
        public var folderName: String {
            switch self {
            case .glimmer: "FlimmerGlimmer"
            case .jammer: "FlimmerJammer"
            case .photoshop: "SparkPhotoshop"
            }
        }

        /// What the user reads.
        public var displayName: String {
            switch self {
            case .glimmer: Sibling.glimmer.displayName
            case .jammer: Sibling.jammer.displayName
            case .photoshop: "Photoshop"
            }
        }
    }

    public enum Kind: String, Codable, Sendable { case image, audio }

    public var version = 1
    public var projectId: String
    public var editor: Editor
    public var kind: Kind
    /// A picture: the canvas node it is shown in, and its original asset when one is known.
    public var nodeId: String?
    public var assetId: String?
    /// Sound: the timeline clip.
    public var clipId: String?
    /// The original's name, for the user.
    public var originalName: String
    /// The working copy.
    public var path: String
    public var startedAt: Date
    /// The working copy as Flimmer wrote it, before the other app touched it.
    public var original: FileFingerprint
    /// The original picture's size in pixels (its first version is recorded with it).
    public var originalPixelWidth: Double?
    public var originalPixelHeight: Double?
    /// The content the last upload that succeeded was made from; nil: nothing has come back yet.
    public var lastUpload: FileFingerprint?
    public var lastUploadAt: Date?
    /// The content an upload was started from and that is not yet recorded as arrived: written
    /// just before the file is sent, cleared when the upload is recorded. One that is still
    /// here was cut off (Flimmer quit or crashed while it ran) or failed: whether the server
    /// got it is not known from this record alone (`LinkedEditArrival`).
    public var pendingUpload: FileFingerprint?
    public var pendingUploadAt: Date?

    public var originalPixelSize: CGSize? {
        guard let w = originalPixelWidth, let h = originalPixelHeight else { return nil }
        return CGSize(width: w, height: h)
    }

    /// What the working copy must differ from to hold work that never came back.
    public var returned: FileFingerprint { lastUpload ?? original }
}

/// A working copy as the clean-up and the list of unreturned edits see it.
public enum LinkedCopyState: String, Sendable, Equatable, CaseIterable {
    /// No record: a copy from a build before the record, or a link that never got that far.
    case noRecord
    /// The record or the file cannot be read: nothing is known, so nothing is taken away.
    case unreadable
    /// The record is there but the file is gone: there is no work left to keep.
    case missing
    /// Its content is what the last upload was made from.
    case returned
    /// Never uploaded, and still what Flimmer wrote.
    case untouched
    /// It differs from the last upload, or was never uploaded and differs from the original:
    /// work that never came back.
    case unreturned
}

public enum LinkedCopyDecision: Sendable, Equatable { case remove, keep }

/// A working copy with work in it that never came back to Flimmer.
public struct UnreturnedEdit: Identifiable, Sendable, Equatable {
    public var record: LinkedEditRecord
    /// The working copy, where it is now.
    public var file: URL
    /// When the file was last changed.
    public var changedAt: Date
    /// The file is what an upload was started from, and that upload was never recorded as
    /// arrived: the server may already have it. Nothing is uploaded from it before the server
    /// has been asked (`LinkedEditArrival.settle`).
    public var uploadInDoubt = false
    /// What asking the server gave, while the edit is in doubt; nil: not in doubt.
    public var doubt: Doubt?
    public var id: String { file.path }

    /// Why an edit whose upload was cut off is still listed.
    public enum Doubt: Sendable, Equatable {
        /// The server could not be asked.
        case unchecked
        /// The content is on the server, but the save was never finished: the take is not in
        /// place, or the picture does not show the version.
        case unfinished(LinkedEditArrival.Found)
        /// Something on the server may be this save, and cannot be compared by content: their names.
        case possibly([String])
    }
}

// MARK: - Where the working copies and their records live

/// The working copies of pictures and sound being edited in another app, and the record
/// beside each: `<root>/<FlimmerGlimmer|FlimmerJammer|SparkPhotoshop>/<id>/<file>` and
/// `<root>/…/<id>.json`.
///
/// **Where.** `Application Support/Flimmer/LinkedEdits`, in the app's sandbox container.
/// They used to be in the temporary directory, which the system may empty (at restart, and
/// after some days without use), so nothing there could be promised to last. Both places
/// are in the same container, so the other apps reach the file exactly as before: Flimmer
/// opens it through LaunchServices, which gives the receiving app access to that one file
/// (the series' shared rules); the folder's name and the file's name are unchanged.
///
/// **The record is beside the folder, not in it**, so writing it never looks like a save to
/// the watcher on the folder, and the other app is never handed it.
public struct LinkedEditStore: Sendable, Equatable {
    public let root: URL

    public init(root: URL) { self.root = root }

    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var root: URL?
        var live: Set<String> = []
    }
    private static let shared = Shared()

    /// The app's own store. `useStandardRoot` moves it (a debug build's `-localDataRoot`).
    public static var standard: LinkedEditStore {
        if let root = shared.lock.withLock({ shared.root }) { return LinkedEditStore(root: root) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return LinkedEditStore(root: support.appendingPathComponent("Flimmer/LinkedEdits", isDirectory: true))
    }

    /// `folder`: the app's data folder (`Application Support/Flimmer`); the store is `LinkedEdits` in it.
    public static func useStandardRoot(in folder: URL) {
        shared.lock.withLock { shared.root = folder.appendingPathComponent("LinkedEdits", isDirectory: true) }
    }

    public func baseDirectory(for editor: LinkedEditRecord.Editor) -> URL {
        root.appendingPathComponent(editor.folderName, isDirectory: true)
    }

    // MARK: Live links

    /// Working copies a link in this process is watching: never listed as unreturned and
    /// never cleaned away, whatever their state.
    static func setLive(_ file: URL, _ live: Bool) {
        let path = file.standardizedFileURL.path
        shared.lock.withLock {
            if live { shared.live.insert(path) } else { shared.live.remove(path) }
        }
    }

    public static func isLive(_ file: URL) -> Bool {
        let path = file.standardizedFileURL.path
        return shared.lock.withLock { shared.live.contains(path) }
    }

    // MARK: The journal at a glance (for `GET /api/v1/status`)

    /// How many working copies have a record (`entries`), how many records cannot be read
    /// (`broken`) and how many are watched by a link in this process (`live`). Reads the folders
    /// and the small records only, never a working copy; call it off the main thread
    /// (`AgentStatusBoard` keeps the last answer in memory).
    public func journalSummary() -> (entries: Int, broken: Int, live: Int) {
        let files = FileManager.default
        var entries = 0, broken = 0, live = 0
        for editor in LinkedEditRecord.Editor.allCases {
            let base = baseDirectory(for: editor)
            for name in (try? files.contentsOfDirectory(atPath: base.path)) ?? [] where !name.hasSuffix(".json") {
                let entry = base.appendingPathComponent(name, isDirectory: true)
                do {
                    guard let record = try Self.record(forEntry: entry) else { continue }
                    entries += 1
                    if Self.isLive(Self.file(of: record, inEntry: entry)) { live += 1 }
                } catch {
                    broken += 1
                }
            }
        }
        return (entries, broken, live)
    }

    // MARK: The record

    /// The folder of one working copy.
    public static func entry(of file: URL) -> URL { file.deletingLastPathComponent() }

    public static func recordURL(forEntry entry: URL) -> URL {
        entry.deletingLastPathComponent().appendingPathComponent(entry.lastPathComponent + ".json")
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    /// The record of the working copy in `entry`; nil when there is none. Throws when there
    /// is one that cannot be read.
    public static func record(forEntry entry: URL) throws -> LinkedEditRecord? {
        let url = recordURL(forEntry: entry)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try decoder.decode(LinkedEditRecord.self, from: Data(contentsOf: url))
    }

    public static func write(_ record: LinkedEditRecord, forEntry entry: URL) throws {
        try encoder.encode(record).write(to: recordURL(forEntry: entry), options: .atomic)
    }

    /// A link starts: the record of the working copy `file` as Flimmer just wrote it.
    @discardableResult
    public static func begin(file: URL, projectId: String, editor: LinkedEditRecord.Editor, kind: LinkedEditRecord.Kind,
                             nodeId: String? = nil, assetId: String? = nil, clipId: String? = nil, originalName: String,
                             originalPixelSize: CGSize? = nil, now: Date = Date()) throws -> LinkedEditRecord {
        let record = LinkedEditRecord(projectId: projectId, editor: editor, kind: kind, nodeId: nodeId, assetId: assetId, clipId: clipId,
                                      originalName: originalName, path: file.path, startedAt: now, original: try .of(file),
                                      originalPixelWidth: originalPixelSize.map { Double($0.width) },
                                      originalPixelHeight: originalPixelSize.map { Double($0.height) })
        try write(record, forEntry: entry(of: file))
        return record
    }

    /// An upload is about to be sent: `snapshot` is the stable copy of `file` it is made from.
    /// On disk before the first byte goes, so that a quit or a crash while it runs leaves
    /// "this content may be on the server" behind, and not just a copy that differs.
    public static func markUploadStarted(workingCopy file: URL, from snapshot: URL, now: Date = Date()) {
        let entry = entry(of: file)
        guard var record = try? record(forEntry: entry), let sending = try? FileFingerprint.of(snapshot) else { return }
        record.pendingUpload = sending
        record.pendingUploadAt = now
        try? write(record, forEntry: entry)
    }

    /// An upload succeeded: `snapshot` is the stable copy of `file` it was made from. Does
    /// nothing for a working copy without a record. A record that cannot be written stays as
    /// it was, so the copy counts as not returned: the safe side.
    public static func markUploaded(workingCopy file: URL, from snapshot: URL, now: Date = Date()) {
        guard let uploaded = try? FileFingerprint.of(snapshot) else { return }
        markUploaded(workingCopy: file, content: uploaded, now: now)
    }

    /// The content `uploaded` is on the server (an upload that succeeded, or one the server
    /// was found to have: `LinkedEditArrival`).
    public static func markUploaded(workingCopy file: URL, content uploaded: FileFingerprint, now: Date = Date()) {
        let entry = entry(of: file)
        guard var record = try? record(forEntry: entry) else { return }
        record.lastUpload = uploaded
        record.lastUploadAt = now
        record.pendingUpload = nil
        record.pendingUploadAt = nil
        try? write(record, forEntry: entry)
    }

    /// The server was asked and does not have what the cut-off upload was sending: the copy
    /// is an ordinary unreturned edit from now on.
    public static func clearPendingUpload(workingCopy file: URL) {
        let entry = entry(of: file)
        guard var record = try? record(forEntry: entry), record.pendingUpload != nil else { return }
        record.pendingUpload = nil
        record.pendingUploadAt = nil
        try? write(record, forEntry: entry)
    }

    /// Removes a working copy's folder and its record.
    public static func remove(entry: URL) {
        try? FileManager.default.removeItem(at: entry)
        try? FileManager.default.removeItem(at: recordURL(forEntry: entry))
    }

    // MARK: State and the rule

    /// The working copy's file in `entry`: the record's file name, in the folder as it is now.
    static func file(of record: LinkedEditRecord, inEntry entry: URL) -> URL {
        entry.appendingPathComponent((record.path as NSString).lastPathComponent)
    }

    public static func state(ofEntry entry: URL) -> (state: LinkedCopyState, record: LinkedEditRecord?) {
        let found = inspect(entry)
        return (found.state, found.record)
    }

    /// The state, with the file's content as it is now (hashed once).
    static func inspect(_ entry: URL) -> (state: LinkedCopyState, record: LinkedEditRecord?, now: FileFingerprint?) {
        let record: LinkedEditRecord?
        do { record = try self.record(forEntry: entry) } catch { return (.unreadable, nil, nil) }
        guard let record else { return (.noRecord, nil, nil) }
        let file = file(of: record, inEntry: entry)
        guard FileManager.default.fileExists(atPath: file.path) else { return (.missing, record, nil) }
        guard let now = try? FileFingerprint.of(file) else { return (.unreadable, record, nil) }
        if now.sameContent(as: record.returned) { return (record.lastUpload == nil ? .untouched : .returned, record, now) }
        return (.unreturned, record, now)
    }

    /// The rule. Work that never came back is kept whatever its age, and so is anything that
    /// cannot be read. A copy that holds nothing Flimmer does not already have (it equals the
    /// last upload, or was never changed), one without a record and a record without its file
    /// go once nothing in them has changed for `keepFor`: until then the other app may still
    /// have the file open and save into it.
    public static func decision(for state: LinkedCopyState, lastChange: Date, now: Date,
                                keepFor: TimeInterval = TemporaryLeftovers.keepEditsFor) -> LinkedCopyDecision {
        switch state {
        case .unreturned, .unreadable: .keep
        case .returned, .untouched, .noRecord, .missing: now.timeIntervalSince(lastChange) > keepFor ? .remove : .keep
        }
    }

    /// A link ends: the working copy and its record go, unless the copy holds work that never
    /// came back (a save whose upload failed or had not started). Returns true when it was kept.
    @discardableResult
    public static func finish(workingCopy file: URL) -> Bool {
        let entry = entry(of: file)
        switch state(ofEntry: entry).state {
        case .unreturned, .unreadable:
            return true
        case .noRecord, .missing, .returned, .untouched:
            remove(entry: entry)
            return false
        }
    }

    // MARK: Clean-up and the list

    /// Removes, from one editor's folder, the working copies the rule lets go (and records
    /// whose folder is gone, by the same week). Live copies are left alone.
    public static func removeFinished(inBase base: URL, now: Date = Date()) {
        let files = FileManager.default
        for item in (try? files.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if !isDirectory {
                // A record whose folder still exists belongs to it; an entry that is a plain file is from an older build.
                if item.pathExtension == "json", files.fileExists(atPath: item.deletingPathExtension().path) { continue }
                if now.timeIntervalSince(TemporaryLeftovers.lastChange(of: item)) > TemporaryLeftovers.keepEditsFor {
                    try? files.removeItem(at: item)
                }
                continue
            }
            let (state, record) = state(ofEntry: item)
            if let record, isLive(file(of: record, inEntry: item)) { continue }
            if decision(for: state, lastChange: TemporaryLeftovers.lastChange(of: item), now: now) == .remove { remove(entry: item) }
        }
    }

    /// The clean-up at start: every editor's folder, then the folders that are empty.
    public func removeFinished(now: Date = Date()) {
        let files = FileManager.default
        for editor in LinkedEditRecord.Editor.allCases {
            let base = baseDirectory(for: editor)
            guard files.fileExists(atPath: base.path) else { continue }
            Self.removeFinished(inBase: base, now: now)
            if ((try? files.contentsOfDirectory(atPath: base.path)) ?? ["?"]).isEmpty { try? files.removeItem(at: base) }
        }
    }

    /// The working copies with work that never came back, oldest first; of one project, or of all.
    public func unreturned(projectId: String? = nil) -> [UnreturnedEdit] {
        let files = FileManager.default
        var found: [UnreturnedEdit] = []
        for editor in LinkedEditRecord.Editor.allCases {
            let base = baseDirectory(for: editor)
            // By name, so that the paths are the store's own (a listing by URL answers with /private/var for /var).
            for name in (try? files.contentsOfDirectory(atPath: base.path)) ?? [] where !name.hasSuffix(".json") {
                let entry = base.appendingPathComponent(name, isDirectory: true)
                // The cheap part first: most records belong to other projects.
                guard let record = try? Self.record(forEntry: entry),
                      projectId == nil || record.projectId == projectId else { continue }
                let file = Self.file(of: record, inEntry: entry)
                guard !Self.isLive(file) else { continue }
                let now = Self.inspect(entry)
                guard now.state == .unreturned, let content = now.now else { continue }
                let changed = (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
                let inDoubt = record.pendingUpload.map(content.sameContent(as:)) ?? false
                found.append(UnreturnedEdit(record: record, file: file, changedAt: changed ?? record.startedAt,
                                            uploadInDoubt: inDoubt, doubt: inDoubt ? .unchecked : nil))
            }
        }
        return found.sorted { ($0.changedAt, $0.file.path) < ($1.changedAt, $1.file.path) }
    }
}

// MARK: - "Hämta in": an unreturned edit comes back

/// Brings an unreturned edit into the project as its save would have come: a picture as a new
/// version of the image's original asset (`LinkedImageVersions`, one undo step on the canvas),
/// sound as a new take of the clip (`LinkedAudioTakes`, one undo step). The original is never
/// overwritten. When it has succeeded the working copy and its record are removed; when it
/// fails they stay as they were.
@MainActor
public enum UnreturnedEditReturn {
    public enum Failure: LocalizedError, Equatable {
        case targetGone, notWholeImage, notWholeAudio, wrongKind, notChecked

        public var errorDescription: String? {
            switch self {
            case .targetGone: L("error.linkedEdit.targetGone")
            case .notWholeImage: L("error.linkedEdit.notWholeImage")
            case .notWholeAudio: L("error.linkedEdit.notWholeAudio")
            case .wrongKind: L("error.linkedEdit.wrongKind")
            case .notChecked: L("error.linkedEdit.notChecked")
            }
        }
    }

    /// The working copy and its record go, unless the file was saved again while the upload
    /// ran: then the record takes the upload and the copy stays, still unreturned.
    private static func finish(_ edit: UnreturnedEdit, uploaded snapshot: URL) {
        let entry = LinkedEditStore.entry(of: edit.file)
        if let sent = try? FileFingerprint.of(snapshot), let now = try? FileFingerprint.of(edit.file), !now.sameContent(as: sent) {
            LinkedEditStore.markUploaded(workingCopy: edit.file, from: snapshot)
        } else {
            LinkedEditStore.remove(entry: entry)
        }
    }

    /// A picture. The same checks as a save from the linked app (Glimmer: a whole PNG or JPEG).
    ///
    /// An edit whose upload was cut off (`uploadInDoubt`) must have been settled first
    /// (`LinkedEditArrival.settle`): one that could not be checked is refused, and one whose
    /// version the server already has is shown on the canvas without a second upload.
    @discardableResult
    public static func image(_ edit: UnreturnedEdit, api: APIClient, canvas: CanvasModel, workspaceId: String,
                             projectId: String) async throws -> LinkedImageVersions {
        if edit.doubt == .unchecked { throw Failure.notChecked }
        guard edit.record.kind == .image, let nodeId = edit.record.nodeId else { throw Failure.wrongKind }
        guard let node = canvas.nodesByID[nodeId] else { throw Failure.targetGone }
        let copy = try ExternalEditLink.snapshot(edit.file)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        let bytes = try Data(contentsOf: copy)
        let size = LinkedImageFile.pixelSize(of: bytes)
        if edit.record.editor != .photoshop, size == nil { throw Failure.notWholeImage }
        let versions = await LinkedImageVersions.link(node, editedIn: edit.record.editor.rawValue, api: api, canvas: canvas,
                                                      originalSize: edit.record.originalPixelSize, projectId: projectId)
        if case .unfinished(.version(let version)) = edit.doubt {
            if case .nodeGone = await versions.adopt(version) { throw Failure.targetGone }
        } else {
            try await versions.save(copy, workspaceId: workspaceId)
        }
        finish(edit, uploaded: copy)
        return versions
    }

    /// Sound: a new take of `clip` (the clip as the timeline has it now), placed as a save
    /// from Jämmer is. `configure` gets the takes before the upload (the timeline's hooks).
    /// The caller keeps the result: the undo step needs it.
    @discardableResult
    public static func audio(_ edit: UnreturnedEdit, clip: AudioTrack, projectId: String, editing: any AudioTakeEditing,
                             undoManager: UndoManager?, configure: (LinkedAudioTakes) -> Void = { _ in }) async throws -> LinkedAudioTakes {
        guard edit.record.kind == .audio, edit.record.clipId == clip.id else { throw Failure.wrongKind }
        if edit.doubt == .unchecked { throw Failure.notChecked }
        let copy = try ExternalEditLink.snapshot(edit.file)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        guard LinkedAudioFile.isComplete(try Data(contentsOf: copy), file: copy) else { throw Failure.notWholeAudio }
        // The cut-off upload's take is on the server but was never put in place: it goes, and
        // the save is made again whole, so there is one take and it is where it should be.
        if case .unfinished(.take(let half)) = edit.doubt {
            do { try await editing.deleteAudio(half.id, projectId: projectId) }
            catch let APIError.server(status, _, _) where status == 404 {}
        }
        let takes = LinkedAudioTakes(original: clip, projectId: projectId, editing: editing, undoManager: undoManager)
        configure(takes)
        try await takes.save(copy)
        finish(edit, uploaded: copy)
        return takes
    }
}

// MARK: - What the list offers for one edit

public extension UnreturnedEdit {
    enum Action: String, Sendable, Equatable {
        /// "Hämta in": upload it now, as the save would have come.
        case fetch
        /// "Spara som…": a copy somewhere the user chooses.
        case saveAs
        /// "Visa filen": in Finder.
        case reveal
        /// "Kasta": remove the working copy and its record.
        case discard
    }

    /// "Hämta in" may give a second copy of something the server already has (`Doubt.possibly`):
    /// the user is asked first, with the names of what may be it.
    var fetchNeedsConfirmation: Bool {
        if case .possibly = doubt { return true }
        return false
    }

    /// What the row says about an upload that was cut off; nil when there is nothing to say.
    var doubtText: String? {
        switch doubt {
        case nil: nil
        case .unchecked: L("linkedEditCopies.doubt.unchecked")
        case .unfinished(.take): L("linkedEditCopies.doubt.unfinishedTake")
        case .unfinished(.version): L("linkedEditCopies.doubt.unfinishedVersion")
        case .possibly(let names):
            L("linkedEditCopies.doubt.possibly", Localization.list(names.map { L("linkedEditCopies.quoted", $0) }, type: .or))
        }
    }

    /// "Hämta in" needs the picture or clip the edit belongs to, and the right to change the
    /// project (a viewer has none). Without either the work can still be saved somewhere
    /// else: "Spara som…" takes its place.
    static func actions(targetExists: Bool, canEdit: Bool) -> [Action] {
        [targetExists && canEdit ? .fetch : .saveAs, .reveal, .discard]
    }

    /// Whether what the edit belongs to is still in the project: the canvas node of a
    /// picture, the timeline clip of a sound.
    func targetExists(hasNode: (String) -> Bool, hasClip: (String) -> Bool) -> Bool {
        switch record.kind {
        case .image: record.nodeId.map(hasNode) ?? false
        case .audio: record.clipId.map(hasClip) ?? false
        }
    }

    /// "En redigering från Glimmer kom aldrig tillbaka".
    var title: String { L("linkedEditCopies.title", record.editor.displayName) }

    /// What is missing, when it is: "Bilden finns inte kvar på canvasen."
    var missingTargetText: String {
        switch record.kind {
        case .image: L("linkedEditCopies.missing.image")
        case .audio: L("linkedEditCopies.missing.audio")
        }
    }
}

// MARK: - What the notice above the project shows

public extension UnreturnedEdit {
    /// The notice is one line high whatever the number of edits (plus a line for what the
    /// last action did), because the room it takes is taken from the project's content.
    enum NoticeContent: Sendable, Equatable {
        /// No notice.
        case nothing
        /// The one edit, with its actions.
        case row(UnreturnedEdit)
        /// Several: how many, and "Visa alla…" (the list under Arkiv).
        case summary(count: Int)
        /// Nothing is left; only what the last action did.
        case message
    }

    static func noticeContent(_ items: [UnreturnedEdit], message: String?, hidden: Bool) -> NoticeContent {
        if hidden { return .nothing }
        if items.count == 1, let only = items.first { return .row(only) }
        if items.count > 1 { return .summary(count: items.count) }
        return message == nil ? .nothing : .message
    }
}

// MARK: - What a picture's edit is called

public extension CanvasNode {
    /// The name the list of unreturned edits shows for an edit of this picture: its label,
    /// else the name the file had when it was uploaded or generated (without its extension),
    /// else the working copy's name. The working copy is named after the server's file, which
    /// for an upload is an id, so that comes last.
    func linkedEditName(workingCopy file: URL) -> String {
        linkedEditTitle ?? file.deletingPathExtension().lastPathComponent
    }

    /// The picture's own name: its label, else the name the file had when it was uploaded or
    /// generated (without its extension); nil when it has neither.
    var linkedEditTitle: String? {
        for key in ["label", "originalName", "filename"] {
            guard let value = data[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { continue }
            let stem = (value as NSString).deletingPathExtension
            return key == "label" || stem.isEmpty ? value : stem
        }
        return nil
    }

    /// The working copy's name (without extension) when this picture is handed to Glimmer:
    /// what `linkedEditName` calls it (its label, else the name it came with), else its prompt
    /// on one line, else "bild". Never the server's file name, which for an upload is an id
    /// ("35a1c3fc-….png") and was what Glimmer's title bar showed. Made safe for the file
    /// system where the copy is written (`GlimmerEdit.prepareWorkingCopy`).
    var linkedEditFileStem: String {
        if let title = linkedEditTitle { return title }
        let prompt = (prompt ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return prompt.isEmpty ? L("mediaDownload.defaultName.image") : prompt
    }
}

// MARK: - For the agent API (`status.get`, read-only)

public extension UnreturnedEdit {
    /// One edit as `status.get` shows it: which app, what it belongs to and when the file was
    /// last changed. Not the file's path: an agent can neither fetch it in nor throw it away.
    func agentJSON(targetExists: Bool) -> JSONValue {
        .object([
            "app": .string(record.editor.rawValue),
            "kind": .string(record.kind.rawValue),
            "name": .string(record.originalName),
            "nodeId": record.nodeId.map(JSONValue.string) ?? .null,
            "clipId": record.clipId.map(JSONValue.string) ?? .null,
            "changedAt": .string(changedAt.formatted(.iso8601)),
            "targetExists": .bool(targetExists),
        ])
    }

    /// `{"count": 1, "items": […]}`.
    static func agentJSON(_ items: [UnreturnedEdit], targetExists: (UnreturnedEdit) -> Bool) -> JSONValue {
        .object(["count": .number(Double(items.count)), "items": .array(items.map { $0.agentJSON(targetExists: targetExists($0)) })])
    }
}
