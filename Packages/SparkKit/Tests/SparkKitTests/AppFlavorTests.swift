import Foundation
import Testing
@testable import SparkKit

/// Debug builds are `com.brattoo.flimmer.debug` and pair with the siblings' debug builds;
/// release builds with release builds (the series' shared rules).
@Suite struct AppFlavorTests {
    @Test func theFlavourComesFromTheBundleID() {
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer") == .release)
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.debug") == .debug)
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.debugger") == .release)
        #expect(AppFlavor(bundleIdentifier: nil) == .release)
        // Under `swift test` the main bundle is the test runner, never a debug Flimmer.
        #expect(AppFlavor.current == .release)
    }

    @Test func flimmersOwnIDAndKeychainServiceFollowTheFlavour() {
        #expect(AppIdentity.bundleIdentifier(.release) == "com.brattoo.flimmer")
        #expect(AppIdentity.bundleIdentifier(.debug) == "com.brattoo.flimmer.debug")
        #expect(AppIdentity.keychainService(.release) == "com.brattoo.flimmer")
        #expect(AppIdentity.keychainService(.debug) == "com.brattoo.flimmer.debug")
        #expect(Keychain().service == "com.brattoo.flimmer", "the default in this (release-flavoured) process")
    }

    @Test func siblingsAreLookedForInTheSameFlavour() {
        #expect(Sibling.glimmer.bundleIdentifier(for: .debug) == "com.brattoo.glimmer.debug")
        #expect(Sibling.jammer.bundleIdentifier(for: .debug) == "com.brattoo.jammer.debug")
        #expect(Sibling.glimmer.bundleIdentifier(for: .release) == "com.brattoo.glimmer")
        #expect(Sibling.jammer.bundleIdentifier(for: .release) == "com.brattoo.jammer")
        #expect(Sibling.jammer.bundleIdentifier == "com.brattoo.jammer", "release in this process")
        #expect(GlimmerEdit.bundleIdentifier == Sibling.glimmer.bundleIdentifier)
    }

    private func status(_ name: String, _ bundleID: String?) -> JSONValue {
        var app: [String: JSONValue] = ["name": .string(name), "version": "1.0"]
        if let bundleID { app["bundleID"] = .string(bundleID) }
        return .object(["app": .object(app)])
    }

    @Test func aDebugBuildPairsOnlyWithDebugSiblings() {
        let p = { (s: JSONValue) in SiblingDirectory.pairing(s, sibling: .jammer, kind: .debug) }
        #expect(p(status("Jammer", "com.brattoo.jammer.debug")) == .sameBuild)
        #expect(p(status("Jammer", "com.brattoo.jammer")) == .otherBuild("com.brattoo.jammer"))
        // A guest copy is a sort of its own (the series' shared rules): a debug build no longer pairs with it.
        #expect(p(status("Jammer", "com.brattoo.jammer.debug.guest")) == .otherBuild("com.brattoo.jammer.debug.guest"))
        #expect(SiblingDirectory.pairing(status("Jammer", "com.brattoo.jammer.debug.guest"), sibling: .jammer, kind: .release)
                == .otherBuild("com.brattoo.jammer.debug.guest"))
        #expect(SiblingDirectory.pairing(status("Jammer", "com.brattoo.jammer.guest"), sibling: .jammer, kind: .release)
                == .otherBuild("com.brattoo.jammer.guest"))
        #expect(p(status("Glimmer", "com.brattoo.glimmer.debug")) == .notTheSibling)
    }

    @Test func aReleaseBuildPairsOnlyWithReleaseSiblings() {
        let p = { (s: JSONValue) in SiblingDirectory.pairing(s, sibling: .glimmer, kind: .release) }
        #expect(p(status("Glimmer", "com.brattoo.glimmer")) == .sameBuild)
        #expect(p(status("Glimmer", "com.brattoo.glimmer.debug")) == .otherBuild("com.brattoo.glimmer.debug"))
        #expect(p(status("Jammer", "com.brattoo.jammer")) == .notTheSibling)
        #expect(p(.object([:])) == .notTheSibling)
    }

    @Test func aSiblingWithoutBundleIDIsAcceptedOnItsNameExceptByAGuest() {
        for kind in [SiblingKind.release, .debug] {
            #expect(SiblingDirectory.pairing(status("Jammer", nil), sibling: .jammer, kind: kind) == .nameOnly)
            #expect(SiblingDirectory.pairing(status("Jammer", ""), sibling: .jammer, kind: kind) == .nameOnly)
        }
        #expect(SiblingDirectory.pairing(status("Jammer", nil), sibling: .jammer, kind: .guest) == .noBundleID)
        #expect(SiblingDirectory.pairing(status("Jammer", ""), sibling: .jammer, kind: .guest) == .noBundleID)
    }

    @Test func discoverySkipsTheOtherSortsOnRealPorts() async throws {
        // A release, a debug and a guest Jämmer, and one without a bundle id, on four ports:
        // each sort of Flimmer takes its own, and a guest never the one that does not say.
        let unsaid = try await FakeSibling.start(appName: "Jammer", bundleID: nil)
        let release = try await FakeSibling.start(appName: "Jammer", bundleID: "com.brattoo.jammer")
        let debug = try await FakeSibling.start(appName: "Jammer", bundleID: "com.brattoo.jammer.debug")
        let guest = try await FakeSibling.start(appName: "Jammer", bundleID: "com.brattoo.jammer.debug.guest")
        defer { unsaid.stop(); release.stop(); debug.stop(); guest.stop() }
        let ordered = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer",
                              ports: [release.port, debug.port, guest.port])
        #expect(await SiblingDirectory.forTests(kind: .debug).discover(ordered) == debug.port)
        #expect(await SiblingDirectory.forTests(kind: .release).discover(ordered) == release.port)
        #expect(await SiblingDirectory.forTests(kind: .guest).discover(ordered) == guest.port)
        let onlyOthers = Sibling(slug: "jammer", appName: "Jammer", displayName: "Jämmer", bundleIdentifier: "com.brattoo.jammer",
                                 ports: [unsaid.port, release.port, debug.port])
        #expect(await SiblingDirectory.forTests(kind: .guest).discover(onlyOthers) == nil, "a guest falls back on no other sort")
        #expect(await SiblingDirectory.forTests(kind: .guest).quickCheck(onlyOthers, timeout: 1) == nil)
    }

    /// The first sign-in card asked everyone "Have you used Flimmer (Spark) before?" on a
    /// release's first launch; nobody outside the house used Spark, so the card is gone (block
    /// fixes-a, I2). Nothing of it is left: no notice, no flag in the defaults, no text in either
    /// catalog. There was never a data migration from Spark's bundle id to remove or keep: the
    /// sandbox gives com.brattoo.flimmer a container of its own, which the app cannot see past.
    @Test @concurrent nonisolated func theSparkNoticeIsGone() async throws {
        let session = try AppSource.read("App/Sources/Session/AppSession.swift")
        let login = try AppSource.read("App/Sources/Session/LoginView.swift")
        for text in [session, login] {
            #expect(!text.contains("IdentityNotice") && !text.contains("identityNotice"))
        }
        #expect(!FileManager.default.fileExists(atPath: AppSource.repo.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Support/IdentityNotice.swift").path))
        for catalog in ["App/Resources/Localizable.xcstrings", "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings"] {
            let text = try AppSource.read(catalog)
            #expect(!text.contains("identityNotice") && !text.contains("(Spark)"), "\(catalog)")
        }
    }
}
