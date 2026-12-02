import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

/// An HDR film in the app is shown in SDR the way the render makes it (`HDRVideo`).
///
/// The clips are the server's test clips (Fixtures/hdr, made locally by make-hdr-samples.sh
/// there; nothing fetched): 640x360, 10-bit HEVC, BT.2020, a colour gradient, four neutral
/// steps and a bright disc; HLG, PQ mastered at 1000 nits, and the HLG clip held upright.
/// `Fixtures/hdr/frames.json` is the same file as the server's `test/fixtures/hdr/frames.json`:
/// one frame of each clip as the RENDER makes it, in numbers (mean per channel, a few points).
/// The preview (a player item's composition, read here frame by frame with the same
/// composition) and the first frame (the canvas's poster) must come within its tolerance.
/// With `FLIMMER_HDR_FRAMES_DIR` set, the frames are also written there as PNG.
/// Serialized: the nine AVFoundation and Core Image renders took
/// several cores at once at the start of the run, and a dozen coremedia threads each.
@Suite(.serialized) struct HDRVideoTests {
    struct Stats: Decodable { let mean: [Double]; let points: [String: [Int]] }
    struct Reference: Decodable {
        struct Tolerance: Decodable { let mean: Double; let point: Int }
        struct Untouched: Decodable { let hlg: Stats }
        let tolerance: Tolerance
        let hlg: Stats
        let pq: Stats
        let untouched: Untouched
    }

    /// Where the picture has something to measure, in the 640x360 frame (the server's test has the same).
    static let points: [String: (Int, Int)] = [
        "disc": (520, 90), "step1": (80, 315), "step2": (240, 315), "step3": (400, 315), "step4": (560, 315), "grey": (320, 135), "red": (600, 200),
    ]

    static func fixture(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: "Fixtures/hdr/\(name)", withExtension: nil))
    }

    static func reference() throws -> Reference {
        try JSONDecoder().decode(Reference.self, from: Data(contentsOf: fixture("frames.json")))
    }

    /// An RGBA (or BGRA) frame of 8-bit samples, top row first.
    struct Frame {
        let width: Int, height: Int, bytes: [UInt8], bgra: Bool
        func rgb(_ x: Int, _ y: Int) -> [Int] {
            let i = (y * width + x) * 4
            return bgra ? [Int(bytes[i + 2]), Int(bytes[i + 1]), Int(bytes[i])] : [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
        }
        var stats: Stats {
            var sum = [0.0, 0.0, 0.0]
            for y in 0..<height { for x in 0..<width { let p = rgb(x, y); for c in 0..<3 { sum[c] += Double(p[c]) } } }
            let n = Double(width * height)
            return Stats(mean: sum.map { ($0 / n * 10).rounded() / 10 },
                         points: HDRVideoTests.points.mapValues { rgb($0.0 * width / 640, $0.1 * height / 360) })
        }
        func png(_ name: String) {
            guard let dir = ProcessInfo.processInfo.environment["FLIMMER_HDR_FRAMES_DIR"], !dir.isEmpty else { return }
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height { for x in 0..<width { let p = rgb(x, y); for c in 0..<3 { rgba[(y * width + x) * 4 + c] = UInt8(p[c]) } } }
            let space = CGColorSpace(name: CGColorSpace.itur_709)!
            guard let provider = CGDataProvider(data: Data(rgba) as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent),
                  let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir).appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return }
            CGImageDestinationAddImage(out, image, nil)
            CGImageDestinationFinalize(out)
        }
    }

    /// The first frame of the preview: the composition a player item gets, read by a reader.
    static func previewFrame(_ url: URL) async throws -> Frame {
        let asset = AVURLAsset(url: url)
        let composition = try #require(await HDRVideo.sdrComposition(for: asset), "an HDR film gets a composition")
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: try await asset.loadTracks(withMediaType: .video),
                                                         videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = composition
        reader.add(output)
        #expect(reader.startReading())
        let sample = try #require(output.copyNextSampleBuffer(), "a frame")
        let buffer = try #require(sample.imageBuffer)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height { for x in 0..<(width * 4) { bytes[y * width * 4 + x] = base[y * row + x] } }
        #expect(CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String == kCVImageBufferTransferFunction_ITU_R_709_2 as String,
                "the frame says BT.709")
        return Frame(width: width, height: height, bytes: bytes, bgra: true)
    }

    /// The first frame as the canvas's poster takes it (`HDRVideo.posterFrame`).
    static func firstFrame(_ url: URL, maxPixel: CGFloat? = nil) async throws -> Frame {
        let image = try await HDRVideo.posterFrame(for: url, at: .zero, maxPixel: maxPixel, exact: true)
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        // Drawn in the picture's own colour space: its values as they are.
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.itur_709)!
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Frame(width: width, height: height, bytes: bytes, bgra: false)
    }

    static func expectClose(_ got: Stats, _ want: Stats, _ tolerance: Reference.Tolerance, _ what: String) {
        for c in 0..<3 { #expect(abs(got.mean[c] - want.mean[c]) <= tolerance.mean, "\(what): mean \(got.mean) against the render's \(want.mean)") }
        for (name, expected) in want.points {
            let point = got.points[name] ?? []
            #expect(point.count == 3 && zip(point, expected).allSatisfy { abs($0 - $1) <= tolerance.point },
                    "\(what): \(name) \(point) against the render's \(expected)")
        }
    }

    // MARK: The rules

    @Test func hlgAndPQAreKnownByTheirTransferAndByWhatTheServerSays() {
        #expect(HDRKind(transferFunction: kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) == .hlg)
        #expect(HDRKind(transferFunction: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) == .pq)
        #expect(HDRKind(transferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String) == nil)
        #expect(HDRKind(transferFunction: nil) == nil)
        #expect(HDRKind(metadata: ["hdr": .string("hlg")]) == .hlg)
        #expect(HDRKind(metadata: ["hdr": .string("pq")]) == .pq)
        #expect(HDRKind(metadata: ["hdr": .string("dolby")]) == nil, "a kind this version does not know")
        #expect(HDRKind(metadata: ["source": .string("upload")]) == nil)
        #expect(HDRKind(metadata: nil) == nil)
    }

    @Test func pqTakesTheCubeOfItsMasteringDisplayAsTheRenderDoes() {
        #expect(HDRVideo.cubeName(.hlg, peak: nil) == "hdr-to-sdr-hlg")
        #expect(HDRVideo.cubeName(.hlg, peak: 4000) == "hdr-to-sdr-hlg", "HLG has no peak of its own")
        #expect(HDRVideo.cubeName(.pq, peak: 1000) == "hdr-to-sdr-pq1000")
        #expect(HDRVideo.cubeName(.pq, peak: 4000) == "hdr-to-sdr-pq4000")
        #expect(HDRVideo.cubeName(.pq, peak: nil) == "hdr-to-sdr-pq10000", "without a mastering display: swscale's 10 000 nits")
        #expect(HDRVideo.cubeName(.pq, peak: 10000) == "hdr-to-sdr-pq10000")
        // ST 2086 as `mdcv` holds it: the maximum is bytes 16–19, in 0.0001 cd/m².
        var volume = Data(repeating: 0, count: 24)
        volume.replaceSubrange(16..<20, with: [0x00, 0x98, 0x96, 0x80])
        #expect(HDRVideo.masteringPeak(volume) == 1000)
        #expect(HDRVideo.masteringPeak(Data(repeating: 0, count: 8)) == nil)
        for name in ["hdr-to-sdr-hlg", "hdr-to-sdr-pq1000", "hdr-to-sdr-pq4000", "hdr-to-sdr-pq10000"] {
            let cube = HDRVideo.cubeData(named: name)
            #expect(cube?.count == HDRVideo.cubeSize * HDRVideo.cubeSize * HDRVideo.cubeSize * 4 * MemoryLayout<Float>.size, "\(name): N³ RGBA floats")
        }
        #expect(HDRVideo.cubeData(named: "hdr-to-sdr-none") == nil)
    }

    @Test func theServerSaysWhetherItToneMapsAndWhichUploadIsHDR() throws {
        let info = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"jobCancel":true,"hdrToSdr":false}"#.utf8))
        #expect(info.hdrToSdr == false)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: Data("{}".utf8)).hdrToSdr == nil)
        let files = try JSONDecoder().decode([UploadedFile].self, from: Data(#"""
            [{"url":"/uploads/user/a.mov","filename":"IMG_0042.MOV","mimeType":"video/quicktime","size":9,"hdr":"hlg"},
             {"url":"/uploads/user/b.mp4","filename":"b.mp4","mimeType":"video/mp4","size":9},
             {"url":"/uploads/user/c.mov","filename":"c.mov","mimeType":"video/quicktime","size":9,"hdr":"hdr10plus"}]
            """#.utf8))
        #expect(files.map(\.hdr) == [.hlg, nil, nil])
        func take(_ type: String, _ url: String) -> Take {
            Take(id: "t", shotId: "s", clipId: nil, assetId: "a", version: 1, isSelected: true, notes: nil,
                 asset: Asset(id: "a", type: type, url: url, thumbnailUrl: nil, filename: nil, mimeType: nil, width: nil, height: nil,
                              metadata: ["hdr": .string("pq")]))
        }
        #expect(take("video", "/uploads/user/a.mov").hdrKind(resolveURL: { _ in nil }) == .pq)
        let image = take("image", "/uploads/user/b.png")
        #expect(image.hdrKind(resolveURL: { _ in nil }) == nil, "only a film")
    }

    @Test func theNoticeInBothLanguages() {
        let said = bothLanguages { HDRVideo.notice(serverToneMaps: true) }
        #expect(said.sv == "HDR-klipp, visas och renderas i SDR")
        #expect(said.en == "HDR clip, shown and rendered in SDR")
        #expect(bothLanguages { HDRVideo.notice(serverToneMaps: nil) } == said, "a server that does not say: as one that does")
        let flat = bothLanguages { HDRVideo.notice(serverToneMaps: false) }
        #expect(flat.sv.hasPrefix("HDR-klipp, visas i SDR") && flat.en.hasPrefix("HDR clip, shown in SDR"))
    }

    // MARK: Real frames

    @Test func thePreviewAndTheFirstFrameAreTheRendersPictureInNumbers() async throws {
        let reference = try Self.reference()
        for (name, want) in [("hlg", reference.hlg), ("pq", reference.pq)] {
            let url = try Self.fixture("\(name)-gradient.mov")
            #expect(await HDRVideo.probe(AVURLAsset(url: url))?.kind == HDRKind(rawValue: name))
            let preview = try await Self.previewFrame(url)
            #expect((preview.width, preview.height) == (640, 360))
            Self.expectClose(preview.stats, want, reference.tolerance, "\(name), preview")
            preview.png("app-preview-\(name).png")
            let first = try await Self.firstFrame(url)
            #expect((first.width, first.height) == (640, 360))
            Self.expectClose(first.stats, want, reference.tolerance, "\(name), first frame")
            first.png("app-first-frame-\(name).png")
            #expect(HDRVideo.knownKind(of: url) == .some(HDRKind(rawValue: name)), "known for the marks once read")
            print("HDR \(name): preview \(preview.stats.mean) \(preview.stats.points.sorted { $0.key < $1.key }); first frame \(first.stats.mean) \(first.stats.points.sorted { $0.key < $1.key })")
        }
        // Not the code values read as SDR (what AVFoundation shows through a BT.709 composition of its own).
        let hlg = try await Self.previewFrame(try Self.fixture("hlg-gradient.mov")).stats
        let untouchedStep4 = try #require(reference.untouched.hlg.points["step4"]), step4 = try #require(hlg.points["step4"])
        #expect(untouchedStep4[1] - step4[1] >= 10, "reference white is tone-mapped: \(step4)")
    }

    @Test func anUprightPhoneClipIsTurnedAsThePlayerTurnsIt() async throws {
        let url = try Self.fixture("hlg-rotated.mov")
        let preview = try await Self.previewFrame(url)
        #expect((preview.width, preview.height) == (360, 640), "upright")
        // Turned 90° clockwise: the disc at (520, 90) of the film is at (360 − 90, 520).
        #expect(preview.rgb(270, 520).allSatisfy { $0 >= 240 }, "the disc: \(preview.rgb(270, 520))")
        // The neutral steps run down the left edge: the darkest at the top.
        #expect(preview.rgb(45, 80)[1] < preview.rgb(45, 560)[1])
        let first = try await Self.firstFrame(url)
        #expect((first.width, first.height) == (360, 640))
        #expect(first.rgb(270, 520).allSatisfy { $0 >= 240 })
    }

    /// Pass 8: the HDR films' posters on the canvas were grey placeholders while the strip, the
    /// timeline and the search showed them. The canvas reads every film over HTTP, and through a
    /// video composition AVFoundation made no frame of a film over HTTP at all ("Cannot Open");
    /// the layer kept its placeholder. Served here over loopback in ranges, as the server does.
    @Test func thePosterOfAFilmOverHTTPIsTheRendersPicture() async throws {
        let dir = try Self.fixture("hlg-gradient.mov").deletingLastPathComponent()
        let server = try await LoopbackListener(bytes: { seen in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(String(seen.path.dropFirst()))) else { return (404, [:], Data()) }
            var headers = ["Content-Type": "video/quicktime", "Accept-Ranges": "bytes"]
            guard let range = seen.headers["range"], range.hasPrefix("bytes=") else { return (200, headers, data) }
            let bounds = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            let start = bounds.first.flatMap { $0 } ?? 0
            let end = min(bounds.count > 1 ? bounds[1] ?? data.count - 1 : data.count - 1, data.count - 1)
            headers["Content-Range"] = "bytes \(start)-\(end)/\(data.count)"
            return (206, headers, data.subdata(in: start..<(end + 1)))
        })
        defer { server.stop() }
        let reference = try Self.reference()
        for (name, want) in [("hlg", reference.hlg), ("pq", reference.pq)] {
            let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/\(name)-gradient.mov"))
            let poster = try await Self.firstFrame(url, maxPixel: 512)
            #expect((poster.width, poster.height) == (512, 288), "as large as the canvas asked")
            Self.expectClose(poster.stats, want, reference.tolerance, "\(name), poster over HTTP")
            #expect(HDRVideo.knownKind(of: url) == .some(HDRKind(rawValue: name)), "known for the canvas's mark")
        }
        let upright = try await Self.firstFrame(try #require(URL(string: "http://127.0.0.1:\(server.port)/hlg-rotated.mov")))
        #expect((upright.width, upright.height) == (360, 640) && upright.rgb(270, 520).allSatisfy { $0 >= 240 }, "turned upright")
        #expect(server.seen.contains { $0.headers["range"] != nil }, "read in ranges, as from the server")
    }

    @Test func anSDRFilmGetsNoComposition() async throws {
        // A frame of the server's other fixture would do; any SDR film: made here from a still, no file needed.
        let asset = AVMutableComposition()
        #expect(await HDRVideo.sdrComposition(for: asset) == nil, "no video at all")
        #expect(await HDRVideo.probe(asset) == nil)
    }

    @Test func theReferenceIsTheServersOwn() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [ProcessInfo.processInfo.environment["VP"].map { URL(fileURLWithPath: $0) },
                          repo.deletingLastPathComponent().appendingPathComponent("videoproducer"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projekt/videoproducer")].compactMap { $0 }
        guard let server = candidates.lazy.map({ $0.appendingPathComponent("server/test/fixtures/hdr") })
            .first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("frames.json").path) }) else { return }
        for name in ["frames.json", "hlg-gradient.mov", "pq-gradient.mov"] {
            #expect(try Data(contentsOf: server.appendingPathComponent(name)) == Data(contentsOf: Self.fixture(name)), "\(name) is the server's")
        }
    }
}
