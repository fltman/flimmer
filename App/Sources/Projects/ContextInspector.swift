import SwiftUI
import SparkKit

/// What the project's right-hand inspector shows instead of its tabs (Bibliotek, Chatt,
/// Copilot, Prompter): the detail of a shot, or a screenplay tool beside the script.
///
/// There is one inspector per project window. Contextual content takes it over with a header
/// and a close button; closing gives the inspector back to the tabs, or hides it if it was
/// hidden before. `ProjectScreen` owns the instance and puts it in the environment.
@Observable
final class InspectorContext {
    enum Content: Equatable {
        case shot(String)
        case screenplay(ScreenplayPanel)
        /// Prompt information and provenance of a canvas image or video (node id).
        case promptInfo(String)
        /// A library character, location or prop (entity id), e.g. from the screenplay's relationship graph.
        case entity(String)
        /// The history of a canvas item (node id).
        case nodeHistory(String)
    }

    /// The Dramaturg analysis a command asked for (a `DramaturgPanel.Kind` raw value); the panel shows it and clears this.
    var requestedDramaturgKind: String?

    /// The open script that screenplay panels work on; set by the script editor while it is on screen.
    struct ScreenplayTarget {
        let scriptId: String
        let screenplay: ScreenplaySession
        let cursor: ScreenplayEditorCursor
    }

    private(set) var content: Content?
    var screenplayTarget: ScreenplayTarget?

    /// The AI writer's conversation (the project's, private per user): one model for the window,
    /// so a stream goes on while another tool is shown and is there when the writer comes back.
    @ObservationIgnored private var writers: [String: ScriptChatModel] = [:]

    func writer(api: APIClient, projectId: String, drafts: DraftBook) -> ScriptChatModel {
        if let writer = writers[projectId] { return writer }
        let writer = ScriptChatModel(api: api, projectId: projectId, drafts: drafts)
        writer.describeText = { UserFacingError.message(for: $0) }
        writers[projectId] = writer
        return writer
    }

    /// The shot whose detail is showing, for highlighting it in storyboard, shot list and timeline.
    var shotId: String? {
        if case .shot(let id) = content { id } else { nil }
    }

    var screenplayPanel: ScreenplayPanel? {
        if case .screenplay(let panel) = content { panel } else { nil }
    }

    func showShot(_ id: String) { content = .shot(id) }

    /// Switches to `id` only when a shot's detail is already showing (a plain click on another shot).
    func switchShot(to id: String) {
        if shotId != nil { content = .shot(id) }
    }

    func show(_ panel: ScreenplayPanel) { content = .screenplay(panel) }

    func showPromptInfo(_ nodeId: String) { content = .promptInfo(nodeId) }

    func showEntity(_ entityId: String) { content = .entity(entityId) }
    func showHistory(_ nodeId: String) { content = .nodeHistory(nodeId) }

    func toggle(_ panel: ScreenplayPanel) {
        content = screenplayPanel == panel ? nil : .screenplay(panel)
    }

    func close() { content = nil }
}

/// Header of contextual inspector content: what it is, an optional accessory and the close button.
struct InspectorHeader<Title: View, Accessory: View>: View {
    /// False while something else on screen owns Esc (command palette, lightbox).
    var escCloses = true
    let close: () -> Void
    @ViewBuilder let title: Title
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            title
                .layoutPriority(1)
            Spacer(minLength: 4)
            accessory
            // action: shotInspector.stangaInspektorenKnappEsc
            Button(L("common.close"), systemImage: "xmark", action: close)
                .labelStyle(.iconOnlyHitTarget)
                .buttonStyle(.borderless)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
                .help(L("inspector.close.help"))
                .accessibilityIdentifier("inspector.close")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background {
            // Esc closes from anywhere in the window, not only when the inspector has focus; but
            // a field with changed text has it first (its Esc gives back what was there), and
            // the next Esc closes (`FieldEditing`).
            if escCloses, !FieldEditing.shared.active {
                // action: shotInspector.stangaInspektorenKnappEsc
                Button(L("common.close"), action: close).keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
            }
        }
    }
}

extension InspectorHeader where Accessory == EmptyView {
    init(escCloses: Bool = true, close: @escaping () -> Void, @ViewBuilder title: () -> Title) {
        self.init(escCloses: escCloses, close: close, title: title, accessory: { EmptyView() })
    }
}

/// Title and subtitle for `InspectorHeader`.
struct InspectorTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.headline).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("inspector.title")
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// The contextual content itself, switched on what `InspectorContext` holds.
struct ContextInspectorView: View {
    let session: ProjectSession
    let inspector: InspectorContext
    let content: InspectorContext.Content
    var escCloses = true

    var body: some View {
        switch content {
        case .shot(let id):
            ShotInspector(session: session, shotId: id, escCloses: escCloses, show: inspector.showShot, close: inspector.close)
                .id(id)
        case .screenplay(let panel):
            ScreenplayInspector(session: session, inspector: inspector, panel: panel, escCloses: escCloses)
        case .promptInfo(let id):
            // The live node, so a description or an upscale that arrives shows at once.
            if let node = session.canvas.nodesByID[id] {
                PromptInfoPanel(session: session, node: node, close: inspector.close)
                    .id(id)
            } else {
                ContentUnavailableView(L("inspector.imageGone"), systemImage: "photo")
            }
        case .entity(let id):
            EntityDetailView(session: session, entityId: id, close: inspector.close)
                .id(id)
        case .nodeHistory(let id):
            if let node = session.canvas.nodesByID[id] {
                NodeHistoryPanel(session: session, node: node, escCloses: escCloses, close: inspector.close)
                    .id(id)
            } else {
                ContentUnavailableView(L("inspector.itemGone"), systemImage: "clock.arrow.circlepath")
            }
        }
    }
}

extension View {
    /// The mark of the shot whose detail is open in the inspector. (Callers add the selected
    /// trait on their own accessibility element.)
    func inspectedShotOutline(_ isInspected: Bool, cornerRadius: CGFloat) -> some View {
        overlay {
            if isInspected {
                RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.sparkAccent, lineWidth: 2.5)
            }
        }
    }
}
