import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

/// What the working copy handed to Glimmer is called (before the product films).
///
/// The copy was named after the server's file in the node's URL, which for an upload is an id:
/// Glimmer's title bar and its "Saved … for Flimmer" said "35a1c3fc-….png". It is named after
/// the node now (`CanvasNode.linkedEditFileStem`: its label, else the name the file came with,
/// else its prompt, else "bild"), made safe for the file system, and unique among the copies
/// in the editor's hand-off folder. The way back does not read the name: the link and the
/// record carry the node's id (`ExternalEditLink`, `LinkedEditStore.begin`).
@MainActor
@Suite(.serialized, .temporaryFolders, .swedish) struct LinkedEditCopyNameTests {
    private func node(_ data: [String: JSONValue], id: String = "n") -> CanvasNode {
        CanvasNode(id: id, type: .image, x: 0, y: 0, width: 300, height: 300, data: data)
    }

    /// A picture on disk to hand over, at a URL named like the server's upload.
    private func source(in root: URL, red: CGFloat = 0.2) throws -> URL {
        let url = root.appendingPathComponent("35a1c3fc-9d1e-4b7a-8f5e-0c2d4e6f8a90.png")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encodedImage(.png, width: 40, height: 20, red: red).write(to: url)
        return url
    }

    @Test func theStemIsTheNodesTitleOrFileNameNeverTheUploadId() {
        #expect(node(["label": "Isbiten", "filename": "06b-ice-cube.png"]).linkedEditFileStem == "Isbiten", "the title first")
        #expect(node(["filename": "06b-ice-cube.png"]).linkedEditFileStem == "06b-ice-cube", "the file name, without its extension")
        #expect(node(["originalName": "IMG_0042.jpeg", "filename": "x.png"]).linkedEditFileStem == "IMG_0042")
        // Without a title or a file name: a generated picture's prompt, on one line.
        #expect(node(["url": "/uploads/generated/35a1c3fc.png", "prompt": "En isbit\npå ett bord "]).linkedEditFileStem == "En isbit på ett bord")
        // Without anything: "bild", never the id in the URL.
        #expect(node(["url": "/uploads/user/35a1c3fc-9d1e.png"]).linkedEditFileStem == "bild")
        #expect(node(["label": "  ", "prompt": ""]).linkedEditFileStem == "bild")
    }

    @Test func theCopyIsCalledAfterTheNode() async throws {
        let root = TestTemp.folder("copy-name")
        let base = LinkedEditStore(root: root.appendingPathComponent("edits")).baseDirectory(for: .glimmer)
        let src = try source(in: root.appendingPathComponent("server"))

        let titled = try await GlimmerEdit.prepareWorkingCopy(nodeId: "a", from: src, name: node(["filename": "06b-ice-cube.png"]).linkedEditFileStem,
                                                              baseDirectory: base)
        #expect(titled.lastPathComponent == "06b-ice-cube.png")
        let untitled = try await GlimmerEdit.prepareWorkingCopy(nodeId: "b", from: src, name: node(["url": "/uploads/x.png"]).linkedEditFileStem,
                                                                baseDirectory: base)
        #expect(untitled.lastPathComponent == "bild.png")
        // Without a name (as before, and as Photoshop's copies still are): the URL's.
        let bare = try await GlimmerEdit.prepareWorkingCopy(nodeId: "c", from: src, baseDirectory: base)
        #expect(bare.lastPathComponent == src.lastPathComponent)
    }

    @Test func unsafeCharactersAreReplaced() async throws {
        let root = TestTemp.folder("copy-name-unsafe")
        let base = LinkedEditStore(root: root.appendingPathComponent("edits")).baseDirectory(for: .glimmer)
        let src = try source(in: root.appendingPathComponent("server"))

        let slashes = try await GlimmerEdit.prepareWorkingCopy(nodeId: "a", from: src, name: #"Scen 3/4: "is"\bit"#, baseDirectory: base)
        #expect(slashes.lastPathComponent == "Scen 3-4- -is--bit.png")
        #expect(slashes.deletingLastPathComponent().deletingLastPathComponent() == base, "in the node's own folder, not a folder the name made")
        let hidden = try await GlimmerEdit.prepareWorkingCopy(nodeId: "b", from: src, name: ".dold", baseDirectory: base)
        #expect(hidden.lastPathComponent == "bild.png", "never a hidden file")
        let long = try await GlimmerEdit.prepareWorkingCopy(nodeId: "c", from: src, name: String(repeating: "å", count: 200), baseDirectory: base)
        #expect(long.deletingPathExtension().lastPathComponent == String(repeating: "å", count: 80))
        let lines = try await GlimmerEdit.prepareWorkingCopy(nodeId: "d", from: src, name: "rad ett\trad två", baseDirectory: base)
        #expect(lines.lastPathComponent == "rad ett-rad två.png")
    }

    @Test func aSecondPictureOfTheSameNameGetsANumberAndKeepsIt() async throws {
        let root = TestTemp.folder("copy-name-collision")
        let base = LinkedEditStore(root: root.appendingPathComponent("edits")).baseDirectory(for: .glimmer)
        let src = try source(in: root.appendingPathComponent("server"))
        let name = node(["filename": "06b-ice-cube.png"]).linkedEditFileStem

        let first = try await GlimmerEdit.prepareWorkingCopy(nodeId: "a", from: src, name: name, baseDirectory: base)
        let second = try await GlimmerEdit.prepareWorkingCopy(nodeId: "b", from: src, name: name, baseDirectory: base)
        let third = try await GlimmerEdit.prepareWorkingCopy(nodeId: "c", from: src, name: name, baseDirectory: base)
        #expect(first.lastPathComponent == "06b-ice-cube.png")
        #expect(second.lastPathComponent == "06b-ice-cube 2.png")
        #expect(third.lastPathComponent == "06b-ice-cube 3.png")
        // Letter case aside: the other app's windows would still look alike.
        let shouted = try await GlimmerEdit.prepareWorkingCopy(nodeId: "d", from: src, name: "06B-ICE-CUBE", baseDirectory: base)
        #expect(shouted.lastPathComponent == "06B-ICE-CUBE 4.png")

        // The same node handed over again keeps its file, also once the copy that made it "2" is gone.
        let again = try await GlimmerEdit.prepareWorkingCopy(nodeId: "b", from: src, name: name, baseDirectory: base)
        #expect(again == second)
        LinkedEditStore.remove(entry: LinkedEditStore.entry(of: first))
        let afterFirstWent = try await GlimmerEdit.prepareWorkingCopy(nodeId: "b", from: src, name: name, baseDirectory: base)
        #expect(afterFirstWent == second, "Glimmer's bookmark points at that file")
        // A new picture of the name takes the free one.
        let fresh = try await GlimmerEdit.prepareWorkingCopy(nodeId: "e", from: src, name: name, baseDirectory: base)
        #expect(fresh.lastPathComponent == "06b-ice-cube.png")
        // Another format is another file name: no number.
        let jpeg = LinkedEditStore.entry(of: try ExternalEditLink.workingCopyLocation(
            nodeId: "f", source: src, fileExtension: "jpg", base: base, name: name))
        #expect(try FileManager.default.contentsOfDirectory(atPath: jpeg.path).isEmpty)
        #expect(ExternalEditLink.uniqueName(name, fileExtension: "jpg", entry: jpeg, base: base) == name)
    }

    /// The way back finds the node by its id, whatever the copy is called: the list of edits that
    /// did not come back, and "Hämta in", which puts the version on that node.
    @Test func theRoundTripStillFindsTheNode() async throws {
        let root = TestTemp.folder("copy-name-return")
        let store = LinkedEditStore(root: root.appendingPathComponent("edits"))
        let base = store.baseDirectory(for: .glimmer)
        let src = try source(in: root.appendingPathComponent("server"))
        let original = "/uploads/user/35a1c3fc-9d1e-4b7a-8f5e-0c2d4e6f8a90.png"
        let other = node(["url": "/uploads/user/other.png", "filename": "06b-ice-cube.png", "assetId": "B"], id: "other")
        let picture = node(["url": .string(original), "filename": "06b-ice-cube.png", "assetId": "A"], id: "img")

        // Another picture of the same name is handed over first: this one is "06b-ice-cube 2".
        _ = try await GlimmerEdit.prepareWorkingCopy(nodeId: other.id, from: src, name: other.linkedEditFileStem, baseDirectory: base)
        let file = try await GlimmerEdit.prepareWorkingCopy(nodeId: picture.id, from: src, name: picture.linkedEditFileStem, baseDirectory: base)
        #expect(file.lastPathComponent == "06b-ice-cube 2.png")
        try LinkedEditStore.begin(file: file, projectId: "p", editor: .glimmer, kind: .image, nodeId: picture.id, assetId: "A",
                                  originalName: picture.linkedEditName(workingCopy: file), originalPixelSize: CGSize(width: 40, height: 20))
        // Saved in Glimmer after Flimmer had quit: in place, like Glimmer's ⌘S.
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: try encodedImage(.png, width: 40, height: 20, red: 0.9))
        try handle.close()

        let edit = try #require(store.unreturned(projectId: "p").first)
        #expect(edit.record.nodeId == "img" && edit.record.assetId == "A" && edit.file.path == file.path)
        #expect(edit.record.originalName == "06b-ice-cube", "the list calls it after the picture, without the number")

        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        let canvas = CanvasModel(nodes: [other, picture])
        let versions = try await UnreturnedEditReturn.image(edit, api: server.api("copy-name-return"), canvas: canvas, workspaceId: "w", projectId: "p")
        #expect(versions.assetId == "A" && versions.versions == 1)
        #expect(canvas.nodesByID["img"]?.url == "/uploads/user/upload-1.png", "the version is on the picture that was handed over")
        #expect(canvas.nodesByID["other"]?.url == "/uploads/user/other.png", "and not on the other one of the same name")
    }

    /// The app hands Glimmer the node's name (read from its sources: the app target has no unit tests).
    @Test @concurrent nonisolated func theAppPassesTheNodesName() async throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Sources")
        guard let controller = try? String(contentsOf: app.appendingPathComponent("ProductionTools/SiblingEditController.swift"), encoding: .utf8)
        else { return }   // the package on its own
        #expect(controller.contains("name = node.linkedEditFileStem"))
        #expect(controller.contains("try await app.prepareWorkingCopy(nodeId, source, name)"))
        #expect(controller.contains("GlimmerEdit.prepareWorkingCopy(nodeId: nodeId, from: url, name: name)"))
    }
}
