import Foundation
import Testing
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import SparkKit

/// Encodes a solid `width`×`height` image as `type` (PNG, JPEG, GIF, TIFF…).
func encodedImage(_ type: UTType, width: Int = 24, height: Int = 16, red: CGFloat = 1) throws -> Data {
    let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: red, green: 0.4, blue: 0.1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let out = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
    #expect(CGImageDestinationFinalize(dest))
    return out as Data
}

@Suite struct GlimmerWorkingCopyFormatTests {
    @Test func keepsPNGAndJPEGAndConvertsTheRestToPNG() throws {
        #expect(LinkedImageFormat.workingCopy(for: try encodedImage(.png)) == (.png, false))
        #expect(LinkedImageFormat.workingCopy(for: try encodedImage(.jpeg)) == (.jpeg, false))
        #expect(LinkedImageFormat.workingCopy(for: try encodedImage(.gif)) == (.png, true))
        #expect(LinkedImageFormat.workingCopy(for: try encodedImage(.tiff)) == (.png, true))
        #expect(LinkedImageFormat.workingCopy(for: Data("8BPS fake psd".utf8)) == (.png, true))
        #expect(LinkedImageFormat.png.fileExtension == "png" && LinkedImageFormat.jpeg.fileExtension == "jpg")
    }

    @Test func workingCopyKeepsTheSourceFormatOrBecomesPNG() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-gl-copy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let src = base.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)

        // A JPEG stays JPEG, byte for byte.
        let jpeg = try encodedImage(.jpeg)
        let jpegURL = src.appendingPathComponent("frame.jpeg")
        try jpeg.write(to: jpegURL)
        let jpegCopy = try await GlimmerEdit.prepareWorkingCopy(nodeId: "n/1", from: jpegURL, baseDirectory: base)
        #expect(jpegCopy.pathExtension == "jpg" && jpegCopy.deletingPathExtension().lastPathComponent == "frame")
        #expect(jpegCopy.deletingLastPathComponent().lastPathComponent == "n_1")
        #expect(try Data(contentsOf: jpegCopy) == jpeg)

        // A PNG served under a misleading name is still kept as PNG.
        let png = try encodedImage(.png)
        let oddURL = src.appendingPathComponent("still.webp")
        try png.write(to: oddURL)
        let pngCopy = try await GlimmerEdit.prepareWorkingCopy(nodeId: "n2", from: oddURL, baseDirectory: base)
        let pngBytes = try Data(contentsOf: pngCopy)
        #expect(pngCopy.pathExtension == "png" && pngBytes == png)

        // A GIF (or WebP, HEIC…) becomes a PNG of the same size: Glimmer can't write those back.
        let gifURL = src.appendingPathComponent("anim.gif")
        try encodedImage(.gif, width: 30, height: 12).write(to: gifURL)
        let gifCopy = try await GlimmerEdit.prepareWorkingCopy(nodeId: "n3", from: gifURL, baseDirectory: base)
        let converted = try Data(contentsOf: gifCopy)
        #expect(gifCopy.pathExtension == "png" && LinkedImageFormat.sniff(converted) == .png)
        #expect(LinkedImageFile.pixelSize(of: converted) == CGSize(width: 30, height: 12))

        // Not an image at all: no working copy.
        let junkURL = src.appendingPathComponent("junk.png")
        try Data("nope".utf8).write(to: junkURL)
        await #expect(throws: (any Error).self) { try await GlimmerEdit.prepareWorkingCopy(nodeId: "n4", from: junkURL, baseDirectory: base) }
    }

    @Test func decodeCheckRejectsPartialWrites() throws {
        for type in [UTType.png, .jpeg] {
            let whole = try encodedImage(type, width: 64, height: 48)
            #expect(LinkedImageFile.isCompleteImage(whole))
            #expect(LinkedImageFile.pixelSize(of: whole) == CGSize(width: 64, height: 48))
            for cut in [0, 8, whole.count / 3, whole.count / 2, whole.count - 3] {
                #expect(!LinkedImageFile.isCompleteImage(whole.prefix(cut)), "\(type.identifier) cut at \(cut) of \(whole.count)")
            }
        }
        #expect(!LinkedImageFile.isCompleteImage(try encodedImage(.gif)))   // only what Glimmer writes back
        #expect(!LinkedImageFile.isCompleteImage(Data()))
    }
}

/// The link's debounce and checks, driven by a scripted file-event stream instead of a
/// `DispatchSource`: the test writes the file, then "fires" raw events the way the kernel would.
@Suite(.serialized) struct GlimmerEditLinkTests {
    final class ScriptedEvents: FileEventSource, @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable () -> Void)?
        private(set) var starts = 0
        private(set) var stops = 0
        func start(_ handler: @escaping @Sendable () -> Void) throws {
            lock.withLock { self.handler = handler; starts += 1 }
        }
        func stop() { lock.withLock { handler = nil; stops += 1 } }
        var isStarted: Bool { lock.withLock { handler != nil } }
        /// One raw event (a write, an extend, an attribute change…).
        func fire() { lock.withLock { handler }?() }
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [ExternalEditLink.Event] = []
        private var uploadedBytes: [Data] = []
        func record(_ e: ExternalEditLink.Event) { lock.withLock { events.append(e) } }
        func uploaded(_ d: Data) { lock.withLock { uploadedBytes.append(d) } }
        var all: [ExternalEditLink.Event] { lock.withLock { events } }
        var uploads: [Data] { lock.withLock { uploadedBytes } }
        var skipped: [ExternalEditLink.SkipReason] { all.compactMap { if case .skipped(let r) = $0 { r } else { nil } } }
        var updated: [String] { all.compactMap { if case .updated(let u) = $0 { u } else { nil } } }
    }

    /// Waits for `condition`, at most `timeout` seconds, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    private func waitFor(_ condition: () -> Bool, timeout: Double = 10, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        if !condition() { Issue.record("waitFor: the condition did not hold within \(timeout) s", sourceLocation: sourceLocation) }
    }

    /// Writes in place like Glimmer's Save Back: same inode, truncated, then the bytes.
    private func writeInPlace(_ data: Data, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: data)
    }

    private func makeLink(_ base: URL, events: ScriptedEvents, recorder: Recorder) async throws -> (ExternalEditLink, URL) {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let src = base.appendingPathComponent("source.png")
        try encodedImage(.png, red: 0.2).write(to: src)
        let file = try await GlimmerEdit.prepareWorkingCopy(nodeId: "node-1", from: src, baseDirectory: base.appendingPathComponent("copies"))
        let link = ExternalEditLink(nodeId: "node-1", file: file, checks: .wholeImage, events: { _ in events }, upload: { copy in
            recorder.uploaded(try Data(contentsOf: copy))
            return "/uploads/glimmer-\(recorder.uploads.count).png"
        }, onEvent: { recorder.record($0) })
        try await link.start(debounce: .milliseconds(150))
        #expect(events.isStarted)
        return (link, file)
    }

    @Test func burstsAreDebouncedPartialWritesIgnoredAndEachSaveIsAVersion() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-gl-link-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let events = ScriptedEvents(), recorder = Recorder()
        let (link, file) = try await makeLink(base, events: events, recorder: recorder)
        let inode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int

        // A partial write (truncated, half the image), with a burst of raw events: one check, no upload.
        let first = try encodedImage(.png, width: 40, height: 30, red: 0.9)
        try writeInPlace(first.prefix(first.count / 2), to: file)
        for _ in 0..<5 { events.fire() }
        try await waitFor { !recorder.skipped.isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        #expect(recorder.skipped == [.notAnImage])
        #expect(recorder.uploads.isEmpty)

        // The rest of the save arrives: the whole image goes up once, as a new version.
        try writeInPlace(first, to: file)
        events.fire(); events.fire()
        try await waitFor { recorder.updated.count == 1 }
        #expect(recorder.uploads == [first])
        #expect(recorder.updated == ["/uploads/glimmer-1.png"])

        // ⌘S again without changes (same bytes, new modification date): not another version.
        try await Task.sleep(for: .milliseconds(20))
        try writeInPlace(first, to: file)
        events.fire()
        try await waitFor { recorder.skipped.count == 2 }
        #expect(recorder.skipped.last == .unchanged && recorder.uploads.count == 1)

        // A second real save: a second version.
        let second = try encodedImage(.png, width: 40, height: 30, red: 0.3)
        try writeInPlace(second, to: file)
        events.fire()
        try await waitFor { recorder.updated.count == 2 }
        #expect(recorder.uploads == [first, second])
        #expect(recorder.updated == ["/uploads/glimmer-1.png", "/uploads/glimmer-2.png"])
        #expect(await link.uploads == 2)
        // Still the same file: Glimmer keeps writing into it.
        let inodeAfter = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        #expect(inodeAfter == inode)
        await link.unlink()
    }

    @Test func unlinkStopsWatching() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-gl-unlink-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let events = ScriptedEvents(), recorder = Recorder()
        let (link, file) = try await makeLink(base, events: events, recorder: recorder)
        #expect(await link.isWatching)

        await link.unlink()
        #expect(!events.isStarted && events.stops >= 1)
        let watching = await link.isWatching
        #expect(!watching)
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))

        // A late save (Glimmer still has the window open) and events: nothing happens.
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encodedImage(.png, red: 0.7).write(to: file)
        events.fire()
        await link.fileSaved()
        try await Task.sleep(for: .milliseconds(400))
        #expect(recorder.all.isEmpty && recorder.uploads.isEmpty)
    }

    @Test func aSaveInFlightWhenUnlinkedIsNotReported() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-gl-inflight-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let events = ScriptedEvents(), recorder = Recorder()
        let src = base.appendingPathComponent("source.jpg")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try encodedImage(.jpeg).write(to: src)
        let file = try await GlimmerEdit.prepareWorkingCopy(nodeId: "n", from: src, baseDirectory: base.appendingPathComponent("c"))
        #expect(file.pathExtension == "jpg")
        let gate = AsyncStream<Void>.makeStream()
        let link = ExternalEditLink(nodeId: "n", file: file, checks: .wholeImage, events: { _ in events }, upload: { _ in
            for await _ in gate.stream { break }
            return "/uploads/late.jpg"
        }, onEvent: { recorder.record($0) })
        try await link.start(debounce: .milliseconds(100))
        try writeInPlace(try encodedImage(.jpeg, red: 0.1), to: file)
        events.fire()
        try await waitFor { recorder.all.contains(.uploading) }
        // The link ends while the upload runs: it waits for the upload's end (only that says
        // whether the save came back), nobody is told about it, and it still counts.
        await link.stop()
        let ending = Task { await link.unlink() }
        gate.continuation.yield()
        _ = await ending.value
        #expect(recorder.updated.isEmpty)
        #expect(await link.uploads == 1)
    }

    /// The real `DispatchSource` path, with Glimmer's in-place write: seen once, after the pause.
    @Test func dispatchEventsSeeAnInPlaceSave() async throws {
        let base = TestTemp.root.appendingPathComponent("spark-gl-dispatch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let src = base.appendingPathComponent("s.png")
        try encodedImage(.png).write(to: src)
        let file = try await GlimmerEdit.prepareWorkingCopy(nodeId: "d", from: src, baseDirectory: base.appendingPathComponent("c"))
        let recorder = Recorder()
        let link = ExternalEditLink(nodeId: "d", file: file, checks: .wholeImage, upload: { copy in
            recorder.uploaded(try Data(contentsOf: copy)); return "/uploads/d.png"
        }, onEvent: { recorder.record($0) })
        try await link.start(debounce: GlimmerEdit.debounce)
        let edited = try encodedImage(.png, red: 0.5)
        try writeInPlace(edited, to: file)
        try await waitFor { recorder.uploads.count == 1 }
        #expect(recorder.uploads == [edited])
        await link.unlink()
    }
}
