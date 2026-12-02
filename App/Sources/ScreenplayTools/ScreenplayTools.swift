import SwiftUI
import SparkKit

/// What the inspector can show beside the open script: the screenplay tools that read or change
/// the text, and the script's versions. (Kontinuitet works on the project's scenes and library
/// in a two-column editor and stays a sheet.)
enum ScreenplayPanel: String, CaseIterable, Identifiable {
    case writer, dramaturg, rewrite, breakdown, branches, structure, versions, comments
    var id: String { rawValue }

    /// The tools of the Manusverktyg menu; Versioner and Kommentarer have their own buttons beside it.
    static let tools: [ScreenplayPanel] = [.writer, .dramaturg, .rewrite, .breakdown, .branches, .structure]

    var title: String {
        switch self {
        case .writer: L("screenplayPanel.writer")
        case .dramaturg: L("screenplayPanel.dramaturg")
        case .rewrite: L("screenplayPanel.rewrite")
        case .breakdown: L("screenplayPanel.breakdown")
        case .branches: L("screenplayPanel.branches")
        case .structure: L("screenplayPanel.structure")
        case .versions: L("screenplayPanel.versions")
        case .comments: L("screenplayPanel.comments")
        }
    }

    /// The registry's command that opens it (Verktyg › Manus, ⌘K, commands.run and the script
    /// view's own buttons), in the same order (`CommandRegistry.screenplayPanels`).
    var command: CommandID {
        switch self {
        case .writer: .screenplayWriter
        case .dramaturg: .screenplayDramaturg
        case .rewrite: .screenplayRewrite
        case .breakdown: .screenplayBreakdown
        case .branches: .screenplayBranches
        case .structure: .screenplayStructure
        case .versions: .screenplayVersions
        case .comments: .screenplayComments
        }
    }

    /// The panel a command of the registry opens; nil for any other command.
    init?(command: CommandID) {
        guard let panel = Self.allCases.first(where: { $0.command == command }) else { return nil }
        self = panel
    }

    var icon: String {
        switch self {
        case .writer: "sparkles"
        case .dramaturg: "chart.bar.doc.horizontal"
        case .rewrite: "wand.and.stars"
        case .breakdown: "list.bullet.rectangle"
        case .branches: "arrow.triangle.branch"
        case .structure: "rectangle.split.3x1"
        case .versions: "clock.arrow.circlepath"
        case .comments: "text.bubble"
        }
    }
}

/// A screenplay tool or the versions in the project inspector, beside the script it works on.
/// The header names the panel and switches between them without closing.
struct ScreenplayInspector: View {
    let session: ProjectSession
    let inspector: InspectorContext
    let panel: ScreenplayPanel
    var escCloses = true
    /// The registry's way, as Verktyg › Manus runs it (one code path).
    @Environment(\.runCommand) private var runCommand

    var body: some View {
        VStack(spacing: 0) {
            InspectorHeader(escCloses: escCloses, close: inspector.close) {
                // action: command.screenplayWriter, command.screenplayDramaturg, command.screenplayRewrite, command.screenplayBreakdown, command.screenplayBranches, command.screenplayStructure, command.screenplayVersions, command.screenplayComments
                Picker(L("screenplayPanel.picker"), selection: Binding(get: { panel }, set: { runCommand($0.command) })) {
                    ForEach(ScreenplayPanel.tools) {
                        Label($0.title, systemImage: $0.icon).tag($0).accessibilityIdentifier("screenplayPanel.\($0.rawValue)")
                    }
                    Divider()
                    Label(ScreenplayPanel.versions.title, systemImage: ScreenplayPanel.versions.icon).tag(ScreenplayPanel.versions)
                        .accessibilityIdentifier("screenplayPanel.versions")
                    Label(ScreenplayPanel.comments.title, systemImage: ScreenplayPanel.comments.icon).tag(ScreenplayPanel.comments)
                        .accessibilityIdentifier("screenplayPanel.comments")
                }
                .labelsHidden()
                .fixedSize()
                .help(L("screenplayPanel.picker.help"))
                .accessibilityIdentifier("inspector.screenplayPanel")
            }
            Divider()
            if let target = inspector.screenplayTarget, target.screenplay.hasLoaded {
                content(target)
                    .id(target.scriptId)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(L("screenplayPanel.noScript"), systemImage: "text.page",
                                       description: Text(L("screenplayPanel.noScript.text")))
                    .frame(maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector.screenplay")
    }

    @ViewBuilder private func content(_ target: InspectorContext.ScreenplayTarget) -> some View {
        let api = session.api
        switch panel {
        case .writer:
            ScriptChatPanel(api: api, projectId: session.project.id, workspaceId: session.project.workspaceId, canEdit: session.canEdit,
                            session: target.screenplay, scriptId: target.scriptId,
                            writer: inspector.writer(api: api, projectId: session.project.id, drafts: session.drafts),
                            facts: { [session] in AssistantFacts.of(session, screenplay: target.screenplay) }) {
                Task { await session.store.load() }
            }
        case .dramaturg:
            DramaturgPanel(api: api, projectId: session.project.id, workspaceId: session.project.workspaceId,
                           scriptId: target.scriptId, session: target.screenplay,
                           memory: session.toolShelf.memory(for: target.scriptId), inspector: inspector)
        case .rewrite:
            ScriptRewritePanel(api: api, projectId: session.project.id, workspaceId: session.project.workspaceId,
                               scriptId: target.scriptId, session: target.screenplay, cursor: target.cursor,
                               drafts: session.drafts, memory: session.toolShelf.memory(for: target.scriptId),
                               facts: { [session] in AssistantFacts.of(session, screenplay: target.screenplay) })
        case .breakdown:
            ScriptBreakdownPane(session: session, scriptId: target.scriptId, screenplay: target.screenplay)
        case .branches:
            ScriptBranchesPanel(api: api, scriptId: target.scriptId, session: target.screenplay, cursor: target.cursor)
        case .structure:
            ScriptStructurePanel(api: api, scriptId: target.scriptId, session: target.screenplay, cursor: target.cursor)
        case .versions:
            ScriptVersionsPanel(api: api, scriptId: target.scriptId, session: target.screenplay)
        case .comments:
            ScriptCommentsPanel(api: api, scriptId: target.scriptId, session: target.screenplay, cursor: target.cursor,
                                author: session.userName ?? L("comments.unknownAuthor"), canEdit: session.canEdit)
        }
    }
}

// MARK: - Shared pieces

/// Small "this costs" note shown next to every paid action.
struct PaidNote: View {
    var text = L("screenplayPanel.paidNote")
    var body: some View {
        Label(text, systemImage: "creditcard").font(.caption).foregroundStyle(.secondary)
    }
}

/// Inline error line.
struct ToolError: View {
    let message: String?
    var body: some View {
        if let message {
            StatusLabel(.error, message).font(.caption)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Line diff rendering (green added, red removed).
struct LineDiffView: View {
    let diff: ScriptLineDiff
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(diff.lines) { line in
                    Text((line.kind == .added ? "+ " : line.kind == .removed ? "− " : "  ") + line.text)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(line.kind == .added ? Color.green.opacity(0.15) : line.kind == .removed ? Color.red.opacity(0.15) : .clear) // status:ok category: added and removed lines of a diff (each also has + or −)
                }
            }
            .padding(8)
            .textSelection(.enabled)
        }
    }
}

/// Proposed new text for the script (AI rewrite, import, branch …).
struct ScriptChangeProposal: Identifiable {
    let id = UUID()
    var title: String
    var blocks: [ScreenplayBlock]
    var defaultPlacement: ScreenplayReplacement?
}

/// Preview of a proposed change against the live script; applying goes through the live
/// session (`replaceAll`), so every connected editor sees it. Saves a version first.
struct ApplyScriptChangeSheet: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    let proposal: ScriptChangeProposal
    @Environment(\.dismiss) private var dismiss
    @State private var placement: ScreenplayReplacement = .append
    @State private var busy = false
    @State private var error: String?

    private var scenes: [ScreenplaySceneRange] { ScreenplaySceneRange.scenes(in: session.blocks) }
    private var hasMatches: Bool { ScreenplayReplacement.hasMatchingScenes(proposal.blocks, in: session.blocks) }
    private var result: [ScreenplayBlock] { placement.apply(proposal.blocks, to: session.blocks) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // action: script.tillampaForslagSammaBladFor
            Picker(L("screenplayPanel.apply.placement"), selection: $placement) {
                if hasMatches { Text(L("screenplayPanel.apply.matching")).tag(ScreenplayReplacement.matchingScenes) }
                ForEach(scenes) { scene in
                    Text(L("screenplayPanel.apply.scene", scene.heading)).lineLimit(1).tag(ScreenplayReplacement.scene(scene.id))
                }
                Text(L("screenplayPanel.apply.append")).tag(ScreenplayReplacement.append)
                Text(L("screenplayPanel.apply.whole")).tag(ScreenplayReplacement.wholeScript)
            }
            let diff = ScriptLineDiff(old: ScriptLineDiff.lines(session.blocks), new: ScriptLineDiff.lines(result))
            Text(L("screenplayPanel.apply.diff", Localization.number(Double(diff.added)), Localization.number(Double(diff.removed)))).font(.caption).foregroundStyle(.secondary)
            LineDiffView(diff: diff)
                .frame(minHeight: 160, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
            Text(L("screenplayPanel.apply.note"))
                .font(.caption).foregroundStyle(.secondary)
            ToolError(message: error)
        }
        .padding(16)
        .toolSheetForm(L("screenplayPanel.apply.title"), subtitle: proposal.title, size: .medium) {
            // action: script.tillampaForslagSammaBladFor
            ToolSheetFormActions(confirmTitle: L("screenplayPanel.apply.title"),
                                 isDisabled: !session.canEdit || proposal.blocks.isEmpty, isWorking: busy) {
                Task { await apply() }
            }
        }
        .onAppear {
            placement = proposal.defaultPlacement ?? (hasMatches ? .matchingScenes : .append)
        }
    }

    private func apply() async {
        busy = true
        defer { busy = false }
        do {
            try await session.replaceAllSavingVersion(placement.apply(proposal.blocks, to: session.blocks), api: api, scriptId: scriptId,
                                                      label: L("screenplayPanel.apply.versionLabel", proposal.title),
                                                      name: L("screenplay.step.applySuggestion"))
        } catch {
            self.error = UserFacingError.message(for: error)
            return
        }
        dismiss()
    }
}

extension ScreenplaySession {
    /// Waits for pending edits to be sent and for the server to store them, so endpoints that
    /// read the stored script (branches, revisions, breakdown) see the current text.
    func flushAndSettle() async {
        await flushNow()
        try? await Task.sleep(for: .seconds(2.5))
    }
}

/// Runs a body with security-scoped access to a file picked with `fileImporter`.
func withSecurityScopedAccess<T>(_ url: URL, _ body: () async throws -> T) async rethrows -> T {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    return try await body()
}
