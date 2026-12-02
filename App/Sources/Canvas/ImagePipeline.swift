import AppKit
import AVFoundation
import ImageIO
import SparkKit

/// Loads remote images and decodes them downsampled to the size they are displayed at.
///
/// Canvas images are often multi-megapixel generations shown as small tiles; decoding at
/// full size would blow up memory at 5 % zoom with hundreds of nodes.
actor ImagePipeline {
    /// Its URL cache is SparkKit's `MediaCache.images`, and its decoded pictures are SparkKit's
    /// `DecodedPictures`: both are let go at sign-out (`MediaCache.clear`), and a picture a fetch
    /// brings after it is neither kept nor shown: the next account never
    /// sees the last one's.
    static let shared = ImagePipeline()

    private let pictures = DecodedPictures<CGImage>(costLimit: 512 << 20)
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = MediaCache.images
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = SecretSession.make(config, policy: .sameOriginWhenSecret)
    }

    /// Returns the image at `url` decoded to at most `maxPixel` on its longest side.
    /// Sizes are bucketed to powers of two so zooming doesn't thrash the cache.
    func image(for url: URL, maxPixel: CGFloat) async -> CGImage? {
        let bucket = Int(pow(2, ceil(log2(max(maxPixel, 64)))))
        return await pictures.picture(for: "\(url.absoluteString)#\(bucket)", cost: { $0.bytesPerRow * $0.height }) { [session] in
            if Self.isVideo(url) { return await Self.videoFrame(url, maxPixel: CGFloat(bucket)) }
            // A glTF model's card shows the model itself, rendered from its framing camera.
            if Self.isModel3D(url) { return await Model3DThumbnail.render(url, maxPixel: CGFloat(bucket), session: session) }
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
            else { return nil }
            return Self.downsample(data, maxPixel: CGFloat(bucket))
        }
    }

    static func isVideo(_ url: URL) -> Bool { APIClient.filmExtensions.contains(url.pathExtension.lowercased()) || url.pathExtension.lowercased() == "m4v" }

    /// A `.glb` / `.gltf` model, shown as a rendered still on the canvas and in 3D in the lightbox.
    static func isModel3D(_ url: URL) -> Bool { GLTFFile.extensions.contains(url.pathExtension.lowercased()) }

    /// A poster frame ~1 s into a (remote) video. AVFoundation can't read WebM; those stay blank.
    /// An HDR film's frame is SDR the way the render makes it (without a video composition,
    /// which makes no frame of a film over HTTP: `HDRVideo.posterFrame`), and is known as HDR
    /// from then on (the canvas's mark).
    private static func videoFrame(_ url: URL, maxPixel: CGFloat) async -> CGImage? {
        try? await HDRVideo.posterFrame(for: url, at: CMTime(seconds: 1, preferredTimescale: 600), maxPixel: maxPixel)
    }

    private static func downsample(_ data: Data, maxPixel: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
