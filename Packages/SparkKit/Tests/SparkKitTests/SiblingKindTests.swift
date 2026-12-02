import Foundation
import Testing
@testable import SparkKit

/// A sibling is accepted only when it is of exactly the same sort (the series' shared rules):
/// release with release, debug with debug, guest with guest, read from the bundle id; a guest
/// accepts no status without a bundle id, and nothing falls back on another sort. Every
/// combination of Flimmer's sort and the sibling's, for the discovery, the running app, the copy
/// "Redigera i" and "Starta" open, a debug build's `-jammerAppPath` and the sender of a file.
@Suite struct SiblingKindTests {
    static let ids: [SiblingKind: String] = [
        .release: "com.brattoo.jammer", .debug: "com.brattoo.jammer.debug", .guest: "com.brattoo.jammer.debug.guest",
    ]

    @Test func theSortComesFromTheBundleID() {
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer") == .release)
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer.debug") == .debug)
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer.debug.guest") == .guest)
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer.debugger") == .release)
        #expect(SiblingKind(bundleIdentifier: "com.brattoo.flimmer.guest") == .release, "there is no guest of a release build")
        #expect(SiblingKind.current == .release, "under swift test the main bundle is the test runner")
        for kind in SiblingKind.allCases {
            #expect(Sibling.jammer.bundleIdentifier(for: kind) == Self.ids[kind])
            #expect(SiblingKind(bundleIdentifier: Sibling.glimmer.bundleIdentifier(for: kind)) == kind)
        }
    }

    @Test func eachSortAcceptsExactlyItsOwn() {
        for own in SiblingKind.allCases {
            #expect(Sibling.jammer.acceptedBundleIdentifiers(for: own) == [Self.ids[own]!])
            for other in SiblingKind.allCases {
                #expect(Sibling.jammer.accepts(Self.ids[other], as: own) == (own == other), "\(own) sees \(other)")
            }
            #expect(!Sibling.jammer.accepts(nil, as: own))
            #expect(!Sibling.jammer.accepts("com.brattoo.glimmer" + (own == .release ? "" : ".debug"), as: own), "another app")
        }
    }

    private func status(_ bundleID: String?) -> JSONValue {
        var app: [String: JSONValue] = ["name": "Jammer"]
        if let bundleID { app["bundleID"] = .string(bundleID) }
        return .object(["app": .object(app)])
    }

    @Test func theDiscoveryPairsOnlyTheSameSort() {
        for own in SiblingKind.allCases {
            for other in SiblingKind.allCases {
                let pairing = SiblingDirectory.pairing(status(Self.ids[other]), sibling: .jammer, kind: own)
                #expect(pairing == (own == other ? .sameBuild : .otherBuild(Self.ids[other]!)), "\(own) sees \(other)")
            }
            // Without a bundle id: a release or debug build takes it on its name, a guest never.
            #expect(SiblingDirectory.pairing(status(nil), sibling: .jammer, kind: own) == (own == .guest ? .noBundleID : .nameOnly))
        }
    }

    static func copy(_ kind: SiblingKind?, at path: String, build: String = "1", modified: TimeInterval = 0) -> SiblingAppCopy {
        SiblingAppCopy(url: URL(fileURLWithPath: path, isDirectory: true), build: build,
                       modified: Date(timeIntervalSince1970: modified), bundleID: kind.map { ids[$0]! })
    }

    @Test func theCopyToOpenIsOfTheSameSortOrNone() {
        // One copy of each sort, running and installed (the guest is the newest and has the highest build).
        let running = [Self.copy(.release, at: "/Applications/Jammer.app", build: "3"),
                       Self.copy(.debug, at: "/dd/Debug/Jammer.app", build: "1", modified: 10),
                       Self.copy(.guest, at: "/jn/build/guest/Jammer.app", build: "9", modified: 20)]
        for own in SiblingKind.allCases {
            let found = SiblingAppResolver.resolve(.jammer, kind: own, running: running, installed: running)
            #expect(found == .found(running.first { $0.bundleID == Self.ids[own] }!.url), "\(own)")
            // Only the others run, only the others are installed: none, never another sort.
            let others = running.filter { $0.bundleID != Self.ids[own] }
            #expect(SiblingAppResolver.resolve(.jammer, kind: own, running: others, installed: others) == .missing(own), "\(own)")
            // Running beats installed within the sort; installed is used when none runs.
            let installedOnly = [Self.copy(own, at: "/x/Jammer.app", build: "50")]
            #expect(SiblingAppResolver.resolve(.jammer, kind: own, running: others, installed: installedOnly + others)
                    == .found(URL(fileURLWithPath: "/x/Jammer.app", isDirectory: true)))
        }
        // A copy whose bundle id cannot be read counts for no sort.
        let unreadable = [Self.copy(nil, at: "/y/Jammer.app")]
        for own in SiblingKind.allCases {
            #expect(SiblingAppResolver.resolve(.jammer, kind: own, running: unreadable, installed: unreadable) == .missing(own))
        }
    }

    /// Test round D: the Flimmer guest without `-jammerAppPath` chose Jämmer's
    /// Debug build when no Jämmer ran, and the Debug build when both ran with equal builds.
    @Test func aGuestNeverChoosesTheDebugBuild() {
        let debug = Self.copy(.debug, at: "/jn/build/dd/Debug/Jammer.app", modified: 200)
        let guest = Self.copy(.guest, at: "/jn/build/guest/Jammer.app", modified: 100)
        #expect(SiblingAppResolver.resolve(.jammer, kind: .guest, running: [], installed: [debug]) == .missing(.guest))
        #expect(SiblingAppResolver.resolve(.jammer, kind: .guest, running: [debug, guest], installed: [debug, guest]) == .found(guest.url))
        #expect(SiblingAppResolver.resolve(.jammer, kind: .debug, running: [debug, guest], installed: [debug, guest]) == .found(debug.url))
    }

    @Test func theLaunchArgumentMustPointAtTheSameSort() {
        for own in SiblingKind.allCases {
            for other in SiblingKind.allCases {
                let path = Self.copy(other, at: "/given/Jammer.app")
                let got = SiblingAppResolver.resolve(.jammer, kind: own, debugPath: path, running: [], installed: [])
                #expect(got == (own == other ? .found(path.url) : .refusedPath(path: "/given/Jammer.app", bundleID: Self.ids[other])),
                        "\(own) given \(other)")
            }
            // Something that is no Jämmer at all, and a copy of the sort running beside a wrong argument: refused, no fallback.
            let notJammer = SiblingAppCopy(url: URL(fileURLWithPath: "/given/Glimmer.app"), build: "1", bundleID: "com.brattoo.glimmer.debug.guest")
            let ofSort = [Self.copy(own, at: "/ok/Jammer.app")]
            #expect(SiblingAppResolver.resolve(.jammer, kind: own, debugPath: notJammer, running: ofSort, installed: ofSort)
                    == .refusedPath(path: "/given/Glimmer.app", bundleID: "com.brattoo.glimmer.debug.guest"))
        }
    }

    // MARK: A sandboxed Flimmer: the plist can't be read, the lookup says the sort

    /// A bundle whose Info.plist can't be read, as a guest copy sees every sibling's bundle.
    static func unreadable(_ name: String) -> URL {
        URL(fileURLWithPath: "/nonexistent-siblingid/\(name)/Jammer.app", isDirectory: true)
    }

    @Test func aCopyWhosePlistCannotBeReadIsFoundByTheLookedUpID() {
        for own in SiblingKind.allCases {
            let id = Sibling.jammer.bundleIdentifier(for: own)
            let installed = Self.unreadable("installed-\(own)")
            #expect(SiblingAppCopy.read(installed).bundleID == nil, "the plist really is unreadable")
            // Installed only: LaunchServices returned it for the id, so it is of the sort.
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, running: [], installed: [installed]) == .found(installed), "\(own)")
            // Running only: the id NSRunningApplication says.
            let running = Self.unreadable("running-\(own)")
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, running: [.init(bundleID: id, url: running)], installed: [])
                    == .found(running), "\(own)")
            // Running beats installed, as before.
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, running: [.init(bundleID: id, url: running)], installed: [installed])
                    == .found(running), "\(own)")
        }
    }

    @Test func aRunningCopyOfAnotherSortIsStillFilteredOut() {
        for own in SiblingKind.allCases {
            for other in SiblingKind.allCases where other != own {
                let running = SiblingAppLookup.Running(bundleID: Sibling.jammer.bundleIdentifier(for: other), url: Self.unreadable("other-\(other)"))
                #expect(SiblingAppLookup.resolve(.jammer, kind: own, running: [running], installed: []) == .missing(own), "\(own) sees \(other)")
                // Beside it an installed copy of the sort: that one, never the other sort that runs.
                let installed = Self.unreadable("own-\(own)")
                #expect(SiblingAppLookup.resolve(.jammer, kind: own, running: [running], installed: [installed]) == .found(installed))
            }
            // A running instance that says no id counts for no sort.
            let silent = SiblingAppLookup.Running(bundleID: nil, url: Self.unreadable("silent"))
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, running: [silent], installed: []) == .missing(own))
        }
    }

    /// The build and the date still come from the plist when it can be read, so the chooser's
    /// order holds; an unreadable copy has an empty build, the lowest.
    @Test func theBuildStillComesFromAReadablePlist() throws {
        let folder = TestTemp.folder("siblingid")
        defer { try? FileManager.default.removeItem(at: folder) }
        let readable = folder.appendingPathComponent("Jammer.app", isDirectory: true)
        try FileManager.default.createDirectory(at: readable.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleVersion": "7", "CFBundleIdentifier": Sibling.jammer.bundleIdentifier(for: .guest)]
        try info.write(to: readable.appendingPathComponent("Contents/Info.plist"))
        #expect(SiblingAppLookup.copy(at: readable, bundleID: "x").build == "7")
        #expect(SiblingAppLookup.copy(at: Self.unreadable("empty"), bundleID: "x").build == "")
        let unreadable = Self.unreadable("first")
        #expect(SiblingAppLookup.resolve(.jammer, kind: .guest, running: [], installed: [unreadable, readable]) == .found(readable))
    }

    @Test func anUnreadableLaunchArgumentIsAcceptedWhenTheLookupHasIt() {
        for own in SiblingKind.allCases {
            let id = Sibling.jammer.bundleIdentifier(for: own)
            let given = Self.unreadable("given-\(own)")
            // Among LaunchServices' URLs for the id, also written without the trailing slash.
            let asListed = URL(fileURLWithPath: given.path)
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, debugPath: given, running: [], installed: [asListed]) == .found(given), "\(own)")
            // Among the running copies of the id.
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, debugPath: given, running: [.init(bundleID: id, url: given)], installed: [])
                    == .found(given), "\(own)")
        }
    }

    @Test func anUnreadableLaunchArgumentTheLookupDoesNotHaveIsRefused() {
        for own in SiblingKind.allCases {
            let given = Self.unreadable("given-\(own)")
            let ofSort = Self.unreadable("elsewhere-\(own)")
            let id = Sibling.jammer.bundleIdentifier(for: own)
            // Copies of the sort elsewhere don't make the argument one: refused, no fallback.
            #expect(SiblingAppLookup.resolve(.jammer, kind: own, debugPath: given, running: [.init(bundleID: id, url: ofSort)], installed: [ofSort])
                    == .refusedPath(path: given.path, bundleID: nil), "\(own)")
            // Running there, but as another sort: refused too.
            for other in SiblingKind.allCases where other != own {
                let running = SiblingAppLookup.Running(bundleID: Sibling.jammer.bundleIdentifier(for: other), url: given)
                #expect(SiblingAppLookup.resolve(.jammer, kind: own, debugPath: given, running: [running], installed: [])
                        == .refusedPath(path: given.path, bundleID: nil), "\(own) given \(other)")
            }
        }
    }

    /// The app takes no sibling's id from its Info.plist: SiblingApps asks the lookup with the
    /// running copies' own ids and LaunchServices' URLs, and both "Redigera i" controllers go through it.
    @Test func theAppTakesNoSiblingIDFromThePlist() throws {
        let apps = try LanguageBoundaryTests.appSource("Siblings/SiblingApps.swift")
        let jammer = try LanguageBoundaryTests.appSource("Timeline/JammerEditController.swift")
        let edit = try LanguageBoundaryTests.appSource("ProductionTools/SiblingEditController.swift")
        for (name, text) in [("SiblingApps", apps), ("JammerEditController", jammer), ("SiblingEditController", edit)] {
            #expect(!text.contains("SiblingAppCopy.read"), "\(name)")
            #expect(!text.contains("SiblingAppResolver.resolve"), "\(name) resolves only through SiblingAppLookup")
            #expect(!text.contains("NSDictionary(contentsOf") && !text.contains("Bundle(url") && !text.contains("infoDictionary"), "\(name) reads no plist")
        }
        #expect(apps.contains("SiblingAppLookup.Running(bundleID: app.bundleIdentifier, url: $0)"))
        #expect(apps.contains("SiblingAppLookup.resolve(sibling, kind: kind, debugPath: debugPath, running: running, installed: installed)"))
        #expect(apps.contains("NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)\n"))
        #expect(jammer.contains("let app: LinkedEditorApp = .jammer") && jammer.contains("app.resolution"))
        #expect(edit.contains("SiblingApps.resolution(for: sibling, debugPath:") && edit.contains("return SiblingApps.resolution(for: sibling)"))
    }

    @Test func aFileIsTakenOnlyFromAFamilyAppOfTheSameSort() {
        let glimmer: [SiblingKind: String] = [.release: "com.brattoo.glimmer", .debug: "com.brattoo.glimmer.debug",
                                              .guest: "com.brattoo.glimmer.debug.guest"]
        for own in SiblingKind.allCases {
            for other in SiblingKind.allCases {
                #expect(HandoverSender.accepts(senderBundleID: glimmer[other], own: own) == (own == other), "\(own) from \(other)")
                #expect(HandoverSender.accepts(senderBundleID: Self.ids[other], own: own) == (own == other))
            }
            // Finder, the Dock, another app, or nothing said: the user opened it.
            for sender in ["com.apple.finder", "com.apple.dock", "com.example.app", nil] as [String?] {
                #expect(HandoverSender.accepts(senderBundleID: sender, own: own))
            }
        }
    }
}
