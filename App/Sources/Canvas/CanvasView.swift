import SwiftUI
import SparkKit

/// SwiftUI wrapper around `CanvasNSView`.
///
/// `updateNSView` participates in Observation tracking, so any model property read during
/// `render()` (nodes, selection, viewport, collaborators) schedules a re-render on change.
struct CanvasView: NSViewRepresentable {
    let model: CanvasModel
    var resolveURL: (String) -> URL? = { URL(string: $0) }
    var onOpenNode: ((CanvasNode) -> Void)?
    var menuItems: ((CanvasNode?, CGPoint) -> [CanvasMenuItem])?
    var onDropFiles: (([URL], CGPoint) -> Void)?
    /// Height of the drop zone over the timeline strip; nil follows the strip's own
    /// (remembered) collapsed or expanded height.
    var timelineZoneHeight: CGFloat?
    @AppStorage(TimelineStrip.collapsedKey) private var stripCollapsed = false
    var onDropOnTimeline: (([CanvasNode]) -> Void)?
    var onTimelineHover: ((Bool) -> Void)?
    /// The open project, for what the board does with it: who may edit, playing audio nodes,
    /// library entities dropped on it.
    var session: ProjectSession?
    /// `ServerInfo.hdrToSdr`: the words an HDR film's notice uses.
    var serverToneMaps: Bool?
    func makeNSView(context: Context) -> CanvasNSView {
        let view = CanvasNSView(frame: .zero)
        view.model = model
        return view
    }

    func updateNSView(_ view: CanvasNSView, context: Context) {
        if view.model !== model { view.model = model }
        // Read here so that the view is updated when the project's missing originals arrive.
        view.showMissingMedia(model.missingMedia)
        view.resolveURL = resolveURL
        view.serverToneMaps = serverToneMaps
        view.onOpenNode = onOpenNode
        view.menuItems = menuItems
        // action: canvas.slappFilerFranFinderPa
        view.onDropFiles = onDropFiles
        view.timelineZoneHeight = timelineZoneHeight ?? (CanvasChrome.stripTopPadding + TimelineStrip.height(collapsed: stripCollapsed))
        // action: canvas.draCanvasbilderTillTidslinjen
        view.onDropOnTimeline = onDropOnTimeline
        view.onTimelineHover = onTimelineHover
        let openWindow = context.environment.openWindow
        view.onShowShortcuts = { openWindow(id: ShortcutsPanel.windowID) }
        if let session {
            let audio = CanvasAudioPlayer.of(session)
            view.canEdit = session.canEdit
            view.playingAudioNodeId = audio.playingNodeId
            view.onToggleAudio = { audio.toggle($0, session: session) }
            // action: canvas.slappEttBiblioteksobjektPaCanvasen
            view.onDropLibrary = session.canEdit ? { session.placeLibraryItem($0, at: $1) } : nil
        }
        view.render()
    }
}
