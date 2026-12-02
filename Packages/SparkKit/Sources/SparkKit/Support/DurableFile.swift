import Foundation

/// Files that must be on the disk itself before something leaves the Mac: the canvas journal
/// and the script journal. F_FULLFSYNC reaches the disk
/// itself (plain fsync stops at the drive's cache); fsync is the fallback where it is not
/// supported. Every caller runs these off the main thread or knows the file is small.
enum DurableFile {
    /// Writes all of `data` to `fd`. False when the system refused part of it.
    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let start = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, start + offset, raw.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    /// The file's data on the disk itself.
    static func fullSync(_ fd: Int32) -> Bool {
        fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0
    }

    /// A folder's entries (a rename, a new file) on disk too.
    static func syncFolder(_ folder: URL) {
        let dir = open(folder.path, O_RDONLY)
        if dir >= 0 { _ = fsync(dir); close(dir) }
    }

    /// Writes `data` atomically: a temporary file in the same folder, written whole and synced,
    /// then renamed over the old one (`rename(2)` replaces it in one step), then the folder synced.
    /// A crash at any moment leaves the old file or the new one, never half of either.
    /// `beforeRename` is the moment between the two (a test interrupts the write there).
    static func writeAtomically(_ data: Data, to url: URL, beforeRename: () throws -> Void = {}) throws {
        let files = FileManager.default
        let folder = url.deletingLastPathComponent()
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        var renamed = false
        defer { if !renamed { try? files.removeItem(at: temporary) } }   // the temporary file only
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let ok = writeAll(fd, data) && fullSync(fd)
        close(fd)
        guard ok else { throw CocoaError(.fileWriteUnknown) }
        try beforeRename()
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        renamed = true
        syncFolder(folder)
    }
}
