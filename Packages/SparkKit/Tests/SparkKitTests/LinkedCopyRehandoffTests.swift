import AVFoundation
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

/// The same picture or clip handed to a sibling app AGAIN: the linked copy is not replaced.
///
/// Flimmer used to delete the copy and write it again at the same path. The sibling's bookmark
/// and file watcher then pointed at a file that was gone (Jämmer opened a second and a third
/// document). Now a copy whose content is already what would be written is not touched (same
/// inode, same dates), and one whose content must change is written in place (same inode), as
/// the series' shared rules says of the sibling's own saves. Never delete-then-create.
@Suite(.serialized, .temporaryFolders) struct LinkedCopyRehandoffTests {
    private func inode(_ file: URL) throws -> UInt64 {
        try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? UInt64)
    }
    private func modified(_ file: URL) throws -> Date {
        try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
    }
    /// A date long ago on the file: anything that writes it moves the date, however fast.
    private func age(_ file: URL) throws -> Date {
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        return try modified(file)
    }
    /// A folder of the test's own, made (removed by `.temporaryFolders`).
    private func made(_ name: String) throws -> URL {
        let url = TestTemp.folder(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// What the sibling does on ⌘S: writes into the same file.
    private func saveInPlace(_ data: Data, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: data)
    }

    @Test func theWriteKeepsTheFileWhenItCanAndWritesInPlaceWhenItMust() throws {
        let file = try made("rehandoff-write").appendingPathComponent("a.bin")
        let v1 = try ExternalEditLink.writeWorkingCopy(Data("one".utf8), to: file)
        #expect(v1 == .created)
        let node = try inode(file), old = try age(file)
        let v2 = try ExternalEditLink.writeWorkingCopy(Data("one".utf8), to: file)
        #expect(v2 == .unchanged)
        let v3 = try modified(file)
        let v4 = try inode(file)
        #expect(v4 == node && v3 == old)
        // Same size, other content: the hash decides.
        let v5 = try ExternalEditLink.writeWorkingCopy(Data("two".utf8), to: file)
        #expect(v5 == .rewrittenInPlace)
        let v6 = try modified(file)
        let v7 = try inode(file)
        #expect(v7 == node && v6 != old)
        let v8 = try Data(contentsOf: file)
        #expect(v8 == Data("two".utf8))
        // Shorter content leaves nothing of the longer one behind.
        let v9 = try ExternalEditLink.writeWorkingCopy(Data("a much longer content than before".utf8), to: file)
        #expect(v9 == .rewrittenInPlace)
        let v10 = try ExternalEditLink.writeWorkingCopy(Data("x".utf8), to: file)
        #expect(v10 == .rewrittenInPlace)
        let v11 = try inode(file)
        let v12 = try Data(contentsOf: file)
        #expect(v12 == Data("x".utf8) && v11 == node)
    }

    @Test func anUnchangedPictureHandedOverAgainIsTheSameFileUntouched() async throws {
        let root = try made("rehandoff-image")
        let store = LinkedEditStore(root: root.appendingPathComponent("edits"))
        let base = store.baseDirectory(for: .glimmer)
        let source = root.appendingPathComponent("picture.png")
        try encodedImage(.png, width: 40, height: 20, red: 0.2).write(to: source)

        let first = try await GlimmerEdit.prepareWorkingCopy(nodeId: "img", from: source, baseDirectory: base)
        try LinkedEditStore.begin(file: first, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", originalName: "picture")
        let node = try inode(first), old = try age(first)

        // The same picture again (Glimmer may still have the file open).
        let second = try await GlimmerEdit.prepareWorkingCopy(nodeId: "img", from: source, baseDirectory: base)
        try LinkedEditStore.begin(file: second, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", originalName: "picture")
        #expect(second.path == first.path, "the same path, not a folder beside it")
        let v13 = try inode(second)
        #expect(v13 == node, "the same file: not deleted and created")
        let v14 = try modified(second)
        #expect(v14 == old, "not written at all")
        #expect(LinkedEditStore.state(ofEntry: LinkedEditStore.entry(of: second)).state == .untouched)
        #expect(store.unreturned(projectId: "p").isEmpty)

        // The picture changed in Flimmer since (another version of the node): the same file,
        // written in place, and the record is of the new content.
        try encodedImage(.png, width: 40, height: 20, red: 0.9).write(to: source)
        let third = try await GlimmerEdit.prepareWorkingCopy(nodeId: "img", from: source, baseDirectory: base)
        try LinkedEditStore.begin(file: third, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", originalName: "picture")
        let v15 = try inode(third)
        #expect(third.path == first.path && v15 == node, "the same inode with the new content")
        let v16 = try Data(contentsOf: source)
        let v17 = try Data(contentsOf: third)
        #expect(v17 == v16)
        let v18 = try modified(third)
        #expect(v18 != old)
        #expect(LinkedEditStore.state(ofEntry: LinkedEditStore.entry(of: third)).state == .untouched)
        #expect(store.unreturned(projectId: "p").isEmpty)
    }

    /// The bookkeeping of work that never came back is as it was.
    @Test func workThatNeverCameBackIsStillKeptAndListed() async throws {
        let root = try made("rehandoff-unreturned")
        let store = LinkedEditStore(root: root.appendingPathComponent("edits"))
        let base = store.baseDirectory(for: .glimmer)
        let source = root.appendingPathComponent("picture.png")
        try encodedImage(.png, width: 40, height: 20, red: 0.2).write(to: source)
        let first = try await GlimmerEdit.prepareWorkingCopy(nodeId: "img", from: source, baseDirectory: base)
        try LinkedEditStore.begin(file: first, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", originalName: "picture")

        // Saved in Glimmer and uploaded by Flimmer: the copy holds nothing Flimmer lacks.
        let saved = try encodedImage(.png, width: 40, height: 20, red: 0.5)
        try saveInPlace(saved, to: first)
        LinkedEditStore.markUploaded(workingCopy: first, content: try .of(first))
        #expect(LinkedEditStore.state(ofEntry: LinkedEditStore.entry(of: first)).state == .returned)
        // The node now shows what was saved: handing it over again writes nothing.
        try saved.write(to: source)
        let node = try inode(first), old = try age(first)
        let again = try await GlimmerEdit.prepareWorkingCopy(nodeId: "img", from: source, baseDirectory: base)
        let v19 = try inode(again)
        let v20 = try modified(again)
        #expect(again.path == first.path && v19 == node && v20 == old)
        try LinkedEditStore.begin(file: again, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", originalName: "picture")
        #expect(store.unreturned(projectId: "p").isEmpty)

        // Saved in Glimmer after Flimmer's link ended: work that never came back.
        let lost = try encodedImage(.png, width: 40, height: 20, red: 0.7)
        try saveInPlace(lost, to: again)
        #expect(LinkedEditStore.state(ofEntry: LinkedEditStore.entry(of: again)).state == .unreturned)
        #expect(store.unreturned(projectId: "p").map(\.file.path) == [again.path])
        // A new hand-off never writes into it: it gets a folder beside it, and the list still has the work.
        let beside = try await GlimmerEdit.prepareWorkingCopy(nodeId: "img", from: source, baseDirectory: base)
        try LinkedEditStore.begin(file: beside, projectId: "p", editor: .glimmer, kind: .image, nodeId: "img", originalName: "picture")
        #expect(beside.path != again.path && beside.deletingLastPathComponent().lastPathComponent == "img-2")
        let v21 = try inode(again)
        let v22 = try Data(contentsOf: again)
        #expect(v22 == lost && v21 == node)
        #expect(store.unreturned(projectId: "p").map(\.file.path) == [again.path])
    }

    @Test func aClipHandedToJammerAgainIsTheSameFile() async throws {
        let root = try made("rehandoff-audio")
        let store = LinkedEditStore(root: root.appendingPathComponent("edits"))
        let base = store.baseDirectory(for: .jammer)
        let source = root.appendingPathComponent("3f2a.wav")
        try FileManager.default.moveItem(at: try toneFile("wav", in: root), to: source)

        let first = try await JammerEdit.prepareWorkingCopy(clipId: "clip", from: source, name: "Repliken", baseDirectory: base)
        try LinkedEditStore.begin(file: first, projectId: "p", editor: .jammer, kind: .audio, clipId: "clip", originalName: "Repliken")
        let node = try inode(first), old = try age(first)
        let second = try await JammerEdit.prepareWorkingCopy(clipId: "clip", from: source, name: "Repliken", baseDirectory: base)
        let v23 = try inode(second)
        let v24 = try modified(second)
        #expect(second.path == first.path && v23 == node && v24 == old)
        // Nothing but the copy is left in its folder (no scratch file of the check).
        let v25 = try FileManager.default.contentsOfDirectory(atPath: second.deletingLastPathComponent().path)
        #expect(v25 == [second.lastPathComponent])

        // The clip has another take now: the same file, the new sound.
        try FileManager.default.removeItem(at: source)
        try FileManager.default.moveItem(at: try toneFile("wav", seconds: 0.5, in: root), to: source)
        let third = try await JammerEdit.prepareWorkingCopy(clipId: "clip", from: source, name: "Repliken", baseDirectory: base)
        let v26 = try inode(third)
        let v27 = try modified(third)
        #expect(third.path == first.path && v26 == node && v27 != old)
        let v28 = try Data(contentsOf: source)
        let v29 = try Data(contentsOf: third)
        #expect(v29 == v28)
        #expect(LinkedAudioFile.decodes(third))

        // A source that cannot be read leaves the copy that was there exactly as it was.
        let before = try Data(contentsOf: third)
        try Data("not audio".utf8).write(to: source)
        await #expect(throws: (any Error).self) { try await JammerEdit.prepareWorkingCopy(clipId: "clip", from: source, name: "Repliken", baseDirectory: base) }
        let v30 = try inode(third)
        let v31 = try Data(contentsOf: third)
        #expect(v31 == before && v30 == node)
    }
}
