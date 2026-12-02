import SwiftUI
import AppKit
import SparkKit

/// Trackpad and mouse-wheel input for a viewer, with the pointer's position.
///
/// SwiftUI has no scroll-wheel gesture, and its magnify gesture doesn't say where the pointer
/// is in the viewer. This watches the window's events while the viewer is on screen and hands
/// over the ones that happen over it; it takes no clicks, so what lies under it keeps them.
struct ViewerInput: NSViewRepresentable {
    enum Event {
        /// Two-finger scroll on a trackpad: move the picture by this much.
        case pan(CGSize)
        /// Pinch, mouse wheel or ⌘-scroll: multiply the zoom by `factor` at `anchor`.
        case zoom(factor: Double, anchor: CGPoint)
        /// Two-finger double tap.
        case smartZoom(anchor: CGPoint)
    }

    /// `anchor` is measured from the centre of the viewer, y downwards.
    let handle: (Event) -> Void

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.handle = handle
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) {
        view.handle = handle
    }

    static func dismantleNSView(_ view: Catcher, coordinator: ()) {
        view.stop()
    }

    final class Catcher: NSView {
        var handle: ((Event) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] event in
                guard let self, self.take(event) else { return event }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// True when the event happened over this viewer and was used.
        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return false }
            let anchor = CGPoint(x: point.x - bounds.midX, y: isFlipped ? point.y - bounds.midY : bounds.midY - point.y)
            switch event.type {
            case .magnify:
                handle?(.zoom(factor: 1 + event.magnification, anchor: anchor))
            case .smartMagnify:
                handle?(.smartZoom(anchor: anchor))
            case .scrollWheel:
                if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
                    handle?(.pan(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)))
                } else {
                    let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 10 : event.scrollingDeltaY
                    guard delta != 0 else { return true }
                    handle?(.zoom(factor: pow(1.1, max(-4, min(4, delta))), anchor: anchor))
                }
            default:
                return false
            }
            return true
        }
    }
}

extension ViewerZoom {
    /// Applies trackpad or wheel input to the zoom of a viewer of this size.
    mutating func apply(_ event: ViewerInput.Event, viewport: CGSize) {
        switch event {
        case .pan(let delta): pan(by: delta, viewport: viewport)
        case .zoom(let factor, let anchor): zoom(by: factor, anchor: anchor, viewport: viewport)
        case .smartZoom(let anchor): toggle(anchor: anchor, viewport: viewport)
        }
    }
}

/// A picture fitted to the space it is given, drawn with a shared zoom and pan.
///
/// The picture itself takes drags (to pan when zoomed in) and double-clicks (zoom in at the
/// pointer and back); the empty space around it takes nothing.
struct ZoomablePicture: View {
    let url: URL
    @Binding var zoom: ViewerZoom
    /// The size of the viewer the zoom is clamped to.
    let viewport: CGSize
    /// Name of the viewer's coordinate space, so pointer positions don't scale with the picture.
    let space: String
    var label = L("lightbox.image")

    @State private var dragged = CGSize.zero

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
                    .accessibilityLabel(label)
                    .gesture(SpatialTapGesture(count: 2, coordinateSpace: .named(space)).onEnded { tap in
                        withAnimation(.snappy(duration: 0.2)) {
                            zoom.toggle(anchor: CGPoint(x: tap.location.x - viewport.width / 2, y: tap.location.y - viewport.height / 2),
                                        viewport: viewport)
                        }
                    })
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                        .onChanged { drag in
                            zoom.pan(by: CGSize(width: drag.translation.width - dragged.width,
                                                height: drag.translation.height - dragged.height), viewport: viewport)
                            dragged = drag.translation
                        }
                        .onEnded { _ in dragged = .zero }, isEnabled: zoom.canPan)
            } else if phase.error != nil {
                Label(L("viewer.loadFailed"), systemImage: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .scaleEffect(zoom.scale)
        .offset(zoom.offset)
    }
}

/// − 100 % + : the zoom controls of a viewer's top bar.
struct ZoomControls: View {
    @Binding var zoom: ViewerZoom
    let viewport: CGSize
    /// Prefix of the accessibility identifiers, e.g. `lightbox`.
    let id: String

    var body: some View {
        HStack(spacing: 2) {
            Button(L("canvas.zoomOut"), systemImage: "minus.magnifyingglass") {
                withAnimation(.snappy(duration: 0.2)) { zoom.zoomOut(viewport: viewport) }
            }
            .disabled(!zoom.canZoomOut)
            .help(L("viewer.zoomOut.help"))
            .accessibilityIdentifier("\(id).zoomOut")
            Button {
                withAnimation(.snappy(duration: 0.2)) { zoom.reset() }
            } label: {
                Text(CanvasText.percent(zoom.percent)).monospacedDigit().frame(minWidth: 48)
            }
            .help(L("viewer.resetZoom.help"))
            .accessibilityLabel(L("viewer.zoom.reset.spoken", count: zoom.percent))
            .accessibilityIdentifier("\(id).zoomReset")
            Button(L("canvas.zoomIn"), systemImage: "plus.magnifyingglass") {
                withAnimation(.snappy(duration: 0.2)) { zoom.zoomIn(viewport: viewport) }
            }
            .disabled(!zoom.canZoomIn)
            .help(L("viewer.zoomIn.help"))
            .accessibilityIdentifier("\(id).zoomIn")
        }
        .labelStyle(.iconOnly)
    }
}
