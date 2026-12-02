import Foundation
import Testing
@testable import SparkKit

/// `site/agents.md` is the website copy of `GET /flimmer`, generated from the same registry.
/// Regenerate it with `FLIMMER_EXPORT_AGENTS_MD=1 swift test --filter AgentGuideExport` from Packages/SparkKit.
/// Without the variable this test only checks that the committed copy is up to date.
@Suite struct AgentGuideExportTests {
    static let siteFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()  // Tests/SparkKitTests → SparkKit
        .deletingLastPathComponent().deletingLastPathComponent()                               // Packages → repo
        .appendingPathComponent("site/agents.md")

    /// The website's copy is a release's guide: no Debug-only entry of the register is in it.
    static var guide: String {
        AgentGuide.markdown(baseURL: "http://127.0.0.1:\(AgentPortPlan.defaultPorts[0])", build: .release)
    }

    @Test func siteCopyMatchesTheGuide() throws {
        if ProcessInfo.processInfo.environment["FLIMMER_EXPORT_AGENTS_MD"] == "1" {
            try FileManager.default.createDirectory(at: Self.siteFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.guide.write(to: Self.siteFile, atomically: true, encoding: .utf8)
        }
        // The repository always has site/agents.md: a missing file is a failure, not a skip.
        let committed = try #require(try? String(contentsOf: Self.siteFile, encoding: .utf8),
                                     "site/agents.md is missing – regenerate it (see the comment above)")
        #expect(committed == Self.guide, "site/agents.md is stale – regenerate it (see the comment above)")
    }

    /// The guide is compiled into Release builds, and Tools/release.sh refuses a Release binary
    /// that names the agent API's debug operations (Tools/lib/release-guard.zsh,
    /// DEBUG_OPERATION_PATTERN). Test round D found the guide naming one; this keeps it out.
    @Test func theGuideNamesNoDebugOperation() {
        let pattern = #/\/api\/v1\/debug\/|debug\.(dropFiles|sibling|playback)/#
        let lines = Self.guide.split(separator: "\n").filter { $0.contains(pattern) }
        #expect(lines.isEmpty, "the guide names a debug operation: \(lines.prefix(3))")
    }

    /// What an agent and a reader of the site get names no internal work: no block or decision of
    /// the development, no coordinator, no private document or folder of the series (the app's
    /// repository is to be public). The guide of both builds, the requirements register as served,
    /// and the reasons `commands.list` gives.
    @Test func publicTextNamesNoInternalWork() throws {
        let register = try String(contentsOf: Self.siteFile.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Resources/requirements.json"), encoding: .utf8)
        let debugGuide = AgentGuide.markdown(baseURL: "http://127.0.0.1:\(AgentPortPlan.defaultPorts[0])", build: .debug)
        let reasons = [Exemption.paid(operation: "x"), .paid(operation: nil), .audience, .pointer, .clipboard(returns: "x"), .view, .keys,
                       .panelFiles, .otherAppWindow(fetch: "x"), .system, .consentSafety, .discardsChanges, .pending(operation: "x")]
            .map(\.apiText).joined(separator: "\n")
        let internalWork = #/\bblock [A-Z][A-Za-z0-9]*\b|\(block |[Cc]oordinator|\bdecisions? [A-Z]?[0-9]|TODO\.md|REQUIREMENTS-|SERVER-GUIDE|\b(?!README|LICENSE|THIRD_PARTY_NOTICES|SERVER-SETUP|SETUP|SECRETS|STANDALONE|PROJECT-PACKAGE|PACKAGE)[A-Z][A-Z0-9_-]{3,}\.md\b|videoproducer /#
        for (name, text) in [("site/agents.md", Self.guide), ("the Debug guide", debugGuide), ("requirements.json", register), ("commands.list reasons", reasons)] {
            let lines = text.split(separator: "\n").filter { $0.contains(internalWork) }
            #expect(lines.isEmpty, "\(name) names internal work: \(lines.prefix(3).map { $0.prefix(160) })")
        }
    }
}
