import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// The cover follows the project (the series film, 2026-11-30, the owner: "the typography from Blood
/// on the Linen wasn't followed, and the waveform is too dominant"): the
/// project's own title graphic is the title, the waveform is a
/// narrow, half-transparent band in a colour of the project, and a title written as text takes
/// its colour from the still.

/// Which picture is the project's title graphic.
///
/// The rule: the image node the agent named (`titleNodeId`), else an image node whose name or
/// file name contains "title", "titel" or "logo" (any case), or that lies in a frame (a group)
/// named so; of several, the one on the main canvas nearest its origin (then by id). None: the
/// title is written as text.
public enum CoverTitleChoice {
    public static let words = ["title", "titel", "logo"]

    public static func isNamed(_ text: String) -> Bool {
        let lower = text.lowercased()
        return words.contains { lower.contains($0) }
    }

    /// What a picture node is called: its label, name, file names and the last part of its URL.
    static func names(of node: CanvasNode) -> [String] {
        var names = ["label", "name", "filename", "originalName"].compactMap { node.data[$0]?.stringValue }
        if let url = node.url, let last = url.split(separator: "/").last { names.append(String(last)) }
        return names
    }

    /// `titleNodeId`: as `backgroundNodeId`, 404 for a node not on the open project's canvas and
    /// 422 `not_a_picture` for one without a picture.
    public static func requested(_ id: String, nodes: [String: CanvasNode]) throws -> CoverStillRef {
        try CoverStillChoice.requested(id, nodes: nodes, parameter: "titleNodeId")
    }

    public static func automatic(nodes: [String: CanvasNode]) -> CoverStillRef? {
        let found = nodes.values.compactMap { node -> (node: CanvasNode, path: String, source: CoverStillRef.Source)? in
            guard let path = CoverStillChoice.picture(of: node) else { return nil }
            if names(of: node).contains(where: isNamed) { return (node, path, .namedNode) }
            if let groupId = node.groupId, let frame = nodes[groupId], frame.type == .group,
               ["label", "text", "name"].compactMap({ frame.data[$0]?.stringValue }).contains(where: isNamed) {
                return (node, path, .inNamedFrame)
            }
            return nil
        }
        let best = found.min { a, b in
            (a.node.canvasId == nil ? 0 : 1, hypot(a.node.x, a.node.y), a.node.id) < (b.node.canvasId == nil ? 0 : 1, hypot(b.node.x, b.node.y), b.node.id)
        }
        return best.map { CoverStillRef(path: $0.path, source: $0.source, nodeId: $0.node.id) }
    }
}

/// What became of the cover's title, for the agent API's answer.
public struct CoverTitleReport: Sendable, Equatable {
    public enum Kind: String, Sendable { case graphic, text }
    public var kind: Kind
    /// The title graphic, when there was one (also when it failed and the title became text).
    public var ref: CoverStillRef?
    /// Glimmer's layer of the graphic.
    public var layerId: String?
    /// Where the graphic was placed, in cover pixels.
    public var frame: CGRect?
    /// The text's colour, for a title written as text.
    public var color: String?
    public var error: String?

    public var json: JSONValue {
        func graphic() -> JSONValue {
            guard let ref else { return .null }
            var o: [String: JSONValue] = [
                "status": .string(layerId == nil ? "failed" : "added"),
                "source": .string(ref.source.rawValue),
                "path": .string(ref.path),
                "nodeId": ref.nodeId.map(JSONValue.string) ?? .null,
                "layerId": layerId.map(JSONValue.string) ?? .null,
            ]
            if let frame {
                o["frame"] = .object(["x": .number(frame.minX), "y": .number(frame.minY), "width": .number(frame.width), "height": .number(frame.height)])
            }
            if let error { o["error"] = .string(error) }
            return .object(o)
        }
        return .object(["kind": .string(kind.rawValue), "graphic": graphic(), "color": color.map(JSONValue.string) ?? .null])
    }
}

/// Where the parts of the cover go, on a square of `side` pixels. The waveform is Glimmer's
/// bottom band (`add_waveform` `position: bottom`, which leaves `margin` to the edge), and the
/// title sits right above it, in the lower third; without a waveform the title takes the bottom.
public enum CoverLayout {
    /// Glimmer's margin for `bottom` (8 % of the height, for `add_waveform` and `add_text` alike).
    public static let margin = 0.08
    /// The waveform: a narrow band (Glimmer's own default was 30 % of the height, in the middle).
    public static let waveformHeight = 0.08
    public static let waveformWidth = 0.75
    public static let waveformOpacity = 0.5
    /// Between the title and the waveform.
    public static let gap = 0.015
    /// The title graphic: this much of the width, its aspect kept, and never taller than this.
    public static let titleWidth = 0.75
    public static let titleMaxHeight = 0.18
    /// A text's height in Glimmer for its size (its bounds were 291 px for 240 px).
    static let textHeightPerSize = 1.22

    /// Where the title's bottom edge goes.
    public static func titleBottom(side: Int, aboveWaveform: Bool) -> Double {
        let s = Double(side)
        return aboveWaveform ? s * (1 - margin - waveformHeight - gap) : s * (1 - margin)
    }

    /// The title graphic's frame for a picture of `image` pixels.
    public static func titleFrame(image: CGSize, side: Int, aboveWaveform: Bool) -> CGRect {
        let s = Double(side)
        var width = s * titleWidth, height = width * image.height / max(image.width, 1)
        if height > s * titleMaxHeight {
            height = s * titleMaxHeight
            width = height * image.width / max(image.height, 1)
        }
        let bottom = titleBottom(side: side, aboveWaveform: aboveWaveform)
        return CGRect(x: ((s - width) / 2).rounded(), y: (bottom - height).rounded(), width: width.rounded(), height: height.rounded())
    }

    /// `add_image` places the picture at its own size (`fit=none`) with its top-left at this
    /// point, so that `transform_layer`'s scale, about the picture's centre, lands it on `frame`.
    public static func naturalOrigin(image: CGSize, frame: CGRect) -> CGPoint {
        CGPoint(x: (frame.midX - image.width / 2).rounded(), y: (frame.midY - image.height / 2).rounded())
    }

    /// The top-left of a one-line bold title of `size` pixels, centred, above the waveform
    /// (Glimmer's `add_text` takes x and y instead of `position`).
    public static func textOrigin(_ title: String, size: Double, side: Int) -> CGPoint {
        let width = SiblingCoverFlow.textWidth(title, size: size)
        let top = titleBottom(side: side, aboveWaveform: true) - size * textHeightPerSize
        return CGPoint(x: max(0, ((Double(side) - width) / 2).rounded()), y: top.rounded())
    }
}

/// An sRGB colour, 0…1 a channel.
public struct CoverColor: Sendable, Equatable {
    public var r: Double, g: Double, b: Double

    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    public static let white = CoverColor(r: 1, g: 1, b: 1)
    public static let black = CoverColor(r: 0, g: 0, b: 0)

    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// Rec. 709 weights on the stored values: enough to tell a light picture from a dark one.
    public var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    public var brightness: Double { max(r, g, b) }
    public var saturation: Double { brightness > 0 ? (brightness - min(r, g, b)) / brightness : 0 }

    /// `amount` of the way towards `other`.
    public func mixed(with other: CoverColor, _ amount: Double) -> CoverColor {
        CoverColor(r: r + (other.r - r) * amount, g: g + (other.g - g) * amount, b: b + (other.b - b) * amount)
    }

    /// As bright as `least` at least, its hue kept.
    public func lifted(to least: Double) -> CoverColor {
        let top = brightness
        guard top < least else { return self }
        guard top > 0 else { return CoverColor(r: least, g: least, b: least) }
        let k = least / top
        return CoverColor(r: r * k, g: g * k, b: b * k)
    }
}

/// The cover's colours, read from the pictures' own pixels (in Flimmer; nothing is sent for it).
public enum CoverPalette {
    /// A grey for a waveform with no picture to take a colour from: never white.
    public static let neutralAccent = CoverColor(r: 0.62, g: 0.62, b: 0.62)

    /// The picture's pixels, at most 64 a side, as sRGB with alpha, top row first.
    static func pixels(_ data: Data) -> (width: Int, height: Int, rgba: [UInt8])? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                           kCGImageSourceThumbnailMaxPixelSize: 64,
                                                                           kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? (w, h, rgba) : nil
    }

    /// The picture's main colour that is neither black nor white: the most common of its
    /// colours (in 512 boxes), its coloured pixels first when there are enough of them (5 %),
    /// so a red title card gives its red and not its cream letters. Nil when it has none.
    public static func dominant(_ data: Data) -> CoverColor? {
        guard let p = pixels(data) else { return nil }
        var all: [CoverColor] = [], coloured: [CoverColor] = []
        var opaque = 0
        for i in stride(from: 0, to: p.rgba.count, by: 4) {
            let a = Double(p.rgba[i + 3]) / 255
            guard a >= 0.5 else { continue }
            opaque += 1
            let c = CoverColor(r: Double(p.rgba[i]) / 255 / a, g: Double(p.rgba[i + 1]) / 255 / a, b: Double(p.rgba[i + 2]) / 255 / a)
            guard c.brightness >= 0.16, min(c.r, c.g, c.b) <= 0.86 else { continue }
            all.append(c)
            if c.saturation >= 0.25, c.brightness >= 0.2 { coloured.append(c) }
        }
        let pool = coloured.count * 20 >= max(opaque, 1) ? coloured : all
        guard !pool.isEmpty else { return nil }
        var boxes: [Int: [CoverColor]] = [:]
        for c in pool {
            let key = Int(min(c.r, 0.999) * 8) * 64 + Int(min(c.g, 0.999) * 8) * 8 + Int(min(c.b, 0.999) * 8)
            boxes[key, default: []].append(c)
        }
        guard let box = boxes.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) })?.value else { return nil }
        let n = Double(box.count)
        return CoverColor(r: box.map(\.r).reduce(0, +) / n, g: box.map(\.g).reduce(0, +) / n, b: box.map(\.b).reduce(0, +) / n)
    }

    /// How light the lower half of the picture is (where the title goes), 0…1.
    public static func lowerLuminance(_ data: Data) -> Double? {
        guard let p = pixels(data) else { return nil }
        var sum = 0.0, n = 0
        for y in (p.height / 2)..<p.height {
            for x in 0..<p.width {
                let i = (y * p.width + x) * 4
                let c = CoverColor(r: Double(p.rgba[i]) / 255, g: Double(p.rgba[i + 1]) / 255, b: Double(p.rgba[i + 2]) / 255)
                sum += c.luminance
                n += 1
            }
        }
        return n > 0 ? sum / Double(n) : nil
    }

    /// The waveform's colour: the title graphic's main colour (Blood on the Linen's red), else
    /// the still's, lifted so it shows on the darkened still, else a grey. Never white.
    public static func waveformColor(title: Data?, still: Data?) -> CoverColor {
        if let title, let c = dominant(title) { return c }
        if let still, let c = dominant(still) { return c.lifted(to: 0.75) }
        return neutralAccent
    }

    /// A title written as text: a light tint of the still's colour over a dark still (what it is
    /// under `opacity` over black), a dark shade over a light one; white on the black cover.
    public static func textColor(still: Data?, opacity: Double) -> CoverColor {
        guard let still, let light = lowerLuminance(still) else { return .white }
        let base = dominant(still)
        if light * opacity > 0.5 { return (base ?? .black).mixed(with: .black, 0.8) }
        return (base ?? .white).mixed(with: .white, 0.85)
    }

    /// A picture's size in pixels; nil when it can't be read.
    public static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var w = props[kCGImagePropertyPixelWidth] as? Int, var h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        // An EXIF orientation of 5–8 turns the picture: Glimmer shows it turned.
        if let o = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(o) { swap(&w, &h) }
        return CGSize(width: w, height: h)
    }
}
