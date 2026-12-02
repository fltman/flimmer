import Foundation
import Testing

/// The tests' temporary folders (`TestTemp`): where they are, and that they are removed.
@Suite struct TestTempTests {
    private final class Box: @unchecked Sendable { var url: URL? }
    private struct Failure: Error {}

    @Test func theRootIsThisRunsOwnFolder() {
        let root = TestTemp.root
        #expect(root.lastPathComponent.hasPrefix("flimmer-test-"))
        #expect(FileManager.default.fileExists(atPath: root.path))
        if let given = ProcessInfo.processInfo.environment["FLIMMER_TEST_ROOT"], !given.isEmpty {
            #expect(root.path == URL(fileURLWithPath: given).path, "the folder Tools/check.sh made for the run")
        }
    }

    @Test func aFolderMadeUnderTheTraitIsRemovedWhenTheTestEnds() async throws {
        let box = Box()
        try await TemporaryFolders().provideScope(for: try #require(Test.current), testCase: nil) {
            let folder = TestTemp.folder("trait")
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("nested/file"))
            box.url = folder
            #expect(folder.deletingLastPathComponent().path == TestTemp.root.path)
        }
        let folder = try #require(box.url)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func itIsRemovedWhenTheTestFailsToo() async throws {
        let box = Box()
        await #expect(throws: Failure.self) {
            try await TemporaryFolders().provideScope(for: try #require(Test.current), testCase: nil) {
                let folder = TestTemp.folder("trait-failing")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                box.url = folder
                throw Failure()
            }
        }
        let folder = try #require(box.url)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func foldersOfTestsRunningAtTheSameTimeAreKeptApart() async throws {
        // Twenty "tests" at once, each under the trait: each sees its own folders only, and
        // ending one does not remove another's.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    let box = Box()
                    try await TemporaryFolders().provideScope(for: try #require(Test.current), testCase: nil) {
                        let folder = TestTemp.folder("parallel-\(index)")
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        box.url = folder
                        try await Task.sleep(for: .milliseconds(Int.random(in: 1...20)))
                        #expect(FileManager.default.fileExists(atPath: folder.path), "still there while its own test runs")
                    }
                    #expect(!FileManager.default.fileExists(atPath: try #require(box.url).path))
                }
            }
            try await group.waitForAll()
        }
    }

    /// `FLIMMER_TEST_LEAK=1` makes this test leave a folder behind on purpose, to show that
    /// `Tools/check.sh` fails the run for it (Tools/lib/temp-guard.zsh).
    @Test func theRunLeavesNothingBehind() throws {
        guard ProcessInfo.processInfo.environment["FLIMMER_TEST_LEAK"] == "1" else { return }
        try FileManager.default.createDirectory(at: TestTemp.root.appendingPathComponent("flimmer-leak-on-purpose-\(UUID().uuidString)"), withIntermediateDirectories: true)
    }
}
