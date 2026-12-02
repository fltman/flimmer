import Foundation
import Testing
@testable import SparkKit

/// Arkiv › Exportera › Final Cut-paket…: the download, its progress, its errors, and that the
/// command is in the catalogue the menu bar and the palette are built from.
@Suite(.swedish) struct PackageExportTests {
    /// A plain FCPXML or Resolve XML from a server names its media `media/<file>`, as the
    /// package does, never the server's folders: the save panel says so and points at the
    /// package. On this Mac the file points at Flimmer's own library. An EDL names no media.
    @Test func thePlainExportSaysWhereItExpectsItsMedia() throws {
        #expect(TimelineExportFormat.fcpxml.mediaNote(local: false) == "Filen räknar med att mediafilerna ligger i mappen media bredvid den; välj Final Cut-paket med media (zip) för att få med dem.")
        #expect(TimelineExportFormat.davinci.mediaNote(local: false) == TimelineExportFormat.fcpxml.mediaNote(local: false))
        #expect(TimelineExportFormat.fcpxml.mediaNote(local: true)?.hasPrefix("Filen pekar på mediafilerna i Flimmers bibliotek på den här Macen.") == true)
        for local in [true, false] { #expect(TimelineExportFormat.edl.mediaNote(local: local) == nil) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let screen = try String(contentsOf: root.appendingPathComponent("App/Sources/Timeline/TimelineScreen.swift"), encoding: .utf8)
        #expect(screen.contains("format.mediaNote(local: app.isLocal)"))
    }

    static func api(_ host: String, _ handler: @escaping StubProtocol.Handler) -> APIClient {
        StubProtocol.setHandler(handler, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [(Int64, Int64?)] = []
        func add(_ r: Int64, _ t: Int64?) { lock.withLock { _calls.append((r, t)) } }
        var calls: [(Int64, Int64?)] { lock.withLock { _calls } }
    }

    @Test func theFileNameComesFromTheProject() {
        #expect(PackageExport.fileName(project: "Sjön i dimma") == "Sjön i dimma – Final Cut-paket.zip")
        #expect(PackageExport.fileName(project: "A/B: test\\x") == "A-B- test-x – Final Cut-paket.zip")
        #expect(PackageExport.fileName(project: "  ") == "Projekt – Final Cut-paket.zip")
        #expect(PackageExport.fileName(project: "Sjo\u{308}n") == "Sj\u{F6}n – Final Cut-paket.zip", "composed, as the save panel shows it")
    }

    @Test func thePackageIsSavedWhereTheUserChose() async throws {
        let payload = "PK\u{3}\u{4} not really a zip, but exactly these bytes"
        let seen = Progress()
        let api = Self.api("package-ok") { r in
            guard r.httpMethod == "POST", r.url?.path == "/api/export/fcpxml-package" else { return (404, #"{"error":"no"}"#) }
            let body = FakeShotServer.bodyData(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            guard body["projectId"] as? String == "p1", body["sceneIds"] as? [String] == ["sc1", "sc2"],
                  r.value(forHTTPHeaderField: "Authorization") == "Bearer t" else { return (400, #"{"error":"bad body"}"#) }
            return (200, payload)
        }
        let dir = TestTemp.root.appendingPathComponent("flimmer-package-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("Paket.zip")

        try await api.exportFinalCutPackage(projectId: "p1", sceneIds: ["sc1", "sc2"], to: destination) { seen.add($0, $1) }
        #expect(try String(contentsOf: destination, encoding: .utf8) == payload)
        let size = Int64(payload.utf8.count)
        #expect(seen.calls.last?.0 == size && seen.calls.last?.1 == size, "progress ends at the whole file")
        #expect(seen.calls.map(\.0) == seen.calls.map(\.0).sorted(), "progress never goes backwards")

        // Exporting again to the same place replaces the file (the save panel already asked).
        try await api.exportFinalCutPackage(projectId: "p1", sceneIds: ["sc1", "sc2"], to: destination) { _, _ in }
        #expect(try String(contentsOf: destination, encoding: .utf8) == payload)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["Paket.zip"], "nothing else is left beside it")
    }

    @Test func aRefusalLeavesNoFileAndSaysWhy() async throws {
        let dir = TestTemp.root.appendingPathComponent("flimmer-package-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("Paket.zip")
        try Data("den gamla".utf8).write(to: destination)

        for (status, body, expected) in [
            (413, #"{"error":"package_too_large","message":"too big"}"#, "för stort"),
            (403, #"{"error":"Not a project member"}"#, "behörighet"),
            (404, #"{"error":"Not found"}"#, "Uppdatera servern"),
            (500, #"{"error":"Internal server error"}"#, "Internal server error"),
        ] {
            let api = Self.api("package-\(status)") { _ in (status, body) }
            do {
                try await api.exportFinalCutPackage(projectId: "p1", sceneIds: nil, to: destination) { _, _ in }
                Issue.record("\(status) did not throw")
            } catch {
                #expect(error as? APIError == .server(status: status, message: status == 413 ? "package_too_large" : (try! JSONSerialization.jsonObject(with: Data(body.utf8)) as! [String: String])["error"]!))
                #expect(PackageExport.message(for: error).contains(expected), "\(status): \(PackageExport.message(for: error))")
            }
            #expect(try String(contentsOf: destination, encoding: .utf8) == "den gamla", "a failed export never touches the file that was there")
        }
        #expect(PackageExport.message(for: APIError.transport("nätet")).contains("Kunde inte nå servern"))
        #expect(PackageExport.message(for: CancellationError()) == "Exporten avbröts.")
    }

    @Test func theStateReadsAsProgress() {
        #expect(PackageExport.State.idle.status == nil && !PackageExport.State.idle.isExporting)
        #expect(PackageExport.State.exporting(fraction: nil, bytes: 0).status == "Servern packar tidslinjen och dess media…")
        #expect(PackageExport.State.exporting(fraction: 0.4251, bytes: 310_000_000).status == "Hämtar paketet… 42 % (310 MB)")
        #expect(PackageExport.State.exporting(fraction: nil, bytes: 2_500_000).status == "Hämtar paketet… 2,5 MB")
        #expect(PackageExport.State.exporting(fraction: 1, bytes: 9).isExporting)
        #expect(PackageExport.State.finished(URL(fileURLWithPath: "/tmp/Film – Final Cut-paket.zip")).status == "Paketet är sparat: Film – Final Cut-paket.zip")
        #expect(PackageExport.State.failed("Nej").status == "Nej")
    }

    /// The command's row in the app's catalogue (`WorkflowCommand`, which the menu bar, the
    /// Verktyg menu and the ⌘K palette are built from), read from the source: the app target has
    /// no unit tests of its own.
    @Test func theCommandsAreInTheCatalogueAndThePaletteFindsThem() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Sources")
        guard let catalogue = try? String(contentsOf: app.appendingPathComponent("Workflow/WorkflowCommands.swift"), encoding: .utf8),
              let menus = try? String(contentsOf: app.appendingPathComponent("Workflow/SparkCommands.swift"), encoding: .utf8),
              let screen = try? String(contentsOf: app.appendingPathComponent("Projects/ProjectScreen.swift"), encoding: .utf8) else { return }  // the package on its own

        func item(_ name: String) throws -> PaletteItem {
            // The title is the Swedish text of the command's key in the app's catalog.
            #expect(catalogue.contains("case .\(name): L(\"command.\(name)\")"))
            let strings = try FolderLanguageTests.catalog(.app).strings
            let title = try #require(FolderLanguageTests.variants(strings["command.\(name)"]?.localizations["sv"])[""])
            let words = try #require(catalogue.firstMatch(of: try Regex("case \\.\(name): \\[((?:\"[^\"]*\"[,\\s]*)+)\\]"))?.output[1].substring.map(String.init))
            let keywords = words.matches(of: /"([^"]*)"/).map { String($0.output.1) }
            #expect(CommandID(rawValue: name) != nil, "\(name) is a case of the registry (SparkKit CommandID)")
            return PaletteItem(id: "command.\(name)", kind: .action, title: title, subtitle: "", keywords: keywords, shortcut: nil, icon: "")
        }
        let package = try item("exportFinalCutPackage")
        #expect(!package.title.isEmpty)
        for query in ["final cut", "paket", "fcpxml", "exportera", "zip", "final cut-paket"] {
            #expect(CommandPalette.score(query, item: package) != nil, "the palette finds the package export by \"\(query)\"")
        }
        let others = [PaletteItem(id: "a", kind: .action, title: "Exportförinställningar och batchexport…", subtitle: "Produktion", keywords: ["export presets", "exportera"], shortcut: nil, icon: ""),
                      PaletteItem(id: "b", kind: .action, title: "Canvas", subtitle: "Vy", keywords: [], shortcut: nil, icon: "")]
        #expect(CommandPalette.rank(others + [package], query: "final cut").items.first?.id == "command.exportFinalCutPackage")

        let settings = try item("projectSettings")
        #expect(!settings.title.isEmpty)
        for query in ["bildfrekvens", "upplösning", "fps", "projektinställningar", "frame rate"] {
            #expect(CommandPalette.score(query, item: settings) != nil, "the palette finds the project settings by \"\(query)\"")
        }

        // The menu bar: Arkiv › Exportera › Final Cut-paket…, and the project screen runs both.
        #expect(menus.contains("CommandGroup(replacing: .importExport)") && menus.contains("Menu(L(\"commandGroup.export\"))")
                && menus.contains("projectItem(.exportFinalCutPackage)"))
        #expect(menus.contains("item(.projectSettings)"))
        #expect(screen.contains("case .exportFinalCutPackage: session.exportFinalCutPackage()"))
        #expect(screen.contains("case .projectSettings: showProjectSettings = true"))
    }
}
