import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import os

/// HDR in the film: HLG (a newer iPhone films it) or PQ (an HDR10 file).
public enum HDRKind: String, Sendable, Codable, Hashable {
    case hlg, pq

    /// From a format description's transfer function (`kCMFormatDescriptionExtension_TransferFunction`).
    public init?(transferFunction: String?) {
        switch transferFunction {
        case String(kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG): self = .hlg
        case String(kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ): self = .pq
        default: return nil
        }
    }

    /// From what the server says about an asset (`metadata.hdr`, videoproducer `lib/hdr.ts`).
    public init?(metadata: [String: JSONValue]?) {
        guard let value = metadata?["hdr"]?.stringValue else { return nil }
        self.init(rawValue: value)
    }
}

/// An HDR video shown in SDR, THE SAME WAY THE RENDER MAKES IT.
///
/// The render (and the server's thumbnail) bring HLG and PQ to SDR BT.709 with ffmpeg 8's
/// colour-managed `scale`, `intent=perceptual` (videoproducer `server/src/lib/hdr.ts`). Left
/// to itself, AVFoundation shows HDR its own way: as HDR on a display that can, and through a
/// video composition with BT.709 colour properties the HLG code values unconverted (flat, as
/// the render was before). Apple's own SDR conversion (`AVAssetImageGenerator.dynamicRangePolicy
/// = .forceSDR`) is another curve: HLG's reference white came out 10 lower than the render's,
/// PQ's 60 higher (measured on the test clips).
///
/// So the preview and the first frame use the render's mapping itself: a lookup cube per kind,
/// made from the render's ffmpeg and its exact filter (`Tools/make-hdr-luts.py`; resources
/// `hdr-to-sdr-*.lut`). A custom compositor (`SDRCompositor`) takes the HDR frame as it is
/// decoded (its Y'CbCr turned into R'G'B' code values by Core Image, nothing colour-managed),
/// looks each colour up in the cube, and hands on a BT.709 frame, turned the way the track
/// says. The canvas's poster (`posterFrame`) uses the same cube without a compositor, which
/// AVFoundation does not run for a film read over HTTP. `HDRVideoTests` holds a frame of each
/// to the render's numbers (videoproducer `server/test/fixtures/hdr/frames.json`).
///
/// PQ follows the file's mastering display as swscale does: 1000 and 4000 nits have their own
/// cube; anything else, and a file without one, takes the 10 000-nit cube (swscale's
/// assumption without metadata). A PQ file mastered at another peak is therefore a little
/// off in the preview.
public enum HDRVideo {
    // MARK: What the file is

    /// The first video track's kind and (for PQ) its mastering display's peak in nits, read
    /// from its format description: a local file or over HTTP (only the header is read).
    public static func probe(_ asset: AVAsset) async -> (kind: HDRKind, peak: Double?)? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let description = try? await track.load(.formatDescriptions).first else { return nil }
        let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        guard let kind = HDRKind(transferFunction: transfer) else { return nil }
        let volume = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_MasteringDisplayColorVolume) as? Data
        return (kind, volume.flatMap(masteringPeak))
    }

    /// SMPTE ST 2086 as QuickTime's `mdcv` holds it (24 bytes, big-endian): six primaries'
    /// coordinates and the white point (UInt16 each), then the maximum and the minimum
    /// luminance (UInt32 in 0.0001 cd/m²). The maximum, in nits.
    public static func masteringPeak(_ data: Data) -> Double? {
        guard data.count >= 24 else { return nil }
        let bytes = [UInt8](data)
        let raw = UInt32(bytes[16]) << 24 | UInt32(bytes[17]) << 16 | UInt32(bytes[18]) << 8 | UInt32(bytes[19])
        return raw > 0 ? Double(raw) / 10_000 : nil
    }

    // MARK: Known kinds (for the marks: the canvas, the timeline)

    private static let known = OSAllocatedUnfairLock<[String: HDRKind?]>(initialState: [:])

    /// What has been read about the file at this address: `.some(nil)` is SDR, nil not read yet.
    public static func knownKind(of url: URL) -> HDRKind?? {
        known.withLock { $0[url.absoluteString] }
    }

    static func remember(_ kind: HDRKind?, for url: URL) {
        known.withLock { $0[url.absoluteString] = .some(kind) }
    }

    /// Reads (once per address) whether the film at `url` is HDR.
    public static func kind(of url: URL) async -> HDRKind? {
        if let seen = knownKind(of: url) { return seen }
        let kind = await probe(AVURLAsset(url: url))?.kind
        remember(kind, for: url)
        return kind
    }

    // MARK: The mapping

    /// Lattice points along each axis of a cube (as `Tools/make-hdr-luts.py` writes it).
    public static let cubeSize = 33

    /// The cube's resource name for a kind and (PQ) a peak.
    public static func cubeName(_ kind: HDRKind, peak: Double?) -> String {
        switch kind {
        case .hlg: return "hdr-to-sdr-hlg"
        case .pq:
            switch peak.map({ Int($0.rounded()) }) {
            case 1000: return "hdr-to-sdr-pq1000"
            case 4000: return "hdr-to-sdr-pq4000"
            default: return "hdr-to-sdr-pq10000"
            }
        }
    }

    private static let cubes = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    /// The cube as `CIColorCube` takes it: N³ RGBA Float32, red fastest. Nil when the resource
    /// is missing or not N³ RGB bytes (raw DEFLATE).
    public static func cubeData(named name: String) -> Data? {
        if let hit = cubes.withLock({ $0[name] }) { return hit }
        guard let url = Localization.bundle.url(forResource: name, withExtension: "lut"),
              let packed = try? Data(contentsOf: url),
              let raw = try? (packed as NSData).decompressed(using: .zlib) as Data else { return nil }
        let n = cubeSize * cubeSize * cubeSize
        guard raw.count == n * 3 else { return nil }
        var floats = [Float](repeating: 1, count: n * 4)
        raw.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for i in 0..<n {
                floats[4 * i] = Float(bytes[3 * i]) / 255
                floats[4 * i + 1] = Float(bytes[3 * i + 1]) / 255
                floats[4 * i + 2] = Float(bytes[3 * i + 2]) / 255
            }
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        cubes.withLock { $0[name] = data }
        return data
    }

    /// A video composition that shows `asset` in SDR with the render's tone mapping; nil for an
    /// SDR film (it is shown as it is) and when there is no video or no cube.
    public static func sdrComposition(for asset: AVAsset) async -> AVVideoComposition? {
        guard let (kind, peak) = await probe(asset),
              let cube = cubeData(named: cubeName(kind, peak: peak)),
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform, frame, duration) = try? await (track.load(.naturalSize), track.load(.preferredTransform),
                                                                       track.load(.minFrameDuration), asset.load(.duration))
        else { return nil }
        // The track turned upright (a phone held upright), moved to the origin.
        let placed = CGRect(origin: .zero, size: natural).applying(transform)
        let upright = transform.concatenating(CGAffineTransform(translationX: -placed.minX, y: -placed.minY))
        let instruction = SDRInstruction(timeRange: CMTimeRange(start: .zero, duration: duration), trackID: track.trackID,
                                         transform: upright, sourceSize: natural, cube: cube)
        var configuration = AVVideoComposition.Configuration()
        configuration.customVideoCompositorClass = SDRCompositor.self
        configuration.renderSize = CGSize(width: abs(placed.width).rounded(), height: abs(placed.height).rounded())
        configuration.frameDuration = frame.isValid && frame > .zero ? frame : CMTime(value: 1, timescale: 30)
        configuration.instructions = [instruction]
        return AVVideoComposition(configuration: configuration)
    }

    /// Shows the item's film in SDR the render's way once it is known to be HDR (nothing
    /// happens for an SDR film or a sound). Called for every player the app makes
    /// (`PlaybackMute.player`).
    @MainActor public static func prepare(_ item: AVPlayerItem?) {
        guard let item, let asset = item.asset as? AVURLAsset, APIClient.isFilmFile(asset.url.path) || asset.url.pathExtension.lowercased() == "m4v" else { return }
        let box = ItemBox(item)
        Task {
            guard let composition = await sdrComposition(for: asset) else { remember(nil, for: asset.url); return }
            remember((await probe(asset))?.kind, for: asset.url)
            await MainActor.run { box.item.videoComposition = composition }
        }
    }

    /// The film's frame at `time` as the canvas's poster shows it: SDR the render's way for an
    /// HDR film, as it is for an SDR one; at most `maxPixel` on its longer side (nil: full size),
    /// turned upright. `exact`: the frame at `time` itself, not the nearest one that is quick to
    /// decode.
    ///
    /// A local file or one over HTTP alike. AVFoundation makes no frame at all through a video
    /// composition of a film it reads over HTTP (AVFoundationErrorDomain -11832 "Cannot Open"),
    /// and every film on the canvas is read over HTTP (from the server, or the embedded one):
    /// the HDR film's poster was a grey placeholder (pass 8). So no composition here: the frame
    /// is taken as it is decoded (`dynamicRangePolicy = .matchSource`: its HLG or PQ code values,
    /// in its own colour space), and its colours are looked up in the same cube as the preview's
    /// (`SDRCompositor`), without colour management. `HDRVideoTests` holds it to the render's numbers.
    public static func posterFrame(for url: URL, at time: CMTime, maxPixel: CGFloat? = nil, exact: Bool = false) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxPixel { generator.maximumSize = CGSize(width: maxPixel, height: maxPixel) }
        if exact {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }
        let found = await probe(asset)
        remember(found?.kind, for: url)
        guard let (kind, peak) = found, let cube = cubeData(named: cubeName(kind, peak: peak)) else {
            return try await generator.image(at: time).image
        }
        generator.dynamicRangePolicy = .matchSource
        let decoded = try await generator.image(at: time).image
        guard let sdr = toneMapped(decoded, cube: cube) else { throw CocoaError(.featureUnsupported) }
        return sdr
    }

    private static let posterContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    /// An HDR frame's code values looked up in `cube`: a BT.709 picture.
    static func toneMapped(_ image: CGImage, cube: Data) -> CGImage? {
        let filter = CIFilter.colorCube()
        filter.inputImage = CIImage(cgImage: image, options: [.colorSpace: NSNull()])
        filter.cubeDimension = Float(cubeSize)
        filter.cubeData = cube
        guard let output = filter.outputImage, let space = CGColorSpace(name: CGColorSpace.itur_709) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let raw = posterContext.createCGImage(output, from: frame, format: .RGBA8, colorSpace: nil) else { return nil }
        // Tagged BT.709 as the preview's frames are; the values stay as the cube wrote them.
        return raw.copy(colorSpace: space)
    }

    // MARK: What the user is told

    /// "HDR-klipp, visas och renderas i SDR"; with a server that cannot tone-map
    /// (`ServerInfo.hdrToSdr == false`) that the film will look flat.
    public static func notice(serverToneMaps: Bool?) -> String {
        serverToneMaps == false ? L("hdr.notice.flat") : L("hdr.notice")
    }
}

public extension CanvasNode {
    /// A film node is HDR: by what the upload said (`data.hdr`), else by what the app has read
    /// from its file (`HDRVideo.knownKind`, filled when its poster frame or a player read it).
    func hdrKind(resolveURL: (String) -> URL?) -> HDRKind? {
        guard type == .video || type == .image, let url, APIClient.isFilmFile(url) else { return nil }
        if let said = data["hdr"]?.stringValue.flatMap(HDRKind.init(rawValue:)) { return said }
        return resolveURL(url).flatMap { HDRVideo.knownKind(of: $0) } ?? nil
    }
}

/// Hands a player item to the main actor (AVPlayerItem is not Sendable; it is only touched there).
private final class ItemBox: @unchecked Sendable {
    let item: AVPlayerItem
    init(_ item: AVPlayerItem) { self.item = item }
}

/// Hands a player to the main actor, where its item is read (`PlaybackMute`).
final class PlayerBox: @unchecked Sendable {
    let player: AVPlayer
    init(_ player: AVPlayer) { self.player = player }
}

/// The one instruction of an HDR film's composition: which track, how it is turned, and the cube.
final class SDRInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = false
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let trackID: CMPersistentTrackID
    let transform: CGAffineTransform
    let sourceSize: CGSize
    let cube: Data

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, transform: CGAffineTransform, sourceSize: CGSize, cube: Data) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.requiredSourceTrackIDs = [NSNumber(value: trackID)]
        self.transform = transform
        self.sourceSize = sourceSize
        self.cube = cube
    }
}

/// Takes the HDR frame as decoded, looks its colours up in the instruction's cube, and returns
/// a BT.709 frame. Core Image without colour management: the source's Y'CbCr becomes R'G'B'
/// code values (BT.2020's matrix, from the frame's own tags), the cube maps those to BT.709's,
/// and they are written as they are.
final class SDRCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])

    var supportsHDRSourceFrames: Bool { true }
    var supportsWideColorSourceFrames: Bool { true }
    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
                                                      kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? SDRInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "Flimmer.SDRCompositor", code: 1))
            return
        }
        let width = CGFloat(CVPixelBufferGetWidth(output)), height = CGFloat(CVPixelBufferGetHeight(output))
        let cube = CIFilter.colorCube()
        cube.inputImage = CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()])
        cube.cubeDimension = Float(HDRVideo.cubeSize)
        cube.cubeData = instruction.cube
        // The track's transform is in a top-left space, Core Image's bottom-left: flip in and out.
        let sourceHeight = CGFloat(CVPixelBufferGetHeight(source))
        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: sourceHeight)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        let scale = CGAffineTransform(scaleX: CGFloat(CVPixelBufferGetWidth(source)) > 0 ? instruction.sourceSize.width / CGFloat(CVPixelBufferGetWidth(source)) : 1,
                                      y: sourceHeight > 0 ? instruction.sourceSize.height / sourceHeight : 1)
        let placed = (cube.outputImage ?? CIImage.black)
            .transformed(by: flipIn.concatenating(scale).concatenating(instruction.transform).concatenating(flipOut))
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let picture = placed.composited(over: CIImage.black.cropped(to: frame)).cropped(to: frame)
        CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        context.render(picture, to: output, bounds: frame, colorSpace: nil)
        request.finish(withComposedVideoFrame: output)
    }
}
