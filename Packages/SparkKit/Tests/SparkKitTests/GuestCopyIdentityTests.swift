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
        // Not a guest, but still a copy of Flimmer under an id of its own: its own Keychain
        // service, never the release build's (until 2026-12-02 it was given the release build's).
        #expect(AppIdentity.ownBundleIdentifier(main: "com.brattoo.flimmer.guest") == "com.brattoo.flimmer.guest")
    }

    /// The Keychain split: the release build keeps the service its users' items are under.
    @Test func theReleaseBuildKeepsTodaysKeychainService() {
        #expect(AppIdentity.keychainService(main: "com.brattoo.flimmer") == "com.brattoo.flimmer")
        #expect(AppIdentity.ownBundleIdentifier(main: "com.brattoo.flimmer") == "com.brattoo.flimmer")
        #expect(AppIdentity.keychainService(.release) == "com.brattoo.flimmer")
        #expect(Keychain(service: AppIdentity.keychainService(main: "com.brattoo.flimmer")).service == "com.brattoo.flimmer")
    }

    /// Every other copy of Flimmer (any id that starts with the release id) gets ITS OWN
    /// Keychain service: the Debug build, its guest copy, the test passes' own guests (the
    /// site's, the dark pass's and the ones before them), the release rehearsal's copy, and ids
    /// that are none of those. No two share one, and none is the release build's or the Debug
    /// build's (but the Debug build's own).
    static let otherCopies = [
        "com.brattoo.flimmer.debug", Self.guest, "com.brattoo.flimmer.rehearsal", "com.brattoo.flimmer.guest",
        "com.brattoo.flimmer.site.debug.guest", "com.brattoo.flimmer.dark.debug.guest", "com.brattoo.flimmer.hr.debug.guest",
        "com.brattoo.flimmer.fl.debug.guest", "com.brattoo.flimmer.debug.guest.more", "com.brattoo.flimmer.debugguest",
        "com.brattoo.flimmer-rehearsal", "com.brattoo.flimmer.UITests.xctrunner",
    ]

    @Test func everyOtherCopyOfFlimmerHasItsOwnKeychainService() {
        var services = Set<String>()
        for id in Self.otherCopies {
            let service = AppIdentity.keychainService(main: id)
            #expect(service == id, "\(id) gets \(service)")
            #expect(service != "com.brattoo.flimmer", "\(id) must never get the release build's items")
            if id != "com.brattoo.flimmer.debug" { #expect(service != "com.brattoo.flimmer.debug", "\(id) must never get the Debug build's items") }
            #expect(AppIdentity.isFlimmerCopy(bundleIdentifier: id))
            services.insert(service)
        }
        #expect(services.count == Self.otherCopies.count)
        #expect(!services.contains("com.brattoo.flimmer"))
    }

    /// A guest (of any test pass) or a rehearsal copy never resolves to the release service, and
    /// the store it opens by default is under its own service. The flavour alone would have given
    /// a pass's guest the Debug build's id and the rehearsal copy the release build's.
    @Test func aGuestOrRehearsalCopyNeverResolvesToTheReleaseService() {
        for id in Self.otherCopies where id != "com.brattoo.flimmer.debug" {
            #expect(AppIdentity.keychainService(main: id) != AppIdentity.keychainService(main: "com.brattoo.flimmer"))
            #expect(AppIdentity.keychainService(main: id) != AppIdentity.keychainService(main: "com.brattoo.flimmer.debug"))
            #expect(Keychain(service: AppIdentity.keychainService(main: id), memoryOnly: true).service == id)
        }
        #expect(AppIdentity.bundleIdentifier(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.rehearsal")) == "com.brattoo.flimmer")
        #expect(AppIdentity.bundleIdentifier(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.site.debug.guest")) == "com.brattoo.flimmer.debug")
        // What is not Flimmer is not a copy of it.
        for id in ["com.brattoo.glimmer", "com.brattoo.glimmer.debug.guest", "com.apple.dt.xctest.tool", "com.brattoo.flimme", ""] {
            #expect(!AppIdentity.isFlimmerCopy(bundleIdentifier: id), "\(id)")
        }
        #expect(!AppIdentity.isFlimmerCopy(bundleIdentifier: nil))
    }

    /// The split changes the Keychain service only: the flavour (settings, updates, which
    /// siblings a copy pairs with) and the sort of build are read as before.
    @Test func theSplitLeavesFlavourAndSortAlone() {
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.rehearsal") == .release)
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer.rehearsal") == .release)
        #expect(AppFlavor(bundleIdentifier: "com.brattoo.flimmer.site.debug.guest") == .debug)
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer.site.debug.guest") == .guest)
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        #expect(UpdatePolicy.decide(publicKey: key, arguments: [], environment: [:], bundleIdentifier: "com.brattoo.flimmer.site.debug.guest")
                == .disabled(.debugBuild))
        #expect(UpdatePolicy.decide(publicKey: key, arguments: [], environment: [:], bundleIdentifier: "com.brattoo.flimmer.rehearsal") == .enabled)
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
