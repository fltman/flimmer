import Foundation
import os

private let linkLog = Logger(subsystem: "com.brattoo.flimmer", category: "linked-edits")

// MARK: - Photoshop link (§18), done locally instead of through the server

/// Raw "the file may have changed" events, before any debouncing: a `DispatchSource` on the
/// file and its folder (`DispatchFileEvents`), or a scripted stream in tests.
public protocol FileEventSource: AnyObject, Sendable {
    /// Starts reporting; `handler` may be called on any queue, any number of times per save.
    func start(_ handler: @escaping @Sendable () -> Void) throws
    func stop()
    /// Called after things settle, so a source can re-attach to a file that was replaced.
    func refresh()
}

public extension FileEventSource {
    func refresh() {}
}

/// Watches one file and its folder with `DispatchSource`, so both in-place writes (Glimmer's
/// Save Back) and atomic saves (a temp file renamed over the original, as Photoshop and most
/// editors do) are seen. The file source is re-armed after the file is replaced.
public final class DispatchFileEvents: FileEventSource, @unchecked Sendable {
    public let file: URL
    private let queue = DispatchQueue(label: "com.brattoo.flimmer.file-events")
    // All mutable state below is only touched on `queue`.
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var handler: (@Sendable () -> Void)?

    public init(file: URL) { self.file = file }

    deinit { stopSync() }

    public func start(_ handler: @escaping @Sendable () -> Void) throws {
        let dir = file.deletingLastPathComponent()
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: dir.path]) }
        queue.sync {
            guard self.handler == nil else { close(fd); return }
            self.handler = handler
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .link], queue: queue)
            source.setEventHandler { [weak self] in self?.handler?() }
            source.setCancelHandler { close(fd) }
            source.resume()
            directorySource = source
            armFileSource()
        }
    }

    public func stop() { queue.sync { stopSync() } }

    public func refresh() {
        queue.async { [weak self] in
            guard let self, self.handler != nil, self.fileSource == nil else { return }
            self.armFileSource()
        }
    }

    private func stopSync() {
        handler = nil
        directorySource?.cancel(); directorySource = nil
        fileSource?.cancel(); fileSource = nil
    }

    /// (Re)opens the file itself so in-place writes are seen too.
    private func armFileSource() {
        fileSource?.cancel()
        fileSource = nil
        let fd = open(file.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .rename, .delete], queue: queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self else { return }
            if let flags = source?.data, flags.contains(.delete) || flags.contains(.rename) {
                // Replaced by an atomic save: the descriptor now points at the old inode.
                self.fileSource?.cancel()
                self.fileSource = nil
            }
            self.handler?()
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        fileSource = source
    }
}

/// Watches one file for saves. Raw events (`DispatchFileEvents` by default) are debounced,
/// and `onChange` fires only when the file's size or modification date actually changed
/// and it is non-empty (an editor that truncates before writing never triggers on the gap).
public final class FileChangeWatcher: @unchecked Sendable {
    public let file: URL
    private let debounce: DispatchTimeInterval
    private let events: FileEventSource
    private let onChange: @Sendable (URL) -> Void
    private let queue = DispatchQueue(label: "com.brattoo.flimmer.file-watcher")
    // All mutable state below is only touched on `queue`.
    private var pending: DispatchWorkItem?
    private var baseline: Signature?
    private var running = false

    struct Signature: Equatable { let size: Int; let modified: Date }

    public init(file: URL, debounce: DispatchTimeInterval = .milliseconds(700), events: FileEventSource? = nil,
                onChange: @escaping @Sendable (URL) -> Void) {
        self.file = file
        self.debounce = debounce
        self.events = events ?? DispatchFileEvents(file: file)
        self.onChange = onChange
    }

    deinit { events.stop() }

    /// Starts watching; the current file state is the baseline (no event for it).
    public func start() throws {
        let begin = queue.sync { () -> Bool in
            guard !running else { return false }
            running = true
            baseline = signature()
            return true
        }
        guard begin else { return }
        do {
            try events.start { [weak self] in
                guard let self else { return }
                self.queue.async { self.changed() }
            }
        } catch {
            queue.sync { running = false }
            throw error
        }
    }

    public func stop() {
        queue.sync {
            running = false
            pending?.cancel(); pending = nil
        }
        events.stop()
    }

    public var isRunning: Bool { queue.sync { running } }

    private func changed() {
        guard running else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        pending = work
        queue.asyncAfter(deadline: .now() + debounce, execute: work)
    }

    private func settle() {
        guard running else { return }
        events.refresh()
        guard let now = signature(), now.size > 0, now != baseline else { return }
        baseline = now
        onChange(file)
    }

    private func signature() -> Signature? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (attrs[.size] as? NSNumber)?.intValue, let modified = attrs[.modificationDate] as? Date else { return nil }
        return Signature(size: size, modified: modified)
    }
}

/// A canvas image or timeline clip being edited in an external app (Photoshop, Glimmer,
/// Jämmer). Each save is copied
/// aside, checked (`SaveChecks`), uploaded with `upload`, and the new server URL is handed to
/// `onEvent(.updated)`. Saves that arrive while an upload is running are coalesced into one
/// more upload. After `stop()` or `unlink()` no new upload starts and nothing more is reported.
///
/// **An upload that has started runs to its end, whatever happens to the link.** The project
/// closing, "Sluta redigera" and the clip or picture going away all end the link, but the
/// file already on its way lands on the server all the same, so its end is recorded here and
/// not by the link's owner: the record of the working copy says what came back
/// (`LinkedEditStore.markUploaded`) whether or not anyone is still watching. Until then the
/// copy counts as live (never listed as unreturned), and `unlink()` waits for the upload
/// before it decides whether the copy holds work that never came back. Otherwise a save that
/// did arrive would be listed as one that never did, and fetching it in would duplicate it.
public actor ExternalEditLink {
    /// Posted (on the main queue) when an upload ended after its link had: the object is the
    /// working copy's record, as it was when the upload started. Lists of unreturned edits
    /// and the timeline of that project read again.
    public static let uploadEndedAfterLink = Notification.Name("com.brattoo.flimmer.linkedEdit.uploadEndedAfterLink")

    public enum Event: Sendable, Equatable {
        case uploading
        case updated(url: String)
        case failed(String)
        /// A save that was not uploaded: not a whole image or audio file yet (a partial
        /// write) or unchanged.
        case skipped(SkipReason)
    }

    public enum SkipReason: String, Sendable, Equatable {
        case notAnImage, notCompleteAudio, unchanged
    }

    /// What a save must pass before it is uploaded.
    public struct SaveChecks: Sendable, Equatable {
        /// The file decodes as a whole PNG or JPEG (`LinkedImageFile.isCompleteImage`).
        public var decodableImage: Bool
        /// Bytes identical to the last upload (or the working copy as written) are skipped.
        public var skipUnchanged: Bool
        /// The file is a whole WAV, AIFF or FLAC that decodes (`LinkedAudioFile.isComplete`).
        public var completeAudio: Bool
        public init(decodableImage: Bool, skipUnchanged: Bool, completeAudio: Bool = false) {
            self.decodableImage = decodableImage
            self.skipUnchanged = skipUnchanged
            self.completeAudio = completeAudio
        }
        /// Photoshop: every changed file goes up as it is.
        public static let none = SaveChecks(decodableImage: false, skipUnchanged: false)
        /// Glimmer (the series' shared rules): only whole images, and only real changes.
        public static let wholeImage = SaveChecks(decodableImage: true, skipUnchanged: true)
        /// Jämmer (the series' shared rules): only whole audio files, and only real changes.
        public static let wholeAudio = SaveChecks(decodableImage: false, skipUnchanged: true, completeAudio: true)
    }

    public nonisolated let nodeId: String
    public nonisolated let file: URL
    private let upload: @Sendable (URL) async throws -> String
    private let onEvent: @Sendable (Event) async -> Void
    private let checks: SaveChecks
    private let makeEvents: (@Sendable (URL) -> FileEventSource)?
    private var watcher: FileChangeWatcher?
    private var uploading = false
    private var uploadWaiters: [CheckedContinuation<Void, Never>] = []
    private var again = false
    private var lastBytes: Data?
    public private(set) var uploads = 0
    public var isWatching: Bool { watcher != nil }

    /// `events` makes the raw file-event source (default: `DispatchFileEvents`); tests pass a
    /// scripted one.
    public init(nodeId: String, file: URL, checks: SaveChecks = .none,
                events: (@Sendable (URL) -> FileEventSource)? = nil,
                upload: @escaping @Sendable (URL) async throws -> String,
                onEvent: @escaping @Sendable (Event) async -> Void) {
        self.nodeId = nodeId
        self.file = file
        self.checks = checks
        self.makeEvents = events
        self.upload = upload
        self.onEvent = onEvent
    }

    public func start(debounce: DispatchTimeInterval = .milliseconds(700)) throws {
        guard watcher == nil else { return }
        if checks.skipUnchanged { lastBytes = try? Data(contentsOf: file) }
        let w = FileChangeWatcher(file: file, debounce: debounce, events: makeEvents?(file)) { [weak self] _ in
            guard let self else { return }
            Task { await self.fileSaved() }
        }
        try w.start()
        watcher = w
        LinkedEditStore.setLive(file, true)
        record = try? LinkedEditStore.record(forEntry: LinkedEditStore.entry(of: file))
    }

    /// Stops watching. An upload that is running goes on, and the copy stays live until it ends.
    public func stop() {
        watcher?.stop()
        watcher = nil
        if !uploading { LinkedEditStore.setLive(file, false) }
    }

    /// Stops watching and deletes the local working copy (its folder and its record), unless
    /// the copy holds work that never came back (a save whose upload failed, or that came
    /// just before this): then both stay, for the list of unreturned edits
    /// (`LinkedEditStore.finish`). Returns true when the copy was kept.
    ///
    /// An upload that is running is waited for first: only its end says whether the save in
    /// the copy came back.
    @discardableResult
    public func unlink() async -> Bool {
        stop()
        let waited = uploading
        if uploading { await withCheckedContinuation { uploadWaiters.append($0) } }
        let kept = LinkedEditStore.finish(workingCopy: file)
        if waited, let record { await Self.announce(record) }
        return kept
    }

    /// The record as it was when the link started (for the announcement after a late upload).
    private var record: LinkedEditRecord?

    @MainActor
    private static func announce(_ record: LinkedEditRecord) {
        NotificationCenter.default.post(name: uploadEndedAfterLink, object: nil, userInfo: ["record": record])
    }

    func fileSaved() async {
        guard watcher != nil else { return }
        if uploading { again = true; return }
        uploading = true
        defer {
            uploading = false
            if watcher == nil { LinkedEditStore.setLive(file, false) }
            let waiters = uploadWaiters
            uploadWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        repeat {
            again = false
            await uploadOnce()
        } while again && watcher != nil
    }

    private func uploadOnce() async {
        let copy: URL
        do { copy = try Self.snapshot(file) } catch {
            await onEvent(.failed(error.localizedDescription))
            return
        }
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        var bytes: Data?
        if checks.decodableImage || checks.skipUnchanged || checks.completeAudio {
            bytes = try? Data(contentsOf: copy)
            if checks.decodableImage, !(bytes.map(LinkedImageFile.isCompleteImage) ?? false) {
                await onEvent(.skipped(.notAnImage))
                return
            }
            if checks.completeAudio, !(bytes.map { LinkedAudioFile.isComplete($0, file: copy) } ?? false) {
                await onEvent(.skipped(.notCompleteAudio))
                return
            }
            if checks.skipUnchanged, let bytes, bytes == lastBytes {
                await onEvent(.skipped(.unchanged))
                return
            }
        }
        await onEvent(.uploading)
        // On disk before it is sent: a quit or a crash from here on leaves "this content may
        // be on the server" behind (`LinkedEditArrival` asks the server before it is listed).
        LinkedEditStore.markUploadStarted(workingCopy: file, from: copy)
        do {
            let url = try await upload(copy)
            uploads += 1
            // What came back, on disk, whether or not the link is still there: the upload
            // landed, so the copy is not "unreturned" (after a quit, a crash or a closed project).
            LinkedEditStore.markUploaded(workingCopy: file, from: copy)
            if let bytes { lastBytes = bytes }
            guard watcher != nil else {    // unlinked while uploading: nobody to tell
                linkLog.notice("an upload ended after its link had: recorded as come back")
                return
            }
            await onEvent(.updated(url: url))
        } catch {
            if watcher == nil { linkLog.notice("an upload failed after its link had ended: the copy is kept") }
            guard watcher != nil else { return }
            await onEvent(.failed(error.localizedDescription))
        }
    }

    /// Copies the saved file out of the watched folder so the upload reads a stable file.
    static func snapshot(_ file: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SparkExternalEditUploads/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let copy = dir.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    /// Image extensions the server's upload accepts, so the edited file can go back as-is.
    public static let editableExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]

    /// Downloads `url` to `<LinkedEditStore>/SparkPhotoshop/<nodeId>/<name>`, keeping an uploadable
    /// extension (from the URL, else the response MIME type, else `.png`).
    public static func prepareWorkingCopy(nodeId: String, from url: URL, baseDirectory: URL? = nil,
                                          session: URLSession = SecretSession.media) async throws -> URL {
        let (data, mimeType) = try await download(url, session: session)
        var ext = url.pathExtension.lowercased()
        if !editableExtensions.contains(ext) {
            ext = switch mimeType {
            case "image/jpeg": "jpg"
            case "image/webp": "webp"
            case "image/gif": "gif"
            default: "png"
            }
        }
        let base = baseDirectory ?? LinkedEditStore.standard.baseDirectory(for: .photoshop)
        let file = try workingCopyLocation(nodeId: nodeId, source: url, fileExtension: ext, base: base)
        try writeWorkingCopy(data, to: file)
        return file
    }

    /// The bytes behind a node's image (a file URL or the server's media URL) and their MIME type.
    static func download(_ url: URL, session: URLSession) async throws -> (Data, String?) {
        if url.isFileURL { return (try Data(contentsOf: url), nil) }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(from: url) } catch { throw APIError.transport(error.localizedDescription) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw APIError.server(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }
        return (data, response.mimeType)
    }

    /// `<base>/<safe node id>/<source name>.<ext>`, in a folder of its own; `name` instead of
    /// the source's name when given (a clip's own name, not its upload id).
    ///
    /// A folder left by an earlier link to the same node or clip is USED AGAIN, with the copy
    /// in it left where it is: the other app may still have that very file open (its bookmark
    /// and its file watcher point at it), so it is never deleted and created anew; what is
    /// written into it goes through `writeWorkingCopy`, which keeps the file when its content
    /// is already right and otherwise writes in place. Only other files in the folder (a copy
    /// under another name or in another format) are removed. A folder that holds work that
    /// never came back to Flimmer (`LinkedEditStore.state`) is left untouched, and the new
    /// copy gets a folder beside it (`<id>-2`, `<id>-3`…).
    ///
    /// A given `name` is also made unique among the other copies in `base` (the editor's
    /// hand-off folder): a second picture called "Isbit" while the first is still handed over
    /// becomes "Isbit 2", so the other app's windows tell them apart (`uniqueName`).
    static func workingCopyLocation(nodeId: String, source url: URL, fileExtension ext: String, base: URL,
                                    name preferred: String? = nil) throws -> URL {
        let safeId = String(nodeId.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.prefix(80))
        let first = safeId.isEmpty ? L("mediaDownload.defaultName.image") : safeId
        var dir = base.appendingPathComponent(first, isDirectory: true)
        var n = 1
        while FileManager.default.fileExists(atPath: dir.path) || FileManager.default.fileExists(atPath: LinkedEditStore.recordURL(forEntry: dir).path) {
            let state = LinkedEditStore.state(ofEntry: dir).state
            if state != .unreturned, state != .unreadable { break }
            n += 1
            dir = base.appendingPathComponent("\(first)-\(n)", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var name = ((preferred ?? url.deletingPathExtension().lastPathComponent) as NSString).replacingOccurrences(of: "/", with: "-")
        if name.isEmpty || name == "/" || name.hasPrefix(".") { name = L("mediaDownload.defaultName.image") }
        if preferred != nil { name = uniqueName(name, fileExtension: ext, entry: dir, base: base) }
        let file = dir.appendingPathComponent("\(name).\(ext)")
        for other in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where other.lastPathComponent != file.lastPathComponent {
            try? FileManager.default.removeItem(at: other)
        }
        return file
    }

    /// `name`, or "`name` 2", "`name` 3"…: the first that no other copy in `base` has (another
    /// entry's file of the same name and extension, letter case aside). A copy that `entry`
    /// already holds under one of those names, and that no other copy has, is kept as it is:
    /// the same node handed over again keeps its file (the other app's bookmark points at it),
    /// also when the copy that made it "2" has gone since.
    static func uniqueName(_ name: String, fileExtension ext: String, entry: URL, base: URL) -> String {
        let files = FileManager.default
        func contents(_ folder: URL) -> [String] { (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] }
        var taken = Set<String>()
        for other in contents(base) where other != entry.lastPathComponent {
            let folder = base.appendingPathComponent(other, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            taken.formUnion(contents(folder).map { $0.lowercased() })
        }
        let own = Set(contents(entry).map { $0.lowercased() })
        let forms = (1...(taken.count + 1)).map { $0 == 1 ? name : "\(name) \($0)" }
        func file(_ form: String) -> String { "\(form).\(ext)".lowercased() }
        return forms.first { own.contains(file($0)) && !taken.contains(file($0)) }
            ?? forms.first { !taken.contains(file($0)) }
            ?? name
    }

    /// What `writeWorkingCopy` did with the file.
    public enum WorkingCopyWrite: Sendable, Equatable {
        /// There was no file: it was created.
        case created
        /// The file already held exactly these bytes (same size, same hash): not touched at
        /// all. Same inode, same dates.
        case unchanged
        /// The content differed: written INTO the existing file (opened for writing and
        /// truncated; same inode), never deleted and created, never replaced by a rename.
        case rewrittenInPlace
    }

    /// Writes a working copy WITHOUT REPLACING THE FILE. The other app (Glimmer, Jämmer,
    /// Photoshop) holds a bookmark to the file and watches it; a file that is deleted and
    /// written again at the same path is another file to them (Jämmer opened a second and a
    /// third document when the same clip was handed over again). So: an existing copy with
    /// the same content is left alone, and one whose content must change is written in place,
    /// under file coordination, as the series' shared rules says of the sibling's own saves.
    @discardableResult
    public static func writeWorkingCopy(_ bytes: Data, to file: URL) throws -> WorkingCopyWrite {
        guard FileManager.default.fileExists(atPath: file.path) else {
            try bytes.write(to: file)
            return .created
        }
        if let now = try? FileFingerprint.of(file), now.size == bytes.count, now.sha256 == FileFingerprint.sha256(of: bytes) {
            return .unchanged
        }
        var coordination: NSError?
        var failure: (any Error)?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: [], error: &coordination) { target in
            do {
                let handle = try FileHandle(forWritingTo: target)
                defer { try? handle.close() }
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: bytes)
                try handle.synchronize()
            } catch { failure = error }
        }
        if let error = failure ?? coordination { throw error }
        return .rewrittenInPlace
    }
}
