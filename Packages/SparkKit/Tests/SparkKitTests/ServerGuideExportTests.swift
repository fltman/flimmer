import Foundation
import Testing
@testable import SparkKit

/// "Setting up a Flimmer server" has ONE source, `Resources/server-setup.md`, filled from the
/// register (`ServerGuide`). It is the section of that name in the guide at `GET /flimmer` (and
/// so in `site/agents.md`, `AgentGuideExportTests`), and the server's `docs/SERVER-SETUP.md`.
///
/// Write the server's copy again with, from Packages/SparkKit:
///
///     VP=<the server's checkout> FLIMMER_EXPORT_SERVER_SETUP=1 swift test --filter ServerGuideExport
///
/// Without the variable this test only checks, in both directions: a source changed without
/// writing the copy fails, and so does a copy changed by hand. Without a server checkout (`VP`,
/// `../videoproducer`, `~/Projekt/videoproducer`) that half is not checked, unless
/// `FLIMMER_REQUIRE_SERVER=1` makes a missing checkout a failure.
@Suite struct ServerGuideExportTests {
    static var serverCheckout: URL? { RequirementsTests.serverCheckout }

    @Test func theSourceIsThereAndEveryPlaceholderHasAValue() {
        #expect(!ServerGuide.template.isEmpty, "Resources/server-setup.md is missing from the package")
        let rendered = ServerGuide.render(ServerGuide.template, values: ServerGuide.values)
        #expect(rendered.unresolved.isEmpty, "placeholders without a value in the register: \(rendered.unresolved)")
        #expect(rendered.text.firstMatch(of: ServerGuide.placeholder) == nil)
    }

    @Test func theFixedVersionsComeFromTheRegister() throws {
        let values = ServerGuide.values
        let node = try #require(Requirements.item("node")?["source"]?["version"]?.stringValue)
        #expect("v" + (values["NODE_VERSION"] ?? "") == node)
        #expect(values["POSTGRES_IMAGE"] == Requirements.item("postgres-docker")?["source"]?["image"]?.stringValue)
        #expect(values["CADDY_IMAGE"] == Requirements.item("caddy")?["source"]?["image"]?.stringValue)
        #expect(values["NODE_IMAGE"] == Requirements.item("node")?["source"]?["image"]?.stringValue)
        #expect(values["NODE_IMAGE"]?.wholeMatch(of: #/node:[0-9.]+-trixie-slim@sha256:[0-9a-f]{64}/#) != nil,
                "the server's container takes Node by its digest (read 2026-11-20)")
        #expect(!ServerGuide.markdown.contains("NOT-READ-YET") && !ServerGuide.markdown.contains("Not read yet"))
        // Written only through the register: the source names no version, digest or sum itself.
        let written = ["NODE_VERSION", "NODE_MAC_TARBALL_SHA256", "NODE_IMAGE", "POSTGRES_TAG", "POSTGRES_DIGEST", "CADDY_VERSION", "CADDY_DIGEST", "CADDY_MAC_TARBALL_SHA512"]
        for name in written { #expect(values[name] != nil, "the register has no \(name)") }
        for value in written.compactMap({ values[$0] }) {
            #expect(!ServerGuide.template.contains(value), "the source writes \(value) itself; use its placeholder")
        }
    }

    @Test func aPlaceholderWithoutAValueIsReportedNotDropped() {
        let rendered = ServerGuide.render("a {{KNOWN}} b {{UNKNOWN}} c {{.Server.Version}} {{", values: ["KNOWN": "1"])
        #expect(rendered.text == "a 1 b {{UNKNOWN}} c {{.Server.Version}} {{", "only capitals are a placeholder; Docker's format is text")
        #expect(rendered.unresolved == ["UNKNOWN"])
    }

    @Test func theAgentGuideHasTheSectionOneLevelDown() {
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", build: .release)
        #expect(guide.contains(ServerGuide.agentSection), "the agent guide has the section as it is made")
        #expect(guide.contains("\n## Setting up a Flimmer server\n"))
        #expect(!ServerGuide.agentSection.split(separator: "\n").contains { $0.hasPrefix("# ") }, "no top-level heading in the section")
        // A shell comment in a code block is not a heading and keeps its one #.
        let section = ServerGuide.agentSection
        if let fence = ServerGuide.markdown.range(of: "```sh\n") {
            let firstCodeLine = ServerGuide.markdown[fence.upperBound...].prefix { $0 != "\n" }
            if firstCodeLine.hasPrefix("#") { #expect(section.contains("\n" + firstCodeLine + "\n")) }
        }
        #expect(AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", build: .debug).contains(ServerGuide.agentSection),
                "a Debug build's guide has the same section")
    }

    /// The guide names the public server repository and the public ways to get ffmpeg; nothing in
    /// it points into a private repository (the clone address, or the app repository's own
    /// Tools/build-ffmpeg.sh).
    @Test func theGuideNamesOnlyPublicSources() {
        let guide = ServerGuide.markdown
        #expect(guide.contains("git clone https://github.com/fltman/flimmer-server flimmer-server"))
        #expect(guide.components(separatedBy: "github.com/fltman/").dropFirst().allSatisfy { $0.hasPrefix("flimmer-server") },
                "every repository the guide links is the public server's")
        #expect(!guide.contains("Tools/build-ffmpeg.sh"))
        #expect(guide.contains("brew install ffmpeg") && guide.contains("https://ffmpeg.org/download.html"))
        for feature in ["libx264", "h264_videotoolbox", "aac_at", "prores_ks", "pcm_s16le", "setts", "noise", "missing_encoder"] {
            #expect(guide.contains(feature), "the Mac's ffmpeg step names \(feature)")
        }
    }

    /// "Set up a Flimmer server (quick start)" comes right before the long guide, with the public
    /// repository, the README's commands, the health checks, how the app connects and local mode.
    @Test func theAgentGuideHasTheQuickStartBeforeTheLongGuide() throws {
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002", build: .release)
        let quick = try #require(guide.range(of: "\n## Set up a Flimmer server (quick start)\n"))
        let long = try #require(guide.range(of: "\n## Setting up a Flimmer server\n"))
        #expect(quick.upperBound < long.lowerBound)
        let section = String(guide[quick.upperBound..<long.lowerBound])
        for text in ["git clone https://github.com/fltman/flimmer-server", "docker compose up -d postgres",
                     "echo \"SETTINGS_ENCRYPTION_KEY=$(openssl rand -base64 32)\"", "npm ci", "npm run db:migrate",
                     "curl -s http://localhost:3001/health\n", "curl -s http://localhost:3001/health/ready",
                     "**Anslut till en server** (Connect to a Server)", "**Serveradress** (Server Address)",
                     "**Skapa konto** (Create Account)", "**Har du en inbjudningslänk?**", "**Arbeta på den här Macen** (Work on This Mac)",
                     "`v\(ServerGuide.values["NODE_VERSION"] ?? "?")`"] {
            #expect(section.contains(text), "the quick start has \(text)")
        }
        #expect(!section.contains("{{"), "no placeholder left in the quick start")
    }

    @Test func theServersCopyIsTheSource() throws {
        guard let checkout = Self.serverCheckout else {
            if ProcessInfo.processInfo.environment["FLIMMER_REQUIRE_SERVER"] == "1" {
                Issue.record("no server checkout (VP) to check docs/SERVER-SETUP.md in")
            }
            return
        }
        let file = checkout.appendingPathComponent("docs/SERVER-SETUP.md")
        if ProcessInfo.processInfo.environment["FLIMMER_EXPORT_SERVER_SETUP"] == "1" {
            try ServerGuide.serverDocument.write(to: file, atomically: true, encoding: .utf8)
        }
        let committed = try #require(try? String(contentsOf: file, encoding: .utf8),
                                     "docs/SERVER-SETUP.md is missing in \(checkout.path) – write it (see the comment above)")
        #expect(committed.hasPrefix(ServerGuide.generatedLine + "\n"), "docs/SERVER-SETUP.md lost the line that says where it comes from")
        #expect(committed == ServerGuide.serverDocument,
                "docs/SERVER-SETUP.md differs from Resources/server-setup.md: change the source, not the copy, and write it again (see the comment above)")
    }
}
