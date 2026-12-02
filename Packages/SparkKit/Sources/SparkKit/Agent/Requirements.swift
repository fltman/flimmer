import AppKit
import Foundation

/// WHAT FLIMMER MAY NEED INSTALLED (the series' shared rules).
///
/// The register is DATA in one place: `Resources/requirements.json`. Every entry is in the
/// family's shape (`id`, `name`, `kind`, `neededBy`, `required`, `source`, `license`,
/// `sizeBytes`, `install`) with the fields Flimmer adds (`where`, `remove`, `install.check`,
/// `modes`, `debugOnly`). `GET /api/v1/requirements` and the guide's section "What Flimmer may
/// need installed" are made from it, and nothing else lists what may need installing.
///
/// Local mode needs nothing installed (`localMode`): everything it runs comes with the app.
public enum Requirements {
    /// Which kind of build is asking: a release lists only what a release can use.
    public enum Build: String, Sendable, CaseIterable {
        case release, debug

        /// This build's kind.
        public static var current: Build {
            #if DEBUG
            .debug
            #else
            .release
            #endif
        }
    }

    /// The whole register as it is in `requirements.json`.
    public static let register: JSONValue = {
        guard let url = Localization.bundle.url(forResource: "requirements", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            // The file is in the package's resources; a build without it is broken, and the
            // tests say so (`RequirementsTests`).
            return .object(["items": .array([])])
        }
        return value
    }()

    /// Every entry, Debug-only ones included.
    public static var allItems: [JSONValue] {
        if case .array(let items)? = register["items"] { return items }
        return []
    }

    /// What local mode needs installed: nothing (`needsNothingInstalled`), and what comes with the app.
    public static var localMode: JSONValue { register["localMode"] ?? .null }

    /// The entry with `id`, Debug-only ones included.
    public static func item(_ id: String) -> JSONValue? {
        allItems.first { $0["id"]?.stringValue == id }
    }

    /// The ids of every entry.
    public static var ids: [String] { allItems.compactMap { $0["id"]?.stringValue } }

    // MARK: What a build lists

    /// What `neededBy` may name besides another entry's id: the features that need something.
    public static let features: [String: String] = [  // i18n:ok: the agent API's own English, never shown in Flimmer
        "server.mode": "server mode as a whole (accounts, workspaces, projects)",
        "server.https": "a Flimmer server reached over a network (HTTPS and WebSockets)",
        "render.timeline": "rendering the timeline (server mode)",
        "audio.convert": "converting sound (server mode)",
        "lipsync": "lip sync (server mode)",
        "thumbnails.video": "thumbnails of videos (server mode)",
        "upload.probe": "reading an uploaded film's or sound's format with ffprobe (server mode)",
        "comfyui.queue": "queueing ComfyUI workflows (Tools › Integrations › ComfyUI)",
        "comfyui.send": "Send to ComfyUI",
        "photoshop.edit": "Edit in Photoshop on a still image",
        "text.ollama": "the Copilot and the AI writer with a local model through Ollama",
    ]

    /// THE FEATURES A RELEASE DOES NOT OFFER. Ollama is in no list of the app's
    /// (`ServiceRegistry.services` has no Ollama, `RequirementsCheckTests` holds it) and the
    /// server offers none of its models until one has passed the evaluation
    /// (`lib/model-registry.json`, `evaluatedModels: []`): a release lists nothing that only it
    /// needs, and an entry for it must be `debugOnly` (`RequirementsCheck`).
    public static let releaseHides: Set<String> = ["text.ollama"]

    /// The entries `build` lists: a release only what it can use (no `debugOnly` entry, and none
    /// for a feature it hides); Debug everything.
    public static func listed(_ build: Build) -> [JSONValue] {
        guard build == .release else { return allItems }
        return allItems.filter { item in
            item["debugOnly"] != .bool(true) && Set(item["neededBy"]?.stringList ?? []).isDisjoint(with: releaseHides)
        }
    }

    /// Whether an entry is installed where Flimmer can see it: on this Mac (an app found by
    /// its bundle id). Nil: Flimmer cannot tell (anything on a server's computer, or a tool on
    /// the PATH that Flimmer does not look for).
    public struct Installed: Sendable, Equatable {
        public var installed: Bool?
        public var version: String?
        public init(installed: Bool?, version: String? = nil) { self.installed = installed; self.version = version }
    }

    /// Looks on this Mac for the entries that name the bundle ids of an app (`bundleIds`:
    /// Photoshop). Reads only where Launch Services has the app and its version; starts nothing.
    public static func probeThisMac(_ build: Build = .current) -> [String: Installed] {
        var found: [String: Installed] = [:]
        for item in listed(build) {
            guard let id = item["id"]?.stringValue, let bundleIds = item["bundleIds"]?.stringList, !bundleIds.isEmpty else { continue }
            let url = bundleIds.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
            let version = url.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
            found[id] = Installed(installed: url != nil, version: version)
        }
        return found
    }

    /// Where an entry is installed: `server` for what only server mode needs (on the server's
    /// computer), `mac` for what Flimmer itself uses on this Mac.
    static func place(_ item: JSONValue) -> String {
        (item["modes"]?.stringList ?? []) == ["server"] ? "server" : "mac"
    }

    /// `GET /api/v1/requirements`: `items` in the family's shape, each with `installed` and
    /// `installedVersion` (null when Flimmer cannot tell) and `on`, plus `localMode` and the build.
    public static func listing(_ build: Build = .current, installed: [String: Installed] = [:]) -> JSONValue {
        let items: [JSONValue] = listed(build).map { item in
            guard case .object(var entry) = item, let id = entry["id"]?.stringValue else { return item }
            let state = installed[id]
            entry["installed"] = state?.installed.map(JSONValue.bool) ?? .null
            entry["installedVersion"] = state?.version.map(JSONValue.string) ?? .null
            entry["on"] = .string(place(item))
            return .object(entry)
        }
        return .object([
            "items": .array(items),
            "localMode": localMode,
            "build": .string(build.rawValue),
            "readOn": register["readOn"] ?? .null,
        ])
    }
}

extension JSONValue {
    /// The strings of an array value (nil for anything else).
    var stringList: [String]? {
        guard case .array(let list) = self else { return nil }
        return list.compactMap(\.stringValue)
    }
}

// MARK: The guide's section

extension Requirements {
    /// "What Flimmer may need installed" in the guide at `GET /flimmer`, made from the register.
    public static func guideSection(_ build: Build = .current) -> String {
        let bundled: [String] = {
            guard case .array(let parts)? = localMode["bundled"] else { return [] }
            return parts.compactMap { part in
                guard let name = part["name"]?.stringValue, let version = part["version"]?.stringValue else { return nil }
                return "\(name) \(version)"
            }
        }()
        let system = localMode["systemRequirements"]?.stringList?.joined(separator: ", ") ?? ""
        var out = /* i18n:ok: the agent API's own English, never shown in Flimmer */ """
        ## What Flimmer may need installed

        **Work on This Mac (local mode) needs nothing installed.** \(bundled.joined(separator: ", ")) come with
        Flimmer.app. System requirements, which are not installations: \(system). Everything below is for a
        Flimmer server (server mode, for working together; installed on the server's computer by the user,
        never by Flimmer) and for options.

        `GET /api/v1/requirements` (`requirements.list`) lists every entry in the shape Glimmer, Flimmer and
        Jämmer share: `id`, `name`, `kind` (`model`, `library`, `plugin`, `tool`), `neededBy`, `required`,
        `installed` and `installedVersion` (null when Flimmer cannot tell, as for anything on a server),
        `sizeBytes`, `license` (`spdx`, `url`), `source` (`publisher`, `url`, `version` or, for a program
        checked by its signature, `minVersion`, never both; `sha256`, `commit`, `digest` or `verify`
        with `teamID` and the `codesign -dv` command, and `sha256Note` when there is no sum) and
        `install` (`how`: `by_user` with `steps` and `check`, the command that shows it went right,
        with the answer to expect). Flimmer adds `where`, `remove`, `modes` (`local`, `server`),
        `on` (`server` or `mac`) and `debugOnly`. A field that is null has a note beside it saying why
        (`urlNote`, `minVersionNote`, `verifyNote`, `sha256Note`). A release build lists only what a
        release can use; entries marked `debugOnly` are listed only by a Debug build.

        Rules, every time:

        1. **The API never starts a download or an installation.** `requirements.list` only reads; no
           operation installs, fetches or removes anything.
        2. **The steps of a `by_user` entry are the user's.** Show them, with the source and the licence,
           and run a step only after the user said yes to it.
        3. **Never `curl … | sh`, never `sudo` without the reason the step gives, and never turn off
           Gatekeeper or remove the quarantine flag.**
        4. Install the version the entry names (`minVersion`: at least that one), then run its
           `install.check` and compare the answer, the sum or the Team ID. Say so when it differs.
        5. Paid services are not installed: the user adds a key in Flimmer's settings, and `providerKeys`
           in `GET /api/v1/status` says which have one.
        6. Say the licence. A `by_user` entry may have a licence Flimmer itself could not ship (GPL, or no
           SPDX licence at all, like Docker Desktop's); Flimmer never packages it.


        """
        for item in listed(build) { out += entry(item) }
        return out
    }

    private static func entry(_ item: JSONValue) -> String {
        func text(_ value: JSONValue?) -> String? {
            guard let value, !value.isNull else { return nil }
            if let s = value.stringValue { return s }
            return String(decoding: AgentHTTPResponse.encodeJSON(value), as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        func end(_ line: String) -> String { line.hasSuffix(".") || line.hasSuffix("`") ? line : line + "." }
        let id = item["id"]?.stringValue ?? "?"
        let source = item["source"], license = item["license"], install = item["install"]
        var lines: [String] = []
        let required = item["required"] == .bool(true) ? "required" : "optional"
        let modes = item["modes"]?.stringList?.joined(separator: ", ") ?? ""
        let needed = (item["neededBy"]?.stringList ?? []).map { features[$0] ?? "for `\($0)`" }.joined(separator: "; ")
        lines.append(end("- \(item["kind"]?.stringValue ?? "tool"), \(required) (\(modes)): \(needed).\(text(item["requiredNote"]).map { " \(end($0.prefix(1).uppercased() + $0.dropFirst()))" } ?? "")"))
        if let label = text(item["label"]) { lines.append("- **Debug only: \(label).**") }
        var from = "- Source: \(text(source?["publisher"]) ?? "?"), \(text(source?["url"]) ?? "no address (\(text(source?["urlNote"]) ?? "not read"))")"
        if let version = text(source?["version"]) { from += ", version \(version)" }
        if source?["minVersion"] != nil { from += ", at least \(text(source?["minVersion"]) ?? "(not decided: \(text(source?["minVersionNote"]) ?? "not read"))")" }
        lines.append(end(from))
        if let image = text(source?["image"]) { lines.append("- Image: `\(image)`.") }
        if let commit = text(source?["commit"]) { lines.append("- Commit: `\(commit)`.") }
        switch source?["sha256"] {
        case .string(let sum)?: lines.append("- sha256: `\(sum)`.")
        case .object(let sums)?:
            lines.append("- sha256:")
            lines.append(contentsOf: sums.sorted { $0.key < $1.key }.map { "  - `\($0.key)`: `\($0.value.stringValue ?? "")`" })
        default: break
        }
        if case .object(let sums)? = source?["sha512"] {
            lines.append("- SHA-512 (the source's own list):")
            lines.append(contentsOf: sums.sorted { $0.key < $1.key }.map { "  - `\($0.key)`: `\($0.value.stringValue ?? "")`" })
        }
        if let verify = source?["verify"] {
            if verify.isNull { lines.append("- Signature: none to check against.") }
            else { lines.append("- Signature: Team ID \(text(verify["teamID"]).map { "`\($0)`" } ?? "not published"), checked with `\(text(verify["command"]) ?? "")`.") }
        }
        // A null minVersion has its note in the source line already.
        let notes = ["versionNote", "commitNote", "sha256Note", "verifyNote"] + (source?["minVersion"]?.isNull == false ? ["minVersionNote"] : [])
        for note in notes {
            if let said = text(source?[note]) { lines.append(end("- \(said.prefix(1).uppercased() + said.dropFirst())")) }
        }
        if let tried = source?["tried"]?.stringList { lines.append("- Tried: \(tried.joined(separator: ", ")).") }
        if let notTried = source?["notTried"]?.stringList {
            lines.append(end("- Not tried: \(notTried.joined(separator: ", "))\(text(source?["notTriedNote"]).map { ", \($0)" } ?? "")"))
        }
        if case .object(let variants)? = source?["variants"] {
            for (name, said) in variants.sorted(by: { $0.key < $1.key }) { lines.append(end("- \(name): \(text(said) ?? "")")) }
        }
        var licence = "- Licence: \(text(license?["spdx"]).map { "`\($0)`" } ?? (text(license?["name"]) ?? "no SPDX licence"))"
        if let url = text(license?["url"]) { licence += ", \(url)" }
        if let note = text(license?["note"]) { licence = end(licence) + " " + note.prefix(1).uppercased() + note.dropFirst() }
        lines.append(end(licence))
        let steps = install?["steps"]?.stringList ?? []
        if !steps.isEmpty {
            lines.append("- Install (by the user, each step only after their yes):")
            lines.append(contentsOf: steps.map { "  - `\($0)`" })
        }
        if let check = text(install?["check"]) { lines.append("- Check: `\(check)`") }
        if let place = text(item["where"]) { lines.append(end("- Where: \(place)")) }
        if let remove = text(item["remove"]) { lines.append(end("- Remove: \(remove)")) }
        if let note = text(item["note"]) { lines.append(end("- \(note)")) }
        return "### `\(id)`: \(item["name"]?.stringValue ?? id)\n\n" + lines.joined(separator: "\n") + "\n\n"
    }
}

// MARK: The rules of the register

extension Requirements {
    /// What is wrong with the register's entries, one line each; empty when nothing is. The rules
    /// (the series' shared rules):
    /// - a source (publisher, and an address or a note why there is none);
    /// - a version: exactly one of `version` and `minVersion`, and an entry checked with `verify`
    ///   has `minVersion`, never `version`; a null one has its note;
    /// - a checksum: `sha256`, `commit`, `digest` or `verify`, or `"sha256": null` with `sha256Note`;
    /// - a licence: an SPDX name, or null with the licence's name; its address or a note;
    /// - the steps: fixed, never `curl … | sh`, `sudo` only with its reason, never Gatekeeper off;
    /// - what a release does not offer is `debugOnly`: an entry that is not may not be needed by
    ///   a feature a release hides (`releaseHides`) or by a `debugOnly` entry only.
    public static func problems(in items: [JSONValue]) -> [String] {
        let ids = Set(items.compactMap { $0["id"]?.stringValue })
        let debugOnly = Set(items.filter { $0["debugOnly"] == .bool(true) }.compactMap { $0["id"]?.stringValue })
        return items.flatMap { problems(of: $0, ids: ids, debugOnly: debugOnly) }
    }

    static func problems(of item: JSONValue, ids: Set<String>, debugOnly: Set<String>) -> [String] {
        let id = item["id"]?.stringValue ?? "(no id)"
        var found: [String] = []
        func say(_ what: String) { found.append("\(id): \(what)") }
        func filled(_ value: JSONValue?) -> Bool { !(value?.stringValue ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        /// A field that must be there: a value, or null with `<key>Note` beside it.
        func valueOrNote(_ object: JSONValue?, _ key: String, _ what: String) {
            guard let value = object?[key] else { say("no \(what) (\(key))"); return }
            if value.isNull, !filled(object?["\(key)Note"]) { say("\(what) is null without \(key)Note") }
            else if !value.isNull, !filled(value) { say("\(what) is not a text") }
        }

        if !filled(item["id"]) { say("no id") }
        if !filled(item["name"]) { say("no name") }
        if !["model", "library", "plugin", "tool"].contains(item["kind"]?.stringValue ?? "") { say("kind is not model, library, plugin or tool") }
        let neededBy = item["neededBy"]?.stringList ?? []
        if neededBy.isEmpty { say("no neededBy") }
        for need in neededBy where features[need] == nil && !ids.contains(need) { say("neededBy \(need) is neither a feature nor an entry") }
        if item["required"]?.boolValue == nil { say("required is not true or false") }
        let modes = item["modes"]?.stringList ?? []
        if modes.isEmpty || !Set(modes).isSubset(of: ["local", "server"]) { say("modes must be local and/or server") }
        guard let isDebugOnly = item["debugOnly"]?.boolValue else { say("debugOnly is not true or false"); return found }
        if isDebugOnly, !filled(item["label"]) { say("debugOnly without a label") }
        if !isDebugOnly {
            let hidden = neededBy.filter { releaseHides.contains($0) || debugOnly.contains($0) }
            if !hidden.isEmpty { say("not debugOnly, but needed by \(hidden.joined(separator: ", ")), which a release hides") }
        }

        // The source.
        guard let source = item["source"], case .object = source else { say("no source"); return found }
        if !filled(source["publisher"]) { say("no publisher") }
        valueOrNote(source, "url", "source address")

        // The version: one of the two, never both; a program checked by its signature has minVersion.
        let hasVersion = source["version"] != nil, hasMin = source["minVersion"] != nil
        if hasVersion, hasMin { say("both version and minVersion") }
        else if !hasVersion, !hasMin { say("no version (version or minVersion)") }
        else { valueOrNote(source, hasVersion ? "version" : "minVersion", "version") }
        if source["verify"] != nil, hasVersion { say("checked with verify, so minVersion, not version") }

        // The checksum.
        let hex = { (s: String, n: Int) in s.count == n && s.allSatisfy(\.isHexDigit) }
        var checked = false
        switch source["sha256"] {
        case .string(let sum)?: checked = true; if !hex(sum, 64) { say("sha256 is not 64 hex digits") }
        case .object(let sums)?:
            checked = !sums.isEmpty
            for (file, sum) in sums where !hex(sum.stringValue ?? "", 64) { say("sha256 of \(file) is not 64 hex digits") }
        case .null?: if filled(source["sha256Note"]) { checked = true } else { say("sha256 is null without sha256Note") }
        case nil: break
        default: say("sha256 is neither a sum, a list of sums nor null")
        }
        // A source that publishes SHA-512 instead (Caddy): the files' sums as it lists them.
        if let sha512 = source["sha512"] {
            if case .object(let sums) = sha512, !sums.isEmpty {
                for (file, sum) in sums where !hex(sum.stringValue ?? "", 128) { say("sha512 of \(file) is not 128 hex digits") }
            } else { say("sha512 is not a list of sums") }
        }
        if let commit = source["commit"] { checked = true; if !hex(commit.stringValue ?? "", 40) { say("commit is not 40 hex digits") } }
        if let digest = source["digest"] {
            checked = true
            let text = digest.stringValue ?? ""
            if !(text.hasPrefix("sha256:") && hex(String(text.dropFirst(7)), 64)) { say("digest is not sha256:<64 hex digits>") }
        }
        if let verify = source["verify"] {
            checked = true
            if verify.isNull {
                if !filled(source["verifyNote"]) { say("verify is null without verifyNote") }
            } else {
                if !filled(verify["command"]) { say("verify has no command") }
                if verify["teamID"] == nil || (verify["teamID"]?.isNull == true && !filled(source["verifyNote"])) { say("verify has no teamID, or null without verifyNote") }
            }
        }
        if !checked { say("no checksum (sha256, commit, digest or verify), and no sha256Note") }

        // The licence.
        if let license = item["license"], case .object = license {
            if license["spdx"] == nil { say("no licence (license.spdx)") }
            else if license["spdx"]?.isNull == true, !filled(license["name"]) { say("licence without SPDX name and without its name") }
            valueOrNote(license, "url", "licence address")
        } else { say("no licence") }

        // Size, place, removal, installation.
        if item["sizeBytes"] == nil || (item["sizeBytes"]?.isNull == true && !filled(item["sizeNote"])) { say("sizeBytes, or null with sizeNote") }
        if !filled(item["where"]) { say("no where") }
        if !filled(item["remove"]) { say("no remove") }
        let install = item["install"]
        switch install?["how"]?.stringValue {
        case "by_user":
            let steps = install?["steps"]?.stringList ?? []
            if steps.isEmpty { say("by_user without steps") }
            if !filled(install?["check"]) { say("by_user without install.check") }
            for line in steps + [install?["check"]?.stringValue ?? "", item["remove"]?.stringValue ?? ""] {
                let lower = line.lowercased()
                if lower.range(of: #"\|\s*(sudo\s+)?(ba|z)?sh\b"#, options: .regularExpression) != nil { say("pipes into a shell: \(line)") }
                // `sudo` run (before the comment) needs its reason in the comment: `# sudo: …`.
                let command = lower.components(separatedBy: "#").first ?? lower
                if command.range(of: #"\bsudo\b"#, options: .regularExpression) != nil, !lower.contains("# sudo:") { say("sudo without its reason (# sudo: …): \(line)") }
                if lower.contains("spctl --master-disable") || lower.contains("spctl --global-disable") || lower.contains("com.apple.quarantine") {
                    say("turns off Gatekeeper or the quarantine flag: \(line)")
                }
            }
        case "in_app":
            if !filled(install?["where"]) { say("in_app without where") }
        default: say("install.how is not by_user or in_app")
        }
        return found
    }
}
