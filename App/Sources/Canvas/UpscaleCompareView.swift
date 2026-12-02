import SwiftUI
import SparkKit

/// Before and after an upscale: the original and the upscaled picture in the same place, with
/// a divider to drag between them, side by side, or one faded over the other.
///
/// Self-contained: give it `node.upscaleComparison` and a way to resolve media URLs. It fills
/// the space it gets; Esc and the close button call `close`.
struct UpscaleCompareView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case divider, sideBySide, overlay
        var id: String { rawValue }
        var title: String {
            switch self {
            case .divider: L("upscaleCompare.mode.divider")
            case .sideBySide: L("upscaleCompare.mode.sideBySide")
            case .overlay: L("upscaleCompare.mode.overlay")
            }
        }
        var symbol: String {
            switch self {
            case .divider: "slider.horizontal.below.rectangle"
            case .sideBySide: "rectangle.split.2x1"
            case .overlay: "square.2.layers.3d"
            }
        }
    }

    let comparison: UpscaleComparison
    let resolveURL: (String) -> URL?
    let close: () -> Void

    @State private var mode = Mode.divider
    /// Where the divider is, 0 (all upscaled) … 1 (all original).
    @State private var split = 0.5
    @State private var overlayOpacity = 0.5
    @State private var zoom = ViewerZoom()
    @State private var viewport = CGSize(width: 1, height: 1)
    @FocusState private var focused: Bool

    /// Each picture's own space (pointer positions for zooming).
    private static let space = "upscaleCompare.picture"
    /// The divider view's space (where the divider is dragged to).
    private static let splitSpace = "upscaleCompare.split"

    private var upscaledTitle: String {
        comparison.scale.map { L("upscaleCompare.upscaled.by", Localization.number(Double($0))) } ?? L("promptInfo.upscaled")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let original = resolveURL(comparison.originalURL), let upscaled = resolveURL(comparison.upscaledURL) {
                GeometryReader { geometry in
                    let size = paneSize(in: geometry.size)
                    Group {
                        switch mode {
                        case .divider: dividerView(original: original, upscaled: upscaled, size: size)
                        case .sideBySide: sideBySide(original: original, upscaled: upscaled, size: size)
                        case .overlay: overlay(original: original, upscaled: upscaled, size: size)
                        }
                    }
                    .onAppear { viewport = size }
                    .onChange(of: size) { _, new in viewport = new }
                }
                .background(ViewerInput { zoom.apply($0, viewport: viewport) })
            } else {
                ContentUnavailableView(L("upscaleCompare.failed"), systemImage: "photo",
                                       description: Text(L("upscaleCompare.failed.text")))
            }
        }
        .background(Color.viewerBackground)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        // action: canvasPanels.stangaJamforelsen
        .onKeyPress(.escape) { close(); return .handled }
        // action: canvasPanels.zoomaIJamforelsen
        .onKeyPress(characters: CharacterSet(charactersIn: "+=-0")) { press in
            withAnimation(.snappy(duration: 0.2)) {
                switch press.characters {
                case "-": zoom.zoomOut(viewport: viewport)
                case "0": zoom.reset()
                default: zoom.zoomIn(viewport: viewport)
                }
            }
            return .handled
        }
        .onChange(of: mode) { zoom.reset() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("upscaleCompare")
    }

    /// One picture's share of the viewer: half of it side by side, else all of it.
    private func paneSize(in size: CGSize) -> CGSize {
        mode == .sideBySide ? CGSize(width: max(1, (size.width - 1) / 2), height: size.height) : size
    }

    private var header: some View {
        HStack(spacing: 12) {
            Label(comparison.scale.map { L("upscaleCompare.title.by", Localization.number(Double($0))) } ?? L("upscaleCompare.title"), systemImage: "arrow.up.left.and.arrow.down.right")
                .font(.headline)
            // action: canvasPanels.jamforelsensLage
            Picker(L("upscaleCompare.view"), selection: $mode) {
                ForEach(Mode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .sparkSegmented().labelsHidden().fixedSize()
            .accessibilityIdentifier("upscaleCompare.mode")
            if mode == .overlay {
                // action: canvasPanels.opacitet
                Slider(value: $overlayOpacity, in: 0...1) { Text(L("upscaleCompare.opacity")) }
                    .labelsHidden().frame(width: 140)
                    .help(L("upscaleCompare.opacity.help"))
                    .accessibilityIdentifier("upscaleCompare.opacity")
                Text(SpokenValue.percent(overlayOpacity)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            // action: canvasPanels.zoomaIJamforelsen
            ZoomControls(zoom: $zoom, viewport: viewport, id: "upscaleCompare")
            // action: canvasPanels.stangaJamforelsen
            Button(L("common.close"), systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .help(L("upscaleCompare.close.help"))
                .accessibilityIdentifier("upscaleCompare.close")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
    }

    private func picture(_ url: URL, label: String, size: CGSize) -> some View {
        ZoomablePicture(url: url, zoom: $zoom, viewport: size, space: Self.space, label: label)
            .frame(width: size.width, height: size.height)
            .clipped()
            .coordinateSpace(.named(Self.space))
    }

    private func tag(_ text: String, accent: Bool = false) -> some View {
        Text(text).font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.regularMaterial, in: .capsule)
            .foregroundStyle(accent ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
            .padding(10)
    }

    // MARK: Modes

    private func dividerView(original: URL, upscaled: URL, size: CGSize) -> some View {
        let x = size.width * split
        return ZStack(alignment: .topLeading) {
            picture(upscaled, label: upscaledTitle, size: size)
            // The original covers the part to the left of the divider.
            picture(original, label: L("upscaleCompare.original"), size: size)
                .mask(alignment: .leading) { Rectangle().frame(width: max(0, x)) }
                .allowsHitTesting(false)
            tag(L("upscaleCompare.original")).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            tag(upscaledTitle, accent: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            dividerHandle(height: size.height)
                .position(x: x, y: size.height / 2)
                // action: canvasPanels.draDelaren
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.splitSpace)).onChanged { drag in
                    split = min(1, max(0, drag.location.x / max(size.width, 1)))
                })
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(.named(Self.splitSpace))
    }

    private func dividerHandle(height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(.primary.opacity(0.85)).frame(width: 2, height: height)
            Image(systemName: "arrow.left.and.right")
                .font(.caption.weight(.bold))
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: .circle)
                .overlay(Circle().strokeBorder(.primary.opacity(0.6), lineWidth: 1.5))
        }
        .frame(width: 30, height: height)
        .contentShape(.rect)
        .pointerStyle(.columnResize)
        .help(L("upscaleCompare.drag.help"))
        .accessibilityElement()
        .accessibilityLabel(L("upscaleCompare.divider"))
        .accessibilityValue(L("upscaleCompare.divider.value", count: Int((split * 100).rounded())))
        .accessibilityAdjustableAction { direction in
            split = min(1, max(0, split + (direction == .increment ? 0.05 : -0.05)))
        }
        .accessibilityIdentifier("upscaleCompare.divider")
    }

    private func sideBySide(original: URL, upscaled: URL, size: CGSize) -> some View {
        HStack(spacing: 0) {
            picture(original, label: L("upscaleCompare.original"), size: size)
                .overlay(alignment: .topLeading) { tag(L("upscaleCompare.original")) }
            Divider()
            picture(upscaled, label: upscaledTitle, size: size)
                .overlay(alignment: .topLeading) { tag(upscaledTitle, accent: true) }
        }
    }

    private func overlay(original: URL, upscaled: URL, size: CGSize) -> some View {
        ZStack {
            picture(original, label: L("upscaleCompare.original"), size: size)
            picture(upscaled, label: upscaledTitle, size: size)
                .opacity(overlayOpacity)
                .allowsHitTesting(false)
            tag(L("upscaleCompare.originalUnder")).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            tag(L("upscaleCompare.upscaled.opacity", upscaledTitle, SpokenValue.percent(overlayOpacity)), accent: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .frame(width: size.width, height: size.height)
    }
}
