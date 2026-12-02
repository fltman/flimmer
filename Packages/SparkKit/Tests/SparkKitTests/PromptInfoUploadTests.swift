import Foundation
import Testing
@testable import SparkKit

/// "Promptinformation" on an uploaded picture (the product films' "what chafes", FL-E; block
/// naming): the panel showed an empty prompt ("Ingen prompt sparad", Återanvänd prompt greyed),
/// "AI-modell: Okänd" and an Arbetsflöde tab of empty steps for a file nobody generated. Now an
/// upload has only Detaljer, which says plainly that the file was uploaded and not made with AI,
/// with its picture, size, type and the AI description; the prompt, the model and the workflow
/// are shown only for a generated picture.
@Suite struct PromptInfoUploadTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func node(_ data: [String: JSONValue], type: CanvasNode.Kind = .image) -> CanvasNode {
        CanvasNode(id: "n", type: type, x: 0, y: 0, width: 300, height: 200, data: data)
    }

    @Test func anUploadHasOnlyTheDetailsTab() {
        let upload = PromptInfo(node: Self.node(["url": "/uploads/a.png", "filename": "a.png"]))
        #expect(upload.tabs == [.details])
        let film = PromptInfo(node: Self.node(["url": "/uploads/v.mp4", "filename": "v.mp4", "duration": 3, "generationId": ""], type: .video))
        #expect(film.tabs == [.details])
        // A generated picture keeps its tabs: Ursprung only with a generation on the server.
        #expect(PromptInfo(node: Self.node(["prompt": "en katt", "model": "flux"])).tabs == [.details, .workflow])
        #expect(PromptInfo(node: Self.node(["prompt": "en katt", "generationId": "g-1"])).tabs == [.details, .workflow, .provenance])
        #expect(PromptInfo(node: Self.node(["model": "flux"])).tabs == [.details, .workflow], "a model alone is generation data")
    }

    /// The source of the panel, outside comments.
    static func panel() throws -> String {
        let source = try String(contentsOf: repo.appendingPathComponent("App/Sources/Canvas/PromptInfoPanel.swift"), encoding: .utf8)
        return source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    }

    static func part(_ source: String, from start: String, to end: String) throws -> String {
        let a = try #require(source.range(of: start), "\(start)")
        let b = try #require(source.range(of: end, range: a.upperBound..<source.endIndex), "\(end)")
        return String(source[a.lowerBound..<b.lowerBound])
    }

    @Test func thePanelShowsNoEmptyPromptOrModelForAnUpload() throws {
        let source = try Self.panel()
        #expect(source.contains("private var tabs: [Tab] { info.tabs }"), "the tabs are PromptInfo's")
        #expect(source.contains("if tabs.count > 1 {"), "one tab needs no tab bar")
        let details = try Self.part(source, from: "@ViewBuilder private var details: some View {", to: "@ViewBuilder private func generation(")
        // The upload's line, and the prompt only in the generated branch.
        let branch = try Self.part(details, from: "if !info.hasGenerationData {", to: "analysisSection")
        #expect(branch.contains("L(\"promptInfo.uploaded\", info.filename)") && branch.contains("} else {\n            generation(info)\n        }"))
        #expect(!details.contains("promptInfo.prompt") && !details.contains("promptInfo.noPromptSaved") && !details.contains("promptInfo.reuse"),
                "the prompt section is in generation(_:), not shown for an upload")
        #expect(details.contains("if info.hasGenerationData { field(L(\"promptInfo.model\")"), "no \"AI-modell: Okänd\" for an upload")
        let generation = try Self.part(source, from: "@ViewBuilder private func generation(", to: "@ViewBuilder private var analysisSection")
        #expect(generation.contains("section(L(\"promptInfo.prompt\"))") && generation.contains("promptInfo.reuse"))
        // The analysis and the file's own details stay for an upload.
        #expect(details.contains("analysisSection") && details.contains("field(L(\"common.type\")"))
    }

    @Test func theUploadLineSaysItPlainlyInBothLanguages() throws {
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.repo.appendingPathComponent("App/Resources/Localizable.xcstrings"))) as? [String: Any]
        let entry = try #require((catalog?["strings"] as? [String: Any])?["promptInfo.uploaded"] as? [String: Any])
        func value(_ language: String) -> String {
            (((entry["localizations"] as? [String: Any])?[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
        }
        #expect(value("sv") == "%@ laddades upp och gjordes inte med AI, så det finns ingen prompt eller modell att visa.")
        #expect(value("en") == "%@ was uploaded, not made with AI, so there is no prompt or model to show.")
    }
}
