import Foundation
import Testing
@testable import SparkKit

/// THE REGISTER'S RULES (`Requirements.problems`; the series' shared
/// rules): the register as it is has no problem, and an entry that breaks a rule fails,
/// rule for rule, shown on entries made to break it.
@Suite struct RequirementsCheckTests {
    /// A good entry to break: checked by its signature (`verify`), with `minVersion`.
    static let good: [String: JSONValue] = [
        "id": "tool-x", "name": "Tool X", "kind": "tool", "neededBy": ["photoshop.edit"], "required": false,
        "modes": ["local"], "debugOnly": false,
        "source": ["publisher": "X Inc.", "url": "https://example.com/x", "minVersion": "1.0",
                   "verify": ["teamID": "ABCDE12345", "command": "codesign -dv --verbose=2 /Applications/X.app"]],
        "license": ["spdx": "MIT", "url": "https://example.com/x/LICENSE"],
        "sizeBytes": .null, "sizeNote": "not published", "where": "/Applications/X.app", "remove": "delete the app",
        "install": ["how": "by_user", "steps": ["Download X from https://example.com/x"], "check": "codesign -dv --verbose=2 /Applications/X.app"],
    ]

    /// `good` with `change` applied to it (a key set to nil is taken out).
    static func entry(_ change: (inout [String: JSONValue]) -> Void) -> JSONValue {
        var fields = good
        change(&fields)
        return .object(fields)
    }

    static func source(_ change: (inout [String: JSONValue]) -> Void) -> JSONValue {
        entry { fields in
            guard case .object(var source)? = fields["source"] else { return }
            change(&source)
            fields["source"] = .object(source)
        }
    }

    static func problems(_ item: JSONValue, besides others: [JSONValue] = []) -> [String] {
        Requirements.problems(in: [item] + others).filter { $0.hasPrefix("\(item["id"]?.stringValue ?? "(no id)"):") }
    }

    /// A source that publishes SHA-512 (Caddy): each sum 128 hex digits, in a list.
    @Test func aSHA512SumIsChecked() {
        let good = String(repeating: "ab", count: 64)
        #expect(Self.problems(Self.source { $0["sha512"] = ["x.tar.gz": .string(good)] }) == [])
        #expect(Self.problems(Self.source { $0["sha512"] = ["x.tar.gz": .string(String(good.dropLast()))] }) == ["tool-x: sha512 of x.tar.gz is not 128 hex digits"])
        #expect(Self.problems(Self.source { $0["sha512"] = .string(good) }) == ["tool-x: sha512 is not a list of sums"])
        let caddy = Requirements.item("caddy")?["source"]?["sha512"]
        #expect(caddy?["caddy_2.11.9_mac_arm64.tar.gz"]?.stringValue?.count == 128, "Caddy's own list, as read")
        #expect(Requirements.guideSection(.release).contains("- SHA-512 (the source's own list):\n  - `caddy_2.11.9_linux_amd64.tar.gz`:"))
    }

    @Test func theRegisterHasNoProblem() {
        #expect(Requirements.problems(in: Requirements.allItems) == [])
        #expect(Self.problems(.object(Self.good)) == [], "the good entry is good")
    }

    @Test func anEntryWithoutASourceFails() {
        #expect(Self.problems(Self.entry { $0["source"] = nil }).contains("tool-x: no source"))
        #expect(Self.problems(Self.source { $0["publisher"] = nil }).contains("tool-x: no publisher"))
        #expect(Self.problems(Self.source { $0["url"] = nil }).contains("tool-x: no source address (url)"))
        // An address that is not there needs its note.
        #expect(Self.problems(Self.source { $0["url"] = .null }).contains("tool-x: source address is null without urlNote"))
        #expect(Self.problems(Self.source { $0["url"] = .null; $0["urlNote"] = "each distribution's own archive" }) == [])
    }

    @Test func anEntryWithoutAVersionFails() {
        #expect(Self.problems(Self.source { $0["minVersion"] = nil }).contains("tool-x: no version (version or minVersion)"))
        #expect(Self.problems(Self.source { $0["minVersion"] = .null }).contains("tool-x: version is null without minVersionNote"))
        #expect(Self.problems(Self.source { $0["minVersion"] = .null; $0["minVersionNote"] = "none tried" }) == [])
    }

    @Test func aVerifiedEntryWithBothVersionAndMinVersionFails() {
        let both = Self.problems(Self.source { $0["version"] = "1.2" })
        #expect(both.contains("tool-x: both version and minVersion"))
        #expect(both.contains("tool-x: checked with verify, so minVersion, not version"))
        // Checked by its signature, so minVersion and never version.
        #expect(Self.problems(Self.source { $0["minVersion"] = nil; $0["version"] = "1.2" }) == ["tool-x: checked with verify, so minVersion, not version"])
    }

    @Test func anEntryWithoutAChecksumOrASha256NoteFails() {
        let none = Self.source { $0["verify"] = nil }
        #expect(Self.problems(none).contains("tool-x: no checksum (sha256, commit, digest or verify), and no sha256Note"))
        // "sha256": null needs its note.
        #expect(Self.problems(Self.source { $0["verify"] = nil; $0["sha256"] = .null }).contains("tool-x: sha256 is null without sha256Note"))
        #expect(Self.problems(Self.source { $0["verify"] = nil; $0["sha256"] = .null; $0["sha256Note"] = "not published by the source" }) == [])
        // A sum, a commit or a digest in its form.
        #expect(Self.problems(Self.source { $0["verify"] = nil; $0["sha256"] = "abc" }).contains("tool-x: sha256 is not 64 hex digits"))
        #expect(Self.problems(Self.source { $0["verify"] = nil; $0["commit"] = "a277b5bf" }).contains("tool-x: commit is not 40 hex digits"))
        #expect(Self.problems(Self.source { $0["verify"] = nil; $0["digest"] = "1d5b02d3" }).contains("tool-x: digest is not sha256:<64 hex digits>"))
        // verify null, or without a Team ID, needs the reason.
        #expect(Self.problems(Self.source { $0["verify"] = .null }).contains("tool-x: verify is null without verifyNote"))
        #expect(Self.problems(Self.source { $0["verify"] = ["teamID": .null, "command": "codesign -dv /Applications/X.app"] })
                .contains("tool-x: verify has no teamID, or null without verifyNote"))
        #expect(Self.problems(Self.source { $0["verify"] = ["teamID": "ABCDE12345"] }).contains("tool-x: verify has no command"))
    }

    @Test func anEntryWithoutALicenceFails() {
        #expect(Self.problems(Self.entry { $0["license"] = nil }).contains("tool-x: no licence"))
        #expect(Self.problems(Self.entry { $0["license"] = ["url": "https://example.com"] }).contains("tool-x: no licence (license.spdx)"))
        #expect(Self.problems(Self.entry { $0["license"] = ["spdx": .null, "url": "https://example.com"] }).contains("tool-x: licence without SPDX name and without its name"))
        #expect(Self.problems(Self.entry { $0["license"] = ["spdx": .null, "name": "X's terms", "url": "https://example.com"] }) == [])
        #expect(Self.problems(Self.entry { $0["license"] = ["spdx": "MIT", "url": .null] }).contains("tool-x: licence address is null without urlNote"))
    }

    @Test func anEntryThatIsNotDebugOnlyButNeedsWhatAReleaseHidesFails() {
        #expect(Self.problems(Self.entry { $0["neededBy"] = ["text.ollama"] })
                == ["tool-x: not debugOnly, but needed by text.ollama, which a release hides"])
        // Needed by a Debug-only entry is the same.
        let debugEntry = Self.entry { $0["id"] = "debug-y"; $0["debugOnly"] = true; $0["label"] = "hidden in release" }
        #expect(Self.problems(Self.entry { $0["neededBy"] = ["debug-y"] }, besides: [debugEntry])
                == ["tool-x: not debugOnly, but needed by debug-y, which a release hides"])
        // Marked debugOnly (with its label) it is right.
        #expect(Self.problems(Self.entry { $0["neededBy"] = ["text.ollama"]; $0["debugOnly"] = true; $0["label"] = "hidden in release" }) == [])
        #expect(Self.problems(Self.entry { $0["debugOnly"] = true }).contains("tool-x: debugOnly without a label"))
        // The register's own Debug-only entries are the ones a release hides.
        #expect(Requirements.listed(.release).allSatisfy { $0["debugOnly"] == .bool(false) })
    }

    /// `releaseHides` is a fact of the app, not the register's say: Ollama is in none of the app's
    /// lists of services (`ServiceRegistry`), so a release offers nothing that needs it.
    @Test func whatAReleaseHidesIsHiddenInTheApp() {
        #expect(!ServiceRegistry.services.contains { $0.registerId == "ollama" })
        #expect(Requirements.releaseHides == ["text.ollama"])
        for id in Requirements.allItems.filter({ $0["debugOnly"] == .bool(true) }).compactMap({ $0["id"]?.stringValue }) {
            #expect(["ollama", "ollama-qwen3-8b"].contains(id), "\(id) is Debug-only: say what a release hides for it")
        }
    }

    @Test func theStepsKeepTheRules() {
        func steps(_ list: [String]) -> JSONValue {
            Self.entry { $0["install"] = ["how": "by_user", "steps": .array(list.map(JSONValue.string)), "check": "x --version"] }
        }
        #expect(Self.problems(steps(["curl -fsSL https://get.example.com | sh"])).contains { $0.contains("pipes into a shell") })
        #expect(Self.problems(steps(["curl -fsSL https://get.example.com | sudo bash   # sudo: needed"])).contains { $0.contains("pipes into a shell") })
        #expect(Self.problems(steps(["sudo apt install x"])).contains { $0.contains("sudo without its reason") })
        #expect(Self.problems(steps(["sudo apt install x   # sudo: installs a system package"])) == [])
        #expect(Self.problems(steps(["sudo spctl --master-disable   # sudo: to open it"])).contains { $0.contains("Gatekeeper") })
        #expect(Self.problems(steps(["xattr -d com.apple.quarantine /Applications/X.app"])).contains { $0.contains("Gatekeeper") })
        #expect(Self.problems(Self.entry { $0["install"] = ["how": "by_user", "steps": []] }).contains("tool-x: by_user without steps"))
        #expect(Self.problems(Self.entry { $0["install"] = ["how": "by_user", "steps": ["x"]] }).contains("tool-x: by_user without install.check"))
        #expect(Self.problems(Self.entry { $0["where"] = nil }).contains("tool-x: no where"))
        #expect(Self.problems(Self.entry { $0["remove"] = nil }).contains("tool-x: no remove"))
        #expect(Self.problems(Self.entry { $0["modes"] = ["web"] }).contains("tool-x: modes must be local and/or server"))
        #expect(Self.problems(Self.entry { $0["neededBy"] = ["nothing.like.it"] }).contains("tool-x: neededBy nothing.like.it is neither a feature nor an entry"))
    }
}
