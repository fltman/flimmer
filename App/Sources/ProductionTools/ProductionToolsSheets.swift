import SwiftUI
import SparkKit

/// One identifiable value per production-tool sheet, so the project screen needs a single
/// `@State var tool: ProductionTool?` and
/// `.appSheet(item: $tool) { ProductionToolSheet(session: session, tool: $0) }`.
enum ProductionTool: Identifiable, Hashable {
    case scouts, time, exportPresets, promptHistory, suggestions, chainOfTitle, changes, comfyUI, unreturnedEdits
    case assetVersions(CanvasNode)

    var id: String {
        switch self {
        case .scouts: "scouts"
        case .time: "time"
        case .exportPresets: "exportPresets"
        case .promptHistory: "promptHistory"
        case .suggestions: "suggestions"
        case .chainOfTitle: "chainOfTitle"
        case .changes: "changes"
        case .comfyUI: "comfyUI"
        case .unreturnedEdits: "unreturnedEdits"
        case .assetVersions(let node): "assetVersions-\(node.id)"
        }
    }
}

/// The sheet for a `ProductionTool`, with the default closures wired to the session
/// (prompt reuse fills the prompt bar, version restore updates the canvas node).
struct ProductionToolSheet: View {
    let session: ProjectSession
    let tool: ProductionTool
    var tracker: TimeTracker? = nil
    var comfyEvents: AsyncStream<ComfyUIEvent>? = nil

    init(session: ProjectSession, tool: ProductionTool, tracker: TimeTracker? = nil,
         comfyEvents: AsyncStream<ComfyUIEvent>? = nil) {
        self.session = session
        self.tool = tool
        self.tracker = tracker
        self.comfyEvents = comfyEvents
    }

    var body: some View {
        switch tool {
        case .scouts: ScoutsSheet(session: session)
        case .time: TimeTrackingSheet(session: session, tracker: tracker)
        case .exportPresets: ExportPresetsSheet(session: session)
        case .promptHistory: PromptHistorySheet(session: session) { session.prompt.offer($0, from: .history) }
        case .suggestions: ShotSuggestionsSheet(session: session)
        case .chainOfTitle: ChainOfTitleSheet(session: session)
        case .changes: ChangesSheet(session: session)
        case .comfyUI:
            ComfyUIPanel(session: session, events: comfyEvents)
                .toolSheet("ComfyUI", subtitle: L("comfyUI.subtitle"), size: .medium)
        case .unreturnedEdits: UnreturnedEditsSheet(session: session)
        case .assetVersions(let node):
            AssetVersionsSheet(session: session, node: node) { version in
                AssetVersionsSheet.restore(version, nodeId: node.id, in: session.canvas)
            }
        }
    }
}
