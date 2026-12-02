import AppKit
import QuartzCore
import SparkKit

/// What a node's look depends on besides its own data.
nonisolated struct NodeExtras: Equatable {
    /// "3 bilder, 1 lapp" on a collapsed group's card.
    var groupSummary: String?
    /// A wormhole that the dragged nodes would fall into on release.
    var highlighted = false
    /// Colour (hex) of a collaborator who has the node selected.
    var remoteSelectionColor: String?
    /// The audio node that is playing.
    var audioPlaying = false
    /// The node's file is not on the server any more (SparkKit `MediaAvailability`).
    var media: MediaAvailability?
    /// An HDR film, shown and rendered in SDR (SparkKit `HDRVideo`): "▶ HDR" on its play mark.
    var hdr = false
}

/// Renders one canvas node. Content is rebuilt only when the node's content changes;
/// geometry updates are cheap.
nonisolated final class NodeLayer: CALayer {
    let kind: CanvasNode.Kind
    private var lastContent: [String: JSONValue]?
    private var lastExtras = NodeExtras()
    private var lastSize: CGSize = .zero
    private var requestedPixel: CGFloat = 0
    private var loadingURL: URL?

    private let selectionLayer = CAShapeLayer()
    private let textLayer = CATextLayer()
    private let badgeLayer = CATextLayer()
    private let shapeLayer = CAShapeLayer()
    private let remoteLayer = CAShapeLayer()
    private let chevronLayer = CATextLayer()
    /// "Originalet finns inte kvar" over a thumbnail, or the placeholder's text.
    private let missingLayer = CATextLayer()
    private var missing: MediaAvailability?
    /// How the mark was last drawn (words, or the sign alone at a small zoom): `MissingMarkLayout`.
    private var markLayout: MissingMarkLayout?
    /// The mark is the sign alone: the words are the node's help (`CanvasNSView` shows them as a tooltip).
    var missingMarkIsSymbolOnly: Bool { missing != nil && markLayout?.form == .symbol }

    nonisolated init(kind: CanvasNode.Kind) {
        self.kind = kind
        super.init()
        anchorPoint = .zero
        masksToBounds = false
        actions = Self.noActions
        missingLayer.isHidden = true
        missingLayer.isWrapped = true
        missingLayer.alignmentMode = .center
        for l in [shapeLayer, textLayer, badgeLayer, chevronLayer, missingLayer, remoteLayer, selectionLayer] as [CALayer] {
            l.actions = Self.noActions
            addSublayer(l)
        }
        selectionLayer.fillColor = nil
        selectionLayer.isHidden = true
        textLayer.isWrapped = true
        textLayer.truncationMode = .end
        badgeLayer.isHidden = true
        chevronLayer.isHidden = true
        chevronLayer.alignmentMode = .center
        remoteLayer.fillColor = nil
        remoteLayer.isHidden = true
        shapeLayer.fillColor = nil
    }

    nonisolated override init(layer: Any) {
        kind = (layer as? NodeLayer)?.kind ?? .image
        super.init(layer: layer)
    }

    @available(*, unavailable) nonisolated required init?(coder: NSCoder) { fatalError() }

    nonisolated(unsafe) private static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "transform": NSNull(),
        "hidden": NSNull(), "path": NSNull(), "string": NSNull(), "frame": NSNull(),
        "backgroundColor": NSNull(), "borderWidth": NSNull(), "lineWidth": NSNull(),
    ]

    func configure(_ node: CanvasNode, selected: Bool, zoom: CGFloat, force: Bool, palette: CanvasPalette,
                   resolveURL: (String) -> URL?, backingScale: CGFloat, extras: NodeExtras = NodeExtras()) {
        let collapsed = node.type == .group && node.isCollapsed
        let size = collapsed ? CanvasNode.collapsedGroupSize : CGSize(width: max(node.width, 1), height: max(node.height, 1))
        bounds = CGRect(origin: .zero, size: size)
        position = CGPoint(x: node.x, y: node.y)
        setAffineTransform(node.rotation == 0 ? .identity : CGAffineTransform(rotationAngle: node.rotation * .pi / 180))
        contentsScale = backingScale

        let contentChanged = force || lastContent != node.data || lastSize != size || lastExtras != extras
        if contentChanged {
            lastContent = node.data
            lastSize = size
            lastExtras = extras
            selectionLayer.strokeColor = palette.accent.cgColor
            configureContent(node, palette: palette, extras: extras, zoom: zoom)
        } else if let missing, MissingMarkLayout.choose(mark: missing.mark, nodeSize: size, zoom: zoom, wraps: missing == .missing) != markLayout {
            // The zoom changed what fits: the words, or the sign alone.
            showMissing(missing, in: node, zoom: zoom)
        }
        if kind == .image || kind == .video {
            loadImageIfNeeded(node, zoom: zoom, resolveURL: resolveURL, backingScale: backingScale)
        }
        // Keep text crisp when zoomed in.
        let textScale = backingScale * max(zoom, 1)
        if textLayer.contentsScale != textScale {
            for l in [textLayer, badgeLayer, chevronLayer, missingLayer] { l.contentsScale = textScale }
        }

        // Pen strokes have no size and lines may run up or left of their origin: frame what
        // they really cover.
        let outline = [.freehand, .line, .arrow].contains(node.type)
            ? node.bounds.offsetBy(dx: -node.x, dy: -node.y).insetBy(dx: -4, dy: -4) : bounds
        selectionLayer.isHidden = !selected
        if selected {
            let inset = -3 / zoom
            selectionLayer.lineWidth = 2 / zoom
            selectionLayer.path = CGPath(roundedRect: outline.insetBy(dx: inset, dy: inset),
                                         cornerWidth: 4 / zoom, cornerHeight: 4 / zoom, transform: nil)
        }
        // Someone else's selection: dashed, in their colour, a little outside our own.
        if let hex = extras.remoteSelectionColor {
            remoteLayer.isHidden = false
            remoteLayer.strokeColor = (NSColor(hex: hex) ?? .systemPink).cgColor
            remoteLayer.lineWidth = 2 / zoom
            remoteLayer.lineDashPattern = [NSNumber(value: Double(6 / zoom)), NSNumber(value: Double(4 / zoom))]
            let inset = -7 / zoom
            remoteLayer.path = CGPath(roundedRect: outline.insetBy(dx: inset, dy: inset),
                                      cornerWidth: 6 / zoom, cornerHeight: 6 / zoom, transform: nil)
        } else {
            remoteLayer.isHidden = true
        }
    }

    private func configureContent(_ node: CanvasNode, palette: CanvasPalette, extras: NodeExtras, zoom: CGFloat) {
        textLayer.isHidden = true
        shapeLayer.isHidden = true
        badgeLayer.isHidden = true
        chevronLayer.isHidden = true
        missingLayer.isHidden = true
        // Every node that shows a file: a picture, a film, a 3D model, a sound.
        missing = (kind == .image || kind == .video || kind == .audio) ? extras.media : nil
        markLayout = nil
        borderWidth = 0
        cornerRadius = 0
        backgroundColor = nil
        shadowOpacity = 0

        switch kind {
        case .image, .video:
            backgroundColor = palette.mediaPlaceholder
            cornerRadius = 4
            masksToBounds = true
            contentsGravity = .resizeAspectFill
            // The web client stores uploaded videos as `image` nodes with a video URL.
            let isVideoURL = node.url.map(APIClient.isFilmFile) ?? false
            if kind == .video || isVideoURL {
                showBadge(extras.hdr ? "▶ \(L("hdr.badge"))" : "▶", in: node)
            } else if node.url.map(GLTFFile.isModel) == true {
                showBadge("3D", in: node)
            }
            if let missing { showMissing(missing, in: node, zoom: zoom) }
        case .stickyNote:
            // Web palette from StickyNote.tsx; `color` is a name, hex accepted as fallback.
            let named = ["yellow": "#fef08a", "green": "#bbf7d0", "blue": "#bfdbfe",
                         "pink": "#fbcfe8", "purple": "#ddd6fe", "orange": "#fed7aa"]
            let hex = node.color.map { named[$0] ?? $0 } ?? named["yellow"]!
            backgroundColor = (NSColor(hex: hex) ?? NSColor(hex: "#fef08a")!).cgColor
            cornerRadius = 6
            shadowOpacity = 0.25
            shadowRadius = 6
            shadowOffset = CGSize(width: 0, height: 2)
            // A paper note: the same pastel with dark text on a dark board and on a light one.
            showText(node.text ?? "", size: CGFloat(node.data["fontSize"]?.doubleValue ?? 16), color: .black, inset: 12)
        case .textLabel:
            let color = node.color.flatMap(NSColor.init(hex:)).map(palette.legible) ?? palette.text
            showText(node.text ?? "", size: CGFloat(node.data["fontSize"]?.doubleValue ?? 18), color: color, inset: 0)
        case .group where node.isCollapsed:
            // A card standing in for the hidden contents (`CanvasGroup.tsx`).
            backgroundColor = palette.mediaPlaceholder
            borderColor = palette.accent.withAlphaComponent(0.7).cgColor
            borderWidth = 1.5
            cornerRadius = 8
            let card = NSMutableAttributedString(string: (node.label ?? L("canvas.layer.group")) + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: palette.text])
            card.append(NSAttributedString(string: extras.groupSummary ?? "", attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: palette.text.withAlphaComponent(0.65)]))
            textLayer.isHidden = false
            textLayer.string = card
            textLayer.frame = CGRect(x: 12, y: 12, width: bounds.width - 52, height: bounds.height - 16)
            showChevron("▸", in: CGRect(x: bounds.width - 34, y: (bounds.height - 26) / 2, width: 26, height: 26), palette: palette)
        case .group:
            backgroundColor = palette.accent.withAlphaComponent(0.08).cgColor
            borderColor = palette.accent.withAlphaComponent(0.6).cgColor
            borderWidth = 1.5
            cornerRadius = 8
            showText(node.label ?? L("canvas.layer.group"), size: 18, color: palette.text, inset: 10, alignTop: true)
            textLayer.frame.size.width = max(10, bounds.width - 54)
            showChevron("▾", in: CGRect(x: bounds.width - 34, y: 6, width: 26, height: 26), palette: palette)
        case .wormhole:
            let tint = node.color.flatMap(NSColor.init(hex:)) ?? NSColor(hex: CanvasNode.defaultPortalColor)!
            backgroundColor = tint.withAlphaComponent(extras.highlighted ? 0.5 : 0.25).cgColor
            borderColor = tint.cgColor
            borderWidth = extras.highlighted ? 5 : 2
            cornerRadius = min(bounds.width, bounds.height) / 2
            if extras.highlighted {
                shadowColor = tint.cgColor
                shadowOpacity = 0.9
                shadowRadius = 18
                shadowOffset = .zero
            }
            showText(node.label ?? L("canvas.layer.portal"), size: 16, color: palette.text, inset: 16)
            textLayer.alignmentMode = .center
            textLayer.frame = CGRect(x: 12, y: bounds.height / 2 - 22, width: bounds.width - 24, height: 44)
        case .audio:
            backgroundColor = NSColor.systemTeal.withAlphaComponent(0.3).cgColor
            borderColor = NSColor.systemTeal.withAlphaComponent(extras.audioPlaying ? 0.9 : 0.4).cgColor
            borderWidth = extras.audioPlaying ? 2 : 1
            cornerRadius = 8
            let side = min(36, bounds.height - 16)
            let titled = NSMutableAttributedString(string: node.audioTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: palette.text])
            if let duration = node.audioDurationLabel {
                titled.append(NSAttributedString(string: "  " + duration, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: palette.text.withAlphaComponent(0.65)]))
            }
            textLayer.isHidden = false
            textLayer.isWrapped = false
            textLayer.string = titled
            textLayer.frame = CGRect(x: side + 20, y: 8, width: bounds.width - side - 28, height: 18)
            // Waveform under the title, mirrored around a centre line.
            let wave = CGRect(x: side + 20, y: 30, width: bounds.width - side - 28, height: bounds.height - 38)
            shapeLayer.isHidden = false
            shapeLayer.frame = bounds
            shapeLayer.path = Self.waveformPath(node.waveform, in: wave)
            shapeLayer.fillColor = NSColor.systemTeal.withAlphaComponent(0.85).cgColor
            shapeLayer.strokeColor = nil
            shapeLayer.lineDashPattern = nil
            showChevron(extras.audioPlaying ? "❚❚" : "▶", in: CGRect(x: 10, y: (bounds.height - side) / 2, width: side, height: side),
                        palette: palette, round: true)
            // A sound whose file is gone says so over its waveform.
            if let missing { showMissing(missing, in: node, zoom: zoom) }
        case .shape, .line, .arrow, .freehand:
            shapeLayer.isHidden = false
            shapeLayer.frame = bounds
            shapeLayer.path = ShapePath.path(for: node, in: bounds)
            shapeLayer.strokeColor = (node.data["strokeColor"]?.stringValue.flatMap(NSColor.init(hex:)).map(palette.legible) ?? palette.text).cgColor
            shapeLayer.lineWidth = CGFloat(node.data["strokeWidth"]?.doubleValue ?? 2)
            // "transparent" (the web default) fails hex parsing and yields no fill.
            shapeLayer.fillColor = node.data["fillColor"]?.stringValue.flatMap(NSColor.init(hex:))?.cgColor
            shapeLayer.lineDashPattern = node.data["dashed"]?.boolValue == true ? [8, 6] : nil
            shapeLayer.lineCap = .round
            shapeLayer.lineJoin = .round
        }
    }

    /// A small glyph button drawn on the node (group open/close, audio play).
    private func showChevron(_ glyph: String, in rect: CGRect, palette: CanvasPalette, round: Bool = false) {
        chevronLayer.isHidden = false
        chevronLayer.frame = rect
        chevronLayer.cornerRadius = round ? rect.height / 2 : 6
        chevronLayer.backgroundColor = palette.text.withAlphaComponent(0.12).cgColor
        chevronLayer.string = NSAttributedString(string: glyph, attributes: [
            .font: NSFont.systemFont(ofSize: rect.height * 0.5, weight: .bold), .foregroundColor: palette.text,
            .baselineOffset: rect.height * 0.08])
    }

    static func waveformPath(_ samples: [Double], in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard rect.width > 0, rect.height > 0 else { return path }
        let values = samples.isEmpty ? Array(repeating: 0.08, count: 2) : samples
        let count = min(values.count, 120)
        let step = Double(values.count) / Double(count)
        let mid = rect.midY, amp = rect.height / 2
        func x(_ i: Int) -> CGFloat { rect.minX + CGFloat(i) / CGFloat(max(count - 1, 1)) * rect.width }
        func v(_ i: Int) -> CGFloat { CGFloat(max(0.04, min(1, values[Int(Double(i) * step)]))) }
        path.move(to: CGPoint(x: x(0), y: mid - v(0) * amp))
        for i in 1..<max(count, 2) where i < count { path.addLine(to: CGPoint(x: x(i), y: mid - v(i) * amp)) }
        for i in stride(from: count - 1, through: 0, by: -1) { path.addLine(to: CGPoint(x: x(i), y: mid + v(i) * amp)) }
        path.closeSubpath()
        return path
    }

    private func showText(_ string: String, size: CGFloat, color: NSColor, inset: CGFloat, alignTop: Bool = true) {
        textLayer.isHidden = false
        textLayer.isWrapped = true
        textLayer.alignmentMode = .natural
        textLayer.string = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: color,
        ])
        textLayer.frame = bounds.insetBy(dx: inset, dy: inset)
    }

    private func showBadge(_ string: String, in node: CanvasNode) {
        badgeLayer.isHidden = false
        let text = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: max(14, min(node.width, node.height) * 0.12), weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        badgeLayer.string = text
        badgeLayer.alignmentMode = .center
        badgeLayer.backgroundColor = CGColor(gray: 0, alpha: 0.5)
        let side = max(28, min(node.width, node.height) * 0.2)
        badgeLayer.cornerRadius = side / 2
        // A round mark for one sign; a pill as wide as the words for more ("▶ HDR").
        let width = max(side, ceil(text.size().width) + side * 0.6)
        badgeLayer.frame = CGRect(x: 8, y: 8, width: width, height: side)
        showsHDR = string.count > 2
    }

    /// The play mark says HDR (`NodeExtras.hdr`).
    private(set) var showsHDR = false

    /// The file is not on the server: the mark as a strip along the bottom of the thumbnail,
    /// or, when nothing is left to show, the text in the middle of the placeholder. Where the
    /// words do not fit the node as it is on screen, the warning sign alone (never a cut
    /// sentence): `MissingMarkLayout` decides, from the node's size and the zoom.
    private func showMissing(_ state: MediaAvailability, in node: CanvasNode, zoom: CGFloat) {
        let layout = MissingMarkLayout.choose(mark: state.mark, nodeSize: bounds.size, zoom: zoom, wraps: state == .missing)
        markLayout = layout
        let size = CGFloat(layout.fontSize)
        missingLayer.isHidden = false
        missingLayer.isWrapped = layout.form == .text
        missingLayer.string = NSAttributedString(string: layout.form == .text ? "\(MissingMarkLayout.symbol) \(state.mark)" : MissingMarkLayout.symbol, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        missingLayer.backgroundColor = CGColor(gray: 0, alpha: 0.72)
        let height = size * 1.7
        // Nothing to show under the placeholder's text: the picture (if one was shown before) goes.
        if state == .missing, kind != .audio { contents = nil }
        guard layout.form == .text else {
            // The sign alone: a small square, bottom right over a thumbnail, centred on a placeholder.
            let side = min(height, bounds.width, bounds.height)
            missingLayer.cornerRadius = side / 5
            missingLayer.frame = state == .missing
                ? CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
                : CGRect(x: bounds.width - side, y: bounds.height - side, width: side, height: side)
            return
        }
        missingLayer.cornerRadius = 0
        switch state {
        case .originalMissing:
            missingLayer.frame = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
        case .missing:
            let box = min(bounds.height, height * CGFloat(layout.lines))
            missingLayer.frame = CGRect(x: 0, y: (bounds.height - box) / 2, width: bounds.width, height: box)
        }
    }

    /// Image the layer should show at the current zoom, if it needs a (larger) one.
    /// The caller fetches it and hands it back via `setImage(_:for:)`.
    private(set) var pendingImageRequest: (url: URL, maxPixel: CGFloat)?

    private func loadImageIfNeeded(_ node: CanvasNode, zoom: CGFloat, resolveURL: (String) -> URL?, backingScale: CGFloat) {
        pendingImageRequest = nil
        // A file that is gone is never asked for: its thumbnail if the server still has it, else nothing.
        if missing == .missing { loadingURL = nil; return }
        guard let path = missing?.thumbnail ?? node.thumbnailUrl ?? node.url, let url = resolveURL(path) else { return }
        let needed = max(node.width, node.height) * zoom * backingScale
        // Reload only when the URL changed or we need a meaningfully sharper decode.
        guard url != loadingURL || needed > requestedPixel * 1.5 else { return }
        loadingURL = url
        requestedPixel = needed
        pendingImageRequest = (url, needed)
    }

    func setImage(_ image: CGImage, for url: URL) {
        guard loadingURL == url else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = image
        CATransaction.commit()
    }
}

nonisolated enum ShapePath {
    /// Builds a path from the node's `data`. Points (if any) are relative to the node origin.
    static func path(for node: CanvasNode, in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        if case .array(let raw)? = node.data["points"] {
            let nums = raw.compactMap(\.doubleValue)
            let pts = stride(from: 0, to: nums.count - 1, by: 2).map { CGPoint(x: nums[$0], y: nums[$0 + 1]) }
            if let first = pts.first {
                path.move(to: first)
                pts.dropFirst().forEach { path.addLine(to: $0) }
                if node.type == .arrow, pts.count >= 2 {
                    addArrowHead(to: path, from: pts[pts.count - 2], to: pts[pts.count - 1],
                                 length: CGFloat(node.data["headSize"]?.doubleValue ?? 14))
                }
                return path
            }
        }
        // A pen stroke without points can't be drawn; shapes have no points.
        if node.type == .freehand { return path }
        switch node.data["shapeType"]?.stringValue ?? node.data["shape"]?.stringValue {
        case "ellipse", "circle": path.addEllipse(in: rect)
        default:
            if node.type == .line || node.type == .arrow {
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                if node.type == .arrow { addArrowHead(to: path, from: .zero, to: CGPoint(x: rect.maxX, y: rect.maxY)) }
            } else {
                path.addRect(rect)
            }
        }
        return path
    }

    static func addArrowHead(to path: CGMutablePath, from a: CGPoint, to b: CGPoint, length len: CGFloat = 14) {
        let angle = atan2(b.y - a.y, b.x - a.x)
        path.move(to: b)
        path.addLine(to: CGPoint(x: b.x - len * cos(angle - .pi / 7), y: b.y - len * sin(angle - .pi / 7)))
        path.move(to: b)
        path.addLine(to: CGPoint(x: b.x - len * cos(angle + .pi / 7), y: b.y - len * sin(angle + .pi / 7)))
    }
}

/// Dot grid drawn in view space; spacing adapts to zoom so it never gets too dense.
nonisolated final class CanvasGridLayer: CAShapeLayer {
    nonisolated override init() {
        super.init()
        actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }
    nonisolated override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) nonisolated required init?(coder: NSCoder) { fatalError() }

    func update(origin: CGPoint, zoom: CGFloat) {
        var spacing: CGFloat = 32
        while spacing * zoom < 16 { spacing *= 4 }
        let step = spacing * zoom
        let startX = -(origin.x * zoom).truncatingRemainder(dividingBy: step)
        let startY = -(origin.y * zoom).truncatingRemainder(dividingBy: step)
        let path = CGMutablePath()
        let r: CGFloat = 1
        var x = startX < 0 ? startX + step : startX
        while x < bounds.width {
            var y = startY < 0 ? startY + step : startY
            while y < bounds.height {
                path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                y += step
            }
            x += step
        }
        self.path = path
    }
}

nonisolated final class CollaboratorCursorLayer: CALayer {
    private let arrow = CAShapeLayer()
    private let tag = CATextLayer()
    private var configuredName: String?

    nonisolated override init() {
        super.init()
        actions = ["position": NSNull()]
        let p = CGMutablePath()
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: 0, y: 16))
        p.addLine(to: CGPoint(x: 4.5, y: 12))
        p.addLine(to: CGPoint(x: 11, y: 12))
        p.closeSubpath()
        arrow.path = p
        arrow.strokeColor = .white
        arrow.lineWidth = 1
        tag.frame = CGRect(x: 12, y: 14, width: 120, height: 18)
        tag.cornerRadius = 4
        tag.contentsScale = 2
        addSublayer(arrow)
        addSublayer(tag)
    }
    nonisolated override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) nonisolated required init?(coder: NSCoder) { fatalError() }

    func configure(name: String, colorHex: String) {
        guard configuredName != name + colorHex else { return }
        configuredName = name + colorHex
        let color = NSColor(hex: colorHex)?.cgColor ?? NSColor.systemPink.cgColor
        arrow.fillColor = color
        tag.backgroundColor = color
        let attr = NSAttributedString(string: " \(name) ", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.black,
        ])
        tag.string = attr
        tag.frame.size.width = attr.size().width + 4
    }
}

nonisolated extension NSColor {
    /// Parses `#RGB`, `#RRGGBB` or `#RRGGBBAA`.
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = CGFloat((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = CGFloat((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = CGFloat((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? CGFloat(v & 0xFF) / 255 : 1
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
}
