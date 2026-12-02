import Foundation
import Testing
@testable import SparkKit

/// Which copy of a sibling to open (the series' shared rules), with made-up app lists.
@Suite struct SiblingAppChooserTests {
    private func copy(_ path: String, _ build: String, modified: TimeInterval? = nil) -> SiblingAppCopy {
        SiblingAppCopy(url: URL(fileURLWithPath: path, isDirectory: true), build: build,
                       modified: modified.map { Date(timeIntervalSince1970: $0) })
    }

    @Test func aRunningCopyWinsOverAnyInstalledOne() {
        let running = copy("/Users/a/Build/Glimmer.app", "3")
        let chosen = SiblingAppChooser.choose(running: [running], installed: [copy("/Applications/Glimmer.app", "9"), running])
        #expect(chosen == running)
    }

    @Test func otherwiseTheHighestBuild() {
        let ci = copy("/Applications/Glimmer.app", "12")
        let fresh = copy("/Users/a/DerivedData/Build/Products/Debug/Glimmer.app", "40")
        #expect(SiblingAppChooser.choose(running: [], installed: [ci, fresh]) == fresh, "not the stale one LaunchServices lists first")
        #expect(SiblingAppChooser.choose(running: [], installed: [fresh, ci]) == fresh)
    }

    @Test func onATieTheOneInApplications() {
        let apps = copy("/Applications/Glimmer.app", "40", modified: 1)
        let build = copy("/Users/a/DerivedData/Build/Products/Debug/Glimmer.app", "40", modified: 2)
        #expect(SiblingAppChooser.choose(running: [], installed: [build, apps]) == apps)
        // ~/Applications and nested folders are not /Applications.
        let home = copy("/Users/a/Applications/Glimmer.app", "40")
        let nested = copy("/Applications/Old/Glimmer.app", "40")
        #expect(!home.isInApplications && !nested.isInApplications && apps.isInApplications)
    }

    @Test func thenTheNewestThenLaunchServicesOrder() {
        let older = copy("/tmp/a/Glimmer.app", "40", modified: 100)
        let newer = copy("/tmp/b/Glimmer.app", "40", modified: 200)
        #expect(SiblingAppChooser.choose(running: [], installed: [older, newer]) == newer)
        let x = copy("/tmp/x/Glimmer.app", "40"), y = copy("/tmp/y/Glimmer.app", "40")
        #expect(SiblingAppChooser.choose(running: [], installed: [x, y]) == x)
        #expect(SiblingAppChooser.choose(running: [], installed: [y, x]) == y)
    }

    @Test func severalRunningCopiesGoByTheSameRules() {
        let a = copy("/tmp/a/Jammer.app", "5"), b = copy("/tmp/b/Jammer.app", "7")
        #expect(SiblingAppChooser.choose(running: [a, b], installed: []) == b)
    }

    @Test func nothingInstalledIsNil() {
        #expect(SiblingAppChooser.choose(running: [], installed: []) == nil)
    }

    @Test func buildsCompareAsNumbers() {
        #expect(SiblingAppChooser.compareBuilds("10", "9") == .orderedDescending)
        #expect(SiblingAppChooser.compareBuilds("1.10", "1.9") == .orderedDescending)
        #expect(SiblingAppChooser.compareBuilds("2", "2.0") == .orderedSame)
        #expect(SiblingAppChooser.compareBuilds("2.0.1", "2") == .orderedDescending)
        #expect(SiblingAppChooser.compareBuilds("", "1") == .orderedAscending)
        #expect(SiblingAppChooser.choose(running: [], installed: [copy("/tmp/u/G.app", ""), copy("/tmp/v/G.app", "1")])?.build == "1")
    }

    @Test func readsTheBuildFromTheBundleOnDisk() throws {
        let dir = TestTemp.root.appendingPathComponent("chooser-\(UUID().uuidString)/Glimmer.app", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = dir.appendingPathComponent("Contents/Info.plist")
        try (["CFBundleVersion": "41"] as NSDictionary).write(to: plist)
        #expect(SiblingAppCopy.read(dir).build == "41")
        // Rebuilt in place: read again, not from a cache.
        try (["CFBundleVersion": "42"] as NSDictionary).write(to: plist)
        #expect(SiblingAppCopy.read(dir).build == "42")
        #expect(SiblingAppCopy.read(dir).modified != nil)
        #expect(SiblingAppCopy.read(dir.deletingLastPathComponent().appendingPathComponent("Missing.app")).build == "")
    }
}
