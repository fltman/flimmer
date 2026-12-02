import Darwin
import Foundation
import Synchronization
import Testing

/// The repository's files for the tests that read them (the app has no unit-test target, so its
/// rules are read from its source here), read once per
/// process. Some 50 tests read all of App/Sources and SparkKit's
/// Sources, each for itself and all at the start of the run, on the USB disk; that kept the
/// pool's queue long. Now the two trees' `.swift` files are read once, by the first test that
/// asks for any of them (the others wait for that one read), and any other file once, by
/// whichever test asks first. Safe from any thread.
///
/// Never on the main thread: a read there is an issue of the test that made it (as
/// SourceReadsOffMainTests says in the source). A test that must stay on the main actor for
/// the rest of its work reads with `load`, which runs off it.
enum SourceCorpus {
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()  // Tests/SparkKitTests → SparkKit
        .deletingLastPathComponent().deletingLastPathComponent()                               // Packages → the repository

    /// The folders whose `.swift` files are read whole, at once.
    static let trees = ["App/Sources", "Packages/SparkKit/Sources"]

    /// Path (from the repository's root) → text, of every `.swift` file in `trees`.
    private static let tree: [String: String] = {
        var texts: [String: String] = [:]
        for folder in trees {
            for path in list(folder, ext: "swift") {
                if let data = FileManager.default.contents(atPath: repo.appendingPathComponent(path).path) {
                    texts[path] = String(decoding: data, as: UTF8.self)
                }
            }
        }
        return texts
    }()

    private static let others = Mutex<[String: String]>([:])
    private static let listings = Mutex<[String: [String]]>([:])

    /// The text of the file at `relative` (from the repository's root).
    static func text(_ relative: String) throws -> String {
        offMain("text(\(relative))")
        if inTrees(relative), relative.hasSuffix(".swift") {
            if let text = tree[relative] { return text }
        }
        if let text = others.withLock({ $0[relative] }) { return text }
        let text = try String(contentsOf: repo.appendingPathComponent(relative), encoding: .utf8)
        others.withLock { $0[relative] = text }
        return text
    }

    /// The same, read off the main actor, for a test that stays on it for the rest of its work.
    @concurrent static func load(_ relative: String) async throws -> String { try text(relative) }

    /// The files with the extension `ext` under `folder`, from the repository's root, sorted.
    static func files(under folder: String, ext: String = "swift") -> [String] {
        offMain("files(under: \(folder))")
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        if ext == "swift", inTrees(folder) { return tree.keys.filter { $0.hasPrefix(prefix) }.sorted() }
        let key = ext + ":" + folder
        if let listed = listings.withLock({ $0[key] }) { return listed }
        let listed = list(folder, ext: ext)
        listings.withLock { $0[key] = listed }
        return listed
    }

    /// `files(under:ext:)` as file URLs, for a test that names a file by its URL.
    static func urls(under folder: String, ext: String = "swift") -> [URL] {
        files(under: folder, ext: ext).map { repo.appendingPathComponent($0) }
    }

    /// The text of a file of the repository named by its URL.
    static func text(at url: URL) throws -> String {
        let base = repo.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base) else {
            offMain("text(at: \(path))")
            return try String(contentsOf: url, encoding: .utf8)
        }
        return try text(String(path.dropFirst(base.count)))
    }

    /// The `.swift` files under `folder` with their text.
    static func sources(under folder: String) throws -> [(path: String, text: String)] {
        try files(under: folder).map { ($0, try text($0)) }
    }

    private static func inTrees(_ path: String) -> Bool {
        trees.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    private static func list(_ folder: String, ext: String) -> [String] {
        let root = repo.appendingPathComponent(folder)
        let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects.compactMap { $0 as? URL } ?? []
        let base = repo.standardizedFileURL.path
        return found.filter { $0.pathExtension == ext }
            .map { String($0.standardizedFileURL.path.dropFirst(base.count + 1)) }
            .sorted()
    }

    /// The tests already told: one issue per test, not one per file it reads.
    private static let told = Mutex<Set<String>>([])

    private static func offMain(_ what: String) {
        guard pthread_main_np() != 0 else { return }
        let test = Test.current.map { "\($0.id)" } ?? "-"
        guard told.withLock({ $0.insert(test).inserted }) else { return }
        Issue.record("SourceCorpus.\(what) on the main thread: read the source off the main actor (`@Test @concurrent nonisolated … async`, or `SourceCorpus.load`)")
    }
}
