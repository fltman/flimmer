import Foundation
import Testing

/// Flimmer never brings another app forward by itself (point 5
/// animatic export called `activateFileViewerSelecting` when it was done and activated Finder,
/// and the storyboard PDF opened itself in the default app). A finished export is said with
/// Visa i Finder / Show in Finder (`ExportedFileNotice`), and Finder opens only on that press.
///
/// This reads the source of the app and of SparkKit: every call that activates another app
/// (`activateFileViewerSelecting`, `NSWorkspace.shared.open`, `openApplication`, `selectFile`,
/// `activates = true`, `NSRunningApplication….activate`) must say on its line or up to four lines
/// above that it runs on the user's press (`activation:`), and only in the files listed here, each
/// of which was checked to call it from a button or a menu item.
@Suite struct DirectActivationTests {
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()  // Tests/SparkKitTests → SparkKit
        .deletingLastPathComponent().deletingLastPathComponent()                               // Packages → repo

    /// The files that may activate another app, on the user's press, and why.
    static let allowed: [String: String] = [
        "App/Sources/Support/ExportedFileNotice.swift": "Visa i Finder after an export",
        "App/Sources/Projects/ProjectPackageViews.swift": "Visa i Finder after a project package export",
        "App/Sources/Timeline/PackageExportJob.swift": "Visa i Finder after a Final Cut package export",
        "App/Sources/ProductionTools/UnreturnedEdits.swift": "Visa i Finder in the list of unreturned edits",
        "App/Sources/ProductionTools/PhotoshopLinkController.swift": "Redigera i Photoshop",
        "App/Sources/ProductionTools/SiblingEditController.swift": "Redigera i Glimmer",
        "App/Sources/Timeline/JammerEditController.swift": "Redigera i Jämmer",
        "App/Sources/Siblings/SiblingAssistant.swift": "Starta Glimmer/Jämmer",
        "App/Sources/Session/LocalModeViews.swift": "Visa mappen (local mode)",
        "App/Sources/Workflow/CommandCenter.swift": "Hjälp › Flimmers manual (the browser, on the menu item or ⌘K's row)",
    ]

    static let patterns = [
        "activateFileViewerSelecting", "NSWorkspace.shared.open(", "openApplication(", "selectFile(",
        "activates = true", ".activate(options", "launchApplication(",
    ]

    static func swiftFiles() -> [String] {
        (SourceCorpus.files(under: "App/Sources") + SourceCorpus.files(under: "Packages/SparkKit/Sources")).sorted()
    }

    struct Hit: CustomStringConvertible { let file: String; let line: Int; let text: String; var description: String { "\(file):\(line): \(text)" } }

    static func hits() throws -> [(hit: Hit, marked: Bool)] {
        var result: [(Hit, Bool)] = []
        for file in swiftFiles() {
            let lines = try SourceCorpus.text(file).components(separatedBy: "\n")
            for (i, line) in lines.enumerated() {
                let code = line.components(separatedBy: "//").first ?? line
                guard patterns.contains(where: { code.contains($0) }) else { continue }
                let marked = lines[max(0, i - 4)...i].contains { $0.contains("activation:") }
                result.append((Hit(file: file, line: i + 1, text: line.trimmingCharacters(in: .whitespaces)), marked))
            }
        }
        return result
    }

    @Test func everyActivationIsOnTheUsersPressInAListedFile() throws {
        #expect(Self.swiftFiles().count > 100, "the source was found")
        let hits = try Self.hits()
        for (hit, marked) in hits {
            #expect(Self.allowed[hit.file] != nil, "a direct activation outside the listed files: \(hit)")
            #expect(marked, "an activation without `activation:` (the user's press): \(hit)")
        }
        #expect(!hits.isEmpty)
    }

    @Test func noExportOpensFinderOrAnotherAppByItself() throws {
        let hits = try Self.hits().map(\.hit)
        for file in ["App/Sources/AudioTools/AnimaticScreen.swift", "App/Sources/Creative/TeamChatPanel.swift"] {
            #expect(!hits.contains { $0.file == file }, "\(file) activates another app: \(hits.filter { $0.file == file })")
        }
        // The notice's button is the only way to Finder after these exports.
        let animatic = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/AudioTools/AnimaticScreen.swift"), encoding: .utf8)
        let pdf = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/Creative/TeamChatPanel.swift"), encoding: .utf8)
        #expect(animatic.contains("ExportedFileNotice(file:") && pdf.contains("ExportedFileNotice(file:"))
        let notice = try String(contentsOf: Self.repo.appendingPathComponent("App/Sources/Support/ExportedFileNotice.swift"), encoding: .utf8)
        #expect(notice.contains("Button(L(\"export.showInFinder\"))"))
    }
}
