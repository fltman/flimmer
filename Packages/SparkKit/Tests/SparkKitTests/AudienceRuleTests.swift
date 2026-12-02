import Foundation
import Testing
@testable import SparkKit

/// The series' shared rules: what reaches an audience or a device needs a visible choice in the window, so an
/// agent never plays, records, goes full screen or opens a window on another screen (test
/// 21), and the agent API's commands come from the registry (test 12).
@MainActor
@Suite struct AudienceRuleTests {
    nonisolated static let forbidden = ["togglePlay(", "startPlayback(", "TimelinePlayback(", ".play()", "CanvasAudioPlayer", "AnimaticPlayback",
                            "lightboxNode", "toggleFullScreen", "NSScreen", "AVRoutePicker", "AVCaptureDevice", "AVAudioRecorder", ".inputNode"]
    nonisolated static let audience: Set<CommandID> = CommandRegistryTests.audience

    // 21
    @Test @concurrent nonisolated func nothingAnAgentRunsPlaysRecordsOrLeavesTheWindow() async throws {
        // The registry: what plays or reaches a device is the user's, never commands.run.
        for id in Self.audience { #expect(CommandRegistry.spec(id).agent == .none(.audience), "\(id)") }
        #expect(CommandRegistry.all.filter { $0.agent == .command }.allSatisfy { !Self.audience.contains($0.id) })
        // The agent's code never reaches a player, a recorder, full screen or another screen.
        var files = AppSource.swiftFiles(under: "App/Sources/Agent")
        files += AppSource.swiftFiles(under: "Packages/SparkKit/Sources/SparkKit/Agent")
        #expect(files.count > 10, "the agent's files are read")
        for path in files {
            let source = try AppSource.read(path)
            for word in Self.forbidden where source.contains(word) { Issue.record("\(path): \(word)") }
        }
        // No operation is named for it.
        for op in AgentOperations.all {
            #expect(!["play", "record", "present", "fullscreen", "airplay"].contains { op.name.lowercased().contains($0) }, "\(op.name)")
        }
        // The animatic sheet an agent may open does not play by itself.
        let animatic = try AppSource.read("App/Sources/AudioTools/AnimaticScreen.swift")
        for f in [".onAppear {", ".task(id: PrepareKey"] {
            let after = animatic.components(separatedBy: f).dropFirst().map { String($0.prefix(400)) }
            #expect(!after.isEmpty, "\(f) is still there to read")
            #expect(after.allSatisfy { !$0.contains("playback.play(") && !$0.contains("toggle()") }, "\(f)")
        }
        // The guide says so.
        #expect(AgentGuide.markdown(baseURL: "http://127.0.0.1:9002").contains("plays, records or opens a window on another screen for an agent"))
    }

    // 12
    @Test @concurrent nonisolated func commandsRunAsksTheRegistryAgain() async throws {
        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let run = try #require(AppSource.body(of: "private func runCommand", in: agent))
        #expect(run.contains("CommandRegistry.availability("), "a command that went off meanwhile says the registry's reason")
        #expect(!run.contains("available(command)"))
        let list = try #require(AppSource.body(of: "private func commands()", in: agent))
        #expect(list.contains("row[\"reason\"]") && list.contains("apiText") && list.contains("reasonCode"))
        let policy = try AppSource.read("App/Sources/Agent/AgentCommandPolicy.swift")
        #expect(policy.contains("switch command.spec.agent"), "the policy reads the registry")
        #expect(!policy.contains("case .voiceover"), "no list of its own")
        // The eight sheets are opened for an agent now; the packages name their operations.
        for id: CommandID in [.history, .voiceover, .radioPlay, .scriptToAnimatic, .suggestions, .changes, .chainOfTitle, .world3D] {
            #expect(CommandRegistry.spec(id).agent == .command, "\(id)")
        }
        #expect(CommandRegistry.spec(.exportProjectPackage).agent == .operation("project.exportPackage"))
        #expect(CommandRegistry.spec(.importProjectPackage).agent == .operation("project.importPackage"))
        #expect(CommandRegistry.spec(.commandPalette).agent == .none(.view))
    }
}
