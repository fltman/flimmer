#if DEBUG
import Foundation

/// `-debugSaveName <name>` and `-debugOpenName <name>`: a Debug build (and the guest copy made of
/// one) saves and opens files in its own container instead of showing a save or open panel, so a
/// test pass can export and import without clicking in a panel (docs/DEVELOPMENT.md, "Spara och
/// öppna utan panel"). ONLY in Debug: the whole file is inside `#if DEBUG`, and
/// Tools/lib/release-guard.zsh refuses a Release build that has the flags' names in it.
///
/// The flag takes a NAME, never a path. The file is `<container>/Data/tmp/debug-save/<name>`:
/// the sandbox container's own temporary folder (`NSHomeDirectory()` is `…/Data` in the
/// sandbox), which needs no entitlement. Refused: an empty name, a name with `/`, `:`, a NUL or
/// another control character, a name that begins with `.` (`.`, `..`, hidden files), a name
/// longer than 255 bytes, a process that is not in a sandbox container, the folder or the file
/// being a symbolic link, and anything that after resolving its links is not directly in the folder.
public enum DebugFileNames {
    /// The launch arguments' names (`-debugSaveName Paket.flimmerproject`).
    public static let saveArgument = "debugSaveName"
    public static let openArgument = "debugOpenName"
    /// The folder in the container's `Data/tmp`.
    public static let folderName = "debug-save"

    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case empty
        case tooLong
        case notAName(String)
        case notInContainer(String)
        case symbolicLink(String)
        case outsideFolder(String)
        case missing(String)
        case notAFile(String)

        /// English, for the log (a Debug-only switch has no text in the app's catalogs).
        public var description: String {
            switch self {
            case .empty: "the name is empty"
            case .tooLong: "the name is longer than 255 bytes"
            case .notAName(let n): "\"\(n)\" is not a file name (no /, :, control characters or a leading dot): give a name, never a path"
            case .notInContainer(let h): "this process is not in a sandbox container (home \(h)): nothing is saved or opened"
            case .symbolicLink(let p): "\(p) is a symbolic link: refused"
            case .outsideFolder(let p): "\(p) is not directly in the debug-save folder once its links are resolved: refused"
            case .missing(let p): "\(p) does not exist"
            case .notAFile(let p): "\(p) is not a plain file"
            }
        }
    }

    /// The flag's value from the launch arguments (`-debugSaveName X`), nil when it is not given.
    public static func argument(_ key: String, arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let i = arguments.firstIndex(of: "-\(key)"), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    /// The name as given, when it is one file name and nothing else.
    public static func validate(_ name: String) throws(Refusal) -> String {
        guard !name.isEmpty else { throw .empty }
        guard name.utf8.count <= 255 else { throw .tooLong }
        let banned = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(CharacterSet(charactersIn: "\u{0}"))
        guard !name.hasPrefix("."), name.unicodeScalars.allSatisfy({ !banned.contains($0) }),
              name.trimmingCharacters(in: .whitespaces) == name else { throw .notAName(name) }
        return name
    }

    /// `<container>/Data/tmp/debug-save`, made when it is not there. `home` is the process's
    /// home, which in the sandbox is the container's `Data` folder.
    public static func folder(home: String = NSHomeDirectory(), create: Bool = true) throws(Refusal) -> URL {
        let homeURL = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        let parts = homeURL.pathComponents
        // Path components of the sandbox's container, never a text the user sees.
        guard parts.count >= 4, parts.last == "Data", parts[parts.count - 3] == "Containers",  // i18n:ok: a folder's name
              parts[parts.count - 4] == "Library" else { throw .notInContainer(home) }          // i18n:ok: a folder's name
        let folder = homeURL.appendingPathComponent("tmp", isDirectory: true).appendingPathComponent(folderName, isDirectory: true)
        for step in [folder.deletingLastPathComponent(), folder] where isSymbolicLink(step) { throw .symbolicLink(step.path) }
        if create { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        // Made by someone else as a link between the check and the creation: still refused.
        if isSymbolicLink(folder) { throw .symbolicLink(folder.path) }
        return folder
    }

    /// Where a save with `-debugSaveName <name>` writes (an existing plain file is replaced, as
    /// a save panel's Replace would).
    public static func saveURL(_ name: String, home: String = NSHomeDirectory()) throws(Refusal) -> URL {
        let file = try place(name, home: home)
        if FileManager.default.fileExists(atPath: file.path), !isPlainFile(file) { throw .notAFile(file.path) }
        return file
    }

    /// A folder `debug-save/<name>` for a save that asks for a folder (several files at once), made when it is not there.
    public static func saveFolderURL(_ name: String, home: String = NSHomeDirectory()) throws(Refusal) -> URL {
        let folder = try place(name, home: home)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        var isDirectory: ObjCBool = false
        guard !isSymbolicLink(folder), FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw .notAFile(folder.path) }
        return folder
    }

    /// The file `-debugOpenName <name>` opens: it must be there, a plain file.
    public static func openURL(_ name: String, home: String = NSHomeDirectory()) throws(Refusal) -> URL {
        let file = try place(name, home: home, create: false)
        guard FileManager.default.fileExists(atPath: file.path) else { throw .missing(file.path) }
        guard isPlainFile(file) else { throw .notAFile(file.path) }
        return file
    }

    /// `debug-save/<name>`, checked: the name, no link, and directly in the folder after resolving.
    static func place(_ name: String, home: String, create: Bool = true) throws(Refusal) -> URL {
        let valid = try validate(name)
        let folder = try folder(home: home, create: create)
        let file = folder.appendingPathComponent(valid, isDirectory: false)
        if isSymbolicLink(file) { throw .symbolicLink(file.path) }
        let resolvedFolder = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedParent = file.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path
        guard resolvedParent == resolvedFolder, file.lastPathComponent == valid else { throw .outsideFolder(file.path) }
        return file
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    static func isPlainFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }
}
#endif
