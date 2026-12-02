import Foundation
import Testing
@testable import SparkKit

/// The timeline's undo copies leave nothing behind when they do not become part of an undo
/// step, and neither does a download that was no good.
@Suite(.temporaryFolders) struct TimelineUndoCopyTests {
    private static func entries(_ folder: URL) -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    /// A file as `URLSession.download` hands one over: in a folder of its own, named by the session.
    private static func downloaded(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("CFNetworkDownload_\(UUID().uuidString.prefix(6)).tmp")
        try Data("RIFF".utf8).write(to: file)
        return file
    }

    private static func response(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: URL(string: "http://server.test/uploads/a.wav")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    @Test func aGoodDownloadBecomesTheCopyAndItsTemporaryFileIsGone() async throws {
        let (session, root) = (TestTemp.folder("undo-session"), TestTemp.folder("undo-root"))
        let temporary = try Self.downloaded(in: session)
        let copy = await TimelineUndoCopy.download(URL(string: "http://server.test/uploads/a.wav")!, named: "Röst: tagning/1.wav", in: root) { _ in
            (temporary, Self.response(200))
        }
        let file = try #require(copy)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(file.pathExtension == "wav")
        #expect(file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == TimelineUndoCopy.folderName)
        #expect(Self.entries(session).isEmpty, "the download's own file was moved, not copied")
        // Discarding the copy removes its folder too.
        TimelineUndoCopy.discard(file)
        #expect(Self.entries(root) == [TimelineUndoCopy.folderName])
    }

    @Test(arguments: [404, 500, 302])
    func aDownloadTheServerRefusedLeavesNothing(status: Int) async throws {
        let (session, root) = (TestTemp.folder("undo-session"), TestTemp.folder("undo-root"))
        let temporary = try Self.downloaded(in: session)
        let copy = await TimelineUndoCopy.download(URL(string: "http://server.test/uploads/a.wav")!, named: "a.wav", in: root) { _ in
            (temporary, Self.response(status))
        }
        #expect(copy == nil)
        #expect(Self.entries(session).isEmpty, "the session's temporary file (the server's error page) is removed")
        #expect(Self.entries(root).isEmpty, "and no copy or folder was made")
    }

    @Test func aDownloadThatFailsLeavesNothing() async {
        let root = TestTemp.folder("undo-root")
        let copy = await TimelineUndoCopy.download(URL(string: "http://server.test/uploads/a.wav")!, named: "a.wav", in: root) { _ in
            throw URLError(.networkConnectionLost)
        }
        #expect(copy == nil)
        #expect(Self.entries(root).isEmpty)
    }

    @Test func aCopyThatCannotBeMadeLeavesNoFolderAndNoTemporaryFile() async throws {
        let (session, root) = (TestTemp.folder("undo-session"), TestTemp.folder("undo-root"))
        // Stashing a file that is not there fails after the folder has been made.
        #expect(throws: (any Error).self) {
            try TimelineUndoCopy.stash(session.appendingPathComponent("missing.wav"), named: "a.wav", move: false, in: root)
        }
        #expect(Self.entries(root) == [TimelineUndoCopy.folderName], "the copy's own folder is removed again")
        // A download whose file cannot be moved (it is a folder's name that is taken): nil, and the temporary file is removed.
        let temporary = try Self.downloaded(in: session)
        try FileManager.default.removeItem(at: root)
        try Data().write(to: root)   // a file where the root folder should be: no folder can be made in it
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = await TimelineUndoCopy.download(URL(string: "http://server.test/uploads/a.wav")!, named: "a.wav", in: root) { _ in
            (temporary, Self.response(200))
        }
        #expect(copy == nil)
        #expect(Self.entries(session).isEmpty)
    }

    @Test func whenOneOfSeveralCopiesFailsTheOnesAlreadyMadeAreRemoved() async throws {
        let (source, root) = (TestTemp.folder("undo-source"), TestTemp.folder("undo-root"))
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for name in ["a.wav", "b.wav", "c.wav"] { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        // All three: three copies, in order.
        let all = await TimelineUndoCopy.all(["a.wav", "b.wav", "c.wav"]) { name in
            try? TimelineUndoCopy.stash(source.appendingPathComponent(name), named: name, move: false, in: root)
        }
        let copies = try all.get()
        #expect(copies.map(\.lastPathComponent) == ["a.wav", "b.wav", "c.wav"])
        #expect(Self.entries(root).filter { $0.hasSuffix(".wav") }.count == 3)
        copies.forEach(TimelineUndoCopy.discard)
        #expect(Self.entries(root) == [TimelineUndoCopy.folderName])
        // The third cannot be copied: the first two copies are removed, and the failure names the third.
        var asked: [String] = []
        let failed = await TimelineUndoCopy.all(["a.wav", "b.wav", "missing.wav", "c.wav"]) { name in
            asked.append(name)
            return try? TimelineUndoCopy.stash(source.appendingPathComponent(name), named: name, move: false, in: root)
        }
        guard case .failure(let failure) = failed else { Issue.record("expected a failure"); return }
        #expect(failure.item == "missing.wav")
        #expect(asked == ["a.wav", "b.wav", "missing.wav"], "nothing is copied after the one that failed")
        #expect(Self.entries(root) == [TimelineUndoCopy.folderName], "no copy is left for an undo step that will never exist")
    }

    @Test func onlyACopyIsDiscarded() throws {
        let folder = TestTemp.folder("undo-other")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("x"), withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("x/keep.wav")
        try Data().write(to: file)
        TimelineUndoCopy.discard(file)
        #expect(FileManager.default.fileExists(atPath: file.path), "a file that is not in the undo copies' folder is left alone")
    }
}

/// A film (a render, a canvas video) saved to a place the user chose: the download's own
/// temporary file is gone afterwards whether it worked or not.
@Suite(.temporaryFolders) struct MediaDownloadSaveTests {
    private static func downloaded(in folder: URL, _ text: String = "film") throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("CFNetworkDownload_\(UUID().uuidString.prefix(6)).tmp")
        try Data(text.utf8).write(to: file)
        return file
    }
    private static func response(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: URL(string: "http://server.test/uploads/exports/film.mp4")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
    private static func entries(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    private static let source = URL(string: "http://server.test/uploads/exports/film.mp4")!

    @Test func theFileIsPutInPlaceAlsoOverAnOlderOne() async throws {
        let (session, target) = (TestTemp.folder("save-session"), TestTemp.folder("save-target"))
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let destination = target.appendingPathComponent("Min film.mp4")
        for text in ["first", "second"] {
            let temporary = try Self.downloaded(in: session, text)
            try await MediaDownload.save(from: Self.source, to: destination) { _ in (temporary, Self.response(200)) }
            #expect(try String(contentsOf: destination, encoding: .utf8) == text)
            #expect(Self.entries(session).isEmpty)
        }
        #expect(Self.entries(target) == ["Min film.mp4"])
    }

    @Test func aRefusedDownloadLeavesNoTemporaryFileAndDoesNotTouchTheDestination() async throws {
        let (session, target) = (TestTemp.folder("save-session"), TestTemp.folder("save-target"))
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let destination = target.appendingPathComponent("Min film.mp4")
        try Data("older".utf8).write(to: destination)
        let temporary = try Self.downloaded(in: session, "<html>404</html>")
        await #expect(throws: MediaDownload.Failure.server(status: 404)) {
            try await MediaDownload.save(from: Self.source, to: destination) { _ in (temporary, Self.response(404)) }
        }
        #expect(Self.entries(session).isEmpty, "the server's error page is not left in the temporary directory")
        #expect(try String(contentsOf: destination, encoding: .utf8) == "older")
    }

    @Test func aFileThatCannotBePutInPlaceLeavesNoTemporaryFile() async throws {
        let (session, target) = (TestTemp.folder("save-session"), TestTemp.folder("save-target"))
        let temporary = try Self.downloaded(in: session)
        // The destination's folder does not exist.
        await #expect(throws: (any Error).self) {
            try await MediaDownload.save(from: Self.source, to: target.appendingPathComponent("no/such/folder/film.mp4")) { _ in (temporary, Self.response(200)) }
        }
        #expect(Self.entries(session).isEmpty)
    }
}
