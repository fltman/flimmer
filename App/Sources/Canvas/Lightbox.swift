import SwiftUI
import AppKit
import AVKit
import SparkKit

/// Full-window viewer for canvas media. ← → step through the visible media nodes, Esc closes.
///
/// Pictures zoom with pinch, scroll wheel, double-click, the − / + buttons or keys (0 resets)
/// and pan by dragging or two-finger scrolling when zoomed in; stepping resets the zoom.
/// L("lightbox.save") downloads the original file. With a `session`, L("lightbox.info") (I) opens the
/// `PromptInfoPanel` beside the picture. Upscaled pictures can be compared with their original.
struct Lightbox: View {
    let canvas: CanvasModel
    @Binding var nodeId: String?
    let resolveURL: (String) -> URL?
    /// Needed for the information panel (prompt reuse, lineage, stored AI description).
    var session: ProjectSession? = nil

    @State private var player: AVPlayer?
    @State private var zoom = ViewerZoom()
    @State private var viewport = CGSize(width: 1, height: 1)
    @AppStorage("lightbox.showInfo") private var showInfo = false
    @State private var comparing: UpscaleComparison?
    @State private var saveStatus: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    private static let space = "lightbox.picture"

    private var media: [CanvasNode] {
        canvas.visibleNodes.filter { ($0.type == .image || $0.type == .video) && $0.url != nil }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }

    var body: some View {
        let list = media
        let index = list.firstIndex { $0.id == nodeId }
        let node = index.map { list[$0] }
        ZStack {
            if let comparing {
                UpscaleCompareView(comparison: comparing, resolveURL: resolveURL) { self.comparing = nil; focused = true }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        topBar(node, position: index.map { $0 + 1 }, of: list.count)
                        ZStack {
                            Rectangle().fill(Color.viewerBackground)
                                // action: canvasPanels.ljusladanStanga
                                .onTapGesture { close() }
                                .accessibilityHidden(true)
                            if let node, let gone = canvas.mediaAvailability(of: node) {
                                // The file is not on the server: say so, never a black player.
                                VStack(spacing: 14) {
                                    MissingMediaPlaceholder(availability: gone, isVideo: node.type == .video || (node.url.map(APIClient.isFilmFile) ?? false),
                                                            resolveURL: resolveURL)
                                    caption(node)
                                }
                                .padding(.horizontal, list.count > 1 ? 84 : 32).padding(.vertical, 20)
                            } else if let node, let url = node.url.flatMap(resolveURL) {
                                VStack(spacing: 14) {
                                    viewer(url)
                                    caption(node)
                                }
                                .padding(.horizontal, list.count > 1 ? 84 : 32).padding(.vertical, 20)
                            }
                            if list.count > 1 {
                                HStack {
                                    navButton("chevron.left", label: L("lightbox.previous"), disabled: (index ?? 0) == 0) { step(-1, in: list) }
                                    Spacer()
                                    navButton("chevron.right", label: L("lightbox.next"), disabled: (index ?? list.count) >= list.count - 1) { step(1, in: list) }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                    }
                    if showInfo, let session, let node {
                        Divider()
                        PromptInfoPanel(session: session, node: node) { showInfo = false; focused = true }
                            .frame(width: 340)
                            .background(.background)
                            .transition(.move(edge: .trailing))
                    }
                }
            }
        }
        .background(Color.viewerBackground)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onDisappear { player?.pause() }
        .onChange(of: nodeId) { zoom.reset(); comparing = nil; saveStatus = nil }
        // The keys the Kortkommandon window lists (`LightboxKeys`, SparkKit).
        // action: canvasPanels.ljusladanForegaendeNasta
        .onKeyPress(.leftArrow) { handle(.leftArrow, list: list) }
        // action: canvasPanels.ljusladanForegaendeNasta
        .onKeyPress(.rightArrow) { handle(.rightArrow, list: list) }
        // action: canvasPanels.ljusladanStanga
        .onKeyPress(.escape) { handle(.escape, list: list) }
        // action: canvasPanels.ljusladanInfoI, canvasPanels.ljusladanZooma
        .onKeyPress(characters: CharacterSet(charactersIn: LightboxKeys.characters)) { press in
            guard let c = press.characters.first else { return .ignored }
            return handle(.character(c), list: list)
        }
        // A container of its own: without it the identifier is handed to every child and replaces
        // theirs (seen on screen: no `lightbox.close`, no `media.missingPlaceholder`).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lightbox")
    }

    // MARK: Parts

    @ViewBuilder private func viewer(_ url: URL) -> some View {
        if ImagePipeline.isModel3D(url) {
            // A glTF model turns in 3D instead of zooming as a picture.
            // action: canvasPanels.ljusladanVridaEn3dModell
            GLTFModelViewer(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 6))
                .accessibilityIdentifier("lightbox.model3d")
        } else if ImagePipeline.isVideo(url) {
            // action: canvasPanels.ljusladanSpelaVideoMedLjud
            PlayerView(player: player)
                .onAppear { start(url) }
                .onChange(of: url) { _, new in start(new) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geometry in
                ZoomablePicture(url: url, zoom: $zoom, viewport: geometry.size, space: Self.space, label: L("lightbox.image"))
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .coordinateSpace(.named(Self.space))
                    .onAppear { viewport = geometry.size }
                    .onChange(of: geometry.size) { _, new in viewport = new }
            }
            .clipped()
            .background(ViewerInput { event in zoom.apply(event, viewport: viewport) })
            .pointerStyle(zoom.canPan ? .grabIdle : nil)
        }
    }

    private func topBar(_ node: CanvasNode?, position: Int?, of total: Int) -> some View {
        let isVideo = node.flatMap { $0.url.flatMap(resolveURL) }.map(ImagePipeline.isVideo) ?? false
        return HStack(spacing: 10) {
            if let position { Text(L("canvas.filter.count", Localization.number(Double(position)), Localization.number(Double(total)))).monospacedDigit().foregroundStyle(.secondary) }
            if let name = node?.data["filename"]?.stringValue, !name.isEmpty {
                Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            // White on the solid fill (WCAG 4.78:1 dark, 6.29:1 light), like filled buttons.
            if node.flatMap({ $0.url.flatMap(resolveURL) }).map(ImagePipeline.isModel3D) == true {
                Text("3D").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.sparkAccentFill, in: .capsule).foregroundStyle(.white)
            }
            if isVideo {
                Text(L("lightbox.video")).font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.sparkAccentFill, in: .capsule).foregroundStyle(.white)
            }
            if let saveStatus {
                Text(saveStatus).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityIdentifier("lightbox.saveStatus")
            }
            Spacer()
            if let node {
                if let comparison = node.upscaleComparison {
                    // action: canvasPanels.oppnaUppskalningsjamforelsen
                    Button(L("canvas.menu.compare"), systemImage: "rectangle.split.2x1") { comparing = comparison }
                        .help(L("lightbox.compare.help"))
                        .accessibilityIdentifier("lightbox.compare")
                }
                if session != nil {
                    // action: canvasPanels.ljusladanInfoI
                    Toggle(L("lightbox.info"), systemImage: "info.circle", isOn: Binding(
                        get: { showInfo }, set: { new in withAnimation(.snappy(duration: 0.2)) { showInfo = new } }))
                        .toggleStyle(.button)
                        .help(L("lightbox.info.help"))
                        .accessibilityIdentifier("lightbox.info")
                }
                if !isVideo, !(node.url.flatMap(resolveURL).map(ImagePipeline.isModel3D) ?? false) {
                    // action: canvasPanels.ljusladanZooma
                    ZoomControls(zoom: $zoom, viewport: viewport, id: "lightbox")
                }
                // action: canvasPanels.ljusladanSparaOriginalet
                Button(L("lightbox.save"), systemImage: "square.and.arrow.down") { save(node) }
                    .disabled(saving)
                    .help(L("lightbox.save.help"))
                    .accessibilityIdentifier("lightbox.save")
            }
            // action: canvasPanels.ljusladanStanga
            Button(L("common.close"), systemImage: "xmark") { close() }
                .keyboardShortcut(.cancelAction)
                .help(L("lightbox.close.help"))
                .accessibilityIdentifier("lightbox.close")
        }
        // Each button is at least 24×24 pt (the cross was 10×10): `HitTarget`.
        .labelStyle(.iconOnlyHitTarget)
        .buttonStyle(.borderless)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
    }

    private func caption(_ node: CanvasNode) -> some View {
        VStack(spacing: 4) {
            if let prompt = node.prompt, !prompt.isEmpty {
                Text(prompt).font(.callout).multilineTextAlignment(.center).lineLimit(3)
                    .textSelection(.enabled)
            }
            let details = [node.data["model"]?.stringValue, node.data["generatedByName"]?.stringValue].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 800)
    }

    private func navButton(_ icon: String, label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        // action: canvasPanels.ljusladanForegaendeNasta
        Button(action: action) {
            Image(systemName: icon).font(.title2.weight(.semibold)).frame(width: 46, height: 46)
                .background(.regularMaterial, in: .circle)
                .overlay(Circle().strokeBorder(.primary.opacity(0.3), lineWidth: 1))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.45 : 1)
        .disabled(disabled)
        .help(disabled ? L("lightbox.nav.noMore", label) : "\(label) (\(icon == "chevron.left" ? "←" : "→"))")
        .accessibilityLabel(label)
        .accessibilityIdentifier(icon == "chevron.left" ? "lightbox.previous" : "lightbox.next")
    }

    // MARK: Actions

    /// A key press, through the table the Kortkommandon window lists. While the upscale
    /// comparison is open only Esc is the lightbox's (it closes the comparison).
    private func handle(_ key: LightboxKeys.Key, list: [CanvasNode]) -> KeyPress.Result {
        guard let action = LightboxKeys.action(for: key) else { return .ignored }
        guard comparing == nil || action == .close else { return .ignored }
        switch action {
        case .previous: step(-1, in: list)
        case .next: step(1, in: list)
        case .close: close()
        case .toggleInfo:
            guard session != nil else { return .ignored }
            withAnimation(.snappy(duration: 0.2)) { showInfo.toggle() }
        case .zoomOut: withAnimation(.snappy(duration: 0.2)) { zoom.zoomOut(viewport: viewport) }
        case .resetZoom: withAnimation(.snappy(duration: 0.2)) { zoom.reset() }
        case .zoomIn: withAnimation(.snappy(duration: 0.2)) { zoom.zoomIn(viewport: viewport) }
        }
        return .handled
    }

    /// Esc and the close button: a comparison closes first, then the lightbox.
    private func close() {
        if comparing != nil { comparing = nil; focused = true } else { nodeId = nil }
    }

    private func step(_ delta: Int, in list: [CanvasNode]) {
        guard let i = list.firstIndex(where: { $0.id == nodeId }) else { return }
        let next = i + delta
        guard list.indices.contains(next) else { return }
        zoom.reset()
        nodeId = list[next].id
        canvas.selection = [list[next].id]
    }

    private func start(_ url: URL) {
        player?.pause()
        let p = PlaybackMute.player(url: url)
        p.play()
        player = p
    }

    /// Asks where to put the original file, then downloads it there.
    private func save(_ node: CanvasNode) {
        guard let source = node.url.flatMap(resolveURL) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = MediaDownload.suggestedFilename(for: node, url: source)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let chosen = panel.chosenURL()
        focused = true
        guard let destination = chosen else { return }
        saving = true
        saveStatus = L("lightbox.saving")
        Task {
            defer { saving = false }
            do {
                try await MediaDownload.save(from: source, to: destination)
                saveStatus = L("lightbox.saved", destination.lastPathComponent)
            } catch MediaDownload.Failure.server(let status) {
                saveStatus = L("lightbox.saveFailed.status", String(status))
            } catch {
                saveStatus = L("lightbox.saveFailed", UserFacingError.message(for: error))
            }
        }
    }
}
