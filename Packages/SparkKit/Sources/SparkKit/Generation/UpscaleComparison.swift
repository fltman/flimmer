import Foundation

/// The two pictures of an upscaled canvas image: what it was, and what it is now.
///
/// The web client marks a node whose picture was replaced by an upscale with `upscaled: true`,
/// `originalUrl` (the picture that was sent) and `upscaleScale`, and offers "compare" when
/// `upscaled && originalUrl` (`client/src/stores/upscaleStore.ts`, `ContextMenu.tsx`).
public struct UpscaleComparison: Sendable, Hashable {
    public var originalURL: String
    public var upscaledURL: String
    /// 2 or 4; nil when the node doesn't say (the web then assumes 2).
    public var scale: Int?

    public init(originalURL: String, upscaledURL: String, scale: Int? = nil) {
        self.originalURL = originalURL
        self.upscaledURL = upscaledURL
        self.scale = scale
    }
}

public extension CanvasNode {
    /// Non-nil when this image has an original to compare against.
    ///
    /// Besides the web's keys this accepts what earlier native builds wrote: the original's
    /// URL under `upscaledFrom`. (The web also uses `upscaledFrom`, but for a node id on the
    /// copy it places beside the original; that has no slash and no original picture.)
    var upscaleComparison: UpscaleComparison? {
        guard type == .image, let current = url, !current.isEmpty else { return nil }
        let original: String?
        if data["upscaled"]?.boolValue == true, let stored = data["originalUrl"]?.stringValue {
            original = stored
        } else if let legacy = data["upscaledFrom"]?.stringValue, legacy.contains("/") {
            original = legacy
        } else {
            original = nil
        }
        guard let original, !original.isEmpty, original != current else { return nil }
        let scale = data["upscaleScale"]?.doubleValue.map { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        return UpscaleComparison(originalURL: original, upscaledURL: current, scale: scale)
    }

    /// Replaces the picture with its upscaled version, writing the keys the web client reads.
    /// Does nothing when the node already shows `url`.
    mutating func applyUpscale(url newURL: String, sentURL: String?, scale: Int?) {
        guard url != newURL else { return }
        let original = url ?? sentURL ?? ""
        data["originalUrl"] = .string(original)
        data["upscaled"] = true
        if let scale { data["upscaleScale"] = .number(Double(scale)) } else { data["upscaleScale"] = nil }
        // Kept for native builds from before the web's keys were adopted.
        data["upscaledFrom"] = .string(original)
        data["url"] = .string(newURL)
        data["thumbnailUrl"] = nil
    }
}
