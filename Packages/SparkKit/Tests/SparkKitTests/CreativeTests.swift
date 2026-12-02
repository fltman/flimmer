import Foundation
import Testing
@testable import SparkKit

@Suite struct CreativeDecodingTests {
    @Test func tiptapJSONBecomesBlocks() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        {"type":"doc","content":[
          {"type":"sceneHeading","attrs":{"intExt":"INT","location":null},"content":[{"type":"text","text":"INT. KÖK - NATT"}]},
          {"type":"action","content":[{"type":"text","text":"Anna står vid "},{"type":"text","text":"fönstret","marks":[{"type":"bold"}]},{"type":"hardBreak"},{"type":"text","text":"Regn."}]},
          {"type":"character","content":[{"type":"text","text":"ANNA"}]},
          {"type":"dialogue"}
        ]}
        """#.utf8))
        let blocks = try #require(ScreenplayJSON.blocks(from: json))
        #expect(blocks.map(\.element) == [.sceneHeading, .action, .character, .dialogue])
        #expect(blocks[1].text == "Anna står vid fönstret\nRegn.")
        #expect(blocks[0].attrs["intExt"] == .string("INT") && blocks[0].attrs["location"] == nil)
        #expect(blocks[3].text.isEmpty)
    }

    @Test func versionWithoutJSONFallsBackToLines() {
        let v = ScriptVersionContent(content: "Rad ett\n\nRad två", screenplayJson: nil)
        #expect(v.blocks.map(\.text) == ["Rad ett", "Rad två"])
    }

    @Test func lineDiffIsNotIndexBased() {
        let diff = ScriptLineDiff(old: ["A", "B", "C"], new: ["A", "Ny", "B", "C"])
        #expect(diff.lines.map(\.kind) == [.unchanged, .added, .unchanged, .unchanged])
        #expect(diff.added == 1 && diff.removed == 0)
        let changed = ScriptLineDiff(old: ["A", "B"], new: ["A", "X"])
        #expect(changed.removed == 1 && changed.added == 1)
    }

    @Test func chatMessageAcceptsBothShapes() throws {
        let flat = #"{"id":"1","projectId":"p","userId":"u","content":"hej","isAlert":false,"createdAt":"2026-11-13T10:00:00.000Z","userName":"Alice","userAvatar":null}"#
        let nested = #"{"id":"2","projectId":"p","userId":"u","content":"STOPP","isAlert":true,"createdAt":"2026-11-13T10:00:00.000Z","user":{"id":"u","name":"Bob","avatarUrl":"/a.png"}}"#
        let a = try APIClient.decoder.decode(TeamChatMessage.self, from: Data(flat.utf8))
        let b = try APIClient.decoder.decode(TeamChatMessage.self, from: Data(nested.utf8))
        #expect(a.userName == "Alice" && !a.isAlert)
        #expect(b.userName == "Bob" && b.userAvatar == "/a.png" && b.isAlert)
    }

    @Test func copilotActionsDecodeAndFlagPaid() throws {
        let json = #"[{"type":"generate_image","prompt":"en röd dörr"},{"type":"create_scene","name":"Final"},{"type":"add_sticky_note","text":"Kom ihåg","color":"pink"},{"type":"auto_layout","layout":"grid"}]"#
        let actions = try JSONDecoder().decode([CopilotAction].self, from: Data(json.utf8))
        #expect(actions[0] == .generateImage(prompt: "en röd dörr") && actions[0].isPaid)
        #expect(actions[1] == .createScene(name: "Final") && !actions[1].isPaid)
        #expect(actions[2] == .addStickyNote(text: "Kom ihåg", color: "pink"))
        #expect(actions[3] == .autoLayout(layout: "grid") && !actions[3].isSupported)
    }

    @Test func notificationAndChatEventsDecode() {
        let n = #"{"type":"notification:new","payload":{"id":"n1","userId":"u","workspaceId":"w","type":"mention","title":"Alice nämnde dig","message":"@bob","read":false,"createdAt":"2026-11-13T10:00:00.000Z"},"timestamp":"x"}"#
        guard case .notification(let note)? = EventSocket.decode(Data(n.utf8)) else { Issue.record("no notification"); return }
        #expect(note.title == "Alice nämnde dig" && note.icon == "at")
        let c = #"{"type":"chat:alert","payload":{"id":"1","projectId":"p","userId":"u","content":"Tystnad!","isAlert":true,"createdAt":"2026-11-13T10:00:00.000Z","user":{"name":"Alice"}}}"#
        guard case .teamChat(let msg)? = EventSocket.decode(Data(c.utf8)) else { Issue.record("no chat"); return }
        #expect(msg.isAlert && msg.content == "Tystnad!")
    }

    @MainActor @Test func screenplayReplaceAllIsANamedReplacement() async {
        let session = ScreenplaySession(transport: FakeScreenplayServer([]))
        let before = session.remoteRevision
        session.replaceAll(with: [ScreenplayBlock(type: .action, text: "Ny text")], name: "Återställ version")
        // The editor puts it in as one step of its history, instead of reloading.
        #expect(session.blocks.map(\.text) == ["Ny text"] && session.remoteRevision == before)
        let first = session.replacement?.id
        #expect(first != nil && session.replacement?.name == "Återställ version")
        session.replaceAll(with: [ScreenplayBlock(type: .action, text: "Ny text")], name: "Återställ version")
        #expect(session.replacement?.id == first) // no-op when unchanged
    }

    @MainActor @Test func replaceAllIsOneUndoStep() {
        let a = CanvasNode(type: .stickyNote, x: 0, y: 0, width: 10, height: 10, data: [:])
        let b = CanvasNode(type: .stickyNote, x: 5, y: 5, width: 10, height: 10, data: [:])
        let c = CanvasNode(type: .image, x: 9, y: 9, width: 10, height: 10, data: [:])
        let model = CanvasModel(nodes: [a, b])
        model.replaceAll(with: [c])
        #expect(Set(model.nodesByID.keys) == [c.id])
        model.undo()
        #expect(Set(model.nodesByID.keys) == [a.id, b.id])
    }
}

/// Phase 4 endpoints against a real server (free endpoints only; no copilot chat or mood analysis).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARK_LIVE_URL"] != nil))
struct LiveCreativeTests {
    @Test func versionsSearchLookDevAndChat() async throws {
        let env = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: URL(string: env["SPARK_LIVE_URL"]!)!, tokenStore: MemoryTokenStore())
        _ = try await api.login(email: env["SPARK_LIVE_EMAIL"]!, password: env["SPARK_LIVE_PASSWORD"]!)
        let workspace = try #require(try await api.workspaces().first)
        let project = try await api.createProject(in: workspace.id, name: "Live creative test")
        let story = try await api.createStory(projectId: project.id, name: "S")
        let scene = try await api.createScene(storyId: story.id, name: "Sc")
        let shot = try await api.createShot(sceneId: scene.id, name: "Shot 1")

        // Snapshots
        let snap = try await api.createSnapshot(projectId: project.id, name: "Första")
        #expect(try await api.snapshots(projectId: project.id).contains { $0.id == snap.id && !$0.isAutomatic })
        try await api.setAutoSnapshotInterval(projectId: project.id, minutes: 60)
        #expect(try await api.autoSnapshotInterval(projectId: project.id) == 60)
        try await api.setAutoSnapshotInterval(projectId: project.id, minutes: 0)
        try await api.restoreSnapshot(projectId: project.id, snapshotId: snap.id)
        try await api.deleteSnapshot(projectId: project.id, snapshotId: snap.id)

        // Canvas versions
        let note = CanvasNode(type: .stickyNote, x: 1, y: 2, width: 200, height: 150, data: ["text": "v1", "color": "yellow"])
        try await api.saveCanvasVersion(sceneId: scene.id, name: "V1", nodes: [note])
        let versions = try await api.canvasVersions(sceneId: scene.id)
        let v = try #require(versions.first)
        #expect(v.name == "V1" && v.nodeCount == 1)
        let full = try await api.canvasVersion(sceneId: scene.id, versionId: v.id)
        #expect(full.nodes.first?.id == note.id && full.nodes.first?.data["text"] == "v1")
        try await api.deleteCanvasVersion(sceneId: scene.id, versionId: v.id)

        // Script versions
        let script = try await api.createScript(projectId: project.id, name: "Pilot")
        let sv = try await api.saveScriptVersion(scriptId: script.id, label: "Utkast 1")
        #expect(try await api.scriptVersions(scriptId: script.id).contains { $0.id == sv.id && $0.label == "Utkast 1" })
        _ = try await api.scriptVersionContent(scriptId: script.id, versionId: sv.id)

        // Upload → search → tags → palette → mood board → pins
        let png = try makePNG(width: 64, height: 36)
        defer { try? FileManager.default.removeItem(at: png) }
        let uploaded = try await api.upload(files: [png], workspaceId: workspace.id, projectId: project.id)
        let asset = try await api.lookupAsset(url: uploaded[0].url)
        let tag = "e2e-\(UUID().uuidString.prefix(6).lowercased())"
        #expect(try await api.addTags(assetId: asset.id, [tag, "Natt"]).contains("natt"))
        let hits = try await api.searchAssets(workspaceId: workspace.id, AssetSearchQuery(tags: [tag]))
        #expect(hits.data.map(\.id) == [asset.id] && hits.data[0].tags.contains(tag))
        #expect(try await api.workspaceTags(workspaceId: workspace.id).contains { $0.name == tag })
        #expect(try await api.removeTag(assetId: asset.id, tag).contains(tag) == false)

        let colors = try await api.extractPalette(imageURL: uploaded[0].url, colors: 3)
        #expect(!colors.isEmpty && colors[0].hex.hasPrefix("#"))
        let suggestions = try await api.suggestPalettes(mood: "noir")
        #expect(!suggestions.isEmpty)
        let palette = try await api.savePalette(projectId: project.id, name: "Natt", colors: colors.map(\.hex), type: "extracted")
        #expect(try await api.palettes(projectId: project.id).contains { $0.id == palette.id })
        try await api.deletePalette(projectId: project.id, id: palette.id)

        let board = try await api.createMoodBoard(projectId: project.id, name: "Ton", imageAssetIds: [asset.id])
        #expect(board.imageAssetIds == [asset.id] && board.analysisStatus == "pending")
        let edited = try await api.updateMoodBoard(board.id, editedDescription: "Kallt blått ljus, regn")
        #expect(edited.description == "Kallt blått ljus, regn")
        let style = try await api.createStyleReference(fromMoodBoard: board.id)
        #expect(style.promptFragment == "Kallt blått ljus, regn" && !style.isActive)
        #expect(try await api.updateStyleReference(style.id, isActive: true).isActive)
        #expect(try await api.styleReferences(projectId: project.id).first { $0.id == style.id }?.isActive == true)
        try await api.deleteStyleReference(style.id)
        try await api.deleteMoodBoard(board.id)

        let pinNote = try await api.addReferencePin(shotId: shot.id, type: .note, title: "Ljus", url: nil, description: "Hårt motljus")
        let pinURL = try await api.addReferencePin(shotId: shot.id, type: .url, title: "Ref", url: "https://example.com/ref", description: nil)
        let reordered = try await api.reorderReferencePins(shotId: shot.id, ids: [pinURL.id, pinNote.id])
        #expect(reordered.map(\.id) == [pinURL.id, pinNote.id])
        try await api.deleteReferencePin(shotId: shot.id, id: pinNote.id)
        #expect(try await api.referencePins(shotId: shot.id).map(\.id) == [pinURL.id])

        // Storyboard PDF, notifications, team chat, copilot history (all free)
        let pdf = try await api.storyboardPDF(projectId: project.id, title: "Test", includeDialogue: true,
                                              includeShotDetails: true, columns: 2, sceneIds: nil)
        #expect(pdf.data.prefix(4) == Data("%PDF".utf8) && pdf.skippedPictures == 0)
        _ = try await api.notifications(workspaceId: workspace.id)
        try await api.markAllNotificationsRead(workspaceId: workspace.id)
        let sent = try await api.sendTeamChat(projectId: project.id, content: "Hej teamet")
        #expect(try await api.teamChat(projectId: project.id).contains { $0.id == sent.id && $0.content == "Hej teamet" })
        _ = try await api.copilotHistory(projectId: project.id)
    }
}
