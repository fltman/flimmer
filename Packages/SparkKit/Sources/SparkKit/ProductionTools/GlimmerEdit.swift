import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - "Redigera i Glimmer" (the series' shared rules, a linked file)

/// The working copy a sibling app writes back into. Glimmer saves a linked image in place, in
/// the file's own format, and it writes PNG and JPEG (never PSD), so the copy is one of those.
public enum LinkedImageFormat: String, Sendable, Equatable, CaseIterable {
    case png, jpeg

    public var fileExtension: String { self == .png ? "png" : "jpg" }
    public var mimeType: String { self == .png ? "image/png" : "image/jpeg" }

    /// The working copy's format for the image `data`: PNG and JPEG stay as they are; anything
    /// else (WebP, GIF, HEIC, TIFF…) becomes PNG. Sniffed from the bytes, not the file name,
    /// since a canvas URL's extension may not match what the server serves.
    public static func workingCopy(for data: Data) -> (format: LinkedImageFormat, convert: Bool) {
        switch sniff(data) {
        case .png: (.png, false)
        case .jpeg: (.jpeg, false)
        case nil: (.png, true)
        }
    }

    /// PNG or JPEG by their signatures, else nil.
    public static func sniff(_ data: Data) -> LinkedImageFormat? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        return nil
    }
}

/// Checks on a file another app wrote: is it a whole image yet?
public enum LinkedImageFile {
    /// True when `data` is a complete PNG or JPEG that ImageIO decodes. A partial write (the
    /// file truncated, then only part of the image written) fails: a PNG must end with its
    /// `IEND` chunk and a JPEG with the EOI marker, and the pixels must decode.
    public static func isCompleteImage(_ data: Data) -> Bool {
        pixelSize(of: data) != nil
    }

    /// The pixel size of a complete PNG or JPEG in `data`, or nil (see `isCompleteImage`).
    public static func pixelSize(of data: Data) -> CGSize? {
        guard let format = LinkedImageFormat.sniff(data), hasTrailer(data, format: format),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width > 0, image.height > 0 else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    static func hasTrailer(_ data: Data, format: LinkedImageFormat) -> Bool {
        switch format {
        case .png:
            // …length 0, "IEND", CRC AE 42 60 82.
            let iend: [UInt8] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
            return data.count >= 20 && Array(data.suffix(8)) == iend
        case .jpeg:
            // EOI, allowing a little padding some encoders leave after it.
            let tail = Array(data.suffix(32))
            return data.count >= 4 && zip(tail, tail.dropFirst()).contains { $0 == 0xFF && $1 == 0xD9 }
        }
    }

    /// Re-encodes any image ImageIO reads as PNG (the first frame of a GIF or WebP).
    public static func pngData(from data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw APIError.decoding(L("glimmerEdit.unreadableImage"))
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            throw APIError.decoding(L("glimmerEdit.pngFailed"))
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw APIError.decoding(L("glimmerEdit.pngFailed")) }
        return out as Data
    }
}

public enum GlimmerEdit {
    /// Glimmer's id in this build (`com.brattoo.glimmer.debug` from a debug Flimmer).
    public static var bundleIdentifier: String { Sibling.glimmer.bundleIdentifier }
    /// Glimmer waits for a pause this long before it picks up a save.
    public static let debounce: DispatchTimeInterval = .milliseconds(500)

    /// Where working copies live: Flimmer's own `Application Support` (inside its sandbox
    /// container; `LinkedEditStore`), which Flimmer can always write and the system never
    /// empties. Glimmer gets access to exactly the one file through the LaunchServices open,
    /// which hands it a sandbox extension for that file.
    public static var defaultBaseDirectory: URL { LinkedEditStore.standard.baseDirectory(for: .glimmer) }

    /// Downloads `url` to `<base>/<nodeId>/<name>.png|jpg` as a PNG or JPEG Glimmer can save back
    /// into: the source format when it is PNG or JPEG, otherwise converted to PNG. `name`: the
    /// file's name without extension, which Glimmer shows in its title bar and in "Saved … for
    /// Flimmer" (the node's own, `CanvasNode.linkedEditFileStem`), made safe for the file system
    /// and unique among the copies handed over; else the URL's, which for an upload is an id.
    public static func prepareWorkingCopy(nodeId: String, from url: URL, name: String? = nil, baseDirectory: URL? = nil,
                                          session: URLSession = SecretSession.media) async throws -> URL {
        let (data, _) = try await ExternalEditLink.download(url, session: session)
        let choice = LinkedImageFormat.workingCopy(for: data)
        let bytes = choice.convert ? try LinkedImageFile.pngData(from: data) : data
        guard LinkedImageFile.isCompleteImage(bytes) else { throw APIError.decoding(L("glimmerEdit.unreadableImage")) }
        let file = try ExternalEditLink.workingCopyLocation(nodeId: nodeId, source: url, fileExtension: choice.format.fileExtension,
                                                            base: baseDirectory ?? defaultBaseDirectory,
                                                            name: name.map(APIClient.safeFileName))
        // Handed over before and unchanged: the file is left as it is; changed: written in place.
        try ExternalEditLink.writeWorkingCopy(bytes, to: file)
        return file
    }
}
