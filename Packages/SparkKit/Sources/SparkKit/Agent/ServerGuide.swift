import Foundation

/// SETTING UP A FLIMMER SERVER: one text, two copies.
///
/// The source is `Resources/server-setup.md`. Its `{{NAME}}` placeholders are filled from the
/// register (`Resources/requirements.json`, `values`), so a version, an image digest or a sum
/// is written in one place only. Made from it:
/// - the section "Setting up a Flimmer server" of the guide at `GET /flimmer` (`agentSection`,
///   in `AgentGuide.markdown`, served in local mode too) and so of `site/agents.md`;
/// - the server's `docs/SERVER-SETUP.md` (`serverDocument`), the same text under a line that says
///   where it comes from.
/// `ServerGuideExportTests` writes the server's copy and fails when either copy differs from the
/// source, whichever side changed.
public enum ServerGuide {
    /// The source text, with its placeholders.
    public static let template: String = {
        guard let url = Localization.bundle.url(forResource: "server-setup", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            // The file is in the package's resources; a build without it is broken, and the
            // tests say so (`ServerGuideExportTests`).
            return ""
        }
        return text
    }()

    /// What a placeholder stands for, read from the register. A value the register does not have
    /// is left out, and `render` reports its placeholder as unresolved.
    public static var values: [String: String] {
        var found: [String: String] = [:]
        func source(_ id: String) -> JSONValue? { Requirements.item(id)?["source"] }
        func firstWord(_ s: String?) -> String? { s?.split(separator: " ").first.map(String.init) }

        if let version = source("node")?["version"]?.stringValue {
            let bare = version.hasPrefix("v") ? String(version.dropFirst()) : version
            found["NODE_VERSION"] = bare
            let tarball = "node-v\(bare)-darwin-arm64.tar.xz"
            found["NODE_MAC_TARBALL"] = tarball
            found["NODE_MAC_TARBALL_SHA256"] = source("node")?["sha256"]?[tarball]?.stringValue
        }
        found["NODE_IMAGE"] = source("node")?["image"]?.stringValue
        if let postgres = source("postgres-docker") {
            found["POSTGRES_IMAGE"] = postgres["image"]?.stringValue
            found["POSTGRES_DIGEST"] = postgres["digest"]?.stringValue
            if let tag = postgres["version"]?.stringValue {
                found["POSTGRES_TAG"] = tag
                found["POSTGRES_VERSION"] = tag.split(separator: "-").first.map(String.init)
                found["POSTGRES_MAJOR"] = tag.split(separator: ".").first.map(String.init)
            }
        }
        if let caddy = source("caddy"), let version = firstWord(caddy["version"]?.stringValue) {
            found["CADDY_VERSION"] = version
            found["CADDY_IMAGE"] = caddy["image"]?.stringValue
            found["CADDY_DIGEST"] = caddy["digest"]?.stringValue
            let tarball = "caddy_\(version)_mac_arm64.tar.gz"
            found["CADDY_MAC_TARBALL"] = tarball
            found["CADDY_MAC_TARBALL_SHA512"] = caddy["sha512"]?[tarball]?.stringValue
        }
        found["FFMPEG_MIN"] = source("ffmpeg")?["minVersion"]?.stringValue
        found["DOCKER_DESKTOP_MIN"] = source("docker-desktop")?["minVersion"]?.stringValue
        return found.compactMapValues { $0 }
    }

    /// `template` with every `{{NAME}}` replaced by `values[NAME]`, and the names that had no value.
    /// A placeholder's name is capitals, digits and `_` (`{{NODE_VERSION}}`); anything else in
    /// double braces is text and stays as it is (Docker's `--format '{{.Server.Version}}'`).
    public static func render(_ template: String, values: [String: String]) -> (text: String, unresolved: [String]) {
        var unresolved: [String] = []
        let text = template.replacing(placeholder) { match in
            let name = String(match.output.1)
            if let value = values[name] { return value }
            unresolved.append(name)
            return String(match.output.0)
        }
        return (text, unresolved)
    }

    /// `{{NAME}}`.
    nonisolated(unsafe) static let placeholder = #/\{\{([A-Z][A-Z0-9_]*)\}\}/#

    /// The guide on its own, as the server's `docs/SERVER-SETUP.md` has it (headings from `#`).
    public static var markdown: String { render(template, values: values).text }

    /// The guide as a section of the agent guide: every heading one level down, so that its
    /// title is a `##` beside the guide's other sections. Lines in code blocks are left alone.
    public static var agentSection: String {
        var inCode = false
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle(); return String(line) }
            if !inCode, line.hasPrefix("#") { return "#" + line }
            return String(line)
        }
        let text = lines.joined(separator: "\n")
        return text.hasSuffix("\n\n") ? text : text + (text.hasSuffix("\n") ? "\n" : "\n\n")
    }

    /// Where the server's copy comes from, its first line.
    public static let generatedLine = /* i18n:ok: the server's own English documentation, never shown in Flimmer */
        "<!-- Generated from Flimmer's app repository: Packages/SparkKit/Sources/SparkKit/Resources/server-setup.md, with the versions, digests and sums of Resources/requirements.json. Do not edit it here: change the source and write it again (Packages/SparkKit/Tests/SparkKitTests/ServerGuideExportTests.swift says how). -->"

    /// The server's `docs/SERVER-SETUP.md`.
    public static var serverDocument: String { generatedLine + "\n\n" + markdown }
}
