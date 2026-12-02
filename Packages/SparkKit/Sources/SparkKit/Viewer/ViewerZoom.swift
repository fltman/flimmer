import Foundation
import CoreGraphics

/// Zoom and pan of one picture in a viewer (lightbox, upscale compare).
///
/// The picture is drawn fitted to the viewport, scaled by `scale` around the viewport's
/// centre and then moved by `offset`. Points are measured from the viewport's centre.
public struct ViewerZoom: Sendable, Hashable {
    public static let minScale = 0.2
    public static let maxScale = 8.0
    /// One step of a zoom button or key, as in the web lightbox.
    public static let step = 1.3

    public private(set) var scale: Double = 1
    public private(set) var offset: CGSize = .zero

    public init() {}

    public var isZoomed: Bool { abs(scale - 1) > 0.001 }
    /// Panning only means something when the picture is larger than the viewport.
    public var canPan: Bool { scale > 1.001 }
    public var percent: Int { Int((scale * 100).rounded()) }
    public var canZoomIn: Bool { scale < Self.maxScale - 0.001 }
    public var canZoomOut: Bool { scale > Self.minScale + 0.001 }

    public mutating func reset() {
        scale = 1
        offset = .zero
    }

    /// Multiplies the zoom by `factor`, keeping the picture point under `anchor` where it is.
    public mutating func zoom(by factor: Double, anchor: CGPoint = .zero, viewport: CGSize) {
        setScale(scale * factor, anchor: anchor, viewport: viewport)
    }

    public mutating func setScale(_ target: Double, anchor: CGPoint = .zero, viewport: CGSize) {
        guard target.isFinite, scale > 0 else { return }
        var next = min(max(target, Self.minScale), Self.maxScale)
        if abs(next - 1) < 0.02 { next = 1 }   // settle on 100 % rather than 99 % or 101 %
        let ratio = next / scale
        offset = CGSize(width: anchor.x - (anchor.x - offset.width) * ratio,
                        height: anchor.y - (anchor.y - offset.height) * ratio)
        scale = next
        clamp(viewport)
    }

    public mutating func zoomIn(viewport: CGSize) { zoom(by: Self.step, viewport: viewport) }
    public mutating func zoomOut(viewport: CGSize) { zoom(by: 1 / Self.step, viewport: viewport) }

    /// Double-click: in to 200 % at the pointer, or back to the whole picture.
    public mutating func toggle(anchor: CGPoint, viewport: CGSize) {
        if isZoomed { reset() } else { setScale(2, anchor: anchor, viewport: viewport) }
    }

    public mutating func pan(by delta: CGSize, viewport: CGSize) {
        guard canPan else { return }
        offset.width += delta.width
        offset.height += delta.height
        clamp(viewport)
    }

    /// Keeps the picture from being dragged out of view: it can move by at most the amount
    /// it overflows the viewport on each side, and is centred when it doesn't overflow.
    private mutating func clamp(_ viewport: CGSize) {
        let limitX = max(0, viewport.width * (scale - 1) / 2)
        let limitY = max(0, viewport.height * (scale - 1) / 2)
        offset.width = min(max(offset.width, -limitX), limitX)
        offset.height = min(max(offset.height, -limitY), limitY)
    }
}
