import Foundation
import Testing

/// Temporary files and folders for tests: nothing a test run makes is left in the user's
/// temporary directory.
///
///     let folder = TestTemp.folder("local")            // <root>/local-<uuid>, not yet created
///     let file = TestTemp.root.appendingPathComponent("x-\(UUID().uuidString).png")
///
/// **The root.** `Tools/check.sh` makes one folder per run (`flimmer-test-<pid>-…` in the
/// temporary directory), passes it as `FLIMMER_TEST_ROOT`, fails the check if anything is
/// left in it when `swift test` has finished, and removes it. Run without that (`swift test`
/// by hand), the process makes its own root of the same name and removes it at exit.
///
/// **After each test.** A test removes what it makes, with `defer`, or by running under the
/// `.temporaryFolders` trait: every folder from `TestTemp.folder` made during a test with
/// that trait is removed when the test ends, passed or failed. Swift Testing runs suites in
/// parallel in one process, so nothing here is shared between tests: each folder has its own
/// unique name, the trait keeps its list in a task-local value (one per running test), and
/// the root is created once, by a `static let`.
///
/// No test names the temporary directory itself (`FileManager.default.temporaryDirectory`,
/// `NSTemporaryDirectory()`): `Tools/check.sh` checks that.
enum TestTemp {
    /// The folder every test in this process makes its temporary files in.
    static let root: URL = {
        let files = FileManager.default
        if let given = ProcessInfo.processInfo.environment["FLIMMER_TEST_ROOT"], !given.isEmpty, files.fileExists(atPath: given) {
            return URL(fileURLWithPath: given, isDirectory: true)
        }
        let system = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)   // the one place that names it
        let own = system.appendingPathComponent("flimmer-test-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? files.createDirectory(at: own, withIntermediateDirectories: true)
        ownRootPath = strdup(own.path)
        atexit { if let path = ownRootPath { try? FileManager.default.removeItem(atPath: String(cString: path)) } }
        return own
    }()

    /// A folder path of its own, `<root>/<name>-<uuid>`. Not created: the code under test
    /// usually does that. Under `.temporaryFolders` it is removed when the test ends.
    static func folder(_ name: String) -> URL {
        let url = root.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        TemporaryFolders.current?.add(url)
        return url
    }
}

/// The root this process made for itself, for `atexit` (a C function cannot capture).
nonisolated(unsafe) private var ownRootPath: UnsafeMutablePointer<CChar>?

/// Removes, when a test ends, the folders it got from `TestTemp.folder`. On a suite it applies
/// to every test in it.
struct TemporaryFolders: SuiteTrait, TestTrait, TestScoping {
    final class List: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func add(_ url: URL) { lock.withLock { urls.append(url) } }
        func removeAll() { for url in lock.withLock({ urls }).reversed() { try? FileManager.default.removeItem(at: url) } }
    }
    @TaskLocal static var current: List?

    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        let list = List()
        defer { list.removeAll() }
        try await Self.$current.withValue(list) { try await function() }
    }
}

extension Trait where Self == TemporaryFolders {
    /// Folders from `TestTemp.folder` are removed when the test ends.
    static var temporaryFolders: Self { Self() }
}
