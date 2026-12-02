import Foundation
import Testing
@testable import SparkKit

/// Flimmer's own guest copy (the series' shared rules, "Gästkopior för prov"): the Debug build under the
/// id `com.brattoo.flimmer.debug.guest`, made by `scripts/guest-copy.sh` for a visiting test.
/// It is a debug build by flavour (it pairs with the siblings' debug builds and their guests,
/// never with a release build) and has everything of its own that is named after the bundle id.
@Suite struct GuestCopyIdentityTests {
    static let guest = "com.brattoo.flimmer.debug.guest"

    @Test func aGuestCopyIsADebugBuild() {
        #expect(AppFlavor(bundleIdentifier: Self.guest) == .debug)
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.glimmer.debug.guest") == .debug)
        #expect(AppIdentity.guestBundleIdentifier == Self.guest)
        #expect(AppIdentity.isGuest(bundleIdentifier: Self.guest))
        #expect(!AppIdentity.isGuest(bundleIdentifier: "com.brattoo.flimmer.debug"))
        #expect(!AppIdentity.isGuest(bundleIdentifier: nil))
        #expect(Sibling.guestSuffix == AppFlavor.guestSuffix)
    }

    /// There is no guest of a release build: such an id is not a debug build, and nothing of
    /// Flimmer's own.
    @Test func guestAloneIsNotADebugBuild() {
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.guest") == .release)
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.debug.guest.more") == .release)
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.debugguest") == .release)
        #expect(!AppIdentity.isGuest(bundleIdentifier: "com.brattoo.flimmer.guest"))
        #expect(AppIdentity.ownBundleIdentifier(main: "com.brattoo.flimmer.guest") == "com.brattoo.flimmer")
    }

    @Test func theGuestsKeychainServiceIsItsOwnNotTheDebugBuilds() {
        let guest = AppIdentity.keychainService(main: Self.guest)
        let debug = AppIdentity.keychainService(main: "com.brattoo.flimmer.debug")
        let release = AppIdentity.keychainService(main: "com.brattoo.flimmer")
        #expect(guest == Self.guest)
        #expect(debug == "com.brattoo.flimmer.debug")
        #expect(release == "com.brattoo.flimmer")
        #expect(Set([guest, debug, release]).count == 3)
        // What made the fault possible: the id put together from the flavour is the Debug build's.
        #expect(AppIdentity.bundleIdentifier(AppFlavor(bundleIdentifier: Self.guest)) == "com.brattoo.flimmer.debug")
        #expect(AppIdentity.ownBundleIdentifier(main: Self.guest) == Self.guest)
        #expect(Keychain(service: AppIdentity.keychainService(main: Self.guest)).service == Self.guest)
    }

    /// Anything that is not Flimmer (the test runner, a host program) gets the flavour's id.
    @Test func aForeignMainBundleGetsTheFlavoursID() {
        #expect(AppIdentity.ownBundleIdentifier(main: "com.apple.dt.xctest.tool") == "com.brattoo.flimmer")
        #expect(AppIdentity.ownBundleIdentifier(main: nil) == "com.brattoo.flimmer")
        #expect(AppIdentity.ownBundleIdentifier(main: "com.example.host.debug") == "com.brattoo.flimmer.debug")
        #expect(AppIdentity.ownBundleIdentifier(main: "com.example", flavor: .debug) == "com.brattoo.flimmer.debug")
        #expect(AppIdentity.keychainService() == "com.brattoo.flimmer", "this (release-flavoured) test process")
    }

    private func status(_ name: String, _ bundleID: String) -> JSONValue {
        .object(["app": .object(["name": .string(name), "version": "1.0", "bundleID": .string(bundleID)])])
    }

    /// The guest pairs only with the siblings' guests (the series' shared rules): never their
    /// debug builds and never a
    /// release build. Its flavour for settings and updates is still debug.
    @Test func theGuestPairsOnlyWithTheSiblingsGuests() {
        #expect(AppFlavor(bundleIdentifier: Self.guest) == .debug)
        let kind = SiblingKind(bundleIdentifier: Self.guest)
        #expect(kind == .guest)
        for sibling in [Sibling.glimmer, .jammer] {
            let debug = sibling.releaseBundleIdentifier + ".debug"
            #expect(sibling.acceptedBundleIdentifiers(for: kind) == [debug + ".guest"])
            #expect(SiblingDirectory.pairing(status(sibling.appName, debug + ".guest"), sibling: sibling, kind: kind) == .sameBuild)
            #expect(SiblingDirectory.pairing(status(sibling.appName, debug), sibling: sibling, kind: kind) == .otherBuild(debug))
            #expect(SiblingDirectory.pairing(status(sibling.appName, sibling.releaseBundleIdentifier), sibling: sibling, kind: kind)
                    == .otherBuild(sibling.releaseBundleIdentifier))
        }
        // Each sort accepts its own only (also Flimmer's own, seen from a sibling's side of the rule).
        #expect(Sibling.flimmer.acceptedBundleIdentifiers(for: SiblingKind.release) == ["com.brattoo.flimmer"])
        #expect(Sibling.flimmer.acceptedBundleIdentifiers(for: SiblingKind.debug) == ["com.brattoo.flimmer.debug"])
        #expect(Sibling.flimmer.acceptedBundleIdentifiers(for: SiblingKind.guest) == [Self.guest])
    }

    /// `status.get` says which process answers and on which port, beside the bundle id.
    @Test func theStatusSaysBundleIDPidAndPort() throws {
        let app = AgentStatus.app(name: "Flimmer", version: "0.1.0", build: "1", bundleID: Self.guest, pid: 76053, port: 9201)
        #expect(app == ["name": "Flimmer", "version": "0.1.0", "build": "1", "bundleID": .string(Self.guest), "pid": 76053, "port": 9201])
        // Integers, as JSON: 76053, not 76053.0.
        let text = String(decoding: try JSONEncoder().encode(JSONValue.object(app)), as: UTF8.self)
        #expect(text.contains("\"pid\":76053") && text.contains("\"port\":9201"), "\(text)")
        // Before the agent server has a port: null, not a made-up number.
        #expect(AgentStatus.app(name: "Flimmer", version: "", build: "", bundleID: "x", pid: 1, port: nil)["port"] == .null)
        let statusGet = try #require(AgentOperations.named("status.get"))
        let example = try JSONDecoder().decode(JSONValue.self, from: Data(AgentGuide.compact(statusGet.example.response).utf8))
        #expect(example["app"]?["pid"] != nil && example["app"]?["port"] != nil && example["app"]?["bundleID"] != nil)
    }

    /// The app builds its status with it, and nothing in the app or the package puts the
    /// Keychain service together from the flavour (read from the sources).
    @Test func theAppUsesThem() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let controller = try String(contentsOf: root.appendingPathComponent("App/Sources/Agent/AgentController.swift"), encoding: .utf8)
        #expect(controller.contains("AgentStatus.app(") && controller.contains("pid: Int(ProcessInfo.processInfo.processIdentifier)"))
        let keychain = try String(contentsOf: root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Support/Keychain.swift"), encoding: .utf8)
        #expect(keychain.contains("service: String = AppIdentity.keychainService()"))
        let cache = try String(contentsOf: root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Support/OfflineCache.swift"), encoding: .utf8)
        #expect(cache.contains("Bundle.main.bundleIdentifier"), "the offline cache is named after the real id")
    }
}
