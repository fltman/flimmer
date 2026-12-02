import SwiftUI
import SparkKit

// MARK: - Menu bar hooks

extension FocusedValues {
    /// The canvas of the frontmost project window while it shows the canvas; nil otherwise.
    /// Lets the menu bar's commands (`CommandTarget`) reach the board.
    @Entry var canvasModel: CanvasModel?
    /// The prompt bar of the frontmost project window while it shows the canvas.
    @Entry var promptBarModel: PromptBarModel?
}

// MARK: - Floating controls

/// Everything that floats over the canvas: the timeline strip (top), collaborators (top
/// right), the tool palette (left), and the zoom control and prompt bar (bottom). It also
/// tells the canvas how much of it these controls cover, so zoom-to-fit keeps clear of them.
struct CanvasChrome: View {
    let session: ProjectSession
    var timelineHover = false
    /// Opens the workspace settings; nil hides the button in the missing-key notice.
    var openSettings: (() -> Void)?
    @Environment(AppSession.self) private var app
    @AppStorage(TimelineStrip.collapsedKey) private var stripCollapsed = false
    @State private var width: CGFloat = 0
    @State private var promptHeight: CGFloat = PromptBar.compactHeight
    // The view options are remembered between launches.
    @AppStorage("canvas.showGrid") private var storedGrid = true
    @AppStorage("canvas.showMinimap") private var storedMinimap = true
    @AppStorage("canvas.snapToGrid") private var storedSnap = false

    static let stripTopPadding = CanvasChromeLayout.stripTopPadding
    private static let edge = CanvasChromeLayout.edge
    private static let bottomPadding = CanvasChromeLayout.bottomPadding
    /// What the resting prompt bar shows above its field (its notice when it cannot send).
    @State private var promptExtra: CGFloat = 0

    /// Where the floating controls are and the room they leave: ONE description (SparkKit,
    /// `CanvasChromeLayout`, with a test) for the fit's insets and the zoom control's place.
    private var layout: CanvasChromeLayout {
        CanvasChromeLayout(canEdit: session.canEdit, viewWidth: width, stripHeight: TimelineStrip.height(collapsed: stripCollapsed),
                           promptExtra: promptExtra,
                           minimapSize: session.canvas.showMinimap && session.canvas.contentBounds != nil ? CanvasMinimapView.size : nil,
                           paletteWidth: CanvasToolPalette.width)
    }

    private var zoomBesidePrompt: Bool { layout.zoomBesidePrompt }
    private var insets: CanvasFit.Insets { layout.insets }

    var body: some View {
        let canvas = session.canvas
        Color.clear
            .allowsHitTesting(false)
            .overlay(alignment: .top) {
                TimelineStrip(session: session, dropTargeted: timelineHover)
                    .padding(.horizontal, Self.edge)
                    .padding(.top, Self.stripTopPadding)
            }
            .overlay(alignment: .topTrailing) {
                VStack(alignment: .trailing, spacing: 10) {
                    CollaboratorBadges(model: canvas)
                    if canvas.showMinimap, canvas.contentBounds != nil {
                        CanvasMinimapView(canvas: canvas)
                    }
                }
                .padding(.trailing, Self.edge)
                .padding(.top, Self.stripTopPadding + TimelineStrip.height(collapsed: stripCollapsed) + 14)
            }
            .overlay(alignment: .topLeading) {
                CanvasNavigationBar(canvas: canvas)
                    .padding(.leading, Self.edge)
                    .padding(.top, Self.stripTopPadding + TimelineStrip.height(collapsed: stripCollapsed) + 14)
            }
            .overlay(alignment: .leading) {
                CanvasToolPalette(canvas: canvas, canEdit: session.canEdit)
                    .padding(.leading, Self.edge)
            }
            .overlay(alignment: .top) {
                // What ⌫ did not do and why, or a note's text that could not be saved (never a dialog).
                if let notice = canvas.notice {
                    CanvasNoticeLine(canvas: canvas, notice: notice)
                        .padding(.top, Self.stripTopPadding + TimelineStrip.height(collapsed: stripCollapsed) + 14)
                        .padding(.horizontal, 220)
                }
            }
            .overlay {
                // An empty board says what it is for; the hint goes with the first thing added.
                if canvas.visibleNodes.isEmpty {
                    let (icon, title, text) = emptyHint(canvas)
                    VStack(spacing: 6) {
                        Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.tertiary)
                            .padding(.bottom, 4)
                        Text(title).font(.title2.weight(.semibold)).foregroundStyle(.primary)
                        Text(text)
                            .font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .padding(.horizontal, 80)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("canvas.emptyHint")
                }
            }
            .overlay(alignment: .bottom) { bottom(canvas) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: insets, initial: true) { _, new in canvas.contentInsets = new }
            .onAppear {
                canvas.showGrid = storedGrid
                canvas.showMinimap = storedMinimap
                canvas.snapToGrid = storedSnap
            }
            .onChange(of: canvas.showGrid) { _, new in storedGrid = new }
            .onChange(of: canvas.showMinimap) { _, new in storedMinimap = new }
            .onChange(of: canvas.snapToGrid) { _, new in storedSnap = new }
    }

    /// What an empty board says: on the root, on a sub-canvas, or when the filter hides everything.
    private func emptyHint(_ canvas: CanvasModel) -> (String, String, String) {
        if canvas.isFiltering {
            return ("line.3.horizontal.decrease.circle", L("canvas.empty.filter.title"),
                    L("canvas.empty.filter.text"))
        }
        if canvas.currentCanvasId != nil {
            return ("circle.circle", L("canvas.empty.sub.title", canvas.canvasLabel(canvas.currentCanvasId)),
                    session.canEdit
                        ? L("canvas.empty.sub.text")
                        : L("canvas.empty.sub.readOnly"))
        }
        return ("rectangle.3.group", L("canvas.empty.title"),
                session.canEdit
                    ? L("canvas.empty.text")
                    : L("canvas.empty.readOnly"))
    }

    private func bottom(_ canvas: CanvasModel) -> some View {
        ZStack(alignment: .bottomLeading) {
            if session.canEdit {
                VStack(spacing: 10) {
                    GenerationJobsStrip(coordinator: session.generation, prompt: session.prompt)
                    PromptBar(model: session.prompt, canvas: canvas, coordinator: session.generation,
                              resolveURL: { app.api.resolveMediaURL($0) }, submit: session.submitPrompt,
                              openSettings: openSettings)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { promptHeight = $0 }
                .frame(maxWidth: .infinity)
            }
            // Above the bar it climbs with everything the bar shows (jobs, references, the
            // @-mention list), so it is moved in past the tool palette's column: however tall
            // the bar gets, the zoom control never lands on the palette's tools.
            CanvasZoomControl(canvas: canvas)
                .padding(.bottom, layout.zoomControlLift(promptHeight: promptHeight))
                .padding(.leading, layout.zoomControlIndent)
                .animation(.snappy(duration: 0.2), value: promptHeight)
        }
        .onPreferenceChange(PromptBarRestingExtra.self) { promptExtra = $0 }
        .padding(.horizontal, Self.edge)
        .padding(.bottom, Self.bottomPadding)
    }
}

/// Connection dot, −, zoom % (click = 100 %), +, fit. Replaces the old "Live · 100 %" badge.
struct CanvasZoomControl: View {
    let canvas: CanvasModel

    var body: some View {
        let connected = canvas.isConnected
        HStack(spacing: 2) {
            HStack(spacing: 5) {
                StatusDot(kind: connected ? .success : .progress, filled: connected)
                if !connected { Text(L("canvas.connecting")).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 6)
            .help(connected ? L("canvas.live.help") : L("canvas.connecting.help"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(connected ? L("canvas.live") : L("canvas.connecting"))
            .accessibilityAddTraits(.isStaticText)
            // Found by scripts by the state, in every language.
            .accessibilityIdentifier(connected ? "canvas.connection.live" : "canvas.connection.connecting")

            Divider().frame(height: 16)

            iconButton("minus", label: L("canvas.zoomOut"), help: L("canvas.zoomOut.help"), id: "canvas.zoom.out") { canvas.zoomOut() }
                .disabled(canvas.zoom <= CanvasModel.zoomRange.lowerBound)
            // action: canvas.zoomknapparnaOchAnpassa
            Button { canvas.resetZoom() } label: {
                Text(CanvasText.percent(canvas.zoomPercent))
                    .font(.callout.monospacedDigit())
                    .frame(minWidth: 48, minHeight: 26)
                    .contentShape(.rect)
            }
            .help(L("canvas.zoom.help", CanvasText.percent(canvas.zoomPercent), CanvasText.percent(100)))
            .accessibilityLabel(L("canvas.zoom.label"))
            .accessibilityValue(L("canvas.zoom.spoken", count: canvas.zoomPercent))
            .accessibilityHint(L("canvas.zoom.resetHint"))
            .accessibilityIdentifier("canvas.zoom.percent")
            iconButton("plus", label: L("canvas.zoomIn"), help: L("canvas.zoomIn.help"), id: "canvas.zoom.in") { canvas.zoomIn() }
                .disabled(canvas.zoom >= CanvasModel.zoomRange.upperBound)
            iconButton("viewfinder", label: L("canvas.zoomToFit"), help: L("canvas.zoomToFit.help"), id: "canvas.zoom.fit") { canvas.zoomToFit() }
                .disabled(canvas.contentBounds == nil)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .frame(height: 34)
        .glassEffect(in: .capsule)
        // Found by a script as one thing (its frame against the lowest node's, after a fit).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("canvas.zoom")
    }

    private func iconButton(_ symbol: String, label: String, help: String, id: String, action: @escaping () -> Void) -> some View {
        // action: canvas.zoomknapparnaOchAnpassa
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.medium))
                .frame(width: 28, height: 26)
                .contentShape(.rect)
        }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// The visible way to pick a pointer tool and add things: select / pan, and (for editors)
/// sticky note, text and frame. New things land in the middle of the free canvas area.
struct CanvasToolPalette: View {
    let canvas: CanvasModel
    let canEdit: Bool

    static let width: CGFloat = 44
    @State private var showDrawing = false

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                VStack(spacing: 2) {
                    toolButton(.select, symbol: "cursorarrow", label: L("canvas.tool.select"), help: L("canvas.tool.select.help"))
                    toolButton(.pan, symbol: "hand.raised", label: L("canvas.tool.pan"), help: L("canvas.tool.pan.help"))
                    if canEdit { drawButton }
                }
                .padding(5)
                .glassEffect(in: .rect(cornerRadius: 14))

                if canEdit {
                    VStack(spacing: 2) {
                        addButton("note.text.badge.plus", label: L("canvas.newNote"), help: L("canvas.newNote.help")) { canvas.addStickyNote() }
                        addButton("textformat", label: L("canvas.newText"), help: L("canvas.newText.help")) { canvas.addTextLabel() }
                        addButton("rectangle.dashed", label: L("canvas.newFrame"), help: L("canvas.newFrame.help")) { canvas.addFrame() }
                        addButton("circle.circle", label: L("canvas.newPortal"),
                                  help: L("canvas.newPortal.help")) {
                            canvas.addWormhole(centredAt: canvas.placementCenter)
                        }
                    }
                    .padding(5)
                    .glassEffect(in: .rect(cornerRadius: 14))
                }
            }
        }
        .buttonStyle(.plain)
        .frame(width: Self.width)
    }

    /// Pen and shapes: shows the drawing tool in use; the popover picks tool, colour and width.
    private var drawButton: some View {
        let drawing = canvas.tool.isDrawing
        // action: canvas.pennanPFrihand, canvas.pilRektangelEllipsLinjeA
        return Button { showDrawing.toggle() } label: {
            Image(systemName: drawing ? DrawingToolsPopover.icon(for: canvas.tool) : "pencil.and.scribble")
                .font(.body.weight(.medium))
                .frame(width: 34, height: 32)
                .foregroundStyle(drawing ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(drawing ? AnyShapeStyle(Color.sparkAccentFill) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9))
                .contentShape(.rect)
        }
        .help(L("canvas.draw.help"))
        .accessibilityLabel(L("canvas.draw"))
        .accessibilityAddTraits(drawing ? .isSelected : [])
        .accessibilityIdentifier("canvas.tool.draw")
        .popover(isPresented: $showDrawing, arrowEdge: .trailing) {
            // action: canvas.fargOchLinjebreddForRitverktygen
            DrawingToolsPopover(canvas: canvas)
        }
        .onChange(of: showDrawing) { _, shown in
            // Opening the popover picks the pen if no drawing tool is in use.
            if shown, !canvas.tool.isDrawing { canvas.tool = .pen }
        }
    }

    private func toolButton(_ tool: CanvasModel.Tool, symbol: String, label: String, help: String) -> some View {
        let selected = canvas.tool == tool
        // action: canvas.verktygetMarkeraV, canvas.verktygetPanoreraH
        return Button { canvas.tool = tool } label: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 34, height: 32)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(selected ? AnyShapeStyle(Color.sparkAccentFill) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9))
                .contentShape(.rect)
        }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("canvas.tool.\(tool.rawValue)")
    }

    private func addButton(_ symbol: String, label: String, help: String, action: @escaping () -> Void) -> some View {
        // action: canvas.nyLappN, canvas.nyTextT, canvas.nyRam, canvas.nyPortalW
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 34, height: 32)
                .contentShape(.rect)
        }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityIdentifier("canvas.add.\(symbol)")
    }
}

/// The board's line (`CanvasModel.notice`): what a key did not do and why, which goes by itself
/// after a few seconds; or a note's text that could not be saved, which stays with Kopiera until
/// it is closed, so that the text is never lost in silence.
struct CanvasNoticeLine: View {
    let canvas: CanvasModel
    let notice: CanvasNotice
    @State private var copied = false

    static let seconds: Double = 5

    var body: some View {
        HStack(spacing: 10) {
            StatusLabel(notice.kind, notice.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("canvas.notice.text")
            if let text = notice.unsavedText {
                // action: canvas.notisenKopieraOsparadText
                Button(copied ? L("share.copied") : L("common.copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                }
                .accessibilityIdentifier("canvas.notice.copy")
            }
            // action: canvas.notisenStang
            Button(L("common.close"), systemImage: "xmark") { canvas.notice = nil }
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                .help(L("common.close"))
                .accessibilityIdentifier("canvas.notice.close")
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .shadow(radius: 2, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("canvas.notice")
        .task(id: notice.id) {
            copied = false
            // Said to VoiceOver as well: the line appears away from where the keys were pressed.
            AccessibilityNotification.Announcement(notice.text).post()
            guard !notice.staysUntilClosed else { return }
            try? await Task.sleep(for: .seconds(Self.seconds))
            if canvas.notice?.id == notice.id { canvas.notice = nil }
        }
    }
}
